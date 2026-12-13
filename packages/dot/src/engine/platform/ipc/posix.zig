//! POSIX Unix-domain socket transport.

const std = @import("std");
const contract = @import("contract.zig");

//! Owns a copy of its path and unlinks it on deinit.
//! A stale socket is removed only after checking that the path
//! is a socket and that a probe connection is refused.
pub const Listener = struct {
    io: std.Io,
    server: std.Io.net.Server,
    path_buf: [std.Io.net.UnixAddress.max_len]u8,
    path_len: usize,

    pub fn bind(io: std.Io, address: contract.Address) contract.BindError!Listener {
        if (address.len > std.Io.net.UnixAddress.max_len) return error.PathTooLong;

        var path_buf: [std.Io.net.UnixAddress.max_len]u8 = undefined;
        @memcpy(path_buf[0..address.len], address);
        const owned_path = path_buf[0..address.len];

        try checkPrivateParent(io, owned_path);

        var server = listenPath(io, owned_path) catch |err| switch (err) {
            error.AddressInUse => blk: {
                const stat = std.Io.Dir.statFile(.cwd(), io, owned_path, .{ .follow_symlinks = false }) catch |stat_err| switch (stat_err) {
                    error.FileNotFound => break :blk listenPath(io, owned_path) catch |retry_err| return retry_err,
                    else => return mapError(contract.BindError, stat_err),
                };
                if (stat.kind != .unix_domain_socket) return error.AddressNotSocket;
                if (try isLive(io, owned_path)) return error.AddressInUse;

                std.Io.Dir.deleteFile(.cwd(), io, owned_path) catch |delete_err| switch (delete_err) {
                    error.FileNotFound => {},
                    else => return mapError(contract.BindError, delete_err),
                };
                break :blk listenPath(io, owned_path) catch |retry_err| return retry_err;
            },
            else => return err,
        };
        errdefer server.deinit(io);

        try setSocketPermissions(io, owned_path);

        return .{
            .io = io,
            .server = server,
            .path_buf = path_buf,
            .path_len = address.len,
        };
    }

    /// Blocks until a client connects.
    ///
    /// A concurrent `interrupt` call makes this return `error.Closed`.
    pub fn accept(self: *Listener) contract.AcceptError!Connection {
        const stream = self.server.accept(self.io) catch |err| return switch (err) {
            error.SocketNotListening => error.Closed,
            error.ProcessFdQuotaExceeded => error.ProcessFdQuotaExceeded,
            error.SystemFdQuotaExceeded => error.SystemFdQuotaExceeded,
            error.SystemResources => error.SystemResources,
            error.NetworkDown => error.NetworkDown,
            error.ConnectionAborted => error.ConnectionAborted,
            error.BlockedByFirewall => error.BlockedByFirewall,
            error.ProtocolFailure => error.ProtocolFailure,
            error.Canceled => error.Canceled,
            else => error.Unexpected,
        };
        return .{ .io = self.io, .stream = stream };
    }

    /// Wakes a thread blocked in `accept` without closing the listener.
    /// Safe to call from another thread.
    pub fn interrupt(self: *Listener) void {
        self.io.vtable.netShutdown(self.io.userdata, self.server.socket.handle, .both) catch {};
    }

    /// Closes the listener and removes its socket path.
    /// Only call after every `accept` call has returned.
    pub fn deinit(self: *Listener) void {
        self.server.deinit(self.io);
        std.Io.Dir.deleteFile(.cwd(), self.io, self.path()) catch {};
        self.* = undefined;
    }

    pub fn path(self: *const Listener) []const u8 {
        return self.path_buf[0..self.path_len];
    }
};

