const std = @import("std");
const Allocator = std.mem.Allocator;

pub fn normalize(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    const root: []const u8 = if (std.mem.startsWith(u8, s, "//") and !std.mem.startsWith(u8, s, "///"))
        "//"
    else if (std.mem.startsWith(u8, s, "/"))
        "/"
    else
        "";
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, s, '/');
    while (it.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        try parts.append(gpa, part);
    }
    const joined = try std.mem.concat(gpa, u8, &.{ root, try std.mem.join(gpa, "/", parts.items) });
    return if (joined.len == 0) "." else joined;
}

pub fn join(gpa: Allocator, base: []const u8, child: []const u8) Allocator.Error![]const u8 {
    if (std.mem.startsWith(u8, child, "/")) return normalize(gpa, child);
    const b = try normalize(gpa, base);
    if (std.mem.eql(u8, b, ".")) return normalize(gpa, child);
    const sep: []const u8 = if (std.mem.endsWith(u8, b, "/")) "" else "/";
    return normalize(gpa, try std.mem.concat(gpa, u8, &.{ b, sep, child }));
}

pub fn name(p: []const u8) []const u8 {
    const i = std.mem.lastIndexOfScalar(u8, p, '/') orelse return p;
    return p[i + 1 ..];
}

pub fn stem(file_name: []const u8) []const u8 {
    const i = std.mem.lastIndexOfScalar(u8, file_name, '.') orelse return file_name;
    if (i > 0 and i < file_name.len - 1) return file_name[0..i];
    return file_name;
}

pub fn stripLeadingSlashes(s: []const u8) []const u8 {
    return std.mem.trimStart(u8, s, "/");
}
