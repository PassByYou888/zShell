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
unit Z.Shell.Session;

// zShell core session: cross-platform shell execution, builtin commands,
// working directory/environment state and background jobs.
// Builds on Z.ShellRunner (from the bundled zNetV2 copy) for real process IO.

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  Classes, SysUtils, Z.Core, Z.PascalStrings, Z.Status, Z.ShellRunner
  {$IFDEF MSWINDOWS}
  {$IFDEF FPC}, Windows{$ELSE}, Winapi.Windows{$ENDIF}
  {$ELSE}
  , BaseUnix
  {$ENDIF}
  ;

{$IFDEF MSWINDOWS}
{$IFNDEF FPC}
{$DEFINE ZSHELL_DELPHI_WIN}
{$ENDIF}
{$ENDIF}

type
  TShellResult = record
    Ok: Boolean;
    ExitCode: Cardinal;
    TimedOut: Boolean;
    StdOut: string;
    StdErr: string;
    Error: string;
    DurationMS: TTimeTick;
  end;

  TShellJobState = (jsRunning, jsDone, jsKilled, jsFailed);

  TShellSession = class;

  // Thread-safe line collector fed by TShellRunner reader threads.
  TShellLineCollector = class
  private
    FLock: TCritical;
    FOutLines: TStringList;
    FErrLines: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure CollectOut(Sender: TShellRunner; const Line: TPascalString; const IsError: Boolean);
    procedure CollectErr(Sender: TShellRunner; const Line: TPascalString; const IsError: Boolean);
    function OutText: string;
    function ErrText: string;
    function OutCount: Integer;
    function ErrCount: Integer;
  end;

  TShellJob = class
  private
    FID: string;
    FCommand: string;
    FName: string;
    FSession: TShellSession;
    FLock: TCritical;
    FState: TShellJobState;
    FKilled: Boolean;
    FCollector: TShellLineCollector;
    FRunner: TShellRunner;
    FResult: TShellResult;
    FStartTick: TTimeTick;
    FEndTick: TTimeTick;
    FThread: TThread;
    FTempFile: string;
    FTimeoutMS: Cardinal;
  public
    constructor Create(const AID, ACommand, AName: string; ASession: TShellSession);
    destructor Destroy; override;
    function SnapshotState: TShellJobState;
    function SnapshotResult: TShellResult;
    function IsFinished: Boolean;
    function Kill: Boolean;
    function WriteStdin(const Data: string): Boolean;
    function CloseStdin: Boolean;
    property ID: string read FID;
    property Command: string read FCommand;
    property Name: string read FName;
    property Lock: TCritical read FLock;
    property Runner: TShellRunner read FRunner write FRunner;
    property Collector: TShellLineCollector read FCollector;
    property State: TShellJobState read FState write FState;
    property Killed: Boolean read FKilled write FKilled;
    property ResultData: TShellResult read FResult write FResult;
    property StartTick: TTimeTick read FStartTick write FStartTick;
    property EndTick: TTimeTick read FEndTick write FEndTick;
    property ThreadObj: TThread read FThread write FThread;
    property TempFile: string read FTempFile write FTempFile;
    property TimeoutMS: Cardinal read FTimeoutMS write FTimeoutMS;
  end;

  TShellJobThread = class(TThread)
  private
    FJob: TShellJob;
  protected
    procedure Execute; override;
  public
    constructor Create(AJob: TShellJob);
  end;

  TShellSession = class
  private
    FSessionID: string;
    FWorkDir: string;
    FLock: TCritical;
    FEnv: TStringList;
    FHistory: TStringList;
    FJobs: TList;
    FNextJob: Integer;
    FTempSeq: Integer;
    function GetWorkDir: string;
    procedure SetWorkDir(const Value: string);
    function HandleBuiltin(const Command: string; out R: TShellResult): Boolean;
    function HomeDir: string;
    function ResolvePath(const P: string): string;
  public
    constructor Create(const ASessionID: string; const AStartDir: string = '');
    destructor Destroy; override;

    // Build the real command line passed to TShellRunner (platform shell + env).
    function BuildCommandLine(const Command: string; out TempFile: string): string;
    function IsBuiltinCommand(const Command: string): Boolean;

    // Synchronous execution. Returns True if the command was started and finished
    // (even with a non-zero exit code; check R.ExitCode / R.Ok).
    function Execute(const Command: string; TimeoutMS: Cardinal; out R: TShellResult): Boolean;

    // Background jobs.
    function Submit(const Command, JobName: string; TimeoutMS: Cardinal = 0): TShellJob;
    function FindJob(const JobID: string): TShellJob;
    function WaitJob(const JobID: string; TimeoutMS: Cardinal): Boolean;
    function KillJob(const JobID: string): Boolean;
    function WriteJobStdin(const JobID: string; const Data: string): Boolean;
    function CloseJobStdin(const JobID: string): Boolean;
    function ListJobs: string;
    function HistoryText: string;
    function EnvText: string;
    function EnvPrefix: string;
    // Public path resolver used by transports (e.g. get_file/put_file).
    function ResolvePathEx(const P: string): string;

    property SessionID: string read FSessionID;
    property WorkDir: string read GetWorkDir write SetWorkDir;
    property History: TStringList read FHistory;
    property Env: TStringList read FEnv;
  end;

