# Roadmap: IPC-first engine control plane and daemonisation

## Context

The engine currently runs as a blocking foreground process (`dot engine run`) and
logs to stdout/stderr. `dot engine status` and `dot engine stop` are stubs.

The objective is to make the engine controllable while it runs, and then run it
detached in the background. This roadmap builds the control plane first so that
readiness, `status`, and `stop` all use the same mechanism:

1. establish the runtime paths,
2. build the IPC transport and protocol,
3. expose a control server in the foreground engine,
4. add daemonisation on top of IPC,
5. add Windows support and the plugin-facing API.

The control plane is authoritative from the start: the eventual daemon is just
"run the engine in a detached process that already serves IPC".

## Guiding principles

- **One authoritative control plane.** IPC is the source of truth for live
  status and shutdown. Files and signals are fallbacks, not primary mechanisms.
- **Transport is platform-specific; protocol is portable.**
  - `src/platform/ipc/` selects UDS or named pipes.
  - Protocol/messages live above the transport and stay OS-agnostic.
- **Engine stays unaware of daemonisation.** The engine only learns about a
  shutdown trigger; it does not know whether the trigger came from a signal or
  an IPC request.
- **Files are for persistence, discovery, and fallback.**
  - lock file: single-instance and liveness guard,
  - identity file: minimal external observability/force-kill fallback,
  - log file: persistent logs.
- **Small, versioned protocol.** Explicit version/capability handshake and
  bounded frames from day one.
- **Secure by default.** Runtime directory `0700`, files/sockets `0600`,
  bounded reads/writes, timeouts, and no trust in file contents.

## Phase 1: Platform paths and file primitives

### Goal

Resolve and create all runtime/state locations once, with correct lifetimes and
permissions.

### Deliverables

- New module: `packages/dot/src/platform/paths/`
  - `root.zig` — public API and path composition
  - `posix.zig` — XDG/home resolution
  - `windows.zig` — `%LOCALAPPDATA%` resolution
- Roots:
  - **state dir**: `$XDG_STATE_HOME/dot` or `~/.local/state/dot`
  - **runtime dir**: `$XDG_RUNTIME_DIR/dot`, fallback to state dir when unset
  - Windows: `%LOCALAPPDATA%\dot` for persistent data, with a per-user runtime
    subdirectory for ephemeral artifacts
- Resolved paths:
  - `log_path` (`engine.log`)
  - `lock_path` (`engine.lock`)
  - `identity_path` (`engine.json`)
  - `socket_path` (`engine.sock`; unused until Phase 2)
- Directory creation with `0700`, files with `0600`, socket with `0600`.
- Explicit env overrides for tests (`DOT_STATE_DIR`, `DOT_RUNTIME_DIR`).
- Socket path length validation against `sun_path` limits, with a clear error
  and fallback strategy.
- Unit tests for env precedence, fallbacks, permissions, and path composition.

### Acceptance

- `zig build test` passes.
- No dependency on `engine`, daemonisation, or IPC.
- Runtime and state artifacts have separate, documented locations.

## Phase 2: IPC transport and protocol foundation

### Goal

Provide a portable request/response channel with a POSIX UDS backend and a
protocol that can be tested without the engine.

### Deliverables

- New transport module: `packages/dot/src/platform/ipc/`
  - `root.zig` — selects backend and exposes `Listener`/`Connection`
  - `contract.zig` — `Address` (path or name), listen/accept/connect/read/write,
    close, timeouts
  - `posix.zig` — Unix domain socket implementation
  - `windows.zig` — stub; named pipe implementation in Phase 5
- Transport behavior:
  - listener creation and stale-socket handling,
  - one connection per accepted client (dedicated thread or `std.Io` task),
  - bounded reads/writes and per-request timeouts,
  - deterministic cleanup on shutdown.
- New protocol module: `packages/dot/src/control/protocol.zig`
  - length-prefixed JSON frames (4-byte length + payload),
  - maximum frame size,
  - explicit protocol `version`,
  - handshake: `hello` → capabilities,
  - requests: `status`, `shutdown`, `ping`,
  - responses: `ok` with payload, `error` with code/message,
  - structs for future `subscribe`/plugin methods.
- Security:
  - socket under a `0700` runtime dir, `0600` file permissions,
  - reject oversized frames,
  - never execute or trust client-supplied paths.
- Tests:
  - loopback client/server over a temporary socket,
  - handshake negotiation,
  - malformed JSON, truncated frame, oversized frame,
  - slow client / timeout behavior,
  - stale socket recovery.

