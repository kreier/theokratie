const std = @import("std");

/// Parses the next RFC-4180 CSV field from `line` starting at `pos.*`.
/// Handles quoted fields containing commas and escaped double quotes (`""`).
fn nextCsvField(allocator: std.mem.Allocator, line: []const u8, pos: *usize) !?[]const u8 {
    if (pos.* > line.len) return null;

    var buf = std.ArrayList(u8).init(allocator);
    errdefer buf.deinit();

    if (pos.* < line.len and line[pos.*] == '"') {
        pos.* += 1; // Skip opening quote
        while (pos.* < line.len) {
            const c = line[pos.*];
            if (c == '"') {
                if (pos.* + 1 < line.len and line[pos.* + 1] == '"') {
                    try buf.append('"');
                    pos.* += 2;
                } else {
                    pos.* += 1; // Skip closing quote
                    break;
                }
            } else {
                try buf.append(c);
                pos.* += 1;
            }
        }
        // Skip anything up to the next comma (or end of line)
        while (pos.* < line.len and line[pos.*] != ',') : (pos.* += 1) {}
    } else {
        const start = pos.*;
        while (pos.* < line.len and line[pos.*] != ',') : (pos.* += 1) {}
        try buf.appendSlice(std.mem.trim(u8, line[start..pos.*], " "));
    }

    if (pos.* < line.len and line[pos.*] == ',') {
        pos.* += 1;
    } else {
        pos.* = line.len + 1; // Mark end of row
    }

    return try buf.toOwnedSlice();
}

pub fn main() !void {
    // 1. Setup allocator
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // 2. Open and read the input CSV file
    const input_file = std.fs.cwd().openFile("buchstudium.csv", .{}) catch |err| {
        std.debug.print("Fehler beim Öffnen von buchstudium.csv: {}\n", .{err});
        return err;
    };
    defer input_file.close();

    // Read the entire file into memory
    const csv_content = try input_file.readToEndAlloc(allocator, 1024 * 1024);
    defer allocator.free(csv_content);

    // 3. Create/Open the output Markdown file
    const output_file = try std.fs.cwd().createFile("buchstudium.md", .{});
    defer output_file.close();
    var writer = output_file.writer();

    // Write Markdown Table Header
    try writer.writeAll("| Startdatum | Code | Titel | Seiten | Kapitel | Notizen |\n");
    try writer.writeAll("| --- | --- | --- | --- | --- | --- |\n");

    // 4. Parse rows
    var row_iter = std.mem.splitSequence(u8, csv_content, "\n");

    // Grab the header row to identify column indices dynamically
    const header_row_raw = row_iter.next() orelse {
        std.debug.print("CSV-Datei ist leer.\n", .{});
        return;
    };
    const header_row = std.mem.trim(u8, header_row_raw, "\r");

    var row_arena = std.heap.ArenaAllocator.init(allocator);
    defer row_arena.deinit();
    const row_alloc = row_arena.allocator();

    var startdate_idx: ?usize = null;
    var code_idx: ?usize = null;
    var title_idx: ?usize = null;
    var pages_idx: ?usize = null;
    var chapters_idx: ?usize = null;
    var notes_idx: ?usize = null;

    var header_pos: usize = 0;
    var col_idx: usize = 0;
    while (try nextCsvField(row_alloc, header_row, &header_pos)) |col| {
        const trimmed = std.mem.trim(u8, col, " ");
        if (std.mem.eql(u8, trimmed, "startdate") or std.mem.eql(u8, trimmed, "Startdatum") or std.mem.eql(u8, trimmed, "Start Date")) startdate_idx = col_idx;
        if (std.mem.eql(u8, trimmed, "code") or std.mem.eql(u8, trimmed, "Code")) code_idx = col_idx;
        if (std.mem.eql(u8, trimmed, "title") or std.mem.eql(u8, trimmed, "Publikation") or std.mem.eql(u8, trimmed, "Publication")) title_idx = col_idx;
        if (std.mem.eql(u8, trimmed, "pages") or std.mem.eql(u8, trimmed, "Seiten") or std.mem.eql(u8, trimmed, "Pages")) pages_idx = col_idx;
        if (std.mem.eql(u8, trimmed, "chapters") or std.mem.eql(u8, trimmed, "Kapitel") or std.mem.eql(u8, trimmed, "Chapters")) chapters_idx = col_idx;
        if (std.mem.eql(u8, trimmed, "notes") or std.mem.eql(u8, trimmed, "Notizen") or std.mem.eql(u8, trimmed, "Notes")) notes_idx = col_idx;
        col_idx += 1;
    }

    // Ensure we found all required columns
    const s_idx = startdate_idx orelse return error.MissingStartDateColumn;
    const c_idx = code_idx orelse return error.MissingCodeColumn;
    const t_idx = title_idx orelse return error.MissingTitleColumn;

    // Process data rows
    while (row_iter.next()) |row| {
        const trimmed_row = std.mem.trim(u8, row, "\r ");
        if (trimmed_row.len == 0) continue; // Skip empty rows

        _ = row_arena.reset(.retain_capacity);

        var pos: usize = 0;
        var current_idx: usize = 0;

        var startdate: []const u8 = "";
        var code: []const u8 = "";
        var title: []const u8 = "";
        var pages: []const u8 = "";
        var chapters: []const u8 = "";
        var notes: []const u8 = "";

        while (try nextCsvField(row_alloc, trimmed_row, &pos)) |clean_val| {
            if (current_idx == s_idx) startdate = clean_val;
            if (current_idx == c_idx) code = clean_val;
            if (current_idx == t_idx) title = clean_val;
            if (pages_idx != null and current_idx == pages_idx.?) pages = clean_val;
            if (chapters_idx != null and current_idx == chapters_idx.?) chapters = clean_val;
            if (notes_idx != null and current_idx == notes_idx.?) notes = clean_val;
            current_idx += 1;
        }

        // Write row to markdown file
        try writer.print(
            "| {s} | {s} | {s} | {s} | {s} | {s} |\n",
            .{ startdate, code, title, pages, chapters, notes },
        );
    }

    std.debug.print("buchstudium.csv erfolgreich nach buchstudium.md konvertiert.\n", .{});
}
