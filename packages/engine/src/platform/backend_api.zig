const std = @import("std");
const model = @import("model");

/// How a backend reports input events back to the platform-agnostic caller.
///
/// `ObservedEvent.app` is an owned copy, so sinks may retain it for as long as
/// they need. The event and timestamps are values as well.
pub const Sink = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (
        context: ?*anyopaque,
        observed: model.ObservedEvent,
    ) void,

    /// Optional final hook. Implementations must tolerate repeated calls.
    on_flush: ?*const fn (context: ?*anyopaque) void = null,
};

/// Calls a sink's optional flush hook.
pub fn flush(sink: Sink) void {
    if (sink.on_flush) |on_flush| on_flush(sink.context);
}

pub const BackendInitOptions = struct {
    allocator: std.mem.Allocator,
    /// used for reading clocks
    io: std.Io,
    /// optional shutdown wiring
    shutdown_fd: ?std.posix.fd_t = null,
};

// Backend contract, satisfied by platform/x11.zig and future backends:
//
//   pub const Backend = struct { ... };
//   pub fn init(allocator: std.mem.Allocator) !Backend;
//   pub fn deinit(self: *Backend) void;
//   pub fn listen(self: *Backend, sink: Sink, options: Options) !void;
//
// `build.zig` selects exactly one backend module at compile time and exposes it
// to main.zig as `backend`. There is no runtime vtable and no type erasure at
// this boundary.
