// =============================================================================
//  z_agenthub.zig - Official Zig client for the Z-AgentHub LingoFuse JSON API.
// -----------------------------------------------------------------------------
//  Defaults:
//      endpoint : ipc:z_agenthub
//      app name : ZAgentHub
//      timeout  : 10000 ms
//
//  The client mirrors the 22-API Z-AgentHub protocol shared by the official
//  Pascal, C++, C#, TypeScript, Go, Rust, Java, Python, Ruby, Dart, Nim,
//  Elixir and Julia clients. The transport is abstracted so unit tests can
//  run with an in-memory fake while production uses the vendored LingoFuse
//  Zig binding.
// =============================================================================
const std = @import("std");
const lf = @import("lingofuse");

pub const DefaultEndpoint = "ipc:z_agenthub";
pub const DefaultAppName = "ZAgentHub";
pub const DefaultTimeoutMs: u64 = 10_000;

pub const Options = struct {
    endpoint: []const u8 = DefaultEndpoint,
    app_name: []const u8 = DefaultAppName,
    timeout_ms: u64 = DefaultTimeoutMs,
    token: []const u8 = "",

    pub fn init() Options {
        return .{};
    }

    pub fn normalized(self: Options) Options {
        var out = self;
        out.endpoint = std.mem.trim(u8, out.endpoint, " \t\r\n");
        if (out.endpoint.len == 0) out.endpoint = DefaultEndpoint;
        out.app_name = std.mem.trim(u8, out.app_name, " \t\r\n");
        if (out.app_name.len == 0) out.app_name = DefaultAppName;
        if (out.timeout_ms == 0) out.timeout_ms = DefaultTimeoutMs;
        out.token = std.mem.trim(u8, out.token, " \t\r\n");
        return out;
    }
};

pub const Error = error{ ApiError, OutOfMemory };

pub const ErrorInfo = struct {
    api: []const u8 = "",
    code: []const u8 = "",
    status: i64 = 0,
    detail: []const u8 = "",
};

pub const Transport = struct {
    ctx: *anyopaque,
    call_fn: *const fn (
        ctx: *anyopaque,
        alloc: std.mem.Allocator,
        api: []const u8,
        payload_json: []const u8,
        timeout_ms: u64,
    ) anyerror![]u8,
    close_fn: *const fn (ctx: *anyopaque) void,
};

pub const Session = struct {
    id: []const u8 = "",
    title: []const u8 = "",
    agent: []const u8 = "",
    created_at: []const u8 = "",
    updated_at: []const u8 = "",
    messages: []const std.json.Value = &.{},
};

pub const SessionList = struct {
    sessions: []const Session = &.{},
    count: i64 = 0,
};

pub const Task = struct {
    id: []const u8 = "",
    status: []const u8 = "",
    result: std.json.Value = .null,
    error_message: []const u8 = "",
    answer: []const u8 = "",
};

pub const ChatOptions = struct {
    session_id: []const u8 = "",
    agent: []const u8 = "",
    // null means the protocol default (true).
    wait: ?bool = null,
};

pub const ChatResult = struct {
    session_id: []const u8 = "",
    task_id: []const u8 = "",
    task: Task = .{},
    answer: []const u8 = "",
};

pub const ServiceInfo = struct {
    name: []const u8 = "",
    version: []const u8 = "",
    app_name: []const u8 = "",
    apis: []const []const u8 = &.{},
};

