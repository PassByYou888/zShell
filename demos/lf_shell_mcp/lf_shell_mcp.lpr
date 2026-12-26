program lf_shell_mcp;

// zShell MCP gateway over LingoFuse.
// Exposes zShell remote tools (ping / exec / put_file / get_file / jobs / kill)
// as a standard MCP JSON-RPC 2.0 server:
//   * --stdio: one JSON-RPC message per line on stdin/stdout (stdout is pure JSON)
//   * --http <host:port>: Streamable HTTP endpoint POST /mcp (JSON reply),
//     plus GET /health. Optional Bearer / X-MCP-Token authentication.
// Z-AgentHub can register this server in sources.mcp_servers (transport http
// or stdio) and re-expose its tools through the Hub MCP endpoint /mcp.
//
//   lf_shell_mcp --endpoint 127.0.0.1:19890 --password lf-pass-1 \
//                --session mcp --download-dir .\downloads \
//                --http 127.0.0.1:19891 --token mcp-token
//   lf_shell_mcp --endpoint 127.0.0.1:19890 --password lf-pass-1 --stdio

{$IFDEF FPC}
{$mode delphi}{$H+}
{$ENDIF}

uses
  {$IFDEF UNIX}{$IFDEF FPC}cthreads,{$ENDIF}{$ENDIF}
  SysUtils, Classes, Z.Core, Z.PascalStrings, Z.Status, Z.Shell.Protocol, Z.Shell.LingoFuse,
  Z.Shell.MCP;

procedure Usage;
begin
  WriteLn('zShell MCP gateway over LingoFuse');
  WriteLn('  lf_shell_mcp --endpoint 127.0.0.1:9898 [--password secret] [--app ZShell]');
  WriteLn('               [--session default] [--cwd remote-default-cwd]');
  WriteLn('               [--download-dir local-dir] [--server-name zshell-mcp]');
  WriteLn('               [--stdio]  OR  [--http 127.0.0.1:19891]');
  WriteLn('               [--http-path /mcp] [--token bearer-token] [--run-ms 0]');
  WriteLn('  --stdio : MCP JSON-RPC per line on stdin/stdout (diagnostics on stderr)');
  WriteLn('  --http  : Streamable HTTP endpoint POST /mcp and GET /health');
  WriteLn('  Tools  : zshell_ping, zshell_exec, zshell_put_file, zshell_get_file,');
  WriteLn('           zshell_list_jobs, zshell_kill_job');
end;

var
  ParamIndex: Integer;

function NextArg: string;
begin
  Inc(ParamIndex);
  if ParamIndex <= ParamCount then
    Result := ParamStr(ParamIndex)
  else
    Result := '';
end;

var
  I: Integer;
  Arg, AppName, Endpoint, Password, SessionID, RemoteCwd, DownloadDir,
  ServerName, Transport, HttpListen, HttpPath, Token: string;
  RunMS: Int64;
  Client: TShellLFClient;
  Core: TShellMCPCore;
  HttpServer: TShellMCPHttpServer;
  Line, Resp: string;
  StartTick: TTimeTick;
  Info: string;
