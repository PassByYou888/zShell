unit LFStudio.Main;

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

// zShell LingoFuse Remote Studio - single form demo.
// The interface is described in lfstudio.main.lfm (standard LCL controls);
// this unit only wires events, state and the LingoFuse transport.
//
// CLI switches (used by --smoke / screenshot automation):
//   --smoke            run the built-in self test, write --log=<path>, exit
//   --log=<path>       smoke log path (default: next to the exe)
//   --auto             start the local node, connect, run --preset=N, preview
//   --preset=N         preset index for --auto (default 2 = remote render PNG)
//   --shot=<path>      save a client-area PNG (after --auto when given)
//   --theme=light|dark initial theme override (not persisted to the ini file)

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, IniFiles, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls,
  {$IFDEF MSWINDOWS}Windows,{$ENDIF}
  Z.Core, Z.Status, Z.Shell.Protocol, Z.Shell.Session,
  Z.Shell.Service, Z.Shell.LingoFuse, LFStudio.Theme;

type
  TFormLFStudio = class(TForm)
    PnlHeader: TPanel;
    LblBrand: TLabel;
    LblSubtitle: TLabel;
    LblFlow: TLabel;
    BtnTheme: TButton;
    PnlServer: TPanel;
    LblServerTitle: TLabel;
    LblServerHint: TLabel;
    LblListenCaption: TLabel;
    EdtListen: TEdit;
    LblServerAppCaption: TLabel;
    EdtApp: TEdit;
    LblServerPwdCaption: TLabel;
    EdtServerPassword: TEdit;
    BtnStartServer: TButton;
    BtnStopServer: TButton;
    LblServerState: TLabel;
    PnlClient: TPanel;
    LblClientTitle: TLabel;
    LblClientHint: TLabel;
    LblEndpointCaption: TLabel;
    EdtEndpoint: TEdit;
    LblClientAppCaption: TLabel;
    EdtClientApp: TEdit;
    LblClientPwdCaption: TLabel;
    EdtClientPassword: TEdit;
    BtnConnect: TButton;
    BtnDisconnect: TButton;
    BtnPing: TButton;
    LblClientState: TLabel;
    LblChain: TLabel;
    PnlJob: TPanel;
    LblJobTitle: TLabel;
    LblPresetCaption: TLabel;
    CmbPreset: TComboBox;
    LblCmdCaption: TLabel;
    EdtCmd: TEdit;
    BtnRun: TButton;
    BtnClear: TButton;
    LblJobState: TLabel;
    MemoOutput: TMemo;
    PnlArtifact: TPanel;
    LblArtifactTitle: TLabel;
    LblArtifactHint: TLabel;
    LblRemoteFileCaption: TLabel;
    EdtRemoteFile: TEdit;
    BtnFetch: TButton;
    ImgPreview: TImage;
    LblArtifactInfo: TLabel;
    PnlStatus: TPanel;
    LblStatus: TLabel;
    TimerSmoke: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure BtnThemeClick(Sender: TObject);
    procedure BtnStartServerClick(Sender: TObject);
    procedure BtnStopServerClick(Sender: TObject);
    procedure BtnConnectClick(Sender: TObject);
    procedure BtnDisconnectClick(Sender: TObject);
    procedure BtnPingClick(Sender: TObject);
    procedure CmbPresetChange(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnClearClick(Sender: TObject);
    procedure BtnFetchClick(Sender: TObject);
    procedure TimerSmokeTimer(Sender: TObject);
  private
    FService: TShellService;
    FLFServer: TShellLFServer;
    FLFClient: TShellLFClient;
    FSessionID: string;
    FSessionOpened: Boolean;
    FLight: Boolean;
    FSmokeMode: Boolean;
    FSmokeLog: string;
    FAutoMode: Boolean;
    FAutoPreset: Integer;
    FShotPath: string;
    FAutoStep: Integer;
    FPreviewExt: string;

    procedure SetStatus(const S: string);
    procedure ApplyTheme;
    procedure FillPresets;
    procedure RecreateClient;
    procedure DisconnectClient;
    function EnsureServer: Boolean;
    function EnsureConnected: Boolean;
    function EnsureSession: Boolean;
    function RunRemoteCommand(const ACmd: string; TimeoutMS: Integer;
      out Resp: TShellResponse): Boolean;
    procedure ShowResponse(const ACmd: string; const Resp: TShellResponse;
      Ok: Boolean);
    function FetchAndPreview(const RemotePath: string; out Info: string): Boolean;
    procedure UpdateServerUI;
    procedure UpdateClientUI;
    procedure DoPing;
    procedure DoRunCommand;
    procedure DoAutoRun;
    procedure RunSmoke;
    procedure CaptureClient(const APath: string);
    function LoadThemeSetting(out Light: Boolean): Boolean;
    procedure SaveThemeSetting(ALight: Boolean);
  public
  end;

var
  FormLFStudio: TFormLFStudio;

implementation

{$R *.lfm}

const
  CIniFile = 'lf_remote_studio.ini';

// Optional diagnostic trace: set ZSHELL_STUDIO_TRACE=1 to append step markers
// to lf_remote_studio_trace.log next to the executable.
procedure TraceMsg(const S: string);
var
  F: TextFile;
  Fn: string;
begin
  if SysUtils.GetEnvironmentVariable('ZSHELL_STUDIO_TRACE') = '' then
    Exit;
  try
    Fn := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0))) + 'lf_remote_studio_trace.log';
    if FileExists(Fn) then
      Append(F)
    else
      Rewrite(F);
    try
      WriteLn(F, FormatDateTime('hh:nn:ss.zzz', Now), ' ', S);
      Flush(F);
    finally
      CloseFile(F);
    end;
  except
  end;
