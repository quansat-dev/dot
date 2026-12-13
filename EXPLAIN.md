# `packages/dot/src/engine/control/protocol.zig` explained

This file defines the **wire contract** between a client and the `dot` engine's
control plane. It is deliberately a small, dependency-free module: it knows
nothing about sockets, threads, the engine loop, the CLI, or daemonisation. It
only defines:

1. what messages exist,
2. what fields those messages carry,
3. how those messages are encoded to and decoded from JSON, and
4. which protocol versions are compatible.

Everything that actually *uses* these messages — framing bytes, accepting a
connection, enforcing the `hello` handshake, changing engine state — lives in
neighbouring modules or future control-server/client code.

---

## 1. Where this file sits in the architecture

The control plane is layered:

```text
CLI / future plugin / daemon launcher
             │
       typed Request / Response        (protocol.zig — this file)
             │  JSON bytes
       length-prefixed frames            (frame.zig)
             │  byte stream
       Unix socket / named pipe          (platform/ipc/*)
```

- `platform/ipc/` supplies platform-specific byte-stream connections and maps
  OS errors to portable ones. It never interprets the bytes.
- `frame.zig` adds a 4-byte big-endian length header, enforces the maximum
  payload size, and applies a deadline to reads/writes. It never interprets the
  payload either, except to reuse `protocol.max_payload_len`.
- `protocol.zig` turns frame payloads into typed Zig values and back.
- A control server (currently modelled by the test fixture in
  `loopback.test.zig`, and planned for the real engine in Phase 3) owns the
  connection state machine: require `hello` first, then dispatch
  `ping`/`status`/`shutdown`.
- A control client and the `dot engine status` / `dot engine stop` commands
  will use the same request/response types.

This separation is why the protocol can be tested without starting an engine or
even opening a socket (`protocol.test.zig` only calls the codec). It is also why
changing the transport from Unix-domain sockets to Windows named pipes does not
require changing the protocol. Both the roadmap and `control/root.zig` call this
split “transport is platform-specific; protocol is portable.”

---

## 2. File header and shared constants

### Lines 1–5 — module documentation

```zig
//! Portable control protocol, version 1.
//!
//! Messages are JSON tagged unions. The active field name is the JSON key, so
//! requests are shaped as `{"ping":{}}` and responses as
//! `{"ok":{"pong":{}}}`.
```

The comment states the two central design choices:

- **Portable:** the format is JSON, independent of OS, compiler struct layout,
  and endianness. The only framing concern (length prefix) is outside this file.
- **Tagged unions:** Zig's `union(enum)` serializes its active field name as a
  one-key JSON object. The key is the command/result name and its value is the
  payload. This avoids a separate `"method"` field and makes an unknown method
  fail decoding instead of silently falling through.

The examples are part of the contract, not just illustration: `protocol.test.zig`
asserts the exact byte strings `{"ping":{}}` and `{"ok":{"pong":{}}}`. A `void`
payload is represented as `{}` (an empty JSON object), not `null`; Zig's JSON
decoder specifically accepts `{}` for a `void` union field.

### Lines 7–10 — imports, version, and size limit

```zig
const std = @import("std");

pub const version: u16 = 1;
pub const max_payload_len: usize = 64 * 1024;
```

- `std` is the only dependency. In particular this file does not import
  `engine`, the platform IPC layer, or `frame.zig`, which keeps the protocol
  reusable and unit-testable.
- `version` is the protocol version advertised in `hello` and `hello` responses
  and reported by `status`. It exists so incompatible peers fail early with a
  clear error instead of misinterpreting messages. `u16` leaves room for future
  versions while staying simple on the wire.
- `max_payload_len` is a shared 64 KiB ceiling for one JSON message. `frame.zig`
  re-exports it and refuses to read or write a larger frame, so the bound is
  enforced before a peer can make the other side allocate unbounded memory.
  Keeping the constant here rather than in `frame.zig` makes the message limit
  part of the protocol definition; the framing layer is one enforcement point.

