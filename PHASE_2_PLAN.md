# Phase 2 Implementation Plan: IPC Transport and Protocol Foundation

Status: proposed

## Context

Phase 1 is implemented, but at `packages/dot/src/engine/platform/paths/`, not the
roadmap's `packages/dot/src/platform/paths/`.

Relevant current state:

- `packages/dot/src/engine/platform/root.zig` exposes `Paths`, `Input`, and
  `Termination`.
- Each platform backend follows the `root.zig` + `contract.zig` + `posix.zig` +
  `unsupported.zig` pattern.
- `Paths` already resolves and validates `socket_path` using
  `std.Io.net.UnixAddress`.
- `dot engine status` and `dot engine stop` are stubs.
- There is no IPC, control protocol, or daemon code yet.
- `zig build test` passes.
- Zig is `0.17.1`; the repo already uses `std.Io.net.UnixAddress`,
  `std.Thread`, `std.atomic.Value`, and `std.json`.

Recommended layout deviation: keep the implemented `src/engine/platform/...`
structure rather than moving to `src/platform/...`. Add transport under
`src/engine/platform/ipc/` and the control protocol under `src/engine/control/`,
exported through `engine.lib`. This preserves the existing module graph and avoids
build rewiring.

## Phase 2 shape

Phase 2 delivers three separable layers:

1. **Transport** (`platform/ipc`) - raw byte connections over POSIX UDS.
2. **Protocol** (`control/protocol.zig`) - portable JSON message types, version,
   capabilities, and encode/decode helpers.
3. **Framing** (`control/frame.zig`) - length-prefixed frames, bounded reads and
   writes, and deadline handling.

No engine, CLI, daemon, lock file, identity file, or log-redirection changes in
this phase.

## Socket type

The Unix domain socket is a **stream socket** (`SOCK_STREAM`), not a datagram
socket.

The planned transport uses `std.Io.net.UnixAddress.listen()` and `.connect()`,
which are stream-oriented and return `std.Io.net.Stream`. There is no
`UnixAddress` datagram wrapper in `std.Io.net`; a datagram implementation would
require raw `std.posix` syscalls.

Stream is the correct fit because:

- the protocol is connection-oriented: one `hello` handshake followed by
  multiple requests on the same session;
- requests and responses are ordered and bidirectional;
- the 4-byte length prefix supplies message boundaries, so datagram message
  boundaries are unnecessary;
- datagram UDS would remove `accept`/connection lifecycle, require each client
  to bind its own address or use unnamed sockets plus peer credentials, and
  complicate timeouts and future server-push events;
- stream UDS maps naturally to the Phase 5 Windows named-pipe model;
- `io.operateTimeout(.net_read/.net_write)` is designed around connected
  streams.

## Recommended decisions for roadmap open items

| Decision | Recommendation |
| --- | --- |
| Encoding | Length-prefixed JSON: 4-byte big-endian payload length + JSON payload. |
| Concurrency | Dedicated accept thread plus one thread per accepted connection, consistent with existing `std.Thread` usage. |
| Socket address | `Paths.socket_path`, already validated by Phase 1. |
| Identity/lock | Defer to Phase 4. Transport bind alone enforces one live listener. |
| Readiness failure | Define `phase = failed` and `detail` now; serving it is Phase 3. |
| `--force` | Defer escalation policy to Phase 4. |

## Proposed file layout

```text
packages/dot/src/engine/platform/ipc/
  root.zig            # backend selection + public Listener/Connection/Address
  contract.zig        # Address, options, semantic error sets
  posix.zig           # Unix domain socket implementation
  posix.test.zig      # bind/stale/permissions/timeout tests
  windows.zig         # Phase 5 stub
  unsupported.zig     # non-POSIX fallback

packages/dot/src/engine/control/
  root.zig            # exports Protocol + Frame; later Client/Server
  protocol.zig        # message types, version, capabilities, JSON encode/decode
  frame.zig           # 4-byte framing + deadline-bounded read/write
  protocol.test.zig   # JSON/schema tests
  frame.test.zig      # framing fault tests
  loopback.test.zig   # test server/client over a real temporary socket
```

Modify:

```text
packages/dot/src/engine/platform/root.zig   # add Ipc + IpcContract
packages/dot/src/engine/root.zig            # add lib.control and test refs
```

No `build.zig` changes and no new dependencies are required.

## Transport contract

`platform/ipc/contract.zig` mirrors the existing path and termination contracts:

