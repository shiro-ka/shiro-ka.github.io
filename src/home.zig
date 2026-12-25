const std = @import("std");
const Allocator = std.mem.Allocator;
const path = @import("path.zig");
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

const Account = struct {
    name: []const u8,
    uid: []const u8,
    dir: []const u8,
};

fn accounts(gpa: Allocator, io: std.Io) Allocator.Error![]const Account {
    const data = std.Io.Dir.cwd().readFileAlloc(io, "/etc/passwd", gpa, .unlimited) catch return &.{};
    var out: std.ArrayList(Account) = .empty;
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line| {
        var fields: [7][]const u8 = undefined;
        var n: usize = 0;
        var it = std.mem.splitScalar(u8, line, ':');
        while (it.next()) |f| : (n += 1) {
            if (n == 7) break;
            fields[n] = f;
        }
        if (n != 7) continue;
        try out.append(gpa, .{ .name = fields[0], .uid = fields[2], .dir = fields[5] });
    }
    return out.items;
}

fn homeOf(gpa: Allocator, io: std.Io, environ: *const std.process.Environ.Map, user: []const u8) Allocator.Error!?[]const u8 {
    if (user.len == 0) {
        if (environ.get("HOME")) |home| return home;
        const uid = try std.fmt.allocPrint(gpa, "{d}", .{std.os.linux.getuid()});
        for (try accounts(gpa, io)) |a| if (std.mem.eql(u8, a.uid, uid)) return a.dir;
        return null;
    }
    for (try accounts(gpa, io)) |a| if (std.mem.eql(u8, a.name, user)) return a.dir;
    return null;
}

pub fn expandUser(gpa: Allocator, problem: *Problem, io: std.Io, environ: *const std.process.Environ.Map, given: []const u8) Error![]const u8 {
    const p = try path.normalize(gpa, given);
    if (p.len == 0 or p[0] != '~') return p;
    const slash = std.mem.indexOfScalar(u8, p, '/') orelse p.len;
    const found = try homeOf(gpa, io, environ, p[1..slash]) orelse return problem.crash("RuntimeError");
    const trimmed = std.mem.trimEnd(u8, found, "/");
    const home = if (trimmed.len == 0) "/" else trimmed;
    if (slash == p.len) return path.normalize(gpa, home);
    return path.join(gpa, home, p[slash + 1 ..]);
}