There is no separate frame/message type in this file. A `Request` or `Response`
becomes UTF-8 JSON bytes; framing wraps those bytes later.

---

## 3. Message shape: requests, responses, and successes

### Lines 12–17 — `Request`

```zig
pub const Request = union(enum) {
    hello: Hello,
    ping: void,
    status: void,
    shutdown: void,
};
```

`Request` is everything a client can ask the engine to do in protocol v1:

- `hello` performs version/capability negotiation and must be the first request
  on a connection.
- `ping` is a lightweight liveness check with no payload.
- `status` asks for the live status snapshot.
- `shutdown` asks the engine to stop.

The union tag is the JSON key, so `.ping = {}` encodes as `{"ping":{}}`.
Because the enum of tags is closed, a message such as `{"subscribe":{}}`
fails to decode (tested in `protocol.test.zig`); adding a new request is an
intentional protocol change. The three `void` variants use `void` rather than
an empty struct to make “no arguments” explicit at the type level.

All four operations are request/response. There is no request ID, subscription
frame, or event push in v1; ordering is implicit in the single byte stream.
That is sufficient for the CLI's `status`/`stop` operations, while future
plugins that need asynchronous events or multiplexing will need an extended
protocol shape rather than a small field tweak.

### Lines 19–22 — `Response`

```zig
pub const Response = union(enum) {
    ok: Ok,
    @"error": ErrorBody,
};
```

A response envelope is either `ok` with a typed success payload or `error` with
a code and human-readable message. This separates failure handling from the
meaning of a particular command: any request can fail, and clients can inspect
the top-level tag before matching the success variant.

The field is spelled `@"error"` because `error` is a keyword in Zig. That is
purely a Zig identifier escape; the JSON key is still the ordinary string
`"error"`, as the test asserts with `{"error":{"code":"bad_request",...}}`.
The tagged-union rule produces the nested shape `{"ok":{...}}`; `Ok` then adds
the operation name, yielding the documented `{"ok":{"pong":{}}}`.

A client can therefore distinguish three levels without guesswork:

1. transport/schema failure (no decodable response),
2. protocol-level failure (`Response.error` with a structured code),
3. operation success (`Response.ok.<operation>`).

### Lines 24–29 — `Ok`

```zig
pub const Ok = union(enum) {
    hello: HelloAck,
    pong: void,
    status: Status,
    shutdown: ShutdownAck,
};
```

`Ok` mirrors the request variants one-for-one: `hello` gets `hello`,
`ping` gets `pong` (the naming change makes the response read naturally),
`status` gets `status`, and `shutdown` gets `shutdown`. Putting these behind a
second tagged union keeps response payloads typed: code handling `.status`
knows it has a `Status` value, and an accidental `.ping` success payload cannot
be constructed without the matching tag.

`pong` is `void`, so it encodes as `{"pong":{}}`. The other acknowledgements
carry data because negotiation and shutdown need to communicate more than
“success”.

---

## 4. Handshake data

### Lines 31–39 — `ClientInfo` and `ServerInfo`

```zig
pub const ClientInfo = struct {
    name: []const u8,
    version: []const u8,
};

pub const ServerInfo = struct {
    name: []const u8,
    version: []const u8,
};
```

Both sides identify themselves by a product/tool name and its application
version (for example `dot-cli` / `0.0.1` and `dot-engine` / `0.0.1`). The two
structs currently have identical fields but remain distinct types so the client
and server contracts can diverge later (for example adding platform, PID, or
build metadata on one side) without changing the other's schema.

These strings are borrowed slices when encoding and copied into the decoder's
arena when decoding; the protocol does not manage ownership beyond returning a
`std.json.Parsed` value.

### Lines 41–45 — `Hello`

