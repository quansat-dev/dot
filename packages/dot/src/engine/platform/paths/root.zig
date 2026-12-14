const std = @import("std");
const builtin = @import("builtin");
const contract = @import("contract.zig");

const backend = switch (builtin.os.tag) {
    .linux,
    .macos,
    .freebsd,
    .netbsd,
    .openbsd,
    .dragonfly,
    .illumos,
    => @import("posix.zig"),
    else => @import("unsupported.zig"),
};

pub const Paths = struct {
    pub const Options = contract.Options;

    /// Owns every path string below; `deinit` releases them together.
    arena: std.heap.ArenaAllocator,

    config_dir: []const u8,
    /// `<state_root>/dot`
    state_dir: []const u8,
    /// `<runtime_root>/dot`; equals `state_dir` when no runtime root is set.
    runtime_dir: []const u8,

    /// `<state_dir>/engine.log`
    log_path: []const u8,
    /// `<runtime_dir>/engine.lock`
    lock_path: []const u8,
    /// `<runtime_dir>/engine.json`
    identity_path: []const u8,
    /// `<runtime_dir>/engine.sock`
    socket_path: []const u8,

    pub fn resolve(
        allocator: std.mem.Allocator,
        environ: *const std.process.Environ.Map,
        options: Options,
    ) contract.ResolveError!Paths {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const arena_allocator = arena.allocator();

        const roots = try backend.resolve(arena_allocator, environ, options);
        const config_dir = roots.config;
        const state_dir = roots.state;
        const runtime_dir = roots.runtime;

        const log_path = try std.fs.path.join(arena_allocator, &.{ state_dir, contract.log_file });
        const lock_path = try std.fs.path.join(arena_allocator, &.{ runtime_dir, contract.lock_file });
        const identity_path = try std.fs.path.join(arena_allocator, &.{ runtime_dir, contract.identity_file });

        const socket_path = try std.fs.path.join(arena_allocator, &.{ runtime_dir, contract.socket_file });
        try backend.validateSocketPath(socket_path);

        return .{
            .arena = arena,
            .config_dir = config_dir,
            .state_dir = state_dir,
            .runtime_dir = runtime_dir,
            .log_path = log_path,
            .lock_path = lock_path,
            .identity_path = identity_path,
            .socket_path = socket_path,
        };
    }

    pub fn deinit(self: *Paths) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn ensure(self: *const Paths, io: std.Io) contract.EnsureError!void {
        try backend.ensure(io, self.state_dir);
        if (!std.mem.eql(u8, self.state_dir, self.runtime_dir)) {
            try backend.ensure(io, self.runtime_dir);
        }
    }
};

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(backend);
}

test "Paths.resolve reports oversized socket paths" {
    var environ = std.process.Environ.Map.init(std.testing.allocator);
    defer environ.deinit();

    var long_runtime: [121]u8 = undefined;
    long_runtime[0] = '/';
    @memset(long_runtime[1..], 'a');

    try std.testing.expectError(
        contract.ResolveError.SocketPathTooLong,
        Paths.resolve(std.testing.allocator, &environ, .{
            .config_dir = "/config",
            .state_dir = "/state",
            .runtime_dir = long_runtime[0..],
        }),
    );
}