function NewShellResult: TShellResult;
function ShellResultSummary(const R: TShellResult): string;
function ShellQuotePosix(const S: string): string;
function ZShellProcessID: Cardinal;
function ShellTempDir: string;

implementation

function NewShellResult: TShellResult;
begin
  Result.Ok := False;
  Result.ExitCode := 0;
  Result.TimedOut := False;
  Result.StdOut := '';
  Result.StdErr := '';
  Result.Error := '';
  Result.DurationMS := 0;
end;

function ShellQuotePosix(const S: string): string;
begin
  Result := '''' + StringReplace(S, '''', '''\''''', [rfReplaceAll]) + '''';
end;

function ZShellProcessID: Cardinal;
begin
  {$IFDEF MSWINDOWS}
  Result := Windows.GetCurrentProcessId;
  {$ELSE}
  Result := fpGetPid;
  {$ENDIF}
end;

function ShellTempDir: string;
begin
  Result := SysUtils.GetEnvironmentVariable('TEMP');
  if (Result = '') or (not DirectoryExists(Result)) then
    Result := SysUtils.GetEnvironmentVariable('TMP');
  if (Result = '') or (not DirectoryExists(Result)) then
    Result := SysUtils.GetEnvironmentVariable('TMPDIR');
  if (Result = '') or (not DirectoryExists(Result)) then
    Result := GetCurrentDir;
  Result := IncludeTrailingPathDelimiter(Result);
end;

function ShellResultSummary(const R: TShellResult): string;
begin
  Result := Format('ok=%s exit=%d timeout=%s out=%d err=%d ms=%d',
    [BoolToStr(R.Ok, True), R.ExitCode, BoolToStr(R.TimedOut, True),
    Length(R.StdOut), Length(R.StdErr), R.DurationMS]);
  if R.Error <> '' then
    Result := Result + ' error=' + R.Error;
end;

{ TShellLineCollector }

constructor TShellLineCollector.Create;
begin
  inherited Create;
  FLock := TCritical.Create('zShell.Collector');
  FOutLines := TStringList.Create;
  FErrLines := TStringList.Create;
end;

destructor TShellLineCollector.Destroy;
begin
  DisposeObjectAndNil(FLock);
  FOutLines.Free;
  FErrLines.Free;
  inherited Destroy;
end;

procedure TShellLineCollector.Clear;
begin
  FLock.Acquire;
  try
    FOutLines.Clear;
    FErrLines.Clear;
  finally
    FLock.Release;
  end;
end;

procedure TShellLineCollector.CollectOut(Sender: TShellRunner; const Line: TPascalString; const IsError: Boolean);
begin
  FLock.Acquire;
  try
    FOutLines.Add(Line.Text);
  finally
    FLock.Release;
  end;
end;

procedure TShellLineCollector.CollectErr(Sender: TShellRunner; const Line: TPascalString; const IsError: Boolean);
begin
  FLock.Acquire;
  try
    FErrLines.Add(Line.Text);
  finally
    FLock.Release;
  end;