```zig
pub const Hello = struct {
    protocol_version: u16,
    client: ClientInfo,
    capabilities: []const []const u8 = &.{},
};
```

`Hello` is the first request on a connection. It carries:

- `protocol_version`: the **wire protocol** version the client speaks, checked
  by `compatible`. This is unrelated to the client application's version in
  `ClientInfo`.
- `client`: identity for diagnostics.
- `capabilities`: optional default-empty list of feature names the client
  understands or wants. The default `&.{}` is a static empty slice, so a
  client can omit the field in JSON and still decode with defaults; it also
  allows fluent construction like `.{ .protocol_version = 1, .client = ... }`.

Capability names are free-form strings rather than an enum. That lets future
versions advertise features (for example `subscribe`) without changing the
`Hello` struct; peers negotiate by intersecting supported names. Unknown
capability strings themselves are not rejected by decoding, which is what
makes additive capability negotiation possible.

The handshake *ordering rule* (“first request must be `hello`”) is not encoded
in this type. It is a server policy, demonstrated in `loopback.test.zig`: a
first request other than `hello` gets `handshake_required`. Keeping policy out
of the data schema lets the protocol describe messages independently of the
state machine that serves them.

### Lines 47–51 — `HelloAck`

```zig
pub const HelloAck = struct {
    protocol_version: u16,
    server: ServerInfo,
    capabilities: []const []const u8 = &.{},
};
```

The server's handshake response mirrors the request: it states the protocol
version it accepted, identifies itself, and lists the features it supports.
The client can verify that the server's `protocol_version` matches its own and
inspect the capability list. `capabilities` defaults to empty for the same
reason as in `Hello`: optional on the wire and convenient for construction.

Together `Hello` and `HelloAck` make negotiation explicit before any command is
processed. Old/new CLI and engine versions can therefore fail with
`unsupported_protocol` instead of exchanging messages with different meanings,
and can discover optional features separately via capabilities.

---

## 5. Status and acknowledgement payloads

### Lines 53–57 — `Phase`

```zig
pub const Phase = enum {
    starting,
    running,
    failed,
};
```

`Phase` is the engine lifecycle state reported by `status`. It supports the
daemon-readiness workflow: a client can connect while the engine is still
`starting`, report normal operation once `running`, or surface startup failure
as `failed` with an explanatory `detail`. The enum is lowercase on the wire
because Zig serializes enum field names as-is (`Phase.running` becomes
`"running"`), matching the test's exact JSON.

It is a closed enum in v1. Adding a phase is a schema change that should be
handled with a protocol version bump (or treated carefully during compatible
evolution), unlike open-ended capability strings.

### Lines 59–68 — `Status`

```zig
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
```

This is the payload returned by `dot engine status` (and by the readiness check
for a detached daemon):

- `pid`: process ID, useful for logs/fallback tooling. `u32` is a portable
  integer representation of the platform PID.
- `phase`: current lifecycle phase.
- `started_at_ms` and `uptime_ms`: absolute start time and relative uptime in
  milliseconds. The `_ms` suffix makes units unambiguous; plain integers keep
  the wire format language-neutral (no Zig timestamp structs or clock epoch
  assumptions). `u64` avoids the 2038 problem and leaves plenty of range.
- `version`: the engine application version, distinct from the protocol
  version.
- `protocol_version`: the protocol version this server is speaking; clients
  can display/check it without relying only on the handshake.
- `capabilities`: supported feature list, repeated here so a status snapshot
  is self-contained.
- `detail`: optional diagnostic text. It defaults to `null` and is expected to
  explain a failure in `failed` phase. Because the encoder sets
  `.emit_null_optional_fields = false`, a `null` detail is omitted from JSON
  rather than written as `"detail":null`. The decoder restores the default
  `null` when the field is absent. Tests cover both omitted and present forms.

### Lines 70–72 — `ShutdownAck`

```zig
pub const ShutdownAck = struct {
    accepted: bool = true,
};
```

