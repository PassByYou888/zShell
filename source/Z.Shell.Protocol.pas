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
unit Z.Shell.Protocol;

// zShell wire protocol: TDFE frames carried over zIPC shared-memory RPC or
// ZNetV2 stream commands. All transports share the same request/response shape.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.DFE, Z.MemoryStream,
  Z.Shell.Session;

const
  C_ZSHELL_OP_PING = 'ping';
  C_ZSHELL_OP_SESSION_OPEN = 'session_open';
  C_ZSHELL_OP_SUBMIT = 'submit';
  C_ZSHELL_OP_STATUS = 'status';
  C_ZSHELL_OP_RESULT = 'result';
  C_ZSHELL_OP_KILL = 'kill';
  C_ZSHELL_OP_STDIN = 'stdin';
  C_ZSHELL_OP_STDIN_CLOSE = 'stdin_close';
  C_ZSHELL_OP_JOBS = 'jobs';
  C_ZSHELL_OP_CLOSE = 'close_session';
  // Binary artifact transfer (remote output / result files such as images).
  C_ZSHELL_OP_GET_FILE = 'get_file';
  C_ZSHELL_OP_PUT_FILE = 'put_file';

  C_ZSHELL_CMD_IPC_DEFAULT = 'zshell/request';
  C_ZSHELL_CMD_NET_DEFAULT = 'zshell/request';

  // Upper bound for one get_file / put_file payload (64 MiB). Bigger files
  // should be archived/split by the caller before they cross the wire.
  C_ZSHELL_MAX_PAYLOAD = 64 * 1024 * 1024;

type
  // Decoded view of a request frame. Missing fields stay at defaults.
  TShellRequest = record
    Op: string;
    SessionID: string;
    Cmd: string;
    JobID: string;
    Data: string;
    Name: string;
    Cwd: string;
    TimeoutMS: Int64;
    WaitMS: Int64;
    Auth: string;
    // put_file upload bytes (optional; empty for every other op).
    Payload: TBytes;
  end;

  // Decoded view of a response frame.
  TShellResponse = record
    Ok: Boolean;
    Error: string;
    SessionID: string;
    JobID: string;
    State: string;
    ExitCode: Int64;
    TimedOut: Boolean;
    StdOut: string;
    StdErr: string;
    DurationMS: Int64;
    Text: string;
    // get_file download bytes (empty for every other op).
    Payload: TBytes;
  end;

function NewShellRequest(const AOp: string): TShellRequest;
function EncodeRequest(const Req: TShellRequest): TDFE;
function DecodeRequest(D: TDFE): TShellRequest;
function EncodeResponse(const Resp: TShellResponse): TDFE;
function DecodeResponse(D: TDFE): TShellResponse;
function NewShellResponse: TShellResponse;

function PackDFEToBytes(D: TDFE): TBytes;
function UnpackDFEFromBytes(const B: TBytes): TDFE;

function JsonEscape(const S: string): string;
function JobStateToText(St: TShellJobState): string;
function TextToJobState(const S: string): TShellJobState;

implementation

function NewShellRequest(const AOp: string): TShellRequest;
begin
  Result.Op := AOp;
  Result.SessionID := '';
  Result.Cmd := '';
  Result.JobID := '';
  Result.Data := '';
  Result.Name := '';
  Result.Cwd := '';
  Result.TimeoutMS := 0;
  Result.WaitMS := 0;
  Result.Auth := '';
  Result.Payload := nil;
end;

function NewShellResponse: TShellResponse;
begin
  Result.Ok := False;
  Result.Error := '';
  Result.SessionID := '';
  Result.JobID := '';
  Result.State := '';
  Result.ExitCode := 0;
  Result.TimedOut := False;
  Result.StdOut := '';
  Result.StdErr := '';
  Result.DurationMS := 0;
  Result.Text := '';
  Result.Payload := nil;
end;

function EncodeRequest(const Req: TShellRequest): TDFE;
var
  MS: TMS64;
begin
  Result := TDFE.Create;
  Result.WriteString(Req.Op);
  Result.WriteString(Req.SessionID);
  Result.WriteString(Req.Cmd);
  Result.WriteString(Req.JobID);
  Result.WriteString(Req.Data);
  Result.WriteString(Req.Name);
  Result.WriteString(Req.Cwd);
  Result.WriteInt64(Req.TimeoutMS);
  Result.WriteInt64(Req.WaitMS);
  Result.WriteString(Req.Auth);
  MS := TMS64.Create;
  if Length(Req.Payload) > 0 then
    MS.WriteBytes(Req.Payload);
  Result.WriteStream(MS);
end;

function DecodeRequest(D: TDFE): TShellRequest;
var
  MS: TMS64;
