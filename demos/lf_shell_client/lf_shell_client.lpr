program lf_shell_client;

// zShell remote shell client over LingoFuse (TCP mesh).
// An agent on a machine without a GPU calls a remote zShell LingoFuse server:
// run a command, wait for its result, then receive an output file (e.g. image)
// with --recv. --send pushes a local file to the remote machine.
//
//   lf_shell_client [--app ZShell] [--endpoint 127.0.0.1:9898] [--password secret]
//                   [--session default] [--timeout 15000]
//                   [--ping] [--cmd "..."]
//                   [--send local [remote]] [--recv remote [local]]
//                   [--upload local remote] [--fetch remote local]
//                   [--local-app ZShellPeer] [--local-dir dir] [--hold-ms 0]
// Actions run in the order they appear on the command line.
// With --local-app the client also publishes a reverse file endpoint so the
// remote server can push files here and pull files from --local-dir; keep the
// connection alive with --hold-ms while the server does so.

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session,
  Z.Shell.Protocol, Z.Shell.LingoFuse;

type
  TLFActionKind = (akPing, akCmd, akFetch, akUpload, akSend, akRecv);
  TLFAction = record
    Kind: TLFActionKind;
    A: string;
    B: string;
  end;

procedure Usage;
begin
  WriteLn('zShell remote shell client (LingoFuse TCP)');
  WriteLn('  lf_shell_client [--app ZShell] [--endpoint 127.0.0.1:9898] [--password secret]');
  WriteLn('                  [--session default] [--timeout 15000]');
  WriteLn('                  [--ping] [--cmd "command"]');
  WriteLn('                  [--send local [remote]]   send a local file to the server');
  WriteLn('                  [--recv remote [local]]   receive a file from the server');
  WriteLn('                  [--upload local remote] [--fetch remote local]  (aliases)');
  WriteLn('                  [--local-app ZShellPeer] [--local-dir dir] [--hold-ms 0]');
  WriteLn('  --local-app publishes a reverse file endpoint so the server can also');
  WriteLn('  send files here and receive files from --local-dir.');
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

function IsOptionToken(const S: string): Boolean;
begin
  Result := (S <> '') and (S[1] = '-');
end;

var
  I: Integer;
  Arg, AppName, Endpoint, Password, SessionID: string;
  TimeoutMS: Integer;
  Actions: array of TLFAction;
  ActionCount: Integer;

procedure AddAction(K: TLFActionKind; const A, B: string);
begin
  Inc(ActionCount);
  if ActionCount > Length(Actions) then
    SetLength(Actions, ActionCount + 3);
  Actions[ActionCount - 1].Kind := K;
  Actions[ActionCount - 1].A := A;
  Actions[ActionCount - 1].B := B;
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

function RunAction(Client: TShellLFClient; const Act: TLFAction; const SessionID: string;
  TimeoutMS: Integer): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
  Info, Err, JobID: string;
  Data, LocalData: TBytes;
  StartTick: TTimeTick;
