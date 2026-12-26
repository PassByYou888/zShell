# zShell demos

All eleven demos live in `demos/<name>/` (`.lpr` source plus `.lpi` Lazarus project; the GUI demo also ships an `.lfm` form) and build with the repository root `build.ps1`. Ten console demos build with `fpc.exe`; `lf_remote_studio` is an LCL GUI demo built with Lazarus `lazbuild`. The build copies `z_ipc_64.dll` next to the executables, so they can be run directly from the output directory (examples below assume `bin/`).

## shell_cli

Local command runner and REPL; no zIPC or network needed.

- `-c <command>`: run one command and print the result.
- `-f <file>`: run a script file line by line in one shared session.
- `-t <ms>`: execution timeout in milliseconds.
- `-C <dir>`: starting directory for the session.
- No arguments: interactive REPL with built-ins (`cd`, `set`, `export`, `env`, `help`, `history`, `jobs`, `kill`); `exit` or `quit` leaves.

## agent_tool_demo

Simulated AI-agent tool loop. Prints the `TShellAgentTool.DescribeTools` JSON schema, then runs a scripted sequence of tool calls (sync exec, background job start, status polling, stdin write, stdin close, job kill, job list), printing `TOOL name {args}` and `RESULT {json}` for each. Exits 0 with 49 lines in the verified run.

## ipc_shell_server

Same-machine zIPC shell daemon.

- `--queue <name>`: zIPC queue name (default `zshell`).
- `--cwd <dir>`: default session starting directory.
- `--run-ms <ms>`: run duration before automatic exit; 0 runs until interrupted.

Prints one ready line containing queue name, handler name `zshell/request`, PID and cwd.

## ipc_shell_client

zIPC client.

- `--queue <name>`: target queue (default `zshell`).
- `--session <id>`: session id; reuse it across calls to share cwd and environment.
- `--timeout <ms>`: per-command timeout.
- `--ping`: connectivity probe, prints `pong`.
- `--exec <command>`: run one command and print job id, exit code, stdout and stderr.
- `--interactive`: interactive commands in the same session.

## net_shell_server

ZNetV2 remote shell proxy server.

- `--host <addr>`: listen address (default `127.0.0.1`).
- `--port <port>`: listen port (default `9840`).
- `--token <secret>`: required auth token; mismatched requests get `unauthorized`.
- `--cwd <dir>`: default session starting directory.
- `--run-ms <ms>`: run duration before automatic exit; 0 runs until interrupted.

Prints a single `[ready]` line. Warning: the server executes arbitrary commands with its own account privileges and the transport is not encrypted; bind to loopback or a trusted private network only (see `docs/security.md`).

## net_shell_client

ZNetV2 remote shell client.

- `--host`, `--port`: server address and port.
- `--token <secret>`: auth token; a wrong token prints `[error] unauthorized`.
- `--session <id>`: session id sharing cwd and environment across calls.
- `--timeout <ms>`: command timeout.
- `--ping`: connectivity and auth probe, prints `pong` on success.
- `--exec <command>`: run one command.
- `--interactive`: interactive remote shell.

## lf_shell_server

zShell remote execution node on a LingoFuse TCP mesh; typical role is the GPU machine that runs no agent. Registers 12 zShell operations as same-named APIs (`ping`, `session_open`, `submit`, `status`, `result`, `kill`, `stdin`, `stdin_close`, `jobs`, `close_session`, `get_file`, `put_file`) and prints a `[ready] zShell LingoFuse server app="ZShell" ...` line (plus `[stopped] lf_calls=... requests=... sessions=...` on exit).

