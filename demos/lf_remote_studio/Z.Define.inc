// Include-path shim for the Lazarus project (lf_remote_studio.lpi).
//
// zShell's Pascal units start with `{$I Z.Define.inc}` and expect the
// compiler include path (-Fi) to contain dep\zNetV2\source (build.ps1 passes
// it explicitly for the console demos). lazbuild only passes
// `-Fi$(ProjOutDir)` (this project folder), so this file forwards the include
// to the vendored copy. Console demos are unaffected and never read this file.
{$I ..\..\dep\zNetV2\source\Z.Define.inc}