### Acceptance

- A test client can connect, handshake, and exchange `ping`/`status`/`shutdown`
  with a test server.
- No engine or daemon code involved.

## Phase 3: Control plane in the foreground engine

### Goal

Make a foreground engine process controllable over IPC. `dot engine status` and
`dot engine stop` work before any daemonisation exists.

### Deliverables

- Engine shutdown refactor:
  - introduce a platform-agnostic `shared.Shutdown` trigger
    (atomic flag + wake notifier),
  - `Engine.run` accepts or owns this trigger,
  - the POSIX `Termination` adapter triggers it on `SIGINT`/`SIGTERM`,
  - the IPC `shutdown` request triggers the same object.
  - This removes the need for an in-process `raise(SIGTERM)` hack.
- Control server: `packages/dot/src/control/server.zig`
  - binds the socket before engine initialisation,
  - serves `starting` while the engine initialises,
  - transitions to `running` after `Engine.init` succeeds,
  - on init failure, serves `failed: <error>` briefly, then exits,
  - handles `hello`, `status`, `shutdown`, `ping`,
  - runs on a dedicated thread/task so it cannot block the engine tick loop.
- Control client: `packages/dot/src/control/client.zig`
  - connect with retry/timeout,
  - handshake and request helpers,
  - typed errors for "not running", "timeout", "protocol mismatch".
- CLI:
  - `dot engine status` — live data from IPC; if the socket is absent or
    refuses connection, report "not running".
  - `dot engine stop` — send `shutdown`, wait for the socket to close/process
    to exit; report timeout if it does not.
- Status payload:
  - pid, phase (`starting`/`running`/`failed`), started_at, uptime,
    version, protocol version/capabilities.
- Tests:
  - engine test harness or a fake work loop that exercises bind → starting →
    running → shutdown,
  - malformed client requests do not crash the server,
  - concurrent clients are handled,
  - shutdown is graceful and flushes activity.

### Acceptance

- Foreground engine + `dot engine status` works.
- `dot engine stop` shuts down the foreground engine through IPC, not signals.
- Existing signal-based shutdown still works.
- No daemon, PID file, or state file required for this phase.

## Phase 4: Daemonisation over IPC

### Goal

`dot engine run -d` starts a detached engine that serves the Phase 3 control
plane; `status` and `stop` work against it.

### Deliverables

- New module: `packages/dot/src/platform/daemon/`
  - `root.zig` — portable lifecycle orchestration
  - `contract.zig` — `Paths`, identity, spawn/stop options
  - `posix.zig` — `adopt()` → `setsid`, `requestStop()` → `SIGTERM`,
    `getPid()`
  - `windows.zig` — stub until Phase 5
  - `unsupported.zig` — explicit unsupported fallback
- Single-instance + identity:
  - exclusive, non-blocking lock on `engine.lock`, held for process lifetime,
  - OS releases the lock on exit/crash (no stale PIDs),
  - minimal identity file `engine.json`:
    `schema_version`, `pid`, `started_at`, `version`, `socket_path`,
  - written atomically via temp file + rename,
  - explicitly non-authoritative; IPC remains authoritative for phase/status.
- Detached spawn:
  - `dot engine run -d` spawns the same executable with a hidden
    `--daemon-child` flag,
  - child calls `adopt()` (`setsid`), claims the lock, binds IPC early,
    initialises the engine, and transitions to `running`,
  - `stdin` ignored; `stdout`/`stderr` redirected to `engine.log`,
  - stable working directory (runtime/state dir),
  - launcher waits for readiness via the IPC handshake rather than polling a
    phase file,
  - returns a useful startup error (`failed: ...`) or timeout + log path.
- CLI:
  - `dot engine run -d` — start detached and print PID/socket/log,
  - `dot engine run -d --replace` — `shutdown` via IPC, wait, then spawn,
  - `dot engine status` — IPC first; lock/identity fallback if the socket is
    unreachable,
  - `dot engine stop` — IPC `shutdown` first; lock + identity PID +
    `SIGTERM` fallback; `--force` (later) may use `SIGKILL`/`TerminateProcess`.
- Tests/integration script with isolated `DOT_RUNTIME_DIR`/`DOT_STATE_DIR`:
  - status → not running,
  - run -d → running,
  - second run -d → already running,
  - run -d --replace → new PID,
  - stop → stopped,
  - `kill -9` → stale socket recovered; status → not running; restart works,
  - socket unreachable while process alive → status reports fallback/unresponsive.