end;

function TShellLineCollector.OutText: string;
var
  I: Integer;
begin
  Result := '';
  FLock.Acquire;
  try
    for I := 0 to FOutLines.Count - 1 do
      begin
        if I > 0 then
          Result := Result + #10;
        Result := Result + FOutLines[I];
      end;
  finally
    FLock.Release;
  end;
end;

function TShellLineCollector.ErrText: string;
var
  I: Integer;
begin
  Result := '';
  FLock.Acquire;
  try
    for I := 0 to FErrLines.Count - 1 do
      begin
        if I > 0 then
          Result := Result + #10;
        Result := Result + FErrLines[I];
      end;
  finally
    FLock.Release;
  end;
end;

function TShellLineCollector.OutCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FOutLines.Count;
  finally
    FLock.Release;
  end;
end;

function TShellLineCollector.ErrCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FErrLines.Count;
  finally
    FLock.Release;
  end;
end;

{ TShellJob }

constructor TShellJob.Create(const AID, ACommand, AName: string; ASession: TShellSession);
begin
  inherited Create;
  FID := AID;
  FCommand := ACommand;
  FName := AName;
  FSession := ASession;
  FLock := TCritical.Create('zShell.Job.' + AID);
  FState := jsRunning;
  FKilled := False;
  FCollector := TShellLineCollector.Create;
  FRunner := nil;
  FResult := NewShellResult;
  FStartTick := GetTimeTick;
  FEndTick := 0;
  FThread := nil;
  FTempFile := '';
  FTimeoutMS := 0;
end;

destructor TShellJob.Destroy;
begin
  Kill;
  if FThread <> nil then
    begin
      FThread.WaitFor;
      FreeAndNil(FThread);
    end;
  if FRunner <> nil then
    begin
      DisposeObject(FRunner);
      FRunner := nil;
    end;
  DisposeObject(FCollector);
  DisposeObjectAndNil(FLock);
  inherited Destroy;
end;

function TShellJob.SnapshotState: TShellJobState;
begin
  FLock.Acquire;
  try
    Result := FState;
  finally
    FLock.Release;
  end;
end;

function TShellJob.SnapshotResult: TShellResult;
begin
  FLock.Acquire;
  try
    Result := FResult;
  finally
    FLock.Release;
  end;
end;

function TShellJob.IsFinished: Boolean;
begin
  Result := SnapshotState in [jsDone, jsKilled, jsFailed];
end;

function TShellJob.Kill: Boolean;
var
  R: TShellRunner;
begin
  Result := False;
  FLock.Acquire;
  try
    if (FState = jsRunning) and (FRunner <> nil) then
      begin
        FKilled := True;
        R := FRunner;
        try
          Result := R.Terminate;
        except
          Result := False;
        end;
      end;
  finally
    FLock.Release;
  end;
end;

function TShellJob.WriteStdin(const Data: string): Boolean;
var
  R: TShellRunner;
begin
  Result := False;
  FLock.Acquire;
  try
    if (FState = jsRunning) and (FRunner <> nil) then
      begin
        R := FRunner;
        try
          Result := R.WriteStdin(RawByteString(Data));
        except
          Result := False;
        end;
      end;
  finally
    FLock.Release;
  end;
end;

function TShellJob.CloseStdin: Boolean;
var
  R: TShellRunner;
begin
  Result := False;
  FLock.Acquire;
  try
    if (FState = jsRunning) and (FRunner <> nil) then
      begin
        R := FRunner;
        try
          Result := R.CloseStdin;
        except
          Result := False;
        end;
      end;
  finally
    FLock.Release;
  end;
end;

{ TShellJobThread }

constructor TShellJobThread.Create(AJob: TShellJob);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FJob := AJob;
end;

procedure TShellJobThread.Execute;
var
  CmdLine, TempFile: string;
  R: TShellRunner;
  Res: TShellResult;
  Started: Boolean;
  StartTick, Deadline: TTimeTick;
  Job: TShellJob;
  FinishedState: TShellJobState;
