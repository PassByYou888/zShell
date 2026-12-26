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
//   --auto             start the local node, connect, run --preset=N, preview;
//                      also start the embedded MCP gateway and (if a Hub is
//                      reachable) call Z-AgentHub /mcp
//   --preset=N         preset index for --auto (default 2 = remote render PNG)
//   --shot=<path>      save a client-area PNG (after --auto when given)
//   --theme=light|dark initial theme override (not persisted to the ini file)
//   --mcp-port=N       embedded MCP HTTP port for --auto (default 19911)
//   --mcp-token=T      Bearer token for the embedded MCP gateway
//   --hub-url=URL      Z-AgentHub MCP endpoint, e.g. http://127.0.0.1:19251/mcp
//   --hub-token=T      Z-AgentHub Bearer token
//   --hub-cmd=CMD      command executed through Z-AgentHub in --auto mode
//   --hub-wait-ms=N    how long --auto waits for the Hub to come up (default 25000)

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, IniFiles, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls,
  {$IFDEF MSWINDOWS}Windows,{$ENDIF}
  Z.Core, Z.Status, Z.Shell.Protocol, Z.Shell.Session,
  Z.Shell.Service, Z.Shell.LingoFuse, Z.Shell.MCP, LFStudio.Theme;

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
    PnlMcp: TPanel;
    LblMcpTitle: TLabel;
    LblMcpHint: TLabel;
    LblMcpPortCaption: TLabel;
    EdtMcpPort: TEdit;
    LblMcpTokenCaption: TLabel;
    EdtMcpToken: TEdit;
    BtnMcpStart: TButton;
    BtnMcpStop: TButton;
    LblMcpGatewayState: TLabel;
    LblHubUrlCaption: TLabel;
    EdtHubUrl: TEdit;
    LblHubTokenCaption: TLabel;
    EdtHubToken: TEdit;
    LblHubCmdCaption: TLabel;
    EdtHubCmd: TEdit;
    BtnHubTools: TButton;
    BtnHubRun: TButton;
    LblMcpState: TLabel;
    LblMcpLogCaption: TLabel;
    MemoMcp: TMemo;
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
    procedure BtnMcpStartClick(Sender: TObject);
    procedure BtnMcpStopClick(Sender: TObject);
    procedure BtnHubToolsClick(Sender: TObject);
    procedure BtnHubRunClick(Sender: TObject);
    procedure TimerSmokeTimer(Sender: TObject);
  private
    FService: TShellService;
    FLFServer: TShellLFServer;
    FLFClient: TShellLFClient;
    FMcpCore: TShellMCPCore;
    FMcpServer: TShellMCPHttpServer;
    FHubWaitMS: Integer;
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
    procedure UpdateMcpUI;
    procedure DoPing;
    procedure DoRunCommand;
    procedure AppendMcpLog(const S: string);
    function StartMcpGateway: Boolean;
    procedure StopMcpGateway;
    function HubListTools(out Count: Integer; AWriteLog: Boolean): Boolean;
    function HubCallTool(const AToolName, ACommand: string;
      out AInner: TShellJson; out AError: string): Boolean;
    function DoHubToolsList: Boolean;
    function DoHubExec(const ACmd: string): Boolean;
    procedure DoAutoMcp;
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
  FMcpCore := nil;
  FMcpServer := nil;
  FHubWaitMS := 25000;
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
        FSessionID := Copy(Arg, 11, MaxInt)
      else if Pos('--mcp-port=', Arg) = 1 then
        EdtMcpPort.Text := Copy(Arg, 12, MaxInt)
      else if Pos('--mcp-token=', Arg) = 1 then
        EdtMcpToken.Text := Copy(Arg, 13, MaxInt)
      else if Pos('--hub-url=', Arg) = 1 then
        EdtHubUrl.Text := Copy(Arg, 11, MaxInt)
      else if Pos('--hub-token=', Arg) = 1 then
        EdtHubToken.Text := Copy(Arg, 13, MaxInt)
      else if Pos('--hub-cmd=', Arg) = 1 then
        EdtHubCmd.Text := Copy(Arg, 11, MaxInt)
      else if Pos('--hub-wait-ms=', Arg) = 1 then
        FHubWaitMS := StrToIntDef(Copy(Arg, 15, MaxInt), 25000);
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
  UpdateMcpUI;
  SetStatus('就绪 · 先启动本机节点（或连接远程节点），再远程执行命令、取回产物，或启动 MCP 网关接入 Z-AgentHub');
  TraceMsg('FormCreate done');
