const std = @import("std");
const engine = @import("engine").lib;

/// Options for initialising an input backend
pub const InitOptions = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    logger: *const engine.Logger,
};

/// Options for starting an input backend
pub const StartOptions = struct {
    listener: Listener,
};

/// How a backend reports input events back to the engine;
/// `handle` may be called from a backend-owned input thread. It must be thread-safe and not block
pub const Listener = struct {
    context: ?*anyopaque = null,
    handle: *const fn (
        context: ?*anyopaque,
        event: engine.Event,
    ) void,
};
