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
unit Z.Shell.Service;

// Transport-agnostic zShell service. Both the zIPC server and the ZNetV2
// network proxy server hand decoded TShellRequest records to this class.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  Classes, SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.DFE,
  Z.Shell.Session, Z.Shell.Protocol;

type
  TShellService = class
  private
    FLock: TCritical;
    FSessions: TStringList;
    FServerName: string;
    FStartTick: TTimeTick;
    FRequestCount: Int64;
    FNextSession: Integer;
    function FindSession(const SessionID: string): TShellSession;
    function NormalizeSessionID(const SessionID: string): string;
    function GetUptimeMS: TTimeTick;
    function ResolvePathForSession(const SessionID, P: string): string;
  public
    constructor Create(const AServerName: string = 'zshell');
    destructor Destroy; override;

    function OpenSession(const SessionID, Cwd: string): TShellSession;
    function GetSession(const SessionID: string; CreateIfMissing: Boolean): TShellSession;
    function CloseSession(const SessionID: string): Boolean;
    function SessionCount: Integer;

    function HandleRequest(const Req: TShellRequest): TShellResponse;
    function HandleDFE(InD: TDFE): TDFE;
    function HandleBytes(const InB: TBytes): TBytes;

    property ServerName: string read FServerName;
    property RequestCount: Int64 read FRequestCount;
    property UptimeMS: TTimeTick read GetUptimeMS;
  end;

implementation

constructor TShellService.Create(const AServerName: string);
begin
  inherited Create;
  FLock := TCritical.Create('zShell.Service');
  FSessions := TStringList.Create;
  FSessions.CaseSensitive := False;
  FServerName := AServerName;
  if FServerName = '' then
    FServerName := 'zshell';
  FStartTick := GetTimeTick;
  FRequestCount := 0;
  FNextSession := 0;
end;

destructor TShellService.Destroy;
var
  I: Integer;
  S: TShellSession;
begin
  if FSessions <> nil then
    begin
      for I := FSessions.Count - 1 downto 0 do
        begin
          S := TShellSession(FSessions.Objects[I]);
          FSessions.Objects[I] := nil;
          try
            S.Free;
          except
          end;
        end;
      FSessions.Free;
    end;
  DisposeObjectAndNil(FLock);
  inherited Destroy;
end;

function TShellService.ResolvePathForSession(const SessionID, P: string): string;
var
  Session: TShellSession;
  S: string;