end;

procedure TFormLFStudio.FormDestroy(Sender: TObject);
begin
  TimerSmoke.Enabled := False;
  StopMcpGateway;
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
  PnlMcp.Color := GLFPalette.Surface;

  Tone(LblBrand, GLFPalette.Accent);
  Tone(LblSubtitle, GLFPalette.Muted);
  Tone(LblFlow, GLFPalette.Accent);
  Tone(LblServerTitle, GLFPalette.Text);
  Tone(LblClientTitle, GLFPalette.Text);
  Tone(LblJobTitle, GLFPalette.Text);
  Tone(LblArtifactTitle, GLFPalette.Text);
  Tone(LblMcpTitle, GLFPalette.Text);
  Tone(LblServerHint, GLFPalette.Muted);
  Tone(LblClientHint, GLFPalette.Muted);
  Tone(LblArtifactHint, GLFPalette.Muted);
  Tone(LblMcpHint, GLFPalette.Muted);
  Tone(LblMcpPortCaption, GLFPalette.Muted);
  Tone(LblMcpTokenCaption, GLFPalette.Muted);
  Tone(LblHubUrlCaption, GLFPalette.Muted);
  Tone(LblHubTokenCaption, GLFPalette.Muted);
  Tone(LblHubCmdCaption, GLFPalette.Muted);
  Tone(LblMcpLogCaption, GLFPalette.Muted);
  Tone(LblMcpState, GLFPalette.Muted);
  if (FMcpServer <> nil) and FMcpServer.Started then
    Tone(LblMcpGatewayState, GLFPalette.Success)
  else
    Tone(LblMcpGatewayState, GLFPalette.Muted);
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
  StyleInput(EdtMcpPort);
  StyleInput(EdtMcpToken);
  StyleInput(EdtHubUrl);
  StyleInput(EdtHubToken);
  StyleInput(EdtHubCmd);

  CmbPreset.Color := GLFPalette.InputBg;
  CmbPreset.Font.Color := GLFPalette.Text;
  MemoOutput.Color := GLFPalette.InputBg;
  MemoOutput.Font.Color := GLFPalette.Text;
  MemoMcp.Color := GLFPalette.InputBg;
  MemoMcp.Font.Color := GLFPalette.Text;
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
  StopMcpGateway;
  DisconnectClient;
  UpdateMcpUI;
  if FLFServer <> nil then
    FLFServer.Stop;
  UpdateServerUI;
  UpdateClientUI;
  SetStatus('本机节点已停止');
end;

procedure TFormLFStudio.RecreateClient;
begin
  StopMcpGateway;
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
  StopMcpGateway;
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

procedure TFormLFStudio.UpdateMcpUI;
var
  Running: Boolean;
begin
  Running := (FMcpServer <> nil) and FMcpServer.Started;
  BtnMcpStart.Enabled := not Running;
  BtnMcpStop.Enabled := Running;
  EdtMcpPort.Enabled := not Running;
  EdtMcpToken.Enabled := not Running;
  if Running then
    begin
      LblMcpGatewayState.Caption := Format('运行中 :%d · token=%s',
        [FMcpServer.Port, IfThenStr(Trim(FMcpServer.Token) <> '', 'True', 'False')]);
      Tone(LblMcpGatewayState, GLFPalette.Success);
    end
  else
    begin
      LblMcpGatewayState.Caption := '网关未启动';
      Tone(LblMcpGatewayState, GLFPalette.Muted);
    end;
