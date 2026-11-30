pub const BackendInitOptions = @import("backend_contract").BackendInitOptions;

/// Platform-specific mechanism for listening to global keyboard and mouse events;
/// depending on the build setup and current OS, the implementation will differ
pub const Backend = @import("backend").Backend;

pub const syspoll = @import("syspoll");
