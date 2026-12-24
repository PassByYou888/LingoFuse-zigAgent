const std = @import("std");
const z = @import("z_agenthub");
const testing = std.testing;

const MockMode = enum {
    general,
    error_envelope,
    invalid_json,
    missing_ok,
    empty_response,
    timeout,
    no_task_id,
    top_task,
    session_missing_id,
};

const Mock = struct {
    alloc: std.mem.Allocator,
    mode: MockMode = .general,
    calls: usize = 0,
    close_calls: usize = 0,
    closed: bool = false,
    last_api: []u8 = &.{},
    last_payload: []u8 = &.{},
    last_timeout_ms: u64 = 0,

    fn init(alloc: std.mem.Allocator, mode: MockMode) Mock {
        return .{ .alloc = alloc, .mode = mode };
    }

    fn deinit(self: *Mock) void {
        if (self.last_api.len > 0) self.alloc.free(self.last_api);
        if (self.last_payload.len > 0) self.alloc.free(self.last_payload);
        self.last_api = &.{};
        self.last_payload = &.{};
    }

    fn transport(self: *Mock) z.Transport {
        return .{
            .ctx = @ptrCast(self),
            .call_fn = mockCall,
            .close_fn = mockClose,
        };
    }
};

fn mockCall(
    ctx: *anyopaque,
    alloc: std.mem.Allocator,
    api: []const u8,
    payload_json: []const u8,
    timeout_ms: u64,
) anyerror![]u8 {
    const self: *Mock = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    self.last_timeout_ms = timeout_ms;
    if (self.last_api.len > 0) self.alloc.free(self.last_api);
    self.last_api = try self.alloc.dupe(u8, api);
    if (self.last_payload.len > 0) self.alloc.free(self.last_payload);
    self.last_payload = try self.alloc.dupe(u8, payload_json);

    if (self.mode == .timeout) return error.CallTimeout;
    if (self.mode == .invalid_json) return alloc.dupe(u8, "not-json");
    if (self.mode == .empty_response) return alloc.dupe(u8, "");
    if (self.mode == .missing_ok) return alloc.dupe(u8, "{\"status\":200}");
    if (self.mode == .error_envelope) {
        return alloc.dupe(
            u8,
            "{\"ok\":false,\"status\":404,\"error\":\"session not found\",\"data\":{}}",
        );
    }
    if (self.mode == .session_missing_id) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"session\":{\"title\":\"no id\"}}}",
        );
    }
    if (self.mode == .no_task_id and std.mem.eql(u8, api, "chat")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"session_id\":\"s1\",\"task\":{\"status\":\"completed\",\"result\":{\"answer\":\"x\"}}}}",
        );
    }
    if (self.mode == .top_task and std.mem.eql(u8, api, "chat")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"session_id\":\"s1\",\"task_id\":\"task-1\",\"task\":{\"status\":\"completed\",\"answer\":\"top-answer\"}}}",
        );
    }
    return generalResponse(alloc, api);
}

fn generalResponse(alloc: std.mem.Allocator, api: []const u8) ![]u8 {
    if (std.mem.eql(u8, api, "service_info")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"name\":\"Z-AgentHub\",\"version\":\"1.1.1\",\"app_name\":\"ZAgentHub\",\"apis\":[\"health\",\"chat\"]}",
        );
    }
    if (std.mem.eql(u8, api, "health")) {
        return alloc.dupe(u8, "{\"ok\":true,\"status\":200,\"data\":{\"ok\":true,\"status\":\"healthy\"}}");
    }
    if (std.mem.eql(u8, api, "manifest")) {
        return alloc.dupe(u8, "{\"ok\":true,\"status\":200,\"data\":{\"kind\":\"z-agenthub-manifest\"}}");
    }
    if (std.mem.eql(u8, api, "tools")) {
        return alloc.dupe(u8, "{\"ok\":true,\"status\":200,\"data\":{\"tools\":[{\"name\":\"a\"},{\"name\":\"b\"}]}}");
    }
    if (std.mem.eql(u8, api, "create_session")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"session\":{\"id\":\"s1\",\"title\":\"demo\",\"agent\":\"default\",\"messages\":[]}}}",
        );
    }
    if (std.mem.eql(u8, api, "get_session")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"session\":{\"id\":\"s1\",\"title\":\"demo\",\"agent\":\"default\",\"created_at\":\"t1\"}}}",
        );
    }
    if (std.mem.eql(u8, api, "list_sessions")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"sessions\":[{\"id\":\"s1\",\"title\":\"demo\"},{\"id\":\"s2\"}],\"count\":2}}",
        );
    }
    if (std.mem.eql(u8, api, "delete_session")) {
        return alloc.dupe(u8, "{\"ok\":true,\"status\":200,\"data\":{\"deleted\":true}}");
    }
    if (std.mem.eql(u8, api, "chat")) {
        return alloc.dupe(
            u8,
            "{\"ok\":true,\"status\":200,\"data\":{\"session_id\":\"s1\",\"task_id\":\"task-1\",\"task\":{\"id\":\"task-1\",\"status\":\"completed\",\"result\":{\"answer\":\"42\"}}}}",
        );
    }
    return alloc.dupe(u8, "{\"ok\":true,\"status\":200,\"data\":{}}");
}

