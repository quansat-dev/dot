const std = @import("std");
const syspoll = @import("syspoll");
const shared = @import("shared");

pub const InitOptions = struct {
    allocator: std.mem.Allocator,
    /// used for reading clocks
    io: std.Io,
};

pub const ListenOptions = struct {
    /// timer for checking idle state
    tick: *syspoll.Timer,
    /// optional shutdown wiring
    shutdown: ?*syspoll.Shutdown = null,
    /// how to handle events
    sink: Sink,
};

/// How a backend reports input events back to the platform-agnostic caller.
pub const Sink = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (
        context: ?*anyopaque,
        event: shared.event.Event,
    ) void,
    on_tick: *const fn (
        context: ?*anyopaque,
    ) void,
};

// Backend contract to be satisfied by all backend implementation:
//
//   pub const Backend = struct { ... };
//   pub fn init(allocator: std.mem.Allocator) !Backend;
//   pub fn deinit(self: *Backend) void;
//   pub fn listen(self: *Backend, sink: Sink, options: Options) !void;
//
// `build.zig` selects exactly one backend module at compile time and exposes it
// to main.zig as `@import("platform").Backend`. There is no runtime vtable and no type erasure at
// this boundary.