begin
  ParamIndex := 0;
  AppName := C_ZSHELL_LF_APP_DEFAULT;
  Endpoint := C_ZSHELL_LF_ADDR_DEFAULT;
  Password := '';
  SessionID := 'mcp';
  RemoteCwd := '';
  DownloadDir := '';
  ServerName := C_ZSHELL_MCP_SERVER_DEFAULT;
  Transport := 'stdio';
  HttpListen := '127.0.0.1:19891';
  HttpPath := C_ZSHELL_MCP_HTTP_PATH;
  Token := '';
  RunMS := 0;

  I := 1;
  while I <= ParamCount do
    begin
      ParamIndex := I;
      Arg := ParamStr(I);
      if Arg = '--app' then AppName := NextArg
      else if Arg = '--endpoint' then Endpoint := NextArg
      else if Arg = '--password' then Password := NextArg
      else if Arg = '--session' then SessionID := NextArg
      else if Arg = '--cwd' then RemoteCwd := NextArg
      else if Arg = '--download-dir' then DownloadDir := NextArg
      else if Arg = '--server-name' then ServerName := NextArg
      else if Arg = '--transport' then Transport := LowerCase(NextArg)
      else if Arg = '--http' then begin Transport := 'http'; HttpListen := NextArg; end
      else if Arg = '--http-listen' then begin Transport := 'http'; HttpListen := NextArg; end
      else if Arg = '--http-path' then HttpPath := NextArg
      else if Arg = '--token' then Token := NextArg
      else if Arg = '--run-ms' then RunMS := StrToInt64Def(NextArg, 0)
      else if Arg = '--stdio' then Transport := 'stdio'
      else if (Arg = '-h') or (Arg = '--help') or (Arg = '/?') then begin Usage; Exit; end
      else
        begin
          WriteLn(StdErr, 'unknown argument: ' + Arg);
          Usage;
          ExitCode := 2;
          Exit;
        end;
      I := ParamIndex + 1;
    end;

  if Transport = '' then Transport := 'stdio';
  if (Transport <> 'stdio') and (Transport <> 'http') then
    begin
      WriteLn(StdErr, 'unsupported transport: ' + Transport);
      ExitCode := 2;
      Exit;
    end;
  if (Transport = 'http') and (Trim(DownloadDir) <> '') then
    ForceDirectories(ExpandFileName(Trim(DownloadDir)));
  if Trim(DownloadDir) <> '' then
    DownloadDir := ExpandFileName(Trim(DownloadDir));

  Client := TShellLFClient.Create(AppName, Endpoint);
  Core := nil;
  HttpServer := nil;
  try
    if not Client.Connect('', Password, 15000) then
      begin
        WriteLn(StdErr, '[error] connect failed: ' + Client.LastError);
        ExitCode := 1;
        Exit;
      end;
    if not Client.Ping(Info, 15000) then
      begin
        WriteLn(StdErr, '[error] ping failed: ' + Info);
        Client.Disconnect;
        ExitCode := 1;
        Exit;
      end;
    WriteLn(StdErr, '[node] ' + Info);

    Core := TShellMCPCore.Create(Client, ServerName, SessionID, RemoteCwd, DownloadDir, AppName);

    if Transport = 'stdio' then
      begin
        WriteLn(StdErr, '[ready] zShell MCP stdio server="' + ServerName +
          '" endpoint="' + Endpoint + '" tools=6');
        Flush(StdErr);
        while not EOF(Input) do
          begin
            ReadLn(Line);
            if (Length(Line) >= 3) and (Line[1] = #$EF) and (Line[2] = #$BB) and (Line[3] = #$BF) then
              Delete(Line, 1, 3);
            Line := Trim(Line);
            if Line = '' then
              Continue;
            Core.HandleJson(Line, Resp);
            if Resp <> '' then
              begin
                WriteLn(Output, Resp);
                Flush(Output);
              end;
          end;
        Client.Disconnect;
      end
    else
      begin
        HttpServer := TShellMCPHttpServer.Create(Core, HttpListen, HttpPath, Token);
        if not HttpServer.Start then
          begin
            WriteLn(StdErr, '[error] MCP HTTP start failed: ' + HttpServer.LastError);
            Client.Disconnect;
            ExitCode := 1;
            Exit;
          end;
        WriteLn(StdErr, '[ready] zShell MCP http="http://' + HttpServer.BindHost + ':' +
          IntToStr(HttpServer.Port) + HttpServer.Path + '" tools=6 token=' +
          BoolToStr(Trim(Token) <> '', 'True', 'False'));
        Flush(StdErr);
        StartTick := GetTimeTick;
        while True do
          begin
            Sleep(150);
            if (RunMS > 0) and ((GetTimeTick - StartTick) >= TTimeTick(RunMS)) then
              Break;
          end;
        HttpServer.Stop;
        WriteLn(StdErr, '[stopped] requests=' + IntToStr(HttpServer.RequestCount));
        HttpServer.Free;
        HttpServer := nil;
        Client.Disconnect;
      end;
  finally
    HttpServer.Free;
    Core.Free;
    Client.Free;
  end;
end.