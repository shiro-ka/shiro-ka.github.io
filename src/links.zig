const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const lists = @import("lists.zig");
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

pub fn pageUrl(gpa: Allocator, name: []const u8) Allocator.Error![]const u8 {
    if (name.len == 0 or std.mem.eql(u8, name, "home")) return "/";
    return std.mem.concat(gpa, u8, &.{ "/", name, ".html" });
}

fn isPageChar(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_' or c == '-';
}

fn hasAttr(attrs: []const u8, name: []const u8) bool {
    var i: usize = 0;
    while (i < attrs.len) {
        while (i < attrs.len and attrs[i] == ' ') i += 1;
        const start = i;
        while (i < attrs.len and attrs[i] != ' ' and attrs[i] != '=') i += 1;
        if (std.mem.eql(u8, attrs[start..i], name)) return true;
        if (i + 1 < attrs.len and attrs[i] == '=' and attrs[i + 1] == '"') {
            i = (std.mem.indexOfScalarPos(u8, attrs, i + 2, '"') orelse return false) + 1;
        } else if (i < attrs.len) i += 1;
    }
    return false;
}

const PageRef = struct {
    before: []const u8,
    name: []const u8,
    after: []const u8,
    end: usize,
};

fn pageRef(doc: []const u8, i: usize) ?PageRef {
    if (!std.mem.startsWith(u8, doc[i..], "<a ")) return null;
    const start = i + 3;
    const gt = std.mem.indexOfScalarPos(u8, doc, start, '>') orelse return null;
    var k = start;
    while (k + 7 <= gt) : (k += 1) {
        if (!std.mem.startsWith(u8, doc[k..], "href=\"#")) continue;
        var j = k + 7;
        while (j < gt and isPageChar(doc[j])) j += 1;
        if (j < gt and doc[j] == '"') {
            return .{ .before = doc[start..k], .name = doc[k + 7 .. j], .after = doc[j + 1 .. gt], .end = gt + 1 };
        }
    }
    return null;
}

pub fn linkPages(gpa: Allocator, problem: *Problem, doc: []const u8, pages: []const []const u8, current: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < doc.len) {
        const ref = pageRef(doc, i) orelse {
            try out.append(gpa, doc[i]);
            i += 1;
            continue;
        };
        const key = if (ref.name.len == 0) "home" else ref.name;
        if (!lists.contains(pages, key)) {
            var others: std.ArrayList([]const u8) = .empty;
            if (lists.contains(pages, "home")) try others.append(gpa, "#（ホーム）");
            for (try lists.sorted(gpa, pages)) |p| {
                if (!std.mem.eql(u8, p, "home")) try others.append(gpa, try std.mem.concat(gpa, u8, &.{ "#", p }));
            }
            return problem.fail("`#{s}` というページは無い。あるのは … {s}", .{ ref.name, try lists.join(gpa, others.items, " ") });
        }
        const marked = hasAttr(ref.before, "aria-current") or hasAttr(ref.after, "aria-current");
        const here = if (std.mem.eql(u8, key, current) and !marked) " aria-current=\"page\"" else "";
        try out.print(gpa, "<a {s}href=\"{s}\"{s}{s}>", .{ ref.before, try pageUrl(gpa, ref.name), ref.after, here });
        i = ref.end;
    }
    return foldLabels(gpa, out.items);
}

const IconLink = struct {
    attrs: []const u8,
    icon: []const u8,
    text: []const u8,
    end: usize,
};

fn iconLinkFrom(doc: []const u8, start: usize, k: usize) ?IconLink {
    const value = k + 7;
    const quote = std.mem.indexOfScalarPos(u8, doc, value, '"') orelse return null;
    const gt = std.mem.indexOfScalarPos(u8, doc, quote + 1, '>') orelse return null;
    const img = gt + 1;
    if (!std.mem.startsWith(u8, doc[img..], "<img ")) return null;
    const img_end = std.mem.indexOfScalarPos(u8, doc, img + 5, '>') orelse return null;
    const lt = std.mem.indexOfScalarPos(u8, doc, img_end + 1, '<') orelse return null;
    if (!std.mem.startsWith(u8, doc[lt..], "</a>")) return null;
    const between = doc[img_end + 1 .. lt];
    if (between.len == 0) return null;
    var text = unicode.strip(between);
    if (text.len == 0) {
        const last = unicode.before(between, between.len);
        text = between[between.len - last.len ..];
    }
    return .{ .attrs = doc[start..gt], .icon = doc[img .. img_end + 1], .text = text, .end = lt + 4 };
}

fn iconLink(doc: []const u8, i: usize) ?IconLink {
    if (!std.mem.startsWith(u8, doc[i..], "<a ")) return null;
    const start = i + 3;
    const limit = std.mem.indexOfScalarPos(u8, doc, start, '>') orelse doc.len;
    if (limit < start + 7) return null;
    var k = limit - 7 + 1;
    while (k > start) {
        k -= 1;
        if (!std.mem.startsWith(u8, doc[k..], "href=\"/")) continue;
        if (iconLinkFrom(doc, start, k)) |found| return found;
    }
    return null;
}

fn foldLabels(gpa: Allocator, doc: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < doc.len) {
        const link = iconLink(doc, i) orelse {
            try out.append(gpa, doc[i]);
            i += 1;
            continue;
        };
        const label = if (hasAttr(link.attrs, "aria-label"))
            ""
        else
            try std.fmt.allocPrint(gpa, " aria-label=\"{s}\"", .{try std.mem.replaceOwned(u8, gpa, link.text, "\"", "&quot;")});
        if (std.mem.indexOf(u8, link.attrs, "aria-current=\"page\"") != null) {
            try out.print(gpa, "<a {s}{s}>{s} {s}</a>", .{ link.attrs, label, link.icon, link.text });
        } else {
            try out.print(gpa, "<a {s}{s}>{s} <span data-suisou=\"s>hidden\">{s}</span></a>", .{ link.attrs, label, link.icon, link.text });
        }
        i = link.end;
    }
    return out.items;
}
