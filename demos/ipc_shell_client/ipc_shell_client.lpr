program ipc_shell_client;

// zShell zIPC client: run commands on a local zShell zIPC daemon and poll the
// asynchronous job result until it finishes.

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session, Z.Shell.Protocol, Z.Shell.IPC;

type
  TRemoteRunner = class
  private
    FClient: TShellIPCClient;
    FSession: string;
    FDefaultTimeout: Cardinal;
  public
    constructor Create(AClient: TShellIPCClient; const ASession: string; ATimeout: Cardinal);
    function Run(const Cmd: string; TimeoutMS: Cardinal; out Resp: TShellResponse): Boolean;
  end;

constructor TRemoteRunner.Create(AClient: TShellIPCClient; const ASession: string; ATimeout: Cardinal);
begin
  inherited Create;
  FClient := AClient;
  FSession := ASession;
  if FSession = '' then
    FSession := 'default';
  FDefaultTimeout := ATimeout;
end;

function TRemoteRunner.Run(const Cmd: string; TimeoutMS: Cardinal; out Resp: TShellResponse): Boolean;
var
  Req: TShellRequest;
  Deadline: TTimeTick;
begin
  Result := False;
  if TimeoutMS = 0 then
    TimeoutMS := FDefaultTimeout;
  Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
  Req.SessionID := FSession;
  Req.Cmd := Cmd;
  Req.TimeoutMS := TimeoutMS;
  Resp := FClient.Call(Req);
  if not Resp.Ok then
    Exit;
  Deadline := GetTimeTick + TTimeTick(TimeoutMS) + 5000;
  while True do
    begin
      Req := NewShellRequest(C_ZSHELL_OP_RESULT);
      Req.SessionID := FSession;
      Req.JobID := Resp.JobID;
      Req.WaitMS := 0;
      Resp := FClient.Call(Req);
      if not Resp.Ok then
        Exit;
      if Resp.State <> 'running' then
        begin
          Result := True;
          Exit;
        end;
      if GetTimeTick >= Deadline then
        begin
          Resp.Ok := False;
          Resp.Error := 'client wait timeout';
          Exit;
        end;
      Sleep(30);
    end;
end;

procedure PrintResp(const Resp: TShellResponse);
begin
  if Resp.StdOut <> '' then
    WriteLn(Resp.StdOut);
  if Resp.StdErr <> '' then
    WriteLn('[stderr] ' + Resp.StdErr);
  if Resp.TimedOut then
    WriteLn('[timeout]');
  if (not Resp.Ok) and (Resp.Error <> '') then
    WriteLn('[error] ' + Resp.Error);
  if Resp.JobID <> '' then
    WriteLn('[job=' + Resp.JobID + ' state=' + Resp.State + ' exit=' + IntToStr(Resp.ExitCode) + ' ms=' + IntToStr(Resp.DurationMS) + ']');
end;

procedure Usage;
begin
  WriteLn('zShell zIPC client');
  WriteLn('  ipc_shell_client [--queue zshell] --ping');
  WriteLn('  ipc_shell_client [--queue zshell] [--session default] [--timeout 60000] --exec "command"');
  WriteLn('  ipc_shell_client [--queue zshell] [--session default] --interactive');
end;

var
  I: Integer;
  Arg, QueueName, SessionID, Cmd, Info: string;
  TimeoutMS: Cardinal;
  Mode: string;
  Client: TShellIPCClient;
  Runner: TRemoteRunner;
  Resp: TShellResponse;
  Line: string;
begin
  QueueName := 'zshell';
  SessionID := 'default';
  TimeoutMS := 60000;
  Cmd := '';
  Mode := '';
  I := 1;
  while I <= ParamCount do
    begin
      Arg := ParamStr(I);
      if (Arg = '--queue') and (I < ParamCount) then begin Inc(I); QueueName := ParamStr(I); end
      else if (Arg = '--session') and (I < ParamCount) then begin Inc(I); SessionID := ParamStr(I); end
      else if (Arg = '--timeout') and (I < ParamCount) then begin Inc(I); TimeoutMS := Cardinal(StrToInt64Def(ParamStr(I), 60000)); end
      else if (Arg = '--exec') and (I < ParamCount) then begin Inc(I); Mode := 'exec'; Cmd := ParamStr(I); end
      else if Arg = '--ping' then Mode := 'ping'
      else if Arg = '--interactive' then Mode := 'interactive'
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else begin WriteLn('unknown argument: ' + Arg); Usage; ExitCode := 2; Exit; end;
      Inc(I);
    end;
  if Mode = '' then
    begin
      Usage;
      ExitCode := 2;
      Exit;
    end;

  Client := TShellIPCClient.Create;
  Runner := nil;
  try
    if not Client.Connect(QueueName, 5000) then
      begin
        WriteLn('[error] cannot connect to zIPC queue "' + QueueName + '"');
        ExitCode := 2;
        Exit;
      end;
    if Mode = 'ping' then
      begin
        if Client.Ping(Info) then
          begin
            WriteLn('[pong] ' + Info);
            ExitCode := 0;
          end
        else
          begin
            WriteLn('[error] ' + Info);
            ExitCode := 1;
          end;
        Exit;
      end;
    Runner := TRemoteRunner.Create(Client, SessionID, TimeoutMS);
    if Mode = 'exec' then
      begin
        if not Runner.Run(Cmd, TimeoutMS, Resp) then
          begin
            PrintResp(Resp);
            ExitCode := 1;
          end
        else
          begin
            PrintResp(Resp);
            if Resp.Ok and (Resp.State = 'done') then
              ExitCode := Integer(Resp.ExitCode)
            else
              ExitCode := 1;
          end;
      end
    else if Mode = 'interactive' then
      begin
        WriteLn('zShell zIPC interactive session "' + SessionID + '" on queue "' + QueueName + '". Type exit or quit to leave.');
        while True do
          begin
            Write('zsh-ipc> ');
            ReadLn(Line);
            Line := Trim(Line);
            if Line = '' then Continue;
            if (Line = 'exit') or (Line = 'quit') then Break;
            if not Runner.Run(Line, TimeoutMS, Resp) then
              PrintResp(Resp)
            else
              PrintResp(Resp);
          end;
      end;
  finally
    Runner.Free;
    Client.Free;
  end;
end.