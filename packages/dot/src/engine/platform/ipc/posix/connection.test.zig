const std = @import("std");

pub const lib = @import("connection.zig");
pub const contract = @import("engine").lib.platform.IpcContract;

// ===============================
// TEST SETUP & UTILITIES
// ===============================
const Fixture = struct {
    tmp: std.testing.TmpDir,
    server: std.Io.net.Server,
    address: contract.Address,

    fn init() !Fixture {
        const io = std.testing.io;
        const allocator = std.testing.allocator;

        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();

        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const len = try tmp.dir.realPath(io, &buffer);
        const socket = try std.fs.path.join(
            allocator,
            &.{ buffer[0..len], "engine.sock" },
        );
        errdefer allocator.free(socket);

        const unix_address = try std.Io.net.UnixAddress.init(socket);
        var server = try unix_address.listen(io, .{});
        errdefer server.deinit(io);

        try std.Io.Dir.setFilePermissions(
            .cwd(),
            io,
            socket,
            std.Io.File.Permissions.fromMode(0o700),
            .{},
        );

        return .{ .tmp = tmp, .server = server, .address = socket };
    }

    fn deinit(self: *Fixture) void {
        self.server.deinit(std.testing.io);
        self.tmp.cleanup();
        std.testing.allocator.free(self.address);
    }

    fn accept(self: *Fixture) !std.Io.net.Stream {
        return self.server.accept(std.testing.io);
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

fn readBlocking(conn: *lib.Connection) lib.Connection.ReadError!usize {
    var buf: [16]u8 = undefined;
    return conn.read(&buf, .none);
}

// ===============================
// ACTUAL TEST CASES
// ===============================
test "can open and close a connection" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    const conn = try lib.Connection.open(io, fixture.address);
    defer conn.close();

    const peer = try fixture.accept();
    peer.close(io);
}

test "open fails when the socket does not exist" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    try fixture.tmp.dir.deleteFile(io, "engine.sock");

    try std.testing.expectError(
        error.FileNotFound,
        lib.Connection.open(io, fixture.address),
    );
}

test "open rejects an oversized address" {
    const io = std.testing.io;
    const address = @as([std.Io.net.UnixAddress.max_len + 1]u8, @splat('a'));

    try std.testing.expectError(
        error.NameTooLong,
        lib.Connection.open(io, &address),
    );
}

test "can write and read data" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try lib.Connection.open(io, fixture.address);
    defer conn.close();

    const peer = try fixture.accept();
    defer peer.close(io);

    const request = "ping";
    try conn.write(request, timeout(1000));

    var request_buf: [request.len]u8 = undefined;
    var request_bufs = [1][]u8{&request_buf};
    const request_len = try peer.read(io, &request_bufs);
    try std.testing.expectEqualStrings(request, request_buf[0..request_len]);

    var peer_buf: [64]u8 = undefined;
    var peer_writer = peer.writer(io, &peer_buf);
    try peer_writer.interface.writeAll("pong");
    try peer_writer.interface.flush();

    var response_buf: [4]u8 = undefined;
    const response_len = try conn.read(&response_buf, timeout(1000));
    try std.testing.expectEqualStrings("pong", response_buf[0..response_len]);
}

test "read times out when no data is available" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try lib.Connection.open(io, fixture.address);
    defer conn.close();

    const peer = try fixture.accept();
    defer peer.close(io);

    var empty: [0]u8 = .{};
    try std.testing.expectEqual(@as(usize, 0), try conn.read(&empty, timeout(10)));

    var buf: [16]u8 = undefined;
    try std.testing.expectError(error.Timeout, conn.read(&buf, timeout(10)));
}

test "shutdown wakes a blocked reader" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try lib.Connection.open(io, fixture.address);
    defer conn.close();

    const peer = try fixture.accept();
    defer peer.close(io);

    var future = try io.concurrent(readBlocking, .{&conn});
    try timeout(10).sleep(io);

    conn.shutdown();

    const n = try future.await(io);
    try std.testing.expectEqual(@as(usize, 0), n);
}
