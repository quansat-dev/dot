const std = @import("std");

pub const time = @import("./time.zig");
pub const state = @import("./state.zig");

pub const Name = struct {
    pub const capacity = 128;

    bytes: [capacity]u8 = undefined,
    len: usize = 0,

    pub fn set(self: *Name, value: []const u8) void {
        const n = @min(value.len, self.bytes.len);
        @memcpy(self.bytes[0..n], value[0..n]);
        self.len = n;
    }

    pub fn slice(self: *const Name) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Action = enum { press, release };

pub const Event = union(enum) {
    key: struct {
        action: Action,
        code: u32,
        state: u32,
        time: u32,
    },
    button: struct {
        action: Action,
        button: u32,
        x: i32,
        y: i32,
    },
    motion: struct {
        x: i32,
        y: i32,
    },
};

/// Reports whether an event is keyboard data for tracking purposes.
///
/// Every press counts, including X11 auto-repeat presses. Releases, buttons,
/// and motion only refresh activity time and are not aggregated.
pub fn isKeyPress(event: Event) bool {
    return switch (event) {
        .key => |k| k.action == .press,
        else => false,
    };
}

pub const AppInfo = struct {
    /// Human-readable label for logging/UI.
    /// Empty means unknown.
    name: Name = .{},

    /// Stable application identifier supplied by the platform/app.
    ///
    /// X11: WM_CLASS class (fallback: instance)
    /// Wayland: xdg_toplevel app_id
    /// macOS: CFBundleIdentifier
    /// Windows: AppUserModelID / package family name / executable fallback
    ///
    /// Empty means unknown. Best-effort, not guaranteed globally unique.
    id: Name = .{},
};

/// How a backend reports input events back to the platform-agnostic caller.
///
/// `ObservedEvent.app` is an owned copy, so sinks may retain it for as long as
/// they need. The event and timestamps are values as well.
pub const Sink = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (
        context: ?*anyopaque,
        observed: ObservedEvent,
    ) void,
};

/// One platform-neutral input observation delivered to the engine.
///
/// `app` is an owned copy, so sinks may retain it beyond the callback.
pub const ObservedEvent = struct {
    event: Event,
    app: ?AppInfo,
    at: time.Timestamp,
};

pub fn displayName(app: ?*const AppInfo) []const u8 {
    if (app) |a| {
        if (a.name.len > 0) return a.name.slice();
    }
    return "<unknown>";
}

pub fn displayId(app: ?*const AppInfo) []const u8 {
    if (app) |a| {
        if (a.id.len > 0) return a.id.slice();
    }
    return "<unknown>";
}

test "isKeyPress classifies only key press events as keyboard data" {
    try std.testing.expect(isKeyPress(.{ .key = .{
        .action = .press,
        .code = 30,
        .state = 0,
        .time = 0,
    } }));

    try std.testing.expect(!isKeyPress(.{ .key = .{
        .action = .release,
        .code = 30,
        .state = 0,
        .time = 0,
    } }));

    try std.testing.expect(!isKeyPress(.{ .button = .{
        .action = .press,
        .button = 1,
        .x = 0,
        .y = 0,
    } }));

    try std.testing.expect(!isKeyPress(.{ .motion = .{ .x = 0, .y = 0 } }));
}
