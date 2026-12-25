# LingoFuse-zigAgent

> **Z-series open-source navigation**: this project is part of the Z-series open-source ecosystem. Project entry [github.com/PassByYou888/Z-AgentHub](https://github.com/PassByYou888/Z-AgentHub) · Capability and download overview [zpascal.net](https://zpascal.net/) · Desktop workbench [Z-Studio](https://zpascal.net/zstudio.html) · GitHub [@PassByYou888](https://github.com/PassByYou888) · Feedback [Issues](https://github.com/PassByYou888/LingoFuse-zigAgent/issues)

> Chinese version: [readme_zh.md](readme_zh.md) | English version: [readme.md](readme.md)

Official **Zig** client for the unified **Z-AgentHub** LingoFuse JSON protocol. It connects to `ipc:z_agenthub` / `ZAgentHub` by default and exposes typed Zig APIs for sessions, chat, tools, health checks, capability manifests and raw API calls.

- Language: Zig 0.17.0 (verified with 0.17.0)
- Transport: vendored LingoFuse Zig binding plus C/C++ sources over IPC
- Protocol: Z-AgentHub 1.1.x (22 APIs / 21 tools)
- Dependency: Zig standard library only

<!-- z-agenthub-language-fit-start -->

## Zig: an Agent edge executor with fewer dependencies and hard boundaries

Edge devices, tiny CLIs and latency-sensitive tools rarely have room for a Python runtime or a large service stack. Zig can produce a small cross-compiled binary and call C libraries directly, which makes it a practical last-mile executor for Agent actions.

### What the Zig client enables

- Build a small Zig tool or edge helper that connects to Z-AgentHub over LingoFuse and exposes only the system actions you choose.
- Keep the dependency surface to the Zig standard library and vendored binding; cross-compile the same tool for different targets.
- Let the Hub own planning and sessions while Zig handles constrained work such as reading a sensor, invoking a C library or running a bounded command.

### A small executor between the physical world and the Agent

```mermaid
flowchart LR
    Trigger["Sensor or CLI trigger"] --> Tool["Zig tool executable"]
    Tool -->|"LingoFuse IPC"| Hub["Z-AgentHub plan"]
    Hub --> Decision["Bounded action"]
    Decision --> Tool
    Tool --> System["C library or device API"]
    System --> Log["Result and local log"]
    Log --> Hub
```

### Where Zig adds friction today

- The language and standard library move quickly, and examples from older releases can mislead.
- Manual memory management, error sets and allocator plumbing are deliberate, but verbose in quick prototypes.
- The ecosystem is small and C interop docs are uneven, so integration choices deserve extra care.

### Edge constraint: typical overhead vs. Zig path

| Edge constraint | Typical overhead | Zig client path |
| --- | --- | --- |
| Small disk image | Runtime and service stack | Single native binary |
| Cross compilation | Per-target toolchain setup | Zig target build |
| C library call | Generated glue layer | Direct C interop |

Z-AgentHub handles models and session state; this repository provides the Zig client, C/C++ binding and probe. Zig keeps the local executor small, explicit and portable.

---

## Architecture

```mermaid
flowchart LR
  App["Zig application"] --> Client["ZAgentHub.Client"]
  Client --> Opts["Options / token"]
  Client --> Transport["Transport vtable"]
  Transport --> Real["LingoFuseTransport"]
  Real --> Binding["Vendored LingoFuse Zig binding"]
  Binding --> LF["LingoFuse IPC runtime"]
  LF --> Hub["Z-AgentHub"]
  Hub --> Caps["Sessions / chat / tools"]
  Client -. unit tests .-> Fake["Mock transport"]
```

This client uses exactly the same endpoint and JSON envelopes as the official Pascal, C++, C#, TypeScript, Go, Rust, Java, Python, Ruby, Dart, Nim, Elixir and Julia clients. Multiple language clients can share one Hub and the same session store.

## Request flow

```mermaid
sequenceDiagram
    participant App as Zig app
    participant C as ZAgentHub.Client
    participant T as LingoFuseTransport
    participant L as LingoFuse runtime
    participant H as Z-AgentHub
    App->>C: createSession(title, agent)
    C->>C: inject token and build JSON
    C->>T: call_fn(api, payload)
    T->>L: write JSON + NUL and call target app
    L->>H: ipc:z_agenthub request
    H-->>L: JSON envelope ok/data/error
    L-->>T: NUL-terminated response text
    T-->>C: raw response bytes
    C->>C: parse JSON, check ok, unwrap data
    C-->>App: Session struct
```

## Connection lifecycle

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Connected: connect (init + prepare + checkApi)
    Connected --> Connected: callRaw / chat / session calls
    Connected --> Closed: close (clear events, exit, shutdown)
    Closed --> [*]
```

## Requirements

| Component | Requirement |
| --- | --- |
| Zig | 0.17.x (verified with 0.17.0) |
| Build deps | Zig stdlib and vendored C/C++ sources |
| Runtime | LingoFuse x64 runtime DLL on PATH |
| Target | Verified on Windows x64 |

`build.ps1` resolves Zig from `-ZigPath`, `LF_ZIG`, `PATH` and common install paths, then enforces version `0.17.x`. Building and unit tests do not load the runtime DLL; real IPC requires the directory containing `LingoFuse64.dll` on `PATH`.

## Build and test

```powershell
.\build.ps1
.\test.ps1
```

`build.ps1` produces `zig-out\bin\z_agenthub_probe.exe` and checks the probe help entry. `build.ps1 -Clean` clears build output first. `test.ps1` runs the Zig unit suite.

## Quick start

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

Enable token authentication when required:

```zig
var client = try z.Client.init(
    std.heap.page_allocator,
    .{ .token = "your-token" },
);
```

The client injects the configured token unless the request payload already contains a `token` field. `Client.init` copies option strings and keeps response data in an internal arena; callers keep the client alive until `Client.deinit`.

## Client API

| Capability | Zig API | Verified by |
| --- | --- | --- |
| Service discovery | `serviceInfo` | Real IPC |
| Health check | `health` | Real IPC |
| Capability manifest | `manifest` | Real IPC |
| Tool catalog | `tools` | Real IPC |
| Create and list sessions | `createSession`, `listSessions` | Real IPC |
| Read and delete session | `getSession`, `deleteSession` | Shared session |
| Chat | `chat`, `ChatOptions` | Unit tests |
| Raw API call | `callRaw` | Unit tests |
| Token auth | `Options.token` | Unit tests |
| Error model | `ErrorInfo` | Unit tests |

Business responses must contain a boolean `ok` field; `data` is unwrapped. `service_info` returns the service object directly. `Client.lastError()` returns `ErrorInfo` with `api`, `code`, `status` and `detail`.

Common error codes: `INVALID_ARGUMENT`, `INVALID_RESPONSE`, `API_ERROR`, `CONNECT_FAILED`, `CONNECT_TIMEOUT`, `CALL_FAILED`, `CALL_TIMEOUT`, `TRANSPORT_CLOSED`. The task type is named `Task`; its error field is `error_message` to avoid the Zig keyword.

## Transport abstraction and modules

```mermaid
flowchart TD
  Client["ZAgentHub.Client"] --> CallRaw["callRaw"]
  CallRaw --> Transport["Transport.call_fn"]
  Transport --> LF["LingoFuseTransport"]
  LF --> Framework["lf.framework"]
  Framework --> Handle["lf.DataHandle"]
  Handle --> IO["lf.io.writeString / readString"]
  IO --> Runtime["LingoFuse64.dll"]
  Client --> Decode["ok/data validation + typed decode"]
```

| Module | Responsibility |
| --- | --- |
| `src/z_agenthub.zig` | Client, types, transport, LingoFuse transport |
| `src/z_agenthub_probe.zig` | Interop probe CLI |
| `src/lingofuse.zig` etc. | Vendored upstream LingoFuse Zig binding |
| `c/` | Vendored C ABI loader and JSON bridge |
| `test/runtests.zig` | Runtime-free unit tests |

## Probe

```powershell
.\zig-out\bin\z_agenthub_probe.exe --title "Zig Probe" --keep-session
.\zig-out\bin\z_agenthub_probe.exe --session sess_xxx --delete-session
```

Options: `--endpoint`, `--app`, `--token`, `--timeout`, `--session`, `--title`, `--keep-session`, `--delete-session`, `--chat`, `--help`.

Environment defaults: `Z_AGENTHUB_ENDPOINT`, `Z_AGENTHUB_APP`, `Z_AGENTHUB_TOKEN`, `Z_AGENTHUB_SESSION`. Ensure the directory containing `LingoFuse64.dll` is on `PATH` before running the real IPC probe.

The probe prints one compact JSON line with `service`, `version`, `apis_count`, `health_ok`, `manifest_kind`, `tools_count`, `session_id`, `session_ok`, `list_count`, `list_contains_session`, `roundtrip` and related fields.

## Interoperability validation

- 12 unit tests and 109 assertions passed with the built-in mock transport.
- Real IPC to Z-AgentHub 1.1.1: 22 APIs, 21 tools, `health_ok = true`.
- Probe session `sess_2d6941680ed2` completed create, read, list and delete.
- Shared session `sess_3ff79004eb9c`: Zig created and kept it, Go joined and read it, then Zig read and deleted it.

Official clients cover Pascal v1/v3, C++, C#/.NET, TypeScript, Go, Rust, Java, Python, Ruby, Dart, Nim, Elixir, Julia and Zig.

## Layout

```text
LingoFuse-zigAgent/
├─ build.zig / build.zig.zon      Zig build script and package metadata
├─ src/z_agenthub.zig             Client, errors and transport implementation
├─ src/z_agenthub_probe.zig       Interop probe CLI
├─ src/lingofuse.zig etc.         Vendored LingoFuse Zig binding
├─ c/                             Vendored C ABI and JSON bridge sources
├─ test/runtests.zig              Runtime-free unit tests
├─ build.ps1                      Resolve toolchain and build the probe
├─ test.ps1                       Build and run unit tests
└─ README.md / README_zh.md
```

## Implementation notes

- On first connect, `LingoFuseTransport` calls `framework.init`, applies quiet/connection options, runs `resetPrepare`, `prepareClient` and `prepareDone`, then polls `checkApi` until the service is visible.
- Each call creates a request handle with `DataHandle.create`, writes JSON plus a trailing NUL via `lf.io.writeString`, requests a response with `callOptional`, and reads text via `lf.io.readString`.
- `close` is idempotent: it clears network events, exits the main thread, shuts down and releases the runtime. Calls after close return `TRANSPORT_CLOSED`.
- The probe currently targets Windows x64 and uses the system `Sleep` call for connection polling; porting to another platform requires replacing that wait helper.

## Licensing and legal risk self-assessment checklist

> This checklist is an engineering self-assessment. It is not legal advice and does not warrant clean title; read the root `LICENSE`, `THIRD_PARTY_NOTICES.md` and `LICENSES/` before use or distribution.

- **Root license**: MIT (see the root `LICENSE`); third-party components (if any) retain their own licenses.
- **Source redistribution**: keep the root `LICENSE`, copyright notices, source-file headers and third-party license notices; when modifying third-party files, keep the original notices and state the changes.
- **Binary and model distribution**: ship this repository's license and third-party notices with the package; if Release assets contain third-party libraries or models, attach their full license texts and attribution as required upstream.
- **Commercial / closed-source distribution**: you may use the original parts after retaining the copyright and license notices; if GPL/LGPL/proprietary third-party files are included, check their obligations item by item and replace them or obtain a license first.
- **Patents and standards**: where codecs, algorithms, models or industry standards are involved, the repository license grants no patent license; perform your own FTO / patent assessment before commercial distribution.
- **No warranty**: the software is provided "as is", without warranties of merchantability, fitness for a particular purpose or non-infringement; use at your own risk.
- **Conclusion**: if you cannot accept any residual risk above, replace the relevant components, obtain a license, or stop using or distributing the project.
