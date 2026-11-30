//! Linux eventfd wrapper to react to shutdown signal (SIGTERM & SIGINT)

const std = @import("std");

/// Set while a signal handler may run. Only the handler touches this via
/// atomic operations; everything else uses Shutdown.fd().
var stop_fd: std.posix.fd_t = -1;

/// Async-signal-safe: only writes to the eventfd.
fn onSignal(_: std.posix.SIG) callconv(.c) void {
    const fd = @atomicLoad(std.posix.fd_t, &stop_fd, .seq_cst);
    if (fd < 0) return;

    const value: u64 = 1;
    const bytes = std.mem.asBytes(&value);
    _ = std.os.linux.write(fd, bytes.ptr, bytes.len);
}

/// SIGINT/SIGTERM to eventfd bridge for the capture loop's poll set.
pub const Shutdown = struct {
    fd: std.posix.fd_t,
    old_int: std.posix.Sigaction,
    old_term: std.posix.Sigaction,

    pub fn init() !Shutdown {
        const rc = std.c.eventfd(0, std.os.linux.EFD.CLOEXEC | std.os.linux.EFD.NONBLOCK);
        if (std.posix.errno(rc) != .SUCCESS) return error.EventFdFailed;

        const event_fd: std.posix.fd_t = @intCast(rc);
        errdefer _ = std.c.close(event_fd);

        var act: std.posix.Sigaction = std.mem.zeroes(std.posix.Sigaction);
        act.handler.handler = onSignal;
        act.mask = std.posix.sigemptyset(); // non-blocking handler
        act.flags = 0;

        var result: Shutdown = .{
            .fd = event_fd,
            .old_int = undefined,
            .old_term = undefined,
        };

        @atomicStore(std.posix.fd_t, &stop_fd, event_fd, .seq_cst);
        std.posix.sigaction(std.posix.SIG.INT, &act, &result.old_int);
        std.posix.sigaction(std.posix.SIG.TERM, &act, &result.old_term);

        return result;
    }

    /// eventfd requires 8-byte read, we read it to reset the counter to zero
    pub fn drain(self: *Shutdown) void {
        if (self.fd < 0) return;
        var buf: [8]u8 = undefined;
        _ = std.posix.read(self.fd, &buf) catch {};
    }

    pub fn deinit(self: *Shutdown) void {
        @atomicStore(std.posix.fd_t, &stop_fd, -1, .seq_cst);

        std.posix.sigaction(std.posix.SIG.INT, &self.old_int, null);
        std.posix.sigaction(std.posix.SIG.TERM, &self.old_term, null);
        _ = std.c.close(self.fd);
    }
};

test "Shutdown creates, exposes, and closes an eventfd" {
    var shutdown = try Shutdown.init();
    defer shutdown.deinit();

    try std.testing.expect(shutdown.fd >= 0);
}
