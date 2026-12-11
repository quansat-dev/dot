const std = @import("std");
const lib = @import("posix.zig");
const contract = @import("contract.zig");

// ===============================
// validateSocketPath
// ===============================
test "oversized socket path is rejected" {
    var long_buf: [130]u8 = undefined;
    @memset(&long_buf, 'a');
    long_buf[0] = '/';

    try std.testing.expectError(
        contract.ResolveError.SocketPathTooLong,
        lib.validateSocketPath(&long_buf),
    );
}

// ===============================
// resolve
// ===============================
const EnvPair = struct {
    key: []const u8,
    value: []const u8,
};

fn makeEnv(pairs: []const EnvPair) !std.process.Environ.Map {
    var env = std.process.Environ.Map.init(std.testing.allocator);
    errdefer env.deinit();
    for (pairs) |pair| try env.put(pair.key, pair.value);
    return env;
}

test "explicit options override env" {
    var env = try makeEnv(&.{
        .{ .key = "DOT_CONFIG_DIR", .value = "/env/config" },
        .{ .key = "DOT_STATE_DIR", .value = "/env/state" },
        .{ .key = "DOT_RUNTIME_DIR", .value = "/env/run" },
        .{ .key = "XDG_STATE_HOME", .value = "/xdg/state" },
        .{ .key = "XDG_RUNTIME_DIR", .value = "/xdg/run" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    const config_dir = "/opt/config";
    const state_dir = "/opt/state";
    const runtime_dir = "/opt/run";
    const roots = try lib.resolve(std.testing.allocator, &env, .{
        .config_dir = config_dir,
        .state_dir = state_dir,
        .runtime_dir = runtime_dir,
    });
    defer {
        std.testing.allocator.free(roots.config);
        std.testing.allocator.free(roots.state);
        // runtime aliases state when no runtime root is set
        if (roots.runtime.ptr != roots.state.ptr) std.testing.allocator.free(roots.runtime);
    }

    try std.testing.expectEqualStrings(config_dir, roots.config);
    try std.testing.expectEqualStrings(state_dir, roots.state);
    try std.testing.expectEqualStrings(runtime_dir, roots.runtime);
}

test "DOT_CONFIG_DIR is recognised" {
    const config_dir = "/dot/config";
    const state_dir = "/dot/state";
    const runtime_dir = "/dot/run";
    var env = try makeEnv(&.{
        .{ .key = "DOT_CONFIG_DIR", .value = config_dir },
        .{ .key = "DOT_STATE_DIR", .value = state_dir },
        .{ .key = "DOT_RUNTIME_DIR", .value = runtime_dir },
    });
    defer env.deinit();

    const roots = try lib.resolve(std.testing.allocator, &env, .{});
    defer {
        std.testing.allocator.free(roots.config);
        std.testing.allocator.free(roots.state);
        // runtime aliases state when no runtime root is set
        if (roots.runtime.ptr != roots.state.ptr) std.testing.allocator.free(roots.runtime);
    }

    try std.testing.expectEqualStrings(config_dir, roots.config);
}

test "DOT_* takes precedence over XDG_*" {
    const state_dir = "/dot/state";
    const runtime_dir = "/dot/run";
    var env = try makeEnv(&.{
        .{ .key = "DOT_STATE_DIR", .value = state_dir },
        .{ .key = "DOT_RUNTIME_DIR", .value = runtime_dir },
        .{ .key = "XDG_STATE_HOME", .value = "/xdg/state" },
        .{ .key = "XDG_RUNTIME_DIR", .value = "/xdg/run" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    const roots = try lib.resolve(std.testing.allocator, &env, .{});
    defer {
        std.testing.allocator.free(roots.config);
        std.testing.allocator.free(roots.state);
        // runtime aliases state when no runtime root is set
        if (roots.runtime.ptr != roots.state.ptr) std.testing.allocator.free(roots.runtime);
    }

    try std.testing.expectEqualStrings(state_dir, roots.state);
    try std.testing.expectEqualStrings(runtime_dir, roots.runtime);
}

test "XDG_* is correctly joined with fixed dot subdir" {
    var env = try makeEnv(&.{
        .{ .key = "XDG_STATE_HOME", .value = "/xdg/state" },
        .{ .key = "XDG_RUNTIME_DIR", .value = "/xdg/run" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    const roots = try lib.resolve(std.testing.allocator, &env, .{});
    defer {
        std.testing.allocator.free(roots.config);
        std.testing.allocator.free(roots.state);
        // runtime aliases state when no runtime root is set
        if (roots.runtime.ptr != roots.state.ptr) std.testing.allocator.free(roots.runtime);
    }

    try std.testing.expectEqualStrings("/xdg/state/dot", roots.state);
    try std.testing.expectEqualStrings("/xdg/run/dot", roots.runtime);
}

test "config & state falls back to using HOME when no other root is available" {
    var env = try makeEnv(&.{
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    const roots = try lib.resolve(std.testing.allocator, &env, .{});
    defer {
        std.testing.allocator.free(roots.config);
        std.testing.allocator.free(roots.state);
    }

    try std.testing.expectEqualStrings("/home/user/.config/dot", roots.config);

    const expected = "/home/user/.local/state/dot";
    try std.testing.expectEqualStrings(expected, roots.state);
    try std.testing.expectEqualStrings(expected, roots.runtime);
}

test "relative XDG_STATE_HOME is rejected" {
    var env = try makeEnv(&.{
        .{ .key = "XDG_STATE_HOME", .value = "state" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{}),
    );
}

test "relative XDG_RUNTIME_DIR is rejected" {
    var env = try makeEnv(&.{
        .{ .key = "XDG_STATE_HOME", .value = "/state" },
        .{ .key = "XDG_RUNTIME_DIR", .value = "run" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{}),
    );
}

test "relative DOT_STATE_DIR is rejected" {
    var env = try makeEnv(&.{
        .{ .key = "DOT_STATE_DIR", .value = "state" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{}),
    );
}

test "relative DOT_RUNTIME_DIR is rejected" {
    var env = try makeEnv(&.{
        .{ .key = "DOT_STATE_DIR", .value = "/state" },
        .{ .key = "DOT_RUNTIME_DIR", .value = "run" },
        .{ .key = "HOME", .value = "/home/user" },
    });
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{}),
    );
}

test "relative config explicit option is rejected" {
    var env = try makeEnv(&.{});
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{
            .config_dir = "config",
        }),
    );
}

test "relative state explicit option is rejected" {
    var env = try makeEnv(&.{});
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{
            .config_dir = "/config",
            .state_dir = "state",
        }),
    );
}

test "relative runtime explicit option is rejected" {
    var env = try makeEnv(&.{});
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{
            .config_dir = "/config",
            .state_dir = "/state",
            .runtime_dir = "run",
        }),
    );
}

test "relative HOME is rejected" {
    var env = try makeEnv(&.{
        .{ .key = "HOME", .value = "home" },
    });
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.PathNotAbsolute,
        lib.resolve(std.testing.allocator, &env, .{}),
    );
}

test "missing HOME is reported when no state & config root is available" {
    var env = try makeEnv(&.{});
    defer env.deinit();

    try std.testing.expectError(
        contract.ResolveError.HomeNotFound,
        lib.resolve(std.testing.allocator, &env, .{}),
    );
}

// ===============================
// ensure
// ===============================
const EnsureTest = struct {
    tmp: std.testing.TmpDir,

    pub fn init() EnsureTest {
        return .{
            .tmp = std.testing.tmpDir(.{}),
        };
    }

    pub fn deinit(self: *EnsureTest) void {
        self.tmp.cleanup();
    }

    pub fn path(self: *const EnsureTest, p: []const u8) ![]u8 {
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const len = try self.tmp.dir.realPath(std.testing.io, &buffer);
        const root: []u8 = try std.testing.allocator.dupe(u8, buffer[0..len]);
        defer std.testing.allocator.free(root);
        return try std.fs.path.join(std.testing.allocator, &.{ root, p });
    }
};

fn expectDirPermissions(dir: []const u8) !void {
    const stat = try std.Io.Dir.statFile(.cwd(), std.testing.io, dir, .{ .follow_symlinks = false });
    try std.testing.expectEqual(std.Io.File.Kind.directory, stat.kind);
    try std.testing.expectEqual(lib.dirPermissions().toMode(), stat.permissions.toMode() & 0o777);
}

test "ensure creates directory with correct permissions" {
    const io = std.testing.io;

    var case = EnsureTest.init();
    defer case.deinit();

    const state_dir = try case.path("state");
    defer std.testing.allocator.free(state_dir);

    try lib.ensure(io, state_dir);
    try expectDirPermissions(state_dir);
}

test "ensure is idempotent" {
    const io = std.testing.io;

    var case = EnsureTest.init();
    defer case.deinit();

    const state_dir = try case.path("state");
    defer std.testing.allocator.free(state_dir);

    try lib.ensure(io, state_dir);
    try lib.ensure(io, state_dir);
    try expectDirPermissions(state_dir);
}

test "ensure rejects file at dir path" {
    const io = std.testing.io;

    var case = EnsureTest.init();
    defer case.deinit();

    const filepath = try case.path("state");
    defer std.testing.allocator.free(filepath);

    try std.Io.Dir.writeFile(.cwd(), io, .{
        .sub_path = filepath,
        .data = "not a directory",
    });

    try std.testing.expectError(
        contract.EnsureError.NotADirectory,
        lib.ensure(io, filepath),
    );
}

test "ensure rejects a symlink" {
    const io = std.testing.io;

    var case = EnsureTest.init();
    defer case.deinit();

    const dir = try case.path("state");
    defer std.testing.allocator.free(dir);

    const sym = try case.path("sym");
    defer std.testing.allocator.free(sym);

    try std.Io.Dir.createDirPath(.cwd(), io, dir);
    try std.Io.Dir.symLink(.cwd(), io, dir, sym, .{ .is_directory = true });

    try std.testing.expectError(
        contract.EnsureError.SymlinkNotAllowed,
        lib.ensure(io, sym),
    );
}

test "ensure rejects existing dir with group or other bits" {
    const io = std.testing.io;

    var case = EnsureTest.init();
    defer case.deinit();

    const path = try case.path("state");
    defer std.testing.allocator.free(path);

    try std.Io.Dir.createDirPath(.cwd(), io, path);
    var dir = try std.Io.Dir.openDirAbsolute(io, path, .{ .iterate = true });
    errdefer dir.close(io);
    try dir.setPermissions(io, std.Io.File.Permissions.fromMode(0o755));
    dir.close(io);

    try std.testing.expectError(
        contract.EnsureError.InsecureDirectory,
        lib.ensure(io, path),
    );
}
