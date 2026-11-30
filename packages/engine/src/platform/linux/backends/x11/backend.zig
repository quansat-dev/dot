//! Public X11 backend facade.
//!
//! This is the only file in the X11 backend module exposed to `main.zig`. All
//! Xlib interaction lives in the sibling modules.

const std = @import("std");
const model = @import("model");
const api = @import("backend_api");

const x11_connection = @import("connection.zig");
const x11_atoms = @import("atoms.zig");
const x11_apps = @import("apps.zig");
const x11_record = @import("record.zig");

pub const Options = x11_record.Options;

pub const Backend = struct {
    connection: x11_connection.Connection,
    atoms: x11_atoms.Atoms,
    apps: x11_apps.AppLookup,
    record_state: x11_record.State,
    shutdown_fd: ?std.posix.fd_t = null,

    /// Opens the control and data X11 displays and interns the atoms used by the backend.
    pub fn init(options: api.BackendInitOptions) !Backend {
        var connection = try x11_connection.open();
        errdefer connection.deinit();

        const atoms = try x11_atoms.intern(connection.control);

        return .{
            .connection = connection,
            .atoms = atoms,
            .apps = x11_apps.AppLookup.init(options.allocator),
            .record_state = .{
                .io = options.io,
                .control = connection.control,
                .atoms = atoms,
            },
            .shutdown_fd = options.shutdown_fd,
        };
    }

    /// Closes both X11 connections and releases the app-info cache.
    ///
    /// The data display is closed first: its XRecord async handler may still
    /// deliver already-queued intercepts during `XCloseDisplay`.
    pub fn deinit(self: *Backend) void {
        self.connection.deinit();
        self.apps.deinit();
    }

    /// Configures the XRecord context and blocks while delivering decoded events
    /// to `sink`.
    ///
    /// Configuration uses the control connection; the event stream uses the data
    /// connection. The context is created before it is enabled on `data`.
    pub fn listen(self: *Backend, sink: api.Sink) !void {
        self.record_state.apps = &self.apps;
        self.record_state.sink = sink;

        try x11_record.listen(self.connection.data, &self.record_state, self.shutdown_fd);
    }
};
