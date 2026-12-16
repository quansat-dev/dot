const std = @import("std");
const shared = @import("engine").lib.shared;

pub const Event = union(enum) {
    pub const Queue = @import("queue.zig").Queue;
    pub const KeyboardCode = @import("code.zig").KeyboardCode;
    pub const Type = std.meta.Tag(Event);
    pub const Metadata = struct {
        app: ?shared.App,
        time: shared.Timestamp,
    };

    pub const KeyboardEvent = struct {
        meta: Metadata,
        detail: struct {
            code: KeyboardCode,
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

test {
    std.testing.refAllDecls(@import("root.test.zig"));
    std.testing.refAllDecls(@import("code.zig"));
    std.testing.refAllDecls(@import("queue.zig"));
}
