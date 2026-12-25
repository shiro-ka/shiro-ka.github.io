const std = @import("std");
const Allocator = std.mem.Allocator;
const path = @import("path.zig");
const Files = @import("files.zig").Files;
const Vocab = @import("vocab.zig").Vocab;
const Parser = @import("parse.zig").Parser;
const document = @import("document.zig");
const svg = @import("svg.zig");
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

const Options = struct {
    src: []const u8 = ".",
    out: []const u8 = "dist",
    vocab: ?[]const u8 = null,
};

fn readOptions(args: []const [:0]const u8) ?Options {
    var o: Options = .{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg: []const u8 = args[i];
        inline for (.{ "src", "out", "vocab" }) |field| {
            const flag = "--" ++ field;
            if (std.mem.eql(u8, arg, flag)) {
                if (i + 1 >= args.len) return null;
                i += 1;
                @field(o, field) = args[i];
                break;
            } else if (std.mem.startsWith(u8, arg, flag ++ "=")) {
                @field(o, field) = arg[flag.len + 1 ..];
                break;
            }
        } else return null;
    }
    return o;
}

const Output = struct {
    gpa: Allocator,
    stdout: std.ArrayList(u8) = .empty,
    stderr: std.ArrayList(u8) = .empty,
};

fn run(gpa: Allocator, problem: *Problem, files: Files, o: Options, out: *Output) Error!?[]const u8 {
    const vocab_json = if (o.vocab) |v| try files.readText(problem, try path.normalize(gpa, v)) else @embedFile("vocab.json");
    const vocab = Vocab.load(gpa, vocab_json) catch return problem.crash("json.JSONDecodeError");

    const shell_path = try path.join(gpa, o.src, "index.txt");
    if (!try files.exists(problem, shell_path)) return try std.fmt.allocPrint(gpa, "骨格が無い: {s}", .{shell_path});
    var shell_parser = try Parser.init(gpa, problem, &vocab, path.name(shell_path));
    const shell = try shell_parser.parse(try files.readText(problem, shell_path));
    const image = shell.directives.one("ogp", "");
    if (image.len > 0 and !try files.isFile(problem, try path.join(gpa, o.src, path.stripLeadingSlashes(image)))) {
        return try std.fmt.allocPrint(gpa, "@ogp の画像が無い: {s}", .{image});
    }

    const contents = try path.join(gpa, o.src, "contents");
    const page_files = try files.namesEndingWith(problem, contents, ".txt");
    if (page_files.len == 0) return "contents/*.txt が無い";

    const out_dir = try path.normalize(gpa, o.out);
    if (try files.exists(problem, out_dir)) try files.removeTree(problem, out_dir);
    try files.makeDirs(problem, out_dir);

    var names: std.ArrayList([]const u8) = .empty;
    for (page_files) |f| try names.append(gpa, path.stem(f));
    for (page_files) |f| {
        const p = try path.join(gpa, contents, f);
        var parser = try Parser.init(gpa, problem, &vocab, f);
        const page = try parser.parse(try files.readText(problem, p));
        const stem = path.stem(f);
        const name = if (std.mem.eql(u8, stem, "home")) "index" else stem;
        const target = try path.join(gpa, out_dir, try std.mem.concat(gpa, u8, &.{ name, ".html" }));
        const html = try document.build(gpa, problem, .{ .directives = shell.directives, .root = shell.root }, .{ .directives = page.directives, .root = page.root }, &vocab, names.items, stem);
        try files.write(problem, target, try svg.embed(gpa, problem, files, html, o.src));
        try out.stdout.print(gpa, "{s} → {s}\n", .{ p, target });
    }

    const img = try path.join(gpa, o.src, "img");
    if (try files.isDir(problem, img)) {
        const img_out = try path.join(gpa, out_dir, "img");
        try files.copyTree(problem, img, img_out);
        try out.stdout.print(gpa, "{s} → {s}\n", .{ img, img_out });
    }
    return null;
}

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const gpa = init.arena.allocator();
    const args = try init.minimal.args.toSlice(gpa);
    var out: Output = .{ .gpa = gpa };
    var problem: Problem = .{ .gpa = gpa };
    const code: u8 = blk: {
        const o = readOptions(args) orelse {
            try out.stderr.appendSlice(gpa, "usage: build [--src SRC] [--out OUT] [--vocab VOCAB]\n");
            break :blk 2;
        };
        const stopped = run(gpa, &problem, .{ .io = io, .gpa = gpa }, o, &out) catch |err| switch (err) {
            error.BuildFailed => {
                try out.stderr.print(gpa, "エラー … {s}\n", .{problem.message});
                break :blk 1;
            },
            error.Crashed => {
                try out.stderr.print(gpa, "内部のエラー: {s}\n", .{problem.message});
                break :blk 1;
            },
            error.OutOfMemory => return err,
        };
        if (stopped) |message| {
            try out.stderr.print(gpa, "{s}\n", .{message});
            break :blk 1;
        }
        break :blk 0;
    };
    try std.Io.File.stdout().writeStreamingAll(io, out.stdout.items);
    try std.Io.File.stderr().writeStreamingAll(io, out.stderr.items);
    return code;
}
