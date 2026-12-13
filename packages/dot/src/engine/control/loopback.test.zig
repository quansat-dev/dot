//! End-to-end loopback tests for the control protocol.
//!
//! The fixture mirrors the intended Phase 3 server: a dedicated accept thread,
//! one thread per connection, a handshake deadline, and the three v1 commands.

const std = @import("std");
const ipc = @import("../platform/ipc/root.zig");
const protocol = @import("protocol.zig");
const frame = @import("frame.zig");

const allocator = std.testing.allocator;

const server_name = "dot-engine";
const server_version = "0.0.1";
const capabilities = [_][]const u8{ "ping", "status", "shutdown" };

const Server = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    listener: ipc.Listener,
    connections: std.ArrayListUnmanaged(std.Thread) = .empty,
    accept_thread: ?std.Thread = null,
    stopped: bool = false,

    fn start(owning_allocator: std.mem.Allocator, io: std.Io, address: ipc.Address) !*Server {
        const self = try owning_allocator.create(Server);
        errdefer owning_allocator.destroy(self);

        const listener = try ipc.Listener.bind(io, address);
        self.* = .{
            .allocator = owning_allocator,
            .io = io,
            .listener = listener,
        };
        self.accept_thread = try std.Thread.spawn(.{}, acceptLoop, .{self});
        return self;
    }

    fn stop(self: *Server) void {
        if (self.stopped) return;
        self.stopped = true;

        self.listener.interrupt();
        if (self.accept_thread) |thread| thread.join();
        self.accept_thread = null;

        for (self.connections.items) |thread| thread.join();
        self.connections.deinit(self.allocator);
        self.listener.deinit();
    }

    fn destroy(self: *Server) void {
        self.allocator.destroy(self);
    }

    fn acceptLoop(self: *Server) void {
        while (true) {
            const connection = self.listener.accept() catch return;
            const thread = std.Thread.spawn(.{}, serve, .{ self, connection }) catch {
                var failed = connection;
                failed.close();
                return;
            };
            self.connections.append(self.allocator, thread) catch {
                thread.join();
                return;
            };
        }
    }

    fn serve(self: *Server, connection: ipc.Connection) void {
        var conn = connection;
        defer conn.close();
        self.handle(&conn) catch {};
    }

    fn handle(self: *Server, conn: *ipc.Connection) !void {
        const first = frame.read(conn, self.allocator, frame.Deadline.in(self.io, 500)) catch |err| switch (err) {
            error.Timeout, error.EndOfStream, error.ConnectionReset => return,
            else => {
                self.sendError(conn, .bad_request, "invalid frame") catch {};
                return;
            },
        };
        defer self.allocator.free(first);

        var request = protocol.decodeRequest(self.allocator, first) catch {
            self.sendError(conn, .bad_request, "invalid JSON") catch {};
            return;
        };
        defer request.deinit();

        const hello = switch (request.value) {
            .hello => |value| value,
            else => {
                self.sendError(conn, .handshake_required, "first request must be hello") catch {};
                return;
            },
        };

        if (!protocol.compatible(hello.protocol_version)) {
            self.sendError(conn, .unsupported_protocol, "supported protocol version is 1") catch {};
            return;
        }

        self.sendOk(conn, .{ .hello = .{
            .protocol_version = protocol.version,
            .server = .{ .name = server_name, .version = server_version },
            .capabilities = &capabilities,
        } }) catch return;

        while (true) {
            const bytes = frame.read(conn, self.allocator, frame.Deadline.in(self.io, 500)) catch |err| switch (err) {
                error.EmptyFrame, error.FrameTooLarge => {
                    self.sendError(conn, .bad_request, "invalid frame") catch {};
                    return;
                },
                else => return,
            };
            defer self.allocator.free(bytes);

            var parsed = protocol.decodeRequest(self.allocator, bytes) catch {
                self.sendError(conn, .bad_request, "invalid JSON") catch {};
                continue;
            };
            defer parsed.deinit();

            switch (parsed.value) {
                .hello => self.sendError(conn, .bad_request, "duplicate hello") catch {},
                .ping => self.sendOk(conn, .{ .pong = {} }) catch return,
                .status => self.sendOk(conn, .{ .status = .{
                    .pid = @truncate(std.Thread.getCurrentId()),
                    .phase = .running,
                    .started_at_ms = 0,
                    .uptime_ms = 0,
                    .version = server_version,
                    .protocol_version = protocol.version,
                    .capabilities = &capabilities,
                } }) catch return,
                .shutdown => {
                    self.sendOk(conn, .{ .shutdown = .{ .accepted = true } }) catch return;
                    self.listener.interrupt();
                    return;
                },
            }
        }
    }

    fn sendOk(self: *Server, conn: *ipc.Connection, ok: protocol.Ok) !void {
        const bytes = try protocol.encodeResponse(self.allocator, .{ .ok = ok });
        defer self.allocator.free(bytes);
        try frame.write(conn, bytes, frame.Deadline.in(self.io, 500));
    }

    fn sendError(self: *Server, conn: *ipc.Connection, code: protocol.ErrorCode, message: []const u8) !void {
        const bytes = try protocol.encodeResponse(self.allocator, .{ .@"error" = .{
            .code = code,
            .message = message,
        } });
        defer self.allocator.free(bytes);
        try frame.write(conn, bytes, frame.Deadline.in(self.io, 500));
    }
};

