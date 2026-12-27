const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const lists = @import("lists.zig");
const inline_text = @import("inline_text.zig");
const grid = @import("grid.zig");
const tree = @import("tree.zig");
const Node = tree.Node;
const Vocab = @import("vocab.zig").Vocab;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

pub const html_tags = [_][]const u8{
    "a",        "abbr",     "address",  "area",       "article",  "aside",    "audio",   "b",
    "base",     "bdi",      "bdo",      "blockquote", "br",       "button",   "canvas",  "caption",
    "cite",     "code",     "col",      "colgroup",   "data",     "datalist", "dd",      "del",
    "details",  "dfn",      "dialog",   "div",        "dl",       "dt",       "em",      "embed",
    "fieldset", "figcaption", "figure", "footer",     "form",     "h1",       "h2",      "h3",
    "h4",       "h5",       "h6",       "header",     "hgroup",   "hr",       "i",       "iframe",
    "img",      "input",    "ins",      "kbd",        "label",    "legend",   "li",      "link",
    "main",     "map",      "mark",     "menu",       "meta",     "meter",    "nav",     "noscript",
    "object",   "ol",       "optgroup", "option",     "output",   "p",        "picture", "pre",
    "progress", "q",        "rp",       "rt",         "ruby",     "s",        "samp",    "script",
    "search",   "section",  "select",   "slot",       "small",    "source",   "span",    "strong",
    "style",    "sub",      "summary",  "sup",        "table",    "tbody",    "td",      "template",
    "textarea", "tfoot",    "th",       "thead",      "time",     "tr",       "track",   "u",
    "ul",       "var",      "video",    "wbr",
};

pub const void_tags = [_][]const u8{ "img", "meta", "link", "br", "hr", "input", "source", "col", "area", "base", "embed", "track", "wbr" };

const text_tags = [_][]const u8{
    "p",    "small", "li", "a",  "span",       "strong", "em",      "code", "button", "label", "td",
    "th",   "figcaption", "title", "summary", "h1", "h2", "h3", "h4", "h5", "h6",
};

pub const directive_names = [_][]const u8{ "lang", "site", "title", "favicon", "css", "content", "palette", "url", "ogp", "desc" };

pub fn isVoid(tag: ?[]const u8) bool {
    return lists.contains(&void_tags, tag orelse return false);
}

pub const Directive = struct {
    key: []const u8,
    values: std.ArrayList([]const u8) = .empty,
};

pub const Directives = struct {
    items: std.ArrayList(Directive) = .empty,

    pub fn get(self: *const Directives, key: []const u8) ?[]const []const u8 {
        for (self.items.items) |d| {
            if (std.mem.eql(u8, d.key, key)) return d.values.items;
        }
        return null;
    }

    pub fn one(self: *const Directives, key: []const u8, default: []const u8) []const u8 {
        const values = self.get(key) orelse return default;
        return values[0];
    }

    fn add(self: *Directives, gpa: Allocator, key: []const u8, value: []const u8) Allocator.Error!void {
        for (self.items.items) |*d| {
            if (std.mem.eql(u8, d.key, key)) return d.values.append(gpa, value);
        }
        var d: Directive = .{ .key = key };
        try d.values.append(gpa, value);
        try self.items.append(gpa, d);
    }
};

pub const Parsed = struct {
    directives: Directives,
    root: *Node,
};

pub fn tokens(gpa: Allocator, s: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        const start = i;
        while (i < s.len) {
            if (s[i] == '"') {
                const close = std.mem.indexOfScalarPos(u8, s, i + 1, '"') orelse break;
                i = close + 1;
                continue;
            }
            const c = unicode.at(s, i);
            if (unicode.isSpace(c.code)) break;
            i += c.len;
        }
        if (i > start) {
            try out.append(gpa, s[start..i]);
        } else {
            i += unicode.at(s, i).len;
        }
    }
    return out.items;
}

const Heading = struct { level: usize, rest: []const u8 };

pub fn heading(line: []const u8) ?Heading {
    var level: usize = 0;
    while (level < line.len and level < 6 and line[level] == '#') level += 1;
    if (level == 0) return null;
    return .{ .level = level, .rest = unicode.stripStart(line[level..]) };
}

const Image = struct { alt: []const u8, src: []const u8, rest: []const u8 };

pub fn image(line: []const u8) ?Image {
    if (!std.mem.startsWith(u8, line, "![")) return null;
    const link = inline_text.bracketLink(line, 2, .raw_image) orelse return null;
    return .{ .alt = link.text, .src = link.target, .rest = line[link.end..] };
}

