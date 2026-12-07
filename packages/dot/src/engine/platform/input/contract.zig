const std = @import("std");
const shared = @import("engine").lib.shared;

/// Options for initialising an input backend
pub const InitOptions = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    logger: *const shared.Logger,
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
        event: shared.Event,
    ) void,
};
