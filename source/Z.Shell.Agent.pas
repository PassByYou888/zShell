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
unit Z.Shell.Agent;

// AI-agent facing tool facade. Every method returns a JSON object string that
// can be fed straight back to an LLM tool-call loop.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status,
  Z.Shell.Session, Z.Shell.Protocol;

type
  TShellAgentTool = class
  private
    FSession: TShellSession;
    FOwnsSession: Boolean;
    function ResultJson(const R: TShellResult; const SessionID: string): string;
  public
    constructor Create(const AStartDir: string = '');
    destructor Destroy; override;

    // JSON array describing tools for an LLM function-calling request.
    function DescribeTools: string;

    function RunCommand(const Cmd: string; TimeoutMS: Cardinal = 30000): string;
    function StartJob(const Cmd, JobName: string): string;
    function GetJob(const JobID: string; WaitMS: Cardinal = 0): string;
    function KillJob(const JobID: string): string;
    function SendStdin(const JobID, Data: string): string;
    function CloseStdin(const JobID: string): string;
    function ChangeDir(const Path: string): string;
    function ListJobs: string;

    property Session: TShellSession read FSession;
  end;

implementation

constructor TShellAgentTool.Create(const AStartDir: string);
begin
  inherited Create;
  FSession := TShellSession.Create('agent', AStartDir);
  FOwnsSession := True;
end;

destructor TShellAgentTool.Destroy;
begin
  if FOwnsSession and (FSession <> nil) then
    FSession.Free;
  inherited Destroy;
end;

function TShellAgentTool.ResultJson(const R: TShellResult; const SessionID: string): string;
begin
  Result := '{"ok":' + BoolToStr(R.Ok, True) +
    ',"session_id":"' + JsonEscape(SessionID) + '"' +
    ',"exit_code":' + IntToStr(R.ExitCode) +
    ',"timed_out":' + BoolToStr(R.TimedOut, True) +
    ',"duration_ms":' + IntToStr(R.DurationMS) +
    ',"error":"' + JsonEscape(R.Error) + '"' +
    ',"stdout":"' + JsonEscape(R.StdOut) + '"' +
    ',"stderr":"' + JsonEscape(R.StdErr) + '"}';
end;

function TShellAgentTool.DescribeTools: string;
begin
  Result := '[';
  Result := Result + '{"name":"shell_exec","description":"Run a shell command synchronously in the session and return exit code, stdout and stderr.","input_schema":{"type":"object","properties":{"command":{"type":"string"},"timeout_ms":{"type":"integer"}},"required":["command"]}}';
  Result := Result + ',{"name":"shell_start_job","description":"Start a long-running command in the background and return a job id.","input_schema":{"type":"object","properties":{"command":{"type":"string"},"name":{"type":"string"}},"required":["command"]}}';
  Result := Result + ',{"name":"shell_job_status","description":"Poll a background job; if finished returns exit code, stdout and stderr.","input_schema":{"type":"object","properties":{"job_id":{"type":"string"},"wait_ms":{"type":"integer"}},"required":["job_id"]}}';
  Result := Result + ',{"name":"shell_job_close_stdin","description":"Close stdin of a running background job so programs reading until EOF can finish.","input_schema":{"type":"object","properties":{"job_id":{"type":"string"}},"required":["job_id"]}}';
  Result := Result + ',{"name":"shell_job_kill","description":"Terminate a running background job.","input_schema":{"type":"object","properties":{"job_id":{"type":"string"}},"required":["job_id"]}}';
  Result := Result + ',{"name":"shell_job_stdin","description":"Write text to the stdin of a running background job.","input_schema":{"type":"object","properties":{"job_id":{"type":"string"},"data":{"type":"string"}},"required":["job_id","data"]}}';
  Result := Result + ',{"name":"shell_cd","description":"Change the working directory of the shell session.","input_schema":{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}}';
  Result := Result + ',{"name":"shell_jobs","description":"List all background jobs in the session.","input_schema":{"type":"object","properties":{}}}';
  Result := Result + ']';
end;

function TShellAgentTool.RunCommand(const Cmd: string; TimeoutMS: Cardinal): string;
var
  R: TShellResult;
begin
  FSession.Execute(Cmd, TimeoutMS, R);
  Result := ResultJson(R, FSession.SessionID);
end;

function TShellAgentTool.StartJob(const Cmd, JobName: string): string;
var
  Job: TShellJob;
begin
  Job := FSession.Submit(Cmd, JobName);
  if Job = nil then
    begin
      Result := '{"ok":false,"error":"failed to start job"}';
      Exit;
    end;
  Result := '{"ok":true,"job_id":"' + JsonEscape(Job.ID) + '","state":"running"}';
end;

function TShellAgentTool.GetJob(const JobID: string; WaitMS: Cardinal): string;
var
  Job: TShellJob;
  St: TShellJobState;
  R: TShellResult;
begin
  Job := FSession.FindJob(JobID);
  if Job = nil then
    begin
      Result := '{"ok":false,"error":"job not found","job_id":"' + JsonEscape(JobID) + '"}';
      Exit;
    end;
  if WaitMS > 0 then
    FSession.WaitJob(JobID, WaitMS);
  St := Job.SnapshotState;
  if St = jsRunning then
    begin
      Result := '{"ok":true,"job_id":"' + JsonEscape(Job.ID) + '","state":"running"}';
      Exit;
    end;
  R := Job.SnapshotResult;
  Result := '{"ok":' + BoolToStr(St = jsDone, True) +
    ',"job_id":"' + JsonEscape(Job.ID) + '"' +
    ',"state":"' + JobStateToText(St) + '"' +
    ',"exit_code":' + IntToStr(R.ExitCode) +
    ',"timed_out":' + BoolToStr(R.TimedOut, True) +
    ',"duration_ms":' + IntToStr(R.DurationMS) +
    ',"error":"' + JsonEscape(R.Error) + '"' +
    ',"stdout":"' + JsonEscape(R.StdOut) + '"' +
    ',"stderr":"' + JsonEscape(R.StdErr) + '"}';
end;

function TShellAgentTool.KillJob(const JobID: string): string;
begin
  if FSession.KillJob(JobID) then
    Result := '{"ok":true,"job_id":"' + JsonEscape(JobID) + '"}'
  else
    Result := '{"ok":false,"error":"job not running or not found","job_id":"' + JsonEscape(JobID) + '"}';
end;

function TShellAgentTool.SendStdin(const JobID, Data: string): string;
begin
  if FSession.WriteJobStdin(JobID, Data) then
    Result := '{"ok":true,"job_id":"' + JsonEscape(JobID) + '"}'
  else
    Result := '{"ok":false,"error":"job not running or not found","job_id":"' + JsonEscape(JobID) + '"}';
end;

function TShellAgentTool.CloseStdin(const JobID: string): string;
begin
  if FSession.CloseJobStdin(JobID) then
    Result := '{"ok":true,"job_id":"' + JsonEscape(JobID) + '"}'
  else
    Result := '{"ok":false,"error":"job not running or not found","job_id":"' + JsonEscape(JobID) + '"}';
end;

function TShellAgentTool.ChangeDir(const Path: string): string;
var
  R: TShellResult;
begin
  FSession.Execute('cd "' + StringReplace(Path, '"', '', [rfReplaceAll]) + '"', 0, R);
  Result := ResultJson(R, FSession.SessionID);
end;

function TShellAgentTool.ListJobs: string;
begin
  Result := '{"ok":true,"jobs":"' + JsonEscape(FSession.ListJobs) + '"}';
end;

end.