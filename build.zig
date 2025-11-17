const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const exe = b.addExecutable(.{
        .name = "ddns-updater",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    b.installArtifact(exe);

    const tool = b.addExecutable(.{
        .name = "gen_service",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/gen_service.zig"),
            .target = b.graph.host,
        }),
    });

    const tool_step = b.addRunArtifact(tool);
    tool_step.addFileArg(b.path("etc/ddns-updater.service.in"));
    const output = tool_step.addOutputFileArg("ddns-updater.service");

    const config_dir = b.option([]const u8, "config-dir", "Directory where to save the config.json file") orelse "/share/ddns-updater";
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.path("etc/ddns-updater.json"), .{ .custom = config_dir }, "ddns-updater.json").step);

    const config_json_path = std.fs.path.join(b.allocator, &.{ b.install_prefix, config_dir, "ddns-updater.json" }) catch unreachable;
    defer b.allocator.free(config_json_path);
    tool_step.addArg(config_json_path);

    const service_dir = b.option([]const u8, "service-dir", "Directory where to save the systemd .service file") orelse "/share/ddns-updater";
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(output, .{ .custom = service_dir }, "ddns-updater.service").step);
}
