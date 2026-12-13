//! Length-prefixed framing over an IPC connection.
//!
//! Frame layout: `[u32 big-endian payload length][payload bytes]`.
//! One frame uses one deadline so a peer cannot keep a frame alive by
//! trickling bytes.

const std = @import("std");
const platform = @import("../platform/root.zig");
const protocol = @import("protocol.zig");

pub const header_len: usize = 4;
pub const max_payload_len: usize = protocol.max_payload_len;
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

pub const ReadError = error{
    UnsupportedOS,
    EmptyFrame,
    FrameTooLarge,
    EndOfStream,
    Timeout,
    TimeoutUnsupported,
    ConnectionReset,
    SystemResources,
    AccessDenied,
    NetworkDown,
    Unexpected,
    OutOfMemory,
} || std.Io.Cancelable;

pub const WriteError = error{
    UnsupportedOS,
    InvalidFrame,
    Timeout,
    TimeoutUnsupported,
    BrokenPipe,
    ConnectionReset,
    SystemResources,
    Unexpected,
} || std.Io.Cancelable;

/// Reads one frame. The returned slice is owned by `allocator`.
pub fn read(
    conn: *platform.Ipc.Connection,
    allocator: std.mem.Allocator,
    deadline: Deadline,
) ReadError![]u8 {
    var header: [header_len]u8 = undefined;
    try conn.readExact(&header, deadline.timeout());

    const payload_len = std.mem.readInt(u32, &header, .big);
    if (payload_len == 0) return error.EmptyFrame;
    if (payload_len > max_payload_len) return error.FrameTooLarge;

    const payload = try allocator.alloc(u8, payload_len);
    errdefer allocator.free(payload);
    try conn.readExact(payload, deadline.timeout());
    return payload;
}

/// Writes one frame. An empty or oversized payload is rejected before any
/// bytes reach the stream.
pub fn write(
    conn: *platform.Ipc.Connection,
    payload: []const u8,
    deadline: Deadline,
) WriteError!void {
    if (payload.len == 0 or payload.len > max_payload_len) return error.InvalidFrame;

    var header: [header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, @intCast(payload.len), .big);

    const timeout = deadline.timeout();
    try conn.writeAll(&header, timeout);
    try conn.writeAll(payload, timeout);
}

test {
    std.testing.refAllDecls(@import("frame.test.zig"));
}
