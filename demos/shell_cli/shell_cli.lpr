program shell_cli;

// zShell local command line runner: interactive REPL, one-shot -c command, or
// a script file executed line by line inside one stateful shell session.

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Session;

procedure PrintResult(const R: TShellResult);
begin
  if R.StdOut <> '' then
    WriteLn(R.StdOut);
  if R.StdErr <> '' then
    WriteLn('[stderr] ' + R.StdErr);
  if R.TimedOut then
    WriteLn('[timeout] command exceeded the time limit');
  if (not R.Ok) and (R.Error <> '') and (not R.TimedOut) then
    WriteLn('[error] ' + R.Error);
end;

procedure Usage;
begin
  WriteLn('zShell local CLI');
  WriteLn('  shell_cli                      interactive shell session');
  WriteLn('  shell_cli -c "command"         run one command and exit');
  WriteLn('  shell_cli -t 5000 -c "..."     command timeout in milliseconds (0 = none)');
  WriteLn('  shell_cli -C <dir>             initial working directory');
  WriteLn('  shell_cli -f <file>            run lines of a script file in one session');
  WriteLn('Builtins: cd|chdir, pwd, set|export KEY=VALUE, unset KEY, env, echo, history, jobs, kill <job-id>, help');
end;

function RunScript(Session: TShellSession; const FileName: string; TimeoutMS: Cardinal): Integer;
var
  Lines: TStringList;
  I: Integer;
  Line: string;
  R: TShellResult;
begin
  Result := 0;
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(FileName);
    for I := 0 to Lines.Count - 1 do
      begin
        Line := Trim(Lines[I]);
        if (Line = '') or (Line[1] = '#') then
          Continue;
        Session.Execute(Line, TimeoutMS, R);
        PrintResult(R);
        if not R.Ok then
          Result := 1
        else
          Result := Integer(R.ExitCode);
      end;
  finally
    Lines.Free;
  end;
end;

procedure RunRepl(Session: TShellSession);
var
  Line: string;
  R: TShellResult;
begin
  WriteLn('zShell interactive session. Type "exit" or "quit" to leave, "help" for builtins.');
  while True do
    begin
      Write('zshell ' + Session.WorkDir + '> ');
      ReadLn(Line);
      Line := Trim(Line);
      if Line = '' then
        Continue;
      if (Line = 'exit') or (Line = 'quit') then
        Break;
      Session.Execute(Line, 0, R);
      PrintResult(R);
    end;
end;

var
  I: Integer;
  Mode: string;
  Arg, WorkDir, Cmd, ScriptFile: string;
  TimeoutMS: Cardinal;
  Session: TShellSession;
  R: TShellResult;
begin
  Mode := 'repl';
  WorkDir := '';
  Cmd := '';
  ScriptFile := '';
  TimeoutMS := 60000;
  I := 1;
  while I <= ParamCount do
    begin
      Arg := ParamStr(I);
      if (Arg = '-c') and (I < ParamCount) then
        begin
          Inc(I);
          Mode := 'command';
          Cmd := ParamStr(I);
        end
      else if (Arg = '-f') and (I < ParamCount) then
        begin
          Inc(I);
          Mode := 'script';
          ScriptFile := ParamStr(I);
        end
      else if (Arg = '-C') and (I < ParamCount) then
        begin
          Inc(I);
          WorkDir := ParamStr(I);
        end
      else if (Arg = '-t') and (I < ParamCount) then
        begin
          Inc(I);
          TimeoutMS := StrToIntDef(ParamStr(I), 60000);
        end
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then
        begin
          Usage;
          ExitCode := 0;
          Exit;
        end
      else
        begin
          WriteLn('unknown argument: ' + Arg);
          Usage;
          ExitCode := 2;
          Exit;
        end;
      Inc(I);
    end;

  Session := TShellSession.Create('cli', WorkDir);
  try
    if Mode = 'command' then
      begin
        Session.Execute(Cmd, TimeoutMS, R);
        PrintResult(R);
        if R.Ok then
          ExitCode := Integer(R.ExitCode)
        else
          ExitCode := 1;
      end
    else if Mode = 'script' then
      begin
        if not FileExists(ScriptFile) then
          begin
            WriteLn('script not found: ' + ScriptFile);
            ExitCode := 2;
            Exit;
          end;
        ExitCode := RunScript(Session, ScriptFile, TimeoutMS);
      end
    else
      RunRepl(Session);
  finally
    Session.Free;
  end;
end.