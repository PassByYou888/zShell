program agent_tool_demo;

// Simulated AI-agent tool loop on top of zShell: prints the JSON tool schema,
// then performs a scripted sequence of tool calls (exec, env, cd, background
// job, stdin, kill) and prints each JSON tool result.

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session, Z.Shell.Agent;

procedure Call(const ToolName, Args, ResultJson: string);
begin
  WriteLn('TOOL  ' + ToolName + ' ' + Args);
  WriteLn('RESULT ' + ResultJson);
  WriteLn('');
end;

var
  Agent: TShellAgentTool;
  JobJson, JobID, Out: string;
  P: Integer;
  SleepCmd: string;
begin
  Agent := TShellAgentTool.Create(GetCurrentDir);
  try
    WriteLn('=== zShell agent tool schema ===');
    WriteLn(Agent.DescribeTools);
    WriteLn('');

    WriteLn('=== simulated agent tool calls ===');

    Out := Agent.RunCommand('echo hello from zShell agent tool', 10000);
    Call('shell_exec', '{"command":"echo hello from zShell agent tool"}', Out);

    Out := Agent.RunCommand('set AGENT_ID=demo-001', 10000);
    Call('shell_exec', '{"command":"set AGENT_ID=demo-001"}', Out);

    {$IFDEF MSWINDOWS}
    Out := Agent.RunCommand('echo %AGENT_ID%', 10000);
    {$ELSE}
    Out := Agent.RunCommand('echo $AGENT_ID', 10000);
    {$ENDIF}
    Call('shell_exec', '{"command":"echo $AGENT_ID"}', Out);

    Out := Agent.ChangeDir('.');
    Call('shell_cd', '{"path":"."}', Out);

    Out := Agent.RunCommand('pwd', 10000);
    Call('shell_exec', '{"command":"pwd"}', Out);

    {$IFDEF MSWINDOWS}
    SleepCmd := 'ping -n 4 127.0.0.1 >nul & echo bg-done';
    {$ELSE}
    SleepCmd := 'sleep 1; echo bg-done';
    {$ENDIF}
    JobJson := Agent.StartJob(SleepCmd, 'demo-background');
    Call('shell_start_job', '{"command":"' + SleepCmd + '"}', JobJson);

    JobID := '';
    P := Pos('"job_id":"', JobJson);
    if P > 0 then
      begin
        JobID := Copy(JobJson, P + 10, MaxInt);
        JobID := Copy(JobID, 1, Pos('"', JobID) - 1);
      end;
    if JobID <> '' then
      begin
        Out := Agent.GetJob(JobID, 8000);
        Call('shell_job_status', '{"job_id":"' + JobID + '","wait_ms":8000}', Out);
      end;

    {$IFDEF MSWINDOWS}
    SleepCmd := 'findstr /R "."';
    {$ELSE}
    SleepCmd := 'cat';
    {$ENDIF}
    JobJson := Agent.StartJob(SleepCmd, 'stdin-echo');
    Call('shell_start_job', '{"command":"' + SleepCmd + '"}', JobJson);
    JobID := '';
    P := Pos('"job_id":"', JobJson);
    if P > 0 then
      begin
        JobID := Copy(JobJson, P + 10, MaxInt);
        JobID := Copy(JobID, 1, Pos('"', JobID) - 1);
      end;
    if JobID <> '' then
      begin
        Sleep(200);
        Out := Agent.SendStdin(JobID, 'hello stdin from agent' + #13#10);
        Call('shell_job_stdin', '{"job_id":"' + JobID + '","data":"hello stdin from agent\\r\\n"}', Out);
        Out := Agent.CloseStdin(JobID);
        Call('shell_job_close_stdin', '{"job_id":"' + JobID + '"}', Out);
        Out := Agent.GetJob(JobID, 5000);
        Call('shell_job_status', '{"job_id":"' + JobID + '","wait_ms":5000}', Out);
      end;

    {$IFDEF MSWINDOWS}
    SleepCmd := 'ping -n 30 127.0.0.1 >nul';
    {$ELSE}
    SleepCmd := 'sleep 30';
    {$ENDIF}
    JobJson := Agent.StartJob(SleepCmd, 'long-running');
    Call('shell_start_job', '{"command":"' + SleepCmd + '"}', JobJson);
    JobID := '';
    P := Pos('"job_id":"', JobJson);
    if P > 0 then
      begin
        JobID := Copy(JobJson, P + 10, MaxInt);
        JobID := Copy(JobID, 1, Pos('"', JobID) - 1);
      end;
    if JobID <> '' then
      begin
        Sleep(300);
        Out := Agent.KillJob(JobID);
        Call('shell_job_kill', '{"job_id":"' + JobID + '"}', Out);
        Out := Agent.GetJob(JobID, 3000);
        Call('shell_job_status', '{"job_id":"' + JobID + '","wait_ms":3000}', Out);
      end;

    Out := Agent.ListJobs;
    Call('shell_jobs', '{}', Out);
  finally
    Agent.Free;
  end;
end.