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
unit Z.Shell.LingoFuse;

// zShell over LingoFuse (TCP mesh transport).
// The same TDFE request/response frames used by the zIPC and ZNetV2 transports
// travel inside LingoFuse call payloads: one LingoFuse app ("ZShell" by
// default) exposes one API per zShell op (ping, submit, result, get_file ...).
// LingoFuse handles discovery/reconnect and the TCP link; zShell handles the
// shell protocol, sessions and binary artifact transfer.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.DFE,
  Z.Shell.Session, Z.Shell.Protocol, Z.Shell.Service,
  Z.LingoFuse_Export;

const
  C_ZSHELL_LF_APP_DEFAULT = 'ZShell';
  C_ZSHELL_LF_ADDR_DEFAULT = '127.0.0.1:9898';
  C_ZSHELL_LF_LISTEN_DEFAULT = '0.0.0.0:9898';
  C_ZSHELL_LF_CALL_TIMEOUT = 15000;
  // Default name of the reverse app a client publishes when it enables local
  // file exchange, so the server side has a predictable peer app to call.
  C_ZSHELL_LF_PEER_APP_DEFAULT = 'ZShellPeer';

var
  // LingoFuse keeps one prepared mesh per process (PrepareDone can run once).
  // Both TShellLFServer and TShellLFClient share this flag so a process that
  // already started the server can also call it without preparing twice.
  ShellLFMeshPrepared: Boolean = False;