begin
  Job := FJob;
  Res := NewShellResult;
  StartTick := GetTimeTick;

  // Builtin command inside a background job.
  if Job.FSession.IsBuiltinCommand(Job.Command) then
    begin
      Job.FSession.Execute(Job.Command, 0, Res);
      Job.Lock.Acquire;
      try
        Res.DurationMS := GetTimeTick - StartTick;
        Job.ResultData := Res;
        if Job.Killed then
          Job.State := jsKilled
        else if Res.Ok then
          Job.State := jsDone
        else
          Job.State := jsFailed;
        Job.EndTick := GetTimeTick;
      finally
        Job.Lock.Release;
      end;
      Exit;
    end;

  CmdLine := Job.FSession.BuildCommandLine(Job.Command, TempFile);
  R := TShellRunner.Create(CmdLine, Job.FSession.WorkDir);
  R.AutoShowStdOut := False;
  R.AutoShowStdErr := False;
  R.HideWindow := True;
  R.OnStdOutLine := Job.Collector.CollectOut;
  R.OnStdErrLine := Job.Collector.CollectErr;

  Job.Lock.Acquire;
  try
    Job.TempFile := TempFile;
    Job.Runner := R;
    Job.StartTick := StartTick;
  finally
    Job.Lock.Release;
  end;

  try
    Started := R.Start;
    if not Started then
      begin
        Res.Error := R.LastError;
        if Res.Error = '' then
          Res.Error := 'start failed';
        Res.Ok := False;
        FinishedState := jsFailed;
      end
    else
      begin
        if Job.TimeoutMS = 0 then
          R.WaitForExit(Cardinal($FFFFFFFF))
        else
          begin
            Deadline := GetTimeTick + TTimeTick(Job.TimeoutMS);
            while not R.WaitForExit(100) do
              begin
                if GetTimeTick >= Deadline then
                  begin
                    Res.TimedOut := True;
                    try
                      R.Terminate;
                    except
                    end;
                    R.WaitForExit(3000);
                    Break;
                  end;
              end;
          end;
        Res.ExitCode := R.ExitCode;
        Res.StdOut := Job.Collector.OutText;
        Res.StdErr := Job.Collector.ErrText;
        Res.Ok := True;
        if Job.Killed then
          begin
            Res.Ok := False;
            Res.Error := 'killed';
            FinishedState := jsKilled;
          end
        else if Res.TimedOut then
          begin
            Res.Ok := False;
            Res.Error := 'timeout';
            FinishedState := jsFailed;
          end
        else
          FinishedState := jsDone;
      end;
  except
    on E: Exception do
      begin
        Res.Ok := False;
        Res.Error := E.Message;
        FinishedState := jsFailed;
        Started := False;
      end;
  end;

  Res.DurationMS := GetTimeTick - StartTick;

  Job.Lock.Acquire;
  try
    Job.ResultData := Res;
    Job.State := FinishedState;
    Job.EndTick := GetTimeTick;
  finally
    Job.Lock.Release;
  end;

  if TempFile <> '' then
    begin
      try
        SysUtils.DeleteFile(TempFile);
      except
      end;
    end;
end;

{ TShellSession }

constructor TShellSession.Create(const ASessionID: string; const AStartDir: string);
begin
  inherited Create;
  FSessionID := ASessionID;
  if FSessionID = '' then
    FSessionID := 'default';
  FLock := TCritical.Create('zShell.Session.' + FSessionID);
  FEnv := TStringList.Create;
  FEnv.NameValueSeparator := '=';
  FEnv.CaseSensitive := False;
  FHistory := TStringList.Create;
  FJobs := TList.Create;
  FNextJob := 0;
  FTempSeq := 0;
  if (AStartDir <> '') and DirectoryExists(AStartDir) then
    FWorkDir := ExcludeTrailingPathDelimiter(ExpandFileName(AStartDir))
  else
    FWorkDir := ExcludeTrailingPathDelimiter(GetCurrentDir);
end;

destructor TShellSession.Destroy;
var
  I: Integer;
  Job: TShellJob;
