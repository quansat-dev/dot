const std = @import("std");
const Translator = @import("translate_c").Translator;

const Modules = struct {
    shared: *std.Build.Module,
    syspoll: *std.Build.Module,
    backend_contract: *std.Build.Module,
    backend: *std.Build.Module,
    platform: *std.Build.Module,
    engine: *std.Build.Module,
    bin: *std.Build.Module,
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const backend_name = b.option([]const u8, "backend", "Input backend") orelse "x11";

    const mods = createModules(b, target, optimize, backend_name);

    // ========================================================
    // entry CLI wiring
    // ========================================================
    const exe = b.addExecutable(.{
        .name = "dot",
        .root_module = mods.bin,
    });
    b.installArtifact(exe);

    // ========================================================
    // build test
    // ========================================================
    // Every module in the graph is also a test root. This keeps tests on the
    // same imports and settings as the executable, and lets Zig handle file
    // ownership without creating per-file module conflicts.
    const test_step = b.step("test", "Run tests");
    const test_modules = .{
        .{ "shared", mods.shared },
        .{ "syspoll", mods.syspoll },
        .{ "backend-contract", mods.backend_contract },
        .{ "backend", mods.backend },
        .{ "platform", mods.platform },
        .{ "engine", mods.engine },
        .{ "bin", mods.bin },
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

fn createModules(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    backend_name: []const u8,
) Modules {
    // ========================================================
    // platform-agnostic code via a @import("shared")
    // ========================================================
    const shared_mod = b.createModule(.{
        .root_source_file = b.path("src/engine/shared/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    shared_mod.addImport("shared", shared_mod);

    // ========================================================
    // platform-specific code via a @import("platform")
    // ========================================================
    const syspoll_mod = b.createModule(.{
        .root_source_file = b.path("src/engine/platform/linux/syspoll/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    const backend_contract_mod = b.createModule(.{
        .root_source_file = b.path("src/engine/platform/backend_contract.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
        },
    });

    const is_x11 = std.mem.eql(u8, backend_name, "x11");
    const backend_root = if (is_x11)
        b.path("src/engine/platform/linux/backends/x11/root.zig")
    else
        std.debug.panic("unsupported backend: {s}", .{backend_name});

    const backend_mod = b.createModule(.{
        .root_source_file = backend_root,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
            .{ .name = "backend_contract", .module = backend_contract_mod },
        },
    });

    // Only give the selected backend the imports its implementation needs.
    if (is_x11) {
        const translate_c = b.dependency("translate_c", .{});
        const x11_c: Translator = .init(translate_c, .{
            .name = "x11_c",
            .c_source_file = b.path("src/engine/platform/linux/backends/x11/x11.h"),
            .target = target,
            .optimize = optimize,
            // Header discovery during translation plus linking on x11_c.mod.
            .link_system_libs = &.{
                .{ .name = "X11" },
                .{ .name = "Xtst" },
            },
        });
        backend_mod.addImport("x11_c", x11_c.mod);
    }

    const platform_mod = b.createModule(.{
        .root_source_file = b.path("src/engine/platform/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
            .{ .name = "backend", .module = backend_mod },
            .{ .name = "syspoll", .module = syspoll_mod },
        },
    });
    platform_mod.addImport("platform", platform_mod);
    backend_contract_mod.addImport("platform", platform_mod);
    shared_mod.addImport("platform", platform_mod);

    // ========================================================
    // engine top-module wiring
    // ========================================================
    const engine_mod = b.createModule(.{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
            .{ .name = "platform", .module = platform_mod },
        },
    });

    // ========================================================
    // binary (CLI) top-module wiring
    // ========================================================
    const zli_dep = b.dependency("zli", .{ .target = target, .optimize = optimize });
    const bin_mod = b.createModule(.{
        .root_source_file = b.path("src/bin.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "engine", .module = engine_mod },
            .{ .name = "zli", .module = zli_dep.module("zli") },
        },
    });

    return .{
        .shared = shared_mod,
        .syspoll = syspoll_mod,
        .backend_contract = backend_contract_mod,
        .backend = backend_mod,
        .platform = platform_mod,
        .engine = engine_mod,
        .bin = bin_mod,
    };
}
