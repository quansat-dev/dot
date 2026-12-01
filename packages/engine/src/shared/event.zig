const std = @import("std");

const shared = struct {
    pub const app = @import("app.zig");
    pub const time = @import("time.zig");
};

pub const EventMetadata = struct {
    app: ?shared.app.App,
    time: shared.time.Timestamp,
};

pub const KeyboardEvent = struct {
    meta: EventMetadata,
    detail: struct {
        action: enum { press, release },
        code: u32,
    },
};

pub const PointerClickEvent = struct {
    meta: EventMetadata,
    detail: struct {
        action: enum { press, release },
        button: u32,
        x: i32,
        y: i32,
    },
};

pub const PointerMotionEvent = struct {
    meta: EventMetadata,
    detail: struct {
        x: i32,
        y: i32,
    },
};

pub const Event = union(enum) {
    key: KeyboardEvent,
    click: PointerClickEvent,
    motion: PointerMotionEvent,

    pub fn meta(self: *const Event) EventMetadata {
        return switch (self.*) {
            inline else => |e| e.meta,
        };
    }

    pub fn asKeyPress(self: *const Event) ?KeyboardEvent {
        return switch (self.*) {
            .key => |k| if (k.detail.action == .press) k else null,
            else => null,
        };
    }
};

fn initTestMeta() EventMetadata {
    var io_impl = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer io_impl.deinit();
    const io = io_impl.io();
    return .{
        .app = shared.app.App.init(),
        .time = shared.time.Timestamp.now(io),
    };
}

test ".asKeyPress correctly classifies keypress event" {
    const meta = initTestMeta();

    var event: Event = .{
        .key = .{
            .meta = meta,
            .detail = .{
                .action = .press,
                .code = 30,
            },
        },
    };
    try std.testing.expectEqual(event.key, event.asKeyPress());
    event.key.detail.action = .release;
    try std.testing.expect(event.asKeyPress() == null);

    event = .{
        .click = .{
            .meta = meta,
            .detail = .{
                .action = .release,
                .button = 0,
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expect(event.asKeyPress() == null);
    event.click.detail.action = .press;
    try std.testing.expect(event.asKeyPress() == null);

    event = .{
        .motion = .{
            .meta = meta,
            .detail = .{
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expect(event.asKeyPress() == null);
}

test ".meta correctly returns event metadata" {
    const meta = initTestMeta();

    var event: Event = .{
        .key = .{
            .meta = meta,
            .detail = .{
                .action = .press,
                .code = 30,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());

    event = .{
        .click = .{
            .meta = meta,
            .detail = .{
                .action = .release,
                .button = 0,
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());

    event = .{
        .motion = .{
            .meta = meta,
            .detail = .{
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());
}
