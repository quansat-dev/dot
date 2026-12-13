const std = @import("std");
const frame = @import("frame.zig");
const ipc = @import("../platform/ipc/root.zig");

const allocator = std.testing.allocator;

const Fixture = struct {
    dir: []u8,
    socket: []u8,

    fn init() !Fixture {
        const io = std.testing.io;

        var random: [8]u8 = undefined;
        io.random(&random);
        const tag = std.mem.readInt(u64, &random, .little);

        const dir = try std.fmt.allocPrint(allocator, "/tmp/dot-frame-{x}", .{tag});
        errdefer allocator.free(dir);
        try std.Io.Dir.createDirPath(.cwd(), io, dir);
        try std.Io.Dir.setFilePermissions(.cwd(), io, dir, std.Io.File.Permissions.fromMode(0o700), .{});

        const socket = try std.fs.path.join(allocator, &.{ dir, "e.sock" });
        return .{ .dir = dir, .socket = socket };
    }

    fn deinit(self: *Fixture) void {
        std.Io.Dir.deleteTree(.cwd(), std.testing.io, self.dir) catch {};
        allocator.free(self.socket);
        allocator.free(self.dir);
    }

    fn address(self: *const Fixture) ipc.Address {
        return self.socket;
    }
};

const Pair = struct {
    fixture: Fixture,
    listener: ipc.Listener,
    client: ipc.Connection,
    server: ipc.Connection,

    fn init() !Pair {
        const io = std.testing.io;

        var fixture = try Fixture.init();
        errdefer fixture.deinit();

        var listener = try ipc.Listener.bind(io, fixture.address());
        errdefer listener.deinit();

        var client = try ipc.connect(io, fixture.address());
        errdefer client.close();

        const server = try listener.accept();

        return .{
            .fixture = fixture,
            .listener = listener,
            .client = client,
            .server = server,
        };
    }

    fn deinit(self: *Pair) void {
        self.server.close();
        self.client.close();
        self.listener.deinit();
        self.fixture.deinit();
    }
};

fn deadline(milliseconds: u32) frame.Deadline {
    return frame.Deadline.in(std.testing.io, milliseconds);
}

fn msTimeout(milliseconds: u32) std.Io.Timeout {
    return .{ .duration = .{
        .clock = .awake,
        .raw = std.Io.Duration.fromNanoseconds(@as(i96, milliseconds) * std.time.ns_per_ms),
    } };
}

test "frame round-trips a payload" {
    var pair = try Pair.init();
    defer pair.deinit();

    try frame.write(&pair.client, "hello frame", deadline(100));
    const payload = try frame.read(&pair.server, allocator, deadline(100));
    defer allocator.free(payload);

    try std.testing.expectEqualStrings("hello frame", payload);
}

test "multiple frames arrive in order" {
    var pair = try Pair.init();
    defer pair.deinit();

    try frame.write(&pair.client, "first", deadline(100));
    try frame.write(&pair.client, "second", deadline(100));

    const first = try frame.read(&pair.server, allocator, deadline(100));
    defer allocator.free(first);
    const second = try frame.read(&pair.server, allocator, deadline(100));
    defer allocator.free(second);

    try std.testing.expectEqualStrings("first", first);
    try std.testing.expectEqualStrings("second", second);
}

test "zero-length frames are rejected" {
    var pair = try Pair.init();
    defer pair.deinit();

    var header: [frame.header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, 0, .big);
    try pair.client.writeAll(&header, msTimeout(100));

    try std.testing.expectError(
        frame.ReadError.EmptyFrame,
        frame.read(&pair.server, allocator, deadline(100)),
    );
}

test "oversized frames are rejected from the header" {
    var pair = try Pair.init();
    defer pair.deinit();

    var header: [frame.header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, frame.max_payload_len + 1, .big);
    try pair.client.writeAll(&header, msTimeout(100));

    try std.testing.expectError(
        frame.ReadError.FrameTooLarge,
        frame.read(&pair.server, allocator, deadline(100)),
    );
}

test "truncated header reports end of stream" {
    var pair = try Pair.init();
    defer pair.deinit();

    try pair.client.writeAll("\x00\x00", msTimeout(100));
    pair.client.shutdown();

    try std.testing.expectError(
        frame.ReadError.EndOfStream,
        frame.read(&pair.server, allocator, deadline(100)),
    );
}

test "truncated payload reports end of stream" {
    var pair = try Pair.init();
    defer pair.deinit();

    var header: [frame.header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, 10, .big);
    const timeout: std.Io.Timeout = msTimeout(100);
    try pair.client.writeAll(&header, timeout);
    try pair.client.writeAll("abc", timeout);
    pair.client.shutdown();

    try std.testing.expectError(
        frame.ReadError.EndOfStream,
        frame.read(&pair.server, allocator, deadline(100)),
    );
}

test "a trickled payload times out under one deadline" {
    var pair = try Pair.init();
    defer pair.deinit();

    var header: [frame.header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, 4, .big);
    const timeout: std.Io.Timeout = msTimeout(100);
    try pair.client.writeAll(&header, timeout);
    try pair.client.writeAll("ab", timeout);

    try std.testing.expectError(
        frame.ReadError.Timeout,
        frame.read(&pair.server, allocator, deadline(100)),
    );
}

test "write rejects empty and oversized payloads" {
    var pair = try Pair.init();
    defer pair.deinit();

    try std.testing.expectError(
        frame.WriteError.InvalidFrame,
        frame.write(&pair.client, "", deadline(100)),
    );

    const too_large = try allocator.alloc(u8, frame.max_payload_len + 1);
    defer allocator.free(too_large);
    @memset(too_large, 'a');

    try std.testing.expectError(
        frame.WriteError.InvalidFrame,
        frame.write(&pair.client, too_large, deadline(100)),
    );

    try frame.write(&pair.client, "still aligned", deadline(100));
    const payload = try frame.read(&pair.server, allocator, deadline(100));
    defer allocator.free(payload);
    try std.testing.expectEqualStrings("still aligned", payload);
}
