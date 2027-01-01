const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const lists = @import("lists.zig");
const inline_text = @import("inline_text.zig");
const tree = @import("tree.zig");
const Node = tree.Node;
const render = @import("render.zig");
const links = @import("links.zig");
const Directives = @import("parse.zig").Directives;
const Vocab = @import("vocab.zig").Vocab;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

const separator = "×";
const transition_css = @embedFile("transition.css");

pub const Page = struct {
    directives: Directives,
    root: *Node,
};

fn rootAttrs(gpa: Allocator, problem: *Problem, shell: *const Directives, vocab: *const Vocab) Error![]const u8 {
    var tokens: std.ArrayList([]const u8) = .empty;
    for (try unicode.words(gpa, shell.one("palette", ""))) |t| {
        if (!std.mem.eql(u8, t, separator)) try tokens.append(gpa, t);
    }
    for (tokens.items) |t| {
        var known = false;
        for (vocab.palette) |p| {
            for (p.groups) |g| if (lists.contains(g, t)) {
                known = true;
            };
        }
        if (known) continue;
        var choices: std.ArrayList([]const u8) = .empty;
        for (vocab.palette) |p| {
            for (p.groups) |g| try choices.append(gpa, try lists.join(gpa, g, " "));
        }
        return problem.fail("@palette: `{s}` は選べない。取れるのは … {s}", .{ t, try lists.join(gpa, choices.items, " × ") });
    }
    var out: std.ArrayList(u8) = .empty;
    for (vocab.palette) |p| {
        var picked: std.ArrayList([]const u8) = .empty;
        for (p.groups) |group| {
            var hits: std.ArrayList([]const u8) = .empty;
            for (tokens.items) |t| if (lists.contains(group, t)) try hits.append(gpa, t);
            if (hits.items.len > 1) {
                return problem.fail("@palette: {s} は同じ組から2つ選んでいる", .{try lists.join(gpa, hits.items, " と ")});
            }
            if (hits.items.len == 0 and tokens.items.len > 0) {
                return problem.fail("@palette: {s} から1つ要る。欠けると指定した色が当たらない", .{try lists.join(gpa, group, " / ")});
            }
            try picked.appendSlice(gpa, hits.items);
        }
        if (picked.items.len > 0) {
            try out.print(gpa, " data-suisou-{s}=\"{s}\"", .{ p.attr, try lists.join(gpa, picked.items, " ") });
        }
    }
    return out.items;
}

fn hasBody(node: *const Node) bool {
    for (node.children.items) |c| {
        if (c == .node and c.node.tag != null and std.mem.eql(u8, c.node.tag.?, "body")) return true;
    }
    return false;
}