fn unquote(s: []const u8) []const u8 {
    if (s.len >= 2 and s[0] == '"' and s[s.len - 1] == '"') return s[1 .. s.len - 1];
    return s;
}

fn isHashes(s: []const u8) bool {
    if (s.len == 0 or s.len > 6) return false;
    for (s) |c| if (c != '#') return false;
    return true;
}

const deepest_allowed = 994;

pub const Parser = struct {
    gpa: Allocator,
    problem: *Problem,
    vocab: *const Vocab,
    name: []const u8,
    directives: Directives = .{},
    root: *Node,
    stack: std.ArrayList(*Node) = .empty,
    para: std.ArrayList([]const u8) = .empty,
    list_node: ?*Node = null,
    lineno: usize = 0,
    deepest: usize = 0,

    pub fn init(gpa: Allocator, problem: *Problem, vocab: *const Vocab, name: []const u8) Allocator.Error!Parser {
        var p: Parser = .{ .gpa = gpa, .problem = problem, .vocab = vocab, .name = name, .root = try Node.create(gpa, null) };
        try p.stack.append(gpa, p.root);
        return p;
    }

    fn where(self: *const Parser) Allocator.Error![]const u8 {
        return std.fmt.allocPrint(self.gpa, "{s}:{d}", .{ self.name, self.lineno });
    }

    fn top(self: *const Parser) *Node {
        return self.stack.items[self.stack.items.len - 1];
    }

    fn flushPara(self: *Parser) Allocator.Error!void {
        if (self.para.items.len == 0) return;
        const text = try std.mem.concat(self.gpa, u8, self.para.items);
        const parent = self.top();
        if (parent.tag != null and lists.contains(&text_tags, parent.tag.?)) {
            try parent.children.append(self.gpa, .{ .text = text });
        } else {
            const p = try Node.create(self.gpa, "p");
            try p.children.append(self.gpa, .{ .text = text });
            try parent.children.append(self.gpa, .{ .node = p });
        }
        self.para = .empty;
    }

    fn flush(self: *Parser) Allocator.Error!void {
        try self.flushPara();
        self.list_node = null;
    }

    pub fn parse(self: *Parser, text: []const u8) Error!Parsed {
        const gpa = self.gpa;
        for (try unicode.lines(gpa, text), 1..) |raw, i| {
            self.lineno = i;
            const line = unicode.strip(raw);
            if (std.mem.startsWith(u8, line, "//")) {
                return self.problem.fail("{s}: コメントは無い。説明が要る記法なら記法のほうが失敗している（仕様書 §6）", .{try self.where()});
            }
            if (line.len == 0) {
                try self.flush();
                continue;
            }
            if (line[0] == '@') {
                try self.flush();
                try self.directive(line);
            } else if (std.mem.eql(u8, line, ">")) {
                try self.flush();
                if (self.stack.items.len == 1) return self.problem.fail("{s}: 閉じ括弧が多い", .{try self.where()});
                try self.checkAreas(self.stack.pop().?);
            } else if (line[0] == '<') {
                try self.flush();
                try self.element(line);
            } else if (line[0] == '~') {
                try self.flush();
                try self.areas(line);
            } else if (image(line)) |m| {
                try self.flush();
                try self.addImage(m);
            } else if (heading(line)) |m| {
                try self.flush();
                try self.addHeading(m);
            } else if (std.mem.startsWith(u8, line, "- ")) {
                try self.flushPara();
                if (self.list_node == null) {
                    const ul = try Node.create(gpa, "ul");
                    try self.top().children.append(gpa, .{ .node = ul });
                    self.list_node = ul;
                }
                const li = try Node.create(gpa, "li");
                try li.children.append(gpa, .{ .text = try inline_text.render(gpa, unicode.strip(line[2..])) });
                try self.list_node.?.children.append(gpa, .{ .node = li });
            } else {
                self.list_node = null;
                try self.para.append(gpa, try inline_text.render(gpa, line));
            }
        }

        try self.flush();
        try self.checkAreas(self.root);
        if (self.stack.items.len != 1) {
            var open: std.ArrayList([]const u8) = .empty;
            for (self.stack.items[1..]) |n| try open.append(gpa, n.tag orelse "?");
            return self.problem.fail("{s}: 閉じていない要素がある … {s}", .{ self.name, try lists.join(gpa, open.items, " ") });
        }
        if (self.deepest > deepest_allowed) return self.problem.crash("RecursionError");
        return .{ .directives = self.directives, .root = self.root };
    }

    fn checkAreas(self: *Parser, node: *Node) Error!void {
        const gpa = self.gpa;
        if (node.areas.items.len == 0) return;
        if (node.hasSlot()) {
            return self.problem.fail("{s}:{d}: この要素は `@content` を持つので一覧を書けない。中身はページ側から入るので、骨格からは顔ぶれが分からない", .{ self.name, node.line });
        }
        var listed: std.ArrayList([]const u8) = .empty;
        for (node.areas.items) |row| {
            for (row) |n| if (!std.mem.eql(u8, n, ".")) try listed.append(gpa, n);
        }
        var actual: std.ArrayList([]const u8) = .empty;
        for (node.children.items) |c| if (c == .node) try actual.append(gpa, c.node.ident());
        var unknown: std.ArrayList([]const u8) = .empty;
        for (listed.items) |n| if (!lists.contains(actual.items, n)) try unknown.append(gpa, n);
        if (unknown.items.len > 0) {
            const shown = if (actual.items.len == 0) "なし" else try lists.join(gpa, actual.items, " ");
            return self.problem.fail("{s}:{d}: 一覧に無い子がある … {s}（実際の子: {s}）", .{ self.name, node.line, try lists.join(gpa, unknown.items, " "), shown });
        }
        var missing: std.ArrayList([]const u8) = .empty;
        for (actual.items) |a| if (!lists.contains(listed.items, a)) try missing.append(gpa, a);
        if (missing.items.len > 0) {
            return self.problem.fail("{s}:{d}: 一覧から漏れている子がある … {s}", .{ self.name, node.line, try lists.join(gpa, missing.items, " ") });
        }
        if (node.grid == null and !sameList(listed.items, actual.items)) {
            return self.problem.fail("{s}:{d}: 一覧の順が実際と違う。一覧 {s} / 実際 {s}", .{ self.name, node.line, try lists.join(gpa, listed.items, " "), try lists.join(gpa, actual.items, " ") });
        }
    }

    fn sameList(a: []const []const u8, b: []const []const u8) bool {
        if (a.len != b.len) return false;
        for (a, b) |x, y| if (!std.mem.eql(u8, x, y)) return false;
        return true;
    }

    fn directive(self: *Parser, line: []const u8) Error!void {
        const parts = unicode.firstWord(line[1..]);
        const key = parts.word orelse return self.problem.crash("IndexError");
        const rest = if (parts.rest) |r| unicode.strip(r) else "";
        if (std.mem.eql(u8, key, "content")) {
            try self.top().children.append(self.gpa, .slot);
            return;
        }
        if (!lists.contains(&directive_names, key)) {
            var known: std.ArrayList([]const u8) = .empty;
            for (try lists.sorted(self.gpa, &directive_names)) |k| try known.append(self.gpa, try std.mem.concat(self.gpa, u8, &.{ "@", k }));
            return self.problem.fail("{s}: `@{s}` という指令は無い。あるのは … {s}", .{ try self.where(), key, try lists.join(self.gpa, known.items, " ") });
        }
        try self.directives.add(self.gpa, key, rest);
    }

    fn areas(self: *Parser, line: []const u8) Error!void {
        const parent = self.top();
        if (parent.tag == null) return self.problem.fail("{s}: 一覧（`~`）は要素の中に書く", .{try self.where()});
        const found = try grid.extract(self.gpa, line[1..]);
        if (found.grid == null or unicode.strip(found.rest).len > 0) {
            return self.problem.fail("{s}: 一覧は `~ (a b c)` の形で書く", .{try self.where()});
        }
        try parent.areas.append(self.gpa, try unicode.words(self.gpa, found.grid.?.cols));
    }

    fn addHeading(self: *Parser, m: Heading) Error!void {
        const tag = try std.fmt.allocPrint(self.gpa, "h{d}", .{m.level});
        const h = try Node.create(self.gpa, tag);
        h.line = self.lineno;
        if (std.mem.startsWith(u8, m.rest, "\"")) {
            for (try tokens(self.gpa, m.rest)) |tok| try self.token(h, tok);
        } else {
            try h.children.append(self.gpa, .{ .text = try inline_text.render(self.gpa, m.rest) });
        }
        try self.top().children.append(self.gpa, .{ .node = h });
    }

    fn addImage(self: *Parser, m: Image) Error!void {
        const img = try Node.create(self.gpa, "img");
        img.line = self.lineno;
        try img.attrs.set(self.gpa, "src", m.src);
        try img.attrs.set(self.gpa, "alt", m.alt);
        for (try tokens(self.gpa, m.rest)) |tok| {
            if (tok[0] == '"') return self.problem.fail("{s}: `img` は中身を持たないので本文は書けない", .{try self.where()});
            try self.token(img, tok);
        }
        try self.top().children.append(self.gpa, .{ .node = img });
    }

    fn element(self: *Parser, line: []const u8) Error!void {
        const gpa = self.gpa;
        const found = try grid.extract(gpa, line[1..]);
        var toks = try tokens(gpa, found.rest);
        const close_here = toks.len > 0 and std.mem.eql(u8, toks[toks.len - 1], ">");
        if (close_here) toks = toks[0 .. toks.len - 1];

        var tag: []const u8 = "div";
        if (toks.len > 0 and !isModifier(toks[0])) {
            const head = toks[0];
            if (isHashes(head)) {
                return self.problem.fail("{s}: 見出しは `<` で書かない。語を付けるなら `{s} \"本文\" 語…`", .{ try self.where(), head });
            } else if (std.mem.eql(u8, head, "img")) {
                return self.problem.fail("{s}: 画像は `<` で書かない。`![alt](src) 語…` と書く", .{try self.where()});
            } else if (std.mem.eql(u8, head, "html") or std.mem.eql(u8, head, "head")) {
                return self.problem.fail("{s}: `{s}` は書かない。指令と骨格から生成する", .{ try self.where(), head });
            } else if (std.mem.eql(u8, head, "body")) {
                if (self.stack.items.len > 1) return self.problem.fail("{s}: `body` はいちばん外にだけ書ける", .{try self.where()});
                tag = "body";
                toks = toks[1..];
            } else if (lists.contains(&html_tags, head)) {
                tag = head;
                toks = toks[1..];
            } else if (!self.vocab.isValue(head) and !self.vocab.isAttr(head)) {
                return self.problem.fail("{s}: `{s}` は HTML の要素名でも Suisou の語彙でもない", .{ try self.where(), head });
            }
        }

        const node = try Node.create(gpa, tag);
        node.grid = found.grid;
        node.line = self.lineno;
        for (toks) |tok| try self.token(node, tok);
        if (found.grid != null) {
            var clash: std.ArrayList([]const u8) = .empty;
            if (node.attrs.has("data-suisou-layout")) {
                const layout = node.attrs.get("data-suisou-layout") orelse return self.problem.crash("AttributeError");
                for (try unicode.words(gpa, layout)) |v| if (self.vocab.isMode(v)) try clash.append(gpa, v);
            }
            if (clash.items.len > 0) {
                return self.problem.fail("{s}: `{s}` は自前の grid と同じ要素に書けない。どちらも display を決めるので一方が死ぬ", .{ try self.where(), try lists.join(gpa, clash.items, " ") });
            }
        }

        try self.top().children.append(gpa, .{ .node = node });
        if (isVoid(tag)) {
            if (!close_here) return;
            return self.problem.fail("{s}: `{s}` は void 要素なので `>` で閉じない", .{ try self.where(), tag });
        }
        if (!close_here) {
            try self.stack.append(gpa, node);
            self.deepest = @max(self.deepest, self.stack.items.len - 1);
        }
    }

    fn isModifier(tok: []const u8) bool {
        return tok[0] == '~' or tok[0] == '"' or std.mem.indexOfScalar(u8, tok, '=') != null or std.mem.indexOfScalar(u8, tok, ':') != null;
    }

    fn token(self: *Parser, node: *Node, tok: []const u8) Error!void {
        const gpa = self.gpa;
        if (tok[0] == '~') {
            node.name = tok[1..];
        } else if (tok[0] == '"') {
            try node.children.append(gpa, .{ .text = try inline_text.render(gpa, unquote(tok)) });
        } else if (std.mem.indexOfScalar(u8, tok, '=') != null and tok[0] != ':') {
            const eq = std.mem.indexOfScalar(u8, tok, '=').?;
            try node.attrs.set(gpa, tok[0..eq], unquote(tok[eq + 1 ..]));
        } else if (std.mem.indexOfScalar(u8, tok, ':') != null and !self.vocab.isValue(tok)) {
            const colon = std.mem.indexOfScalar(u8, tok, ':').?;
            const value = tok[colon + 1 ..];
            const key = try self.vocab.qualified(self.problem, tok[0..colon], value, try self.where());
            try node.attrs.add(gpa, key, value);
        } else {
            const r = try self.vocab.resolve(self.problem, tok, try self.where());
            try node.attrs.add(gpa, r.key, r.value);
        }
    }
};
