const std = @import("std");

/// Timestamp pair captured once per input event.
///
/// `wall` is Unix epoch time for display/persistence. `awake` is a monotonic
/// clock for idle detection and durations.
pub const Timestamp = struct {
    wall: std.Io.Clock.Timestamp,
    awake: std.Io.Clock.Timestamp,

    pub fn at(ns: i96) Timestamp {
        return .{
            .wall = .{
                .raw = .fromNanoseconds(ns),
                .clock = .real,
            },
            .awake = .{
                .raw = .fromNanoseconds(ns),
                .clock = .awake,
            },
        };
    }

    pub fn now(io: std.Io) Timestamp {
        return .{
            .wall = .now(io, .real),
            .awake = .now(io, .awake),
        };
    }
};

test "Timestamp.now reads real and awake clocks" {
    var io_impl = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer io_impl.deinit();

    const io = io_impl.io();
    const first = Timestamp.now(io);
    const second = Timestamp.now(io);

    try std.testing.expect(first.awake.raw.toNanoseconds() <= second.awake.raw.toNanoseconds());
    try std.testing.expect(first.wall.raw.toMilliseconds() <= second.wall.raw.toMilliseconds());
    try std.testing.expect(first.wall.raw.toMilliseconds() > 1_000_000_000_000);
}
