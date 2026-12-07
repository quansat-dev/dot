//! Thread-safe backend-to-engine event queue
//!
//! Backend -> Queue <- Engine

const std = @import("std");
const shared = @import("engine").lib.shared;

pub const Queue = struct {
    pub const default_capacity = 1024;
    pub const InitOptions = struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        capacity: usize = default_capacity,
    };

    allocator: std.mem.Allocator,
    io: std.Io,
    buffer: []shared.Event,
    queue: std.Io.Queue(shared.Event),
    wake: std.Io.Event = .unset,

    pub fn init(options: InitOptions) !Queue {
        const buffer = try options.allocator.alloc(shared.Event, options.capacity);
        errdefer options.allocator.free(buffer);

        return .{
            .allocator = options.allocator,
            .io = options.io,
            .buffer = buffer,
            .queue = .init(buffer),
        };
    }

    pub fn deinit(self: *Queue) void {
        self.queue.close(self.io);
        self.allocator.free(self.buffer);
        self.* = undefined;
    }

    /// Called from backend thread; if queue is full, drop event
    pub fn push(self: *Queue, event: shared.Event) void {
        _ = self.queue.putUncancelable(self.io, &.{event}, 0) catch return;
        self.wake.set(self.io);
    }

    /// Called from engine thread; return null if queue is empty.
    pub fn pop(self: *Queue) ?shared.Event {
        var one: [1]shared.Event = undefined;
        const n = self.queue.getUncancelable(self.io, &one, 0) catch return null;
        if (n == 0) return null;
        return one[0];
    }

    /// Blocks until an event is pushed or the timeout expires;
    /// Caller must drain the queue after this returns.
    pub fn wait(self: *Queue, timeout: std.Io.Timeout) !void {
        self.wake.waitTimeout(self.io, timeout) catch |err| switch (err) {
            error.Timeout => {},
            error.Canceled => |e| return e,
        };
        self.wake.reset();
    }

    /// Wakes up without enqueueing an event
    pub fn awaken(self: *Queue) void {
        self.wake.set(self.io);
    }
};

// =====================
// TESTS
// =====================

fn testEvent(ms: u64) shared.Event {
    return .{
        .key = .{
            .meta = .{
                .app = null,
                .time = shared.Timestamp.at(ms),
            },
            .detail = .{
                .code = .KeyA,
            },
        },
    };
}

test "Queue preserves event order" {
    var io_impl = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer io_impl.deinit();

    var queue = try Queue.init(.{ .allocator = std.testing.allocator, .io = io_impl.io(), .capacity = 4 });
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
    var io_impl = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer io_impl.deinit();

    var queue = try Queue.init(.{ .allocator = std.testing.allocator, .io = io_impl.io(), .capacity = 1 });
    defer queue.deinit();

    queue.push(testEvent(1));
    queue.push(testEvent(2));

    try std.testing.expectEqual(testEvent(1), queue.pop().?);
    try std.testing.expectEqual(null, queue.pop());
}