end;

function IfThenStr(ACond: Boolean; const ATrue, AFalse: string): string;
begin
  if ACond then
    Result := ATrue
  else
    Result := AFalse;
end;

procedure Tone(ALabel: TLabel; AColor: TColor);
begin
  if ALabel <> nil then
    ALabel.Font.Color := AColor;
end;

procedure StyleInput(AEdit: TEdit);
begin
  if AEdit = nil then
    Exit;
  AEdit.Color := GLFPalette.InputBg;
  AEdit.Font.Color := GLFPalette.Text;
end;

{ TFormLFStudio }

procedure TFormLFStudio.FormCreate(Sender: TObject);
var
  I: Integer;
  Arg, ArgTheme: string;
  ThemeSet: Boolean;
begin
  TraceMsg('FormCreate enter');
  FSessionID := 'studio';
  FSessionOpened := False;
  FService := TShellService.Create('lf-remote-studio');
  FLFServer := nil;
  FLFClient := nil;
  FAutoPreset := 2;
  FAutoStep := 0;
  FPreviewExt := '.png';
  FSmokeMode := False;
  FAutoMode := False;
  FShotPath := '';
  FSmokeLog := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0))) + 'lf_remote_studio_smoke.log';
  FLight := True;
  ArgTheme := '';
  ThemeSet := False;

  for I := 1 to ParamCount do
    begin
      Arg := ParamStr(I);
      if SameText(Arg, '--smoke') then
        FSmokeMode := True
      else if SameText(Arg, '--auto') then
        FAutoMode := True
      else if Pos('--log=', Arg) = 1 then
        FSmokeLog := Copy(Arg, 7, MaxInt)
      else if Pos('--shot=', Arg) = 1 then
        FShotPath := Copy(Arg, 8, MaxInt)
      else if Pos('--preset=', Arg) = 1 then
        FAutoPreset := StrToIntDef(Copy(Arg, 10, MaxInt), 2)
      else if Pos('--theme=', Arg) = 1 then
        begin
          ArgTheme := LowerCase(Copy(Arg, 9, MaxInt));
          ThemeSet := True;
        end
      else if Pos('--session=', Arg) = 1 then
        FSessionID := Copy(Arg, 11, MaxInt);
    end;

  if ThemeSet then
    FLight := ArgTheme <> 'dark'
  else if LoadThemeSetting(FLight) then
    // loaded from ini
  else
    FLight := True;

  FillPresets;
  CmbPreset.ItemIndex := 0;
  CmbPresetChange(nil);
  ApplyTheme;
  UpdateServerUI;
  UpdateClientUI;
  SetStatus('就绪 · 先启动本机节点（或连接远程节点），再远程执行命令并取回产物');
  TraceMsg('FormCreate done');
end;

procedure TFormLFStudio.FormDestroy(Sender: TObject);
begin
  TimerSmoke.Enabled := False;
  if FLFClient <> nil then
    begin
      try
        FLFClient.Disconnect;
      except
      end;
      FreeAndNil(FLFClient);
    end;
  if FLFServer <> nil then
    begin
      try
        FLFServer.Stop;
      except
      end;
      FreeAndNil(FLFServer);
    end;
  FreeAndNil(FService);
end;

procedure TFormLFStudio.FormShow(Sender: TObject);
begin
  TraceMsg(Format('FormShow smoke=%s auto=%s shot=%s', [BoolToStr(FSmokeMode, True), BoolToStr(FAutoMode, True), FShotPath]));
  if FSmokeMode or FAutoMode or (FShotPath <> '') then
    begin
      FAutoStep := 0;
      TimerSmoke.Interval := 250;
      TimerSmoke.Enabled := True;
    end;
end;

procedure TFormLFStudio.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := True;
end;

function TFormLFStudio.LoadThemeSetting(out Light: Boolean): Boolean;
var
  Ini: TIniFile;
  V: string;