pub const Client = struct {
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    opts: Options,
    transport: ?Transport = null,
    closed: bool = false,
    last_error: ?ErrorInfo = null,

    pub fn init(gpa: std.mem.Allocator, opts_in: Options) Error!Client {
        const norm = opts_in.normalized();
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const endpoint = try a.dupe(u8, norm.endpoint);
        const app_name = try a.dupe(u8, norm.app_name);
        const token = try a.dupe(u8, norm.token);
        return .{
            .gpa = gpa,
            .arena = arena,
            .opts = .{
                .endpoint = endpoint,
                .app_name = app_name,
                .timeout_ms = norm.timeout_ms,
                .token = token,
            },
        };
    }

    pub fn initWithTransport(
        gpa: std.mem.Allocator,
        opts_in: Options,
        transport: Transport,
    ) Error!Client {
        var client = try Client.init(gpa, opts_in);
        client.transport = transport;
        return client;
    }

    pub fn deinit(self: *Client) void {
        if (self.transport != null) self.close();
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn options(self: *const Client) Options {
        return self.opts;
    }

    pub fn lastError(self: *const Client) ?ErrorInfo {
        return self.last_error;
    }

    pub fn close(self: *Client) void {
        if (self.transport) |tr| {
            self.transport = null;
            tr.close_fn(tr.ctx);
        }
        self.closed = true;
    }

    pub fn connect(self: *Client) Error!void {
        if (self.transport != null) return;
        if (self.closed) {
            return self.fail("connect", "TRANSPORT_CLOSED", 0, "client is closed");
        }
        const a = self.arena.allocator();
        const lf_tr = a.create(LingoFuseTransport) catch return error.OutOfMemory;
        lf_tr.* = .{
            .endpoint = self.opts.endpoint,
            .app_name = self.opts.app_name,
            .timeout_ms = self.opts.timeout_ms,
        };
        lf_tr.connect(a) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const code = if (err == error.ConnectTimeout) "CONNECT_TIMEOUT" else "CONNECT_FAILED";
            return self.fail("connect", code, 0, @errorName(err));
        };
        self.transport = lf_tr.asTransport();
    }

    fn fail(
        self: *Client,
        api: []const u8,
        code: []const u8,
        status: i64,
        detail: []const u8,
    ) Error {
        const a = self.arena.allocator();
        const api_copy = a.dupe(u8, api) catch return error.OutOfMemory;
        const code_copy = a.dupe(u8, code) catch return error.OutOfMemory;
        const detail_copy = a.dupe(u8, detail) catch return error.OutOfMemory;
        self.last_error = .{
            .api = api_copy,
            .code = code_copy,
            .status = status,
            .detail = detail_copy,
        };
        return error.ApiError;
    }

    /// Invoke any Z-AgentHub API and return the decoded JSON response.
    /// `payload` must be null or a JSON object. A configured token is
    /// injected unless the payload already has a `token` key.
    pub fn callRaw(
        self: *Client,
        api_name: []const u8,
        payload: ?std.json.Value,
    ) Error!std.json.Value {
        const api = std.mem.trim(u8, api_name, " \t\r\n");
        if (api.len == 0) {
            return self.fail(api_name, "INVALID_ARGUMENT", 0, "api name must not be empty");
        }
        if (self.transport == null) {
            try self.connect();
        }

        var tmp = std.heap.ArenaAllocator.init(self.gpa);
        defer tmp.deinit();
        const ta = tmp.allocator();

        var request: std.json.ObjectMap = .empty;
        if (payload) |value| {
            switch (value) {
                .object => |obj| {
                    var it = obj.iterator();
                    while (it.next()) |entry| {
                        request.put(ta, entry.key_ptr.*, entry.value_ptr.*) catch return error.OutOfMemory;
                    }
                },
                .null => {},
                else => {
                    return self.fail(api, "INVALID_ARGUMENT", 0, "payload must be a JSON object");
                },
            }
        }
        if (self.opts.token.len > 0 and request.get("token") == null) {
            request.put(ta, "token", .{ .string = self.opts.token }) catch return error.OutOfMemory;
        }

        const payload_value = std.json.Value{ .object = request };
        const payload_bytes = std.json.Stringify.valueAlloc(ta, payload_value, .{}) catch {
            return error.OutOfMemory;
        };

        const tr = self.transport.?;
        const raw = tr.call_fn(
            tr.ctx,
            ta,
            api,
            payload_bytes,
            self.opts.timeout_ms,
        ) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return self.fail(api, transportErrorCode(err), 0, @errorName(err));
        };
        if (raw.len == 0) {
            return self.fail(api, "INVALID_RESPONSE", 0, "empty response");
        }

        const data_alloc = self.arena.allocator();
        return std.json.parseFromSliceLeaky(std.json.Value, data_alloc, raw, .{
            .allocate = .alloc_always,
        }) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return self.fail(api, "INVALID_RESPONSE", 0, @errorName(err));
        };
    }

    fn requestData(
        self: *Client,
        api_name: []const u8,
        payload: ?std.json.Value,
    ) Error!std.json.Value {
        const raw = try self.callRaw(api_name, payload);
        const obj = objectOf(raw) orelse {
            return self.fail(api_name, "INVALID_RESPONSE", 0, "response is not a JSON object");
        };
        const ok_value = obj.get("ok") orelse {
            return self.fail(api_name, "INVALID_RESPONSE", 0, "response is missing the ok field");
        };
        const ok = switch (ok_value) {
            .bool => |b| b,
            else => return self.fail(api_name, "INVALID_RESPONSE", 0, "ok field is not a boolean"),
        };
        if (!ok) {
            const status = intField(&obj, "status", 0);
            const raw_msg = stringField(&obj, "error");
            const msg = if (raw_msg.len > 0)
                raw_msg
            else blk: {
                const a = self.arena.allocator();
                break :blk std.fmt.allocPrint(a, "API {s} failed", .{api_name}) catch {
                    return error.OutOfMemory;
                };
            };
            return self.fail(api_name, "API_ERROR", status, msg);
        }
        if (obj.get("data")) |data_value| {
            switch (data_value) {
                .null => return .{ .object = .empty },
                .object => return data_value,
                else => return self.fail(
                    api_name,
                    "INVALID_RESPONSE",
                    0,
                    "data field is not a JSON object",
                ),
            }
        }
        return .{ .object = .empty };
    }

    /// Call `service_info`, which returns the service object directly.
    pub fn serviceInfo(self: *Client) Error!ServiceInfo {
        const raw = try self.callRaw("service_info", null);
        const obj = objectOf(raw) orelse {
            return self.fail("service_info", "INVALID_RESPONSE", 0, "response is not a JSON object");
        };
        if (obj.get("ok")) |ov| {
            switch (ov) {
                .bool => |b| {
                    if (!b) {
                        const status = intField(&obj, "status", 0);
                        const raw_msg = stringField(&obj, "error");
                        const msg = if (raw_msg.len > 0) raw_msg else "service_info failed";
                        return self.fail("service_info", "API_ERROR", status, msg);
                    }
                },
                else => {},
            }
        }

        var apis: []const []const u8 = &.{};
        if (obj.get("apis")) |av| {
            switch (av) {
                .array => |arr| {
                    const a = self.arena.allocator();
                    const out = a.alloc([]const u8, arr.items.len) catch return error.OutOfMemory;
                    for (arr.items, 0..) |item, i| {
                        switch (item) {
                            .string => |s| out[i] = s,
                            else => return self.fail(
                                "service_info",
                                "INVALID_RESPONSE",
                                0,
                                "apis contains a non-string entry",
                            ),
                        }
                    }
                    apis = out;
                },
                .null => {},
                else => return self.fail(
                    "service_info",
                    "INVALID_RESPONSE",
                    0,
                    "apis field is not an array",
                ),
            }
        }
        return .{
            .name = stringField(&obj, "name"),
            .version = stringField(&obj, "version"),
            .app_name = stringField(&obj, "app_name"),
            .apis = apis,
        };
    }

    pub fn health(self: *Client) Error!std.json.Value {
        return self.requestData("health", null);
    }

    pub fn manifest(self: *Client) Error!std.json.Value {
        return self.requestData("manifest", null);
    }

    pub fn tools(self: *Client) Error!std.json.Value {
        return self.requestData("tools", null);
    }

    pub fn createSession(self: *Client, title: []const u8, agent_in: []const u8) Error!Session {
        var tmp = std.heap.ArenaAllocator.init(self.gpa);
        defer tmp.deinit();
        const ta = tmp.allocator();

        const agent = blk: {
            const trimmed = std.mem.trim(u8, agent_in, " \t\r\n");
            break :blk if (trimmed.len > 0) trimmed else "default";
        };
        var obj: std.json.ObjectMap = .empty;
        obj.put(ta, "title", .{ .string = title }) catch return error.OutOfMemory;
        obj.put(ta, "agent", .{ .string = agent }) catch return error.OutOfMemory;

        const data_value = try self.requestData("create_session", .{ .object = obj });
        const data = objectOf(data_value) orelse {
            return self.fail("create_session", "INVALID_RESPONSE", 0, "data is not a JSON object");
        };
        const session_value = data.get("session") orelse {
            return self.fail("create_session", "INVALID_RESPONSE", 0, "response contains no session");
        };
        const session = try self.decodeSession("create_session", session_value);
        if (std.mem.trim(u8, session.id, " \t\r\n").len == 0) {
            return self.fail("create_session", "INVALID_RESPONSE", 0, "session id is empty");
        }
        return session;
    }

    pub fn listSessions(self: *Client, limit: i64) Error!SessionList {
        var tmp = std.heap.ArenaAllocator.init(self.gpa);
        defer tmp.deinit();
        const ta = tmp.allocator();
        var obj: std.json.ObjectMap = .empty;
        if (limit > 0) {
            obj.put(ta, "limit", .{ .integer = limit }) catch return error.OutOfMemory;
        }
        const data_value = try self.requestData("list_sessions", .{ .object = obj });
        const data = objectOf(data_value) orelse {
            return self.fail("list_sessions", "INVALID_RESPONSE", 0, "data is not a JSON object");
        };

        var sessions: []const Session = &.{};
        if (data.get("sessions")) |sv| {
            switch (sv) {
                .null => {},
                .array => |arr| {
                    const a = self.arena.allocator();
                    const out = a.alloc(Session, arr.items.len) catch return error.OutOfMemory;
                    for (arr.items, 0..) |item, i| {
                        out[i] = try self.decodeSession("list_sessions", item);
                    }
                    sessions = out;
                },
                else => return self.fail(
                    "list_sessions",
                    "INVALID_RESPONSE",
                    0,
                    "sessions field is not an array",
                ),
            }
        }
        var count = intField(&data, "count", 0);
        if (count == 0 and sessions.len > 0) {
            count = @intCast(sessions.len);
        }
        return .{ .sessions = sessions, .count = count };
    }

    pub fn getSession(self: *Client, session_id: []const u8) Error!Session {
        var tmp = std.heap.ArenaAllocator.init(self.gpa);
        defer tmp.deinit();
        const ta = tmp.allocator();
        var obj: std.json.ObjectMap = .empty;
        obj.put(ta, "session_id", .{ .string = session_id }) catch return error.OutOfMemory;

        const data_value = try self.requestData("get_session", .{ .object = obj });
        const data = objectOf(data_value) orelse {
            return self.fail("get_session", "INVALID_RESPONSE", 0, "data is not a JSON object");
        };
        const session_value = data.get("session") orelse {
            return self.fail("get_session", "INVALID_RESPONSE", 0, "response contains no session");
        };
        const session = try self.decodeSession("get_session", session_value);
        if (std.mem.trim(u8, session.id, " \t\r\n").len == 0) {
            return self.fail("get_session", "INVALID_RESPONSE", 0, "session id is empty");
        }
        return session;
    }

    pub fn deleteSession(self: *Client, session_id: []const u8) Error!void {
        var tmp = std.heap.ArenaAllocator.init(self.gpa);
        defer tmp.deinit();
        const ta = tmp.allocator();
        var obj: std.json.ObjectMap = .empty;
        obj.put(ta, "session_id", .{ .string = session_id }) catch return error.OutOfMemory;
        _ = try self.requestData("delete_session", .{ .object = obj });
    }

    pub fn chat(self: *Client, message: []const u8, opts: ChatOptions) Error!ChatResult {
        var tmp = std.heap.ArenaAllocator.init(self.gpa);
        defer tmp.deinit();
        const ta = tmp.allocator();

        const wait = opts.wait orelse true;
        var obj: std.json.ObjectMap = .empty;
        obj.put(ta, "message", .{ .string = message }) catch return error.OutOfMemory;
        obj.put(ta, "wait", .{ .bool = wait }) catch return error.OutOfMemory;
        const sid = std.mem.trim(u8, opts.session_id, " \t\r\n");
        if (sid.len > 0) {
            obj.put(ta, "session_id", .{ .string = sid }) catch return error.OutOfMemory;
        }
        const agent = std.mem.trim(u8, opts.agent, " \t\r\n");
        if (agent.len > 0) {
            obj.put(ta, "agent", .{ .string = agent }) catch return error.OutOfMemory;
        }

        const data_value = try self.requestData("chat", .{ .object = obj });
        const data = objectOf(data_value) orelse {
            return self.fail("chat", "INVALID_RESPONSE", 0, "data is not a JSON object");
        };

        var task = Task{};
        if (data.get("task")) |task_value| {
            switch (task_value) {
                .object => task = try self.decodeTask("chat", task_value),
                else => {},
            }
        }
        var task_id = stringField(&data, "task_id");
        if (task_id.len == 0) task_id = task.id;
        if (task_id.len == 0) {
            return self.fail("chat", "INVALID_RESPONSE", 0, "chat returned no task id");
        }
        if (task.id.len == 0) task.id = task_id;

        return .{
            .session_id = stringField(&data, "session_id"),
            .task_id = task_id,
            .task = task,
            .answer = extractAnswer(task),
        };
    }

    fn decodeSession(self: *Client, api: []const u8, raw: std.json.Value) Error!Session {
        const obj = objectOf(raw) orelse {
            return self.fail(api, "INVALID_RESPONSE", 0, "session is not a JSON object");
        };
        var messages: []const std.json.Value = &.{};
        if (obj.get("messages")) |mv| {
            switch (mv) {
                .null => {},
                .array => |arr| {
                    const a = self.arena.allocator();
                    messages = a.dupe(std.json.Value, arr.items) catch return error.OutOfMemory;
                },
                else => return self.fail(
                    api,
                    "INVALID_RESPONSE",
                    0,
                    "session messages is not an array",
                ),
            }
        }
        return .{
            .id = stringField(&obj, "id"),
            .title = stringField(&obj, "title"),
            .agent = stringField(&obj, "agent"),
            .created_at = stringField(&obj, "created_at"),
            .updated_at = stringField(&obj, "updated_at"),
            .messages = messages,
        };
    }

    fn decodeTask(self: *Client, api: []const u8, raw: std.json.Value) Error!Task {
        const obj = objectOf(raw) orelse {
            return self.fail(api, "INVALID_RESPONSE", 0, "task is not a JSON object");
        };
        var result: std.json.Value = .null;
        if (obj.get("result")) |rv| result = rv;
        return .{
            .id = stringField(&obj, "id"),
            .status = stringField(&obj, "status"),
            .result = result,
            .error_message = stringField(&obj, "error"),
            .answer = stringField(&obj, "answer"),
        };
    }
};

