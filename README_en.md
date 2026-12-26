# zShell

> **Z-series open-source navigation**: this project is part of the Z-series open-source ecosystem. Project entry [zpascal.net/capabilities.html?cat=systems](https://zpascal.net/capabilities.html?cat=systems) · Capability and download overview [zpascal.net](https://zpascal.net/) · Desktop workbench [Z-Studio](https://zpascal.net/zstudio.html) · GitHub [@PassByYou888](https://github.com/PassByYou888) · Feedback [Issues](https://github.com/PassByYou888/zShell/issues)

> Chinese version: [README.md](README.md) | English version: [README_en.md](README_en.md)

> **Development philosophy: human-centered, AI-assisted.** All of Lao Zhang's projects follow this principle: without AI, people can still competently take over and continue the existing development. For example, you can take a repository's code and carry on development completely independently of AI, relying on the source code, documentation and standard engineering workflows; AI is a force that accelerates development, not a barrier to taking over a project.

**zShell is a cross-platform shell execution library for AI agents and multi-process programs, written in Pascal (Delphi and Free Pascal).** It wraps "run a command locally or remotely" into reusable sessions and jobs. It can be embedded in-process as a local command runner, or expose shell capability to other processes, tools and agents on the same machine through **zIPC** (shared-memory RPC), across the network through **ZNetV2** (TCP proxy), or through the **LingoFuse TCP mesh** (12 same-named APIs plus a binary get_file/put_file channel). With the LingoFuse transport, an agent machine without a GPU can send a command to a GPU machine that runs no agent, pull the generated image back byte-for-byte, and both ends can send and receive files: the client uses `--send` / `--recv`, and the server console uses `send` / `recv` against a client reverse app (`--local-app ZShellPeer`). zShell also ships a native **MCP (Model Context Protocol) gateway** (Streamable HTTP and stdio) that any MCP client can call directly and that plugs into a **Z-AgentHub** backend as an external MCP server.

The original core library (`source/`, eight units) and the eleven demos are MIT licensed. `dep/zNetV2`, `dep/zIPC` and `dep/lingofuse` are vendored copies of upstream Z-family dependencies and keep their own MIT attribution and license terms. See `THIRD_PARTY_NOTICES.md`, `LICENSES/` and the licensing risk checklist below.

---

## UI preview: lf_remote_studio (remote execution studio)

![lf_remote_studio light theme](docs/screenshots/lf_remote_studio_light.png)

![lf_remote_studio dark theme](docs/screenshots/lf_remote_studio_dark.png)

---

## What it solves

Modern software is rarely a single process: a main process usually drives several child processes, tool processes and remote execution endpoints. Running shell commands across them raises recurring questions: which directory does a command run in, how do environment variables persist inside a session, how do long commands time out and get killed, how are background jobs polled, how do we expose a stable tool interface to an LLM agent, and how can the same execution layer be reused across processes and machines.

zShell unifies these under one model:

- **Stateful sessions (`TShellSession`)**: each session keeps its own working directory, environment table, command history and job table, with built-ins `cd`/`chdir`, `pwd`, `set`/`export`, `unset`, `env`, `echo`, `help`, `history`, `jobs` and `kill`.
- **Sync execution and async jobs**: synchronous calls take a millisecond timeout; background jobs return a `job_id` immediately and support status/result polling, stdin writes, stdin close and kill.
- **One service layer, four access paths**: `TShellService` handles request semantics; the same protocol is reachable in-process, over zIPC for same-machine RPC, over ZNetV2 as a remote shell proxy, or over a LingoFuse TCP mesh for remote execution with bidirectional file transfer (client `--send` / `--recv` plus server console `send` / `recv` through a client reverse app).
- **Agent tool facade (`TShellAgentTool`)**: returns a function-calling tool schema as JSON and serialises every tool result as JSON.
- **Native MCP API and Z-AgentHub backend**: `Z.Shell.MCP.pas` implements MCP Streamable HTTP (`POST /mcp`, `GET /health`) and stdio, Bearer / `X-MCP-Token` authentication and six tools (`zshell_ping`, `zshell_exec`, `zshell_put_file`, `zshell_get_file`, `zshell_list_jobs`, `zshell_kill_job`). Start the gateway with `lf_shell_mcp.exe` or card 5 of `lf_remote_studio`; Z-AgentHub registers it under `sources.mcp_servers`, exposes the tools as `mcp__zshell__*`, and schedules remote nodes through the Hub. See [docs/mcp-api.md](docs/mcp-api.md) and [integrations/z-agenthub/README.md](integrations/z-agenthub/README.md).
- **Cross-platform design**: `cmd.exe` on Windows and `/bin/sh` on Unix, written for both Delphi and FPC. Cross-platform testing on 2026-12-26: Windows x64 and Linux x86_64 are run-verified (native, FPC 3.2.2, nine console demos plus 43 self-tests pass); Linux ARM64 is run-verified via cross-compilation and QEMU user-mode emulation (FPC 3.3.1, not physical hardware); macOS x86_64 / arm64 (Apple Silicon) and FreeBSD x64 are compile-and-link verified only (FPC 3.3.1, not executed on real machines). See [docs/cross-platform-testing.md](docs/cross-platform-testing.md) and [PLATFORM_COMPATIBILITY.md](PLATFORM_COMPATIBILITY.md).

---

## Architecture

![zShell remote execution architecture: an agent host sends commands over the LingoFuse TCP mesh to a GPU node and fetches artifacts back](docs/diagrams/architecture.png)

```mermaid
flowchart TD
  App["Caller: CLI / agent / service"] --> Agent["Z.Shell.Agent<br/>JSON tool facade"]
  App --> Service["Z.Shell.Service<br/>session and job routing"]
  App --> Local["Z.Shell.Session<br/>embedded execution"]
  Agent --> Local
  Service --> Local
  Service --> Proto["Z.Shell.Protocol<br/>DFE codec"]
  Proto --> IPC["Z.Shell.IPC"]
  Proto --> Net["Z.Shell.Net"]
  IPC --> ZIPC["zIPC shared-memory queue"]
  Net --> ZNet["ZNetV2 network proxy"]
  Proto --> LF["Z.Shell.LingoFuse"]
  LF --> Mesh["LingoFuse TCP mesh<br/>12 same-named APIs, one callback per op"]
  Local --> Runner["Z.ShellRunner<br/>platform child process and pipes"]
  Runner --> OS["System shell: cmd.exe / /bin/sh"]
```

Transports only move request and response frames: zIPC uses a same-machine shared-memory queue (default queue `zshell`, handler `zshell/request`), ZNetV2 uses TCP (default command `zshell/request`, default port `9840`, optional token authentication on the server), and LingoFuse uses a TCP mesh (default app `ZShell`, default port `9898`, optional password, 12 APIs mapped one-to-one to the 12 operations). All business semantics live in `TShellService` and `TShellSession`, so switching transport does not change calling logic. See `docs/lingofuse-transport.md` for the full remote-GPU flow, Mermaid diagrams, deployment and troubleshooting.

![zShell remote execution flow: seven steps of one real round trip](docs/diagrams/remote-flow.png)

### MCP gateway and Z-AgentHub backend scheduling

![zShell MCP gateway and Z-AgentHub backend scheduling architecture](docs/diagrams/mcp-agenthub.png)

```mermaid
flowchart LR
  C["MCP client / Z-AgentHub backend"] -->|"POST /mcp · JSON-RPC 2.0"| G["zShell MCP gateway<br/>Z.Shell.MCP.pas / lf_shell_mcp / GUI card 5"]
  G -->|"six MCP tools"| T["tools/call"]
  T -->|"LingoFuse TCP + password"| N["Remote zShell node<br/>lf_shell_server"]
  N --> S["System shell / filesystem"]
  N -->|"stdout / exit_code / file bytes"| G
```

Path: MCP client or Z-AgentHub `/mcp` → zShell MCP gateway (demo `127.0.0.1:19911/mcp`, Bearer token) → LingoFuse TCP → remote zShell node runs the command and returns stdout / exit code / file bytes. On the Z-AgentHub side, `sources.mcp_servers` registers `id=zshell`, `transport=http`, `url` and `headers.Authorization`; the Hub normalises the tools to `mcp__zshell__zshell_*` and serves them through its own `/mcp`. `scripts/test-mcp-agenthub.ps1` starts real `lf_shell_server.exe`, `lf_shell_mcp.exe` and Z-AgentHub processes; 26 assertions pass.

![zShell self-contained repository layout: dependencies ship in-tree, every path is relative, clone and build](docs/diagrams/repo-structure.png)

---

## Units

- `Z.Shell.Session.pas`: `TShellSession`, `TShellJob`, `TShellJobThread`, `TShellResult`, `TShellLineCollector`; built-ins, Windows `cmd.exe` wrapper and Unix `/bin/sh` launch, timeout kill, stdin handling, job listing.
- `Z.Shell.Protocol.pas`: `TShellRequest` / `TShellResponse`, operation constants (`ping`, `session_open`, `submit`, `status`, `result`, `kill`, `stdin`, `stdin_close`, `jobs`, `close_session`, `get_file`, `put_file`), `Payload: TBytes` (up to 64 MiB) for binary files, DFE encode/decode, byte packing, JSON escaping, job state mapping.
- `Z.Shell.Service.pas`: `TShellService`, thread-safe multi-session router with DFE and byte entry points; implements `get_file` / `put_file` relative to the session working directory.
- `Z.Shell.IPC.pas`: `TShellIPCServer` / `TShellIPCClient` over zIPC. The zIPC callback thread only enqueues work and never blocks waiting for a job.
- `Z.Shell.Net.pas`: `TShellNetServer` / `TShellNetClient` over ZNetV2, token authentication and asynchronous result polling.
- `Z.Shell.LingoFuse.pas`: `TShellLFServer` / `TShellLFClient` over a LingoFuse TCP mesh; one `cdecl` callback per operation, `result` forced non-blocking (WaitMS=0) so mesh worker threads are never held, `GetFile` / `PutFile` binary channel, same-process mesh reuse via `ShellLFMeshPrepared`. `TShellLFClient.EnableLocalApp` publishes a reverse file app (`ping` / `get_file` / `put_file`) on the same connection, and `TShellLFServer.SendFileToPeer` / `ReceiveFileFromPeer` call it so the server side can push and pull files too.
- `Z.Shell.Agent.pas`: `TShellAgentTool` with `DescribeTools`, `RunCommand`, `StartJob`, `GetJob`, `KillJob`, `SendStdin`, `CloseStdin`, `ChangeDir`, `ListJobs`.
- `Z.Shell.MCP.pas`: `TShellMCPCore` (JSON-RPC 2.0 dispatch for `initialize` / `ping` / `tools/list` / `tools/call` / `resources/list` / `prompts/list` and notifications, six tools), `TShellMCPHttpServer` (`POST /mcp`, `GET /health`, `OPTIONS`, Bearer / `X-MCP-Token` auth with 401 `-32001`), `ShellMCPHttpPost` (lightweight client used by GUI card 5 to call the Hub) and a small JSON tree parser/serializer; pure ASCII, no new external dependency.

---

## Quick start

Requirements: Windows 10/11 x64 for the full run-verified build (Free Pascal 3.2.2 x86_64-win64 in Delphi mode `-Mdelphi`, plus Lazarus `lazbuild` for the LCL GUI `lf_remote_studio`). Linux x86_64 is also run-verified natively with FPC 3.2.2 (nine console demos, `shell_selftest` 43 checks); Linux ARM64 was cross-compiled with FPC 3.3.1 and run under QEMU user-mode emulation (not physical ARM64 hardware); macOS x86_64 / arm64 and FreeBSD x64 are compile-and-link verified only (L2, not run on real machines). Toolchains, reproduction commands and gaps are listed in [docs/cross-platform-testing.md](docs/cross-platform-testing.md). On Linux, `build.ps1` does not apply: build with `fpc` directly as shown in that document, and first build `libz_ipc.so` from the vendored `dep/zIPC` source (`dep/zIPC/BUILD_LINUX.md`) and place it next to the executables.

The repository is self-contained: `dep/lingofuse`, `dep/zNetV2` and `dep/zIPC` ship in-tree, no external Z library source tree is referenced, and the runtime DLLs (`dep/zNetV2/binary/z_ipc_64.dll` and friends) are copied to the output directory by the build script. `build.ps1` discovers FPC 3.2.2 via `-FpcPath`, `LazarusDir`, the standard Lazarus folder on the system drive / under Program Files, then `PATH`.

Build all demos:

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

The script first validates self-containment (required vendored files present, every `-Fu` / `-Fi` search path stays inside the repository, otherwise it stops), then creates one `units_<demo>` directory per demo inside the output directory (default `%TEMP%\zshell_build` on Windows; override with `-OutDir`, for example `-OutDir .\bin`). Isolated unit directories avoid an intermittent FPC internal error `200510011` in `Z.Core.BigList.inc` when compiling several programs in a row. Ten console demos (including `lf_shell_mcp`) build with `fpc.exe`; the LCL GUI demo `lf_remote_studio` builds with Lazarus `lazbuild` (override the path with `-LazbuildPath`). `demos/pmmake.pms` registers all 11 projects. `-Demo` accepts a comma-separated list, also through `powershell -File`. Examples below assume the output directory is `.\bin`.

Check self-containment without compiling:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1
```

The script checks 25 required in-repo files, the `unitpath` in `demos/pmmake.pms`, the search/output paths of all 11 `.lpi` files, every `{$I}` include directive, and scans build inputs and docs for leftover absolute paths; it ends with `RESULT  SELF-CONTAINED: PASS (0 problems)`. See `docs/self-contained-build.md` for details.

Run the self test:

```powershell
& .\bin\shell_selftest.exe
```

Expected last line: `RESULT  pass=43 fail=0` (groups A-E: local sessions 15, service protocol 3, zIPC 8, ZNetV2 7, LingoFuse TCP 10).

Local CLI:

```powershell
.\bin\shell_cli.exe -c "echo hello"
.\bin\shell_cli.exe -f .\my_script.txt
.\bin\shell_cli.exe -t 5000 -c "ping -n 10 127.0.0.1"
.\bin\shell_cli.exe
```

Same-machine zIPC service (terminal A, then terminal B):

```powershell
.\bin\ipc_shell_server.exe --queue zshell_demo --cwd . --run-ms 20000
.\bin\ipc_shell_client.exe --queue zshell_demo --ping
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "echo hello-ipc"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "set IPC_VAR=persisted"
.\bin\ipc_shell_client.exe --queue zshell_demo --session s1 --exec "echo %IPC_VAR%"
```

ZNetV2 remote shell proxy (terminal A, then terminal B):

```powershell
.\bin\net_shell_server.exe --host 127.0.0.1 --port 19941 --token t0ken --cwd . --run-ms 15000
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --ping
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token t0ken --session n1 --exec "echo quiet-net"
.\bin\net_shell_client.exe --host 127.0.0.1 --port 19941 --token wrong --ping
```

The last command prints `[error] unauthorized`. `--interactive` starts an interactive remote shell.

LingoFuse remote execution (agent machine without GPU -> GPU node, then fetch the artifact):

```powershell
# Terminal A (GPU node)
.\bin\lf_shell_server.exe --listen 0.0.0.0:19890 --advert 192.168.1.20:19890 --password lf-pass-1 --cwd .\work --run-ms 60000

# Terminal B (agent machine): run a command on A, then pull the result
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" --recv render_out.png .\render_out.png
```

One LingoFuse TCP connection carries two zShell apps: the server app `ZShell` (12 APIs) and the client reverse app `ZShellPeer` (`ping`, `get_file`, `put_file`). Both ends can send and receive files:

![zShell bidirectional file channel: client --send/--recv and server console send/recv](docs/diagrams/lf-file-exchange.png)

```powershell
# Agent -> GPU (client push), GPU -> Agent (client pull)
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --send input.png [remote_name] --recv out.png [local.png]

# Agent -> GPU and GPU -> Agent driven by the server console:
# keep the client connected with a reverse file endpoint, then on the server stdin:
#   send render_out.png render_from_gpu.png
#   recv agent_input.bin got_from_agent.bin
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --local-app ZShellPeer --local-dir .\agent --hold-ms 60000
```

`--upload` / `--fetch` remain aliases of `--send` / `--recv`. Files are limited to 64 MiB each and are binary safe. `scripts/test-lf-file-exchange.ps1` runs two real processes over loopback and checks all four paths with per-file SHA-256 (13 assertions, `RESULT  lf file exchange: PASS`).

### MCP API and Z-AgentHub backend: remote nodes as standard MCP tools

Terminal A (remote node) and terminal B (MCP gateway):

```powershell
# Terminal A: remote zShell node (GPU execution end)
.\bin\lf_shell_server.exe --listen 127.0.0.1:19898 --advert 127.0.0.1:19898 --password lf-pass-1 --cwd .\work

# Terminal B: zShell MCP gateway (HTTP mode with a Bearer token)
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --session mcp --download-dir .\downloads --http 127.0.0.1:19911 --token mcp-demo-token
```

When ready the gateway prints `[ready] zShell MCP http="http://127.0.0.1:19911/mcp" tools=6 token=True`. MCP clients post `initialize`, `tools/list` and `tools/call` to `http://127.0.0.1:19911/mcp`; `--stdio` runs the gateway as a stdio MCP server instead.

Z-AgentHub backend: follow [integrations/z-agenthub/README.md](integrations/z-agenthub/README.md) and the sample config `integrations/z-agenthub/z_agenthub.zshell.json`. The Hub registers the six tools as `mcp__zshell__zshell_*` and schedules them through its own `/mcp`. End-to-end test:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-mcp-agenthub.ps1 `
  -OutDir .\bin -AgentHubDir ..\Z-AgentHub -PythonExe python
```

The script runs 26 assertions (HTTP auth and protocol, six tools, upload/exec/download SHA-256, stdio, real Z-AgentHub registration and calls through the Hub) and prints `RESULT  zshell mcp + agenthub: PASS`. Protocol details, tool schemas, return JSON and the GUI card 5 click path are in [docs/mcp-api.md](docs/mcp-api.md).

Agent tool demo:

```powershell
.\bin\agent_tool_demo.exe
```

It prints the tool JSON schema and a scripted sequence of tool calls (exec, background job, stdin, kill, job list) with JSON results.

---

## Demos

- `demos/shell_cli`: local CLI and REPL (`-c`, `-f`, `-t`, `-C`, interactive).
- `demos/agent_tool_demo`: simulated agent tool loop with schema and JSON results.
- `demos/ipc_shell_server`: local zIPC shell daemon (`--queue`, `--cwd`, `--run-ms`).
- `demos/ipc_shell_client`: zIPC client (`--queue`, `--session`, `--timeout`, `--exec`, `--interactive`, `--ping`).
- `demos/net_shell_server`: ZNetV2 remote shell server (`--host`, `--port`, `--token`, `--cwd`, `--run-ms`).
- `demos/net_shell_client`: ZNetV2 remote client (`--host`, `--port`, `--token`, `--ping`, `--exec`, `--interactive`).
- `demos/lf_shell_server`: LingoFuse TCP mesh server (GPU-node role; `--app`, `--listen`, `--advert`, `--password`, `--cwd`, `--run-ms`, `--peer-app`, `--peer-wait-ms`; stdin console `send` / `recv` / `peers` / `quit` for bidirectional file exchange).
- `demos/lf_shell_client`: LingoFuse client (agent role; `--app`, `--endpoint`, `--password`, `--session`, `--timeout`, `--ping`, `--cmd`, `--send`, `--recv`, `--upload`, `--fetch`, `--local-app`, `--local-dir`, `--hold-ms`).
- `demos/lf_shell_mcp`: native MCP gateway with Streamable HTTP (`POST /mcp`, `GET /health`, Bearer / `X-MCP-Token`) and stdio, exposing `zshell_ping`, `zshell_exec`, `zshell_put_file`, `zshell_get_file`, `zshell_list_jobs`, `zshell_kill_job` to MCP clients and Z-AgentHub.
- `demos/lf_remote_studio`: LCL GUI "remote execution studio" with five cards (node → connect → remote job → artifact → MCP / Z-AgentHub), light/dark themes, `--smoke` self check and `--auto --shot` screenshots.
- `demos/shell_selftest`: 43 end-to-end checks across local sessions, service protocol, zIPC, ZNetV2 and LingoFuse TCP.

See `demos/README.md` (Chinese) and `demos/README_en.md` for details.

---

## Verification and limits

Cross-platform results (2026-12-26; levels: L1 run-verified, L2 compile-and-link verified, L3 untested; full report in [docs/cross-platform-testing.md](docs/cross-platform-testing.md)):

![zShell cross-platform test matrix: six targets, all nine console demos build](docs/diagrams/cross-platform-matrix.png)

- Linux x86_64 (L1, native FPC 3.2.2): all nine console demos build; `shell_selftest` reports `pass=43 fail=0`; `shell_cli -c "echo cli-works && uname -s"` prints `cli-works` and `Linux`; `agent_tool_demo` exits 0 with 49 lines; cross-process zIPC and ZNetV2 ping / exec / wrong-token rejection pass; LingoFuse over TCP loopback completes ping, remote command writing a file, `--fetch` and `--upload` with identical SHA-256 on both sides, and rejects a wrong password with exit code 1.
- Linux ARM64 (L1, cross-compiled with FPC 3.3.1 and run under QEMU 6.2.0 user-mode emulation, not physical hardware): all nine console demos build; `shell_selftest` reports `pass=43 fail=0`; `shell_cli` and `agent_tool_demo` pass; LingoFuse between two QEMU ARM64 processes completes ping, remote command, fetch and upload with matching SHA-256, and rejects a wrong password.
- macOS x86_64 and macOS arm64 / Apple Silicon (L2, cross-compiled with FPC 3.3.1, macOS SDK 14.2 and clang/LLD 14): all nine console demos compile and link; products are `Mach-O 64-bit x86_64 executable` and `Mach-O 64-bit arm64 executable`, depending only on `libSystem.B.dylib`; not executed on macOS.
- FreeBSD x64 (L2, cross-compiled with FPC 3.3.1, clang/LLD 14 and a FreeBSD sysroot): all nine console demos compile and link to FreeBSD 15.0 ELF 64-bit executables; not executed on FreeBSD.
- Three cross-platform defects were fixed for Linux and macOS cross-compilation: `cd` now strips both single and double quotes (`source/Z.Shell.Session.pas`), the FPC/Linux empty `GetModuleName(0)` now falls back to the executable path when loading `libz_ipc.so` (`dep/zNetV2/source/Z.IPC.API.pas` and its duplicate copy), and SIGPIPE setup uses the portable `signalhandler` type (`dep/zNetV2/source/Z.ShellRunner.pas`). After the fixes the Windows `build.ps1` regression builds all demos and `shell_selftest.exe` still reports `pass=43 fail=0`.

Verified on Windows x64 with FPC 3.2.2 and Lazarus `lazbuild` (2026-12-26 update; 2026-12-21 baseline figures in parentheses):

- `build.ps1` builds all eleven executables from a clean output directory (ten console demos including the new `lf_shell_mcp.exe`, plus the `lazbuild`-built `lf_remote_studio.exe`).
- `shell_selftest.exe` reports `pass=43 fail=0` (33 in the baseline); CrossSocket log noise is zero lines with quiet mode enabled.
- Cross-process zIPC test passes: ping, command execution, environment persistence in the same session, exit code 0.
- Cross-process ZNetV2 test passes: ping, command execution, environment persistence in the same session, wrong token rejected; server stdout only prints the `[ready]` line.
- `agent_tool_demo` exits 0 and prints the schema plus 49 lines of tool interaction.
- LingoFuse cross-process test (two processes over TCP loopback on 127.0.0.1:19891): ping, remote command (renders `render_out.png`, 960x540, 108341 bytes), `get_file` fetch with identical byte count and `put_file` upload all succeed; wrong password fails to connect with `LF_PrepareDone failed`; server stdout shows only `[ready]` and `[stopped]` lines.
- LingoFuse bidirectional file exchange test (2026-12-26): `scripts/test-lf-file-exchange.ps1` starts real `lf_shell_server.exe` and `lf_shell_client.exe` processes and covers 4 paths (client `--send` / `--recv`, server console `send` / `recv` through the `ZShellPeer` reverse app) with per-file SHA-256 equality; 13 assertions pass (`RESULT  lf file exchange: PASS`); `shell_selftest` stays at `pass=43 fail=0`.
- MCP API and Z-AgentHub backend test (2026-12-26): `scripts/test-mcp-agenthub.ps1` starts real `lf_shell_server.exe`, `lf_shell_mcp.exe` and a Z-AgentHub backend; it covers HTTP `/health`, token 401, `initialize` (protocol `2025-06-18`), notification 202, `tools/list` (six tools), invalid JSON `-32700`, `zshell_ping`, `zshell_put_file` + `zshell_exec` + `zshell_get_file` with matching SHA-256, `zshell_list_jobs`, non-zero exit code, unknown-tool `isError`, stdio mode, and Hub `/api/health`, `/api/tools` with six `mcp__zshell__*` tools plus ping / exec / put_file / get_file calls through Hub `/mcp`; 26 assertions pass (`RESULT  zshell mcp + agenthub: PASS`).
- `lf_remote_studio.exe --smoke` reports `RESULT pass=10 fail=0 ok=true`; with a real Z-AgentHub backend online, `--auto --preset=2` starts the card-5 MCP gateway, lists the Hub tools and runs `echo MCP-via-Z-AgentHub` through the Hub; real light and dark client-area screenshots (1240x1020) are in `docs/screenshots/` and were visually checked.
- Self-contained clean-clone check (2026-12-26): an anonymous `git clone --depth 1` of the Gitee repository (666 files) built all 10 demos with `build.ps1` (191 s), `shell_selftest.exe` reported `pass=43 fail=0`, `lf_remote_studio.exe --smoke` reported `pass=10 fail=0 ok=true`, `scripts/verify-selfcontained.ps1` reported `SELF-CONTAINED: PASS (0 problems)`, and an `fpc -vt` compile log only opened files inside the clone plus the FPC install configuration.
- Not yet tested: a real link between two physical machines on a LAN, multi-client concurrency and near-64 MiB transfers.

Limits users must know:

- Physical ARM64 hardware, real macOS machines (Intel and Apple Silicon) and real FreeBSD machines are not tested. The Linux ARM64 pass comes from QEMU user-mode emulation; macOS and FreeBSD are compile-and-link level only (L2). The LCL GUI `lf_remote_studio` is not built or run on Linux/macOS; on Unix, `libz_ipc.so` must be built from `dep/zIPC` (`dep/zIPC/BUILD_LINUX.md`), and no FreeBSD `libz_ipc.so` has been built or tested.
- Delphi (Win32/Win64) is not tested; only FPC 3.2.2 (native Windows x64 and Linux x86_64) and FPC 3.3.1 (cross targets) are verified.
- Neither ZNetV2 nor the LingoFuse mesh is encrypted, and the MCP gateway's plain HTTP transport is not encrypted either. Token / password authentication prevents unauthorised calls but not eavesdropping or man-in-the-middle attacks. The `get_file` / `put_file` channel is relative to the session working directory but is not a sandbox. Never expose the server directly to the public internet or untrusted networks; bind to loopback or a private network, or place it behind TLS/VPN/SSH tunnel.
- The new MCP unit, `lf_shell_mcp` and GUI card 5 are compiled and run-verified on Windows x64 with FPC 3.2.2 / Lazarus only; Linux, ARM64, macOS and FreeBSD have not yet been rebuilt or retested with the new MCP code. The MCP gateway binds loopback by default and the demo tokens are for local demos only.
- Remote execution runs arbitrary commands with the server process's privileges and has no sandbox or command whitelist. Only serve trusted clients.
- zShell carries one runtime lifecycle patch, one config replacement and two cross-platform fixes inside `dep/zNetV2`; see `docs/dependency-patch-znetv2.md`. Re-check them when updating the vendored dependency.

---

## Licensing and legal risk self-assessment (read before use)

This checklist is not legal advice and gives no warranty of clean title. Users bear all risks and compliance obligations of use, modification and redistribution.

- **License model**: `source/` and `demos/` are original works under the MIT License (Copyright (c) 2026 LaoZhang / PassByYou888). The root `LICENSE` states MIT for the whole repository while third-party parts keep their upstream licenses; dependencies are not relabelled as original zShell work.
- **Third-party dependencies**: `dep/zNetV2`, `dep/zIPC` and `dep/lingofuse` are vendored from the upstream Z-family repositories and are MIT licensed (Copyright (c) 2026 LaoZhang), covering source, docs and runtime binaries. The three `dep/lingofuse` Pascal units only had their `{$I}` include path repointed to `..\zNetV2\source\Z.Define.inc`. File-level origin, modifications and notices are listed in `THIRD_PARTY_NOTICES.md`; full license texts are in `LICENSES/`.
- **Bundled binaries**: besides `z_ipc_*`, `dep/zNetV2/binary/` ships third-party native DLLs for jemalloc, tcmalloc, mimalloc and Snappy, with upstream documentation files. They are not original zShell work; verify and keep their upstream license notices (BSD-2-Clause, BSD-3-Clause, MIT and others). For commercial redistribution, prefer the upstream release packages or add the complete license texts.
- **Modification notice**: one runtime patch (`dep/zNetV2/source/Z.FP.Net.CrossSocket.Base.pas`), one configuration replacement (`dep/zNetV2/source/Z.Define.inc`) and the `{$I}` include-path repoint in three `dep/lingofuse` units are zShell modifications. All are noted in the notices file and source comments; all other dependency files match the upstream copies.
- **Security and operations risk**: zShell executes real system commands. Remote mode gives any authenticated client the shell privileges of the server account. Assess network isolation, least-privilege accounts and auditing yourself.
- **No warranty**: software is provided "as is" without any express or implied warranty. Test functionality, performance and security on your target platform yourself.
- **Quick self-check**: redistributing source or binaries? Keep the root `LICENSE`, `THIRD_PARTY_NOTICES.md`, `LICENSES/` and source headers. Closed-source redistribution? MIT allows it if copyright and license notices are kept. Commercially redistributing the bundled third-party DLLs? Add their full upstream license texts first. Not accepting any of these risks? Do not use or redistribute, or replace the components with your own implementation.

---

## Related projects and acknowledgements

zShell depends on and vendors the Z-family upstream projects **zNetV2** (network transport, `Z.ShellRunner` cross-platform child process runner, shared core library) **zIPC** (shared-memory same-machine RPC) and **LingoFuse** (TCP mesh, cross-language calls, C ABI export; `dep/lingofuse`), including the `Z.IPC.API` / `Z.IPC.Helper` Pascal bindings in zNetV2. Thanks to those upstream works. zShell combines them into an embeddable, remotable, agent-ready shell execution layer and documents the FPC interface lifetime pitfall it hit and fixed so others can reuse the solution.

---

## Technology Systems

Classified by source files:

- Cross-Language RPC & Distributed Systems (S07)
- Server stack: Network & I/O Engine (S03), Classic ZNet Networking (S04), C4 Server (S05), Server VM (S06)
- Core Library (S01)
- Object Data & Storage (S02)
- Script Engine & Pascal VM (S08)

---

## Code Statistics

- Code lines (non-empty, non-comment): 650,298
- Physical lines: 817,709
- Code files: 556
- Language breakdown: Pascal 646,665 (99.4%); C/C++ 2,548 (0.4%); ASM 830 (0.1%); Shell/Bat/PS 255 (0.0%)
- Counting rules: code lines are non-empty, non-comment lines; binaries and form/project descriptor files are excluded.

---

## Hypothetical AI Regeneration Cost Estimate

> Note: This repository was not necessarily written entirely by AI; much of the code may be human-written. The figures below are only a hypothetical budget for regenerating the entire codebase with AI from scratch, not actual expenses. Based on December 2026 API list prices (1 USD ≈ 7.1 CNY), assuming daytime work (no DeepSeek off-peak discount) and, based on statistical estimates, an average of 3 or more failed attempts per project; here we conservatively assume 3 failures (1 success + 3 failed retries = 4 attempts in total), with 5x source tokens for input and 2x for output per attempt, excluding caching and Batch discounts.
>
> No project is conjured out of thin air: every project is built through repeated failures, setbacks, and retries, which is the normal way an AI agent develops software. Before agents and the AI era became mainstream, the author also frequently overturned his own designs and architectures; each overturn was a step forward, and each overturn meant starting over from scratch. Traces of this evolution can be seen in projects such as ZServer4D and in the path from ZNet to ZNetV2.

- Source size: about 8,235,150 tokens (estimated at 3.34 characters/token)
- Estimated token consumption: about 164,703,000 input tokens, about 65,881,200 output tokens
- DeepSeek (deepseek-v4-pro daytime): about ¥3,261 ($459)
- Claude (Claude Sonnet 5.5/5.6): about ¥7,016 ($988)
- GPT (GPT-6.2 Sol): about ¥7,016 ($988)

---

## About the author

**Lao Zhang (QQ: 600585)** — independent developer (PassByYou888), maintaining the Z-family open-source projects. Projects and feedback: <https://github.com/PassByYou888>.
