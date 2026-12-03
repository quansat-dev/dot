const std = @import("std");

pub const platform = @import("platform");

const shared = @import("shared");
pub const time = shared.time;
pub const state = shared.state;
pub const app = shared.app;
pub const key = shared.key;
pub const event = shared.event;
pub const activity = shared.activity;
pub const logger = shared.logger;

pub const Engine = @import("engine.zig").Engine;