pub fn extractAnswer(task: Task) []const u8 {
    if (task.result == .object) {
        if (task.result.object.get("answer")) |av| {
            switch (av) {
                .string => |s| return s,
                else => {},
            }
        }
    }
    if (task.answer.len > 0) return task.answer;
    return "";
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

fn intField(obj: *const std.json.ObjectMap, key: []const u8, fallback: i64) i64 {
    const value = obj.get(key) orelse return fallback;
    return switch (value) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        .number_string => |s| std.fmt.parseInt(i64, s, 10) catch fallback,
        else => fallback,
    };
}

fn transportErrorCode(err: anyerror) []const u8 {
    if (err == error.CallTimeout) return "CALL_TIMEOUT";
    if (err == error.ConnectTimeout) return "CONNECT_TIMEOUT";
    return "CALL_FAILED";
}

// =============================================================================
//  Production LingoFuse transport (vendored Zig binding)
// =============================================================================
extern "c" fn Sleep(dwMilliseconds: u32) void;

const LingoFuseTransport = struct {
    endpoint: []const u8,
    app_name: []const u8,
    timeout_ms: u64,
    endpoint_z: [:0]const u8 = "",
    app_name_z: [:0]const u8 = "",
    loaded: bool = false,
    closed: bool = false,

    fn connect(self: *LingoFuseTransport, alloc: std.mem.Allocator) anyerror!void {
        self.endpoint_z = try alloc.dupeSentinel(u8, self.endpoint, 0);
        self.app_name_z = try alloc.dupeSentinel(u8, self.app_name, 0);

        lf.framework.init() catch return error.ConnectFailed;
        self.loaded = true;
        errdefer self.close();

        lf.options.setConsoleOutput(false) catch return error.ConnectFailed;
        lf.options.setQuiet(true) catch return error.ConnectFailed;
        lf.options.setWaitConnectionReadyOk(true) catch return error.ConnectFailed;
        lf.options.setOverlapConnection(true) catch return error.ConnectFailed;
        lf.options.setWaitConnectionTimeout(self.timeout_ms) catch return error.ConnectFailed;

        lf.framework.resetPrepare();
        _ = lf.framework.prepareClient(self.endpoint_z, null) catch return error.ConnectFailed;
        _ = lf.framework.prepareDone();

        const raw_attempts = (self.timeout_ms + 49) / 50;
        const attempts: usize = @intCast(@max(raw_attempts, 1));
        var i: usize = 0;
        while (i < attempts) : (i += 1) {
            if (lf.framework.checkApi(self.app_name_z, "service_info")) return;
            if (i + 1 < attempts) Sleep(50);
        }
        return error.ConnectTimeout;
    }

    fn close(self: *LingoFuseTransport) void {
        if (self.closed) return;
        self.closed = true;
        if (self.loaded) {
            lf.network_events.clearNetworkEvent();
            lf.framework.exitMainThread();
            lf.framework.shutdown();
            lf.framework.deinit();
            self.loaded = false;
        }
    }

    fn asTransport(self: *LingoFuseTransport) Transport {
        return .{
            .ctx = @ptrCast(self),
            .call_fn = lfCall,
            .close_fn = lfClose,
        };
    }
};

fn lfCall(
    ctx: *anyopaque,
    alloc: std.mem.Allocator,
    api: []const u8,
    payload_json: []const u8,
    timeout_ms: u64,
) anyerror![]u8 {
    const self: *LingoFuseTransport = @ptrCast(@alignCast(ctx));
    const api_z = try alloc.dupeSentinel(u8, api, 0);
    defer alloc.free(api_z);

    var param = lf.DataHandle.create(api_z) catch return error.CallFailed;
    defer param.deinit();
    lf.io.writeString(&param, payload_json) catch return error.CallFailed;

    var maybe = lf.framework.callOptional(self.app_name_z, &param, timeout_ms) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return error.CallFailed;
    };
    defer {
        if (maybe) |*r| r.deinit();
    }
    if (maybe) |*r| {
        const text = lf.io.readString(r, alloc) catch return error.CallFailed;
        if (text.len == 0) return error.CallFailed;
        return text;
    }
    return error.CallTimeout;
}

fn lfClose(ctx: *anyopaque) void {
    const self: *LingoFuseTransport = @ptrCast(@alignCast(ctx));
    self.close();
}