begin
  Result := False;
  Light := True;
  Ini := TIniFile.Create(IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0))) + CIniFile);
  try
    V := LowerCase(Trim(Ini.ReadString('ui', 'theme', '')));
    if V = 'dark' then
      begin
        Light := False;
        Result := True;
      end
    else if V = 'light' then
      begin
        Light := True;
        Result := True;
      end;
  finally
    Ini.Free;
  end;
end;

procedure TFormLFStudio.SaveThemeSetting(ALight: Boolean);
var
  Ini: TIniFile;
begin
  try
    Ini := TIniFile.Create(IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0))) + CIniFile);
    try
      Ini.WriteString('ui', 'theme', IfThenStr(ALight, 'light', 'dark'));
    finally
      Ini.Free;
    end;
  except
  end;
end;

procedure TFormLFStudio.SetStatus(const S: string);
begin
  if LblStatus <> nil then
    LblStatus.Caption := S;
end;

procedure TFormLFStudio.ApplyTheme;
begin
  SetLFTheme(FLight);
  Color := GLFPalette.Bg;
  PnlHeader.Color := GLFPalette.Header;
  PnlServer.Color := GLFPalette.Surface;
  PnlClient.Color := GLFPalette.Surface;
  PnlJob.Color := GLFPalette.Surface;
  PnlArtifact.Color := GLFPalette.Surface;

  Tone(LblBrand, GLFPalette.Accent);
  Tone(LblSubtitle, GLFPalette.Muted);
  Tone(LblFlow, GLFPalette.Accent);
  Tone(LblServerTitle, GLFPalette.Text);
  Tone(LblClientTitle, GLFPalette.Text);
  Tone(LblJobTitle, GLFPalette.Text);
  Tone(LblArtifactTitle, GLFPalette.Text);
  Tone(LblServerHint, GLFPalette.Muted);
  Tone(LblClientHint, GLFPalette.Muted);
  Tone(LblArtifactHint, GLFPalette.Muted);
  Tone(LblListenCaption, GLFPalette.Muted);
  Tone(LblServerAppCaption, GLFPalette.Muted);
  Tone(LblServerPwdCaption, GLFPalette.Muted);
  Tone(LblEndpointCaption, GLFPalette.Muted);
  Tone(LblClientAppCaption, GLFPalette.Muted);
  Tone(LblClientPwdCaption, GLFPalette.Muted);
  Tone(LblPresetCaption, GLFPalette.Muted);
  Tone(LblCmdCaption, GLFPalette.Muted);
  Tone(LblRemoteFileCaption, GLFPalette.Muted);
  Tone(LblChain, GLFPalette.Accent);
  Tone(LblArtifactInfo, GLFPalette.Muted);
  Tone(LblJobState, GLFPalette.Muted);
  if FLFServer <> nil then
    Tone(LblServerState, GLFPalette.Success)
  else
    Tone(LblServerState, GLFPalette.Muted);
  if (FLFClient <> nil) and FLFClient.Connected then
    Tone(LblClientState, GLFPalette.Success)
  else
    Tone(LblClientState, GLFPalette.Muted);

  StyleInput(EdtListen);
  StyleInput(EdtApp);
  StyleInput(EdtServerPassword);
  StyleInput(EdtEndpoint);
  StyleInput(EdtClientApp);
  StyleInput(EdtClientPassword);
  StyleInput(EdtCmd);
  StyleInput(EdtRemoteFile);

  CmbPreset.Color := GLFPalette.InputBg;
  CmbPreset.Font.Color := GLFPalette.Text;
  MemoOutput.Color := GLFPalette.InputBg;
  MemoOutput.Font.Color := GLFPalette.Text;
  ImgPreview.Transparent := True;
  PnlStatus.Color := GLFPalette.SurfaceAlt;
  Tone(LblStatus, GLFPalette.StatusText);

  BtnTheme.Caption := IfThenStr(FLight, '深色主题', '浅色主题');
end;

procedure TFormLFStudio.BtnThemeClick(Sender: TObject);
begin
  FLight := not FLight;
  ApplyTheme;
  SaveThemeSetting(FLight);
end;

procedure TFormLFStudio.FillPresets;
begin
  CmbPreset.Items.Clear;
  CmbPreset.Items.Add('echo remote-ok  ·  连通性冒烟');
  CmbPreset.Items.Add('hostname  ·  查看远程主机名');
  CmbPreset.Items.Add('生成演示图 render_out.png  ·  模拟 GPU 节点出图');
  {$IFDEF MSWINDOWS}
  CmbPreset.Items.Add('ver  ·  查看远程系统版本');
  {$ELSE}
  CmbPreset.Items.Add('uname -a  ·  查看远程系统版本');
  {$ENDIF}
end;