type
  TShellLFServer = class;

  // One C callback per zShell op. LingoFuse dispatches every API on its own
  // worker thread, so the handler must stay re-entrant (TShellService is).
  TShellLFCallback = procedure(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;

  TShellLFServer = class
  private
    FService: TShellService;
    FOwnsService: Boolean;
    FApp: TAppHnd___;
    FAppName: string;
    FListenAddr: string;
    FAdvertAddr: string;
    FPassword: string;
    FStarted: Boolean;
    FLastError: string;
    FCallCount: Int64;
    procedure HandleOp(Input, Output: TDataHnd___; const Op: string);
  public
    constructor Create(AService: TShellService = nil;
      const AAppName: string = C_ZSHELL_LF_APP_DEFAULT);
    destructor Destroy; override;

    // Start the LingoFuse service (TCP listen + self join + API publish).
    // AListenAddr: '0.0.0.0:9898' (or an 'ipc:name' local endpoint).
    // AAdvertAddr: address other machines use to reach this node; when empty
    // it is derived from AListenAddr (0.0.0.0 becomes 127.0.0.1).
    function Start(const AListenAddr: string = C_ZSHELL_LF_LISTEN_DEFAULT;
      const AAdvertAddr: string = ''; const APassword: string = ''): Boolean;
    procedure Stop;

    // Symmetric file exchange with a peer node: a TShellLFClient that called
    // EnableLocalApp publishes its own reverse zShell app in the same mesh.
    // These helpers call that app through the prepared mesh so the server side
    // can push files to and pull files from the connected client as well.
    function PeerAvailable(const PeerApp: string): Boolean;
    function SendFileToPeer(const PeerApp, RemotePath: string; const Data: TBytes;
      out Error: string; const SessionID: string = 'default';
      TimeoutMS: uint64 = C_ZSHELL_LF_CALL_TIMEOUT): Boolean;
    function ReceiveFileFromPeer(const PeerApp, RemotePath: string; out Data: TBytes;
      out Error: string; const SessionID: string = 'default';
      TimeoutMS: uint64 = C_ZSHELL_LF_CALL_TIMEOUT): Boolean;

    property Service: TShellService read FService;
    property AppName: string read FAppName;
    property ListenAddr: string read FListenAddr;
    property AdvertAddr: string read FAdvertAddr;
    property Password: string read FPassword;
    property Started: Boolean read FStarted;
    property LastError: string read FLastError;
    property CallCount: Int64 read FCallCount;
  end;

  TShellLFClient = class
  private
    FLock: TCritical;
    FAppName: string;
    FEndpoint: string;
    FPassword: string;
    FActive: Boolean;
    FAttached: Boolean;
    FLastError: string;
    FCallCount: Int64;
    // Optional reverse app published by this client for file exchange.
    FLocalAppName: string;
    FLocalDir: string;
    FLocalApp: TAppHnd___;
    FLocalService: TShellService;
    FOwnsLocalService: Boolean;
    FLocalActive: Boolean;
    FLocalCallCount: Int64;
    procedure SetupLocalApp;
    procedure TeardownLocalApp;
    procedure HandleLocalOp(Input, Output: TDataHnd___; const Op: string);
  public
    constructor Create(const AAppName: string = C_ZSHELL_LF_APP_DEFAULT;
      const AEndpoint: string = C_ZSHELL_LF_ADDR_DEFAULT);
    destructor Destroy; override;

    // Enable a reverse file-exchange app on this client (call before Connect).
    // When the client joins the mesh it also publishes AAppName exposing ping,
    // get_file and put_file backed by a local TShellService whose default
    // session points at ALocalDir (empty = the process working directory).
    // The remote server can then find AAppName and call SendFileToPeer /
    // ReceiveFileFromPeer to push files here or pull files from here.
    // Not available when the process already runs a TShellLFServer (attached
    // mesh reuse cannot publish a second app).
    function EnableLocalApp(const AAppName: string; const ALocalDir: string = ''): Boolean;

    // Join the LingoFuse TCP mesh and wait until FAppName is visible.
    // When this process already runs a TShellLFServer the prepared mesh is
    // reused and the call short-circuits locally.
    function Connect(const AEndpoint: string = '';
      const APassword: string = ''; TimeoutMS: Integer = 15000): Boolean;
    procedure Disconnect;
    function Connected: Boolean;
    function Call(const Req: TShellRequest;
      TimeoutMS: uint64 = C_ZSHELL_LF_CALL_TIMEOUT): TShellResponse;
    function Ping(out ServerInfo: string; TimeoutMS: uint64 = C_ZSHELL_LF_CALL_TIMEOUT): Boolean;
    function GetFile(const RemotePath: string; out Data: TBytes; out Error: string;
      const SessionID: string = ''; TimeoutMS: uint64 = C_ZSHELL_LF_CALL_TIMEOUT): Boolean;
    function PutFile(const RemotePath: string; const Data: TBytes; out Error: string;
      const SessionID: string = ''; TimeoutMS: uint64 = C_ZSHELL_LF_CALL_TIMEOUT): Boolean;

    property AppName: string read FAppName;
    property Endpoint: string read FEndpoint;
    property Password: string read FPassword;
    property LastError: string read FLastError;
    property CallCount: Int64 read FCallCount;
    property LocalAppName: string read FLocalAppName;
    property LocalDir: string read FLocalDir;
    property LocalActive: Boolean read FLocalActive;
    property LocalCallCount: Int64 read FLocalCallCount;
  end;

function ShellLFDeriveAdvertAddr(const ListenAddr: string): string;

implementation

function ShellLFDeriveAdvertAddr(const ListenAddr: string): string;
var
  S: string;
  P: Integer;
begin
  S := Trim(ListenAddr);
  if S = '' then
    Exit(C_ZSHELL_LF_ADDR_DEFAULT);
  if (Length(S) >= 4) and (LowerCase(Copy(S, 1, 4)) = 'ipc:') then
    Exit(S);
  // 0.0.0.0:port (or :port) cannot be dialled: advertise loopback instead.
  if Copy(S, 1, 7) = '0.0.0.0' then
    Result := '127.0.0.1' + Copy(S, 8, MaxInt)
  else if S[1] = ':' then
    Result := '127.0.0.1' + S
  else
    Result := S;
  // Keep only the host:port part.
  P := Pos('/', Result);
  if P > 0 then
    Result := Copy(Result, 1, P - 1);
end;

function HandleToBytes(Hnd: TDataHnd___): TBytes;
var
  sz: Int64;
  Buf: Pointer;
begin
  Result := nil;
  if Hnd = nil then
    Exit;
  sz := LF_GetSize(Hnd);
  if sz <= 0 then
    Exit;
  Buf := LF_GetBuffer(Hnd);
  if Buf = nil then
    Exit;
  SetLength(Result, sz);
  Move(Buf^, Result[0], sz);
end;

procedure BytesToHandle(Hnd: TDataHnd___; const B: TBytes);
begin
  if Hnd = nil then
    Exit;
  LF_SetPos(Hnd, 0);
  if Length(B) > 0 then
    LF_WriteBuffer(Hnd, @B[0], Length(B));
end;

procedure LFCb_Ping(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_PING);
end;

procedure LFCb_SessionOpen(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_SESSION_OPEN);
end;

procedure LFCb_Submit(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_SUBMIT);
end;

procedure LFCb_Status(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_STATUS);
end;

procedure LFCb_Result(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_RESULT);
end;

procedure LFCb_Kill(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_KILL);
end;

procedure LFCb_Stdin(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_STDIN);
end;

procedure LFCb_StdinClose(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_STDIN_CLOSE);
end;

procedure LFCb_Jobs(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_JOBS);
end;

procedure LFCb_CloseSession(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_CLOSE);
end;

procedure LFCb_GetFile(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_GET_FILE);
end;

procedure LFCb_PutFile(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFServer(Trigger).HandleOp(Input, Output, C_ZSHELL_OP_PUT_FILE);
end;

{ Reverse file endpoint callbacks (client-published app). }

procedure LFCb_LocalPing(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFClient(Trigger).HandleLocalOp(Input, Output, C_ZSHELL_OP_PING);
end;

procedure LFCb_LocalGetFile(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFClient(Trigger).HandleLocalOp(Input, Output, C_ZSHELL_OP_GET_FILE);
end;

procedure LFCb_LocalPutFile(Trigger: Pointer; Input, Output: TDataHnd___); cdecl;
begin
  if Trigger <> nil then
    TShellLFClient(Trigger).HandleLocalOp(Input, Output, C_ZSHELL_OP_PUT_FILE);
end;

procedure RegisterLFApi(App: TAppHnd___; Srv: TShellLFServer;
  const Op, Desc: string; Cb: TShellLFCallback);
var
  OpA, DescA: AnsiString;
begin
  OpA := Op;
  DescA := Desc;
  LF_RegisterCall(App, PAnsiChar(OpA), PAnsiChar(DescA), Srv, Cb);
end;

{ TShellLFServer }

constructor TShellLFServer.Create(AService: TShellService; const AAppName: string);
begin
  inherited Create;
  if AService <> nil then
    begin
      FService := AService;
      FOwnsService := False;
    end
  else
    begin
      FService := TShellService.Create('zshell-lf');
      FOwnsService := True;
    end;
  FAppName := Trim(AAppName);
  if FAppName = '' then
    FAppName := C_ZSHELL_LF_APP_DEFAULT;
  FListenAddr := '';
  FAdvertAddr := '';
  FPassword := '';
  FApp := nil;
  FStarted := False;
  FLastError := '';
  FCallCount := 0;
end;

destructor TShellLFServer.Destroy;
begin
  Stop;
  if FOwnsService and (FService <> nil) then
    FService.Free;
  inherited Destroy;
end;

function TShellLFServer.Start(const AListenAddr, AAdvertAddr, APassword: string): Boolean;
var
  ListenA, AdvertA, AppA, DescA, PwdA: AnsiString;
  Rc: Integer;
begin
  Result := False;
  FLastError := '';
  if FStarted then
    Exit(True);
  if Trim(AListenAddr) <> '' then
    FListenAddr := Trim(AListenAddr);
  if FListenAddr = '' then
    FListenAddr := C_ZSHELL_LF_LISTEN_DEFAULT;
  if Trim(AAdvertAddr) <> '' then
    FAdvertAddr := Trim(AAdvertAddr)
  else if FAdvertAddr = '' then
    FAdvertAddr := ShellLFDeriveAdvertAddr(FListenAddr);
  FPassword := APassword;

  LF_SetOption('ConsoleOutput', 'False');
  LF_SetOption('Quiet', 'True');
  if FPassword <> '' then
    begin
      PwdA := FPassword;
      LF_SetOption('password', PAnsiChar(PwdA));
    end;

  AppA := FAppName;
  DescA := 'zShell remote shell service (' + IntToStr(ZShellProcessID) + ')';
  FApp := LF_CreateApp(PAnsiChar(AppA), PAnsiChar(DescA));
  if FApp = nil then
    begin
      FLastError := 'LF_CreateApp failed';
      Exit;
    end;
  LF_BindApp(FApp);

  RegisterLFApi(FApp, Self, C_ZSHELL_OP_PING, 'zShell ping: service info', @LFCb_Ping);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_SESSION_OPEN, 'zShell session_open: create/resume a session', @LFCb_SessionOpen);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_SUBMIT, 'zShell submit: start a background command', @LFCb_Submit);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_STATUS, 'zShell status: job state', @LFCb_Status);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_RESULT, 'zShell result: job output', @LFCb_Result);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_KILL, 'zShell kill: stop a running job', @LFCb_Kill);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_STDIN, 'zShell stdin: feed process stdin', @LFCb_Stdin);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_STDIN_CLOSE, 'zShell stdin_close: close process stdin', @LFCb_StdinClose);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_JOBS, 'zShell jobs: list jobs in a session', @LFCb_Jobs);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_CLOSE, 'zShell close_session: drop a session', @LFCb_CloseSession);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_GET_FILE, 'zShell get_file: download an output file', @LFCb_GetFile);
  RegisterLFApi(FApp, Self, C_ZSHELL_OP_PUT_FILE, 'zShell put_file: upload an input file', @LFCb_PutFile);

  LF_ResetPrepare;
  ListenA := FListenAddr;
  AdvertA := FAdvertAddr;
  Rc := LF_PrepareService(PAnsiChar(ListenA), PAnsiChar(AdvertA));
  if Rc < 0 then
    begin
      FLastError := 'LF_PrepareService rejected listen address: ' + FListenAddr;
      LF_FreeApp(FApp);
      FApp := nil;
      Exit;
    end;
  // Publish the app's APIs by joining our own service as a client.
  Rc := LF_PrepareClient(PAnsiChar(AdvertA), FApp);
  if Rc < 0 then
    begin
      FLastError := 'LF_PrepareClient rejected advert address: ' + FAdvertAddr;
      LF_FreeApp(FApp);
      FApp := nil;
      Exit;
    end;
  Rc := LF_PrepareDone;
  if Rc <> 1 then
    begin
      FLastError := 'LF_PrepareDone failed';
      try LF_ExitMainThread; except end;
      LF_FreeApp(FApp);
      FApp := nil;
      try LF_Shutdown; except end;
      Exit;
    end;
  ShellLFMeshPrepared := True;
  FStarted := True;
  Result := True;
