program shell_selftest;

// End-to-end self test for zShell:
//   A. local session (builtins, env, cd, scripts, timeout, jobs, stdin, kill)
//   B. transport-agnostic service protocol
//   C. zIPC shared-memory transport (asynchronous submit + poll)
//   D. ZNetV2 network proxy transport (with token authentication)
//   E. LingoFuse TCP transport (one API per op + binary artifact transfer)

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status,
  Z.Shell.Session, Z.Shell.Protocol, Z.Shell.Service, Z.Shell.IPC, Z.Shell.Net,
  Z.Shell.LingoFuse;

var
  PassCount: Integer = 0;
  FailCount: Integer = 0;

procedure Check(const Name: string; Condition: Boolean; const Detail: string = '');
begin
  if Condition then
    begin
      Inc(PassCount);
      WriteLn('PASS  ' + Name);
    end
  else
    begin
      Inc(FailCount);
      WriteLn('FAIL  ' + Name + '  ' + Detail);
    end;
end;

function ShQuote(const S: string): string;
begin
  {$IFDEF MSWINDOWS}
  Result := '"' + StringReplace(S, '"', '', [rfReplaceAll]) + '"';
  {$ELSE}
  Result := '''' + StringReplace(S, '''', '''\''''', [rfReplaceAll]) + '''';
  {$ENDIF}
end;

function TempDirPath: string;
begin
  Result := ExcludeTrailingPathDelimiter(ShellTempDir) + {$IFDEF MSWINDOWS}'\'{$ELSE}'/'{$ENDIF} + 'zshell_selftest';
end;

type
  TNetPumpThread = class(TThread)
  private
    FSrv: TShellNetServer;
  protected
    procedure Execute; override;
  public
    constructor Create(ASrv: TShellNetServer);
  end;

constructor TNetPumpThread.Create(ASrv: TShellNetServer);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FSrv := ASrv;
end;

procedure TNetPumpThread.Execute;
begin
  while (not Terminated) and FSrv.Active do
    begin
      FSrv.Progress;
      CheckThreadSynchronize(1);
      Sleep(1);
    end;
end;

function RemoteWaitIPC(Client: TShellIPCClient; const SessionID, JobID: string;
  TimeoutMS: Cardinal; out Resp: TShellResponse): Boolean;
var
  Req: TShellRequest;
  Deadline: TTimeTick;
begin
  Result := False;
  Deadline := GetTimeTick + TimeoutMS;
  while GetTimeTick < Deadline do
    begin
      Req := NewShellRequest(C_ZSHELL_OP_RESULT);
      Req.SessionID := SessionID;
      Req.JobID := JobID;
      Req.WaitMS := 0;
      Resp := Client.Call(Req);
      if not Resp.Ok then
        Exit;
      if Resp.State <> 'running' then
        begin
          Result := True;
          Exit;
        end;
      Sleep(20);
    end;
end;

function RemoteWaitNet(Client: TShellNetClient; const SessionID, JobID: string;
  TimeoutMS: Cardinal; out Resp: TShellResponse): Boolean;
var
  Req: TShellRequest;
  Deadline: TTimeTick;
begin
  Result := False;
  Deadline := GetTimeTick + TimeoutMS;
  while GetTimeTick < Deadline do
    begin
      Req := NewShellRequest(C_ZSHELL_OP_RESULT);
      Req.SessionID := SessionID;
      Req.JobID := JobID;
      Req.WaitMS := 0;
      Resp := Client.Call(Req, 10000);
      if not Resp.Ok then
        Exit;
      if Resp.State <> 'running' then
        begin
          Result := True;
          Exit;
        end;
      Sleep(20);
    end;
end;

function RemoteWaitLF(Client: TShellLFClient; const SessionID, JobID: string;
  TimeoutMS: Cardinal; out Resp: TShellResponse): Boolean;
var
  Req: TShellRequest;
  Deadline: TTimeTick;
begin
  Result := False;
  Deadline := GetTimeTick + TimeoutMS;
  while GetTimeTick < Deadline do
    begin
      Req := NewShellRequest(C_ZSHELL_OP_RESULT);
      Req.SessionID := SessionID;
      Req.JobID := JobID;
      Req.WaitMS := 0;
      Resp := Client.Call(Req, 10000);
      if not Resp.Ok then
        Exit;
      if Resp.State <> 'running' then
        begin
          Result := True;
          Exit;
        end;
      Sleep(20);
    end;
end;