procedure TFormLFStudio.CmbPresetChange(Sender: TObject);
begin
  case CmbPreset.ItemIndex of
    0: EdtCmd.Text := 'echo remote-ok';
    1: EdtCmd.Text := 'hostname';
    2:
      begin
        {$IFDEF MSWINDOWS}
        EdtCmd.Text := 'powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out render_out.png';
        {$ELSE}
        EdtCmd.Text := 'echo render-not-bundled-on-this-os';
        {$ENDIF}
        EdtRemoteFile.Text := 'render_out.png';
      end;
    3:
      begin
        {$IFDEF MSWINDOWS}
        EdtCmd.Text := 'ver';
        {$ELSE}
        EdtCmd.Text := 'uname -a';
        {$ENDIF}
      end;
  else
    EdtCmd.Text := 'echo remote-ok';
  end;
end;

function TFormLFStudio.EnsureServer: Boolean;
begin
  if FLFServer = nil then
    FLFServer := TShellLFServer.Create(FService, Trim(EdtApp.Text));
  if FLFServer.Started then
    Exit(True);
  TraceMsg('EnsureServer start ' + Trim(EdtListen.Text));
  Result := FLFServer.Start(Trim(EdtListen.Text), '', EdtServerPassword.Text);
  TraceMsg('EnsureServer result=' + BoolToStr(Result, True) + ' err=' + FLFServer.LastError);
end;

procedure TFormLFStudio.UpdateServerUI;
var
  Running: Boolean;
begin
  Running := (FLFServer <> nil) and FLFServer.Started;
  BtnStartServer.Enabled := not Running;
  BtnStopServer.Enabled := Running;
  EdtListen.Enabled := not Running;
  EdtApp.Enabled := not Running;
  EdtServerPassword.Enabled := not Running;
  if Running then
    begin
      LblServerState.Caption := Format('状态：运行中 · app=%s · %s',
        [FLFServer.AppName, FLFServer.ListenAddr]);
      Tone(LblServerState, GLFPalette.Success);
    end
  else
    begin
      if (FLFServer <> nil) and (FLFServer.LastError <> '') then
        LblServerState.Caption := '状态：启动失败 — ' + FLFServer.LastError
      else
        LblServerState.Caption := '状态：未启动';
      Tone(LblServerState, GLFPalette.Muted);
    end;
end;

procedure TFormLFStudio.BtnStartServerClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    EnsureServer;
  finally
    Screen.Cursor := crDefault;
  end;
  UpdateServerUI;
  if (FLFServer <> nil) and FLFServer.Started then
    SetStatus(Format('本机节点已启动：app=%s · 监听 %s · 可被其他机器通过 LingoFuse TCP 调用',
      [FLFServer.AppName, FLFServer.ListenAddr]))
  else
    SetStatus('本机节点启动失败：' + FLFServer.LastError);
end;

procedure TFormLFStudio.BtnStopServerClick(Sender: TObject);
begin
  DisconnectClient;
  if FLFServer <> nil then
    FLFServer.Stop;
  UpdateServerUI;
  UpdateClientUI;
  SetStatus('本机节点已停止');
end;

procedure TFormLFStudio.RecreateClient;
begin
  if FLFClient <> nil then
    begin
      try
        FLFClient.Disconnect;
      except
      end;
      FreeAndNil(FLFClient);
    end;
  FSessionOpened := False;
  FLFClient := TShellLFClient.Create(Trim(EdtClientApp.Text), Trim(EdtEndpoint.Text));
end;

procedure TFormLFStudio.DisconnectClient;
begin
  if FLFClient <> nil then
    begin
      try
        FLFClient.Disconnect;
      except
      end;
    end;
  FSessionOpened := False;
end;

function TFormLFStudio.EnsureConnected: Boolean;
begin
  Result := (FLFClient <> nil) and FLFClient.Connected;
  if Result then
    Exit;
  if FLFClient = nil then
    RecreateClient;
  Screen.Cursor := crHourGlass;
  try
    TraceMsg('EnsureConnected dial ' + Trim(EdtEndpoint.Text));
  Result := FLFClient.Connect(Trim(EdtEndpoint.Text), EdtClientPassword.Text, 10000);
  TraceMsg('EnsureConnected result=' + BoolToStr(Result, True) + ' err=' + FLFClient.LastError);
  finally
    Screen.Cursor := crDefault;
  end;
  if Result then
    begin
      FSessionOpened := False;
      Tone(LblClientState, GLFPalette.Success);
      LblClientState.Caption := Format('状态：已连接 · 端点 %s · 应用 %s · 可以远程执行命令了',
        [FLFClient.Endpoint, FLFClient.AppName]);
    end
  else
    begin
      Tone(LblClientState, GLFPalette.Danger);
      LblClientState.Caption := '状态：连接失败 — ' + FLFClient.LastError;
      LblClientState.Font.Color := GLFPalette.Danger;
    end;
end;

procedure TFormLFStudio.UpdateClientUI;
var
  Connected: Boolean;
