# LingoFuse-zigAgent

> **Z 系开源项目导航**：本项目属于 Z 系开源生态。项目入口 [github.com/PassByYou888/Z-AgentHub](https://github.com/PassByYou888/Z-AgentHub) · 能力与下载总览 [zpascal.net](https://zpascal.net/) · 桌面工作台 [Z-Studio](https://zpascal.net/zstudio.html) · 开源主页 [GitHub @PassByYou888](https://github.com/PassByYou888) · 问题反馈 [Issues](https://github.com/PassByYou888/LingoFuse-zigAgent/issues)

> 中文版：[readme_zh.md](readme_zh.md) | English version: [readme.md](readme.md)

**Z-AgentHub** 统一 LingoFuse JSON 协议的官方 **Zig** 客户端。默认连接 `ipc:z_agenthub` / `ZAgentHub`，通过类型化 Zig 接口提供会话、聊天、工具、健康检查、能力清单与原始 API 调用。

- 语言：Zig 0.17.0（已实测 0.17.0）
- 传输：内置 LingoFuse Zig 绑定与 C/C++ 源码，走 IPC
- 协议：Z-AgentHub 1.1.x（22 APIs / 21 tools）
- 依赖：仅 Zig 标准库，无第三方包

<!-- z-agenthub-language-fit-start -->

## Zig：依赖更少、边界更硬的小型 Agent 边缘执行器

边缘设备、小 CLI 和对延迟敏感的工具，通常放不下 Python 运行时或大型服务栈。Zig 能产出很小的交叉编译二进制，还能直接调 C 库，适合做 Agent 动作的最后一公里执行器。

### Zig 客户端能实现什么

- 写一个小型 Zig 工具或边缘助手，通过 LingoFuse 连接 Z-AgentHub，只暴露你选定的系统动作。
- 依赖面控制在 Zig 标准库和内置绑定，同一工具可交叉编译到不同目标。
- 规划与会话归 Hub，Zig 负责读取传感器、调用 C 库或执行受限命令等边界清楚的工作。

### 夹在物理世界与 Agent 之间的小执行器

```mermaid
flowchart LR
    Trigger["传感器或 CLI 触发"] --> Tool["Zig 工具可执行文件"]
    Tool -->|"LingoFuse IPC"| Hub["Z-AgentHub 规划"]
    Hub --> Decision["受限动作"]
    Decision --> Tool
    Tool --> System["C 库或设备 API"]
    System --> Log["结果与本地日志"]
    Log --> Hub
```

### Zig 目前额外的摩擦

- 语言和标准库演进很快，旧版本示例可能带偏方向。
- 手动内存管理、错误集和 allocator 传递是有意设计，但在快速原型里比较啰嗦。
- 生态小，C 互操作文档参差不齐，集成选择需要更谨慎。

### 边缘约束：常见开销与 Zig 路径

| 边缘约束 | 常见开销 | Zig 客户端路径 |
| --- | --- | --- |
| 磁盘镜像小 | 运行时加服务栈 | 单一原生二进制 |
| 交叉编译 | 逐目标配工具链 | Zig 按目标构建 |
| 调用 C 库 | 先生成胶水层 | 直接 C 互操作 |

模型和会话状态归 Z-AgentHub；本仓库提供 Zig 客户端、C/C++ 绑定和探针。Zig 让本地执行器保持小、明确、可移植。

---

## 架构

```mermaid
flowchart LR
  App["Zig 应用"] --> Client["ZAgentHub.Client"]
  Client --> Opts["Options / token"]
  Client --> Transport["Transport 函数表"]
  Transport --> Real["LingoFuseTransport"]
  Real --> Binding["内置 LingoFuse Zig 绑定"]
  Binding --> LF["LingoFuse IPC 运行时"]
  LF --> Hub["Z-AgentHub"]
  Hub --> Caps["会话 / 聊天 / 工具"]
  Client -. 单元测试 .-> Fake["测试用 Mock 传输"]
```

本客户端与 Pascal、C++、C#、TypeScript、Go、Rust、Java、Python、Ruby、Dart、Nim、Elixir、Julia 官方客户端使用完全相同的端点和 JSON 信封；多个语言客户端可以共享同一个 Hub 与同一份会话存储。

## 请求流程

```mermaid
sequenceDiagram
    participant App as Zig 应用
    participant C as ZAgentHub.Client
    participant T as LingoFuseTransport
    participant L as LingoFuse 运行时
    participant H as Z-AgentHub
    App->>C: createSession(title, agent)
    C->>C: 注入 token 并构造 JSON
    C->>T: call_fn(api, payload)
    T->>L: 写入 JSON + NUL 并调用目标应用
    L->>H: ipc:z_agenthub 请求
    H-->>L: JSON 信封 ok/data/error
    L-->>T: 以 NUL 结尾的响应文本
    T-->>C: 原始响应字节
    C->>C: 解析 JSON、校验 ok、解包 data
    C-->>App: Session 结构体
```

## 连接生命周期

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Connected: connect (init + prepare + checkApi)
    Connected --> Connected: callRaw / chat / 会话调用
    Connected --> Closed: close (清理事件、退出、关闭)
    Closed --> [*]
```

## 环境要求

| 组件 | 要求 |
| --- | --- |
| Zig | 0.17.x（已实测 0.17.0） |
| 编译依赖 | 仅 Zig 标准库与内置 C/C++ 源码 |
| 运行时 | LingoFuse x64 运行时 DLL 位于 PATH |
| 目标平台 | 已验证 Windows x64 |

`build.ps1` 按 `-ZigPath`、`LF_ZIG`、`PATH` 和常见安装目录解析 Zig，并校验版本为 `0.17.x`。编译与单元测试不加载运行时 DLL；真实 IPC 连接时需让 `LingoFuse64.dll` 所在目录位于 `PATH`。

## 构建与测试

```powershell
.\build.ps1
.\test.ps1
```

`build.ps1` 生成 `zig-out\bin\z_agenthub_probe.exe` 并检查探针帮助入口；`build.ps1 -Clean` 先清理构建输出；`test.ps1` 执行全部 Zig 单元测试。

## 快速开始

```zig
const std = @import("std");
const z = @import("z_agenthub");

pub fn main() !void {
    var client = try z.Client.init(std.heap.page_allocator, z.Options.init());
    defer client.deinit();

    try client.connect();
    const info = try client.serviceInfo();
    std.debug.print("service={s} version={s}\n", .{ info.name, info.version });

    const session = try client.createSession("zig demo", "default");
    defer client.deleteSession(session.id) catch {};

    const reply = try client.chat("hello", .{ .session_id = session.id });
    std.debug.print("answer={s}\n", .{reply.answer});
}
```

启用鉴权时设置 token：

```zig
var client = try z.Client.init(
    std.heap.page_allocator,
    .{ .token = "your-token" },
);
```

除非请求体已包含 `token` 字段，否则客户端会自动注入配置的 token。`Client.init` 会复制选项字符串，内部使用独立 arena 管理响应数据；调用方负责在 `Client.deinit` 前保持客户端有效。

## 客户端 API

| 能力 | Zig API | 验证 |
| --- | --- | --- |
| 服务发现 | `serviceInfo` | 真实 IPC |
| 健康检查 | `health` | 真实 IPC |
| 能力清单 | `manifest` | 真实 IPC |
| 工具目录 | `tools` | 真实 IPC |
| 会话创建与列表 | `createSession`, `listSessions` | 真实 IPC |
| 会话读取与删除 | `getSession`, `deleteSession` | 共享会话 |
| 聊天 | `chat`, `ChatOptions` | 单元测试 |
| 原始 API 调用 | `callRaw` | 单元测试 |
| Token 鉴权 | `Options.token` | 单元测试 |
| 错误模型 | `ErrorInfo` | 单元测试 |

业务响应会校验布尔字段 `ok` 并解包 `data`；`service_info` 直接返回服务对象。`Client.lastError()` 返回 `ErrorInfo`，包含 `api`、`code`、`status`、`detail` 四个字段。

常见错误码：`INVALID_ARGUMENT`、`INVALID_RESPONSE`、`API_ERROR`、`CONNECT_FAILED`、`CONNECT_TIMEOUT`、`CALL_FAILED`、`CALL_TIMEOUT`、`TRANSPORT_CLOSED`。任务类型命名为 `Task`，其错误字段命名为 `error_message`，避免与 Zig 关键字冲突。

## 传输抽象与模块分层

```mermaid
flowchart TD
  Client["ZAgentHub.Client"] --> CallRaw["callRaw"]
  CallRaw --> Transport["Transport.call_fn"]
  Transport --> LF["LingoFuseTransport"]
  LF --> Framework["lf.framework"]
  Framework --> Handle["lf.DataHandle"]
  Handle --> IO["lf.io.writeString / readString"]
  IO --> Runtime["LingoFuse64.dll"]
  Client --> Decode["ok/data 校验与类型解码"]
```

| 模块 | 职责 |
| --- | --- |
| `src/z_agenthub.zig` | 客户端、类型、传输抽象、LingoFuse 传输 |
| `src/z_agenthub_probe.zig` | 互通探针 CLI |
| `src/lingofuse.zig` 等 | 内置上游 LingoFuse Zig 绑定 |
| `c/` | 内置 C ABI 加载器与 JSON 桥接源码 |
| `test/runtests.zig` | 无运行时依赖的单元测试 |

## 探针

```powershell
.\zig-out\bin\z_agenthub_probe.exe --title "Zig Probe" --keep-session
.\zig-out\bin\z_agenthub_probe.exe --session sess_xxx --delete-session
```

支持参数：`--endpoint`、`--app`、`--token`、`--timeout`、`--session`、`--title`、`--keep-session`、`--delete-session`、`--chat`、`--help`。

环境变量默认值：`Z_AGENTHUB_ENDPOINT`、`Z_AGENTHUB_APP`、`Z_AGENTHUB_TOKEN`、`Z_AGENTHUB_SESSION`。运行真实 IPC 探针前，请确保 `LingoFuse64.dll` 所在目录位于 `PATH`。

探针输出为单行紧凑 JSON，包含 `service`、`version`、`apis_count`、`health_ok`、`manifest_kind`、`tools_count`、`session_id`、`session_ok`、`list_count`、`list_contains_session`、`roundtrip` 等字段。

## 互通验证

- 12 个单元测试、109 条断言全部通过（使用内置 Mock 传输）。
- 真实 IPC 连接 Z-AgentHub 1.1.1：22 APIs、21 tools、`health_ok = true`。
- 探针会话 `sess_2d6941680ed2` 完成创建、读取、列出与删除。
- 共享会话 `sess_3ff79004eb9c`：Zig 创建并保留 → Go 加入并读取 → Zig 读取并删除。

官方客户端覆盖 Pascal v1/v3、C++、C#/.NET、TypeScript、Go、Rust、Java、Python、Ruby、Dart、Nim、Elixir、Julia、Zig。

## 目录结构

```text
LingoFuse-zigAgent/
├─ build.zig / build.zig.zon      Zig 构建脚本与包元数据
├─ src/z_agenthub.zig             客户端、错误与传输实现
├─ src/z_agenthub_probe.zig       互通探针 CLI
├─ src/lingofuse.zig 等           内置 LingoFuse Zig 绑定
├─ c/                             内置 C ABI 与 JSON 桥接源码
├─ test/runtests.zig              无运行时依赖单元测试
├─ build.ps1                      解析工具链并构建探针
├─ test.ps1                       构建并运行单元测试
└─ README.md / README_zh.md
```

## 实现说明

- `LingoFuseTransport` 首次连接时调用 `framework.init`，设置静默与连接选项，执行 `resetPrepare`、`prepareClient`、`prepareDone`，并轮询 `checkApi` 直到服务可见。
- 每次调用通过 `DataHandle.create` 创建请求句柄，以 `lf.io.writeString` 写入 JSON 与结尾 NUL，通过 `callOptional` 获取响应，再用 `lf.io.readString` 读取文本。
- `close` 幂等：清理网络事件、退出主线程、关闭并释放运行时；关闭后的调用返回 `TRANSPORT_CLOSED`。
- 探针当前面向 Windows x64，内部用系统 `Sleep` 做连接轮询等待；移植到其他平台时需替换该等待函数。