const Fixture = struct {
    dir: []u8,
    socket: []u8,
    server: *Server,

    fn init() !Fixture {
        const io = std.testing.io;

        var random: [8]u8 = undefined;
        io.random(&random);
        const tag = std.mem.readInt(u64, &random, .little);

        const dir = try std.fmt.allocPrint(allocator, "/tmp/dot-loop-{x}", .{tag});
        errdefer allocator.free(dir);
        try std.Io.Dir.createDirPath(.cwd(), io, dir);
        try std.Io.Dir.setFilePermissions(.cwd(), io, dir, std.Io.File.Permissions.fromMode(0o700), .{});

        const socket = try std.fs.path.join(allocator, &.{ dir, "e.sock" });
        errdefer allocator.free(socket);

        const server = try Server.start(allocator, io, socket);
        return .{ .dir = dir, .socket = socket, .server = server };
    }

    fn deinit(self: *Fixture) void {
        self.server.stop();
        self.server.destroy();
        std.Io.Dir.deleteTree(.cwd(), std.testing.io, self.dir) catch {};
        allocator.free(self.socket);
        allocator.free(self.dir);
    }

    fn address(self: *const Fixture) ipc.Address {
        return self.socket;
    }
};

fn helloRequest() protocol.Request {
    return .{ .hello = .{
        .protocol_version = protocol.version,
        .client = .{ .name = "dot-cli", .version = "0.0.1" },
        .capabilities = &capabilities,
    } };
}

fn sendRequest(arena: std.mem.Allocator, io: std.Io, conn: *ipc.Connection, request: protocol.Request) !void {
    const bytes = try protocol.encodeRequest(arena, request);
    defer arena.free(bytes);
    try frame.write(conn, bytes, frame.Deadline.in(io, 500));
}

fn readResponse(arena: std.mem.Allocator, io: std.Io, conn: *ipc.Connection) !std.json.Parsed(protocol.Response) {
    const bytes = try frame.read(conn, arena, frame.Deadline.in(io, 500));
    defer arena.free(bytes);
    return protocol.decodeResponse(arena, bytes);
}

fn expectOkPong(response: protocol.Response) !void {
    switch (response) {
        .ok => |ok| switch (ok) {
            .pong => {},
            else => return error.TestUnexpectedResult,
        },
        .@"error" => return error.TestUnexpectedResult,
    }
}

test "client handshakes and runs ping, status, and shutdown" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    try sendRequest(allocator, io, &conn, helloRequest());
    var ack = try readResponse(allocator, io, &conn);
    defer ack.deinit();

    switch (ack.value) {
        .ok => |ok| switch (ok) {
            .hello => |hello| {
                try std.testing.expectEqual(protocol.version, hello.protocol_version);
                try std.testing.expectEqualStrings(server_name, hello.server.name);
                try std.testing.expectEqual(@as(usize, 3), hello.capabilities.len);
            },
            else => return error.TestUnexpectedResult,
        },
        .@"error" => return error.TestUnexpectedResult,
    }

    try sendRequest(allocator, io, &conn, .{ .ping = {} });
    var pong = try readResponse(allocator, io, &conn);
    defer pong.deinit();
    try expectOkPong(pong.value);

    try sendRequest(allocator, io, &conn, .{ .status = {} });
    var status = try readResponse(allocator, io, &conn);
    defer status.deinit();
    try std.testing.expectEqual(protocol.Phase.running, status.value.ok.status.phase);
    try std.testing.expectEqual(protocol.version, status.value.ok.status.protocol_version);

    try sendRequest(allocator, io, &conn, .{ .shutdown = {} });
    var shutdown = try readResponse(allocator, io, &conn);
    defer shutdown.deinit();
    try std.testing.expect(shutdown.value.ok.shutdown.accepted);
}

test "a wrong protocol version is rejected" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    var request = helloRequest();
    request.hello.protocol_version = protocol.version + 1;
    try sendRequest(allocator, io, &conn, request);

    var response = try readResponse(allocator, io, &conn);
    defer response.deinit();
    try std.testing.expectEqual(protocol.ErrorCode.unsupported_protocol, response.value.@"error".code);
}

test "a non-hello first request is rejected" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    try sendRequest(allocator, io, &conn, .{ .ping = {} });

    var response = try readResponse(allocator, io, &conn);
    defer response.deinit();
    try std.testing.expectEqual(protocol.ErrorCode.handshake_required, response.value.@"error".code);
}