begin
  Connected := (FLFClient <> nil) and FLFClient.Connected;
  BtnConnect.Enabled := not Connected;
  BtnDisconnect.Enabled := Connected;
  BtnPing.Enabled := Connected;
  BtnRun.Enabled := True;
  BtnFetch.Enabled := True;
  EdtEndpoint.Enabled := not Connected;
  EdtClientApp.Enabled := not Connected;
  EdtClientPassword.Enabled := not Connected;
  if not Connected then
    begin
      if (FLFClient <> nil) and (FLFClient.LastError <> '') then
        LblClientState.Caption := '状态：连接失败 — ' + FLFClient.LastError
      else
        LblClientState.Caption := '状态：未连接 — 可先点左侧「启动本机节点」在本机模拟 GPU 端，或直接连接局域网内运行 lf_shell_server 的机器';
      Tone(LblClientState, GLFPalette.Muted);
    end;
end;

procedure TFormLFStudio.BtnConnectClick(Sender: TObject);
begin
  RecreateClient;
  if EnsureConnected then
    begin
      SetStatus(Format('已连接 LingoFuse 端点 %s · 应用 %s · 网格调用 %d 次',
        [FLFClient.Endpoint, FLFClient.AppName, FLFClient.CallCount]));
    end;
  UpdateClientUI;
end;

procedure TFormLFStudio.BtnDisconnectClick(Sender: TObject);
begin
  DisconnectClient;
  UpdateClientUI;
  SetStatus('已断开远程连接');
end;

procedure TFormLFStudio.DoPing;
var
  Info: string;
  Ok: Boolean;
begin
  if not EnsureConnected then
    Exit;
  Screen.Cursor := crHourGlass;
  try
    Ok := FLFClient.Ping(Info);
  finally
    Screen.Cursor := crDefault;
  end;
  UpdateClientUI;
  if Ok then
    begin
      Tone(LblClientState, GLFPalette.Success);
      LblClientState.Caption := '状态：Ping 成功 — ' + Info;
      SetStatus('Ping 成功：' + Info);
    end
  else
    begin
      Tone(LblClientState, GLFPalette.Danger);
      LblClientState.Caption := '状态：Ping 失败 — ' + Info;
      SetStatus('Ping 失败：' + Info);
    end;
end;

procedure TFormLFStudio.BtnPingClick(Sender: TObject);
begin
  DoPing;
end;

function TFormLFStudio.EnsureSession: Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  if FSessionOpened then
    Exit(True);
  if not EnsureConnected then
    Exit(False);
  Req := NewShellRequest(C_ZSHELL_OP_SESSION_OPEN);
  Req.SessionID := FSessionID;
  Req.Cwd := ExtractFileDir(ParamStr(0));
  Resp := FLFClient.Call(Req, 15000);
  Result := Resp.Ok;
  FSessionOpened := Result;
  if not Result then
    SetStatus('打开远程会话失败：' + Resp.Error);
end;

function TFormLFStudio.RunRemoteCommand(const ACmd: string; TimeoutMS: Integer;
  out Resp: TShellResponse): Boolean;
var
  Req: TShellRequest;
  JobID: string;
  Deadline: TTimeTick;
begin
  Result := False;
  Resp := NewShellResponse;
  if not EnsureConnected then
    begin
      Resp.Error := 'lf client not connected';
      Exit;
    end;
  if not EnsureSession then
    begin
      Resp.Error := 'session_open failed';
      Exit;
    end;

  Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
  Req.SessionID := FSessionID;
  Req.Cmd := ACmd;
  Req.TimeoutMS := TimeoutMS;
  Resp := FLFClient.Call(Req, TimeoutMS + 15000);
  if not Resp.Ok then
    Exit;
  JobID := Resp.JobID;
  Deadline := GetTimeTick + TTimeTick(TimeoutMS) + 5000;
  repeat
    Sleep(30);
    Application.ProcessMessages;
    Req := NewShellRequest(C_ZSHELL_OP_RESULT);
    Req.SessionID := FSessionID;
    Req.JobID := JobID;
    Req.WaitMS := 0;
    Resp := FLFClient.Call(Req, 15000);
    if not Resp.Ok then
      Exit;
    if Resp.State <> 'running' then
      begin
        Result := True;
        Exit;
      end;
  until GetTimeTick > Deadline;
  Resp.Ok := False;
  Resp.Error := 'timed out waiting for remote job result';
end;

procedure TFormLFStudio.ShowResponse(const ACmd: string; const Resp: TShellResponse;
  Ok: Boolean);
