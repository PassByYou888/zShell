program net_shell_server;

// zShell remote shell server over ZNetV2 (CrossSocket backend on FPC).
// Acts as a network proxy: remote clients send shell requests, the server
// executes them locally in stateful sessions and returns stdout/stderr/exit.

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session, Z.Shell.Service, Z.Shell.Net;

procedure Usage;
begin
  WriteLn('zShell remote shell server (ZNetV2)');
  WriteLn('  net_shell_server [--host 0.0.0.0] [--port 9840] [--token secret] [--cwd dir] [--run-ms 0]');
end;

var
  I, Port: Integer;
  Arg, Host, Token, WorkDir, DisplayDir: string;
  RunMS: Int64;
  Service: TShellService;
  Srv: TShellNetServer;
  StartTick: TTimeTick;
begin
  Host := '0.0.0.0';
  Port := 9840;
  Token := '';
  WorkDir := '';
  RunMS := 0;
  I := 1;
  while I <= ParamCount do
    begin
      Arg := ParamStr(I);
      if (Arg = '--host') and (I < ParamCount) then begin Inc(I); Host := ParamStr(I); end
      else if (Arg = '--port') and (I < ParamCount) then begin Inc(I); Port := StrToIntDef(ParamStr(I), 9840); end
      else if (Arg = '--token') and (I < ParamCount) then begin Inc(I); Token := ParamStr(I); end
      else if (Arg = '--cwd') and (I < ParamCount) then begin Inc(I); WorkDir := ParamStr(I); end
      else if (Arg = '--run-ms') and (I < ParamCount) then begin Inc(I); RunMS := StrToInt64Def(ParamStr(I), 0); end
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else begin WriteLn('unknown argument: ' + Arg); Usage; ExitCode := 2; Exit; end;
      Inc(I);
    end;

  Service := TShellService.Create('zshell-net:' + IntToStr(Port));
  if WorkDir <> '' then
    begin
      Service.OpenSession('default', WorkDir);
      DisplayDir := WorkDir;
    end
  else
    DisplayDir := GetCurrentDir;
  Srv := TShellNetServer.Create(Host, Port, Token, Service);
  try
    if not Srv.Start then
      begin
        WriteLn('[error] failed to listen on ' + Host + ':' + IntToStr(Port));
        ExitCode := 1;
        Exit;
      end;
    WriteLn('[ready] zShell remote server listen=' + Host + ':' + IntToStr(Port) +
      ' command="' + Srv.CommandName + '" auth=' + BoolToStr(Token <> '', True) +
      ' pid=' + IntToStr(ZShellProcessID) + ' cwd="' + DisplayDir + '"');
    Flush(Output);
    StartTick := GetTimeTick;
    while Srv.Active do
      begin
        Srv.Progress;
        CheckThreadSynchronize(2);
        Sleep(1);
        if (RunMS > 0) and ((GetTimeTick - StartTick) >= TTimeTick(RunMS)) then
          Break;
      end;
    WriteLn('[stopped] requests=' + IntToStr(Service.RequestCount) + ' sessions=' + IntToStr(Service.SessionCount));
  finally
    Srv.Free;
    Service.Free;
  end;
end.