test "malformed JSON is rejected and the server survives" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    try sendRequest(allocator, io, &conn, helloRequest());
    var ack = try readResponse(allocator, io, &conn);
    defer ack.deinit();

    try frame.write(&conn, "not json", frame.Deadline.in(io, 500));
    var failure = try readResponse(allocator, io, &conn);
    defer failure.deinit();
    try std.testing.expectEqual(protocol.ErrorCode.bad_request, failure.value.@"error".code);

    try sendRequest(allocator, io, &conn, .{ .ping = {} });
    var pong = try readResponse(allocator, io, &conn);
    defer pong.deinit();
    try expectOkPong(pong.value);
}

test "an oversized frame is rejected and the connection closes" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    try sendRequest(allocator, io, &conn, helloRequest());
    var ack = try readResponse(allocator, io, &conn);
    defer ack.deinit();

    var header: [frame.header_len]u8 = undefined;
    std.mem.writeInt(u32, &header, frame.max_payload_len + 1, .big);
    const timeout: std.Io.Timeout = .{ .duration = .{
        .clock = .awake,
        .raw = std.Io.Duration.fromNanoseconds(500 * std.time.ns_per_ms),
    } };
    try conn.writeAll(&header, timeout);

    var failure = try readResponse(allocator, io, &conn);
    defer failure.deinit();
    try std.testing.expectEqual(protocol.ErrorCode.bad_request, failure.value.@"error".code);
}

test "a truncated frame closes only that connection" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var broken = try ipc.connect(io, fixture.address());
    defer broken.close();
    try sendRequest(allocator, io, &broken, helloRequest());
    var broken_ack = try readResponse(allocator, io, &broken);
    defer broken_ack.deinit();

    try broken.writeAll("\x00\x00", .{ .duration = .{
        .clock = .awake,
        .raw = std.Io.Duration.fromNanoseconds(500 * std.time.ns_per_ms),
    } });
    broken.shutdown();
    try std.testing.expectError(
        frame.ReadError.EndOfStream,
        frame.read(&broken, allocator, frame.Deadline.in(io, 500)),
    );

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();
    try sendRequest(allocator, io, &conn, helloRequest());
    var ack = try readResponse(allocator, io, &conn);
    defer ack.deinit();
    try sendRequest(allocator, io, &conn, .{ .ping = {} });
    var pong = try readResponse(allocator, io, &conn);
    defer pong.deinit();
    try expectOkPong(pong.value);
}

test "a silent client is closed after the handshake deadline" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var silent = try ipc.connect(io, fixture.address());
    defer silent.close();

    try std.testing.expectError(
        frame.ReadError.EndOfStream,
        frame.read(&silent, allocator, frame.Deadline.in(io, 2000)),
    );

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();
    try sendRequest(allocator, io, &conn, helloRequest());
    var ack = try readResponse(allocator, io, &conn);
    defer ack.deinit();
}

test "two clients handshake and ping concurrently" {
    var fixture = try Fixture.init();
    defer fixture.deinit();

    const Result = struct {
        err: ?anyerror = null,
    };

    const Runner = struct {
        fixture: *Fixture,
        result: *Result,

        fn run(self: *@This()) void {
            if (pingClient(self.fixture)) |_| {
                self.result.err = null;
            } else |err| {
                self.result.err = err;
            }
        }
    };

    var first_result: Result = .{};
    var second_result: Result = .{};
    var first = Runner{ .fixture = &fixture, .result = &first_result };
    var second = Runner{ .fixture = &fixture, .result = &second_result };

    const first_thread = try std.Thread.spawn(.{}, Runner.run, .{&first});
    const second_thread = try std.Thread.spawn(.{}, Runner.run, .{&second});
    first_thread.join();
    second_thread.join();

    try std.testing.expectEqual(@as(?anyerror, null), first_result.err);
    try std.testing.expectEqual(@as(?anyerror, null), second_result.err);
}

fn pingClient(fixture: *Fixture) !void {
    const io = std.testing.io;
    const thread_allocator = std.heap.page_allocator;

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    try sendRequest(thread_allocator, io, &conn, helloRequest());
    var ack = try readResponse(thread_allocator, io, &conn);
    defer ack.deinit();

    try sendRequest(thread_allocator, io, &conn, .{ .ping = {} });
    var pong = try readResponse(thread_allocator, io, &conn);
    defer pong.deinit();
    try expectOkPong(pong.value);
}

test "after shutdown a new connection is refused" {
    const io = std.testing.io;
    var fixture = try Fixture.init();
    defer fixture.deinit();

    var conn = try ipc.connect(io, fixture.address());
    defer conn.close();

    try sendRequest(allocator, io, &conn, helloRequest());
    var ack = try readResponse(allocator, io, &conn);
    defer ack.deinit();

    try sendRequest(allocator, io, &conn, .{ .shutdown = {} });
    var shutdown = try readResponse(allocator, io, &conn);
    defer shutdown.deinit();
    try std.testing.expect(shutdown.value.ok.shutdown.accepted);

    fixture.server.stop();

    try std.testing.expectError(
        ipc.ConnectError.FileNotFound,
        ipc.connect(io, fixture.address()),
    );
}