begin
  MemoOutput.Lines.Add('$ ' + ACmd);
  if (Resp.StdOut <> '') and (Trim(Resp.StdOut) <> '') then
    MemoOutput.Lines.Add(TrimRight(Resp.StdOut));
  if (Resp.StdErr <> '') and (Trim(Resp.StdErr) <> '') then
    MemoOutput.Lines.Add('[stderr] ' + TrimRight(Resp.StdErr));
  if not Ok then
    begin
      MemoOutput.Lines.Add('[error] ' + Resp.Error);
      Tone(LblJobState, GLFPalette.Danger);
      LblJobState.Caption := '状态：失败 — ' + Resp.Error;
    end
  else if Resp.Ok then
    begin
      MemoOutput.Lines.Add(Format('[done] state=%s exit=%d duration=%dms',
        [Resp.State, Resp.ExitCode, Resp.DurationMS]));
      if Resp.ExitCode = 0 then
        begin
          Tone(LblJobState, GLFPalette.Success);
          LblJobState.Caption := Format('状态：完成 · exit=%d · 耗时 %d ms · 远程执行', [Resp.ExitCode, Resp.DurationMS]);
        end
      else
        begin
          Tone(LblJobState, GLFPalette.Warning);
          LblJobState.Caption := Format('状态：已结束但退出码非 0 · exit=%d · 耗时 %d ms', [Resp.ExitCode, Resp.DurationMS]);
        end;
    end;
  MemoOutput.SelStart := Length(MemoOutput.Text);
  MemoOutput.SelLength := 0;
  MemoOutput.ScrollBy(0, MemoOutput.Lines.Count);
end;

procedure TFormLFStudio.DoRunCommand;
var
  Resp: TShellResponse;
  Ok: Boolean;
  Cmd: string;
begin
  Cmd := Trim(EdtCmd.Text);
  if Cmd = '' then
    begin
      SetStatus('请输入要远程执行的命令');
      Exit;
    end;
  if not EnsureConnected then
    begin
      Tone(LblJobState, GLFPalette.Danger);
      LblJobState.Caption := '状态：未连接远程节点';
      Exit;
    end;
  UpdateClientUI;
  Tone(LblJobState, GLFPalette.Muted);
  LblJobState.Caption := '状态：远程执行中…';
  BtnRun.Enabled := False;
  Screen.Cursor := crHourGlass;
  try
    Ok := RunRemoteCommand(Cmd, 60000, Resp);
  finally
    Screen.Cursor := crDefault;
    BtnRun.Enabled := True;
  end;
  ShowResponse(Cmd, Resp, Ok);
  SetStatus(Format('LingoFuse 调用累计：%d · 远程作业 %s', [FLFClient.CallCount, LblJobState.Caption]));
end;

procedure TFormLFStudio.BtnRunClick(Sender: TObject);
begin
  DoRunCommand;
end;

procedure TFormLFStudio.BtnClearClick(Sender: TObject);
begin
  MemoOutput.Lines.Clear;
  Tone(LblJobState, GLFPalette.Muted);
  LblJobState.Caption := '状态：空闲';
end;

function TFormLFStudio.FetchAndPreview(const RemotePath: string; out Info: string): Boolean;
var
  Data: TBytes;
  Err, TmpFile, Ext: string;
  Fs: TFileStream;
  SizeKB: Double;
begin
  Result := False;
  Info := '';
  if not EnsureConnected then
    begin
      Info := '未连接远程节点';
      Exit;
    end;
  if not EnsureSession then
    begin
      Info := '打开远程会话失败';
      Exit;
    end;
  Screen.Cursor := crHourGlass;
  try
    Result := FLFClient.GetFile(RemotePath, Data, Err, FSessionID, 60000);
  finally
    Screen.Cursor := crDefault;
  end;
  if not Result then
    begin
      Info := '取回失败：' + Err;
      Exit;
    end;
  SizeKB := Length(Data) / 1024.0;
  Ext := ExtractFileExt(RemotePath);
  if Ext = '' then
    Ext := '.bin';
  TmpFile := IncludeTrailingPathDelimiter(GetTempDir) + 'zshell_lfstudio_preview' + Ext;
  try
    Fs := TFileStream.Create(TmpFile, fmCreate);
    try
      if Length(Data) > 0 then
        Fs.WriteBuffer(Data[0], Length(Data));
    finally
      Fs.Free;
    end;
    ImgPreview.Picture.LoadFromFile(TmpFile);
    FPreviewExt := Ext;
    Info := Format('%s · %.1f KB · %d × %d 像素 · 已回传本机预览',
      [ExtractFileName(RemotePath), SizeKB, ImgPreview.Picture.Width, ImgPreview.Picture.Height]);
  except
    on E: Exception do
      begin
        Info := '取回成功但无法预览：' + E.Message;
        Result := False;
      end;
  end;
end;

procedure TFormLFStudio.BtnFetchClick(Sender: TObject);
var
  Info: string;
  Remote: string;
begin
  Remote := Trim(EdtRemoteFile.Text);
  if Remote = '' then
    begin
      SetStatus('请输入远程文件路径');
      Exit;
    end;
  if FetchAndPreview(Remote, Info) then
    begin
      LblArtifactInfo.Caption := Info;
      Tone(LblArtifactInfo, GLFPalette.Success);
      SetStatus('产物已回传：' + Info);
    end
  else
    begin
      LblArtifactInfo.Caption := Info;
      Tone(LblArtifactInfo, GLFPalette.Danger);
      SetStatus(Info);
    end;