end;

procedure TShellLFServer.Stop;
begin
  if not FStarted then
    Exit;
  FStarted := False;
  try
    LF_ExitMainThread;
  except
  end;
  if FApp <> nil then
    begin
      try
        LF_FreeApp(FApp);
      except
      end;
      FApp := nil;
    end;
  try
    LF_Shutdown;
  except
  end;
  ShellLFMeshPrepared := False;
end;

function TShellLFServer.PeerAvailable(const PeerApp: string): Boolean;
var
  AppA: AnsiString;
begin
  Result := False;
  if not FStarted then
    Exit;
  AppA := Trim(PeerApp);
  if (AppA = '') or (not ShellLFMeshPrepared) then
    Exit;
  Result := LF_CheckApp(PAnsiChar(AppA)) = 1;
end;

function TShellLFServer.SendFileToPeer(const PeerApp, RemotePath: string;
  const Data: TBytes; out Error: string; const SessionID: string;
  TimeoutMS: uint64): Boolean;
var
  Cli: TShellLFClient;
  CallTimeout: uint64;
  Err: string;
begin
  Result := False;
  Error := '';
  if not FStarted then
    begin
      Error := 'lf server not started';
      Exit;
    end;
  if Trim(PeerApp) = '' then
    begin
      Error := 'send to peer: empty peer app name';
      Exit;
    end;
  if TimeoutMS > C_ZSHELL_LF_CALL_TIMEOUT then
    CallTimeout := TimeoutMS
  else
    CallTimeout := C_ZSHELL_LF_CALL_TIMEOUT;
  Cli := TShellLFClient.Create(Trim(PeerApp), FAdvertAddr);
  try
    if not Cli.Connect('', '', TimeoutMS) then
      begin
        Error := Cli.LastError;
        Exit;
      end;
    Result := Cli.PutFile(RemotePath, Data, Err, SessionID, CallTimeout);
    if not Result then
      Error := Err;
  finally
    Cli.Free;
  end;
