const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const path = @import("path.zig");
const Files = @import("files.zig").Files;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

const SvgImg = struct {
    src: []const u8,
    alt: []const u8,
    rest: []const u8,
    end: usize,
};

pub fn find(doc: []const u8, i: usize) ?SvgImg {
    const head = "<img src=\"";
    if (!std.mem.startsWith(u8, doc[i..], head ++ "/")) return null;
    const src_start = i + head.len;
    const src_end = std.mem.indexOfScalarPos(u8, doc, src_start, '"') orelse return null;
    const src = doc[src_start..src_end];
    if (src.len < 6 or !std.mem.endsWith(u8, src, ".svg")) return null;
    const alt_head = "\" alt=\"";
    if (!std.mem.startsWith(u8, doc[src_end..], alt_head)) return null;
    const alt_start = src_end + alt_head.len;
    const alt_end = std.mem.indexOfScalarPos(u8, doc, alt_start, '"') orelse return null;
    const gt = std.mem.indexOfScalarPos(u8, doc, alt_end + 1, '>') orelse return null;
    return .{ .src = src, .alt = doc[alt_start..alt_end], .rest = doc[alt_end + 1 .. gt], .end = gt + 1 };
}

fn unescape(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out = s;
    inline for (.{ .{ "&quot;", "\"" }, .{ "&lt;", "<" }, .{ "&gt;", ">" }, .{ "&amp;", "&" } }) |pair| {
        out = try std.mem.replaceOwned(u8, gpa, out, pair[0], pair[1]);
    }
    return out;
}

pub fn embed(gpa: Allocator, problem: *Problem, files: Files, doc: []const u8, src_dir: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < doc.len) {
        const m = find(doc, i) orelse {
            try out.append(gpa, doc[i]);
            i += 1;
            continue;
        };
        const file = try path.join(gpa, src_dir, path.stripLeadingSlashes(try unescape(gpa, m.src)));
        if (!try files.isFile(problem, file)) return problem.fail("画像が無い: {s}", .{m.src});
        const svg = try files.readText(problem, file);
        if (std.mem.indexOf(u8, svg, "currentColor") == null) {
            try out.appendSlice(gpa, doc[i..m.end]);
        } else {
            const start = std.mem.indexOf(u8, svg, "<svg") orelse return problem.crash("ValueError");
            const body = unicode.strip(svg[start..]);
            if (m.alt.len > 0) {
                try out.print(gpa, "<svg role=\"img\" aria-label=\"{s}\"{s}{s}", .{ m.alt, m.rest, body[4..] });
            } else {
                try out.print(gpa, "<svg aria-hidden=\"true\"{s}{s}", .{ m.rest, body[4..] });
            }
        }
        i = m.end;
    }
    return out.items;
}
