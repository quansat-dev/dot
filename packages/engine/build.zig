const std = @import("std");
const Translator = @import("translate_c").Translator;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ========================================================
    // platform-agnostic code via a @import("shared")
    // ========================================================
    const shared_mod = b.createModule(.{
        .root_source_file = b.path("src/shared/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // ========================================================
    // platform-specific code via a @import("platform")
    // ========================================================
    const syspoll_mod = b.createModule(.{
        .root_source_file = b.path("src/platform/linux/syspoll/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true, // the executable does this too, is there nay duplication in final build?
    });

    const backend_contract_mod = b.createModule(.{
        .root_source_file = b.path("src/platform/backend_contract.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
            .{ .name = "syspoll", .module = syspoll_mod },
        },
    });

    const backend_name = b.option([]const u8, "backend", "Input backend") orelse "x11";

    const is_x11 = std.mem.eql(u8, backend_name, "x11");
    const backend_root = if (is_x11)
        b.path("src/platform/linux/backends/x11/root.zig")
    else
        std.debug.panic("unsupported backend: {s}", .{backend_name});

    const keymap_table_mod = b.createModule(.{
        .root_source_file = b.path("src/platform/linux/backends/x11/keymap_table.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
        },
    });

    const backend_mod = b.createModule(.{
        .root_source_file = backend_root,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "shared", .module = shared_mod },
            .{ .name = "syspoll", .module = syspoll_mod },
            .{ .name = "backend_contract", .module = backend_contract_mod },
        },
    });

    // Only give the selected backend the imports its implementation needs.
    if (is_x11) {
        const translate_c = b.dependency("translate_c", .{});
        const x11_c: Translator = .init(translate_c, .{
            .name = "x11_c",
            .c_source_file = b.path("src/platform/linux/backends/x11/x11.h"),
            .target = target,
            .optimize = optimize,
            // Header discovery during translation plus linking on x11_c.mod.
            .link_system_libs = &.{
                .{ .name = "X11" },
                .{ .name = "Xtst" },
            },
        });
        backend_mod.addImport("x11_c", x11_c.mod);
        backend_mod.addImport("keymap_table", keymap_table_mod);
    }

    const platform_mod = b.createModule(.{
        .root_source_file = b.path("src/platform/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "backend_contract", .module = backend_contract_mod },
            .{ .name = "backend", .module = backend_mod },
            .{ .name = "syspoll", .module = syspoll_mod },
        },
    });
    shared_mod.addImport("platform", platform_mod);

    const exe = b.addExecutable(.{
        .name = "dot-engine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "shared", .module = shared_mod },
                .{ .name = "platform", .module = platform_mod },
            },
        }),
    });

    b.installArtifact(exe);

    const test_step = b.step("test", "Run engine tests");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/platform/linux/syspoll/timer.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/platform/linux/syspoll/shutdown.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/time.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/state.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/app.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/key.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/activity.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/event.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = keymap_table_mod,
    })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shared/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    })).step);

    const run = b.addRunArtifact(exe);
    b.step("run", "Run the engine").dependOn(&run.step);
}