end;

function TShellLFServer.ReceiveFileFromPeer(const PeerApp, RemotePath: string;
  out Data: TBytes; out Error: string; const SessionID: string;
  TimeoutMS: uint64): Boolean;
var
  Cli: TShellLFClient;
  CallTimeout: uint64;
  Err: string;
begin
  Result := False;
  Data := nil;
  Error := '';
  if not FStarted then
    begin
      Error := 'lf server not started';
      Exit;
    end;
  if Trim(PeerApp) = '' then
    begin
      Error := 'receive from peer: empty peer app name';
      Exit;
    end;
  if TimeoutMS > C_ZSHELL_LF_CALL_TIMEOUT then
    CallTimeout := TimeoutMS
  else
    CallTimeout := C_ZSHELL_LF_CALL_TIMEOUT;
  Cli := TShellLFClient.Create(Trim(PeerApp), FAdvertAddr);
  try
    if not Cli.Connect('', '', TimeoutMS) then
      begin
        Error := Cli.LastError;
        Exit;
      end;
    Result := Cli.GetFile(RemotePath, Data, Err, SessionID, CallTimeout);
    if not Result then
      Error := Err;
  finally
    Cli.Free;
  end;
end;

procedure TShellLFServer.HandleOp(Input, Output: TDataHnd___; const Op: string);
var
  InB, OutB: TBytes;
  InD, OutD: TDFE;
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  if FService = nil then
    Exit;
  try
    InB := HandleToBytes(Input);
    InD := UnpackDFEFromBytes(InB);
    if InD = nil then
      begin
        Resp := NewShellResponse;
        Resp.Error := 'lf: malformed request frame';
      end
    else
      try
        Req := DecodeRequest(InD);
      finally
        DisposeObject(InD);
      end;
    // The API name that was invoked always wins over the payload's op field.
    Req.Op := Op;
    // Never park a LingoFuse worker thread on a long poll; clients poll.
    if Op = C_ZSHELL_OP_RESULT then
      Req.WaitMS := 0;
    Resp := FService.HandleRequest(Req);
    OutD := EncodeResponse(Resp);
    try
      OutB := PackDFEToBytes(OutD);
    finally
      DisposeObject(OutD);
    end;
    BytesToHandle(Output, OutB);
    AtomInc(FCallCount);
  except
    on E: Exception do
      begin
        try
          Resp := NewShellResponse;
          Resp.Error := 'lf handler exception: ' + E.Message;
          OutD := EncodeResponse(Resp);
          OutB := PackDFEToBytes(OutD);
          DisposeObject(OutD);
          BytesToHandle(Output, OutB);
        except
        end;
      end;
  end;
