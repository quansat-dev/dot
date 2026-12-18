//! X11 display connections owned by the backend.

const x11 = struct {
    pub const c = @import("x11_c");
};

pub const Connection = struct {
    /// Connection used for configuration and active-app queries.
    control: *x11.c.Display,

    /// Connection used exclusively for the XRecord event stream.
    data: *x11.c.Display,

    /// Closes both X11 connections.
    pub fn deinit(self: *Connection) void {
        _ = x11.c.XCloseDisplay(self.data);
        _ = x11.c.XCloseDisplay(self.control);
    }
};

/// Opens the control and data X11 displays.
pub fn open() !Connection {
    const control = x11.c.XOpenDisplay(null) orelse return error.ControlDisplayOpenFailed;
    errdefer _ = x11.c.XCloseDisplay(control);

    const data = x11.c.XOpenDisplay(null) orelse return error.DataDisplayOpenFailed;
    errdefer _ = x11.c.XCloseDisplay(data);

    return .{ .control = control, .data = data };
}