```zig
pub const Address = union(enum) {
    /// POSIX Unix-domain socket path.
    path: []const u8,
    /// Windows named-pipe name; Phase 5.
    name: []const u8,
};

pub const ListenOptions = struct {
    /// Probe and remove a stale socket after AddressInUse.
    recover_stale: bool = true,
    /// Reject a parent directory with group/other permission bits.
    require_private_dir: bool = true,
};
```

Separate semantic error sets map OS failures rather than exposing every backend
error:

- `BindError`: `UnsupportedOS`, `UnsupportedAddress`, `PathTooLong`,
  `AddressInUse`, `AddressNotSocket`, `InsecureDirectory`, `PermissionDenied`,
  `NotDir`, `ReadOnlyFileSystem`, `SystemResources`, `Unexpected`.
- `ConnectError`: `UnsupportedOS`, `PathTooLong`, `ConnectionRefused`,
  `FileNotFound`, `PermissionDenied`, `SystemResources`, `Unexpected`.
- `AcceptError`: `Closed`, `UnsupportedOS`, `SystemResources`, `Unexpected`.
- `ReadError`: `EndOfStream`, `Timeout`, `TimeoutUnsupported`,
  `ConnectionReset`, `SystemResources`, `Unexpected`.
- `WriteError`: `Timeout`, `TimeoutUnsupported`, `BrokenPipe`,
  `ConnectionReset`, `SystemResources`, `Unexpected`.

Include `std.Io.Cancelable` where blocking operations may return
`error.Canceled`.

`platform/ipc/root.zig` follows the existing backend switch:

```zig
const backend = switch (builtin.os.tag) {
    .linux, .macos, .freebsd, .netbsd, .openbsd, .dragonfly, .illumos => @import("posix.zig"),
    .windows => @import("windows.zig"),
    else => @import("unsupported.zig"),
};

pub const Address = contract.Address;
pub const Listener = backend.Listener;
pub const Connection = backend.Connection;

pub fn address(socket_path: []const u8) Address {
    return switch (builtin.os.tag) {
        .windows => .{ .name = socket_path }, // Phase 5 may transform this
        else => .{ .path = socket_path },
    };
}
```

A `windows.zig` compile-error stub is most consistent with the existing
`input` and `termination` stubs. If buildability on Windows matters now, use a
runtime `error.UnsupportedOS` stub instead.

## POSIX transport implementation

### Listener

```zig
pub const Listener = struct {
    io: std.Io,
    server: std.Io.net.Server,
    path_buf: [std.Io.net.UnixAddress.max_len]u8,
    path_len: usize,

    pub fn bind(io: std.Io, address: Address, options: ListenOptions) BindError!Listener;
    pub fn accept(self: *Listener) AcceptError!Connection;
    pub fn interrupt(self: *Listener) void;
    pub fn deinit(self: *Listener) void;
    pub fn path(self: *const Listener) []const u8;
};
```

Bind algorithm:

1. Reject `.name` on POSIX with `UnsupportedAddress`.
2. Copy the path into `path_buf` and validate with
   `std.Io.net.UnixAddress.init`; map `NameTooLong` to `PathTooLong`.
3. If `require_private_dir`, `statFile` the parent directory with
   `follow_symlinks = false`; require `.directory` and `mode & 0o077 == 0`.
4. Try `UnixAddress.listen(io, .{})`.
5. On `error.AddressInUse`:
   - `statFile` the path without following symlinks.
   - If it is not `.unix_domain_socket`, return `AddressNotSocket` and never
     unlink it.
   - Probe with `UnixAddress.connect`.
   - If connect succeeds, a live server exists: return `AddressInUse` and leave
     the socket alone.
   - If connect fails with `ConnectionRefused` or `FileNotFound` and
     `recover_stale`, unlink and retry listen once.
6. On success, `setFilePermissions(.cwd(), io, path, 0o600,
   .{ .follow_symlinks = false })`. On chmod failure, close and unlink before
   returning.

The parent-directory check limits the bind-to-chmod permission window; the
`0700` runtime directory remains the real boundary.

`interrupt()` calls `io.vtable.netShutdown(io.userdata,
server.socket.handle, .both)`. On Linux this wakes a blocked `accept` with
`EINVAL`, which `std.Io` maps to `SocketNotListening`; map that to `error.Closed`
in `accept()`.

`deinit()` must only run after the accept thread has stopped: close the server,
then unlink the socket path, ignoring `FileNotFound`.