end;

{ TShellLFClient }

constructor TShellLFClient.Create(const AAppName: string; const AEndpoint: string);
begin
  inherited Create;
  FLock := TCritical.Create('zShell.LFClient');
  FAppName := Trim(AAppName);
  if FAppName = '' then
    FAppName := C_ZSHELL_LF_APP_DEFAULT;
  FEndpoint := Trim(AEndpoint);
  if FEndpoint = '' then
    FEndpoint := C_ZSHELL_LF_ADDR_DEFAULT;
  FPassword := '';
  FActive := False;
  FAttached := False;
  FLastError := '';
  FCallCount := 0;
  FLocalAppName := '';
  FLocalDir := '';
  FLocalApp := nil;
  FLocalService := nil;
  FOwnsLocalService := False;
  FLocalActive := False;
  FLocalCallCount := 0;
end;

destructor TShellLFClient.Destroy;
begin
  Disconnect;
  TeardownLocalApp;
  DisposeObjectAndNil(FLock);
  inherited Destroy;
end;

function TShellLFClient.EnableLocalApp(const AAppName: string;
  const ALocalDir: string): Boolean;
begin
  FLocalAppName := Trim(AAppName);
  FLocalDir := Trim(ALocalDir);
  Result := True;
end;

procedure TShellLFClient.SetupLocalApp;
var
  AppA, DescA, OpA, DescA2: AnsiString;
