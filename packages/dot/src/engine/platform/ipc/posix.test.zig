const std = @import("std");
const ipc = @import("posix.zig");
const contract = @import("contract.zig");

const Fixture = struct {
    allocator: std.mem.Allocator,
    dir: []u8,
    socket: []u8,

    fn init() !Fixture {
        const io = std.testing.io;
        const allocator = std.testing.allocator;

        var random: [8]u8 = undefined;
        io.random(&random);
        const tag = std.mem.readInt(u64, &random, .little);

        const dir = try std.fmt.allocPrint(allocator, "/tmp/dot-ipc-{x}", .{tag});
        errdefer allocator.free(dir);
        try std.Io.Dir.createDirPath(.cwd(), io, dir);
        try std.Io.Dir.setFilePermissions(.cwd(), io, dir, std.Io.File.Permissions.fromMode(0o700), .{});

        const socket = try std.fs.path.join(allocator, &.{ dir, "e.sock" });
        return .{ .allocator = allocator, .dir = dir, .socket = socket };
    }

    fn deinit(self: *Fixture) void {
        std.Io.Dir.deleteTree(.cwd(), std.testing.io, self.dir) catch {};
        self.allocator.free(self.socket);
        self.allocator.free(self.dir);
    }

    fn address(self: *const Fixture) contract.Address {
        return self.socket;
    }
};

fn timeout(milliseconds: u32) std.Io.Timeout {
    return .{ .duration = .{
        .clock = .awake,
        .raw = std.Io.Duration.fromNanoseconds(@as(i96, milliseconds) * std.time.ns_per_ms),
    } };
}

test "bind creates a private socket" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var listener = try ipc.Listener.bind(io, fixture.address());
    defer listener.deinit();

    const stat = try std.Io.Dir.statFile(.cwd(), io, fixture.socket, .{ .follow_symlinks = false });
    try std.testing.expectEqual(std.Io.File.Kind.unix_domain_socket, stat.kind);
    try std.testing.expectEqual(@as(u32, 0o600), stat.permissions.toMode() & 0o777);
}

test "deinit removes the socket path" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var listener = try ipc.Listener.bind(io, fixture.address());
    const path = listener.path();
    try std.testing.expectEqualStrings(fixture.socket, path);
    listener.deinit();

    try std.testing.expectError(
        error.FileNotFound,
        std.Io.Dir.statFile(.cwd(), io, fixture.socket, .{ .follow_symlinks = false }),
    );
}

test "bind recovers a stale socket" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    const address = try std.Io.net.UnixAddress.init(fixture.socket);
    var raw = try address.listen(io, .{});
    raw.deinit(io); // leaves the socket file behind

    var listener = try ipc.Listener.bind(io, fixture.address());
    defer listener.deinit();

    var client = try ipc.connect(io, fixture.address());
    defer client.close();
    var accepted = try listener.accept();
    defer accepted.close();
}

test "bind refuses a live socket" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var listener = try ipc.Listener.bind(io, fixture.address());
    defer listener.deinit();

    try std.testing.expectError(
        contract.BindError.AddressInUse,
        ipc.Listener.bind(io, fixture.address()),
    );
}

test "bind refuses a regular file at the socket path" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    try std.Io.Dir.writeFile(.cwd(), io, .{
        .sub_path = fixture.socket,
        .data = "not a socket",
    });

    try std.testing.expectError(
        contract.BindError.AddressNotSocket,
        ipc.Listener.bind(io, fixture.address()),
    );

    const stat = try std.Io.Dir.statFile(.cwd(), io, fixture.socket, .{ .follow_symlinks = false });
    try std.testing.expectEqual(std.Io.File.Kind.file, stat.kind);
}

test "bind requires a private parent directory" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    try std.Io.Dir.setFilePermissions(.cwd(), io, fixture.dir, std.Io.File.Permissions.fromMode(0o755), .{});

    try std.testing.expectError(
        contract.BindError.InsecureDirectory,
        ipc.Listener.bind(io, fixture.address()),
    );
}

test "oversized paths are rejected before filesystem access" {
    const io = std.testing.io;

    var buf: [200]u8 = undefined;
    @memset(&buf, 'a');
    buf[0] = '/';

    try std.testing.expectError(
        contract.BindError.PathTooLong,
        ipc.Listener.bind(io, &buf),
    );
    try std.testing.expectError(
        contract.ConnectError.PathTooLong,
        ipc.connect(io, &buf),
    );
}

test "connect reports a missing socket" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    try std.testing.expectError(
        contract.ConnectError.FileNotFound,
        ipc.connect(io, fixture.address()),
    );
}

test "read deadline expires while the peer is silent" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var listener = try ipc.Listener.bind(io, fixture.address());
    defer listener.deinit();

    var client = try ipc.connect(io, fixture.address());
    defer client.close();
    var server = try listener.accept();
    defer server.close();

    var buf: [1]u8 = undefined;
    try std.testing.expectError(
        contract.ReadError.Timeout,
        server.readExact(&buf, timeout(50)),
    );
}

test "interrupt wakes a blocked accept" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var listener = try ipc.Listener.bind(io, fixture.address());
    defer listener.deinit();

    const Context = struct {
        listener: *ipc.Listener,
        err: ?anyerror = null,

        fn run(self: *@This()) void {
            _ = self.listener.accept() catch |err| {
                self.err = err;
                return;
            };
            self.err = error.UnexpectedConnection;
        }
    };

    var context: Context = .{ .listener = &listener };
    const thread = try std.Thread.spawn(.{}, Context.run, .{&context});
    listener.interrupt();
    thread.join();

    try std.testing.expectEqual(@as(?anyerror, contract.AcceptError.Closed), context.err);
}

test "concurrent connections exchange bytes independently" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var listener = try ipc.Listener.bind(io, fixture.address());
    defer listener.deinit();

    var first = try ipc.connect(io, fixture.address());
    defer first.close();
    var second = try ipc.connect(io, fixture.address());
    defer second.close();

    var accepted_first = try listener.accept();
    defer accepted_first.close();
    var accepted_second = try listener.accept();
    defer accepted_second.close();

    try first.writeAll("one", timeout(100));
    try second.writeAll("two", timeout(100));

    var buf: [3]u8 = undefined;
    try accepted_first.readExact(&buf, timeout(100));
    try std.testing.expectEqualStrings("one", &buf);
    try accepted_second.readExact(&buf, timeout(100));
    try std.testing.expectEqualStrings("two", &buf);
}
