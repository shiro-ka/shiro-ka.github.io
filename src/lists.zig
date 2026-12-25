const std = @import("std");

pub fn join(gpa: std.mem.Allocator, items: []const []const u8, sep: []const u8) error{OutOfMemory}![]const u8 {
    return std.mem.join(gpa, sep, items);
}

pub fn contains(items: []const []const u8, word: []const u8) bool {
    for (items) |item| {
        if (std.mem.eql(u8, item, word)) return true;
    }
    return false;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

pub fn sorted(gpa: std.mem.Allocator, items: []const []const u8) error{OutOfMemory}![]const []const u8 {
    const copy = try gpa.dupe([]const u8, items);
    std.mem.sort([]const u8, copy, {}, lessThan);
    return copy;
}
