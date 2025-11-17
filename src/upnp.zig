// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025 Ederson de Souza

const std = @import("std");
const udp = @import("udp.zig");
const mem = std.mem;
const posix = std.posix;

const ssdp_search = "M-SEARCH * HTTP/1.1\r\n" ++
    "HOST: 239.255.255.250:1900\r\n" ++
    "ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n" ++
    "MAN: \"ssdp:discover\"\r\n" ++
    "MX: 2\r\n";

const upnp_external_ip_search =
    "<?xml version=\"1.0\"?>\r\n" ++
    "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:GetExternalIPAddress xmlns:u=\"urn:schemas-upnp-org:service:WANIPConnection:1\"></u:GetExternalIPAddress></s:Body></s:Envelope>\r\n";

pub fn getExternalIP(allocator: mem.Allocator) ![]const u8 {
    var buf: [512]u8 = undefined;

    // Do we have an upnp Internet Gateway Device?
    const addr = try std.net.Address.resolveIp("239.255.255.250", 1900);
    const socket = try udp.sendUDPDatagram(ssdp_search, addr);
    defer posix.close(socket);
    const search_response = try udp.receiveUDPDatagramResponse(socket, &buf);

    // We do, check for root location
    var header_it: std.http.HeaderIterator = .init(search_response);
    const location = blk: {
        while (header_it.next()) |header| {
            if (mem.eql(u8, header.name, "Location")) break :blk header.value;
        }
        return error.InvalidHeader;
    };
    std.log.debug("root.xml location '{s}'", .{location});

    // Get the root description and the base URL from it
    var client: std.http.Client = .{ .allocator = allocator };
    defer client.deinit();
    const base_url = blk: {
        const uri = try std.Uri.parse(location);

        var req = try client.request(.GET, uri, .{ .redirect_behavior = .not_allowed });
        defer req.deinit();

        try req.sendBodiless();
        var response = try req.receiveHead(&.{});
        const body = try response.reader(&.{}).allocRemaining(allocator, .unlimited);
        defer allocator.free(body);

        const url_base_pos = "<URLBase>".len + (mem.indexOf(u8, body, "<URLBase>") orelse return error.NoURLBase);
        const url_base_end = mem.indexOf(u8, body, "</URLBase>") orelse return error.NoURLBase;
        break :blk try allocator.dupe(u8, body[url_base_pos..url_base_end]);
    };
    defer allocator.free(base_url);
    std.log.debug("base URL '{s}'", .{base_url});

    // From /WANIPConnection get the external ip
    const external_ip = blk: {
        const wanip_connection_url = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ base_url, "WANIPConnection" });
        defer allocator.free(wanip_connection_url);
        const uri = try std.Uri.parse(wanip_connection_url);

        var req = try client.request(.POST, uri, .{
            .redirect_behavior = .not_allowed,
            .headers = .{
                .content_type = .{
                    .override = "text/xml; charset=\"utf-8\"",
                },
                .connection = .{
                    .override = "close",
                },
            },
            .extra_headers = &.{
                .{
                    .name = "SOAPAction",
                    .value = "urn:schemas-upnp-org:service:WANIPConnection:1#GetExternalIPAddress",
                },
            },
        });
        defer req.deinit();

        // sendBodyComplete() would be a one liner, but it needs a []u8, not a []const u8,
        // meaning I have to dupe upnp_external_ip_search before, which is silly.
        req.transfer_encoding = .{ .content_length = upnp_external_ip_search.len };
        var body_writer = try req.sendBody(&.{});
        try body_writer.writer.writeAll(upnp_external_ip_search);
        try body_writer.end();

        var response = try req.receiveHead(&.{});
        const body = try response.reader(&.{}).allocRemaining(allocator, .unlimited);
        defer allocator.free(body);

        const external_ip_pos = "<NewExternalIPAddress>".len + (mem.indexOf(u8, body, "<NewExternalIPAddress>") orelse return error.NoExternalIP);
        const external_ip_end = mem.indexOf(u8, body, "</NewExternalIPAddress>") orelse return error.NoExternalIP;
        break :blk try allocator.dupe(u8, body[external_ip_pos..external_ip_end]);
    };

    std.log.debug("External IP is '{s}'", .{external_ip});
    return external_ip;
}