begin
  FLocalApp := nil;
  FLocalActive := False;
  // Reusing an existing in-process mesh cannot bind a second app.
  if FAttached or (FLocalAppName = '') then
    Exit;
  if FLocalService = nil then
    begin
      FLocalService := TShellService.Create('zshell-lf-local');
      FOwnsLocalService := True;
      if FLocalDir <> '' then
        FLocalService.OpenSession('default', ExpandFileName(FLocalDir));
    end;
  AppA := FLocalAppName;
  DescA := 'zShell reverse file endpoint (' + IntToStr(ZShellProcessID) + ')';
  FLocalApp := LF_CreateApp(PAnsiChar(AppA), PAnsiChar(DescA));
  if FLocalApp = nil then
    Exit;
  OpA := C_ZSHELL_OP_PING;
  DescA2 := 'zShell ping: local file endpoint info';
  LF_RegisterCall(FLocalApp, PAnsiChar(OpA), PAnsiChar(DescA2), Self, @LFCb_LocalPing);
  OpA := C_ZSHELL_OP_GET_FILE;
  DescA2 := 'zShell get_file: send a local file to a peer';
  LF_RegisterCall(FLocalApp, PAnsiChar(OpA), PAnsiChar(DescA2), Self, @LFCb_LocalGetFile);
  OpA := C_ZSHELL_OP_PUT_FILE;
  DescA2 := 'zShell put_file: receive a file from a peer';
  LF_RegisterCall(FLocalApp, PAnsiChar(OpA), PAnsiChar(DescA2), Self, @LFCb_LocalPutFile);
end;

procedure TShellLFClient.TeardownLocalApp;
begin
  FLocalActive := False;
  if FLocalApp <> nil then
    begin
      try
        LF_FreeApp(FLocalApp);
      except
      end;
      FLocalApp := nil;
    end;
  if FOwnsLocalService and (FLocalService <> nil) then
    begin
      FLocalService.Free;
      FLocalService := nil;
      FOwnsLocalService := False;
    end;
end;

procedure TShellLFClient.HandleLocalOp(Input, Output: TDataHnd___; const Op: string);
var
  InB, OutB: TBytes;
  InD, OutD: TDFE;
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  if FLocalService = nil then
    Exit;
  try
    InB := HandleToBytes(Input);
    InD := UnpackDFEFromBytes(InB);
    if InD = nil then
      begin
        Resp := NewShellResponse;
        Resp.Error := 'lf: malformed request frame';
      end
    else
      try
        Req := DecodeRequest(InD);
      finally
        DisposeObject(InD);
      end;
    Req.Op := Op;
    Resp := FLocalService.HandleRequest(Req);
    OutD := EncodeResponse(Resp);
    try
      OutB := PackDFEToBytes(OutD);
    finally
      DisposeObject(OutD);
    end;
    BytesToHandle(Output, OutB);
    AtomInc(FLocalCallCount);
  except
    on E: Exception do
      begin
        try
          Resp := NewShellResponse;
          Resp.Error := 'lf local handler exception: ' + E.Message;
          OutD := EncodeResponse(Resp);
          OutB := PackDFEToBytes(OutD);
          DisposeObject(OutD);
          BytesToHandle(Output, OutB);
        except
        end;
      end;
  end;
end;

function TShellLFClient.Connect(const AEndpoint, APassword: string; TimeoutMS: Integer): Boolean;
var
  EndA, AppA, PwdA: AnsiString;
  Rc: Integer;
  Tk: TTimeTick;
begin
  Result := False;
  FLastError := '';
  FLock.Acquire;
  try
    if FActive then
      Exit(True);
    if Trim(AEndpoint) <> '' then
      FEndpoint := Trim(AEndpoint);
    FPassword := APassword;
    FAttached := ShellLFMeshPrepared;
    if not FAttached then
      begin
        LF_SetOption('ConsoleOutput', 'False');
        LF_SetOption('Quiet', 'True');
        if FPassword <> '' then
          begin
            PwdA := FPassword;
            LF_SetOption('password', PAnsiChar(PwdA));
          end;
        LF_ResetPrepare;
        EndA := FEndpoint;
        SetupLocalApp;
        Rc := LF_PrepareClient(PAnsiChar(EndA), FLocalApp);
        if Rc < 0 then
          begin
            TeardownLocalApp;
            FLastError := 'LF_PrepareClient rejected endpoint: ' + FEndpoint;
            Exit;
          end;
        Rc := LF_PrepareDone;
        if Rc <> 1 then
          begin
            FLastError := 'LF_PrepareDone failed: ' + FEndpoint;
            try LF_ExitMainThread; except end;
            TeardownLocalApp;
            try LF_Shutdown; except end;
            Exit;
          end;
        FLocalActive := FLocalApp <> nil;
        ShellLFMeshPrepared := True;
      end;
    AppA := FAppName;
    Tk := GetTimeTick;
    while (GetTimeTick - Tk) < TTimeTick(TimeoutMS) do
      begin
        if LF_CheckApp(PAnsiChar(AppA)) = 1 then
          begin
            FActive := True;
            FLastError := '';
            Exit(True);
          end;
        Sleep(25);
      end;
    FLastError := 'zShell app "' + FAppName + '" not found on ' + FEndpoint;
    if not FAttached then
      begin
        try LF_ExitMainThread; except end;
        TeardownLocalApp;
        try LF_Shutdown; except end;
        ShellLFMeshPrepared := False;
      end;
  finally
    FLock.Release;
  end;
