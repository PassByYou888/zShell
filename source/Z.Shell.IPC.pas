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
unit Z.Shell.IPC;

// zShell over zIPC (local shared-memory RPC).
// The server keeps callbacks non-blocking: requests return immediately with a
// job id, and clients poll "result" until the job finishes.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.DFE, Z.MemoryStream,
  Z.IPC.API, Z.IPC.Helper, Z.Shell.Session, Z.Shell.Protocol, Z.Shell.Service;

type
  TShellIPCServer = class
  private
    FService: TShellService;
    FOwnsService: Boolean;
    FServer: TIPCServer;
    FQueueName: string;
    FHandlerName: string;
    FStarted: Boolean;
  public
    constructor Create(const AQueueName: string = 'zshell'; AService: TShellService = nil);
    destructor Destroy; override;
    function Start: Boolean;
    procedure Stop;
    property Service: TShellService read FService;
    property QueueName: string read FQueueName;
    property HandlerName: string read FHandlerName;
    property Started: Boolean read FStarted;
  end;

  TShellIPCClient = class
  private
    FClient: TIPCClient;
    FQueueName: string;
    FHandlerName: string;
  public
    constructor Create;
    destructor Destroy; override;
    function Connect(const AQueueName: string = 'zshell'; TimeoutMS: Integer = 5000): Boolean;
    procedure Disconnect;
    function IsConnected: Boolean;
    function Call(const Req: TShellRequest): TShellResponse;
    function Ping(out ServerInfo: string): Boolean;
    property QueueName: string read FQueueName;
    property HandlerName: string read FHandlerName;
  end;

implementation

procedure ShellIPCRequestHandler(trigger: Pointer; data: Pointer; size: TSize_t;
  out outData: Pointer; out outSize: TSize_t); cdecl;
var
  Srv: TShellIPCServer;
  InB, OutB: TBytes;
  InD, OutD: TDFE;
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  outData := nil;
  outSize := 0;
  Srv := TShellIPCServer(trigger);
  if (Srv = nil) or (Srv.Service = nil) then
    Exit;
  try
    SetLength(InB, size);
    if size > 0 then
      Move(data^, InB[0], size);
    InD := UnpackDFEFromBytes(InB);
    if InD = nil then
      begin
        Resp := NewShellResponse;
        Resp.Error := 'malformed request frame';
      end
    else
      begin
        try
          Req := DecodeRequest(InD);
        finally
          DisposeObject(InD);
        end;
        // Never block the zIPC callback thread while a job is still running.
        if Req.Op = C_ZSHELL_OP_RESULT then
          Req.WaitMS := 0;
        Resp := Srv.Service.HandleRequest(Req);
      end;
    OutD := EncodeResponse(Resp);
    try
      OutB := PackDFEToBytes(OutD);
    finally
      DisposeObject(OutD);
    end;
    if Length(OutB) > 0 then
      begin
        outData := ipc_alloc(Length(OutB));
        if outData <> nil then
          begin
            Move(OutB[0], outData^, Length(OutB));
            outSize := Length(OutB);
          end;
      end;
  except
    on E: Exception do
      begin
        if outData <> nil then
          begin
            ipc_free(outData);
            outData := nil;
          end;
        outSize := 0;
        try
          Resp := NewShellResponse;
          Resp.Error := 'ipc handler exception: ' + E.Message;
          OutD := EncodeResponse(Resp);
          OutB := PackDFEToBytes(OutD);
          DisposeObject(OutD);
          if Length(OutB) > 0 then
            begin
              outData := ipc_alloc(Length(OutB));
              if outData <> nil then
                begin
                  Move(OutB[0], outData^, Length(OutB));
                  outSize := Length(OutB);
                end;
            end;
        except
        end;
      end;
  end;
end;

{ TShellIPCServer }