### Acceptance

- Full POSIX daemon lifecycle works: `run -d`, `status`, `stop`, `--replace`.
- IPC is the primary control path; signals and files are fallbacks.
- The identity/state file contains no live phase data.

## Phase 5: Windows, plugins, and hardening

### Goal

Complete the cross-platform story and expose the control plane to plugins.

### Deliverables

- Windows transport:
  - named pipe listener/client under a per-user namespace,
  - ACLs restricting access to the current user,
  - same protocol above the transport.
- Windows process lifecycle:
  - detached spawn with the appropriate creation flags,
  - graceful stop via the IPC pipe (no signal emulation),
  - no `TerminateProcess` except for explicit `--force`.
- Peer verification (where available):
  - Linux/BSD peer credentials to confirm the client UID,
  - Windows pipe ACLs.
- Plugin API on the same channel:
  - version/capability negotiation,
  - `subscribe` for events,
  - metadata submission,
  - backpressure/rate limits,
  - protocol evolution rules.
- Hardening:
  - connection limits and per-client timeouts,
  - bounded queues,
  - stale socket/pipe cleanup races,
  - path length limits,
  - malformed/oversized request tests,
  - terminal-escape sanitisation for paths/values printed by `status`.
- Documentation:
  - protocol specification and versioning policy,
  - security model (permissions, peer checks, threat model),
  - operations guide (paths, logs, recovery, force stop),
  - optional systemd user unit / login-start instructions.

### Acceptance

- Windows can start, query, and gracefully stop the daemon (once the engine
  input/termination backends exist).
- A plugin can connect, negotiate capabilities, and subscribe to events.
- Protocol and security docs are complete.

## Cross-cutting concerns

### Security

- Runtime dir `0700`; files/sockets `0600`.
- Avoid world-writable directories; prefer `XDG_RUNTIME_DIR`.
- No-follow opens / regular-file validation for lock, identity, and log.
- Treat identity/state files as untrusted input.
- Bound every read and frame; reject oversized payloads.
- Do not signal arbitrary PIDs without the lock and identity checks.
- No encryption for the local control plane; filesystem permissions and peer
  credentials are the boundary. Revisit encryption only for the activity store,
  which is separate from control/status data.

### Testing

- Unit tests per module (paths, protocol, transport).
- Loopback IPC tests without the engine.
- Foreground engine tests with a fake workload where possible; X11-based tests
  gated behind an environment check or `xvfb`.
- Integration script for daemon lifecycle.
- Fault injection: malformed frames, slow clients, stale sockets, `kill -9`,
  lock contention, log directory missing/permission denied.

### Compatibility

- Protocol version in the handshake.
- Capability flags so old/new CLI and engine can interoperate during upgrades.
- Identity file `schema_version` for external readers.
- Documented behavior when the socket exists but is stale or unresponsive.

## Out of scope (for now)

- TCP/REST server for browser extensions.
- Multiple engines per user or multi-user daemons.
- Plugin metadata schema and dashboard integration.
- Encryption at rest for the control plane.
- Cross-device sync.
- Automatic log rotation (external rotation or a later flag).

## Milestones

| Milestone | Phases | Outcome |
|---|---|---|
| M1 | 1 | Stable runtime/state paths and permissions |
| M2 | 2 | Testable IPC transport and versioned protocol |
| M3 | 3 | Foreground engine controllable via `status`/`stop` over IPC |
| M4 | 4 | `run -d`, `status`, `stop`, `--replace` on POSIX |
| M5 | 5 | Windows support, plugin API, hardening and docs |

## Open decisions

1. **Protocol encoding**: length-prefixed JSON (recommended) vs. newline-delimited
   JSON vs. a binary format.
2. **Server concurrency**: dedicated accept thread per connection vs. a
   `std.Io`-driven event loop.
3. **Socket address**: deterministic path under `$XDG_RUNTIME_DIR/dot`, with a
   documented fallback if the path exceeds `sun_path` limits.
4. **Identity file**: keep the minimal `engine.json` for external tools and
   force-kill fallback, or rely entirely on lock + IPC.
5. **Readiness failure reporting**: serve `failed: <error>` from the socket
   before exit (recommended) vs. rely on launcher timeout + log.
6. **Foreground single-instance**: claim the lock in Phase 3 (stricter) or rely
   on socket binding until Phase 4.
7. **`--force` stop**: define the escalation policy and timeout before
   implementing it.