The shutdown response is `{"ok":{"shutdown":{"accepted":true}}}`. The boolean
makes the acknowledgement explicit: the server accepted the request, rather
than merely returning an empty success. The field defaults to `true` for
convenient construction, but because it is a non-optional field it is still
serialized in the canonical output (as the test expects).

`accepted` means “the shutdown request was accepted,” not “the process has
already exited.” The client still needs to wait for the socket to close or the
process to exit; the loopback tests model that separation by interrupting the
listener after sending the ack. The name leaves room for a future policy that
refuses shutdown under some conditions without changing the envelope.

---

## 6. Structured errors

### Lines 74–82 — `ErrorCode`

```zig
pub const ErrorCode = enum {
    bad_request,
    unsupported_protocol,
    unsupported_capability,
    handshake_required,
    unavailable,
    unimplemented,
    internal,
};
```

The error vocabulary lets clients make decisions without parsing the
human-readable message:

- `bad_request`: malformed/invalid JSON, unknown method, missing required
  field, invalid frame, duplicate `hello`, and similar client-side mistakes.
- `unsupported_protocol`: the `hello` protocol version is not supported.
- `unsupported_capability`: a requested feature is not available; reserved for
  capability negotiation as the surface grows.
- `handshake_required`: a request other than `hello` arrived before the
  handshake completed.
- `unavailable`: the server exists but cannot currently satisfy the request
  (for example not ready or resource exhaustion); reserved for later phases.
- `unimplemented`: the request is recognized but not implemented; useful for
  staged CLI/engine releases.
- `internal`: unexpected server-side failure, where the message carries details
  but the client should treat it as a server fault.

Some codes are already used by the loopback fixture (`bad_request`,
`unsupported_protocol`, `handshake_required`) and the others are part of the
v1 contract so clients can handle them before every server path exists. Like
`Phase`, this is a closed enum: adding a code is a schema evolution decision.

### Lines 84–87 — `ErrorBody`

```zig
pub const ErrorBody = struct {
    code: ErrorCode,
    message: []const u8,
};
```

Each error response pairs a stable machine-readable `code` with a free-form
human-readable `message`. The code is what programs branch on; the message is
for CLI output/logs and may change wording over time. This shape is used by
both `encodeResponse` and `decodeResponse`, and tests verify an exact
`{"error":{"code":"bad_request","message":"invalid JSON"}}` round trip.

`ErrorBody` lives at the protocol layer, so transport errors (connection
refused, timeout, truncated frame) remain separate: those come from
`platform/ipc` or `frame` before a `Response` can be decoded. A control client
will eventually translate both layers into user-facing CLI errors.

---

## 7. Decoding error surface

### Line 89 — `DecodeError`

```zig
pub const DecodeError = error{ InvalidJson, OutOfMemory };
```

Decoding exposes only two failures to callers:

- `OutOfMemory`, which callers may want to handle differently from bad input.
- `InvalidJson`, which deliberately collapses **all** other `std.json` errors:
  syntax errors, truncated input, unknown fields, unknown tagged-union tags,
  missing required fields, duplicate fields, wrong types, out-of-range numbers,
  and value-length limits.

The name `InvalidJson` is therefore slightly broader than “not syntactically
JSON”: it means “the payload is not a valid message of the requested type.”
That is a deliberate simplification for the control plane, where every invalid
message is answered with `bad_request` and the connection/server should keep
running. Folding schema failures into one error avoids leaking parser internals
or forcing every caller to enumerate the full `std.json` error surface. The
tests confirm malformed JSON, unknown methods, missing required fields, and
wrong `void` payloads all produce `InvalidJson`.

---

## 8. Version compatibility

### Lines 91–93 — `compatible`

```zig
pub fn compatible(protocol_version: u16) bool {
    return protocol_version == version;
}
```

