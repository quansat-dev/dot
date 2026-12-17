const std = @import("std");
const contract = @import("engine").lib.platform.IpcContract;
const Connection = @import("connection.zig").Connection;

// ====================================
// CONTRACT-COMPLIANT INTERFACE
// ====================================
pub const Server = struct {
    pub const InitError = error{
        SocketPathNotAbsolute,
        SocketParentNotDir,
        InsecureSocketParent,
        ExistingAddressNotSocket,
    } ||
        std.Io.Dir.StatFileError ||
        std.Io.Dir.SetFilePermissionsError ||
        std.Io.Dir.DeleteFileError ||
        std.Io.net.UnixAddress.InitError ||
        std.Io.net.UnixAddress.ConnectError ||
        std.Io.net.UnixAddress.ListenError;
    pub const AcceptError = std.Io.net.Server.AcceptError;

    io: std.Io,
    net: std.Io.net.Server,

    /// Owns a copy of address.
    address_buf: [std.Io.net.UnixAddress.max_len]u8,
    address_len: usize,

    pub fn init(io: std.Io, path: contract.Address) InitError!Server {
        if (path.len > std.Io.net.UnixAddress.max_len) return std.Io.net.UnixAddress.InitError.NameTooLong;

        // rejects non-absolute address
        if (!std.fs.path.isAbsolute(path)) {
            return InitError.SocketPathNotAbsolute;
        }

        // own the address
        var address_buf: [std.Io.net.UnixAddress.max_len]u8 = undefined;
        @memcpy(address_buf[0..path.len], path);
        const owned_address = address_buf[0..path.len];

        // check permission of parent dir
        const parent = std.fs.path.dirname(owned_address) orelse return InitError.SocketParentNotDir;
        const parent_stat = try std.Io.Dir.statFile(
            .cwd(),
            io,
            parent,
            .{ .follow_symlinks = false },
        );
        if (parent_stat.kind != .directory) return InitError.SocketParentNotDir;
        if (parent_stat.permissions.toMode() & 0o077 != 0) return InitError.InsecureSocketParent;

        // Review report #2 bullets 2 ("Stale-socket recovery has a TOCTOU
        // race") and 3 ("Liveness probing with Connection.open has side effects
        // and races"): stale-socket recovery is racy without external
        // serialization, so callers must hold the daemon lock when relying on
        // it. Retry a bounded number of times to tolerate paths that vanish
        // concurrently.
        const max_bind_attempts = 4;
        var net: std.Io.net.Server = undefined;
        var bind_attempts: usize = 0;
        listen: while (true) {
            net = listen(io, owned_address) catch |err| switch (err) {
                std.Io.net.UnixAddress.ListenError.AddressInUse => {
                    bind_attempts += 1;
                    if (bind_attempts >= max_bind_attempts) return err;

                    const stat = std.Io.Dir.statFile(.cwd(), io, owned_address, .{ .follow_symlinks = false }) catch |stat_err| switch (stat_err) {
                        // Path vanished between bind and stat; retry binding.
                        error.FileNotFound => continue :listen,
                        else => return stat_err,
                    };

                    // check to see if existing socket, if any, is of the correct type
                    if (stat.kind != .unix_domain_socket) return error.ExistingAddressNotSocket;

                    // check to see if another listener already owns this socket
                    const conn: ?Connection = Connection.open(io, owned_address) catch |conn_err| switch (conn_err) {
                        // ConnectionRefused means a stale socket; FileNotFound
                        // means it vanished concurrently. Both are safe to retry.
                        std.Io.net.UnixAddress.ConnectError.ConnectionRefused,
                        std.Io.net.UnixAddress.ConnectError.FileNotFound,
                        => null,
                        else => return conn_err,
                    };
                    if (conn) |c| {
                        c.close();
                        return err;
                    }

                    // the socket exists, but not really used - may be due to a previous crash
                    // => try recovering
                    std.Io.Dir.deleteFile(.cwd(), io, owned_address) catch |del_err| switch (del_err) {
                        error.FileNotFound => {},
                        else => return del_err,
                    };
                    continue :listen;
                },
                else => return err,
            };
            break :listen;
        }

        errdefer {
            net.deinit(io);
            std.Io.Dir.deleteFile(.cwd(), io, owned_address) catch {};
        }

        // restrict socket permissions
        const permissions = std.Io.File.Permissions.fromMode(0o600);
        std.Io.Dir.setFilePermissions(
            .cwd(),
            io,
            owned_address,
            permissions,
            .{ .follow_symlinks = false },
        ) catch |err| switch (err) {
            // Not every platform supports lchmod-style updates.
            error.OperationUnsupported => std.Io.Dir.setFilePermissions(
                .cwd(),
                io,
                owned_address,
                permissions,
                .{},
            ) catch |retry_err| return retry_err,
            else => return err,
        };

        return .{
            .io = io,
            // .net = server,
            .address_buf = address_buf,
            .address_len = path.len,
            .net = net,
        };
    }

    /// Blocks until a client connects.
    /// This is a cancellation point; canceling the calling task returns `error.Canceled`.
    /// There is no server-level wake-up; callers must cancel the
    /// accepting task (e.g. via Io.Group.cancel / Future.cancel) before deinit.
    pub fn accept(self: *Server) AcceptError!Connection {
        const stream = try self.net.accept(self.io);
        return .{ .io = self.io, .stream = stream };
    }

    /// Closes the listener and attempts to remove its socket path.
    /// Call this **only after** every `accept` call has returned.
    pub fn deinit(self: *Server) void {
        self.net.deinit(self.io);
        // best-effort unlink; callers should treat a leftover path as stale on the next init.
        std.Io.Dir.deleteFile(.cwd(), self.io, self.address()) catch {};
        self.* = undefined;
    }

    pub fn address(self: *const Server) contract.Address {
        return self.address_buf[0..self.address_len];
    }
};

test {
    std.testing.refAllDecls(@import("server.test.zig"));
}

// ===============================
// HELPERS
// ===============================
fn listen(io: std.Io, path: []const u8) !std.Io.net.Server {
    const ua = try std.Io.net.UnixAddress.init(path);
    return try ua.listen(io, .{});
}
