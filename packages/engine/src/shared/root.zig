const std = @import("std");

pub const time = @import("./time.zig");
pub const state = @import("./state.zig");
pub const app = @import("./app.zig");
pub const event = @import("./event.zig");

/// How a backend reports input events back to the platform-agnostic caller.
///
/// `ObservedEvent.app` is an owned copy, so sinks may retain it for as long as
/// they need. The event and timestamps are values as well.
pub const Sink = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (
        context: ?*anyopaque,
        event: event.Event,
    ) void,
};
