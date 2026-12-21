program ipc_shell_server;

// zShell zIPC daemon: serves shell jobs to same-machine clients over the
// zIPC shared-memory RPC transport. Requests return job ids immediately and
// clients poll for results, so the zIPC callback thread never blocks.

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session, Z.Shell.Service, Z.Shell.IPC;

procedure Usage;
begin
  WriteLn('zShell zIPC server');
  WriteLn('  ipc_shell_server [--queue zshell] [--cwd dir] [--run-ms 0]');
  WriteLn('  --queue   zIPC queue name (default: zshell)');
  WriteLn('  --cwd     initial working directory for new sessions');
  WriteLn('  --run-ms  auto exit after N milliseconds (0 = run until terminated)');
end;

var
  I: Integer;
  Arg, QueueName, WorkDir, DisplayDir: string;
  RunMS: Int64;
  Service: TShellService;
  Srv: TShellIPCServer;
  StartTick: TTimeTick;
begin
  QueueName := 'zshell';
  WorkDir := '';
  RunMS := 0;
  I := 1;
  while I <= ParamCount do
    begin
      Arg := ParamStr(I);
      if (Arg = '--queue') and (I < ParamCount) then begin Inc(I); QueueName := ParamStr(I); end
      else if (Arg = '--cwd') and (I < ParamCount) then begin Inc(I); WorkDir := ParamStr(I); end
      else if (Arg = '--run-ms') and (I < ParamCount) then begin Inc(I); RunMS := StrToInt64Def(ParamStr(I), 0); end
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else begin WriteLn('unknown argument: ' + Arg); Usage; ExitCode := 2; Exit; end;
      Inc(I);
    end;

  Service := TShellService.Create('zshell-ipc:' + QueueName);
  if WorkDir <> '' then
    begin
      Service.OpenSession('default', WorkDir);
      DisplayDir := WorkDir;
    end
  else
    DisplayDir := GetCurrentDir;;
  Srv := TShellIPCServer.Create(QueueName, Service);
  try
    if not Srv.Start then
      begin
        WriteLn('[error] failed to start zIPC queue "' + QueueName + '" (is another zshell server running?)');
        ExitCode := 1;
        Exit;
      end;
    WriteLn('[ready] zShell zIPC server queue="' + QueueName + '" handler="' + Srv.HandlerName +
      '" pid=' + IntToStr(ZShellProcessID) + ' cwd="' + DisplayDir + '"');
    Flush(Output);
    StartTick := GetTimeTick;
    while Srv.Started do
      begin
        Sleep(20);
        if (RunMS > 0) and ((GetTimeTick - StartTick) >= TTimeTick(RunMS)) then
          Break;
      end;
    WriteLn('[stopped] requests=' + IntToStr(Service.RequestCount) + ' sessions=' + IntToStr(Service.SessionCount));
  finally
    Srv.Free;
    Service.Free;
  end;
end.