const std = @import("std");
const Allocator = std.mem.Allocator;
const lists = @import("lists.zig");
const grid = @import("grid.zig");
const tree = @import("tree.zig");
const Node = tree.Node;
const isVoid = @import("parse.zig").isVoid;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

pub fn escapeAttr(gpa: Allocator, v: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (v) |c| switch (c) {
        '&' => try out.appendSlice(gpa, "&amp;"),
        '<' => try out.appendSlice(gpa, "&lt;"),
        '>' => try out.appendSlice(gpa, "&gt;"),
        '"' => try out.appendSlice(gpa, "&quot;"),
        else => try out.append(gpa, c),
    };
    return out.items;
}

fn addStyle(gpa: Allocator, node: *Node, decls: []const []const u8) Allocator.Error!void {
    var parts: std.ArrayList([]const u8) = .empty;
    try parts.appendSlice(gpa, decls);
    if (node.attrs.get("style")) |have| {
        if (have.len > 0) try parts.append(gpa, have);
    }
    try node.attrs.set(gpa, "style", try lists.join(gpa, parts.items, ";"));
}

fn layGrid(gpa: Allocator, problem: *Problem, node: *Node, where: []const u8) Error!void {
    const g = node.grid.?;
    var decls: std.ArrayList([]const u8) = .empty;
    try decls.appendSlice(gpa, &.{ "display:grid", "gap:var(--suisou-space-2)" });
    if (g.cols.len > 0) try decls.append(gpa, try std.mem.concat(gpa, u8, &.{ "grid-template-columns:", try grid.track(gpa, problem, g.cols, where) }));
    if (g.rows.len > 0) try decls.append(gpa, try std.mem.concat(gpa, u8, &.{ "grid-template-rows:", try grid.track(gpa, problem, g.rows, where) }));
    if (node.areas.items.len > 0) {
        var rows: std.ArrayList([]const u8) = .empty;
        var listed: std.ArrayList([]const u8) = .empty;
        for (node.areas.items) |row| {
            try rows.append(gpa, try std.mem.concat(gpa, u8, &.{ "'", try lists.join(gpa, row, " "), "'" }));
            for (row) |n| if (!std.mem.eql(u8, n, ".")) try listed.append(gpa, n);
        }
        try decls.append(gpa, try std.mem.concat(gpa, u8, &.{ "grid-template-areas:", try lists.join(gpa, rows.items, " ") }));
        for (node.children.items) |c| {
            if (c != .node or !lists.contains(listed.items, c.node.ident())) continue;
            try addStyle(gpa, c.node, &.{try std.mem.concat(gpa, u8, &.{ "grid-area:", c.node.ident() })});
        }
    }
    try addStyle(gpa, node, decls.items);
}

pub const Lines = std.ArrayList([]const u8);

fn pad(gpa: Allocator, depth: usize) Allocator.Error![]const u8 {
    const s = try gpa.alloc(u8, depth * 2);
    @memset(s, ' ');
    return s;
}

pub fn render(gpa: Allocator, problem: *Problem, child: tree.Child, out: *Lines, depth: usize) Error!void {
    switch (child) {
        .slot => return problem.fail("@content が骨格以外にある", .{}),
        .text => |text| return out.append(gpa, try std.mem.concat(gpa, u8, &.{ try pad(gpa, depth), text })),
        .node => |node| try renderNode(gpa, problem, node, out, depth),
    }
}

fn renderNode(gpa: Allocator, problem: *Problem, node: *Node, out: *Lines, depth: usize) Error!void {
    const tag = node.tag orelse {
        for (node.children.items) |c| try render(gpa, problem, c, out, depth);
        return;
    };
    if (node.grid != null) try layGrid(gpa, problem, node, try std.fmt.allocPrint(gpa, "{s}:{d}", .{ tag, node.line }));

    var attrs: std.ArrayList(u8) = .empty;
    for (node.attrs.items.items) |a| {
        if (a.value) |v| {
            try attrs.print(gpa, " {s}=\"{s}\"", .{ a.key, try escapeAttr(gpa, v) });
        } else {
            try attrs.print(gpa, " {s}", .{a.key});
        }
    }
    const p = try pad(gpa, depth);
    if (isVoid(tag)) {
        return out.append(gpa, try std.fmt.allocPrint(gpa, "{s}<{s}{s}>", .{ p, tag, attrs.items }));
    }
    const children = node.children.items;
    if (children.len == 0) {
        return out.append(gpa, try std.fmt.allocPrint(gpa, "{s}<{s}{s}></{s}>", .{ p, tag, attrs.items, tag }));
    }
    if (children.len == 1 and children[0] == .text) {
        return out.append(gpa, try std.fmt.allocPrint(gpa, "{s}<{s}{s}>{s}</{s}>", .{ p, tag, attrs.items, children[0].text, tag }));
    }
    try out.append(gpa, try std.fmt.allocPrint(gpa, "{s}<{s}{s}>", .{ p, tag, attrs.items }));
    for (children) |c| try render(gpa, problem, c, out, depth + 1);
    try out.append(gpa, try std.fmt.allocPrint(gpa, "{s}</{s}>", .{ p, tag }));
}

pub fn graft(gpa: Allocator, node: *const Node, page: *const Node) Allocator.Error!*Node {
    const new = try Node.create(gpa, node.tag);
    new.attrs = try node.attrs.clone(gpa);
    new.name = node.name;
    new.grid = node.grid;
    new.areas = node.areas;
    new.line = node.line;
    for (node.children.items) |c| switch (c) {
        .slot => try new.children.appendSlice(gpa, page.children.items),
        .node => |n| try new.children.append(gpa, .{ .node = try graft(gpa, n, page) }),
        .text => try new.children.append(gpa, c),
    };
    return new;
}