end;

procedure TFormLFStudio.AppendMcpLog(const S: string);
begin
  MemoMcp.Lines.Add(S);
  MemoMcp.SelStart := Length(MemoMcp.Text);
  MemoMcp.SelLength := 0;
  MemoMcp.ScrollBy(0, MemoMcp.Lines.Count);
end;

procedure TFormLFStudio.StopMcpGateway;
begin
  if FMcpServer <> nil then
    begin
      try
        FMcpServer.Stop;
      except
      end;
      FreeAndNil(FMcpServer);
    end;
  FreeAndNil(FMcpCore);
end;

function TFormLFStudio.StartMcpGateway: Boolean;
var
  PortNum: Integer;
  Addr, Err: string;
  NewServer: TShellMCPHttpServer;
begin
  Result := True;
  if (FMcpServer <> nil) and FMcpServer.Started then
    begin
      UpdateMcpUI;
      Exit;
    end;
  if not EnsureConnected then
    begin
      Tone(LblMcpState, GLFPalette.Danger);
      LblMcpState.Caption := '状态：未连接远程节点';
      AppendMcpLog('[gateway] start failed: LF client not connected');
      Result := False;
      Exit;
    end;
  if not EnsureSession then
    begin
      Tone(LblMcpState, GLFPalette.Danger);
      LblMcpState.Caption := '状态：打开远程会话失败';
      Result := False;
      Exit;
    end;
  StopMcpGateway;
  PortNum := StrToIntDef(Trim(EdtMcpPort.Text), 19911);
  if (PortNum <= 0) or (PortNum > 65535) then
    begin
      Tone(LblMcpState, GLFPalette.Danger);
      LblMcpState.Caption := '状态：MCP 端口无效';
      AppendMcpLog('[gateway] invalid port: ' + Trim(EdtMcpPort.Text));
      Result := False;
      Exit;
    end;
  FMcpCore := TShellMCPCore.Create(FLFClient, C_ZSHELL_MCP_SERVER_DEFAULT, FSessionID,
    ExtractFileDir(ParamStr(0)), IncludeTrailingPathDelimiter(GetTempDir),
    Trim(EdtClientApp.Text));
  Addr := '127.0.0.1:' + IntToStr(PortNum);
  NewServer := TShellMCPHttpServer.Create(FMcpCore, Addr, C_ZSHELL_MCP_HTTP_PATH,
    Trim(EdtMcpToken.Text));
  if not NewServer.Start then
    begin
      Err := NewServer.LastError;
      NewServer.Free;
      FreeAndNil(FMcpCore);
      Tone(LblMcpState, GLFPalette.Danger);
      LblMcpState.Caption := '状态：MCP 网关启动失败';
      AppendMcpLog('[gateway] start failed: ' + Err);
      Result := False;
      Exit;
    end;
  FMcpServer := NewServer;
  UpdateMcpUI;
  Tone(LblMcpState, GLFPalette.Success);
  LblMcpState.Caption := Format('状态：MCP 网关运行中 · :%d/mcp', [PortNum]);
  AppendMcpLog(Format('[gateway] http://127.0.0.1:%d/mcp · tools=6 · token=%s',
    [PortNum, IfThenStr(Trim(EdtMcpToken.Text) <> '', 'on', 'off')]));
end;

function TFormLFStudio.HubListTools(out Count: Integer; AWriteLog: Boolean): Boolean;
var
  Req, Root, ResultNode, ToolsNode, Tool: TShellJson;
  Body, RespBody, Err, ToolName, Line, ShortName: string;
  Status, I: Integer;
  SL: TStringList;
