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
unit Z.Shell.Net;

// zShell network proxy over ZNetV2 (CrossSocket on FPC, same TPhysicsServer /
// TPhysicsClient abstraction used across the Z family). A remote client sends
// the same TDFE request frames that the local zIPC transport uses.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.DFE, Z.Net, Z.Net.PhysicsIO,
  Z.Shell.Session, Z.Shell.Protocol, Z.Shell.Service;

type
  TShellNetServer = class
  private
    FService: TShellService;
    FOwnsService: Boolean;
    FServer: TPhysicsServer;
    FHost: string;
    FPort: Word;
    FToken: string;
    FCommandName: string;
    FStarted: Boolean;
    procedure DoStreamRequest(Sender: TPeerIO; InData, OutData: TDFE);
  public
    constructor Create(const AHost: string; APort: Word; const AToken: string = '';
      AService: TShellService = nil);
    destructor Destroy; override;
    function Start: Boolean;
    procedure Stop;
    procedure Progress;
    function Active: Boolean;
    property Service: TShellService read FService;
    property Host: string read FHost;
    property Port: Word read FPort;
    property Token: string read FToken;
    property CommandName: string read FCommandName;
    property Started: Boolean read FStarted;
    property Server: TPhysicsServer read FServer;
  end;

  TShellNetClient = class
  private
    FClient: TPhysicsClient;
    FHost: string;
    FPort: Word;
    FToken: string;
    FCommandName: string;
    FLastError: string;
  public
    constructor Create;
    destructor Destroy; override;
    function Connect(const AHost: string; APort: Word; const AToken: string = ''): Boolean;
    procedure Disconnect;
    function Connected: Boolean;
    function Call(const Req: TShellRequest; TimeoutMS: TTimeTick = 15000): TShellResponse;
    function Ping(out ServerInfo: string): Boolean;
    property Host: string read FHost;
    property Port: Word read FPort;
    property Token: string read FToken;
    property LastError: string read FLastError;
  end;

implementation

{ TShellNetServer }

constructor TShellNetServer.Create(const AHost: string; APort: Word; const AToken: string;
  AService: TShellService);
begin
  inherited Create;
  FHost := AHost;
  if FHost = '' then
    FHost := '0.0.0.0';
  FPort := APort;
  FToken := AToken;
  FCommandName := C_ZSHELL_CMD_NET_DEFAULT;
  if AService <> nil then
    begin
      FService := AService;
      FOwnsService := False;
    end
  else
    begin
      FService := TShellService.Create('zshell-net:' + IntToStr(APort));
      FOwnsService := True;
    end;
  FServer := nil;
  FStarted := False;
end;

destructor TShellNetServer.Destroy;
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

function TShellNetServer.Start: Boolean;
var
  Cmd: TCommandStream;
begin
  Result := False;
  if FStarted then
    Exit(True);
  FServer := TPhysicsServer.Create;
  FServer.QuietMode := True;
  if not FServer.StartService(FHost, FPort) then
    begin
      FServer.Free;
      FServer := nil;
      Exit(False);
    end;
  Cmd := FServer.RegisterStream(FCommandName);
  Cmd.OnExecute := DoStreamRequest;
  FStarted := True;
  Result := True;
end;

procedure TShellNetServer.Stop;
begin
  if FStarted and (FServer <> nil) then
    begin
      try
        FServer.StopService;
      except
      end;
      FStarted := False;
    end;
end;

procedure TShellNetServer.Progress;
begin
  if FServer <> nil then
    FServer.Progress;
end;

function TShellNetServer.Active: Boolean;
begin
  Result := FStarted and (FServer <> nil);
end;

procedure TShellNetServer.DoStreamRequest(Sender: TPeerIO; InData, OutData: TDFE);
var
  Req: TShellRequest;
  Resp: TShellResponse;
  OutD: TDFE;
begin
  Req := DecodeRequest(InData);
  if (FToken <> '') and (Req.Auth <> FToken) then
    begin
      Resp := NewShellResponse;
      Resp.Error := 'unauthorized';
    end
  else
    Resp := FService.HandleRequest(Req);
  OutD := EncodeResponse(Resp);
  try
    OutData.Assign(OutD);
  finally
    DisposeObject(OutD);
  end;
end;

{ TShellNetClient }

constructor TShellNetClient.Create;
begin
  inherited Create;
  FClient := nil;
  FHost := '';
  FPort := 0;
  FToken := '';
  FCommandName := C_ZSHELL_CMD_NET_DEFAULT;
  FLastError := '';
end;

destructor TShellNetClient.Destroy;
begin
  Disconnect;
  if FClient <> nil then
    begin
      try
        FClient.Free;
      except
      end;
      FClient := nil;
    end;
  inherited Destroy;
end;

function TShellNetClient.Connect(const AHost: string; APort: Word; const AToken: string): Boolean;
begin
  Result := False;
  FLastError := '';
  Disconnect;
  FHost := AHost;
  FPort := APort;
  FToken := AToken;
  FClient := TPhysicsClient.Create;
  FClient.QuietMode := True;
  try
    Result := FClient.Connect(FHost, FPort);
  except
    on E: Exception do
      begin
        FLastError := E.Message;
        Result := False;
      end;
  end;
  if not Result then
    FLastError := 'connect failed: ' + FHost + ':' + IntToStr(FPort);
end;

procedure TShellNetClient.Disconnect;
begin
  if FClient <> nil then
    begin
      try
        FClient.Disconnect;
      except
      end;
    end;
end;

function TShellNetClient.Connected: Boolean;
begin
  Result := (FClient <> nil) and FClient.Connected;
end;

function TShellNetClient.Call(const Req: TShellRequest; TimeoutMS: TTimeTick): TShellResponse;
var
  InD, ResD: TDFE;
  LocalReq: TShellRequest;
begin
  Result := NewShellResponse;
  if (FClient = nil) or (not FClient.Connected) then
    begin
      Result.Error := 'net client not connected';
      FLastError := Result.Error;
      Exit;
    end;
  LocalReq := Req;
  if (FToken <> '') and (LocalReq.Auth = '') then
    LocalReq.Auth := FToken;
  InD := EncodeRequest(LocalReq);
  ResD := TDFE.Create;
  try
    try
      FClient.WaitSendStreamCmd(FCommandName, InD, ResD, TimeoutMS);
    except
      on E: Exception do
        begin
          Result.Error := 'net call exception: ' + E.Message;
          FLastError := Result.Error;
          Exit;
        end;
    end;
    if ResD.Count = 0 then
      begin
        Result.Error := 'net call timeout or connection lost';
        FLastError := Result.Error;
        Exit;
      end;
    Result := DecodeResponse(ResD);
    if not Result.Ok then
      FLastError := Result.Error;
  finally
    DisposeObject(ResD);
    DisposeObject(InD);
  end;
end;

function TShellNetClient.Ping(out ServerInfo: string): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  ServerInfo := '';
  Req := NewShellRequest(C_ZSHELL_OP_PING);
  Req.Auth := FToken;
  Resp := Call(Req, 5000);
  Result := Resp.Ok;
  if Result then
    ServerInfo := Resp.Text
  else
    begin
      ServerInfo := Resp.Error;
      FLastError := Resp.Error;
    end;
end;

end.