Compatibility is exact equality for v1: only protocol version `1` is accepted.
This is the strictest and safest rule while the protocol is young. There is no
“range” or “minor version” negotiation yet, because the wire shapes have not
needed additive changes that would justify it. Tests cover `1` accepted and
`0`/`2` rejected.

The design allows a future `compatible` implementation to accept a range once
the protocol has a documented evolution policy; all callers ask the helper
rather than comparing constants themselves. Capabilities are a separate axis
from protocol versions: a peer with the same protocol version can advertise
different optional capabilities, and a peer with a different protocol version
must not get as far as capability negotiation.

---

## 9. Public encoding and decoding API

### Lines 95–109 — typed wrappers

```zig
pub fn encodeRequest(allocator: std.mem.Allocator, request: Request) error{OutOfMemory}![]u8 {
    return encode(allocator, request);
}

pub fn encodeResponse(allocator: std.mem.Allocator, response: Response) error{OutOfMemory}![]u8 {
    return encode(allocator, response);
}

pub fn decodeRequest(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(Request) {
    return decode(Request, allocator, bytes);
}

pub fn decodeResponse(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(Response) {
    return decode(Response, allocator, bytes);
}
```

These four functions are the public codec surface. The request/response
distinction is enforced at compile time: a server calls `decodeRequest` and
receives a `Request`; a client calls `decodeResponse` and receives a
`Response`. It cannot accidentally decode the wrong direction or pass a
`Request` where a `Response` is required. The separate names also make call
sites self-documenting.

Each encode function takes an allocator and returns a newly allocated slice
that the caller owns and must free (for example with `defer allocator.free(bytes)`).
This matches how `frame.write` accepts a borrowed `[]const u8`: the protocol
serializes into a temporary buffer, the frame layer writes it, and the caller
frees it. Decode takes a borrowed input slice plus an allocator and returns
`std.json.Parsed(T)`, which owns an arena containing all decoded strings and
slices; calling `.deinit()` releases them. The input byte buffer can be freed
immediately after decoding.

These wrappers are intentionally thin; there is no hidden global state,
connection, or thread affinity. That makes them safe to use from the single
accept/connection-thread model in the loopback fixture and from any future
`std.Io`-driven server.

---

## 10. Generic encoder

### Lines 111–115 — `encode`

```zig
fn encode(allocator: std.mem.Allocator, value: anytype) error{OutOfMemory}![]u8 {
    return std.json.Stringify.valueAlloc(allocator, value, .{
        .emit_null_optional_fields = false,
    });
}
```

The private generic helper is shared by `encodeRequest` and `encodeResponse`.
`std.json.Stringify.valueAlloc` allocates the complete JSON byte slice in one
call; its error set here is only `OutOfMemory`.

`emit_null_optional_fields = false` is the key wire-format option: optional
fields whose value is `null` are omitted. In v1 this affects `Status.detail`, so
a healthy/failed status without extra detail produces a compact message with
no `"detail":null`, while a present detail string still appears (both tested).
Non-optional fields, including defaults such as `capabilities = &.{}` and
`accepted = true`, are still emitted; this keeps the canonical output
predictable and the exact-string tests meaningful.

The helper does not impose `max_payload_len` itself. It will serialize whatever
value it is given; `frame.write` rejects empty or oversized encoded payloads
before putting bytes on the wire. That division keeps the protocol codec a
pure value-to-bytes operation while framing owns the stream-size invariant.

---

## 11. Generic decoder

### Lines 117–125 — `decode`

```zig
fn decode(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(T) {
    return std.json.parseFromSlice(T, allocator, bytes, .{
        .allocate = .alloc_always,
        .max_value_len = max_payload_len,
    }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidJson,
    };
}
```

`decode` is comptime-generic over the expected message type (`Request` or
`Response`) so the schema is checked directly by Zig's JSON parser. There is no
intermediate `std.json.Value` tree and no hand-written field validation: the
struct/union/enum declarations are the schema, and parsing into them rejects
unknown fields, wrong types, missing required fields, unknown tag names, and
invalid enum values by default.

