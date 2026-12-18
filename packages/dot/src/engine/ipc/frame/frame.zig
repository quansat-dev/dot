const std = @import("std");

const ipc = @import("engine").ipc;

pub const header_len: usize = 4;
pub const max_payload_len: usize = ipc.protocol.max_payload_len;
pub const max_frame_len: usize = header_len + max_payload_len;

pub const Deadline = struct {
    at: std.Io.Clock.Timestamp,

    pub fn in(io: std.Io, milliseconds: u32) Deadline {
        const nanoseconds: i96 = @as(i96, milliseconds) * std.time.ns_per_ms;
        return .{ .at = .fromNow(io, .{
            .clock = .awake,
            .raw = std.Io.Duration.fromNanoseconds(nanoseconds),
        }) };
    }

    pub fn timeout(self: Deadline) std.Io.Timeout {
        return .{ .deadline = self.at };
    }
};

// ===============================================================================
// READ
// ===============================================================================
/// Reads from the connection exactly the number of bytes equal to
/// the length of the given buf
pub fn readBuf(
    conn: *ipc.Connection,
    buf: []u8,
    timeout: std.Io.Timeout,
) ReadError!void {
    var index: usize = 0;
    while (index < buf.len) {
        const n = try conn.read(buf[index..], timeout);
        if (n == 0) return error.EndOfStream;
        index += n;
    }
}

pub const ReadError = error{
    EmptyFrame,
    FrameTooLarge,
    EndOfStream,
} || std.mem.Allocator.Error || ipc.Connection.ReadError || std.Io.Cancelable;

/// Reads a single frame. The returned slice is owned by `allocator`
pub fn read(
    conn: *ipc.Connection,
    allocator: std.mem.Allocator,
    deadline: Deadline,
) ReadError![]u8 {
    var header: [header_len]u8 = undefined;
    try readBuf(conn, &header, deadline.timeout());

    const payload_len = std.mem.readInt(u32, &header, .big);
    if (payload_len == 0) return ReadError.EmptyFrame;
    if (payload_len > max_payload_len) return ReadError.FrameTooLarge;

    const payload = try allocator.alloc(u8, payload_len);
    errdefer allocator.free(payload);
    try readBuf(conn, payload, deadline.timeout());
    return payload;
}

// ===============================================================================
// WRITE
// ===============================================================================
pub const WriteError = error{
    FrameEmpty,
    FrameTooLarge,
} || ipc.Connection.WriteError || std.Io.Cancelable;

/// Writes a single frame. An empty or oversized payload is rejected
/// before any bytes reach the stream.
pub fn write(
    conn: *ipc.Connection,
    payload: []const u8,
    deadline: Deadline,
) WriteError!void {
    if (payload.len == 0) return WriteError.FrameEmpty;
    if (payload.len > max_payload_len) return WriteError.FrameTooLarge;

    var header: [header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, @intCast(payload.len), .big);

    const timeout = deadline.timeout();
    try conn.write(&header, timeout);
    try conn.write(payload, timeout);
}

test {
    std.testing.refAllDecls(@import("frame.test.zig"));
}