begin
  if FJobs <> nil then
    begin
      for I := 0 to FJobs.Count - 1 do
        begin
          Job := TShellJob(FJobs[I]);
          try
            Job.Kill;
          except
          end;
        end;
      for I := 0 to FJobs.Count - 1 do
        Job := TShellJob(FJobs[I]);
      for I := FJobs.Count - 1 downto 0 do
        begin
          Job := TShellJob(FJobs[I]);
          FJobs[I] := nil;
          try
            Job.Free;
          except
          end;
        end;
      FJobs.Free;
    end;
  FHistory.Free;
  FEnv.Free;
  DisposeObjectAndNil(FLock);
  inherited Destroy;
end;

function TShellSession.HomeDir: string;
begin
  Result := SysUtils.GetEnvironmentVariable('USERPROFILE');
  if Result = '' then
    Result := SysUtils.GetEnvironmentVariable('HOME');
  if Result = '' then
    Result := GetCurrentDir;
end;

function TShellSession.GetWorkDir: string;
begin
  FLock.Acquire;
  try
    Result := FWorkDir;
  finally
    FLock.Release;
  end;
end;

procedure TShellSession.SetWorkDir(const Value: string);
begin
  if (Value <> '') and DirectoryExists(Value) then
    begin
      FLock.Acquire;
      try
        FWorkDir := ExcludeTrailingPathDelimiter(ExpandFileName(Value));
      finally
        FLock.Release;
      end;
    end;
end;

function TShellSession.ResolvePath(const P: string): string;
var
  S: string;
