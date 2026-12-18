const std = @import("std");
const lib = @import("queue.zig");
const engine = @import("engine");

const allocator = std.testing.allocator;
const io = std.testing.io;

fn testEvent(ms: u64) engine.Event {
    return .{
        .key = .{
            .meta = .{
                .app = null,
                .time = engine.Timestamp.at(ms),
            },
            .detail = .{
                .code = .KeyA,
            },
        },
    };
}

test "Queue preserves event order" {
    var queue = try lib.Queue.init(.{ .allocator = allocator, .io = io, .capacity = 4 });
    defer queue.deinit();

    const first = testEvent(1);
    const second = testEvent(2);

    queue.push(first);
    queue.push(second);

    try std.testing.expectEqual(first, queue.pop().?);
    try std.testing.expectEqual(second, queue.pop().?);
    try std.testing.expectEqual(null, queue.pop());
}

test "Queue drops events instead of blocking when full" {
    var queue = try lib.Queue.init(.{ .allocator = allocator, .io = io, .capacity = 1 });
    defer queue.deinit();

    queue.push(testEvent(1));
    queue.push(testEvent(2));

    try std.testing.expectEqual(testEvent(1), queue.pop().?);
    try std.testing.expectEqual(null, queue.pop());
}
