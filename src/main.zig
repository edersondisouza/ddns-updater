// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025 Ederson de Souza

const builtin = @import("builtin");
const std = @import("std");
const upnp = @import("upnp.zig");
const cloudflare = @import("cloudflare.zig");

const mem = std.mem;
const posix = std.posix;

var running = true;

pub const Config = struct {
    latency: u64,
    domain: []const u8,
    cloudflare: Cloudflare,

    const Cloudflare = struct {
        zone: []const u8,
        token: []const u8,
    };
};

fn handleSigInt(sig: i32, info: *const posix.siginfo_t, ctx_ptr: ?*anyopaque) callconv(.c) void {
    _ = sig;
    _ = info;
    _ = ctx_ptr;

    running = false;
}

// Rolling our own sleep so we can be interrupted by the signal - so ^C doesn't wait the whole sleep to work
fn sleep(nanoseconds: u64) void {
    var duration = posix.timespec{
        .sec = std.math.cast(std.posix.time_t, nanoseconds / std.time.ns_per_s) orelse std.math.maxInt(std.posix.time_t),
        .nsec = std.math.cast(std.posix.time_t, nanoseconds % std.time.ns_per_s) orelse 999_999_999,
    };
    var rem: posix.timespec = undefined;

    while (true) {
        switch (posix.errno(posix.system.nanosleep(&duration, &rem))) {
            .INTR => {
                if (!running) return;
                duration = rem;
                continue;
            },
            .FAULT => unreachable,
            .INVAL => unreachable,
            else => return,
        }
    }
}

pub fn main() !void {
    var debug_allocator: std.heap.DebugAllocator(.{}) = .init;
    const allocator, const is_debug = allocator: {
        break :allocator switch (builtin.mode) {
            .Debug, .ReleaseSafe => .{ debug_allocator.allocator(), true },
            .ReleaseFast, .ReleaseSmall => .{ std.heap.smp_allocator, false },
        };
    };
    defer if (is_debug) {
        _ = debug_allocator.deinit();
    };

    const act: posix.Sigaction = .{
        .handler = .{ .sigaction = handleSigInt },
        .mask = posix.sigemptyset(),
        .flags = (posix.SA.SIGINFO),
    };
    posix.sigaction(posix.SIG.INT, &act, null);

    const config_json = blk: {
        if (std.os.argv.len != 2) {
            std.log.err("usage: {s} <config_file>", .{std.os.argv[0]});
            return error.InvalidArgument;
        }
        const file = try std.fs.cwd().openFile(mem.span(std.os.argv[1]), .{});
        defer file.close();

        const stat = try file.stat();
        var file_reader = file.reader(&.{});

        const contents = try file_reader.interface.readAlloc(allocator, @intCast(stat.size));
        defer allocator.free(contents);

        const parsed = try std.json.parseFromSlice(Config, allocator, contents, .{ .allocate = .alloc_always });
        break :blk parsed;
    };
    defer config_json.deinit();
    const config = config_json.value;

    var last_ip_buffer: [16]u8 = undefined;
    var last_ip: ?[]const u8 = null;
    outer: while (running) : (sleep(config.latency * std.time.ns_per_s)) {
        const external_ip = upnp.getExternalIP(allocator) catch |err| {
            std.log.warn("Could not get external IP: {}", .{err});
            if (@errorReturnTrace()) |trace| {
                std.debug.dumpStackTrace(trace.*);
            }
            continue :outer;
        };
        defer allocator.free(external_ip);
        std.log.debug("Current external IP: '{s}' Last updated IP: '{?s}'", .{ external_ip, last_ip });

        if (last_ip) |ip| {
            if (mem.eql(u8, ip, external_ip)) {
                std.log.debug("External IP didn't change since last run", .{});
                continue :outer;
            }
        }

        if (cloudflare.updateDDNS(allocator, config, external_ip)) |result| {
            std.log.debug("DNS was {s} updated", .{if (result) "successfully" else "not"});

            if (result or last_ip == null) {
                std.log.info("DNS currently set to {s}", .{external_ip});
            }

            @memcpy(last_ip_buffer[0..external_ip.len], external_ip);
            last_ip = last_ip_buffer[0..external_ip.len];
        } else |err| {
            std.log.warn("Could not update DNS: {}", .{err});
            if (@errorReturnTrace()) |trace| {
                std.debug.dumpStackTrace(trace.*);
            }
        }
    }
}