### Connection

```zig
pub const Connection = struct {
    io: std.Io,
    stream: std.Io.net.Stream,

    pub fn read(self: *Connection, buf: []u8, timeout: std.Io.Timeout) ReadError!usize;
    pub fn readExact(self: *Connection, buf: []u8, timeout: std.Io.Timeout) ReadError!void;
    pub fn writeAll(self: *Connection, bytes: []const u8, timeout: std.Io.Timeout) WriteError!void;
    pub fn shutdown(self: *Connection) void;
    pub fn close(self: *Connection) void;
};
```

Use `io.operateTimeout(.{ .net_read = ... }, timeout)` and
`io.operateTimeout(.{ .net_write = ... }, timeout)`:

- A single frame must use one deadline, not a fresh timeout per syscall, to
  prevent slowloris-style trickling.
- `readExact` loops until the buffer is full; `0` bytes means `EndOfStream`.
- `writeAll` loops until the slice is consumed.
- On timeout, EOF, or reset, the caller must close the connection; do not
  attempt to resync the stream.
- Document one concurrent reader and one concurrent writer per connection.
  `shutdown()` is the cross-thread cancellation mechanism for a blocked read.

## Protocol v1

### Frame

```text
[u32 big-endian payload_len][payload bytes]
payload_len = JSON payload size only
max payload = 64 KiB
max frame   = 4 + 64 KiB
```

Reject `payload_len == 0` and `payload_len > max` before allocating or reading
the payload.

`control/frame.zig`:

```zig
pub const Deadline = struct {
    at: std.Io.Clock.Timestamp,
    pub fn in(io: std.Io, milliseconds: u32) Deadline;
    pub fn timeout(self: Deadline) std.Io.Timeout;
};

pub fn read(
    conn: *platform.Ipc.Connection,
    allocator: std.mem.Allocator,
    deadline: Deadline,
) ReadError![]u8;

pub fn write(
    conn: *platform.Ipc.Connection,
    payload: []const u8,
    deadline: Deadline,
) WriteError!void;
```

`read` reads the header, validates the length, allocates exactly that payload,
and reads it fully. `write` writes the header and payload under the same
deadline. Both are bounded, and allocation ownership is explicit.

### Messages

Use `std.json` tagged-union encoding. The active union field name is the JSON
key, so wire shapes are explicit and easy to test.

```zig
pub const version: u16 = 1;
pub const max_payload_len: usize = 64 * 1024;

pub const Request = union(enum) {
    hello: Hello,
    ping: void,
    status: void,
    shutdown: void,
};

pub const Response = union(enum) {
    ok: Ok,
    @"error": ErrorBody,
};

pub const Ok = union(enum) {
    hello: HelloAck,
    pong: void,
    status: Status,
    shutdown: ShutdownAck,
};
```

Payload types:

```zig
pub const ClientInfo = struct { name: []const u8, version: []const u8 };
pub const ServerInfo = struct { name: []const u8, version: []const u8 };

pub const Hello = struct {
    protocol_version: u16,
    client: ClientInfo,
    capabilities: []const []const u8 = &.{},
};

pub const HelloAck = struct {
    protocol_version: u16,
    server: ServerInfo,
    capabilities: []const []const u8 = &.{},
};

pub const Phase = enum { starting, running, failed };

pub const Status = struct {
    pid: u32,
    phase: Phase,
    started_at_ms: u64,
    uptime_ms: u64,
    version: []const u8,
    protocol_version: u16,
    capabilities: []const []const u8 = &.{},
    detail: ?[]const u8 = null,
};

pub const ShutdownAck = struct { accepted: bool = true };

pub const ErrorCode = enum {
    bad_request,
    unsupported_protocol,
    unsupported_capability,
    handshake_required,
    unavailable,
    unimplemented,
    internal,
};

pub const ErrorBody = struct {
    code: ErrorCode,
    message: []const u8,
};
```

Wire examples:

```json
// client -> server
{"hello":{"protocol_version":1,"client":{"name":"dot-cli","version":"0.0.1"},"capabilities":["ping","status","shutdown"]}}

// server -> client
{"ok":{"hello":{"protocol_version":1,"server":{"name":"dot-engine","version":"0.0.1"},"capabilities":["ping","status","shutdown"]}}}

{"ping":{}}
{"ok":{"pong":{}}}

{"status":{}}
{"ok":{"status":{"pid":1234,"phase":"running","started_at_ms":1760000000000,"uptime_ms":1234,"version":"0.0.1","protocol_version":1,"capabilities":["ping","status","shutdown"]}}}

{"shutdown":{}}
{"ok":{"shutdown":{"accepted":true}}}

{"error":{"code":"bad_request","message":"invalid JSON"}}
```