end;

procedure TFormLFStudio.DoAutoRun;
var
  Info: string;
  Resp: TShellResponse;
  Ok: Boolean;
  Remote: string;
begin
  if not EnsureServer then
    begin
      SetStatus('自动演示：本机节点启动失败');
      LblServerState.Caption := '状态：启动失败 — ' + FLFServer.LastError;
      Exit;
    end;
  UpdateServerUI;
  RecreateClient;
  if not EnsureConnected then
    Exit;
  UpdateClientUI;
  DoPing;
  if (FAutoPreset >= 0) and (FAutoPreset < CmbPreset.Items.Count) then
    begin
      CmbPreset.ItemIndex := FAutoPreset;
      CmbPresetChange(nil);
    end;
  MemoOutput.Lines.Clear;
  Ok := RunRemoteCommand(Trim(EdtCmd.Text), 60000, Resp);
  ShowResponse(Trim(EdtCmd.Text), Resp, Ok);
  Remote := Trim(EdtRemoteFile.Text);
  if (FAutoPreset = 2) and (Remote <> '') then
    begin
      if FetchAndPreview(Remote, Info) then
        begin
          LblArtifactInfo.Caption := Info;
          Tone(LblArtifactInfo, GLFPalette.Success);
          SetStatus('自动演示完成：' + Info);
        end
      else
        begin
          LblArtifactInfo.Caption := Info;
          Tone(LblArtifactInfo, GLFPalette.Danger);
          SetStatus('自动演示：产物取回失败');
        end;
    end
  else
    SetStatus('自动演示完成：远程命令已执行');
  UpdateServerUI;
  UpdateClientUI;
end;

procedure TFormLFStudio.CaptureClient(const APath: string);
var
  {$IFDEF MSWINDOWS}
  R: Windows.TRect;
  P: Windows.TPoint;
  W, H: Integer;
  Bmp: Graphics.TBitmap;
  DC: HDC;
  {$ENDIF}
  Png: TPortableNetworkGraphic;
begin
  {$IFDEF MSWINDOWS}
  // Real screen pixels of the client area (same recipe as the Z-Studio 2.10
  // forms): bring the window to the top, grab the client rectangle from the
  // screen DC, convert to PNG. BitBlt never draws the mouse cursor.
  // Note: TBitmap is qualified because the Windows unit also declares a
  // TBitmap record.
  Windows.SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_SHOWWINDOW);
  Windows.SetForegroundWindow(Handle);
  Sleep(200);
  Application.ProcessMessages;
  if not Windows.GetClientRect(Handle, R) then
    Exit;
  W := R.Right - R.Left;
  H := R.Bottom - R.Top;
  if (W <= 0) or (H <= 0) then
    Exit;
  P.X := 0;
  P.Y := 0;
  if not Windows.ClientToScreen(Handle, P) then
    Exit;
  Bmp := Graphics.TBitmap.Create;
  try
    Bmp.SetSize(W, H);
    Bmp.Canvas.Brush.Color := clBlack;
    Bmp.Canvas.FillRect(0, 0, W, H);
    DC := GetDC(0);
    try
      BitBlt(Bmp.Canvas.Handle, 0, 0, W, H, DC, P.X, P.Y, SRCCOPY);
    finally
      ReleaseDC(0, DC);
    end;
    Png := TPortableNetworkGraphic.Create;
    try
      Png.Assign(Bmp);
      Png.SaveToFile(APath);
    finally
      Png.Free;
    end;
  finally
    Bmp.Free;
    Windows.SetWindowPos(Handle, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_SHOWWINDOW);
  end;
  {$ELSE}
  Png := TPortableNetworkGraphic.Create;
  try
    Png.SetSize(ClientWidth, ClientHeight);
    Png.Canvas.CopyRect(Rect(0, 0, ClientWidth, ClientHeight), Canvas,
      Rect(0, 0, ClientWidth, ClientHeight));
    Png.SaveToFile(APath);
  finally
    Png.Free;
  end;
  {$ENDIF}
end;

procedure TFormLFStudio.RunSmoke;
var
  Lines: TStringList;
  Info, Err, Detail: string;
  Ok, ServerOk: Boolean;
  Resp: TShellResponse;
  Req: TShellRequest;
  Data, Got: TBytes;
  I: Integer;
  DirPath, ArtifactPath: string;

  procedure Rec(const AName: string; ACond: Boolean; const ADetail: string);
  begin
    if ACond then
      begin
        Inc(FAutoStep);
        Lines.Add('PASS  ' + AName);
      end
    else
      begin
        Inc(FAutoPreset);
        Lines.Add('FAIL  ' + AName + IfThenStr(ADetail <> '', '  [' + ADetail + ']', ''));
      end;
  end;