begin
  Result := False;
  Count := 0;
  SL := TStringList.Create;
  try
    Req := JsonObj;
    try
      Req.AddObjectItem('jsonrpc', jkString).StrVal := '2.0';
      Req.AddObjectItem('id', jkNumber).NumVal := 1001;
      Req.AddObjectItem('method', jkString).StrVal := 'tools/list';
      Body := Req.AsJson;
    finally
      Req.Free;
    end;
    if not ShellMCPHttpPost(Trim(EdtHubUrl.Text), Trim(EdtHubToken.Text), Body,
      Status, RespBody, Err, 20000) then
      begin
        if AWriteLog then
          AppendMcpLog('[hub] tools/list HTTP error: ' + Err);
        Exit;
      end;
    if not JsonParse(RespBody, Root, Err) then
      begin
        if AWriteLog then
          AppendMcpLog('[hub] tools/list invalid JSON: ' + Err);
        Exit;
      end;
    try
      if Root.Find('error') <> nil then
        begin
          if AWriteLog then
            AppendMcpLog('[hub] tools/list JSON-RPC error: ' +
              Root.Find('error').GetString('message', ''));
          Exit;
        end;
      ResultNode := Root.Find('result');
      if ResultNode = nil then
        Exit;
      ToolsNode := ResultNode.Find('tools');
      if ToolsNode = nil then
        Exit;
      for I := 0 to ToolsNode.Values.Count - 1 do
        begin
          Tool := TShellJson(ToolsNode.Values[I]);
          ToolName := Tool.GetString('name', '');
          if Pos('mcp__zshell__', ToolName) = 1 then
            begin
              Inc(Count);
              SL.Add(ToolName);
            end;
        end;
      if AWriteLog then
        begin
          AppendMcpLog(Format('[hub] POST /mcp tools/list · zshell tools=%d', [Count]));
          Line := '';
          for I := 0 to SL.Count - 1 do
            begin
              ShortName := SL[I];
              if Pos('mcp__zshell__', ShortName) = 1 then
                Delete(ShortName, 1, Length('mcp__zshell__'));
              if Pos('zshell_', ShortName) = 1 then
                Delete(ShortName, 1, Length('zshell_'));
              if (I mod 3) = 0 then
                Line := '  · ' + ShortName
              else
                Line := Line + ' / ' + ShortName;
              if ((I mod 3) = 2) or (I = SL.Count - 1) then
                begin
                  AppendMcpLog(Line);
                  Line := '';
                end;
            end;
        end;
      Result := Status = 200;
    finally
      Root.Free;
    end;
  finally
    SL.Free;
  end;
end;

function TFormLFStudio.DoHubToolsList: Boolean;
var
  Count: Integer;
begin
  Result := False;
  Screen.Cursor := crHourGlass;
  try
    Result := HubListTools(Count, True) and (Count > 0);
  finally
    Screen.Cursor := crDefault;
  end;
  if Result then
    begin
      Tone(LblMcpState, GLFPalette.Success);
      LblMcpState.Caption := Format('状态：Z-AgentHub 已连通 · %d 个 MCP 工具', [Count]);
      SetStatus(Format('Z-AgentHub MCP 连通：发现 mcp__zshell__* 工具 %d 个', [Count]));
    end
  else
    begin
      Tone(LblMcpState, GLFPalette.Danger);
      LblMcpState.Caption := '状态：Z-AgentHub 调用失败';
      SetStatus('Z-AgentHub 调用失败，请确认 Hub 已启动且 token 正确');
    end;
end;

function TFormLFStudio.HubCallTool(const AToolName, ACommand: string;
  out AInner: TShellJson; out AError: string): Boolean;
var
  Req, Params, Args, Root, ResNode, ContentNode, Outer, Inner: TShellJson;
  Body, OuterText, InnerText, RespBody, Err, Err2: string;
  Status: Integer;
  OuterOk: Boolean;
