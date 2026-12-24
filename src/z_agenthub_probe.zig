// =============================================================================
//  z_agenthub_probe.zig - Interoperability probe CLI for LingoFuse-zigAgent.
// -----------------------------------------------------------------------------
//  Connects to a running Z-AgentHub over LingoFuse IPC, checks service_info,
//  health, manifest and tools, then performs a session CRUD round trip and
//  prints one compact JSON object.
// =============================================================================
const std = @import("std");
const z = @import("z_agenthub");

extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
extern "c" fn puts(s: [*:0]const u8) c_int;
extern "c" fn exit(code: c_int) noreturn;

const ProbeOptions = struct {
    endpoint: []const u8 = z.DefaultEndpoint,
    app_name: []const u8 = z.DefaultAppName,
    token: []const u8 = "",
    timeout_ms: u64 = z.DefaultTimeoutMs,
    session_id: []const u8 = "",
    title: []const u8 = "zig-agent probe",
    keep_session: bool = false,
    delete_session: bool = false,
    chat: []const u8 = "",
    help: bool = false,
};

fn envOr(name: [*:0]const u8, fallback: []const u8) []const u8 {
    if (getenv(name)) |ptr| {
        const value = std.mem.trim(u8, std.mem.span(ptr), " \t\r\n");
        if (value.len > 0) return value;
    }
    return fallback;
}

fn usage() void {
    std.debug.print(
        \\Usage: z_agenthub_probe [options]
        \\  --endpoint ADDR      LingoFuse endpoint (default ipc:z_agenthub)
        \\  --app APP            target application name (default ZAgentHub)
        \\  --token TOKEN        optional auth token
        \\  --timeout MS         timeout in milliseconds (default 10000)
        \\  --session ID         existing session id
        \\  --title TEXT         new session title
        \\  --keep-session       keep the created session
        \\  --delete-session     delete the session before exit
        \\  --chat MESSAGE       optional chat message
        \\  --help, -h           print this usage
        \\
    , .{});
}

fn parseArgs(
    it: *std.process.Args.Iterator,
    aa: std.mem.Allocator,
) !ProbeOptions {
    var opts = ProbeOptions{
        .endpoint = envOr("Z_AGENTHUB_ENDPOINT", z.DefaultEndpoint),
        .app_name = envOr("Z_AGENTHUB_APP", z.DefaultAppName),
        .token = envOr("Z_AGENTHUB_TOKEN", ""),
        .session_id = envOr("Z_AGENTHUB_SESSION", ""),
    };
    while (it.next()) |raw| {
        const arg = std.mem.trim(u8, raw, " \t\r\n");
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            opts.help = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--keep-session")) {
            opts.keep_session = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--delete-session")) {
            opts.delete_session = true;
            continue;
        }

        var name = arg;
        var inline_value: ?[]const u8 = null;
        if (std.mem.indexOfScalar(u8, arg, '=')) |eq| {
            name = arg[0..eq];
            inline_value = arg[eq + 1 ..];
        }
        if (!std.mem.startsWith(u8, name, "--")) {
            return error.UnexpectedArgument;
        }

        const value = if (inline_value) |v|
            try aa.dupe(u8, std.mem.trim(u8, v, " \t\r\n"))
        else blk: {
            const next = it.next() orelse return error.MissingValue;
            break :blk try aa.dupe(u8, std.mem.trim(u8, next, " \t\r\n"));
        };

        if (std.mem.eql(u8, name, "--endpoint")) {
            opts.endpoint = value;
        } else if (std.mem.eql(u8, name, "--app")) {
            opts.app_name = value;
        } else if (std.mem.eql(u8, name, "--token")) {
            opts.token = value;
        } else if (std.mem.eql(u8, name, "--timeout")) {
            opts.timeout_ms = std.fmt.parseInt(u64, value, 10) catch return error.InvalidTimeout;
        } else if (std.mem.eql(u8, name, "--session")) {
            opts.session_id = value;
        } else if (std.mem.eql(u8, name, "--title")) {
            opts.title = value;
        } else if (std.mem.eql(u8, name, "--chat")) {
            opts.chat = value;
        } else {
            return error.UnknownOption;
        }
    }
    return opts;
}

fn report(client: *z.Client, err: z.Error) error{ProbeFailed} {
    if (client.lastError()) |info| {
        std.debug.print(
            "[zig-agent probe] ERROR: {s} (API {s}, status {d}): {s}\n",
            .{ info.code, info.api, info.status, info.detail },
        );
    } else {
        std.debug.print("[zig-agent probe] ERROR: {s}\n", .{@errorName(err)});
    }
    return error.ProbeFailed;
}

fn objectOf(value: std.json.Value) ?std.json.ObjectMap {
    return switch (value) {
        .object => |obj| obj,
        else => null,
    };
}

fn stringField(obj: *const std.json.ObjectMap, key: []const u8) []const u8 {
    const value = obj.get(key) orelse return "";
    return switch (value) {
        .string => |s| s,
        else => "",
    };
}

fn boolField(obj: *const std.json.ObjectMap, key: []const u8) bool {
    const value = obj.get(key) orelse return false;
    return switch (value) {
        .bool => |b| b,
        else => false,
    };
}

fn arrayLenField(obj: *const std.json.ObjectMap, key: []const u8) i64 {
    const value = obj.get(key) orelse return 0;
    return switch (value) {
        .array => |arr| @intCast(arr.items.len),
        else => 0,
    };
}