- `--app <name>`: LingoFuse app name, default `ZShell`.
- `--listen <addr:port>`: TCP listen address, default `0.0.0.0:9898`.
- `--advert <addr:port>`: advertised address for the mesh; set it to the address other machines can reach (defaults to `127.0.0.1:port` derived from listen).
- `--password <secret>`: mesh access password; clients must present the same value.
- `--cwd <dir>`: default session working directory; remote commands, relative `get_file` paths and console relative paths resolve against it.
- `--peer-app <name>`: reverse file app published by the client, default `ZShellPeer`.
- `--peer-wait-ms <ms>`: milliseconds to wait for the client reverse app, default 5000.
- `--run-ms <ms>`: auto stop after N milliseconds; 0 means run forever.

After `[ready]` and `[console] peer-app="ZShellPeer" wait-ms=5000` the server reads console commands from stdin (one per line):

- `send <local> [remote]`: push a local file to the client reverse app (`remote` defaults to the local file name).
- `recv <remote> [local]`: pull a file from the client into the local working directory (`local` defaults to the remote file name).
- `peers`: show whether the client reverse app is visible on the mesh.
- `help`, `quit` / `exit`.

Example: `send gpu_result.bin agent_received.bin`, `recv agent_input.bin agent_pulled.bin`.

Security: same as `net_shell_server` — a valid connection equals shell access under the server account; once the client enables its reverse app, mesh members can also read/write files under its `--local-dir`, and the mesh is not encrypted. Use a trusted LAN, VPN or SSH tunnel only.

## lf_shell_client

LingoFuse zShell client; typical role is the agent machine without a GPU. Actions run in the order they appear on the command line; the exit code is 0 only if all succeed. With no action it runs `--ping` once.

- `--app <name>`, `--endpoint <host:port>`, `--password <secret>`, `--session <id>` (default `default`), `--timeout <ms>` (default 15000).
- `--ping`: calls `ping` and prints `[ping] zShell service "..." ...`.
- `--cmd <command>`: submits and polls `result`, prints stdout/stderr and `[cmd] state=done exit=0 duration=...ms`.
- `--send <local> [remote]`: `put_file` (up to 64 MiB, binary safe), `remote` defaults to the local file name, prints `[send] local -> remote (N bytes)`; the old alias `--upload <local> <remote>` still works.
- `--recv <remote> [local]`: `get_file` (up to 64 MiB, binary safe), `local` defaults to the remote file name, prints `[recv] remote -> local (N bytes)`; the old alias `--fetch <remote> <local>` still works.
- `--local-app <name>`: publish the client reverse file app before connecting (default name `ZShellPeer`) so the server console can `send` / `recv`; prints `[local-app] name="..." active=True dir="..."`.
- `--local-dir <dir>`: directory for the reverse app (created when missing, defaults to the current directory); relative paths used by the server resolve here.
- `--hold-ms <ms>`: keep the connection alive and serve reverse calls for N milliseconds after all actions, then print `[hold] done local_calls=N`; required when the server console pushes/pulls files.

Example:

```powershell
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --ping --cmd "powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png" --recv render_out.png .\render_out.png
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --send .\job.json job.json
.\bin\lf_shell_client.exe --endpoint 192.168.1.20:19890 --password lf-pass-1 --local-app ZShellPeer --local-dir .\agent --hold-ms 7000 --recv render_out.png
```

End-to-end file exchange test: `scripts/test-lf-file-exchange.ps1 -OutDir <output-dir>` starts the real server and client binaries, covers all four paths (client `--send` / `--recv`, server console `send` / `recv`) with random binary files and SHA-256 comparison (13 assertions), and prints `RESULT  lf file exchange: PASS`.

## lf_shell_mcp

Native MCP (Model Context Protocol) gateway over LingoFuse. It exposes a remote zShell node as six MCP tools and supports both Streamable HTTP (`POST /mcp`, `GET /health`) and stdio. Any MCP client can call it directly; Z-AgentHub can register it under `sources.mcp_servers` and re-expose the tools as `mcp__zshell__*`.

```powershell
# HTTP mode (for Z-AgentHub or remote MCP clients)
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --session mcp --download-dir .\downloads --http 127.0.0.1:19911 --token mcp-demo-token
# stdio mode (stdout carries JSON-RPC lines only; diagnostics go to stderr)
.\bin\lf_shell_mcp.exe --endpoint 127.0.0.1:19898 --password lf-pass-1 --stdio
```