begin
  Result := False;
  AInner := nil;
  AError := '';
  Req := JsonObj;
  try
    Req.AddObjectItem('jsonrpc', jkString).StrVal := '2.0';
    Req.AddObjectItem('id', jkNumber).NumVal := 1002;
    Req.AddObjectItem('method', jkString).StrVal := 'tools/call';
    Params := Req.AddObjectItem('params', jkObject);
    Params.AddObjectItem('name', jkString).StrVal := AToolName;
    Args := Params.AddObjectItem('arguments', jkObject);
    if ACommand <> '' then
      begin
        Args.AddObjectItem('command', jkString).StrVal := ACommand;
        Args.AddObjectItem('timeout_s', jkNumber).NumVal := 30;
      end;
    Body := Req.AsJson;
  finally
    Req.Free;
  end;
  if not ShellMCPHttpPost(Trim(EdtHubUrl.Text), Trim(EdtHubToken.Text), Body,
    Status, RespBody, Err, 90000) then
    begin
      AError := 'HTTP ' + Err;
      Exit;
    end;
  if not JsonParse(RespBody, Root, Err) then
    begin
      AError := 'invalid JSON: ' + Err;
      Exit;
    end;
  try
    if Root.Find('error') <> nil then
      begin
        AError := 'JSON-RPC error: ' + Root.Find('error').GetString('message', '');
        Exit;
      end;
    ResNode := Root.Find('result');
    if ResNode = nil then
      begin
        AError := 'missing result';
        Exit;
      end;
    if ResNode.GetBool('isError', False) then
      begin
        AError := 'tool isError';
        Exit;
      end;
    ContentNode := ResNode.Find('content');
    if (ContentNode = nil) or (ContentNode.Values.Count = 0) then
      begin
        AError := 'empty content';
        Exit;
      end;
    OuterText := TShellJson(ContentNode.Values[0]).GetString('text', '');
    if Trim(OuterText) = '' then
      begin
        AError := 'empty text';
        Exit;
      end;
    if JsonParse(OuterText, Outer, Err) then
      begin
        try
          OuterOk := Outer.GetBool('ok', False);
          InnerText := Outer.GetString('result', '');
          if Trim(InnerText) = '' then
            InnerText := Outer.GetString('error', '');
        finally
          Outer.Free;
        end;
        if OuterOk and (Trim(InnerText) <> '') then
          begin
            if JsonParse(InnerText, Inner, Err2) then
              begin
                AInner := Inner;
                Result := True;
                Exit;
              end;
          end
        else
          begin
            AError := InnerText;
            Exit;
          end;
      end;
    if JsonParse(OuterText, Inner, Err2) then
      begin
        AInner := Inner;
        Result := True;
        Exit;
      end;
    AError := OuterText;
  finally
    Root.Free;
  end;
end;

function TFormLFStudio.DoHubExec(const ACmd: string): Boolean;
var
  Inner: TShellJson;
  ErrMsg, StdOut: string;
  ExitCode: Int64;
  InnerOk: Boolean;