Encoding and decoding helpers:

```zig
pub const DecodeError = error{ InvalidJson, OutOfMemory };

pub fn encodeRequest(allocator, req: Request) error{OutOfMemory}![]u8;
pub fn encodeResponse(allocator, res: Response) error{OutOfMemory}![]u8;
pub fn decodeRequest(allocator, bytes: []const u8) DecodeError!std.json.Parsed(Request);
pub fn decodeResponse(allocator, bytes: []const u8) DecodeError!std.json.Parsed(Response);

pub fn compatible(protocol_version: u16) bool {
    return protocol_version == version;
}
```

Use `emit_null_optional_fields = false` so `detail` is omitted when null.

### Handshake and error policy

- The first frame on every connection must be `hello`.
- A non-hello first request gets `error{code="handshake_required"}` and the
  connection closes.
- A protocol version mismatch gets `error{code="unsupported_protocol"}`; the
  server's supported version is in the message for now.
- The `hello` response advertises the server's exact protocol version and
  capabilities.
- After handshake, `ping`, `status`, and `shutdown` are served.
- Unknown or invalid JSON gets `bad_request`; do not reflect client payloads in
  error messages.
- A well-formed but unadvertised method gets `unimplemented`; the connection may
  stay open.
- An oversized frame is rejected from the header alone, then `bad_request` is
  sent if the stream is still usable, and the connection closes.
- Truncated frames and timeouts close the connection silently; there is no
  resynchronization attempt.
- Errors from client input must never trigger `assert`, `unreachable`, or a
  panic.

### Future subscribe/plugin methods

Reserve the extension point, but do not implement plugin payload schemas in
Phase 2. The `Response` envelope can add an `event` variant later without
breaking v1 clients, and the `Ok` envelope can add a `subscribe` acknowledgement.
If the roadmap's "structs for future subscribe/plugin methods" must be literal,
add a minimal `Subscribe { events: []const []const u8 }` type now, but leave it
out of `Request` and unadvertised until Phase 5. Do not freeze the metadata
schema yet.

## Test plan

### Transport (`posix.test.zig`)

| Test | Assertion |
| --- | --- |
| bind creates socket | Socket exists, mode is `0600`, parent remains private |
| deinit cleanup | After deinit, socket path is gone |
| bind stale socket | Create a listener, close it without unlinking; second bind recovers and accepts |
| bind live socket | Second bind returns `AddressInUse` and does not unlink the live socket |
| regular file at socket path | `AddressNotSocket`, file untouched |
| insecure parent dir | `InsecureDirectory` |
| oversized path | `PathTooLong` before filesystem access |
| connect when absent | `FileNotFound` or `ConnectionRefused` mapped sensibly |
| read deadline | Client sends nothing; `readExact` returns `Timeout` |
| interrupt accept | Blocked accept thread exits after `interrupt()` |
| concurrent connections | Two clients connect and exchange bytes independently |

Use a short, unique test directory such as
`/tmp/dot-ipc-<pid>-<counter>/engine.sock` to stay under `sun_path` limits.
Clean up with `deleteTree` in a `defer`.

### Protocol (`protocol.test.zig`)

- Round-trip every request and response variant.
- Assert the exact tagged-union envelope for `ping`, `status`, and `error`.
- Assert `Phase` and `ErrorCode` serialize as strings.
- Decode malformed JSON and expect `InvalidJson`.
- Decode an unknown method and expect `InvalidJson`.
- Decode a missing required field and expect `InvalidJson`.
- Verify null `detail` is omitted.
- Verify missing optional capabilities and detail fields decode with defaults.

### Framing (`frame.test.zig`)

- Round-trip a payload.
- Reject zero length.
- Reject length above `max_payload_len`.
- Truncated header returns `EndOfStream`.
- Truncated payload returns `EndOfStream`.
- Slow or partial payload returns `Timeout`.
- Ensure no allocation occurs for an oversized frame.

### Loopback (`loopback.test.zig`)

Implement a small test server in this file using the new transport and protocol.
It should mirror the intended Phase 3 server without importing `Engine`:

1. Bind to a temporary socket.
2. Accept in a dedicated thread.
3. Spawn one thread per connection.
4. Enforce a handshake deadline.
5. Serve `ping`, `status`, and `shutdown`.
6. On shutdown, write the acknowledgement, then interrupt the listener and stop.

Tests:

- Client connects, handshakes, sends `ping`, `status`, and `shutdown` on one
  connection; receives valid responses; socket is removed afterward.
- Wrong protocol version produces `unsupported_protocol`.
- Non-hello first request produces `handshake_required`.
- Malformed JSON produces `bad_request`; server survives and a later good client
  succeeds.
- Oversized frame produces `bad_request`; server survives.
- Truncated or partial frame closes the connection; server survives.
- Slow client that sends no hello is closed after the handshake deadline.
- Two concurrent clients both handshake and ping.
- After shutdown, a new connect fails like "not running".

Use bounded deadlines on both client and server sides so a test bug cannot hang
the suite. Track active connection threads in the fixture and join them during
teardown.

## Implementation order

1. **Transport contract and root**
   - Add `contract.zig`, `root.zig`, `windows.zig`, and `unsupported.zig`.
   - Export `Ipc` and `IpcContract` from `platform/root.zig`.

2. **POSIX listener**
   - Path copy, parent permission check, stale recovery, chmod, accept,
     interrupt, and deinit.
   - Add `posix.test.zig` for the transport lifecycle.

3. **POSIX connection**
   - Deadline-aware `read`, `readExact`, `writeAll`, `shutdown`, and `close`.
   - Add timeout and concurrent-connection tests.

4. **Protocol**
   - Add `protocol.zig` message types, version and capability rules, and
     encode/decode helpers.
   - Add `protocol.test.zig`.

5. **Framing**
   - Add `frame.zig` and `frame.test.zig`.
   - Use one deadline per frame.

6. **Loopback integration**
   - Add the test server and client in `loopback.test.zig`.
   - Cover handshake, all three commands, malformed input, slow clients,
     stale and live sockets, and concurrency.

7. **Exports and verification**
   - Add `lib.control` to `engine/root.zig` and include it in the root test
     block.
   - Run `zig fmt` and `zig build test`.

Suggested commit slices:

```text
feat(platform.ipc): add posix transport with stale socket recovery
feat(control.protocol): add framed json protocol v1
test(control.protocol): add loopback and fault-injection coverage
chore(engine): export ipc and control modules
```

## Risks and follow-ups

- **Roadmap layout mismatch:** Phase 1 lives under `src/engine/platform`; this
  plan follows that. The roadmap text should eventually be updated, but moving
  existing code is unnecessary churn.
- **Stale-socket race:** Probe-then-unlink is safe against a live listener but
  not against two processes racing to recover the same stale socket. Phase 4's
  exclusive lock resolves this; Phase 2 tests are single-process.
- **Accept cancellation:** `shutdown(2)` on a listening socket wakes `accept` on
  Linux and is documented by `std.Io`. Verify macOS/BSD behavior; if it differs,
  replace the accept loop with a `poll`/self-pipe design in the POSIX backend.
- **Permission window:** The socket is created before `chmod 0600`; the `0700`
  runtime directory is the actual boundary. Keep the parent-directory check.
- **Long test paths:** `sun_path` is small; keep temporary socket paths short
  and under `/tmp`.
- **Tagged-union wire shape:** `std.json` encodes `{"status":...}` and
  `{"ok":{...}}`; lock this with exact-shape tests so plugin implementations are
  not surprised.
- **No request IDs:** The current protocol is strictly synchronous per
  connection. Add an envelope `id` later only if pipelining or multiplexed
  subscriptions require it.
- **Subscribe and metadata:** Defer the wire variants and plugin metadata schema
  to Phase 5; reserve the extension point now.

## Acceptance checklist

- [ ] `zig build test` passes with the new transport, protocol, framing, and
      loopback tests.
- [ ] A test client connects over a real UDS, completes a version and capability
      handshake, and exchanges `ping`, `status`, and `shutdown`.
- [ ] Listeners handle stale sockets without unlinking live ones.
- [ ] Socket files are `0600`, the parent must be private, and cleanup removes
      the socket.
- [ ] Oversized, malformed, truncated, and slow frames are rejected without
      crashing the test server.
- [ ] Concurrent clients are handled independently.
- [ ] No `Engine`, daemon, CLI, lock, or identity-file code is involved in the
      Phase 2 implementation.
