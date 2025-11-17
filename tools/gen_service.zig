// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025 Ederson de Souza

const std = @import("std");
const mem = std.mem;

pub fn main() !void {
    if (std.os.argv.len != 4) {
        std.debug.print("usage: {s} <input_file> <output_file> <path>", .{std.os.argv[0]});
        std.debug.print(
            \\
            \\Generate final .service file, pointing to JSON config file provided in <path>.
            \\
            \\Inside 'etc/ddns-updater.service.in', there's a tag <config.json> that will
            \\be substituted for the provided path before generating <output_file>.
            \\Normally, <input_file> is 'etc/ddns-updater.service.in'.
            \\
        , .{});

        std.process.exit(1);
    }

    const input_file_name = mem.span(std.os.argv[1]);
    const output_file_name = mem.span(std.os.argv[2]);
    const config_json_path = mem.span(std.os.argv[3]);

    var gpa = std.heap.GeneralPurposeAllocator(.{}).init;
    defer _ = gpa.deinit();

    const allocator = gpa.allocator();

    const input_file = try std.fs.cwd().openFile(input_file_name, .{});
    defer input_file.close();
    const stat = try input_file.stat();
    var file_reader = input_file.reader(&.{});
    const contents = try file_reader.interface.readAlloc(allocator, stat.size);
    defer allocator.free(contents);

    var buffer: [512]u8 = undefined;
    const output_file = try std.fs.cwd().createFile(output_file_name, .{});
    defer output_file.close();
    var file_writer = output_file.writer(&buffer);

    const tag_pos = mem.indexOf(u8, contents, "<config.json>") orelse return error.InvalidInput;
    const tag_end = tag_pos + "<config.json>".len;

    try file_writer.interface.writeAll(contents[0..tag_pos]);
    try file_writer.interface.writeAll(config_json_path);
    try file_writer.interface.writeAll(contents[tag_end..]);
    try file_writer.interface.flush();

    return;
}
