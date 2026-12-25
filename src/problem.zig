const std = @import("std");

pub const Error = error{ BuildFailed, Crashed, OutOfMemory };

pub const Problem = struct {
    gpa: std.mem.Allocator,
    message: []const u8 = "",

    pub fn fail(self: *Problem, comptime fmt: []const u8, args: anytype) Error {
        self.message = try std.fmt.allocPrint(self.gpa, fmt, args);
        return error.BuildFailed;
    }

    pub fn crash(self: *Problem, comptime what: []const u8) Error {
        self.message = what;
        return error.Crashed;
    }
};