fn mockClose(ctx: *anyopaque) void {
    const self: *Mock = @ptrCast(@alignCast(ctx));
    self.closed = true;
    self.close_calls += 1;
}

fn objectOf(value: std.json.Value) std.json.ObjectMap {
    return switch (value) {
        .object => |obj| obj,
        else => unreachable,
    };
}

fn fieldString(value: std.json.Value, key: []const u8) []const u8 {
    const obj = objectOf(value);
    const field = obj.get(key) orelse return "";
    return switch (field) {
        .string => |s| s,
        else => "",
    };
}

fn fieldBool(value: std.json.Value, key: []const u8) bool {
    const obj = objectOf(value);
    const field = obj.get(key) orelse return false;
    return switch (field) {
        .bool => |b| b,
        else => false,
    };
}

fn fieldArrayLen(value: std.json.Value, key: []const u8) usize {
    const obj = objectOf(value);
    const field = obj.get(key) orelse return 0;
    return switch (field) {
        .array => |arr| arr.items.len,
        else => 0,
    };
}

test "options normalization" {
    const raw_empty = z.Options{
        .endpoint = "   ",
        .app_name = "\t",
        .timeout_ms = 0,
        .token = "  tok  ",
    };
    const empty = raw_empty.normalized();
    try testing.expectEqualStrings(z.DefaultEndpoint, empty.endpoint);
    try testing.expectEqualStrings(z.DefaultAppName, empty.app_name);
    try testing.expectEqual(z.DefaultTimeoutMs, empty.timeout_ms);
    try testing.expectEqualStrings("tok", empty.token);

    const raw_custom = z.Options{
        .endpoint = " ipc:custom ",
        .app_name = " Hub ",
        .timeout_ms = 2500,
        .token = "  ",
    };
    const custom = raw_custom.normalized();
    try testing.expectEqualStrings("ipc:custom", custom.endpoint);
    try testing.expectEqualStrings("Hub", custom.app_name);
    try testing.expectEqual(@as(u64, 2500), custom.timeout_ms);
    try testing.expectEqualStrings("", custom.token);
}

test "service info and lazy connect" {
    var mock = Mock.init(testing.allocator, .general);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, .{ .timeout_ms = 1234 }, mock.transport());
    defer client.deinit();

    try client.connect();
    try client.connect();
    try testing.expectEqual(@as(usize, 0), mock.calls);

    const info = try client.serviceInfo();
    try testing.expectEqualStrings("Z-AgentHub", info.name);
    try testing.expectEqualStrings("1.1.1", info.version);
    try testing.expectEqualStrings("ZAgentHub", info.app_name);
    try testing.expectEqual(@as(usize, 2), info.apis.len);
    try testing.expectEqualStrings("health", info.apis[0]);
    try testing.expectEqualStrings("chat", info.apis[1]);
    try testing.expectEqual(@as(usize, 1), mock.calls);
    try testing.expectEqualStrings("service_info", mock.last_api);
    try testing.expectEqualStrings("{}", mock.last_payload);
    try testing.expectEqual(@as(u64, 1234), mock.last_timeout_ms);
}