begin
  Result := Trim(P);
  if Result = '' then
    Exit('');
  Session := FindSession(SessionID);
  if Session <> nil then
    Exit(Session.ResolvePathEx(Result));
  // No session yet: absolute paths resolve as-is, relative ones against cwd.
  S := Result;
  {$IFDEF MSWINDOWS}
  S := StringReplace(S, '/', '\', [rfReplaceAll]);
  {$ENDIF}
  if IsPathDelimiter(S, 1) or ((Length(S) >= 2) and (S[2] = ':')) then
    Result := ExpandFileName(S)
  else
    Result := ExpandFileName(IncludeTrailingPathDelimiter(GetCurrentDir) + S);
end;

function TShellService.GetUptimeMS: TTimeTick;
begin
  Result := GetTimeTick - FStartTick;
end;

function TShellService.NormalizeSessionID(const SessionID: string): string;
begin
  Result := Trim(SessionID);
  if Result = '' then
    Result := 'default';
end;

function TShellService.FindSession(const SessionID: string): TShellSession;
var
  P: Integer;
begin
  Result := nil;
  FLock.Acquire;
  try
    P := FSessions.IndexOf(NormalizeSessionID(SessionID));
    if P >= 0 then
      Result := TShellSession(FSessions.Objects[P]);
  finally
    FLock.Release;
  end;
end;

function TShellService.GetSession(const SessionID: string; CreateIfMissing: Boolean): TShellSession;
var
  ID: string;
  P: Integer;
begin
  ID := NormalizeSessionID(SessionID);
  Result := nil;
  FLock.Acquire;
  try
    P := FSessions.IndexOf(ID);
    if P >= 0 then
      Result := TShellSession(FSessions.Objects[P])
    else if CreateIfMissing then
      begin
        Result := TShellSession.Create(ID, '');
        FSessions.AddObject(ID, Result);
      end;
  finally
    FLock.Release;
  end;
end;

function TShellService.OpenSession(const SessionID, Cwd: string): TShellSession;
var
  ID: string;
  P: Integer;
begin
  ID := Trim(SessionID);
  FLock.Acquire;
  try
    if ID = '' then
      begin
        Inc(FNextSession);
        ID := 's' + IntToStr(FNextSession);
      end;
    P := FSessions.IndexOf(ID);
    if P >= 0 then
      begin
        Result := TShellSession(FSessions.Objects[P]);
        if (Cwd <> '') and DirectoryExists(Cwd) then
          Result.WorkDir := Cwd;
      end
    else
      begin
        Result := TShellSession.Create(ID, Cwd);
        FSessions.AddObject(ID, Result);
      end;
  finally
    FLock.Release;
  end;
end;

function TShellService.CloseSession(const SessionID: string): Boolean;
var
  ID: string;
  P: Integer;
  S: TShellSession;
begin
  Result := False;
  ID := NormalizeSessionID(SessionID);
  S := nil;
  FLock.Acquire;
  try
    P := FSessions.IndexOf(ID);
    if P >= 0 then
      begin
        S := TShellSession(FSessions.Objects[P]);
        FSessions.Objects[P] := nil;
        FSessions.Delete(P);
        Result := True;
      end;
  finally
    FLock.Release;
  end;
  if S <> nil then
    S.Free;
end;

function TShellService.SessionCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FSessions.Count;
  finally
    FLock.Release;
  end;
end;

function TShellService.HandleRequest(const Req: TShellRequest): TShellResponse;
var
  Session: TShellSession;
  Job: TShellJob;
  Res: TShellResult;
  St: TShellJobState;
  StartTick: TTimeTick;
  WaitMS: Int64;
  Path: string;
  Data: TBytes;
  FS: TFileStream;
begin
  Result := NewShellResponse;
  FLock.Acquire;
  try
    Inc(FRequestCount);
  finally
    FLock.Release;
  end;
  Result.SessionID := NormalizeSessionID(Req.SessionID);

  if Req.Op = C_ZSHELL_OP_PING then
    begin
      Result.Ok := True;
      Result.Text := Format('zShell service "%s" pid=%d sessions=%d requests=%d',
        [FServerName, ZShellProcessID, SessionCount, FRequestCount - 1]);
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_SESSION_OPEN then
    begin
      Session := OpenSession(Req.SessionID, Req.Cwd);
      Result.Ok := True;
      Result.SessionID := Session.SessionID;
      Result.Text := Session.WorkDir;
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_CLOSE then
    begin
      Result.Ok := CloseSession(Req.SessionID);
      Result.Text := 'closed';
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_SUBMIT then
    begin
      if Trim(Req.Cmd) = '' then
        begin
          Result.Error := 'submit: empty command';
          Exit;
        end;
      Session := GetSession(Req.SessionID, True);
      Result.SessionID := Session.SessionID;
      if Req.TimeoutMS < 0 then
        Job := Session.Submit(Req.Cmd, Req.Name, 0)
      else
        Job := Session.Submit(Req.Cmd, Req.Name, Cardinal(Req.TimeoutMS));
      if Job = nil then
        begin
          Result.Error := 'submit: failed to create job';
          Exit;
        end;
      Result.Ok := True;
      Result.JobID := Job.ID;
      Result.State := 'running';
      Result.Text := Job.ID;
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_STATUS then
    begin
      Session := FindSession(Req.SessionID);
      if Session = nil then
        begin
          Result.Error := 'status: session not found';
          Exit;
        end;
      Job := Session.FindJob(Req.JobID);
      if Job = nil then
        begin
          Result.Error := 'status: job not found';
          Exit;
        end;
      St := Job.SnapshotState;
      Result.Ok := True;
      Result.JobID := Job.ID;
      Result.State := JobStateToText(St);
      if St <> jsRunning then
        begin
          Res := Job.SnapshotResult;
          Result.ExitCode := Res.ExitCode;
          Result.TimedOut := Res.TimedOut;
          Result.DurationMS := Res.DurationMS;
          Result.Error := Res.Error;
        end;
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_RESULT then
    begin
      Session := FindSession(Req.SessionID);
      if Session = nil then
        begin
          Result.Error := 'result: session not found';
          Exit;
        end;
      Job := Session.FindJob(Req.JobID);
      if Job = nil then
        begin
          Result.Error := 'result: job not found';
          Exit;
        end;
      WaitMS := Req.WaitMS;
      if WaitMS > 0 then
        begin
          StartTick := GetTimeTick;
          while (not Job.IsFinished) and ((GetTimeTick - StartTick) < TTimeTick(WaitMS)) do
            Sleep(10);
        end;
      St := Job.SnapshotState;
      Result.Ok := True;
      Result.JobID := Job.ID;
      Result.State := JobStateToText(St);
      if St = jsRunning then
        begin
          Result.Text := 'pending';
          Exit;
        end;
      Res := Job.SnapshotResult;
      Result.ExitCode := Res.ExitCode;
      Result.TimedOut := Res.TimedOut;
      Result.StdOut := Res.StdOut;
      Result.StdErr := Res.StdErr;
      Result.DurationMS := Res.DurationMS;
      Result.Error := Res.Error;
      if (St = jsFailed) and (Result.Error = '') then
        Result.Error := 'job failed';
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_KILL then
    begin
      Session := FindSession(Req.SessionID);
      if Session = nil then
        begin
          Result.Error := 'kill: session not found';
          Exit;
        end;
      Job := Session.FindJob(Req.JobID);
      if Job = nil then
        begin
          Result.Error := 'kill: job not found';
          Exit;
        end;
      Result.Ok := Job.Kill;
      if not Result.Ok then
        Result.Error := 'kill: job is not running';
      Result.JobID := Job.ID;
      Result.State := JobStateToText(Job.SnapshotState);
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_STDIN then
    begin
      Session := FindSession(Req.SessionID);
      if Session = nil then
        begin
          Result.Error := 'stdin: session not found';
          Exit;
        end;
      Result.Ok := Session.WriteJobStdin(Req.JobID, Req.Data);
      Result.JobID := Req.JobID;
      if not Result.Ok then
        Result.Error := 'stdin: job not running or not found';
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_STDIN_CLOSE then
    begin
      Session := FindSession(Req.SessionID);
      if Session = nil then
        begin
          Result.Error := 'stdin_close: session not found';
          Exit;
        end;
      Result.Ok := Session.CloseJobStdin(Req.JobID);
      Result.JobID := Req.JobID;
      if not Result.Ok then
        Result.Error := 'stdin_close: job not running or not found';
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_JOBS then
    begin
      Session := GetSession(Req.SessionID, True);
      Result.Ok := True;
      Result.SessionID := Session.SessionID;
      Result.Text := Session.ListJobs;
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_GET_FILE then
    begin
      if Trim(Req.Name) = '' then
        begin
          Result.Error := 'get_file: empty path';
          Exit;
        end;
      Path := ResolvePathForSession(Req.SessionID, Req.Name);
      if not FileExists(Path) then
        begin
          Result.Error := 'get_file: file not found: ' + Path;
          Exit;
        end;
      try
        FS := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
        try
          if FS.Size > C_ZSHELL_MAX_PAYLOAD then
            begin
              Result.Error := Format('get_file: file too large (%d bytes, limit %d)',
                [FS.Size, C_ZSHELL_MAX_PAYLOAD]);
              Exit;
            end;
          SetLength(Data, FS.Size);
          if FS.Size > 0 then
            FS.ReadBuffer(Data[0], FS.Size);
        finally
          FS.Free;
        end;
      except
        on E: Exception do
          begin
            Result.Error := 'get_file: ' + E.Message;
            Exit;
          end;
      end;
      Result.Ok := True;
      Result.Text := Path;
      Result.Payload := Data;
      Exit;
    end;

  if Req.Op = C_ZSHELL_OP_PUT_FILE then
    begin
      if Trim(Req.Name) = '' then
        begin
          Result.Error := 'put_file: empty path';
          Exit;
        end;
      if Length(Req.Payload) > C_ZSHELL_MAX_PAYLOAD then
        begin
          Result.Error := Format('put_file: payload too large (%d bytes, limit %d)',
            [Length(Req.Payload), C_ZSHELL_MAX_PAYLOAD]);
          Exit;
        end;
      Path := ResolvePathForSession(Req.SessionID, Req.Name);
      if DirectoryExists(Path) then
        begin
          Result.Error := 'put_file: target is a directory: ' + Path;
          Exit;
        end;
      try
        FS := TFileStream.Create(Path, fmCreate);
        try
          if Length(Req.Payload) > 0 then
            FS.WriteBuffer(Req.Payload[0], Length(Req.Payload));
        finally
          FS.Free;
        end;
      except
        on E: Exception do
          begin
            Result.Error := 'put_file: ' + E.Message;
            Exit;
          end;
      end;
      Result.Ok := True;
      Result.Text := Path;
      Exit;
    end;

  Result.Error := 'unknown op: ' + Req.Op;
end;

function TShellService.HandleDFE(InD: TDFE): TDFE;
var
  Req: TShellRequest;
  Resp: TShellResponse;
begin
  Req := DecodeRequest(InD);
  Resp := HandleRequest(Req);
  Result := EncodeResponse(Resp);
end;

function TShellService.HandleBytes(const InB: TBytes): TBytes;
var
  InD: TDFE;
  OutD: TDFE;
  Resp: TShellResponse;
begin
  Result := nil;
  InD := UnpackDFEFromBytes(InB);
  if InD = nil then
    begin
      Resp := NewShellResponse;
      Resp.Error := 'malformed request frame';
      OutD := EncodeResponse(Resp);
      try
        Result := PackDFEToBytes(OutD);
      finally
        DisposeObject(OutD);
      end;
      Exit;
    end;
  try
    OutD := HandleDFE(InD);
    try
      Result := PackDFEToBytes(OutD);
    finally
      DisposeObject(OutD);
    end;
  finally
    DisposeObject(InD);
  end;
end;

end.