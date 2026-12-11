const std = @import("std");
const Translator = @import("translate_c").Translator;

const LinuxDisplayProtocol = enum {
    x11,
    wayland,
};

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const target_os = target.result.os.tag;

    // ========================================================
    // static build options
    // ========================================================
    const zon = @import("build.zig.zon");
    const build_options = b.addOptions();
    const version = try std.SemanticVersion.parse(zon.version);
    build_options.addOption(std.SemanticVersion, "version", version);

    // ========================================================
    // engine wiring
    // ========================================================
    const engine_mod = b.createModule(.{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (target_os == .linux) {
        const protocol = b.option(LinuxDisplayProtocol, "protocol", "Select display protocol: x11 or wayland") orelse .x11;
        build_options.addOption(LinuxDisplayProtocol, "protocol", protocol);
        engine_mod.link_libc = true;

        if (protocol == .x11) {
            const translate_c = b.dependency("translate_c", .{});
            const x11_c: Translator = .init(translate_c, .{
                .name = "x11_c",
                .c_source_file = b.path("src/engine/platform/input/linux/x11/x11.h"),
                .target = target,
                .optimize = optimize,
                // Header discovery during translation plus linking on x11_c.mod.
                .link_system_libs = &.{
                    .{ .name = "X11" },
                    .{ .name = "Xtst" },
                },
            });
            engine_mod.addImport("x11_c", x11_c.mod);
        }
    }
    engine_mod.addOptions("build_options", build_options);
    engine_mod.addImport("engine", engine_mod);

    // ========================================================
    // CLI wiring
    // ========================================================
    const zli_dep = b.dependency("zli", .{ .target = target, .optimize = optimize });
    const cli_mod = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine", .module = engine_mod },
            .{ .name = "zli", .module = zli_dep.module("zli") },
        },
    });
    cli_mod.addImport("cli", cli_mod);
    const exe = b.addExecutable(.{
        .name = "dot",
        .root_module = cli_mod,
    });
    b.installArtifact(exe);

    // ========================================================
    // build test
    // ========================================================
    const test_step = b.step("test", "Run tests");
    const test_modules = .{
        .{ "engine", engine_mod },
        .{ "cli", cli_mod },
    };
    inline for (test_modules) |entry| {
        const test_compile = b.addTest(.{
            .name = "test-" ++ entry[0],
            .root_module = entry[1],
        });
        test_step.dependOn(&b.addRunArtifact(test_compile).step);
    }

    // ========================================================
    // build run
    // ========================================================
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run dot").dependOn(&run.step);
}
