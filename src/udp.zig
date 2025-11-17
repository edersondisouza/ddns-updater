// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025 Ederson de Souza

const std = @import("std");
const posix = std.posix;

pub fn sendUDPDatagram(buf: []const u8, addr: std.net.Address) !posix.socket_t {
    const socket = try posix.socket(posix.AF.INET, posix.SOCK.DGRAM, 0);
    errdefer posix.close(socket);

    const s = try posix.sendto(socket, buf, 0, &addr.any, @sizeOf(posix.sockaddr.in));

    if (s != buf.len) return error.MessageTruncated;

    return socket;
}

pub fn receiveUDPDatagramResponse(sckt: posix.socket_t, buf: []u8) ![]const u8 {
    const timeout: posix.timeval = .{
        .sec = 5,
        .usec = 0,
    };
    try posix.setsockopt(sckt, posix.SOL.SOCKET, posix.SO.RCVTIMEO, &std.mem.toBytes(timeout));
    const s = try posix.recv(sckt, buf, 0);

    return buf[0..s];
}
