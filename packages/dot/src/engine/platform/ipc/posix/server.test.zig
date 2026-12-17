const std = @import("std");

pub const lib = @import("server.zig");
pub const contract = @import("engine").lib.platform.IpcContract;

// ===============================
// TEST SETUP & UTILITIES
// ===============================
const Fixture = struct {
    tmp: std.testing.TmpDir,
    tmp_path: []u8,
    address: []u8,

    fn init() !Fixture {
        const io = std.testing.io;
        const allocator = std.testing.allocator;

        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();

        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const len = try tmp.dir.realPath(io, &buffer);
        const tmp_path = try allocator.dupe(u8, buffer[0..len]);
        errdefer allocator.free(tmp_path);

        try std.Io.Dir.setFilePermissions(
            .cwd(),
            io,
            tmp_path,
            std.Io.File.Permissions.fromMode(0o700),
            .{},
        );

        const socket = try std.fs.path.join(
            allocator,
            &.{ tmp_path, "engine.sock" },
        );

        return .{ .tmp = tmp, .tmp_path = tmp_path, .address = socket };
    }

    fn deinit(self: *Fixture) void {
        self.tmp.cleanup();
        std.testing.allocator.free(self.address);
        std.testing.allocator.free(self.tmp_path);
    }
};

fn timeout(milliseconds: u32) std.Io.Timeout {
    return .{
        .duration = .{
            .clock = .awake,
            .raw = std.Io.Duration.fromNanoseconds(@as(i96, milliseconds) * std.time.ns_per_ms),
        },
    };
}

fn acceptBlocking(server: *lib.Server) !void {
    var conn = try server.accept();
    conn.close();
}

// ===============================
// ACTUAL TEST CASES
// ===============================
test "can init, accept and deinit Server" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var server = try lib.Server.init(io, fixture.address);
    defer server.deinit();

    const ua = try std.Io.net.UnixAddress.init(fixture.address);
    var client = try ua.connect(io);
    defer client.close(io);

    var conn = try server.accept();
    conn.close();

    // Review report #2 bullet 6 ("Minor points"): verify socket permissions.
    const stat = try std.Io.Dir.statFile(.cwd(), io, fixture.address, .{ .follow_symlinks = false });
    try std.testing.expectEqual(std.Io.File.Kind.unix_domain_socket, stat.kind);
    try std.testing.expectEqual(
        @as(std.posix.mode_t, 0o600),
        stat.permissions.toMode() & 0o777,
    );
}

test "init rejects relative and oversized socket paths" {
    const io = std.testing.io;

    try std.testing.expectError(
        error.SocketPathNotAbsolute,
        lib.Server.init(io, "engine.sock"),
    );

    const oversized = @as([std.Io.net.UnixAddress.max_len + 1]u8, @splat('a'));
    try std.testing.expectError(
        error.NameTooLong,
        lib.Server.init(io, &oversized),
    );
}

test "init rejects insecure parent directory" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    try std.Io.Dir.setFilePermissions(
        .cwd(),
        io,
        fixture.tmp_path,
        std.Io.File.Permissions.fromMode(0o755),
        .{},
    );
    defer std.Io.Dir.setFilePermissions(
        .cwd(),
        io,
        fixture.tmp_path,
        std.Io.File.Permissions.fromMode(0o700),
        .{},
    ) catch {};

    try std.testing.expectError(
        error.InsecureSocketParent,
        lib.Server.init(io, fixture.address),
    );
}

test "init rejects non-directory parent" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    const not_dir = try std.fs.path.join(std.testing.allocator, &.{ fixture.tmp_path, "notdir" });
    defer std.testing.allocator.free(not_dir);

    var file = try std.Io.Dir.createFile(.cwd(), io, not_dir, .{});
    file.close(io);

    const address = try std.fs.path.join(std.testing.allocator, &.{ not_dir, "engine.sock" });
    defer std.testing.allocator.free(address);

    try std.testing.expectError(
        error.SocketParentNotDir,
        lib.Server.init(io, address),
    );
}

test "init rejects existing regular file and preserves it" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    {
        var file = try std.Io.Dir.createFile(.cwd(), io, fixture.address, .{});
        defer file.close(io);
        try file.writeStreamingAll(io, "not a socket");
    }

    try std.testing.expectError(
        error.ExistingAddressNotSocket,
        lib.Server.init(io, fixture.address),
    );

    var file = try std.Io.Dir.openFile(.cwd(), io, fixture.address, .{});
    defer file.close(io);
    var buf: [12]u8 = undefined;
    const n = try file.readPositionalAll(io, &buf, 0);
    try std.testing.expectEqualStrings("not a socket", buf[0..n]);
}

test "init returns AddressInUse for a live listener" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var server = try lib.Server.init(io, fixture.address);
    defer server.deinit();

    try std.testing.expectError(
        error.AddressInUse,
        lib.Server.init(io, fixture.address),
    );
}

test "init recovers a stale socket and continues serving" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    // Bound but un-accepting socket path, as left behind after a crash.
    const ua = try std.Io.net.UnixAddress.init(fixture.address);
    var stale = try ua.listen(io, .{});
    stale.deinit(io);

    var server = try lib.Server.init(io, fixture.address);
    defer server.deinit();

    var client = try ua.connect(io);
    defer client.close(io);

    var conn = try server.accept();
    conn.close();
}

test "canceling accept task returns Canceled" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var server = try lib.Server.init(io, fixture.address);
    defer server.deinit();

    var future = try io.concurrent(acceptBlocking, .{&server});
    try timeout(10).sleep(io);

    // Review report #2 bullet 4 ("Stale accept documentation after removing
    // interrupt"): task cancellation is the supported wake-up path.
    const result = future.cancel(io);
    try std.testing.expectError(error.Canceled, result);
}