begin
  Result := False;
  if Trim(ACmd) = '' then
    begin
      SetStatus('请输入经 Z-AgentHub 远程执行的命令');
      Exit;
    end;
  if not HubCallTool('mcp__zshell__zshell_exec', ACmd, Inner, ErrMsg) then
    begin
      AppendMcpLog('[hub] mcp__zshell__zshell_exec failed: ' + ErrMsg);
      Tone(LblMcpState, GLFPalette.Danger);
      LblMcpState.Caption := '状态：经 Hub 执行失败';
      SetStatus('Z-AgentHub 执行失败：' + ErrMsg);
      Exit;
    end;
  try
    InnerOk := Inner.GetBool('ok', False);
    ExitCode := Inner.GetInt('exit_code', -1);
    StdOut := Trim(Inner.GetString('stdout', ''));
    if Length(StdOut) > 32 then
      StdOut := Copy(StdOut, 1, 32) + '...';
    AppendMcpLog('$ ' + ACmd);
    AppendMcpLog(Format('[hub] mcp__zshell__zshell_exec -> exit=%d ok=%s',
      [ExitCode, IfThenStr(InnerOk, 'true', 'false')]));
    if StdOut <> '' then
      AppendMcpLog('  stdout: ' + StdOut);
    Result := InnerOk and (ExitCode = 0);
  finally
    Inner.Free;
  end;
  if Result then
    begin
      Tone(LblMcpState, GLFPalette.Success);
      LblMcpState.Caption := '状态：经 Z-AgentHub 执行成功 · exit=0';
      SetStatus('Z-AgentHub → zShell → GPU 节点链路成功：' + ACmd);
    end
  else
    begin
      Tone(LblMcpState, GLFPalette.Warning);
      LblMcpState.Caption := '状态：经 Hub 执行结束但退出码非 0';
      SetStatus('Z-AgentHub 调用结束但未成功：' + ACmd);
    end;
end;

procedure TFormLFStudio.DoAutoMcp;
var
  Count: Integer;
  Ready, PingOk: Boolean;
  Inner: TShellJson;
  ErrMsg: string;
  Deadline: TTimeTick;
begin
  if not StartMcpGateway then
    Exit;
  if Trim(EdtHubUrl.Text) = '' then
    Exit;
  MemoMcp.Lines.Clear;
  Ready := False;
  Deadline := GetTimeTick + TTimeTick(FHubWaitMS);
  while GetTimeTick <= Deadline do
    begin
      if HubListTools(Count, False) then
        begin
          Ready := True;
          Break;
        end;
      Sleep(250);
      Application.ProcessMessages;
    end;
  if not Ready then
    begin
      AppendMcpLog('[hub] not reachable: ' + Trim(EdtHubUrl.Text));
      Tone(LblMcpState, GLFPalette.Warning);
      LblMcpState.Caption := '状态：网关已启动 · 等待 Z-AgentHub';
      Exit;
    end;
  DoHubToolsList;
  PingOk := False;
  if HubCallTool('mcp__zshell__zshell_ping', '', Inner, ErrMsg) then
    begin
      try
        PingOk := Inner.GetBool('ok', False);
        AppendMcpLog(Format('[hub] mcp__zshell__zshell_ping -> ok=%s',
          [IfThenStr(PingOk, 'true', 'false')]));
      finally
        Inner.Free;
      end;
    end
  else
    AppendMcpLog('[hub] ping failed: ' + ErrMsg);
  DoHubExec(Trim(EdtHubCmd.Text));
end;

procedure TFormLFStudio.BtnMcpStartClick(Sender: TObject);
begin
  if StartMcpGateway then
    SetStatus(Format('MCP 网关已启动：http://127.0.0.1:%d/mcp · 可在 Z-AgentHub 中注册为外部 MCP 服务',
      [FMcpServer.Port]))
  else
    SetStatus('MCP 网关启动失败：' + LblMcpState.Caption);
  UpdateMcpUI;
end;

procedure TFormLFStudio.BtnMcpStopClick(Sender: TObject);
begin
  StopMcpGateway;
  UpdateMcpUI;
  Tone(LblMcpState, GLFPalette.Muted);
  LblMcpState.Caption := '状态：MCP 网关已停止';
  AppendMcpLog('[gateway] stopped');
  SetStatus('MCP 网关已停止');
end;

procedure TFormLFStudio.BtnHubToolsClick(Sender: TObject);
begin
  DoHubToolsList;
end;

procedure TFormLFStudio.BtnHubRunClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    DoHubExec(Trim(EdtHubCmd.Text));
  finally
    Screen.Cursor := crDefault;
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
  DoAutoMcp;
  UpdateServerUI;
  UpdateClientUI;
  UpdateMcpUI;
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