begin
  Result := NewShellRequest('');
  if D = nil then
    Exit;
  if D.Count > 0 then Result.Op := D.Reader.ReadString;
  if D.Count > 0 then Result.SessionID := D.Reader.ReadString;
  if D.Count > 0 then Result.Cmd := D.Reader.ReadString;
  if D.Count > 0 then Result.JobID := D.Reader.ReadString;
  if D.Count > 0 then Result.Data := D.Reader.ReadString;
  if D.Count > 0 then Result.Name := D.Reader.ReadString;
  if D.Count > 0 then Result.Cwd := D.Reader.ReadString;
  if D.Count > 0 then Result.TimeoutMS := D.Reader.ReadInt64;
  if D.Count > 0 then Result.WaitMS := D.Reader.ReadInt64;
  if D.Count > 0 then Result.Auth := D.Reader.ReadString;
  if D.Count > 0 then
    begin
      MS := TMS64.Create;
      try
        D.Reader.ReadStream(MS);
        if MS.Size > 0 then
          begin
            SetLength(Result.Payload, MS.Size);
            Move(MS.Memory^, Result.Payload[0], MS.Size);
          end;
      finally
        DisposeObject(MS);
      end;
    end;
end;

function EncodeResponse(const Resp: TShellResponse): TDFE;
var
  MS: TMS64;
begin
  Result := TDFE.Create;
  Result.WriteBool(Resp.Ok);
  Result.WriteString(Resp.Error);
  Result.WriteString(Resp.SessionID);
  Result.WriteString(Resp.JobID);
  Result.WriteString(Resp.State);
  Result.WriteInt64(Resp.ExitCode);
  Result.WriteBool(Resp.TimedOut);
  Result.WriteString(Resp.StdOut);
  Result.WriteString(Resp.StdErr);
  Result.WriteInt64(Resp.DurationMS);
  Result.WriteString(Resp.Text);
  MS := TMS64.Create;
  if Length(Resp.Payload) > 0 then
    MS.WriteBytes(Resp.Payload);
  Result.WriteStream(MS);
end;

function DecodeResponse(D: TDFE): TShellResponse;
var
  MS: TMS64;
begin
  Result := NewShellResponse;
  if D = nil then
    Exit;
  if D.Count > 0 then Result.Ok := D.Reader.ReadBool;
  if D.Count > 0 then Result.Error := D.Reader.ReadString;
  if D.Count > 0 then Result.SessionID := D.Reader.ReadString;
  if D.Count > 0 then Result.JobID := D.Reader.ReadString;
  if D.Count > 0 then Result.State := D.Reader.ReadString;
  if D.Count > 0 then Result.ExitCode := D.Reader.ReadInt64;
  if D.Count > 0 then Result.TimedOut := D.Reader.ReadBool;
  if D.Count > 0 then Result.StdOut := D.Reader.ReadString;
  if D.Count > 0 then Result.StdErr := D.Reader.ReadString;
  if D.Count > 0 then Result.DurationMS := D.Reader.ReadInt64;
  if D.Count > 0 then Result.Text := D.Reader.ReadString;
  if D.Count > 0 then
    begin
      MS := TMS64.Create;
      try
        D.Reader.ReadStream(MS);
        if MS.Size > 0 then
          begin
            SetLength(Result.Payload, MS.Size);
            Move(MS.Memory^, Result.Payload[0], MS.Size);
          end;
      finally
        DisposeObject(MS);
      end;
    end;
end;

function PackDFEToBytes(D: TDFE): TBytes;
begin
  Result := nil;
  if D <> nil then
    D.EncodeToBytes(False, True, Result);
end;

function UnpackDFEFromBytes(const B: TBytes): TDFE;
var
  Tmp: TBytes;
begin
  Result := nil;
  if Length(B) = 0 then
    Exit;
  try
    Tmp := Copy(B, 0, Length(B));
    Result := TDFE.Create;
    Result.DecodeFromBytes(Tmp, True);
  except
    FreeAndNil(Result);
  end;
end;

function JsonEscape(const S: string): string;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  for I := 1 to Length(S) do
    begin
      C := S[I];
      case C of
        '"': Result := Result + '\"';
        '\': Result := Result + '\\';
        #8: Result := Result + '\b';
        #9: Result := Result + '\t';
        #10: Result := Result + '\n';
        #12: Result := Result + '\f';
        #13: Result := Result + '\r';
      else
        if Ord(C) < 32 then
          Result := Result + '\u' + IntToHex(Ord(C), 4)
        else
          Result := Result + C;
      end;
    end;
end;

function JobStateToText(St: TShellJobState): string;
begin
  case St of
    jsRunning: Result := 'running';
    jsDone: Result := 'done';
    jsKilled: Result := 'killed';
    jsFailed: Result := 'failed';
  else
    Result := 'unknown';
  end;
end;

function TextToJobState(const S: string): TShellJobState;
begin
  if S = 'running' then Result := jsRunning
  else if S = 'done' then Result := jsDone
  else if S = 'killed' then Result := jsKilled
  else Result := jsFailed;
end;

end.