begin
  S := Trim(P);
  if (S = '') or (S = '~') then
    Exit(HomeDir);
  if (Length(S) > 1) and (S[1] = '~') and ((S[2] = '/') or (S[2] = '\')) then
    S := HomeDir + Copy(S, 2, MaxInt);
  {$IFDEF MSWINDOWS}
  S := StringReplace(S, '/', '\', [rfReplaceAll]);
  {$ENDIF}
  if not IsPathDelimiter(S, 1) then
    begin
      // Windows drive-relative or drive-qualified absolute path.
      if not ((Length(S) >= 2) and (S[2] = ':')) then
        S := IncludeTrailingPathDelimiter(GetWorkDir) + S;
    end;
  Result := ExcludeTrailingPathDelimiter(ExpandFileName(S));
end;

function TShellSession.ResolvePathEx(const P: string): string;
begin
  Result := ResolvePath(P);
end;

function TShellSession.EnvPrefix: string;
var
  I: Integer;
  N, V: string;
begin
  Result := '';
  FLock.Acquire;
  try
    for I := 0 to FEnv.Count - 1 do
      begin
        N := FEnv.Names[I];
        V := FEnv.ValueFromIndex[I];
        if N = '' then
          Continue;
        {$IFDEF MSWINDOWS}
        Result := Result + 'set "' + N + '=' + V + '" && ';
        {$ELSE}
        Result := Result + 'export ' + N + '=' + ShellQuotePosix(V) + '; ';
        {$ENDIF}
      end;
  finally
    FLock.Release;
  end;
end;

function TShellSession.BuildCommandLine(const Command: string; out TempFile: string): string;
var
  Lines: TStringList;
  I: Integer;
  N, V: string;
begin
  TempFile := '';
  {$IFDEF MSWINDOWS}
  FLock.Acquire;
  try
    if FEnv.Count > 0 then
      begin
        // cmd expands %VAR% before the first command runs, so environment
        // overrides are applied through a tiny temporary .cmd wrapper that sets
        // variables on their own lines and then runs the user command.
        Inc(FTempSeq);
        TempFile := ShellTempDir + 'zshell_env_' + IntToStr(ZShellProcessID) + '_' +
          IntToStr(FTempSeq) + '.cmd';
        Lines := TStringList.Create;
        try
          Lines.Add('@echo off');
          for I := 0 to FEnv.Count - 1 do
            begin
              N := FEnv.Names[I];
              V := FEnv.ValueFromIndex[I];
              if N <> '' then
                Lines.Add('set "' + N + '=' + V + '"');
            end;
          Lines.Add(StringReplace(Command, #13#10, #10, [rfReplaceAll]));
          Lines.Add('exit /b %errorlevel%');
          Lines.SaveToFile(TempFile);
        finally
          Lines.Free;
        end;
      end;
  finally
    FLock.Release;
  end;
  if TempFile <> '' then
    Result := 'cmd.exe /d /s /c "' + TempFile + '"'
  else
    Result := 'cmd.exe /d /s /c "' + Command + '"';
  {$ELSE}
  Result := EnvPrefix + Command;
  {$ENDIF}
end;

function TShellSession.IsBuiltinCommand(const Command: string): Boolean;
var
  S, Name: string;
  I: Integer;
begin
  Result := False;
  S := Trim(Command);
  if S = '' then
    Exit;
  // Shell syntax means the platform shell must interpret the line.
  for I := 1 to Length(S) do
    if S[I] in ['|', '>', '<', '&', ';', #10, #13, '(', ')', '$', '`', '%'] then
      Exit(False);
  I := 1;
  while (I <= Length(S)) and not (S[I] in [' ', #9]) do
    Inc(I);
  Name := LowerCase(Copy(S, 1, I - 1));
  if (Name = 'cd') or (Name = 'chdir') or (Name = 'pwd') or (Name = 'set') or
    (Name = 'export') or (Name = 'unset') or (Name = 'env') or (Name = 'echo') or
    (Name = 'help') or (Name = 'history') or (Name = 'jobs') or (Name = 'kill') then
    Result := True;
end;

function TShellSession.HandleBuiltin(const Command: string; out R: TShellResult): Boolean;
var
  S, Name, Arg, Key, Val: string;
  I, P: Integer;

  procedure SetError(const Msg: string);
  begin
    R.Ok := False;
    R.Error := Msg;
    R.StdErr := Msg;
  end;

begin
  Result := True;
  R := NewShellResult;
  S := Trim(Command);
  I := 1;
  while (I <= Length(S)) and not (S[I] in [' ', #9]) do
    Inc(I);
  Name := LowerCase(Copy(S, 1, I - 1));
  Arg := Trim(Copy(S, I, MaxInt));

  if (Name = 'cd') or (Name = 'chdir') then
    begin
      if Arg = '' then
        Arg := HomeDir;
      // Strip matching double or single quotes so `cd "dir"` (Windows style)
      // and `cd 'dir'` (POSIX style) both resolve the real directory.
      if (Length(Arg) >= 2) and
        (((Arg[1] = '"') and (Arg[Length(Arg)] = '"')) or
         ((Arg[1] = '''') and (Arg[Length(Arg)] = ''''))) then
        Arg := Copy(Arg, 2, Length(Arg) - 2);
      P := 0;
      Val := ResolvePath(Arg);
      if DirectoryExists(Val) then
        begin
          SetWorkDir(Val);
          R.Ok := True;
        end
      else
        SetError('cd: no such directory: ' + Arg);
      Exit;
    end;

  if Name = 'pwd' then
    begin
      R.StdOut := GetWorkDir;
      R.Ok := True;
      Exit;
    end;

  if (Name = 'set') or (Name = 'export') then
    begin
      if Arg = '' then
        begin
          R.StdOut := EnvText;
          R.Ok := True;
          Exit;
        end;
      P := Pos('=', Arg);
      if P > 0 then
        begin
          Key := Trim(Copy(Arg, 1, P - 1));
          Val := Copy(Arg, P + 1, MaxInt);
        end
      else
        begin
          Key := Arg;
          Val := '';
        end;
      if Key = '' then
        begin
          SetError('set: invalid variable name');
          Exit;
        end;
      FLock.Acquire;
      try
        FEnv.Values[Key] := Val;
      finally
        FLock.Release;
      end;
      R.Ok := True;
      Exit;
    end;

  if Name = 'unset' then
    begin
      FLock.Acquire;
      try
        P := FEnv.IndexOfName(Arg);
        if P >= 0 then
          FEnv.Delete(P);
      finally
        FLock.Release;
      end;
      R.Ok := True;
      Exit;
    end;

  if Name = 'env' then
    begin
      R.StdOut := EnvText;
      R.Ok := True;
      Exit;
    end;

  if Name = 'echo' then
    begin
      if (Length(Arg) >= 2) and (Arg[1] = '"') and (Arg[Length(Arg)] = '"') then
        Arg := Copy(Arg, 2, Length(Arg) - 2);
      R.StdOut := Arg;
      R.Ok := True;
      Exit;
    end;

  if Name = 'help' then
    begin
      R.StdOut := 'zShell builtins: cd|chdir, pwd, set|export KEY=VALUE, unset KEY, env, echo, history, jobs, kill <job-id>, help' + #10 +
        'Anything else runs through the platform shell (cmd.exe on Windows, /bin/sh on Unix).';
      R.Ok := True;
      Exit;
    end;

  if Name = 'history' then
    begin
      R.StdOut := HistoryText;
      R.Ok := True;
      Exit;
    end;

  if Name = 'jobs' then
    begin
      R.StdOut := ListJobs;
      R.Ok := True;
      Exit;
    end;

  if Name = 'kill' then
    begin
      if KillJob(Arg) then
        begin
          R.StdOut := 'kill: ' + Arg;
          R.Ok := True;
        end
      else
        SetError('kill: job not running or not found: ' + Arg);
      Exit;
    end;

  Result := False;
end;

function TShellSession.Execute(const Command: string; TimeoutMS: Cardinal; out R: TShellResult): Boolean;
var
  S, CmdLine, TempFile: string;
  Collector: TShellLineCollector;
  Runner: TShellRunner;
  StartTick: TTimeTick;
  WaitOk, Started: Boolean;
begin
  R := NewShellResult;
  S := Trim(Command);
  if S = '' then
    begin
      R.Error := 'empty command';
      Result := False;
      Exit;
    end;
  FLock.Acquire;
  try
    FHistory.Add(Command);
  finally
    FLock.Release;
  end;

  StartTick := GetTimeTick;

  if IsBuiltinCommand(Command) then
    begin
      HandleBuiltin(Command, R);
      R.DurationMS := GetTimeTick - StartTick;
      Result := R.Ok;
      Exit;
    end;

  Collector := TShellLineCollector.Create;
  TempFile := '';
  try
    CmdLine := BuildCommandLine(Command, TempFile);
    Runner := TShellRunner.Create(CmdLine, GetWorkDir);
    try
      Runner.AutoShowStdOut := False;
      Runner.AutoShowStdErr := False;
      Runner.HideWindow := True;
      Runner.OnStdOutLine := Collector.CollectOut;
      Runner.OnStdErrLine := Collector.CollectErr;
      Started := Runner.Start;
      if not Started then
        begin
          R.Ok := False;
          R.Error := Runner.LastError;
          if R.Error = '' then
            R.Error := 'start failed';
          R.DurationMS := GetTimeTick - StartTick;
          Exit(False);
        end;
      if TimeoutMS = 0 then
        TimeoutMS := Cardinal($FFFFFFFF);
      WaitOk := Runner.WaitForExit(TimeoutMS);
      if not WaitOk then
        begin
          R.TimedOut := True;
          R.Ok := False;
          R.Error := 'timeout';
          try
            Runner.Terminate;
          except
          end;
          Runner.WaitForExit(3000);
        end
      else
        begin
          R.Ok := True;
          R.ExitCode := Runner.ExitCode;
        end;
      R.StdOut := Collector.OutText;
      R.StdErr := Collector.ErrText;
      R.DurationMS := GetTimeTick - StartTick;
      Result := WaitOk;
    finally
      DisposeObject(Runner);
    end;
  finally
    DisposeObject(Collector);
    if TempFile <> '' then
      begin
        try
          SysUtils.DeleteFile(TempFile);
        except
        end;
      end;
  end;
end;

function TShellSession.Submit(const Command, JobName: string; TimeoutMS: Cardinal): TShellJob;
var
  ID: string;
  LocalName: string;
  Job: TShellJob;
  Th: TShellJobThread;
begin
  Result := nil;
  if Trim(Command) = '' then
    Exit;
  FLock.Acquire;
  try
    Inc(FNextJob);
    ID := 'job-' + IntToStr(FNextJob);
    FHistory.Add(Command);
    LocalName := JobName;
    if LocalName = '' then
      LocalName := 'job' + IntToStr(FNextJob);
    Job := TShellJob.Create(ID, Command, LocalName, Self);
    Job.TimeoutMS := TimeoutMS;
    FJobs.Add(Job);
    Th := TShellJobThread.Create(Job);
    Job.ThreadObj := Th;
    Th.Start;
    Result := Job;
  finally
    FLock.Release;
  end;
end;

function TShellSession.FindJob(const JobID: string): TShellJob;
var
  I: Integer;
begin
  Result := nil;
  FLock.Acquire;
  try
    for I := 0 to FJobs.Count - 1 do
      if SameText(TShellJob(FJobs[I]).ID, JobID) then
        begin
          Result := TShellJob(FJobs[I]);
          Break;
        end;
  finally
    FLock.Release;
  end;
end;

function TShellSession.WaitJob(const JobID: string; TimeoutMS: Cardinal): Boolean;
var
  Job: TShellJob;
  StartTick: TTimeTick;
begin
  Result := False;
  Job := FindJob(JobID);
  if Job = nil then
    Exit;
  StartTick := GetTimeTick;
  while not Job.IsFinished do
    begin
      if (TimeoutMS <> Cardinal($FFFFFFFF)) and ((GetTimeTick - StartTick) >= TimeoutMS) then
        Exit(False);
      Sleep(10);
    end;
  Result := True;
end;

function TShellSession.KillJob(const JobID: string): Boolean;
var
  Job: TShellJob;
begin
  Job := FindJob(JobID);
  if Job = nil then
    Exit(False);
  Result := Job.Kill;
end;

function TShellSession.WriteJobStdin(const JobID: string; const Data: string): Boolean;
var
  Job: TShellJob;
begin
  Job := FindJob(JobID);
  if Job = nil then
    Exit(False);
  Result := Job.WriteStdin(Data);
end;

function TShellSession.CloseJobStdin(const JobID: string): Boolean;
var
  Job: TShellJob;
begin
  Job := FindJob(JobID);
  if Job = nil then
    Exit(False);
  Result := Job.CloseStdin;
end;

function TShellSession.ListJobs: string;
var
  I: Integer;
  Job: TShellJob;
  St: TShellJobState;
  StateText: string;
begin
  Result := '';
  FLock.Acquire;
  try
    if FJobs.Count = 0 then
      Exit('(no jobs)');
    for I := 0 to FJobs.Count - 1 do
      begin
        Job := TShellJob(FJobs[I]);
        St := Job.SnapshotState;
        case St of
          jsRunning: StateText := 'running';
          jsDone: StateText := 'done';
          jsKilled: StateText := 'killed';
          jsFailed: StateText := 'failed';
        end;
        Result := Result + Format('%s  [%s]  %s  %s', [Job.ID, StateText, Job.Name, Job.Command]);
        if I < FJobs.Count - 1 then
          Result := Result + #10;
      end;
  finally
    FLock.Release;
  end;
end;

function TShellSession.HistoryText: string;
var
  I: Integer;
begin
  Result := '';
  FLock.Acquire;
  try
    for I := 0 to FHistory.Count - 1 do
      begin
        if I > 0 then
          Result := Result + #10;
        Result := Result + IntToStr(I + 1) + '  ' + FHistory[I];
      end;
  finally
    FLock.Release;
  end;
end;

function TShellSession.EnvText: string;
var
  I: Integer;
begin
  Result := '';
  FLock.Acquire;
  try
    for I := 0 to FEnv.Count - 1 do
      begin
        if I > 0 then
          Result := Result + #10;
        Result := Result + FEnv.Names[I] + '=' + FEnv.ValueFromIndex[I];
      end;
  finally
    FLock.Release;
  end;
  if Result = '' then
    Result := '(no session environment overrides)';
end;

initialization
  // zShell captures output through callbacks; keep the shared runner quiet by default.
  Enabled_ShellRunnerLog := False;
  DoStatus_ShellRunnerLog := False;

end.