test "health manifest and tools" {
    var mock = Mock.init(testing.allocator, .general);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    const health = try client.health();
    try testing.expect(fieldBool(health, "ok"));
    try testing.expectEqualStrings("healthy", fieldString(health, "status"));
    try testing.expectEqualStrings("health", mock.last_api);

    const manifest = try client.manifest();
    try testing.expectEqualStrings("z-agenthub-manifest", fieldString(manifest, "kind"));
    try testing.expectEqualStrings("manifest", mock.last_api);

    const tools = try client.tools();
    try testing.expectEqual(@as(usize, 2), fieldArrayLen(tools, "tools"));
    try testing.expectEqualStrings("tools", mock.last_api);
    try testing.expectEqual(@as(usize, 3), mock.calls);
    try testing.expectEqual(@as(u64, z.DefaultTimeoutMs), mock.last_timeout_ms);
}

test "raw call token injection and caller override" {
    var mock = Mock.init(testing.allocator, .general);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(
        testing.allocator,
        .{ .token = "  secret  " },
        mock.transport(),
    );
    defer client.deinit();

    _ = try client.callRaw("ping", null);
    try testing.expectEqualStrings("ping", mock.last_api);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"token\":\"secret\"") != null);
    try testing.expect(std.mem.indexOfScalar(u8, mock.last_payload, ' ') == null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "secret") != null);

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const ta = arena.allocator();
    var obj: std.json.ObjectMap = .empty;
    try obj.put(ta, "token", .{ .string = "caller" });
    try obj.put(ta, "value", .{ .integer = 7 });
    _ = try client.callRaw("ping", .{ .object = obj });
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"token\":\"caller\"") != null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"secret\"") == null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"value\":7") != null);

    try testing.expectError(error.ApiError, client.callRaw("", null));
    try testing.expectEqualStrings("INVALID_ARGUMENT", client.lastError().?.code);
    try testing.expectError(error.ApiError, client.callRaw("ping", .{ .integer = 1 }));
    try testing.expectEqualStrings("INVALID_ARGUMENT", client.lastError().?.code);
}

test "api error envelope is surfaced" {
    var mock = Mock.init(testing.allocator, .error_envelope);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    try testing.expectError(error.ApiError, client.health());
    const info = client.lastError().?;
    try testing.expectEqualStrings("API_ERROR", info.code);
    try testing.expectEqualStrings("health", info.api);
    try testing.expectEqual(@as(i64, 404), info.status);
    try testing.expectEqualStrings("session not found", info.detail);
}

test "invalid responses and transport timeout" {
    var mock = Mock.init(testing.allocator, .invalid_json);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();
    try testing.expectError(error.ApiError, client.health());
    try testing.expectEqualStrings("INVALID_RESPONSE", client.lastError().?.code);
    try testing.expect(client.lastError().?.detail.len > 0);

    mock.mode = .missing_ok;
    try testing.expectError(error.ApiError, client.health());
    try testing.expectEqualStrings("INVALID_RESPONSE", client.lastError().?.code);
    try testing.expectEqualStrings("response is missing the ok field", client.lastError().?.detail);

    mock.mode = .empty_response;
    try testing.expectError(error.ApiError, client.health());
    try testing.expectEqualStrings("INVALID_RESPONSE", client.lastError().?.code);
    try testing.expectEqualStrings("empty response", client.lastError().?.detail);

    mock.mode = .timeout;
    try testing.expectError(error.ApiError, client.health());
    try testing.expectEqualStrings("CALL_TIMEOUT", client.lastError().?.code);
    try testing.expectEqual(@as(u64, z.DefaultTimeoutMs), mock.last_timeout_ms);
}

