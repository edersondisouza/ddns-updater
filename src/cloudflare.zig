// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025 Ederson de Souza

const std = @import("std");
const ddnsu = @import("main.zig");
const mem = std.mem;

const ZonesResponse = struct {
    result: []const Result,

    const Result = struct {
        id: []const u8,
    };
};

const DNSRecordsResponse = struct {
    result: []const Result,

    const Result = struct {
        id: []const u8,
        content: []const u8,
    };
};

pub fn updateDDNS(allocator: std.mem.Allocator, config: ddnsu.Config, new_ip: []const u8) !bool {
    var client: std.http.Client = .{
        .allocator = allocator,
    };
    defer client.deinit();

    const authorization = try std.fmt.allocPrint(allocator, "Bearer {s}", .{config.cloudflare.token});
    defer allocator.free(authorization);

    const zone_id = blk: {
        const zones_url = try std.fmt.allocPrint(allocator, "https://api.cloudflare.com/client/v4/zones?name={s}", .{config.cloudflare.zone});
        defer allocator.free(zones_url);
        var body: std.Io.Writer.Allocating = .init(allocator);
        defer body.deinit();

        const res = try client.fetch(.{
            .location = .{ .url = zones_url },
            .method = .GET,
            .headers = .{
                .authorization = .{
                    .override = authorization,
                },
            },
            .response_writer = &body.writer,
        });

        if (res.status != .ok) {
            std.log.warn("Could not get zones list: {?s}", .{res.status.phrase()});
            return error.HTTPError;
        }

        const parsed = try std.json.parseFromSlice(ZonesResponse, allocator, body.written(), .{ .ignore_unknown_fields = true });
        defer parsed.deinit();

        const result = parsed.value;

        break :blk try allocator.dupe(u8, result.result[0].id);
    };
    defer allocator.free(zone_id);

    const dns_record_id, const current_ip = blk: {
        const dns_records_url = try std.fmt.allocPrint(allocator, "https://api.cloudflare.com/client/v4/zones/{s}/dns_records", .{zone_id});
        defer allocator.free(dns_records_url);
        var body: std.Io.Writer.Allocating = .init(allocator);
        defer body.deinit();

        const res = try client.fetch(.{
            .location = .{ .url = dns_records_url },
            .method = .GET,
            .headers = .{
                .authorization = .{
                    .override = authorization,
                },
            },
            .response_writer = &body.writer,
        });

        if (res.status != .ok) {
            std.log.warn("Could not get DNS records: {?s}", .{res.status.phrase()});
            return error.HTTPError;
        }
        const parsed = try std.json.parseFromSlice(DNSRecordsResponse, allocator, body.written(), .{ .ignore_unknown_fields = true });
        defer parsed.deinit();

        const result = parsed.value;

        break :blk .{
            try allocator.dupe(u8, result.result[0].id),
            try allocator.dupe(u8, result.result[0].content),
        };
    };
    defer allocator.free(dns_record_id);
    defer allocator.free(current_ip);

    if (mem.eql(u8, new_ip, current_ip)) {
        std.log.debug("IP is up to date", .{});
        return false;
    }

    const dns_update_url = try std.fmt.allocPrint(allocator, "https://api.cloudflare.com/client/v4/zones/{s}/dns_records/{s}", .{ zone_id, dns_record_id });
    defer allocator.free(dns_update_url);

    const payload = try std.fmt.allocPrint(allocator, "{{" ++
        "\"name\": \"{s}\"," ++
        "\"type\": \"A\"," ++
        "\"ttl\": 1," ++
        "\"content\": \"{s}\"" ++
        "}}", .{ config.domain, new_ip });
    defer allocator.free(payload);

    // Can't use .fetch here due https://github.com/ziglang/zig/pull/24926
    const uri = try std.Uri.parse(dns_update_url);
    var req = try client.request(.PATCH, uri, .{
        .headers = .{
            .authorization = .{
                .override = authorization,
            },
            .content_type = .{
                .override = "application/json",
            },
        },
    });
    defer req.deinit();

    try req.sendBodyComplete(payload);

    var res = try req.receiveHead(&.{});
    if (res.head.status != .ok) {
        const body = try res.reader(&.{}).allocRemaining(allocator, .unlimited);
        defer allocator.free(body);

        std.log.err("Could not update DNS record. Response: {?s}\nBody: {s}", .{ res.head.status.phrase(), body });
        return error.UpdateFailed;
    }

    return true;
}
