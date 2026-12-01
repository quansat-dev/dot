//! X11 backend for the Linux OS

const std = @import("std");
const shared = @import("shared");
const syspoll = @import("syspoll");
const contract = @import("backend_contract");

const x11_connection = @import("connection.zig");
const x11_atoms = @import("atoms.zig");
const x11_apps = @import("apps.zig");
const x11_record = @import("record.zig");

pub const Backend = struct {
    io: std.Io,
    connection: x11_connection.Connection,
    atoms: x11_atoms.Atoms,
    apps: x11_apps.AppLookup,
    shutdown: ?*syspoll.Shutdown,

    record_state: x11_record.State,

    /// Opens the control and data X11 displays and interns the atoms used by the backend.
    pub fn init(options: contract.BackendInitOptions) !Backend {
        var connection = try x11_connection.open();
        errdefer connection.deinit();

        const atoms = try x11_atoms.intern(connection.control);

        var apps = x11_apps.AppLookup.init(options.allocator);
        errdefer apps.deinit();

        return .{
            .io = options.io,
            .connection = connection,
            .apps = apps,
            .atoms = atoms,
            .shutdown = options.shutdown,
            .record_state = undefined,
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
    pub fn listen(self: *Backend, sink: shared.Sink) !void {
        self.record_state.sink = sink;
        self.record_state = .{
            .io = self.io,
            .control = self.connection.control,
            .atoms = self.atoms,
            .apps = &self.apps,
            .sink = sink,
        };
        try x11_record.listen(self.connection.data, &self.record_state, self.shutdown);
    }
};
