//! POSIX Unix-domain socket transport.

const std = @import("std");
const contract = @import("engine").lib.platform.IpcContract;

pub const Connection = struct {
    pub const OpenError = std.Io.net.UnixAddress.InitError || std.Io.net.UnixAddress.ConnectError;
    pub const ReadError = std.Io.OperateTimeoutError || std.Io.Operation.NetRead.Error;
    pub const WriteError = error{
        BrokenPipe,
    } || std.Io.OperateTimeoutError || std.Io.Operation.NetWrite.Error;

    io: std.Io,
    stream: std.Io.net.Stream,

    pub fn open(io: std.Io, address: contract.Address) OpenError!Connection {
        const ua = try std.Io.net.UnixAddress.init(address);
        const stream = try ua.connect(io);
        return .{ .io = io, .stream = stream };
    }

    /// Releases resources
    pub fn close(self: *const Connection) void {
        self.stream.close(self.io);
    }

    // Reads the stream into a given buffer until the end
    pub fn read(self: *Connection, buf: []u8, timeout: std.Io.Timeout) ReadError!usize {
        if (buf.len == 0) return 0;
        var bufs = [1][]u8{buf};
        const result = try self.io.operateTimeout(.{
            .net_read = .{
                .socket_handle = self.stream.socket.handle,
                .data = &bufs,
            },
        }, timeout);
        return (try result.net_read).data_len;
    }

    /// write all provided bytes into the stream
    pub fn write(self: *Connection, bytes: []const u8, timeout: std.Io.Timeout) WriteError!void {
        var index: usize = 0;
        while (index < bytes.len) {
            const bufs = [1][]const u8{bytes[index..]};
            const result = try self.io.operateTimeout(.{
                .net_write = .{
                    .socket_handle = self.stream.socket.handle,
                    .data = &bufs,
                },
            }, timeout);
            const n = try result.net_write;
            if (n == 0) return error.BrokenPipe;
            index += n;
        }
    }

    /// Wakes a blocked reader/writer in another thread
    pub fn shutdown(self: *const Connection) void {
        self.stream.shutdown(self.io, .both) catch {};
    }
};

test {
    std.testing.refAllDecls(@import("connection.test.zig"));
}
