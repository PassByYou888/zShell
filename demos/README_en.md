# zShell demos

All seven demos live in `demos/<name>/<name>.lpr` and build with the repository root `build.ps1`. The build copies `z_ipc_64.dll` next to the executables, so they can be run directly from the output directory (examples below assume `bin/`).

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

## shell_selftest

End-to-end self test, no arguments. Prints `PASS` or `FAIL` per item across four groups (A local session 15, B service protocol 3, C zIPC 8, D ZNetV2 7) and ends with `RESULT  pass=33 fail=0`. It temporarily starts local zIPC and ZNetV2 servers on loopback and does not touch external networks. Exits non-zero if any check fails.