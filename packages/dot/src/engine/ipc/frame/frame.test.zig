const std = @import("std");

const lib = @import("frame.zig");
const ipc = @import("engine").ipc;

const io = std.testing.io;
const allocator = std.testing.allocator;

// ===============================
// TEST SETUP & UTILITIES
// ===============================
const Fixture = struct {
    tmp: std.testing.TmpDir,
    listener: ipc.Listener,
    address: []u8,

    fn init() !Fixture {
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();

        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const len = try tmp.dir.realPath(io, &buffer);
        const tmp_path = buffer[0..len];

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
        errdefer allocator.free(socket);

        var listener = try ipc.Listener.init(io, socket);
        errdefer listener.deinit();

        return .{ .tmp = tmp, .listener = listener, .address = socket };
    }

    fn deinit(self: *Fixture) void {
        self.listener.deinit();
        self.tmp.cleanup();
        allocator.free(self.address);
    }

    fn accept(self: *Fixture) !ipc.Connection {
        return self.listener.accept();
    }
};

fn writeHeader(
    conn: *ipc.Connection,
    payload_len: u32,
    timeout: std.Io.Timeout,
) !void {
    var header: [lib.header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, payload_len, .big);
    try conn.write(&header, timeout);
}

// ===============================
// ACTUAL TEST CASES
// ===============================
test "writes and reads a frame" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    var peer = try fixture.accept();
    defer peer.close();

    const deadline = lib.Deadline.in(io, 1_000);
    const payload = "ping";

    try lib.write(&conn, payload, deadline);

    var header: [lib.header_len]u8 = undefined;
    try lib.readBuf(&peer, &header, deadline.timeout());
    try std.testing.expectEqual(
        @as(u32, payload.len),
        std.mem.readInt(u32, &header, .big),
    );

    var received: [payload.len]u8 = undefined;
    try lib.readBuf(&peer, &received, deadline.timeout());
    try std.testing.expectEqualStrings(payload, &received);

    try writeHeader(&peer, @intCast(payload.len), deadline.timeout());
    try peer.write(payload, deadline.timeout());

    const decoded = try lib.read(&conn, allocator, deadline);
    defer allocator.free(decoded);
    try std.testing.expectEqualStrings(payload, decoded);
}

test "write rejects empty and oversized payloads" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    var peer = try fixture.accept();
    defer peer.close();

    const deadline = lib.Deadline.in(io, 1_000);

    try std.testing.expectError(
        error.FrameEmpty,
        lib.write(&conn, "", deadline),
    );

    const oversized = try allocator.alloc(u8, lib.max_payload_len + 1);
    defer allocator.free(oversized);
    @memset(oversized, 'x');

    try std.testing.expectError(
        error.FrameTooLarge,
        lib.write(&conn, oversized, deadline),
    );
}

test "read rejects empty frame" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    var peer = try fixture.accept();
    defer peer.close();

    const deadline = lib.Deadline.in(io, 1_000);
    try writeHeader(&peer, 0, deadline.timeout());

    try std.testing.expectError(
        error.EmptyFrame,
        lib.read(&conn, allocator, deadline),
    );
}

test "read rejects oversized frame" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    var peer = try fixture.accept();
    defer peer.close();

    const deadline = lib.Deadline.in(io, 1_000);
    try writeHeader(&peer, @intCast(lib.max_payload_len + 1), deadline.timeout());

    try std.testing.expectError(
        error.FrameTooLarge,
        lib.read(&conn, allocator, deadline),
    );
}

test "readBuf reports end of stream on a closed connection" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    {
        const peer = try fixture.accept();
        peer.close();
    }

    var buf: [8]u8 = undefined;
    try std.testing.expectError(
        error.EndOfStream,
        lib.readBuf(&conn, &buf, lib.Deadline.in(io, 1_000).timeout()),
    );
}

test "read frees payload when stream ends mid-frame" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    {
        var peer = try fixture.accept();
        const deadline = lib.Deadline.in(io, 1_000);
        try writeHeader(&peer, 5, deadline.timeout());
        try peer.write("ab", deadline.timeout());
        peer.close();
    }

    try std.testing.expectError(
        error.EndOfStream,
        lib.read(&conn, allocator, lib.Deadline.in(io, 1_000)),
    );
}

test "read times out when no frame arrives" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.Connection.open(io, fixture.address);
    defer conn.close();

    var peer = try fixture.accept();
    defer peer.close();

    try std.testing.expectError(
        error.Timeout,
        lib.read(&conn, allocator, lib.Deadline.in(io, 10)),
    );
}
