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

## Boundaries

Dependency copies are provided under their upstream MIT licenses without warranty. Before upgrading any dependency, read the re-check rules in `docs/dependency-patch-znetv2.md` and rerun `shell_selftest.exe` plus the cross-process demos on the target platform.