Options: `--endpoint` (default `127.0.0.1:9898`), `--password`, `--app` (`ZShell`), `--session` (`mcp`), `--cwd` (remote default session cwd), `--download-dir` (default `zshell_get_file` target directory), `--server-name` (`zshell-mcp`), `--transport stdio|http`, `--stdio`, `--http <host:port>` / `--http-listen <host:port>` (default `127.0.0.1:19891`), `--http-path` (`/mcp`), `--token` (Bearer or `X-MCP-Token`), `--run-ms`.

Tools: `zshell_ping`, `zshell_exec`, `zshell_put_file`, `zshell_get_file`, `zshell_list_jobs`, `zshell_kill_job`. Protocol, tool schemas, return JSON and the Z-AgentHub integration (`integrations/z-agenthub/`) are documented in `docs/mcp-api.md`. The end-to-end test `scripts/test-mcp-agenthub.ps1` starts `lf_shell_server.exe`, `lf_shell_mcp.exe` and a real Z-AgentHub backend (26 assertions; prints `RESULT  zshell mcp + agenthub: PASS`).

## lf_remote_studio

LCL GUI demo "zShell remote execution studio - LingoFuse TCP + MCP": one window, five cards — (1) local node (start/stop a built-in `TShellLFServer`, simulating the GPU endpoint, default listen `0.0.0.0:19898`), (2) remote connection (endpoint, app, password, Ping), (3) remote job (preset commands or custom command, Run, output memo), (4) artifact transfer (Fetch and preview, `get_file` into a `TImage`), (5) MCP API / Z-AgentHub backend call (embedded `TShellMCPHttpServer` gateway on default port `19911`, token `mcp-demo-token`; list Hub-registered MCP tools and execute a command through Z-AgentHub). Light/dark themes are switchable and remembered; the "render demo PNG" preset runs `make_demo_png.ps1`, which draws a 960x540 diagram PNG with System.Drawing (vector drawing, not AI-generated) as a stand-in for a real GPU output.

- `--auto --preset=N`: start local node, connect, run preset N (default 2), fetch and preview; then start the embedded MCP gateway and wait for Z-AgentHub `/api/health`, calling `mcp__zshell__zshell_ping` and `mcp__zshell__zshell_exec` through the Hub.
- `--mcp-port=<port>`, `--mcp-token=<token>`, `--hub-url=<url>`, `--hub-token=<token>`, `--hub-cmd=<command>`, `--hub-wait-ms=<ms>`: MCP gateway and Z-AgentHub call parameters (defaults `19911`, `mcp-demo-token`, `http://127.0.0.1:19251/mcp`, `zah-demo-token`, `echo MCP-via-Z-AgentHub`, `25000`).
- `--shot=<png>`: save a pure client-area screenshot and exit; `--theme=light|dark`; `--session=<name>`.
- `--smoke [--log=<path>]`: 10 built-in checks (service start, connect, ping, session_open, submit + async result, put_file, get_file exact bytes, missing-file error, remote render script, preview decode).

See `docs/UI_DESIGN.md`, `docs/lingofuse-transport.md`, `docs/mcp-api.md` and `integrations/z-agenthub/README.md`; screenshots in `docs/screenshots/` (1240x1020).

## shell_selftest

End-to-end self test, no arguments. Prints PASS or FAIL per item across five groups (A local session 15, B service protocol 3, C zIPC 8, D ZNetV2 7, E LingoFuse TCP 10) and ends with `RESULT  pass=43 fail=0`. It temporarily starts local zIPC, ZNetV2 and LingoFuse servers on loopback and does not touch external networks. Exits non-zero if any check fails. Bidirectional file exchange (the client reverse app `ZShellPeer`) is covered separately by the two-process script `scripts/test-lf-file-exchange.ps1`.