const std = @import("std");
const platform = @import("platform");
const shared = @import("shared");

pub const InitOptions = struct {
    allocator: std.mem.Allocator,
    /// used for reading clocks
    io: std.Io,
};

pub const ListenOptions = struct {
    /// timer for checking idle state
    tick: *platform.syspoll.Timer,
    /// optional shutdown wiring
    shutdown: ?*platform.syspoll.Shutdown = null,
    /// how to handle events
    sink: Sink,
};

/// How a backend reports input events back to the platform-agnostic caller.
pub const Sink = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (
        context: ?*anyopaque,
        event: shared.Event,
    ) void,
    on_tick: *const fn (
        context: ?*anyopaque,
    ) void,
};

// `build.zig` selects exactly one backend module at compile time and exposes it
// to main.zig as `@import("platform").Backend`. There is no runtime vtable and no type erasure at
// this boundary.
//
// Template for backend implementation:
//
// pub const Backend = struct {
//     pub const InitOptions = @import("backend_contract").InitOptions;
//     pub const ListenOptions = @import("backend_contract").ListenOptions;
//     pub const Sink = @import("backend_contract").Sink;
//
//     pub fn init(options: InitOptions) !Backend {
//         // TODO
//     }
//
//     pub fn deinit(self: *Backend) void {
//         // TODO
//     }
//
//     pub fn listen(self: *Backend, options: ListenOptions) !void {
//         // TODO
//     }
// };
