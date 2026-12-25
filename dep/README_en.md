# dep — vendored dependency copies

This directory is not original zShell work. It contains vendored copies of upstream Z-family dependencies so the repository builds offline and reproducibly. See the repository root `THIRD_PARTY_NOTICES.md` for attribution, modifications and residual boundaries, and `LICENSES/` for full license texts.

## zNetV2

- Path: `dep/zNetV2/`
- Upstream: Z-family repository zNetV2 (`PassByYou888/zNetV2`)
- Copyright and license: Copyright (c) 2026 LaoZhang; MIT License (upstream text in `dep/zNetV2/LICENSE`)
- Contents: `source/` Pascal units (including `Z.Core`, `Z.DFE`, `Z.ShellRunner`, `Z.IPC.API`, `Z.IPC.Helper`), `source/sec/`, `binary/` runtime libraries and docs, `docs/`, `README.md`, `README_EN.md`, `llms.txt`.
- zShell modifications:
  - `source/Z.Define.inc` replaced with the mandated replacement version for FPC compatibility.
  - `source/Z.FP.Net.CrossSocket.Base.pas` adds `TZManualLifecycleObject` manual lifecycle base and makes `TAbstractCrossSocket` inherit it, fixing immediate disconnect after handshake on FPC. Details in `docs/dependency-patch-znetv2.md`.
  - All other files match the upstream copy.
- Third-party binaries: jemalloc, tcmalloc, mimalloc and Snappy DLLs in `binary/` belong to their respective upstream projects; see section 4 of `THIRD_PARTY_NOTICES.md`.

## zIPC

- Path: `dep/zIPC/`
- Upstream: Z-family repository zIPC (`PassByYou888/zIPC`)
- Copyright and license: Copyright (c) 2026 LaoZhang; MIT License (upstream text in `dep/zIPC/LICENSE`)
- Contents: `source/` C/C++ sources and build scripts, `readme.md`, `update.md`, `BUILD_LINUX.md`, `llms.txt`.
- zShell modifications: none; identical to the upstream copy.
- Runtime: on Windows the Pascal binding loads `dep/zNetV2/binary/z_ipc_64.dll`; on Linux build it yourself following `dep/zIPC/BUILD_LINUX.md` (not tested in this round).

## Self-containment check

`dep/` is the only third-party dependency source of zShell: `build.ps1`, the `unitpath` in `demos/pmmake.pms` and all ten `demos/*/*.lpi` files reference repository-relative paths only, never an external Z library source directory.

- Run `powershell -ExecutionPolicy Bypass -File .\scripts\verify-selfcontained.ps1` from the repository root: it checks 25 required in-repo files, 7 `unitpath` entries, 90 paths in the ten `.lpi` files and 555 `{$I}` include directives, and scans build inputs and docs for leftover absolute paths. Current result: `RESULT  SELF-CONTAINED: PASS (0 problems)`.
- `build.ps1` enforces the same contract: a missing vendored file stops the build with a "re-clone the full repository" hint, and any search path resolving outside the repository is refused.
- Clean-clone check (2026-12-26): an anonymous Gitee clone (660 files) into a fresh folder built all ten demos with `build.ps1` in 190 s; self test `pass=43 fail=0`; GUI smoke `pass=10 fail=0 ok=true`. See `docs/self-contained-build.md`.

## Boundaries

Dependency copies are provided under their upstream MIT licenses without warranty. Before upgrading any dependency, read the re-check rules in `docs/dependency-patch-znetv2.md` and rerun `shell_selftest.exe` plus the cross-process demos on the target platform.