The options are deliberate:

- `allocate = .alloc_always` copies every decoded string and slice into the
  parser's arena, even if the input buffer could have been sliced directly.
  This guarantees the returned `Parsed(T)` does not borrow the frame buffer.
  In practice the server reads a frame into a temporary allocation, decodes it,
  and frees the frame independently; the caller only has to call
  `parsed.deinit()`.
- `max_value_len = max_payload_len` passes the same 64 KiB ceiling into the
  JSON scanner's bounded-allocation path. Framing already refuses a payload
  larger than 64 KiB before it reaches this function, so this is defence in
  depth for JSON tokens/values encountered while decoding rather than a
  replacement for the total-frame limit in `frame.read`.
- `std.json.parseFromSlice` returns `std.json.Parsed(T)`, which owns the arena,
  the decoded value, and provides `deinit()`. The server fixture and tests use
  `defer request.deinit()` / `defer parsed.deinit()` consistently.

The `catch` collapses every non-allocation parser failure into
`error.InvalidJson`, as described above. The parser itself still validates the
entire JSON value; the protocol layer only translates its error surface.

---

## 12. Test hook

### Lines 127–129 — test block

```zig
test {
    std.testing.refAllDecls(@import("protocol.test.zig"));
}
```

When the control module's tests are built (through `control/root.zig` and the
engine test step), this block imports `protocol.test.zig` so its tests are
included. `refAllDecls` also forces semantic analysis of declarations imported
from that test file and helps catch unused/invalid declarations during
`zig build test`. The companion tests cover:

- version compatibility (`1` accepted, `0`/`2` rejected),
- exact tagged-union encodings for `ping` and nested `ok`/`pong`,
- `hello` round-trip and optional `capabilities` default,
- `status` with omitted/null `detail` and with failure detail,
- error envelope encoding/decoding,
- shutdown acknowledgement,
- malformed JSON, unknown methods, missing required fields, and non-object
  `void` payloads,
- and, through `loopback.test.zig`, the full handshake/command flow over a
  real temporary socket.

---

## 13. Design summary and bigger picture

The file is intentionally small because it encodes **only data and compatibility
rules**:

- **Necessary:** before the engine can be controlled over IPC, client and
  server need an agreed, versioned message format. Without it, CLI status/stop,
  daemon readiness, and future plugins would each invent ad-hoc byte protocols
  or couple directly to platform transport details.
- **Why JSON tagged unions:** JSON is human-readable and debuggable for a local
  developer tool, portable across OSes, and supported by Zig's standard
  library. Tagged unions make each message self-identifying, keep payload types
  tied to their command, and reject unknown commands. The cost is a compact
  but verbose wire format and strict decoding; v1 accepts that trade-off for a
  small control surface.
- **Why the envelope split (`Response` → `Ok` → operation):** it separates
  protocol errors from successful command results and lets every command reuse
  one error schema.
- **Why handshake fields and capabilities exist:** they let a newer CLI talk
  to an older engine (or vice versa) by failing on protocol mismatch early and
  negotiating optional features separately.
- **Why it only imports `std`:** the protocol must remain independent of engine
  state, socket implementation, and daemonisation. The same types will serve
  the foreground engine's control server, the CLI client, the detached daemon
  launcher's readiness check, and eventually plugin/event APIs.

Current scope is Phase 2 of the roadmap: the transport (`platform/ipc`),
framing (`frame.zig`), protocol types/codec (this file), and an end-to-end
loopback test server exist. The production engine still needs to embed the
control server, and the CLI still needs a real control client; those layers
will consume these types without changing the wire format. Later phases can
extend the message set (notably subscriptions for plugins, plus any additional
error/status detail) by evolving this file and the version/capability rules
together.