constructor TShellIPCServer.Create(const AQueueName: string; AService: TShellService);
begin
  inherited Create;
  FQueueName := AQueueName;
  if FQueueName = '' then
    FQueueName := 'zshell';
  FHandlerName := C_ZSHELL_CMD_IPC_DEFAULT;
  if AService <> nil then
    begin
      FService := AService;
      FOwnsService := False;
    end
  else
    begin
      FService := TShellService.Create('zshell-ipc:' + FQueueName);
      FOwnsService := True;
    end;
  FStarted := False;
end;

destructor TShellIPCServer.Destroy;
begin
  Stop;
  if FServer <> nil then
    begin
      try
        FServer.Free;
      except
      end;
      FServer := nil;
    end;
  if FOwnsService and (FService <> nil) then
    FService.Free;
  inherited Destroy;
end;

function TShellIPCServer.Start: Boolean;
begin
  Result := False;
  if FStarted then
    Exit(True);
  FServer := TIPCServer.Create;
  if not FServer.Start(FQueueName) then
    Exit(False);
  if not FServer.RegisterBinaryHandler(FHandlerName, ShellIPCRequestHandler, Self) then
    begin
      FServer.Stop;
      Exit(False);
    end;
  FStarted := True;
  Result := True;
end;

procedure TShellIPCServer.Stop;
begin
  if FStarted and (FServer <> nil) then
    begin
      try
        FServer.Stop;
      except
      end;
      FStarted := False;
    end;
end;

{ TShellIPCClient }

constructor TShellIPCClient.Create;
begin
  inherited Create;
  FClient := nil;
  FQueueName := '';
  FHandlerName := C_ZSHELL_CMD_IPC_DEFAULT;
end;

destructor TShellIPCClient.Destroy;
begin
  Disconnect;
  if FClient <> nil then
    FreeAndNil(FClient);
  inherited Destroy;
end;

function TShellIPCClient.Connect(const AQueueName: string; TimeoutMS: Integer): Boolean;
begin
  Result := False;
  Disconnect;
  if FClient = nil then
    FClient := TIPCClient.Create;
  FQueueName := AQueueName;
  if FQueueName = '' then
    FQueueName := 'zshell';
  FClient.SetTimeout(TimeoutMS);
  Result := FClient.Connect(FQueueName);
end;

procedure TShellIPCClient.Disconnect;
begin
  if FClient <> nil then
    try
      FClient.Disconnect;
    except
    end;
end;

function TShellIPCClient.IsConnected: Boolean;
begin
  Result := (FClient <> nil) and FClient.IsConnected;
end;

function TShellIPCClient.Call(const Req: TShellRequest): TShellResponse;
var
  InD, OutD: TDFE;
  InB, OutB: TBytes;
  RC: Integer;
begin
  Result := NewShellResponse;
  Result.Error := 'ipc client not connected';
  if (FClient = nil) or (not FClient.IsConnected) then
    Exit;
  InD := EncodeRequest(Req);
  try
    InB := PackDFEToBytes(InD);
  finally
    DisposeObject(InD);
  end;
  OutB := nil;
  RC := FClient.CallBinary(FHandlerName, InB, OutB);
  if RC <> IPC_OK then
    begin
      case RC of
        IPC_ERR_TIMEOUT: Result.Error := 'ipc call timeout';
        IPC_ERR_OPEN: Result.Error := 'ipc queue not open';
        IPC_ERR_NOT_FOUND: Result.Error := 'ipc handler not found: ' + FHandlerName;
      else
        Result.Error := 'ipc call failed, code=' + IntToStr(RC);
      end;
      Exit;
    end;
  OutD := UnpackDFEFromBytes(OutB);
  if OutD = nil then
    begin
      Result.Error := 'malformed response frame';
      Exit;
    end;
  try
    Result := DecodeResponse(OutD);
  finally
    DisposeObject(OutD);
  end;
end;

function TShellIPCClient.Ping(out ServerInfo: string): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  ServerInfo := '';
  Req := NewShellRequest(C_ZSHELL_OP_PING);
  Resp := Call(Req);
  Result := Resp.Ok;
  if Result then
    ServerInfo := Resp.Text
  else
    ServerInfo := Resp.Error;
end;

end.