program lf_shell_server;

// zShell remote shell server over LingoFuse (TCP mesh).
// Typical GPU-machine role: no agent runs here, only the shell service. Remote
// agents call the "ZShell" LingoFuse app to run commands and exchange files:
// the client's --send/--recv reach this server's working directory, while the
// server console's send/recv call the client's reverse app (--local-app) so
// the GPU machine can also push results to and pull files from the agent.
//
// Console commands (stdin):
//   send <local> [remote]   push a local file to the connected peer
//   recv <remote> [local]   pull a file from the connected peer
//   peers                   check whether the peer app is visible
//   help                    list console commands
//   quit                    stop the server

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session, Z.Shell.Service,
  Z.Shell.LingoFuse;

type
  TConsoleReader = class(TThread)
  public
    constructor Create;
  protected
    procedure Execute; override;
  end;

var
  ConsoleLock: TCritical;
  ConsoleLines: TStringList;
  PeerApp: string;
  PeerWaitMS: Integer;
  StopRequested: Boolean;
  Srv: TShellLFServer;

constructor TConsoleReader.Create;
begin
  inherited Create(False);
  FreeOnTerminate := True;
end;

procedure TConsoleReader.Execute;
var
  S: string;
begin
  while not Terminated do
    begin
      try
        if EOF(Input) then
          Break;
        ReadLn(Input, S);
      except
        Break;
      end;
      ConsoleLock.Acquire;
      try
        if ConsoleLines.Count < 512 then
          ConsoleLines.Add(S);
      finally
        ConsoleLock.Release;
      end;
    end;
end;

procedure Usage;
begin
  WriteLn('zShell remote shell server (LingoFuse TCP)');
  WriteLn('  lf_shell_server [--app ZShell] [--listen 0.0.0.0:9898] [--advert 127.0.0.1:9898]');
  WriteLn('                  [--password secret] [--cwd dir] [--run-ms 0]');
  WriteLn('                  [--peer-app ZShellPeer] [--peer-wait-ms 5000]');
  WriteLn('  Console (stdin): send <local> [remote] | recv <remote> [local] | peers | quit');
end;

function BaseNameOf(const P: string): string;
var
  S: string;
  I: Integer;
begin
  S := P;
  for I := 1 to Length(S) do
    if (S[I] = '/') or (S[I] = '\') then
      S[I] := '/';
  I := LastDelimiter('/', S);
  Result := Copy(S, I + 1, MaxInt);
end;

function ReadLocalFile(const Path: string; out Data: TBytes; out Error: string): Boolean;
var
  FS: TFileStream;
begin
  Result := False;
  Data := nil;
  Error := '';
  if not FileExists(Path) then
    begin
      Error := 'local file not found: ' + Path;
      Exit;
    end;
  try
    FS := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Data, FS.Size);
      if FS.Size > 0 then
        FS.ReadBuffer(Data[0], FS.Size);
    finally
      FS.Free;
    end;
    Result := True;
  except
    on E: Exception do
      Error := E.Message;
  end;
end;

function WriteLocalFile(const Path: string; const Data: TBytes; out Error: string): Boolean;
var
  FS: TFileStream;
begin
  Result := False;
  Error := '';
  try
    FS := TFileStream.Create(Path, fmCreate);
    try
      if Length(Data) > 0 then
        FS.WriteBuffer(Data[0], Length(Data));
    finally
      FS.Free;
    end;
    Result := True;
  except
    on E: Exception do
      Error := E.Message;
  end;
end;

function SplitConsoleArgs(const S: string): TStringList;
var
  I, N: Integer;
  Cur: string;
  InQuotes: Boolean;
  Ch: Char;
begin
  Result := TStringList.Create;
  Cur := '';
  InQuotes := False;
  N := Length(S);
  for I := 1 to N do
    begin
      Ch := S[I];
      if Ch = '"' then
        InQuotes := not InQuotes
      else if (not InQuotes) and (Ch = ' ') then
        begin
          if Cur <> '' then
            begin
              Result.Add(Cur);
              Cur := '';
            end;
        end
      else
        Cur := Cur + Ch;
    end;
  if Cur <> '' then
    Result.Add(Cur);
end;

procedure ConsoleHelp;
begin
  WriteLn('[console] commands:');
  WriteLn('[console]   send <local> [remote]   send a local file to the peer (default remote = local name)');
  WriteLn('[console]   recv <remote> [local]   receive a file from the peer (default local = remote name)');
  WriteLn('[console]   peers                    check whether the peer app is visible');
  WriteLn('[console]   quit                     stop the server');
end;

procedure RunConsoleLine(const Line: string);
var
  Tok: TStringList;
  Cmd, LocalPath, RemotePath, Err, Clean: string;
  Data: TBytes;
