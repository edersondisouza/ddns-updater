// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025 Ederson de Souza

const std = @import("std");
const upnp = @import("upnp.zig");
const cloudflare = @import("cloudflare.zig");

const mem = std.mem;

const nsec = 1;
const usec = 1000 * nsec;
const msec = 1000 * usec;
const sec = 1000 * msec;

pub const Config = struct {
    latency: u64,
    domain: []const u8,
    cloudflare: Cloudflare,

    const Cloudflare = struct {
        zone: []const u8,
        token: []const u8,
    };
};

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}).init;
    defer _ = gpa.deinit();

    const allocator = gpa.allocator();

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
    outer: while (true) : (std.Thread.sleep(config.latency * sec)) {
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