fn putStr(
    alloc: std.mem.Allocator,
    obj: *std.json.ObjectMap,
    key: []const u8,
    value: []const u8,
) !void {
    try obj.put(alloc, key, .{ .string = value });
}

fn putBool(
    alloc: std.mem.Allocator,
    obj: *std.json.ObjectMap,
    key: []const u8,
    value: bool,
) !void {
    try obj.put(alloc, key, .{ .bool = value });
}

fn putInt(
    alloc: std.mem.Allocator,
    obj: *std.json.ObjectMap,
    key: []const u8,
    value: i64,
) !void {
    try obj.put(alloc, key, .{ .integer = value });
}

fn run(init: std.process.Init) !void {
    const gpa = init.gpa;
    var arg_arena = std.heap.ArenaAllocator.init(gpa);
    defer arg_arena.deinit();
    const aa = arg_arena.allocator();

    var arg_it = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    defer arg_it.deinit();
    _ = arg_it.skip();

    const opts = parseArgs(&arg_it, aa) catch |err| {
        std.debug.print("[zig-agent probe] invalid arguments: {s}\n", .{@errorName(err)});
        usage();
        exit(2);
    };
    if (opts.help) {
        usage();
        return;
    }

    var client = try z.Client.init(gpa, .{
        .endpoint = opts.endpoint,
        .app_name = opts.app_name,
        .timeout_ms = opts.timeout_ms,
        .token = opts.token,
    });
    defer client.deinit();

    client.connect() catch |err| return report(&client, err);

    const info = client.serviceInfo() catch |err| return report(&client, err);
    const health = client.health() catch |err| return report(&client, err);
    const health_obj = objectOf(health) orelse {
        std.debug.print("[zig-agent probe] ERROR: health response is not an object\n", .{});
        return error.ProbeFailed;
    };
    const manifest = client.manifest() catch |err| return report(&client, err);
    const manifest_obj = objectOf(manifest) orelse {
        std.debug.print("[zig-agent probe] ERROR: manifest response is not an object\n", .{});
        return error.ProbeFailed;
    };
    const tools_value = client.tools() catch |err| return report(&client, err);
    const tools_obj = objectOf(tools_value) orelse {
        std.debug.print("[zig-agent probe] ERROR: tools response is not an object\n", .{});
        return error.ProbeFailed;
    };

    var created_here = false;
    var session_id = opts.session_id;
    if (session_id.len == 0) {
        const created = client.createSession(opts.title, "default") catch |err| return report(&client, err);
        session_id = created.id;
        created_here = true;
    }
    const session = client.getSession(session_id) catch |err| return report(&client, err);
    const listed = client.listSessions(100) catch |err| return report(&client, err);
    var list_contains = false;
    for (listed.sessions) |item| {
        if (std.mem.eql(u8, item.id, session_id)) {
            list_contains = true;
            break;
        }
    }

    var out_arena = std.heap.ArenaAllocator.init(gpa);
    defer out_arena.deinit();
    const oa = out_arena.allocator();
    var result: std.json.ObjectMap = .empty;

    try putStr(oa, &result, "language", "zig");
    try putStr(oa, &result, "client", "LingoFuse-zigAgent");
    try putStr(oa, &result, "endpoint", opts.endpoint);
    try putStr(oa, &result, "app", opts.app_name);
    try putStr(oa, &result, "service", info.name);
    try putStr(oa, &result, "version", info.version);
    try putStr(oa, &result, "app_name", info.app_name);
    try putInt(oa, &result, "apis_count", @intCast(info.apis.len));
    try putBool(oa, &result, "health_ok", boolField(&health_obj, "ok"));
    try putStr(oa, &result, "manifest_kind", stringField(&manifest_obj, "kind"));
    try putInt(oa, &result, "tools_count", arrayLenField(&tools_obj, "tools"));
    try putStr(oa, &result, "session_id", session.id);
    try putStr(oa, &result, "session_title", session.title);
    try putBool(oa, &result, "session_ok", std.mem.eql(u8, session.id, session_id));
    try putInt(oa, &result, "list_count", listed.count);
    try putBool(oa, &result, "list_contains_session", list_contains);
    try putBool(oa, &result, "roundtrip", true);

    if (opts.chat.len > 0) {
        if (client.chat(opts.chat, .{ .session_id = session_id })) |reply| {
            try putBool(oa, &result, "chat_ok", true);
            try putStr(oa, &result, "chat_task_id", reply.task_id);
            try putStr(oa, &result, "chat_answer", reply.answer);
        } else |err| {
            try putBool(oa, &result, "chat_ok", false);
            const emsg = if (client.lastError()) |e| e.detail else @errorName(err);
            try putStr(oa, &result, "chat_error", emsg);
        }
    }

    if ((created_here and !opts.keep_session) or opts.delete_session) {
        client.deleteSession(session_id) catch |err| return report(&client, err);
        try putBool(oa, &result, "session_deleted", true);
    }

    const encoded = try std.json.Stringify.valueAlloc(
        oa,
        std.json.Value{ .object = result },
        .{},
    );
    const encoded_z = try oa.dupeSentinel(u8, encoded, 0);
    _ = puts(encoded_z.ptr);
}

pub fn main(init: std.process.Init) void {
    run(init) catch |err| {
        if (err != error.ProbeFailed) {
            std.debug.print("[zig-agent probe] ERROR: {s}\n", .{@errorName(err)});
        }
        exit(1);
    };
}