test "session lifecycle and request payloads" {
    var mock = Mock.init(testing.allocator, .general);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    const created = try client.createSession("demo", "  ");
    try testing.expectEqualStrings("s1", created.id);
    try testing.expectEqualStrings("demo", created.title);
    try testing.expectEqualStrings("default", created.agent);
    try testing.expectEqualStrings("create_session", mock.last_api);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"title\":\"demo\"") != null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"agent\":\"default\"") != null);

    const loaded = try client.getSession("s1");
    try testing.expectEqualStrings("s1", loaded.id);
    try testing.expectEqualStrings("demo", loaded.title);
    try testing.expectEqualStrings("default", loaded.agent);
    try testing.expectEqualStrings("t1", loaded.created_at);
    try testing.expectEqualStrings("get_session", mock.last_api);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"session_id\":\"s1\"") != null);

    const listed = try client.listSessions(100);
    try testing.expectEqual(@as(i64, 2), listed.count);
    try testing.expectEqual(@as(usize, 2), listed.sessions.len);
    try testing.expectEqualStrings("s1", listed.sessions[0].id);
    try testing.expectEqualStrings("s2", listed.sessions[1].id);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"limit\":100") != null);

    _ = try client.listSessions(0);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "limit") == null);

    try client.deleteSession("s1");
    try testing.expectEqualStrings("delete_session", mock.last_api);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"session_id\":\"s1\"") != null);
    try testing.expectEqual(@as(usize, 5), mock.calls);
}

test "session without id is rejected" {
    var mock = Mock.init(testing.allocator, .session_missing_id);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    try testing.expectError(error.ApiError, client.createSession("x", "default"));
    try testing.expectEqualStrings("INVALID_RESPONSE", client.lastError().?.code);
    try testing.expectEqualStrings("session id is empty", client.lastError().?.detail);
}

test "chat normalizes default wait and answer" {
    var mock = Mock.init(testing.allocator, .general);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    const first = try client.chat("hi", .{});
    try testing.expectEqualStrings("s1", first.session_id);
    try testing.expectEqualStrings("task-1", first.task_id);
    try testing.expectEqualStrings("task-1", first.task.id);
    try testing.expectEqualStrings("completed", first.task.status);
    try testing.expectEqualStrings("42", first.answer);
    try testing.expectEqualStrings("chat", mock.last_api);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"wait\":true") != null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"message\":\"hi\"") != null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "session_id") == null);

    const second = try client.chat("next", .{
        .session_id = " s1 ",
        .agent = " default ",
        .wait = false,
    });
    try testing.expectEqualStrings("42", second.answer);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"wait\":false") != null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"session_id\":\"s1\"") != null);
    try testing.expect(std.mem.indexOf(u8, mock.last_payload, "\"agent\":\"default\"") != null);
}

test "chat missing task id and top-level task fallback" {
    var mock = Mock.init(testing.allocator, .no_task_id);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    try testing.expectError(error.ApiError, client.chat("hi", .{}));
    try testing.expectEqualStrings("INVALID_RESPONSE", client.lastError().?.code);
    try testing.expectEqualStrings("chat returned no task id", client.lastError().?.detail);

    mock.mode = .top_task;
    const reply = try client.chat("hi", .{});
    try testing.expectEqualStrings("task-1", reply.task_id);
    try testing.expectEqualStrings("task-1", reply.task.id);
    try testing.expectEqualStrings("top-answer", reply.answer);
}

test "extractAnswer prefers nested result then task answer" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const ta = arena.allocator();
    const nested = try std.json.parseFromSliceLeaky(
        std.json.Value,
        ta,
        "{\"answer\":\"nested\"}",
        .{ .allocate = .alloc_always },
    );
    try testing.expectEqualStrings("nested", z.extractAnswer(.{ .result = nested, .answer = "top" }));
    try testing.expectEqualStrings("top", z.extractAnswer(.{ .result = .null, .answer = "top" }));
    try testing.expectEqualStrings("", z.extractAnswer(.{}));
}

test "close is idempotent and blocks further calls" {
    var mock = Mock.init(testing.allocator, .general);
    defer mock.deinit();
    var client = try z.Client.initWithTransport(testing.allocator, z.Options.init(), mock.transport());
    defer client.deinit();

    _ = try client.health();
    try testing.expectEqual(@as(usize, 1), mock.calls);
    try testing.expect(!mock.closed);

    client.close();
    client.close();
    try testing.expect(mock.closed);
    try testing.expectEqual(@as(usize, 1), mock.close_calls);

    try testing.expectError(error.ApiError, client.health());
    try testing.expectEqualStrings("TRANSPORT_CLOSED", client.lastError().?.code);
    try testing.expectEqual(@as(usize, 1), mock.calls);
}