begin
  // A UTF-8 BOM (EF BB BF in AnsiString, or U+FEFF in Unicode builds) can arrive
  // when stdin is redirected from a UTF-8 file or pipe; strip it before parsing.
  Clean := Line;
  if (Length(Clean) >= 3) and (Ord(Clean[1]) = $EF) and (Ord(Clean[2]) = $BB) and
     (Ord(Clean[3]) = $BF) then
    Delete(Clean, 1, 3);
  Clean := Trim(Clean);
  if (Length(Clean) > 0) and (Clean[1] = #$FEFF) then
    Delete(Clean, 1, 1);
  Tok := SplitConsoleArgs(Trim(Clean));
  try
    if Tok.Count = 0 then
      Exit;
    Cmd := LowerCase(Tok[0]);
    if (Cmd = 'help') or (Cmd = '?') then
      ConsoleHelp
    else if Cmd = 'peers' then
      WriteLn('[peers] peer-app="' + PeerApp + '" available=' + BoolToStr(Srv.PeerAvailable(PeerApp), True))
    else if (Cmd = 'quit') or (Cmd = 'exit') then
      StopRequested := True
    else if Cmd = 'send' then
      begin
        if Tok.Count < 2 then
          begin
            WriteLn('[send] usage: send <local> [remote]');
            Exit;
          end;
        LocalPath := Tok[1];
        if Tok.Count >= 3 then
          RemotePath := Tok[2]
        else
          RemotePath := BaseNameOf(LocalPath);
        if not ReadLocalFile(LocalPath, Data, Err) then
          begin
            WriteLn('[send] ' + Err);
            Exit;
          end;
        if Srv.SendFileToPeer(PeerApp, RemotePath, Data, Err, 'default', PeerWaitMS) then
          WriteLn('[send] ' + LocalPath + ' -> ' + RemotePath + ' (' + IntToStr(Length(Data)) + ' bytes)')
        else
          WriteLn('[send] failed: ' + Err);
      end
    else if Cmd = 'recv' then
      begin
        if Tok.Count < 2 then
          begin
            WriteLn('[recv] usage: recv <remote> [local]');
            Exit;
          end;
        RemotePath := Tok[1];
        if Tok.Count >= 3 then
          LocalPath := Tok[2]
        else
          LocalPath := BaseNameOf(RemotePath);
        if not Srv.ReceiveFileFromPeer(PeerApp, RemotePath, Data, Err, 'default', PeerWaitMS) then
          begin
            WriteLn('[recv] failed: ' + Err);
            Exit;
          end;
        if not WriteLocalFile(LocalPath, Data, Err) then
          begin
            WriteLn('[recv] save failed: ' + Err);
            Exit;
          end;
        WriteLn('[recv] ' + RemotePath + ' -> ' + LocalPath + ' (' + IntToStr(Length(Data)) + ' bytes)');
      end
    else
      WriteLn('[console] unknown command: ' + Cmd + ' (type help)');
  finally
    Tok.Free;
  end;
  Flush(Output);
end;

var
  I, Draining: Integer;
  Arg, AppName, ListenAddr, AdvertAddr, Password, WorkDir, DisplayDir, Line: string;
  RunMS: Int64;
  Service: TShellService;
  StartTick: TTimeTick;
  LineReady: Boolean;
begin
  AppName := C_ZSHELL_LF_APP_DEFAULT;
  ListenAddr := C_ZSHELL_LF_LISTEN_DEFAULT;
  AdvertAddr := '';
  Password := '';
  WorkDir := '';
  RunMS := 0;
  PeerApp := C_ZSHELL_LF_PEER_APP_DEFAULT;
  PeerWaitMS := 5000;
  StopRequested := False;
  Srv := nil;
  ConsoleLock := nil;
  ConsoleLines := nil;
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
      else if (Arg = '--peer-app') and (I < ParamCount) then begin Inc(I); PeerApp := Trim(ParamStr(I)); end
      else if (Arg = '--peer-wait-ms') and (I < ParamCount) then begin Inc(I); PeerWaitMS := StrToIntDef(ParamStr(I), 5000); end
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else begin WriteLn('unknown argument: ' + Arg); Usage; ExitCode := 2; Exit; end;
      Inc(I);
    end;
  if PeerApp = '' then
    PeerApp := C_ZSHELL_LF_PEER_APP_DEFAULT;
  if PeerWaitMS < 0 then
    PeerWaitMS := 0;
  // Console send/recv paths and the shell service share the --cwd directory.
  if WorkDir <> '' then
    begin
      WorkDir := ExpandFileName(WorkDir);
      if DirectoryExists(WorkDir) then
        SetCurrentDir(WorkDir);
    end;

  Service := TShellService.Create('zshell-lf:' + AppName);
  if WorkDir <> '' then
    begin
      Service.OpenSession('default', WorkDir);
      DisplayDir := WorkDir;
    end
  else
    DisplayDir := GetCurrentDir;

  ConsoleLock := TCritical.Create('zShell.console');
  ConsoleLines := TStringList.Create;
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
    WriteLn('[console] peer-app="' + PeerApp + '" wait-ms=' + IntToStr(PeerWaitMS) +
      '; commands: send/recv/peers/quit (type help)');
    Flush(Output);
    TConsoleReader.Create;
    StartTick := GetTimeTick;
    while Srv.Started and (not StopRequested) do
      begin
        CheckThreadSynchronize(5);
        Draining := 0;
        while Draining < 8 do
          begin
            Line := '';
            LineReady := False;
            ConsoleLock.Acquire;
            try
              if ConsoleLines.Count > 0 then
                begin
                  Line := ConsoleLines[0];
                  ConsoleLines.Delete(0);
                  LineReady := True;
                end;
            finally
              ConsoleLock.Release;
            end;
            if not LineReady then
              Break;
            RunConsoleLine(Line);
            Inc(Draining);
            if StopRequested then
              Break;
          end;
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
    // The stdin reader thread may still be blocked in ReadLn; ConsoleLock and
    // ConsoleLines intentionally outlive the server until process exit.
  end;
end.