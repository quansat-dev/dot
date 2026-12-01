//! X11 protocol constants used by the X11 backend.

const x11 = struct {
    pub const c = @import("x11_c");
};

pub const key_press: u8 = @intCast(x11.c.KeyPress);
pub const key_release: u8 = @intCast(x11.c.KeyRelease);
pub const button_press: u8 = @intCast(x11.c.ButtonPress);
pub const button_release: u8 = @intCast(x11.c.ButtonRelease);
pub const motion_notify: u8 = @intCast(x11.c.MotionNotify);
pub const pointer_root: x11.c.Window = @intCast(x11.c.PointerRoot);
pub const record_from_server: c_int = x11.c.XRecordFromServer;
