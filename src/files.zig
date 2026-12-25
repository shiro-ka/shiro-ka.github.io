const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Dir = std.Io.Dir;
const unicode = @import("unicode.zig");
const path = @import("path.zig");
const lists = @import("lists.zig");
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

pub const Files = struct {
    io: Io,
    gpa: Allocator,

    fn cwd() Dir {
        return Dir.cwd();
    }

    fn kind(self: Files, problem: *Problem, p: []const u8) Error!?Io.File.Kind {
        const st = cwd().statFile(self.io, p, .{}) catch |err| switch (err) {
            error.FileNotFound, error.NotDir, error.SymLinkLoop => return null,
            else => return problem.crash("OSError"),
        };
        return st.kind;
    }

    pub fn exists(self: Files, problem: *Problem, p: []const u8) Error!bool {
        return try self.kind(problem, p) != null;
    }

    pub fn isFile(self: Files, problem: *Problem, p: []const u8) Error!bool {
        return try self.kind(problem, p) == .file;
    }

    pub fn isDir(self: Files, problem: *Problem, p: []const u8) Error!bool {
        return try self.kind(problem, p) == .directory;
    }

    pub fn readText(self: Files, problem: *Problem, p: []const u8) Error![]const u8 {
        const data = cwd().readFileAlloc(self.io, p, self.gpa, .unlimited) catch return problem.crash("OSError");
        if (!std.unicode.utf8ValidateSlice(data)) return problem.crash("UnicodeDecodeError");
        return unicode.universalNewlines(self.gpa, data);
    }

    pub fn write(self: Files, problem: *Problem, p: []const u8, data: []const u8) Error!void {
        cwd().writeFile(self.io, .{ .sub_path = p, .data = data }) catch return problem.crash("OSError");
    }

    pub fn removeTree(self: Files, problem: *Problem, p: []const u8) Error!void {
        cwd().deleteTree(self.io, p) catch return problem.crash("OSError");
    }

    pub fn makeDirs(self: Files, problem: *Problem, p: []const u8) Error!void {
        cwd().createDirPath(self.io, p) catch return problem.crash("OSError");
    }

    fn lessThan(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.order(u8, a, b) == .lt;
    }

    pub fn namesEndingWith(self: Files, problem: *Problem, dir: []const u8, suffix: []const u8) Error![]const []const u8 {
        var d = cwd().openDir(self.io, dir, .{ .iterate = true }) catch return &.{};
        defer d.close(self.io);
        var out: std.ArrayList([]const u8) = .empty;
        var it = d.iterate();
        while (it.next(self.io) catch return problem.crash("OSError")) |entry| {
            if (std.mem.endsWith(u8, entry.name, suffix)) try out.append(self.gpa, try self.gpa.dupe(u8, entry.name));
        }
        std.mem.sort([]const u8, out.items, {}, lessThan);
        return out.items;
    }

    pub fn copyTree(self: Files, problem: *Problem, from: []const u8, to: []const u8) Error!void {
        cwd().createDir(self.io, to, .default_dir) catch return problem.crash("OSError");
        var d = cwd().openDir(self.io, from, .{ .iterate = true }) catch return problem.crash("OSError");
        defer d.close(self.io);
        var it = d.iterate();
        while (it.next(self.io) catch return problem.crash("OSError")) |entry| {
            const src = try path.join(self.gpa, from, entry.name);
            const dst = try path.join(self.gpa, to, entry.name);
            const k = try self.kind(problem, src) orelse return problem.crash("shutil.Error");
            if (k == .directory) {
                try self.copyTree(problem, src, dst);
            } else {
                Dir.copyFile(cwd(), src, cwd(), dst, self.io, .{}) catch return problem.crash("OSError");
            }
        }
    }
};