pub const Connection = struct {
    io: std.Io,
    stream: std.Io.net.Stream,

    /// Reads at least one byte, or returns 0 on end of stream.
    pub fn read(self: *Connection, buf: []u8, timeout: std.Io.Timeout) contract.ReadError!usize {
        if (buf.len == 0) return 0;

        var bufs = [1][]u8{buf};
        const result = self.io.operateTimeout(.{ .net_read = .{
            .socket_handle = self.stream.socket.handle,
            .data = &bufs,
        } }, timeout) catch |err| return switch (err) {
            error.Timeout => error.Timeout,
            error.ConcurrencyUnavailable => error.TimeoutUnsupported,
            error.Canceled => error.Canceled,
        };

        const read_result = result.net_read catch |err| return switch (err) {
            error.SystemResources => error.SystemResources,
            error.ConnectionResetByPeer => error.ConnectionReset,
            error.SocketUnconnected => error.EndOfStream,
            error.AccessDenied => error.AccessDenied,
            error.NetworkDown => error.NetworkDown,
            error.ConnectionTimedOut => error.Timeout,
            else => error.Unexpected,
        };
        return read_result.data_len;
    }

    pub fn readExact(self: *Connection, buf: []u8, timeout: std.Io.Timeout) contract.ReadError!void {
        var index: usize = 0;
        while (index < buf.len) {
            const n = try self.read(buf[index..], timeout);
            if (n == 0) return error.EndOfStream;
            index += n;
        }
    }

    pub fn writeAll(self: *Connection, bytes: []const u8, timeout: std.Io.Timeout) contract.WriteError!void {
        var index: usize = 0;
        while (index < bytes.len) {
            var bufs = [1][]const u8{bytes[index..]};
            const result = self.io.operateTimeout(.{ .net_write = .{
                .socket_handle = self.stream.socket.handle,
                .data = &bufs,
            } }, timeout) catch |err| return switch (err) {
                error.Timeout => error.Timeout,
                error.ConcurrencyUnavailable => error.TimeoutUnsupported,
                error.Canceled => error.Canceled,
            };

            const n = result.net_write catch |err| return switch (err) {
                error.SystemResources => error.SystemResources,
                error.ConnectionResetByPeer => error.ConnectionReset,
                error.SocketUnconnected => error.BrokenPipe,
                error.ConnectionTimedOut => error.Timeout,
                error.NetworkDown => error.ConnectionReset,
                else => error.Unexpected,
            };
            if (n == 0) return error.BrokenPipe;
            index += n;
        }
    }

    /// Wakes a blocked reader or writer in another thread.
    pub fn shutdown(self: *Connection) void {
        self.stream.shutdown(self.io, .both) catch {};
    }

    pub fn close(self: *Connection) void {
        self.stream.close(self.io);
    }
};

pub fn connect(io: std.Io, address: contract.Address) contract.ConnectError!Connection {
    if (address.len > std.Io.net.UnixAddress.max_len) return error.PathTooLong;

    const ua = std.Io.net.UnixAddress.init(address) catch return error.PathTooLong;
    const stream = ua.connect(io) catch |err| return mapError(contract.ConnectError, err);
    return .{ .io = io, .stream = stream };
}

// ====================================
// HELPERS
// ====================================

fn listenPath(io: std.Io, path: []const u8) contract.BindError!std.Io.net.Server {
    const ua = std.Io.net.UnixAddress.init(path) catch return error.PathTooLong;
    return ua.listen(io, .{}) catch |err| return mapError(contract.BindError, err);
}

fn isLive(io: std.Io, path: []const u8) contract.BindError!bool {
    const ua = std.Io.net.UnixAddress.init(path) catch return error.PathTooLong;
    const stream = ua.connect(io) catch |err| switch (err) {
        error.ConnectionRefused, error.FileNotFound => return false,
        else => return error.Unexpected,
    };
    var probe = stream;
    probe.close(io);
    return true;
}

fn checkPrivateParent(io: std.Io, path: []const u8) contract.BindError!void {
    const parent = std.fs.path.dirname(path) orelse return error.NotDir;
    const stat = std.Io.Dir.statFile(.cwd(), io, parent, .{ .follow_symlinks = false }) catch |err| return mapError(contract.BindError, err);
    if (stat.kind != .directory) return error.NotDir;
    if (stat.permissions.toMode() & 0o077 != 0) return error.InsecureDirectory;
}

fn setSocketPermissions(io: std.Io, path: []const u8) contract.BindError!void {
    const permissions = std.Io.File.Permissions.fromMode(0o600);
    std.Io.Dir.setFilePermissions(.cwd(), io, path, permissions, .{ .follow_symlinks = false }) catch |err| switch (err) {
        // Not every platform supports lchmod-style updates.
        error.OperationUnsupported => std.Io.Dir.setFilePermissions(.cwd(), io, path, permissions, .{}) catch |retry_err| return mapError(contract.BindError, retry_err),
        else => |e| return mapError(contract.BindError, e),
    };
}

/// Keeps source errors named in the contract set and collapses everything else
/// into `Unexpected`. Backends map platform-specific failures onto the portable
/// contract this way so the control plane never sees std's full error surface.
fn mapError(comptime Dest: type, err: anyerror) Dest {
    inline for (@typeInfo(Dest).error_set.error_names.?) |name| {
        if (err == @field(anyerror, name)) return @errorCast(err);
    }
    return error.Unexpected;
}

test {
    std.testing.refAllDecls(@import("posix.test.zig"));
}