end;

procedure TShellLFClient.Disconnect;
begin
  FLock.Acquire;
  try
    if not FActive then
      Exit;
    FActive := False;
    // When the mesh is owned by an in-process TShellLFServer, leave it alone.
    if FAttached then
      Exit;
    try LF_ExitMainThread; except end;
    TeardownLocalApp;
    try LF_Shutdown; except end;
    ShellLFMeshPrepared := False;
  finally
    FLock.Release;
  end;
end;

function TShellLFClient.Connected: Boolean;
begin
  Result := FActive;
end;

function TShellLFClient.Call(const Req: TShellRequest; TimeoutMS: uint64): TShellResponse;
var
  InD, OutD: TDFE;
  InB, OutB: TBytes;
  H, Res: TDataHnd___;
  OpA, AppA: AnsiString;
begin
  Result := NewShellResponse;
  if not FActive then
    begin
      Result.Error := 'lf client not connected';
      Exit;
    end;
  if Trim(Req.Op) = '' then
    begin
      Result.Error := 'lf call: empty op';
      Exit;
    end;
  InD := EncodeRequest(Req);
  try
    InB := PackDFEToBytes(InD);
  finally
    DisposeObject(InD);
  end;
  OpA := Req.Op;
  AppA := FAppName;
  H := LF_CreateData(PAnsiChar(OpA));
  if H = nil then
    begin
      Result.Error := 'LF_CreateData failed for op: ' + Req.Op;
      Exit;
    end;
  try
    BytesToHandle(H, InB);
    Res := LF_Call(PAnsiChar(AppA), H, TimeoutMS);
    if Res = nil then
      begin
        Result.Error := 'lf call failed or timed out: ' + Req.Op;
        Exit;
      end;
    try
      OutB := HandleToBytes(Res);
    finally
      LF_FreeData(Res);
    end;
  finally
    LF_FreeData(H);
  end;
  OutD := UnpackDFEFromBytes(OutB);
  if OutD = nil then
    begin
      Result.Error := 'lf: malformed or empty response frame';
      Exit;
    end;
  try
    Result := DecodeResponse(OutD);
  finally
    DisposeObject(OutD);
  end;
  AtomInc(FCallCount);
end;

function TShellLFClient.Ping(out ServerInfo: string; TimeoutMS: uint64): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  ServerInfo := '';
  Req := NewShellRequest(C_ZSHELL_OP_PING);
  Resp := Call(Req, TimeoutMS);
  Result := Resp.Ok;
  if Result then
    ServerInfo := Resp.Text
  else
    ServerInfo := Resp.Error;
end;

function TShellLFClient.GetFile(const RemotePath: string; out Data: TBytes;
  out Error: string; const SessionID: string; TimeoutMS: uint64): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  Data := nil;
  Error := '';
  Req := NewShellRequest(C_ZSHELL_OP_GET_FILE);
  Req.SessionID := SessionID;
  Req.Name := RemotePath;
  Resp := Call(Req, TimeoutMS);
  Result := Resp.Ok;
  if Result then
    Data := Resp.Payload
  else
    Error := Resp.Error;
end;

function TShellLFClient.PutFile(const RemotePath: string; const Data: TBytes;
  out Error: string; const SessionID: string; TimeoutMS: uint64): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  Error := '';
  Req := NewShellRequest(C_ZSHELL_OP_PUT_FILE);
  Req.SessionID := SessionID;
  Req.Name := RemotePath;
  Req.Payload := Data;
  Resp := Call(Req, TimeoutMS);
  Result := Resp.Ok;
  if not Result then
    Error := Resp.Error;
end;

end.