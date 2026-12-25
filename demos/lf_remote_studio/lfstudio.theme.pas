unit LFStudio.Theme;

(*
MIT License

Copyright (c) 2026 老张 (PassByYou888)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*)

// Light / dark palette for the zShell LingoFuse Remote Studio demo form.
// Every visible control lives in lfstudio.main.lfm; this unit only assigns
// colors and fonts (same pattern as the Z-Studio 2.10 theme unit, without the
// Windows-only dependency so the form also builds on Linux).

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Graphics, Controls, StdCtrls, ExtCtrls, ComCtrls;

type
  TLFStudioPalette = record
    Light: Boolean;
    Bg, Surface, SurfaceAlt, Header, Border: TColor;
    Text, Muted, Accent, AccentSoft: TColor;
    Success, Warning, Danger: TColor;
    InputBg, GridLine, StatusBg, StatusText: TColor;
  end;

var
  GLFPalette: TLFStudioPalette;

// LCL keeps TColor in $00BBGGRR order; declare the helper locally so the
// unit does not depend on the Windows-only RGB function.
function RGB(r, g, b: Byte): TColor; inline;

procedure SetLFTheme(ALight: Boolean);

implementation

function RGB(r, g, b: Byte): TColor;
begin
  Result := TColor((Cardinal(r)) or (Cardinal(g) shl 8) or (Cardinal(b) shl 16));
end;

procedure SetLFTheme(ALight: Boolean);
begin
  GLFPalette.Light := ALight;
  if ALight then
    begin
      GLFPalette.Bg := RGB(244, 247, 251);
      GLFPalette.Surface := RGB(255, 255, 255);
      GLFPalette.SurfaceAlt := RGB(239, 243, 249);
      GLFPalette.Header := RGB(255, 255, 255);
      GLFPalette.Border := RGB(208, 215, 226);
      GLFPalette.Text := RGB(31, 41, 55);
      GLFPalette.Muted := RGB(86, 101, 122);
      GLFPalette.Accent := RGB(15, 108, 189);
      GLFPalette.AccentSoft := RGB(230, 242, 251);
      GLFPalette.Success := RGB(21, 128, 61);
      GLFPalette.Warning := RGB(180, 83, 9);
      GLFPalette.Danger := RGB(185, 28, 28);
      GLFPalette.InputBg := RGB(255, 255, 255);
      GLFPalette.GridLine := RGB(226, 232, 240);
      GLFPalette.StatusBg := RGB(255, 255, 255);
      GLFPalette.StatusText := RGB(51, 65, 85);
    end
  else
    begin
      GLFPalette.Bg := RGB(17, 24, 39);
      GLFPalette.Surface := RGB(31, 41, 55);
      GLFPalette.SurfaceAlt := RGB(24, 33, 47);
      GLFPalette.Header := RGB(24, 33, 47);
      GLFPalette.Border := RGB(55, 65, 81);
      GLFPalette.Text := RGB(243, 244, 246);
      GLFPalette.Muted := RGB(156, 163, 175);
      GLFPalette.Accent := RGB(56, 189, 248);
      GLFPalette.AccentSoft := RGB(12, 74, 110);
      GLFPalette.Success := RGB(74, 222, 128);
      GLFPalette.Warning := RGB(251, 191, 36);
      GLFPalette.Danger := RGB(248, 113, 113);
      GLFPalette.InputBg := RGB(17, 24, 39);
      GLFPalette.GridLine := RGB(43, 54, 72);
      GLFPalette.StatusBg := RGB(15, 22, 34);
      GLFPalette.StatusText := RGB(203, 213, 225);
    end;
end;

initialization
  SetLFTheme(True);
end.