begin
  Result := False;
  case Act.Kind of
    akPing:
      begin
        if Client.Ping(Info, TimeoutMS) then
          begin
            WriteLn('[ping] ' + Info);
            Exit(True);
          end;
        WriteLn('[ping] failed: ' + Info);
      end;
    akCmd:
      begin
        Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
        Req.SessionID := SessionID;
        Req.Cmd := Act.A;
        Resp := Client.Call(Req, TimeoutMS);
        if not Resp.Ok then
          begin
            WriteLn('[cmd] submit failed: ' + Resp.Error);
            Exit;
          end;
        StartTick := GetTimeTick;
        JobID := Resp.JobID;
        repeat
          Sleep(120);
          Req := NewShellRequest(C_ZSHELL_OP_RESULT);
          Req.SessionID := SessionID;
          Req.JobID := JobID;
          Resp := Client.Call(Req, TimeoutMS);
          if (GetTimeTick - StartTick) > TTimeTick(TimeoutMS * 4) then
            begin
              WriteLn('[cmd] timed out waiting for result');
              Exit;
            end;
        until (Resp.State <> 'running') or (not Resp.Ok);
        if (Resp.StdOut <> '') then
          Write(Resp.StdOut);
        if (Resp.StdErr <> '') then
          Write(Resp.StdErr);
        if (Resp.StdOut <> '') and (Resp.StdOut[Length(Resp.StdOut)] <> #10) then
          WriteLn;
        WriteLn('[cmd] state=' + Resp.State + ' exit=' + IntToStr(Resp.ExitCode) +
          ' duration=' + IntToStr(Resp.DurationMS) + 'ms' +
          if_(Resp.Error <> '', ' error=' + Resp.Error, ''));
        Result := (Resp.State = 'done') and (Resp.ExitCode = 0);
        Exit;
      end;
    akSend:
      begin
        if not ReadLocalFile(Act.A, LocalData, Err) then
          begin
            WriteLn('[send] ' + Err);
            Exit;
          end;
        if not Client.PutFile(Act.B, LocalData, Err, SessionID, TimeoutMS) then
          begin
            WriteLn('[send] failed: ' + Err);
            Exit;
          end;
        WriteLn('[send] ' + Act.A + ' -> ' + Act.B + ' (' + IntToStr(Length(LocalData)) + ' bytes)');
        Result := True;
        Exit;
      end;
    akRecv:
      begin
        if not Client.GetFile(Act.A, Data, Err, SessionID, TimeoutMS) then
          begin
            WriteLn('[recv] failed: ' + Err);
            Exit;
          end;
        if not WriteLocalFile(Act.B, Data, Err) then
          begin
            WriteLn('[recv] save failed: ' + Err);
            Exit;
          end;
        WriteLn('[recv] ' + Act.A + ' -> ' + Act.B + ' (' + IntToStr(Length(Data)) + ' bytes)');
        Result := True;
        Exit;
      end;
    akFetch:
      begin
        if not Client.GetFile(Act.A, Data, Err, SessionID, TimeoutMS) then
          begin
            WriteLn('[fetch] failed: ' + Err);
            Exit;
          end;
        if not WriteLocalFile(Act.B, Data, Err) then
          begin
            WriteLn('[fetch] save failed: ' + Err);
            Exit;
          end;
        WriteLn('[fetch] ' + Act.A + ' -> ' + Act.B + ' (' + IntToStr(Length(Data)) + ' bytes)');
        Result := True;
        Exit;
      end;
    akUpload:
      begin
        if not ReadLocalFile(Act.A, LocalData, Err) then
          begin
            WriteLn('[upload] ' + Err);
            Exit;
          end;
        if not Client.PutFile(Act.B, LocalData, Err, SessionID, TimeoutMS) then
          begin
            WriteLn('[upload] failed: ' + Err);
            Exit;
          end;
        WriteLn('[upload] ' + Act.A + ' -> ' + Act.B + ' (' + IntToStr(Length(LocalData)) + ' bytes)');
        Result := True;
        Exit;
      end;
  end;
end;

var
  Client: TShellLFClient;
  K: Integer;
  AllOK: Boolean;
  LocalApp, LocalDir, SendLocal, SendRemote, RecvRemote, RecvLocal: string;
  HoldMS: Int64;
  HoldStart: TTimeTick;
begin
  AppName := C_ZSHELL_LF_APP_DEFAULT;
  Endpoint := C_ZSHELL_LF_ADDR_DEFAULT;
  Password := '';
  SessionID := 'default';
  TimeoutMS := C_ZSHELL_LF_CALL_TIMEOUT;
  LocalApp := '';
  LocalDir := '';
  HoldMS := 0;
  ActionCount := 0;
  SetLength(Actions, 0);
  I := 1;
  while I <= ParamCount do
    begin
      Arg := ParamStr(I);
      if (Arg = '--app') and (I < ParamCount) then begin Inc(I); AppName := ParamStr(I); end
      else if (Arg = '--endpoint') and (I < ParamCount) then begin Inc(I); Endpoint := ParamStr(I); end
      else if (Arg = '--password') and (I < ParamCount) then begin Inc(I); Password := ParamStr(I); end
      else if (Arg = '--session') and (I < ParamCount) then begin Inc(I); SessionID := ParamStr(I); end
      else if (Arg = '--timeout') and (I < ParamCount) then begin Inc(I); TimeoutMS := StrToIntDef(ParamStr(I), C_ZSHELL_LF_CALL_TIMEOUT); end
      else if (Arg = '--local-app') and (I < ParamCount) then begin Inc(I); LocalApp := ParamStr(I); end
      else if (Arg = '--local-dir') and (I < ParamCount) then begin Inc(I); LocalDir := ParamStr(I); end
      else if (Arg = '--hold-ms') and (I < ParamCount) then begin Inc(I); HoldMS := StrToInt64Def(ParamStr(I), 0); end
      else if (Arg = '--ping') then AddAction(akPing, '', '')
      else if (Arg = '--cmd') and (I < ParamCount) then begin Inc(I); AddAction(akCmd, ParamStr(I), ''); end
      else if (Arg = '--send') and (I < ParamCount) and (not IsOptionToken(ParamStr(I + 1))) then
        begin
          Inc(I);
          SendLocal := ParamStr(I);
          SendRemote := BaseNameOf(SendLocal);
          if I < ParamCount then
            if not IsOptionToken(ParamStr(I + 1)) then
              begin
                Inc(I);
                SendRemote := ParamStr(I);
              end;
          AddAction(akSend, SendLocal, SendRemote);
        end
      else if (Arg = '--recv') and (I < ParamCount) and (not IsOptionToken(ParamStr(I + 1))) then
        begin
          Inc(I);
          RecvRemote := ParamStr(I);
          RecvLocal := BaseNameOf(RecvRemote);
          if I < ParamCount then
            if not IsOptionToken(ParamStr(I + 1)) then
              begin
                Inc(I);
                RecvLocal := ParamStr(I);
              end;
          AddAction(akRecv, RecvRemote, RecvLocal);
        end
      else if (Arg = '--fetch') and (I + 1 < ParamCount) then
        begin AddAction(akFetch, ParamStr(I + 1), ParamStr(I + 2)); Inc(I, 2); end
      else if (Arg = '--upload') and (I + 1 < ParamCount) then
        begin AddAction(akUpload, ParamStr(I + 1), ParamStr(I + 2)); Inc(I, 2); end
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else begin WriteLn('unknown argument: ' + Arg); Usage; ExitCode := 2; Exit; end;
      Inc(I);
    end;
  if ActionCount = 0 then
    begin
      AddAction(akPing, '', '');
    end;

  Client := TShellLFClient.Create(AppName, Endpoint);
  try
    if LocalApp <> '' then
      begin
        if LocalDir <> '' then
          begin
            if not ForceDirectories(LocalDir) then
              begin
                WriteLn('[error] cannot create local dir: ' + LocalDir);
                ExitCode := 1;
                Exit;
              end;
            LocalDir := ExpandFileName(LocalDir);
          end;
        Client.EnableLocalApp(LocalApp, LocalDir);
      end;
    if not Client.Connect('', Password, TimeoutMS) then
      begin
        WriteLn('[error] connect failed: ' + Client.LastError);
        ExitCode := 1;
        Exit;
      end;
    if LocalApp <> '' then
      begin
        WriteLn('[local-app] name="' + Client.LocalAppName + '" active=' +
          BoolToStr(Client.LocalActive, True) + ' dir="' + Client.LocalDir + '"');
        Flush(Output);
      end;
    AllOK := True;
    for K := 0 to ActionCount - 1 do
      if not RunAction(Client, Actions[K], SessionID, TimeoutMS) then
        AllOK := False;
    if (LocalApp <> '') and (HoldMS > 0) and Client.Connected then
      begin
        WriteLn('[hold] serving local app "' + Client.LocalAppName + '" for ' + IntToStr(HoldMS) + ' ms');
        Flush(Output);
        HoldStart := GetTimeTick;
        while ((GetTimeTick - HoldStart) < TTimeTick(HoldMS)) and Client.Connected do
          begin
            CheckThreadSynchronize(5);
            Sleep(5);
          end;
        WriteLn('[hold] done local_calls=' + IntToStr(Client.LocalCallCount));
      end;
    Client.Disconnect;
    if not AllOK then
      ExitCode := 1;
  finally
    Client.Free;
  end;
end.