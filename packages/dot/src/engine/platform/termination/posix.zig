//! POSIX termination adapter: SIGINT/SIGTERM -> self-pipe -> notifier thread.
//!
//! The signal handler only writes one byte to a non-blocking pipe, which is
//! async-signal-safe. A dedicated reader thread turns that byte into a
//! thread-safe notifier call.

const std = @import("std");
const contract = @import("engine").lib.platform.TerminationContract;

/// Written by the signal handler. `-1` means no adapter is installed.
var signal_write_fd = std.atomic.Value(std.posix.fd_t).init(-1);

fn onSignal(_: std.posix.SIG) callconv(.c) void {
    const fd = signal_write_fd.load(.seq_cst);
    if (fd < 0) return;

    const byte: [1]u8 = .{1};
    _ = std.c.write(fd, &byte, byte.len);
}

pub const Termination = struct {
    pub const InitOptions = contract.InitOptions;

    allocator: std.mem.Allocator,
    notifier: contract.Notifier,
    read_fd: std.posix.fd_t,
    write_fd: std.posix.fd_t,
    old_int: std.posix.Sigaction,
    old_term: std.posix.Sigaction,
    thread: ?std.Thread,
    is_triggered: std.atomic.Value(bool) = .init(false),

    pub fn init(options: InitOptions) !*Termination {
        const fds = try makePipe();
        errdefer {
            _ = std.c.close(fds[0]);
            _ = std.c.close(fds[1]);
        }

        const self = try options.allocator.create(Termination);
        errdefer options.allocator.destroy(self);

        self.* = .{
            .allocator = options.allocator,
            .notifier = options.notifier,
            .read_fd = fds[0],
            .write_fd = fds[1],
            .old_int = undefined,
            .old_term = undefined,
            .thread = null,
        };

        var act: std.posix.Sigaction = std.mem.zeroes(std.posix.Sigaction);
        act.handler.handler = onSignal;
        act.mask = std.posix.sigemptyset();
        act.flags = 0;

        signal_write_fd.store(fds[1], .seq_cst);
        errdefer signal_write_fd.store(-1, .seq_cst);

        std.posix.sigaction(std.posix.SIG.INT, &act, &self.old_int);
        std.posix.sigaction(std.posix.SIG.TERM, &act, &self.old_term);
        errdefer {
            std.posix.sigaction(std.posix.SIG.INT, &self.old_int, null);
            std.posix.sigaction(std.posix.SIG.TERM, &self.old_term, null);
        }

        self.thread = try std.Thread.spawn(.{}, read, .{self});
        return self;
    }

    pub fn deinit(self: *Termination) void {
        const allocator = self.allocator;

        std.posix.sigaction(std.posix.SIG.INT, &self.old_int, null);
        std.posix.sigaction(std.posix.SIG.TERM, &self.old_term, null);
        signal_write_fd.store(-1, .seq_cst);

        // Closing the write end makes the reader observe EOF and exit.
        _ = std.c.close(self.write_fd);
        if (self.thread) |thread| thread.join();
        _ = std.c.close(self.read_fd);

        allocator.destroy(self);
    }

    pub fn triggered(self: *const Termination) bool {
        return self.is_triggered.load(.acquire);
    }

    fn handle(self: *Termination) void {
        self.is_triggered.store(true, .release);
        self.notifier.handle(self.notifier.context);
    }

    fn read(self: *Termination) void {
        var buf: [64]u8 = undefined;
        while (true) {
            const n = std.posix.read(self.read_fd, &buf) catch break;
            if (n == 0) break;
            self.handle();
        }
    }
};

/// Creates a CLOEXEC pipe: non-blocking write end, blocking read end:
/// signal handler can never stall; the reader thread blocks.
fn makePipe() ![2]std.posix.fd_t {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.c.pipe(&fds) != 0) return error.PipeFailed;

    // Closes fds on exec
    for (fds) |fd| {
        if (std.c.fcntl(fd, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0)
            return error.PipeFailed;
    }

    const flags = std.c.fcntl(fds[1], std.c.F.GETFL);
    if (flags < 0) return error.PipeFailed;

    const nonblock: std.c.O = .{ .NONBLOCK = true };
    if (std.c.fcntl(fds[1], std.c.F.SETFL, flags | @as(c_int, @bitCast(nonblock))) < 0)
        return error.PipeFailed;

    return fds;
}
