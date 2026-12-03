const std = @import("std");

const shared = struct {
    pub const app = @import("app.zig");
    pub const key = @import("key.zig");
    pub const time = @import("time.zig");
};

pub const Event = union(enum) {
    pub const Type = std.meta.Tag(Event);
    pub const Metadata = struct {
        app: ?shared.app.App,
        time: shared.time.Timestamp,
    };

    pub const KeyboardEvent = struct {
        meta: Metadata,
        detail: struct {
            code: shared.key.Code,
        },
    };

    pub const PointerClickEvent = struct {
        meta: Metadata,
        detail: struct {
            button: u32,
            x: i32,
            y: i32,
        },
    };

    pub const PointerMotionEvent = struct {
        meta: Metadata,
        detail: struct {
            x: i32,
            y: i32,
        },
    };

    key: KeyboardEvent,
    click: PointerClickEvent,
    motion: PointerMotionEvent,

    pub fn meta(self: *const Event) Metadata {
        return switch (self.*) {
            inline else => |e| e.meta,
        };
    }

    pub fn as(self: *const Event, comptime event_type: Type) ?@FieldType(Event, @tagName(event_type)) {
        return switch (self.*) {
            inline else => |e, tag| if (tag == event_type) e else null,
        };
    }
};

// ==================
// TESTS
// ==================

fn initTestMeta() Event.Metadata {
    var io_impl = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer io_impl.deinit();
    const io = io_impl.io();
    return .{
        .app = shared.app.App.init(),
        .time = shared.time.Timestamp.now(io),
    };
}

test ".as correctly classifies events" {
    const meta = initTestMeta();

    var event: Event = .{
        .key = .{
            .meta = meta,
            .detail = .{
                .code = .Escape,
            },
        },
    };
    try std.testing.expectEqual(event.key, event.as(.key));
    try std.testing.expectEqual(null, event.as(.click));
    try std.testing.expectEqual(null, event.as(.motion));

    event = .{
        .click = .{
            .meta = meta,
            .detail = .{
                .button = 0,
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(null, event.as(.key));
    try std.testing.expectEqual(event.click, event.as(.click));
    try std.testing.expectEqual(null, event.as(.motion));

    event = .{
        .motion = .{
            .meta = meta,
            .detail = .{
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(null, event.as(.key));
    try std.testing.expectEqual(null, event.as(.click));
    try std.testing.expectEqual(event.motion, event.as(.motion));
}

test ".meta correctly returns event metadata" {
    const meta = initTestMeta();

    var event: Event = .{
        .key = .{
            .meta = meta,
            .detail = .{
                .code = .Escape,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());

    event = .{
        .click = .{
            .meta = meta,
            .detail = .{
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