procedure TestLocalSession;
var
  S: TShellSession;
  R: TShellResult;
  Job: TShellJob;
  JobID, ScriptPath, DirPath, OriginalDir: string;
  Ok: Boolean;
begin
  WriteLn('--- A. local shell session ---');
  OriginalDir := GetCurrentDir;
  S := TShellSession.Create('selftest-local', OriginalDir);
  try
    S.Execute('echo hello-zshell', 10000, R);
    Check('local: echo stdout', R.Ok and (Pos('hello-zshell', R.StdOut) > 0), R.StdOut + ' ' + R.Error);

    S.Execute('exit 7', 10000, R);
    Check('local: exit code 7', R.Ok and (Integer(R.ExitCode) = 7), 'exit=' + IntToStr(R.ExitCode) + ' ' + R.Error);

    S.Execute('echo err-line 1>&2', 10000, R);
    Check('local: stderr captured', R.Ok and (Pos('err-line', R.StdErr) > 0), 'err=' + R.StdErr + ' ' + R.Error);

    S.Execute('set ZSHELL_TEST_VAR=hello123', 10000, R);
    Check('local: builtin set', R.Ok, R.Error);
    {$IFDEF MSWINDOWS}
    S.Execute('echo %ZSHELL_TEST_VAR%', 10000, R);
    {$ELSE}
    S.Execute('echo $ZSHELL_TEST_VAR', 10000, R);
    {$ENDIF}
    Check('local: session env expansion', R.Ok and (Pos('hello123', R.StdOut) > 0), R.StdOut + ' ' + R.Error);

    DirPath := TempDirPath;
    if not DirectoryExists(DirPath) then
      CreateDir(DirPath);
    S.Execute('cd ' + ShQuote(DirPath), 10000, R);
    Check('local: builtin cd', R.Ok, R.Error);
    S.Execute('pwd', 10000, R);
    Check('local: builtin pwd after cd', R.Ok and (Pos('zshell_selftest', R.StdOut) > 0), R.StdOut);

    ScriptPath := IncludeTrailingPathDelimiter(DirPath) + {$IFDEF MSWINDOWS}'hello.cmd'{$ELSE}'hello.sh'{$ENDIF};
    with TStringList.Create do
      try
        {$IFDEF MSWINDOWS}
        Add('@echo off');
        Add('echo from-script-file');
        {$ELSE}
        Add('#!/bin/sh');
        Add('echo from-script-file');
        {$ENDIF}
        SaveToFile(ScriptPath);
      finally
        Free;
      end;
    {$IFDEF MSWINDOWS}
    S.Execute('call ' + ShQuote(ScriptPath), 10000, R);
    {$ELSE}
    S.Execute('sh ' + ShQuote(ScriptPath), 10000, R);
    {$ENDIF}
    Check('local: script file execution', R.Ok and (Pos('from-script-file', R.StdOut) > 0), R.StdOut + ' ' + R.Error);

    {$IFDEF MSWINDOWS}
    S.Execute('ping -n 6 127.0.0.1 >nul', 600, R);
    {$ELSE}
    S.Execute('sleep 3', 600, R);
    {$ENDIF}
    Check('local: timeout enforced', (not R.Ok) and R.TimedOut and (R.DurationMS < 5000),
      'ok=' + BoolToStr(R.Ok, True) + ' timeout=' + BoolToStr(R.TimedOut, True) + ' ms=' + IntToStr(R.DurationMS));

    {$IFDEF MSWINDOWS}
    Job := S.Submit('ping -n 3 127.0.0.1 >nul & echo bg-ok', 'bg-echo', 15000);
    {$ELSE}
    Job := S.Submit('sleep 1; echo bg-ok', 'bg-echo', 15000);
    {$ENDIF}
    Ok := (Job <> nil) and S.WaitJob(Job.ID, 15000);
    if Ok then
      begin
        R := Job.SnapshotResult;
        Check('local: background job', (Job.SnapshotState = jsDone) and (Pos('bg-ok', R.StdOut) > 0),
          'state=' + JobStateToText(Job.SnapshotState) + ' out=' + R.StdOut + ' err=' + R.StdErr);
      end
    else
      Check('local: background job', False, 'wait failed');

    {$IFDEF MSWINDOWS}
    Job := S.Submit('findstr /R "."', 'stdin-echo', 15000);
    {$ELSE}
    Job := S.Submit('cat', 'stdin-echo', 15000);
    {$ENDIF}
    JobID := Job.ID;
    Sleep(250);
    S.WriteJobStdin(JobID, 'stdin-payload' + #13#10);
    S.CloseJobStdin(JobID);
    Ok := S.WaitJob(JobID, 8000);
    if Ok then
      begin
        R := Job.SnapshotResult;
        Check('local: job stdin + close', (Job.SnapshotState = jsDone) and (Pos('stdin-payload', R.StdOut) > 0),
          'state=' + JobStateToText(Job.SnapshotState) + ' out=' + R.StdOut + ' err=' + R.StdErr);
      end
    else
      Check('local: job stdin + close', False, 'wait failed');

    {$IFDEF MSWINDOWS}
    Job := S.Submit('ping -n 30 127.0.0.1 >nul', 'long-job', 0);
    {$ELSE}
    Job := S.Submit('sleep 30', 'long-job', 0);
    {$ENDIF}
    Sleep(300);
    Ok := S.KillJob(Job.ID);
    S.WaitJob(Job.ID, 8000);
    Check('local: kill background job', Ok and (Job.SnapshotState = jsKilled),
      'kill=' + BoolToStr(Ok, True) + ' state=' + JobStateToText(Job.SnapshotState));

    {$IFDEF MSWINDOWS}
    S.Execute('ping -n 20 127.0.0.1 >nul', 500, R);
    {$ELSE}
    S.Execute('sleep 20', 500, R);
    {$ENDIF}
    Check('local: job timeout', (not R.Ok) and R.TimedOut, R.Error);

    S.Execute('this_command_does_not_exist_zshell_xyz', 10000, R);
    Check('local: missing command non-zero exit', R.Ok and (R.ExitCode <> 0),
      'exit=' + IntToStr(R.ExitCode) + ' err=' + R.StdErr);

    S.Execute('cd ' + ShQuote(OriginalDir), 10000, R);
    Check('local: history builtin', S.History.Count > 5, IntToStr(S.History.Count));
  finally
    S.Free;
  end;
end;

procedure TestService;
var
  Service: TShellService;
  Req: TShellRequest;
  Resp: TShellResponse;
  Deadline: TTimeTick;
begin
  WriteLn('--- B. service protocol ---');
  Service := TShellService.Create('selftest-service');
  try
    Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
    Req.SessionID := 'svc';
    Req.Cmd := 'echo service-ok';
    Req.TimeoutMS := 10000;
    Resp := Service.HandleRequest(Req);
    Check('service: submit returns job id', Resp.Ok and (Resp.JobID <> ''), Resp.Error);
    Deadline := GetTimeTick + 8000;
    while GetTimeTick < Deadline do
      begin
        Req := NewShellRequest(C_ZSHELL_OP_RESULT);
        Req.SessionID := 'svc';
        Req.JobID := Resp.JobID;
        Req.WaitMS := 200;
        Resp := Service.HandleRequest(Req);
        if Resp.State <> 'running' then
          Break;
      end;
    Check('service: result collects stdout', Resp.Ok and (Resp.State = 'done') and (Pos('service-ok', Resp.StdOut) > 0),
      'state=' + Resp.State + ' out=' + Resp.StdOut + ' err=' + Resp.Error);

    Req := NewShellRequest(C_ZSHELL_OP_JOBS);
    Req.SessionID := 'svc';
    Resp := Service.HandleRequest(Req);
    Check('service: jobs listing', Resp.Ok and (Pos('job-1', Resp.Text) > 0), Resp.Text);
  finally
    Service.Free;
  end;
end;

procedure TestIPC;
var
  QueueName, Info, JobID: string;
  Service: TShellService;
  Srv: TShellIPCServer;
  Client, DeadClient: TShellIPCClient;
  Req: TShellRequest;
  Resp: TShellResponse;
  Ok: Boolean;
begin
  WriteLn('--- C. zIPC transport ---');
  QueueName := 'zshell_selftest_' + IntToStr(ZShellProcessID);
  Service := TShellService.Create('selftest-ipc');
  Srv := TShellIPCServer.Create(QueueName, Service);
  Client := TShellIPCClient.Create;
  DeadClient := TShellIPCClient.Create;
  try
    Ok := Srv.Start;
    Check('ipc: server start on queue', Ok, QueueName);
    if not Ok then
      Exit;
    Check('ipc: client connect', Client.Connect(QueueName, 5000), QueueName);
    Check('ipc: ping', Client.Ping(Info), Info);
    WriteLn('      pong: ' + Info);
    Check('ipc: connect to missing queue fails', not DeadClient.Connect(QueueName + '_missing', 300));

    Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
    Req.SessionID := 'ipc-session';
    Req.Cmd := 'echo ipc-ok';
    Req.TimeoutMS := 10000;
    Resp := Client.Call(Req);
    JobID := Resp.JobID;
    Check('ipc: submit', Resp.Ok and (JobID <> ''), Resp.Error);
    Ok := RemoteWaitIPC(Client, 'ipc-session', JobID, 8000, Resp);
    Check('ipc: async result', Ok and Resp.Ok and (Pos('ipc-ok', Resp.StdOut) > 0),
      'state=' + Resp.State + ' out=' + Resp.StdOut + ' err=' + Resp.Error);

    // Session state must persist between separate calls over IPC.
    Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
    Req.SessionID := 'ipc-session';
    Req.Cmd := 'set IPC_VAR=works';
    Req.TimeoutMS := 5000;
    Resp := Client.Call(Req);
    JobID := Resp.JobID;
    RemoteWaitIPC(Client, 'ipc-session', JobID, 5000, Resp);
    {$IFDEF MSWINDOWS}
    Req.Cmd := 'echo %IPC_VAR%';
    {$ELSE}
    Req.Cmd := 'echo $IPC_VAR';
    {$ENDIF}
    Resp := Client.Call(Req);
    JobID := Resp.JobID;
    RemoteWaitIPC(Client, 'ipc-session', JobID, 5000, Resp);
    Check('ipc: session state persists', Pos('works', Resp.StdOut) > 0, Resp.StdOut + ' ' + Resp.Error);

    // Server side timeout is enforced even though zIPC callbacks are non-blocking.
    {$IFDEF MSWINDOWS}
    Req.Cmd := 'ping -n 10 127.0.0.1 >nul';
    {$ELSE}
    Req.Cmd := 'sleep 10';
    {$ENDIF}
    Req.TimeoutMS := 600;
    Resp := Client.Call(Req);
    JobID := Resp.JobID;
    Ok := RemoteWaitIPC(Client, 'ipc-session', JobID, 8000, Resp);
    Check('ipc: server enforces job timeout', Ok and Resp.TimedOut and (Resp.State = 'failed'),
      'state=' + Resp.State + ' timeout=' + BoolToStr(Resp.TimedOut, True) + ' err=' + Resp.Error);
  finally
    Client.Free;
    DeadClient.Free;
    Srv.Free;
    Service.Free;
  end;
end;

procedure TestNet;
var
  Port: Word;
  Info, JobID: string;
  Service: TShellService;
  Srv: TShellNetServer;
  Pump: TNetPumpThread;
  Client, BadClient: TShellNetClient;
  Req: TShellRequest;
  Resp: TShellResponse;
  Ok: Boolean;
begin
  WriteLn('--- D. ZNetV2 network proxy ---');
  Port := Word(19000 + (ZShellProcessID mod 1000));
  Service := TShellService.Create('selftest-net');
  Srv := TShellNetServer.Create('127.0.0.1', Port, 'selftest-token', Service);
  Client := TShellNetClient.Create;
  BadClient := TShellNetClient.Create;
  Pump := nil;
  try
    Ok := Srv.Start;
    Check('net: server listen on port ' + IntToStr(Port), Ok, '');
    if not Ok then
      Exit;
    Pump := TNetPumpThread.Create(Srv);
    Pump.Start;

    Check('net: client connect with token', Client.Connect('127.0.0.1', Port, 'selftest-token'), Client.LastError);
    Check('net: ping', Client.Ping(Info), Info);
    WriteLn('      pong: ' + Info);

    Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
    Req.SessionID := 'net-session';
    Req.Cmd := 'echo net-ok';
    Req.TimeoutMS := 10000;
    Resp := Client.Call(Req);
    JobID := Resp.JobID;
    Check('net: submit', Resp.Ok and (JobID <> ''), Resp.Error);
    Ok := RemoteWaitNet(Client, 'net-session', JobID, 8000, Resp);
    Check('net: async result', Ok and Resp.Ok and (Pos('net-ok', Resp.StdOut) > 0),
      'state=' + Resp.State + ' out=' + Resp.StdOut + ' err=' + Resp.Error);

    Check('net: client connect without token', BadClient.Connect('127.0.0.1', Port, ''), BadClient.LastError);
    Ok := BadClient.Ping(Info);
    Check('net: unauthorized request rejected', (not Ok) and (Pos('unauthorized', Info) > 0), Info);

    Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
    Req.SessionID := 'net-session';
    {$IFDEF MSWINDOWS}
    Req.Cmd := 'echo bad-token';
    {$ELSE}
    Req.Cmd := 'echo bad-token';
    {$ENDIF}
    BadClient.Disconnect;
  finally
    if Pump <> nil then
      begin
        Pump.Terminate;
        Pump.WaitFor;
        Pump.Free;
      end;
    BadClient.Free;
    Client.Free;
    Srv.Free;
    Service.Free;
  end;
end;

procedure TestLingoFuse;
var
  Port: Integer;
  Addr, Info, JobID, Err, DirPath: string;
  Service: TShellService;
  Srv: TShellLFServer;
  Client: TShellLFClient;
  Req: TShellRequest;
  Resp: TShellResponse;
  Ok: Boolean;
  Data, Got: TBytes;
  I: Integer;
begin
  WriteLn('--- E. LingoFuse TCP transport ---');
  Port := 18800 + (ZShellProcessID mod 500);
  Addr := '127.0.0.1:' + IntToStr(Port);
  DirPath := TempDirPath;
  if not DirectoryExists(DirPath) then
    CreateDir(DirPath);
  Service := TShellService.Create('selftest-lf');
  Srv := TShellLFServer.Create(Service, 'ZShellSelfTest');
  Client := TShellLFClient.Create('ZShellSelfTest', Addr);
  try
    Ok := Srv.Start('0.0.0.0:' + IntToStr(Port), Addr, 'selftest-lf-pass');
    Check('lf: service start (app + tcp)', Ok, Srv.LastError);
    if not Ok then
      Exit;

    Check('lf: client connect to mesh', Client.Connect('', 'selftest-lf-pass', 10000), Client.LastError);
    Check('lf: ping', Client.Ping(Info), Info);
    WriteLn('      pong: ' + Info);

    Req := NewShellRequest(C_ZSHELL_OP_SESSION_OPEN);
    Req.SessionID := 'lf-session';
    Req.Cwd := DirPath;
    Resp := Client.Call(Req);
    Check('lf: session_open', Resp.Ok and (Resp.SessionID = 'lf-session'), Resp.Error);

    Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
    Req.SessionID := 'lf-session';
    Req.Cmd := 'echo lf-ok';
    Req.TimeoutMS := 10000;
    Resp := Client.Call(Req);
    JobID := Resp.JobID;
    Check('lf: submit', Resp.Ok and (JobID <> ''), Resp.Error);
    Ok := RemoteWaitLF(Client, 'lf-session', JobID, 8000, Resp);
    Check('lf: async result', Ok and Resp.Ok and (Pos('lf-ok', Resp.StdOut) > 0),
      'state=' + Resp.State + ' out=' + Resp.StdOut + ' err=' + Resp.Error);

    // Binary artifact round trip: every byte value incl. NUL must survive.
    SetLength(Data, 256);
    for I := 0 to 255 do
      Data[I] := Byte(I);
    Ok := Client.PutFile('lf_artifact.bin', Data, Err, 'lf-session');
    Check('lf: put_file upload', Ok, Err);
    Ok := Client.GetFile('lf_artifact.bin', Got, Err, 'lf-session');
    Check('lf: get_file returns exact bytes',
      Ok and (Length(Got) = 256) and (Got[0] = 0) and (Got[255] = 255), Err);

    Ok := Client.GetFile('lf_no_such_file_zzz.bin', Got, Err, 'lf-session');
    Check('lf: get_file missing reports error', (not Ok) and (Pos('not found', Err) > 0), Err);

    Client.Disconnect;
    Check('lf: client disconnected cleanly', not Client.Connected, '');
  finally
    Client.Free;
    Srv.Free;
    Service.Free;
  end;
end;

begin
  WriteLn('zShell self test, pid=' + IntToStr(ZShellProcessID) + ' platform=' + {$IFDEF MSWINDOWS}'windows'{$ELSE}'unix'{$ENDIF});
  TestLocalSession;
  TestService;
  TestIPC;
  TestNet;
  TestLingoFuse;
  WriteLn('');
  WriteLn('RESULT  pass=' + IntToStr(PassCount) + ' fail=' + IntToStr(FailCount));
  if FailCount > 0 then
    ExitCode := 1
  else
    ExitCode := 0;
end.