pub fn build(gpa: Allocator, problem: *Problem, shell: Page, page: Page, vocab: *const Vocab, pages: []const []const u8, current: []const u8) Error![]const u8 {
    const sd = &shell.directives;
    const pd = &page.directives;
    const site = sd.one("site", "");
    const title = pd.one("title", "");
    const full = if (title.len > 0 and site.len > 0)
        try std.mem.concat(gpa, u8, &.{ title, " | ", site })
    else if (title.len > 0) title else site;

    const root_attrs = try rootAttrs(gpa, problem, sd, vocab);

    var head: std.ArrayList([]const u8) = .empty;
    try head.append(gpa, "<meta charset=\"utf-8\">");
    try head.append(gpa, "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">");
    try head.append(gpa, try std.fmt.allocPrint(gpa, "<title>{s}</title>", .{try inline_text.escapeQuotes(gpa, full)}));
    const icon = sd.one("favicon", "");
    if (icon.len > 0) try head.append(gpa, try std.fmt.allocPrint(gpa, "<link rel=\"icon\" href=\"{s}\">", .{try inline_text.quoted(gpa, icon)}));
    for (sd.get("css") orelse &.{}) |css| {
        try head.append(gpa, try std.fmt.allocPrint(gpa, "<link rel=\"stylesheet\" href=\"{s}\">", .{try inline_text.quoted(gpa, css)}));
    }
    try head.append(gpa, "<style>");
    var rules = std.mem.tokenizeScalar(u8, transition_css, '\n');
    while (rules.next()) |rule| try head.append(gpa, try std.mem.concat(gpa, u8, &.{ "  ", rule }));
    try head.append(gpa, "</style>");
    for (pages) |name| {
        if (std.mem.eql(u8, name, current)) continue;
        try head.append(gpa, try std.fmt.allocPrint(gpa, "<link rel=\"prefetch\" href=\"{s}\">", .{try inline_text.quoted(gpa, try links.pageUrl(gpa, name))}));
    }
    for ([_][]const u8{ "desc", "url", "ogp" }) |key| {
        if (pd.get(key) != null) return problem.fail("@{s} は骨格（index.txt）にだけ書ける", .{key});
    }
    const desc = sd.one("desc", "");
    if (desc.len > 0) {
        try head.append(gpa, try std.fmt.allocPrint(gpa, "<meta name=\"description\" content=\"{s}\">", .{try inline_text.escapeQuotes(gpa, desc)}));
    }
    const image = sd.one("ogp", "");
    if (image.len > 0) {
        const base = std.mem.trimEnd(u8, sd.one("url", ""), "/");
        if (base.len == 0) {
            return problem.fail("@ogp を書くなら @url も要る。og:image と og:url は https から始まる URL でないと読まれない", .{});
        }
        const Prop = struct { []const u8, []const u8 };
        var props: std.ArrayList(Prop) = .empty;
        try props.append(gpa, .{ "og:type", "website" });
        try props.append(gpa, .{ "og:site_name", site });
        try props.append(gpa, .{ "og:title", full });
        if (desc.len > 0) try props.append(gpa, .{ "og:description", desc });
        try props.append(gpa, .{ "og:url", try std.mem.concat(gpa, u8, &.{ base, try links.pageUrl(gpa, current) }) });
        try props.append(gpa, .{ "og:image", try std.mem.concat(gpa, u8, &.{ base, "/", std.mem.trimStart(u8, image, "/") }) });
        for (props.items) |p| {
            try head.append(gpa, try std.fmt.allocPrint(gpa, "<meta property=\"{s}\" content=\"{s}\">", .{ p[0], try inline_text.escapeQuotes(gpa, p[1]) }));
        }
        try head.append(gpa, "<meta name=\"twitter:card\" content=\"summary_large_image\">");
    }

    if (hasBody(page.root)) return problem.fail("`body` は骨格（index.txt）にだけ書ける", .{});
    var outer = shell.root;
    if (hasBody(shell.root)) {
        if (shell.root.children.items.len != 1) {
            return problem.fail("index.txt: `body` を書くなら、骨格は `body` 1つだけにする", .{});
        }
        outer = shell.root.children.items[0].node;
    }

    const doc = try Node.create(gpa, "body");
    try doc.attrs.set(gpa, "data-suisou-body", null);
    for (outer.attrs.items.items) |a| try doc.attrs.add(gpa, a.key, a.value);
    doc.grid = outer.grid;
    doc.areas = outer.areas;
    doc.line = outer.line;
    doc.children = (try render.graft(gpa, outer, page.root)).children;
    var body: render.Lines = .empty;
    try render.render(gpa, problem, .{ .node = doc }, &body, 0);

    var all: render.Lines = .empty;
    try all.append(gpa, "<!DOCTYPE html>");
    try all.append(gpa, try std.fmt.allocPrint(gpa, "<html lang=\"{s}\"{s}>", .{ try inline_text.quoted(gpa, sd.one("lang", "ja")), root_attrs }));
    try all.append(gpa, "<head>");
    for (head.items) |h| try all.append(gpa, try std.mem.concat(gpa, u8, &.{ "  ", h }));
    try all.append(gpa, "</head>");
    try all.appendSlice(gpa, body.items);
    try all.append(gpa, "</html>");
    try all.append(gpa, "");
    return links.linkPages(gpa, problem, try lists.join(gpa, all.items, "\n"), pages, current);
}