begin
  Lines := TStringList.Create;
  FAutoStep := 0;   // pass count
  FAutoPreset := 0; // fail count
  DirPath := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0)));
  Lines.Add('zShell lf_remote_studio smoke, platform=' + {$IFDEF MSWINDOWS}'windows'{$ELSE}'unix'{$ENDIF});

  ServerOk := EnsureServer;
  Rec('lf: service start (app + tcp)', ServerOk, IfThenStr(FLFServer <> nil, FLFServer.LastError, 'server nil'));
  UpdateServerUI;

  if ServerOk then
    begin
      RecreateClient;
      Ok := EnsureConnected;
      Rec('lf: client connect to mesh', Ok, FLFClient.LastError);
      UpdateClientUI;

      if Ok then
        begin
          Ok := FLFClient.Ping(Info);
          Rec('lf: ping', Ok, Info);

          Req := NewShellRequest(C_ZSHELL_OP_SESSION_OPEN);
          Req.SessionID := FSessionID;
          Req.Cwd := ExtractFileDir(ParamStr(0));
          Resp := FLFClient.Call(Req, 15000);
          FSessionOpened := Resp.Ok;
          Rec('lf: session_open', Resp.Ok and (Resp.SessionID = FSessionID), Resp.Error);

          Ok := RunRemoteCommand('echo zshell-studio-smoke', 20000, Resp);
          Rec('lf: submit + async result (echo)', Ok and Resp.Ok and (Pos('zshell-studio-smoke', Resp.StdOut) > 0),
            'state=' + Resp.State + ' err=' + Resp.Error);

          SetLength(Data, 400);
          for I := 0 to Length(Data) - 1 do
            Data[I] := Byte(I and $FF);
          Ok := FLFClient.PutFile('studio_smoke.bin', Data, Err, FSessionID, 20000);
          Rec('lf: put_file upload', Ok, Err);
          Ok := FLFClient.GetFile('studio_smoke.bin', Got, Err, FSessionID, 20000);
          Rec('lf: get_file returns exact bytes',
            Ok and (Length(Got) = Length(Data)) and (Got[0] = 0) and (Got[255] = 255), Err);
          SysUtils.DeleteFile(DirPath + 'studio_smoke.bin');

          Ok := FLFClient.GetFile('studio_missing_zzz.bin', Got, Err, FSessionID, 20000);
          Rec('lf: get_file missing reports error', (not Ok) and (Pos('not found', Err) > 0), Err);

          ArtifactPath := DirPath + 'make_demo_png.ps1';
          {$IFDEF MSWINDOWS}
          if FileExists(ArtifactPath) then
            begin
              Ok := RunRemoteCommand('powershell -NoProfile -ExecutionPolicy Bypass -File make_demo_png.ps1 -Out smoke_render.png', 60000, Resp);
              Rec('lf: remote render command (powershell script)', Ok and Resp.Ok and (Resp.ExitCode = 0),
                'exit=' + IntToStr(Resp.ExitCode) + ' err=' + Resp.Error);
              if FetchAndPreview('smoke_render.png', Detail) then
                Rec('ui: remote artifact fetched + decoded into preview', ImgPreview.Picture.Width > 0, Detail)
              else
                Rec('ui: remote artifact fetched + decoded into preview', False, Detail);
              SysUtils.DeleteFile(DirPath + 'smoke_render.png');
              LblArtifactInfo.Caption := Detail;
            end;
          {$ENDIF}

          Ok := FLFClient.PutFile('unused_cleanup.bin', Data, Err, FSessionID, 20000);
          SysUtils.DeleteFile(DirPath + 'unused_cleanup.bin');
        end;
    end;

  Lines.Add('');
  Lines.Add(Format('RESULT  pass=%d fail=%d ok=%s', [FAutoStep, FAutoPreset, IfThenStr(FAutoPreset = 0, 'true', 'false')]));
  try
    Lines.SaveToFile(FSmokeLog);
  except
  end;
  Lines.Free;
  Close;
end;

procedure TFormLFStudio.TimerSmokeTimer(Sender: TObject);
begin
  TimerSmoke.Enabled := False;
  TraceMsg(Format('TimerSmoke enter smoke=%s auto=%s step=%d', [BoolToStr(FSmokeMode, True), BoolToStr(FAutoMode, True), FAutoStep]));
  if FSmokeMode then
    begin
      RunSmoke;
      TraceMsg('TimerSmoke after RunSmoke');
      Exit;
    end;
  if FAutoStep = 0 then
    begin
      if FAutoMode then
        DoAutoRun;
      Inc(FAutoStep);
      // wait one more tick so the painted form is complete before capture
      TimerSmoke.Interval := 450;
      TimerSmoke.Enabled := True;
      Exit;
    end;
  if FShotPath <> '' then
    begin
      try
        CaptureClient(FShotPath);
      except
      end;
      Close;
    end;
end;

end.
