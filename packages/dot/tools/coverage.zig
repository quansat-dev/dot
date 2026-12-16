//! Code coverage for the `test` build step.
//!
//! Test binaries are built with LLVM because kcov's libdw rejects the DWARF 5
//! vendor line-table entries emitted by the self-hosted backend. Each binary
//! runs under kcov, the results are merged, and everything but the merged
//! report is removed again so `zig-out/coverage` only holds that artifact.

const std = @import("std");

pub const Target = struct {
    /// Becomes the `test-<name>` artifact name and the per-binary kcov output
    /// directory, which is removed once merging is done.
    name: []const u8,
    module: *std.Build.Module,
};

pub const Options = struct {
    /// Fail the run when the merged total line coverage is below this
    /// percentage.
    min_percent: ?f64 = null,
};

/// Adds the kcov pipeline to the build graph and returns the step that prints
/// the coverage table.
pub fn addTestWithCoverage(b: *std.Build, targets: []const Target, options: Options) !*std.Build.Step {
    if (options.min_percent) |min| {
        if (!std.math.isFinite(min) or min < 0 or min > 100) {
            std.debug.panic("coverage-min must be between 0 and 100, got {d}", .{min});
        }
    }

    var cwd_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const cwd_len = try std.Io.Dir.cwd().realPath(b.graph.io, &cwd_buf);
    const cwd = cwd_buf[0..cwd_len];

    const root = try std.fs.path.resolve(b.allocator, &.{
        cwd,
        b.root.root_dir.path orelse ".",
        b.root.sub_path,
    });

    // kcov only matches sources when the build is invoked from its root; a
    // different working directory would silently report an empty result.
    if (!std.mem.eql(u8, root, cwd)) {
        std.debug.panic(
            "coverage must be run from the build root {s} (current directory: {s})",
            .{ root, cwd },
        );
    }

    const coverage_root = try std.fs.path.join(b.allocator, &.{ root, "zig-out/coverage" });

    // Guard the recursive deletes below: they may only ever target this
    // project's generated coverage directory.
    const coverage_suffix = "zig-out/coverage";
    if (!std.fs.path.isAbsolute(coverage_root) or
        !std.mem.endsWith(u8, coverage_root, coverage_suffix) or
        coverage_root.len <= coverage_suffix.len + 1)
    {
        std.debug.panic("refusing to use unexpected coverage directory: {s}", .{coverage_root});
    }

    const src_root = try std.fs.path.join(b.allocator, &.{ root, "src" });
    const include_pattern = b.fmt("--include-pattern={s}/", .{src_root});

    // kcov --clean does not remove stale per-binary subdirectories, so the
    // whole tree is wiped before every run.
    const clean_coverage = b.addSystemCommand(&.{ "rm", "-rf", coverage_root });
    clean_coverage.has_side_effects = true;

    // Merge straight into the coverage root so the final layout is
    // `zig-out/coverage/kcov-merged/` with no extra nesting.
    const merge = b.addSystemCommand(&.{ "kcov", "--merge", coverage_root });
    merge.has_side_effects = true;
    merge.step.dependOn(&clean_coverage.step);

    for (targets) |target| {
        const test_compile = b.addTest(.{
            .name = b.fmt("test-{s}", .{target.name}),
            .root_module = target.module,
            .use_llvm = true,
        });

        const out_dir = try std.fs.path.join(b.allocator, &.{ coverage_root, target.name });
        const mkdir = b.addSystemCommand(&.{ "mkdir", "-p", out_dir });
        mkdir.has_side_effects = true;
        mkdir.step.dependOn(&clean_coverage.step);

        const kcov = b.addSystemCommand(&.{"kcov"});
        kcov.addArg(include_pattern);
        kcov.addArg(out_dir);
        kcov.addArtifactArg(test_compile);
        kcov.has_side_effects = true;
        kcov.step.dependOn(&mkdir.step);

        merge.addArg(out_dir);
        merge.step.dependOn(&kcov.step);
    }

    // Keep only the merged report: the per-binary trees and kcov's merge
    // scratch dir are inputs to this run and would otherwise accumulate.
    const clean_unmerged = b.addSystemCommand(&.{ "rm", "-rf" });
    for (targets) |target| {
        clean_unmerged.addArg(try std.fs.path.join(b.allocator, &.{ coverage_root, target.name }));
    }
    clean_unmerged.addArg(try std.fs.path.join(b.allocator, &.{ coverage_root, "merged-kcov-output" }));
    clean_unmerged.has_side_effects = true;
    clean_unmerged.step.dependOn(&merge.step);

    // Report as table to stdout.
    const report_exe = b.addExecutable(.{
        .name = "coverage-report",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/coverage_report.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    const report = b.addRunArtifact(report_exe);
    report.addArg("--prefix=src/");
    report.addArg(b.fmt("{s}/kcov-merged/codecov.json", .{coverage_root}));
    report.has_side_effects = true;
    report.step.dependOn(&clean_unmerged.step);

    const min_percent = options.min_percent orelse return &report.step;

    // Gate in a separate step: the table run above succeeds (so its output is
    // emitted in full), then this step fails the build with one line on stderr.
    const check = b.addRunArtifact(report_exe);
    check.addArg("--check");
    check.addArg(b.fmt("--min={d}", .{min_percent}));
    check.addArg(b.fmt("{s}/kcov-merged/codecov.json", .{coverage_root}));
    check.has_side_effects = true;
    check.step.dependOn(&report.step);
    return &check.step;
}
