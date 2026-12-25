program lf_shell_server;

// zShell remote shell server over LingoFuse (TCP mesh).
// Typical GPU-machine role: no agent runs here, only the shell service. Remote
// agents call the "ZShell" LingoFuse app to run commands and pull artifacts
// back (for example a generated image via the get_file API).

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session, Z.Shell.Service,
  Z.Shell.LingoFuse;

procedure Usage;
begin
  WriteLn('zShell remote shell server (LingoFuse TCP)');
  WriteLn('  lf_shell_server [--app ZShell] [--listen 0.0.0.0:9898] [--advert 127.0.0.1:9898]');
  WriteLn('                  [--password secret] [--cwd dir] [--run-ms 0]');
end;

var
  I: Integer;
  Arg, AppName, ListenAddr, AdvertAddr, Password, WorkDir, DisplayDir: string;
  RunMS: Int64;
  Service: TShellService;
  Srv: TShellLFServer;
  StartTick: TTimeTick;
begin
  AppName := C_ZSHELL_LF_APP_DEFAULT;
  ListenAddr := C_ZSHELL_LF_LISTEN_DEFAULT;
  AdvertAddr := '';
  Password := '';
  WorkDir := '';
  RunMS := 0;
  I := 1;
  while I <= ParamCount do
    begin
      Arg := ParamStr(I);
      if (Arg = '--app') and (I < ParamCount) then begin Inc(I); AppName := ParamStr(I); end
      else if (Arg = '--listen') and (I < ParamCount) then begin Inc(I); ListenAddr := ParamStr(I); end
      else if (Arg = '--advert') and (I < ParamCount) then begin Inc(I); AdvertAddr := ParamStr(I); end
      else if (Arg = '--password') and (I < ParamCount) then begin Inc(I); Password := ParamStr(I); end
      else if (Arg = '--cwd') and (I < ParamCount) then begin Inc(I); WorkDir := ParamStr(I); end
      else if (Arg = '--run-ms') and (I < ParamCount) then begin Inc(I); RunMS := StrToInt64Def(ParamStr(I), 0); end
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else begin WriteLn('unknown argument: ' + Arg); Usage; ExitCode := 2; Exit; end;
      Inc(I);
    end;

  Service := TShellService.Create('zshell-lf:' + AppName);
  if WorkDir <> '' then
    begin
      Service.OpenSession('default', WorkDir);
      DisplayDir := WorkDir;
    end
  else
    DisplayDir := GetCurrentDir;

  Srv := TShellLFServer.Create(Service, AppName);
  try
    if not Srv.Start(ListenAddr, AdvertAddr, Password) then
      begin
        WriteLn('[error] LingoFuse service start failed: ' + Srv.LastError);
        ExitCode := 1;
        Exit;
      end;
    WriteLn('[ready] zShell LingoFuse server app="' + Srv.AppName +
      '" listen=' + Srv.ListenAddr + ' advert=' + Srv.AdvertAddr +
      ' auth=' + BoolToStr(Password <> '', True) +
      ' pid=' + IntToStr(ZShellProcessID) + ' cwd="' + DisplayDir + '"');
    Flush(Output);
    StartTick := GetTimeTick;
    while Srv.Started do
      begin
        CheckThreadSynchronize(5);
        Sleep(5);
        if (RunMS > 0) and ((GetTimeTick - StartTick) >= TTimeTick(RunMS)) then
          Break;
      end;
    WriteLn('[stopped] lf_calls=' + IntToStr(Srv.CallCount) +
      ' requests=' + IntToStr(Service.RequestCount) +
      ' sessions=' + IntToStr(Service.SessionCount));
  finally
    Srv.Free;
    Service.Free;
  end;
end.