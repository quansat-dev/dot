/// Platform-agnostic wake callback used by termination adapters.
///
/// The adapter runs on a signal/console thread, so `notify` must be
/// thread-safe and must not block. The engine uses it to set its shutdown flag
/// and wake the scheduler inbox.
const std = @import("std");

pub const Notifier = struct {
    context: ?*anyopaque = null,
    handle: *const fn (context: ?*anyopaque) void,
};

pub const InitOptions = struct {
    allocator: std.mem.Allocator,
    notifier: Notifier,
};
