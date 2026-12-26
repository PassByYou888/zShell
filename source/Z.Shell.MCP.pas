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
unit Z.Shell.MCP;

// zShell MCP (Model Context Protocol) server core:
//   * JSON-RPC 2.0 handler for initialize / tools/list / tools/call
//   * zShell tools backed by TShellLFClient (LingoFuse TCP node)
//   * Streamable HTTP transport (single JSON response per POST) and helper
//     HTTP POST client used by the studio demo to call Z-AgentHub /mcp.
// All source text in this unit is ASCII so it compiles on every platform and
// code page without extra encoding switches.

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Sockets, Z.Core, Z.PascalStrings, Z.Status, Z.FP.Net.SocketAPI,
  Z.Shell.Protocol, Z.Shell.LingoFuse;

const
  C_ZSHELL_MCP_PROTOCOL_DEFAULT = '2025-06-18';
  C_ZSHELL_MCP_SERVER_DEFAULT = 'zshell-mcp';
  C_ZSHELL_MCP_VERSION = '1.0.0';
  C_ZSHELL_MCP_HTTP_PATH = '/mcp';

type
  TShellJsonKind = (jkNull, jkBool, jkNumber, jkString, jkArray, jkObject);

  TShellJson = class
  public
    Kind: TShellJsonKind;
    BoolVal: Boolean;
    NumVal: Double;
    StrVal: string;
    Keys: TStringList;
    Values: TList;
    constructor Create(AKind: TShellJsonKind);
    destructor Destroy; override;
    function AddArrayItem(AKind: TShellJsonKind): TShellJson;
    function AddObjectItem(const AKey: string; AKind: TShellJsonKind): TShellJson;
    function Find(const AKey: string): TShellJson;
    function Has(const AKey: string): Boolean;
    function GetString(const AKey, ADefault: string): string;
    function GetInt(const AKey: string; ADefault: Int64): Int64;
    function GetBool(const AKey: string; ADefault: Boolean): Boolean;
    function AsJson: string;
  end;

function JsonParse(const S: string; out Root: TShellJson; out Err: string): Boolean;
function JsonQuote(const S: string): string;
function JsonObj: TShellJson;
function JsonArr: TShellJson;
function JsonStrVal(const S: string): TShellJson;
function JsonIntVal(const N: Int64): TShellJson;
function JsonBoolVal(const B: Boolean): TShellJson;
function JsonNullVal: TShellJson;
function JoinUrlPath(const BaseUrl, RelPath: string): string;
function ParseHostPort(const Addr: string; out Host: string; out Port: Integer): Boolean;

type
  // MCP server core: stateless JSON-RPC dispatcher over a LingoFuse client.
  TShellMCPCore = class
  private
    FClient: TShellLFClient;
    FServerName: string;
    FDefaultSession: string;
    FDefaultCwd: string;
    FDownloadDir: string;
    FNodeApp: string;
    FToolCallCount: Int64;
    FLastError: string;
    function MakeError(const AIdJson: string; ACode: Integer; const AMsg: string): string;
    function MakeResult(const AIdJson: string; AResult: TShellJson): string;
    function ResultEnvelope(const AText: string; AIsError: Boolean): string;
    function ToolDefinitions: TShellJson;
    function EnsureSession(const ASession, ACwd: string; out AError: string): Boolean;
    function BaseNameOf(const APath: string): string;
    function ToolPing(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
    function ToolExec(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
    function ToolPutFile(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
    function ToolGetFile(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
    function ToolListJobs(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
    function ToolKillJob(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
    function ExecuteTool(const AName: string; Args: TShellJson; out AText: string;
      out AIsError: Boolean): Boolean;
  public
    constructor Create(AClient: TShellLFClient; const AServerName, ADefaultSession,
      ADefaultCwd, ADownloadDir, ANodeApp: string);
    function HandleJson(const AReqText: string; out ARespText: string): Boolean;
    function HandleHttp(const ABody, AAuthHeader: string; out AHttpStatus: Integer;
      out ARespBody: string): Boolean;
    property Client: TShellLFClient read FClient;
    property ServerName: string read FServerName;
    property DownloadDir: string read FDownloadDir;
    property ToolCallCount: Int64 read FToolCallCount;
    property LastError: string read FLastError;
  end;

type
  // Lightweight Streamable HTTP listener (one request per connection, JSON reply).
  TShellMCPHttpServer = class
  private
    FCore: TShellMCPCore;
    FBindHost: string;
    FPort: Integer;
    FPath: string;
    FToken: string;
    FListenSocket: Integer;
    FThread: TObject;
    FStarted: Boolean;
    FStopping: Boolean;
    FLastError: string;
    FRequestCount: Int64;
    procedure HandleClient(ASock: Integer);
  public
    constructor Create(ACore: TShellMCPCore; const ABindAddr: string;
      const APath: string = C_ZSHELL_MCP_HTTP_PATH; const AToken: string = '');
    destructor Destroy; override;
    function Start: Boolean;
    procedure Stop;
    property Started: Boolean read FStarted;
    property BindHost: string read FBindHost;
    property Port: Integer read FPort;
    property Path: string read FPath;
    property Token: string read FToken;
    property LastError: string read FLastError;
    property RequestCount: Int64 read FRequestCount;
  end;

// Minimal HTTP POST helper (http:// only) used by the studio MCP demo.
function ShellMCPHttpPost(const AUrl, ABearerToken, ABody: string;
  out AStatusCode: Integer; out ARespBody, AError: string; ATimeoutMS: Integer = 60000): Boolean;

implementation

uses
  Math;

const
  C_MCP_MAX_BODY = 8 * 1024 * 1024;
  C_MCP_MAX_TEXT = 200000;

// ---------------------------------------------------------------------------
// JSON tree
// ---------------------------------------------------------------------------

constructor TShellJson.Create(AKind: TShellJsonKind);
begin
  inherited Create;
  Kind := AKind;
  BoolVal := False;
  NumVal := 0;
  StrVal := '';
  Keys := nil;
  Values := nil;
  if AKind = jkObject then
    begin
      Keys := TStringList.Create;
      Values := TList.Create;
    end
  else if AKind = jkArray then
    Values := TList.Create;
end;

destructor TShellJson.Destroy;
var
  I: Integer;
begin
  if Values <> nil then
    begin
      for I := 0 to Values.Count - 1 do
        TShellJson(Values[I]).Free;
      FreeAndNil(Values);
    end;
  FreeAndNil(Keys);
  inherited Destroy;
end;

function TShellJson.AddArrayItem(AKind: TShellJsonKind): TShellJson;
begin
  Result := TShellJson.Create(AKind);
  Values.Add(Result);
end;

function TShellJson.AddObjectItem(const AKey: string; AKind: TShellJsonKind): TShellJson;
begin
  Result := TShellJson.Create(AKind);
  Keys.Add(AKey);
  Values.Add(Result);
end;

function TShellJson.Find(const AKey: string): TShellJson;
var
  I: Integer;
begin
  Result := nil;
  if (Kind <> jkObject) or (Keys = nil) then
    Exit;
  for I := 0 to Keys.Count - 1 do
    if Keys[I] = AKey then
      Exit(TShellJson(Values[I]));
end;

function TShellJson.Has(const AKey: string): Boolean;
begin
  Result := Find(AKey) <> nil;
end;

function TShellJson.GetString(const AKey, ADefault: string): string;
var
  N: TShellJson;
begin
  N := Find(AKey);
  if (N <> nil) and (N.Kind = jkString) then
    Result := N.StrVal
  else
    Result := ADefault;
end;

function TShellJson.GetInt(const AKey: string; ADefault: Int64): Int64;
var
  N: TShellJson;
begin
  N := Find(AKey);
  if (N <> nil) and (N.Kind = jkNumber) then
    Result := Trunc(N.NumVal)
  else
    Result := ADefault;
end;

function TShellJson.GetBool(const AKey: string; ADefault: Boolean): Boolean;
var
  N: TShellJson;
begin
  N := Find(AKey);
  if (N <> nil) and (N.Kind = jkBool) then
    Result := N.BoolVal
  else
    Result := ADefault;
end;

function JsonQuote(const S: string): string;
begin
  Result := '"' + JsonEscape(S) + '"';
end;

function FloatToJsonStr(V: Double): string;
var
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FS.ThousandSeparator := #0;
  if Abs(V - Round(V)) < 1e-9 then
    Result := IntToStr(Round(V))
  else
    Result := FloatToStr(V, FS);
end;

function TShellJson.AsJson: string;
var
  I: Integer;
begin
  case Kind of
    jkNull: Result := 'null';
    jkBool: if BoolVal then Result := 'true' else Result := 'false';
    jkNumber: Result := FloatToJsonStr(NumVal);
    jkString: Result := JsonQuote(StrVal);
    jkArray:
      begin
        Result := '[';
        for I := 0 to Values.Count - 1 do
          begin
            if I > 0 then Result := Result + ',';
            Result := Result + TShellJson(Values[I]).AsJson;
          end;
        Result := Result + ']';
      end;
    jkObject:
      begin
        Result := '{';
        for I := 0 to Keys.Count - 1 do
          begin
            if I > 0 then Result := Result + ',';
            Result := Result + JsonQuote(Keys[I]) + ':' + TShellJson(Values[I]).AsJson;
          end;
        Result := Result + '}';
      end;
  end;
end;

function JsonObj: TShellJson;
begin
  Result := TShellJson.Create(jkObject);
end;

function JsonArr: TShellJson;
begin
  Result := TShellJson.Create(jkArray);
end;

function JsonStrVal(const S: string): TShellJson;
begin
  Result := TShellJson.Create(jkString);
  Result.StrVal := S;
end;

function JsonIntVal(const N: Int64): TShellJson;
begin
  Result := TShellJson.Create(jkNumber);
  Result.NumVal := N;
end;

function JsonBoolVal(const B: Boolean): TShellJson;
begin
  Result := TShellJson.Create(jkBool);
  Result.BoolVal := B;
end;

function JsonNullVal: TShellJson;
begin
  Result := TShellJson.Create(jkNull);
end;

type
  TJsonParser = class
  private
    S: string;
    P: Integer;
    Len: Integer;
    procedure SkipWs;
    function ParseValue(out Node: TShellJson; out Err: string): Boolean;
    function ParseString(out V: string; out Err: string): Boolean;
    function ParseNumber(out V: Double; out Err: string): Boolean;
    function ParseArray(out Node: TShellJson; out Err: string): Boolean;
    function ParseObject(out Node: TShellJson; out Err: string): Boolean;
    function ParseHex4(out Code: Cardinal): Boolean;
    procedure AppendUtf8(var Dst: string; Code: Cardinal);
  public
    function Parse(const Text: string; out Root: TShellJson; out Err: string): Boolean;
  end;

procedure TJsonParser.SkipWs;
begin
  while (P <= Len) and (S[P] in [' ', #9, #10, #13]) do
    Inc(P);
end;

procedure TJsonParser.AppendUtf8(var Dst: string; Code: Cardinal);
begin
  if Code <= $7F then
    Dst := Dst + Chr(Code)
  else if Code <= $7FF then
    Dst := Dst + Chr($C0 or (Code shr 6)) + Chr($80 or (Code and $3F))
  else if Code <= $FFFF then
    Dst := Dst + Chr($E0 or (Code shr 12)) + Chr($80 or ((Code shr 6) and $3F)) +
      Chr($80 or (Code and $3F))
  else
    Dst := Dst + Chr($F0 or (Code shr 18)) + Chr($80 or ((Code shr 12) and $3F)) +
      Chr($80 or ((Code shr 6) and $3F)) + Chr($80 or (Code and $3F));
end;

function TJsonParser.ParseHex4(out Code: Cardinal): Boolean;
var
  I: Integer;
  Ch: Char;
  V: Integer;
begin
  Code := 0;
  Result := False;
  if P + 3 > Len then
    Exit;
  for I := 0 to 3 do
    begin
      Ch := S[P + I];
      case Ch of
        '0'..'9': V := Ord(Ch) - Ord('0');
        'a'..'f': V := Ord(Ch) - Ord('a') + 10;
        'A'..'F': V := Ord(Ch) - Ord('A') + 10;
      else
        Exit;
      end;
      Code := (Code shl 4) or Cardinal(V);
    end;
  Inc(P, 4);
  Result := True;
end;

function TJsonParser.ParseString(out V: string; out Err: string): Boolean;
var
  Ch: Char;
  Code, Low: Cardinal;
begin
  V := '';
  Err := '';
  Result := False;
  if (P > Len) or (S[P] <> '"') then
    begin
      Err := 'expected string';
      Exit;
    end;
  Inc(P);
  while P <= Len do
    begin
      Ch := S[P];
      if Ch = '"' then
        begin
          Inc(P);
          Exit(True);
        end;
      if Ch = '\' then
        begin
          Inc(P);
          if P > Len then
            begin
              Err := 'unterminated escape';
              Exit;
            end;
          Ch := S[P];
          Inc(P);
          case Ch of
            '"': V := V + '"';
            '\': V := V + '\';
            '/': V := V + '/';
            'b': V := V + #8;
            'f': V := V + #12;
            'n': V := V + #10;
            'r': V := V + #13;
            't': V := V + #9;
            'u':
              begin
                if not ParseHex4(Code) then
                  begin
                    Err := 'bad unicode escape';
                    Exit;
                  end;
                if (Code >= $D800) and (Code <= $DBFF) and (P + 1 <= Len) and
                  (S[P] = '\') and (S[P + 1] = 'u') then
                  begin
                    Inc(P, 2);
                    if not ParseHex4(Low) then
                      begin
                        Err := 'bad surrogate escape';
                        Exit;
                      end;
                    Code := $10000 + ((Code - $D800) shl 10) + (Low - $DC00);
                  end;
                AppendUtf8(V, Code);
              end;
          else
            begin
              Err := 'bad escape';
              Exit;
            end;
          end;
        end
      else
        begin
          V := V + Ch;
          Inc(P);
        end;
    end;
  Err := 'unterminated string';
end;

function TJsonParser.ParseNumber(out V: Double; out Err: string): Boolean;
var
  StartP: Integer;
  Txt: string;
  FS: TFormatSettings;
begin
  StartP := P;
  while (P <= Len) and (S[P] in ['-', '+', '0'..'9', '.', 'e', 'E']) do
    Inc(P);
  Txt := Copy(S, StartP, P - StartP);
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FS.ThousandSeparator := #0;
  Result := TryStrToFloat(Txt, V, FS);
  if not Result then
    Err := 'bad number: ' + Txt
  else
    Err := '';
end;

function TJsonParser.ParseArray(out Node: TShellJson; out Err: string): Boolean;
var
  Item: TShellJson;
begin
  Node := nil;
  Result := False;
  Inc(P);
  SkipWs;
  if (P <= Len) and (S[P] = ']') then
    begin
      Inc(P);
      Node := JsonArr;
      Exit(True);
    end;
  while True do
    begin
      SkipWs;
      if not ParseValue(Item, Err) then
        Exit;
      if Node = nil then
        Node := JsonArr;
      Node.Values.Add(Item);
      SkipWs;
      if P > Len then
        begin
          Err := 'unterminated array';
          Exit;
        end;
      if S[P] = ',' then
        Inc(P)
      else if S[P] = ']' then
        begin
          Inc(P);
          Exit(True);
        end
      else
        begin
          Err := 'expected , or ]';
          Exit;
        end;
    end;
end;

function TJsonParser.ParseObject(out Node: TShellJson; out Err: string): Boolean;
var
  Key: string;
  Item: TShellJson;
begin
  Node := nil;
  Result := False;
  Inc(P);
  SkipWs;
  if (P <= Len) and (S[P] = '}') then
    begin
      Inc(P);
      Node := JsonObj;
      Exit(True);
    end;
  while True do
    begin
      SkipWs;
      if not ParseString(Key, Err) then
        Exit;
      SkipWs;
      if (P > Len) or (S[P] <> ':') then
        begin
          Err := 'expected :';
          Exit;
        end;
      Inc(P);
      SkipWs;
      if not ParseValue(Item, Err) then
        Exit;
      if Node = nil then
        Node := JsonObj;
      Node.Keys.Add(Key);
      Node.Values.Add(Item);
      SkipWs;
      if P > Len then
        begin
          Err := 'unterminated object';
          Exit;
        end;
      if S[P] = ',' then
        Inc(P)
      else if S[P] = '}' then
        begin
          Inc(P);
          Exit(True);
        end
      else
        begin
          Err := 'expected , or }';
          Exit;
        end;
    end;
end;

function TJsonParser.ParseValue(out Node: TShellJson; out Err: string): Boolean;
var
  V: Double;
begin
  Node := nil;
  Err := '';
  SkipWs;
  if P > Len then
    begin
      Err := 'unexpected end of JSON';
      Exit(False);
    end;
  case S[P] of
    '{': Result := ParseObject(Node, Err);
    '[': Result := ParseArray(Node, Err);
    '"':
      begin
        Node := TShellJson.Create(jkString);
        if not ParseString(Node.StrVal, Err) then
          begin
            FreeAndNil(Node);
            Exit(False);
          end;
        Result := True;
      end;
    't':
      begin
        if Copy(S, P, 4) = 'true' then
          begin
            Inc(P, 4);
            Node := TShellJson.Create(jkBool);
            Node.BoolVal := True;
            Result := True;
          end
        else
          begin
            Err := 'bad literal';
            Result := False;
          end;
      end;
    'f':
      begin
        if Copy(S, P, 5) = 'false' then
          begin
            Inc(P, 5);
            Node := TShellJson.Create(jkBool);
            Node.BoolVal := False;
            Result := True;
          end
        else
          begin
            Err := 'bad literal';
            Result := False;
          end;
      end;
    'n':
      begin
        if Copy(S, P, 4) = 'null' then
          begin
            Inc(P, 4);
            Node := TShellJson.Create(jkNull);
            Result := True;
          end
        else
          begin
            Err := 'bad literal';
            Result := False;
          end;
      end;
    '-', '0'..'9':
      begin
        if not ParseNumber(V, Err) then
          Exit(False);
        Node := TShellJson.Create(jkNumber);
        Node.NumVal := V;
        Result := True;
      end;
  else
    Err := 'unexpected character: ' + S[P];
    Result := False;
  end;
end;

function TJsonParser.Parse(const Text: string; out Root: TShellJson; out Err: string): Boolean;
begin
  S := Text;
  P := 1;
  Len := Length(S);
  Root := nil;
  Result := ParseValue(Root, Err);
  if not Result then
    begin
      FreeAndNil(Root);
      Exit;
    end;
  SkipWs;
  if P <= Len then
    begin
      Err := 'trailing characters';
      FreeAndNil(Root);
      Exit(False);
    end;
end;

function JsonParse(const S: string; out Root: TShellJson; out Err: string): Boolean;
var
  Parser: TJsonParser;
begin
  Parser := TJsonParser.Create;
  try
    Result := Parser.Parse(S, Root, Err);
  finally
    Parser.Free;
  end;
end;

// ---------------------------------------------------------------------------
// Small net helpers
// ---------------------------------------------------------------------------

function ParseHostPort(const Addr: string; out Host: string; out Port: Integer): Boolean;
var
  Txt: string;
  Q: Integer;
begin
  Result := False;
  Host := '';
  Port := 0;
  Txt := Trim(Addr);
  Q := LastDelimiter(':', Txt);
  if Q <= 1 then
    Exit;
  Host := Copy(Txt, 1, Q - 1);
  if (Host <> '') and (Host[1] = '[') and (Host[Length(Host)] = ']') then
    Host := Copy(Host, 2, Length(Host) - 2);
  Port := StrToIntDef(Copy(Txt, Q + 1, MaxInt), 0);
  Result := (Host <> '') and (Port > 0) and (Port <= 65535);
end;

function JoinUrlPath(const BaseUrl, RelPath: string): string;
var
  B, R: string;
begin
  B := Trim(BaseUrl);
  R := RelPath;
  while (B <> '') and (B[Length(B)] = '/') do
    Delete(B, Length(B), 1);
  while (R <> '') and (R[1] = '/') do
    Delete(R, 1, 1);
  if R = '' then
    Result := B
  else
    Result := B + '/' + R;
end;

function BaseNameSlash(const P: string): string;
var
  I: Integer;
begin
  Result := P;
  for I := 1 to Length(Result) do
    if Result[I] = '\' then
      Result[I] := '/';
  I := LastDelimiter('/', Result);
  Result := Copy(Result, I + 1, MaxInt);
end;

function TruncateText(const S: string; MaxLen: Integer): string;
begin
  if Length(S) <= MaxLen then
    Result := S
  else
    Result := Copy(S, 1, MaxLen) + '... [truncated ' + IntToStr(Length(S) - MaxLen) + ' chars]';
end;

// ---------------------------------------------------------------------------
// Core MCP handler
// ---------------------------------------------------------------------------

constructor TShellMCPCore.Create(AClient: TShellLFClient; const AServerName,
  ADefaultSession, ADefaultCwd, ADownloadDir, ANodeApp: string);
begin
  inherited Create;
  FClient := AClient;
  if Trim(AServerName) = '' then
    FServerName := C_ZSHELL_MCP_SERVER_DEFAULT
  else
    FServerName := Trim(AServerName);
  if Trim(ADefaultSession) = '' then
    FDefaultSession := 'default'
  else
    FDefaultSession := Trim(ADefaultSession);
  FDefaultCwd := Trim(ADefaultCwd);
  FDownloadDir := Trim(ADownloadDir);
  if FDownloadDir = '' then
    FDownloadDir := GetCurrentDir;
  FNodeApp := Trim(ANodeApp);
  if FNodeApp = '' then
    FNodeApp := C_ZSHELL_LF_APP_DEFAULT;
  FToolCallCount := 0;
  FLastError := '';
end;

function TShellMCPCore.BaseNameOf(const APath: string): string;
begin
  Result := BaseNameSlash(Trim(APath));
end;

function TShellMCPCore.EnsureSession(const ASession, ACwd: string; out AError: string): Boolean;
var
  Req: TShellRequest;
  Resp: TShellResponse;
  Sess, Cwd: string;
begin
  AError := '';
  Sess := Trim(ASession);
  if Sess = '' then
    Sess := FDefaultSession;
  Cwd := Trim(ACwd);
  if Cwd = '' then
    Cwd := FDefaultCwd;
  Req := NewShellRequest(C_ZSHELL_OP_SESSION_OPEN);
  Req.SessionID := Sess;
  Req.Cwd := Cwd;
  Resp := FClient.Call(Req, 15000);
  if not Resp.Ok then
    begin
      AError := 'session_open failed: ' + Resp.Error;
      Exit(False);
    end;
  Result := True;
end;

function TShellMCPCore.MakeError(const AIdJson: string; ACode: Integer; const AMsg: string): string;
var
  O, E: TShellJson;
begin
  O := JsonObj;
  try
    O.AddObjectItem('error', jkObject);
    E := O.Find('error');
    E.AddObjectItem('code', jkNumber).NumVal := ACode;
    E.AddObjectItem('message', jkString).StrVal := AMsg;
    Result := '{"jsonrpc":"2.0","id":' + AIdJson + ',"error":' + E.AsJson + '}';
  finally
    O.Free;
  end;
end;

function TShellMCPCore.MakeResult(const AIdJson: string; AResult: TShellJson): string;
begin
  Result := '{"jsonrpc":"2.0","id":' + AIdJson + ',"result":' + AResult.AsJson + '}';
end;

function TShellMCPCore.ResultEnvelope(const AText: string; AIsError: Boolean): string;
var
  O, R, C, Item: TShellJson;
begin
  O := JsonObj;
  try
    R := O.AddObjectItem('result', jkObject);
    C := R.AddObjectItem('content', jkArray);
    Item := C.AddArrayItem(jkObject);
    Item.AddObjectItem('type', jkString).StrVal := 'text';
    Item.AddObjectItem('text', jkString).StrVal := AText;
    R.AddObjectItem('isError', jkBool).BoolVal := AIsError;
    Result := R.AsJson;
  finally
    O.Free;
  end;
end;

function MakeTool(const AName, ADesc, ASchemaJson: string): TShellJson;
var
  Schema: TShellJson;
  Err: string;
begin
  Result := JsonObj;
  Result.AddObjectItem('name', jkString).StrVal := AName;
  Result.AddObjectItem('description', jkString).StrVal := ADesc;
  if JsonParse(ASchemaJson, Schema, Err) and (Schema <> nil) then
    begin
      Result.Keys.Add('inputSchema');
      Result.Values.Add(Schema);
    end
  else
    Result.AddObjectItem('inputSchema', jkObject);
end;

function TShellMCPCore.ToolDefinitions: TShellJson;
var
  Tools: TShellJson;
begin
  Tools := JsonArr;
  Tools.Values.Add(MakeTool('zshell_ping',
    'Ping the remote zShell LingoFuse node and return service info.',
    '{"type":"object","properties":{}}'));
  Tools.Values.Add(MakeTool('zshell_exec',
    'Execute a command on the remote GPU/execution node through zShell over LingoFuse, wait for completion and return exit code, stdout and stderr.',
    '{"type":"object","properties":{' +
    '"command":{"type":"string","description":"Command line to run on the remote host (cmd.exe / PowerShell on Windows, sh on Unix)."},' +
    '"session_id":{"type":"string","description":"zShell session id; defaults to the configured session."},' +
    '"cwd":{"type":"string","description":"Working directory for the remote session (optional)."},' +
    '"timeout_s":{"type":"integer","description":"Max seconds to wait for completion (default 60, max 600)."}' +
    '},"required":["command"]}'));
  Tools.Values.Add(MakeTool('zshell_put_file',
    'Upload a local file on the gateway host to the remote zShell node (64 MiB limit).',
    '{"type":"object","properties":{' +
    '"local_path":{"type":"string","description":"File path on the machine running this MCP server."},' +
    '"remote_path":{"type":"string","description":"Destination path on the remote node (relative to its session cwd); defaults to the local basename."},' +
    '"session_id":{"type":"string","description":"zShell session id; defaults to the configured session."}' +
    '},"required":["local_path"]}'));
  Tools.Values.Add(MakeTool('zshell_get_file',
    'Download a file from the remote zShell node to the gateway host (64 MiB limit) and return its local path and byte size.',
    '{"type":"object","properties":{' +
    '"remote_path":{"type":"string","description":"Source path on the remote node (relative to its session cwd)."},' +
    '"local_path":{"type":"string","description":"Destination path on this host; defaults to the download directory plus the remote basename."},' +
    '"session_id":{"type":"string","description":"zShell session id; defaults to the configured session."}' +
    '},"required":["remote_path"]}'));
  Tools.Values.Add(MakeTool('zshell_list_jobs',
    'List jobs known to a zShell remote session.',
    '{"type":"object","properties":{' +
    '"session_id":{"type":"string","description":"zShell session id; defaults to the configured session."}' +
    '}}'));
  Tools.Values.Add(MakeTool('zshell_kill_job',
    'Kill a running job on the remote zShell node.',
    '{"type":"object","properties":{' +
    '"job_id":{"type":"string","description":"Job id returned by zshell_exec or submitted earlier."},' +
    '"session_id":{"type":"string","description":"zShell session id; defaults to the configured session."}' +
    '},"required":["job_id"]}'));
  Result := Tools;
end;

function TShellMCPCore.ToolPing(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
var
  Info: string;
  O: TShellJson;
begin
  O := JsonObj;
  try
    O.AddObjectItem('node_app', jkString).StrVal := FNodeApp;
    if FClient.Ping(Info, 15000) then
      begin
        O.AddObjectItem('ok', jkBool).BoolVal := True;
        O.AddObjectItem('info', jkString).StrVal := Info;
        O.AddObjectItem('tool_calls', jkNumber).NumVal := FToolCallCount;
      end
    else
      begin
        O.AddObjectItem('ok', jkBool).BoolVal := False;
        O.AddObjectItem('error', jkString).StrVal := Info;
      end;
    AText := O.AsJson;
    AIsError := False;
    Result := True;
  finally
    O.Free;
  end;
end;

function TShellMCPCore.ToolExec(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
var
  Cmd, Sess, Cwd, Err: string;
  TimeoutS: Int64;
  Req: TShellRequest;
  Resp: TShellResponse;
  StartTick: TTimeTick;
  O: TShellJson;
  State: string;
  ExitCode: Int64;
  TimedOut: Boolean;
  StdOut, StdErr, ErrText: string;
  DurationMS: Int64;
begin
  AText := '';
  AIsError := False;
  Cmd := Args.GetString('command', '');
  if Trim(Cmd) = '' then
    begin
      AText := 'missing required argument: command';
      AIsError := True;
      Exit(False);
    end;
  Sess := Args.GetString('session_id', FDefaultSession);
  Cwd := Args.GetString('cwd', '');
  TimeoutS := Args.GetInt('timeout_s', 60);
  if TimeoutS < 1 then TimeoutS := 1;
  if TimeoutS > 600 then TimeoutS := 600;
  if not EnsureSession(Sess, Cwd, Err) then
    begin
      AText := Err;
      AIsError := True;
      Exit(False);
    end;

  Req := NewShellRequest(C_ZSHELL_OP_SUBMIT);
  Req.SessionID := Sess;
  Req.Cmd := Cmd;
  Resp := FClient.Call(Req, 15000);
  if not Resp.Ok then
    begin
      AText := 'submit failed: ' + Resp.Error;
      AIsError := True;
      Exit(False);
    end;
  if Resp.SessionID <> '' then
    Sess := Resp.SessionID;

  StartTick := GetTimeTick;
  State := Resp.State;
  ExitCode := 0;
  TimedOut := False;
  StdOut := '';
  StdErr := '';
  ErrText := '';
  DurationMS := 0;
  repeat
    Req := NewShellRequest(C_ZSHELL_OP_RESULT);
    Req.SessionID := Sess;
    Req.JobID := Resp.JobID;
    Req.WaitMS := 0;
    Resp := FClient.Call(Req, 15000);
    State := Resp.State;
    if State <> 'running' then
      begin
        ExitCode := Resp.ExitCode;
        TimedOut := Resp.TimedOut;
        StdOut := Resp.StdOut;
        StdErr := Resp.StdErr;
        ErrText := Resp.Error;
        DurationMS := Resp.DurationMS;
        Break;
      end;
    if (GetTimeTick - StartTick) >= TTimeTick(TimeoutS * 1000) then
      begin
        TimedOut := True;
        State := 'timeout';
        Break;
      end;
    Sleep(60);
  until False;

  O := JsonObj;
  try
    O.AddObjectItem('ok', jkBool).BoolVal := (State = 'done') and (ExitCode = 0) and
      (not TimedOut) and (ErrText = '');
    O.AddObjectItem('job_id', jkString).StrVal := Req.JobID;
    O.AddObjectItem('session_id', jkString).StrVal := Sess;
    O.AddObjectItem('state', jkString).StrVal := State;
    O.AddObjectItem('exit_code', jkNumber).NumVal := ExitCode;
    O.AddObjectItem('duration_ms', jkNumber).NumVal := DurationMS;
    O.AddObjectItem('elapsed_ms', jkNumber).NumVal := GetTimeTick - StartTick;
    O.AddObjectItem('timed_out', jkBool).BoolVal := TimedOut;
    O.AddObjectItem('stdout', jkString).StrVal := TruncateText(StdOut, C_MCP_MAX_TEXT);
    O.AddObjectItem('stderr', jkString).StrVal := TruncateText(StdErr, C_MCP_MAX_TEXT);
    O.AddObjectItem('error', jkString).StrVal := ErrText;
    AText := O.AsJson;
  finally
    O.Free;
  end;
  AIsError := False;
  Result := True;
end;

function TShellMCPCore.ToolPutFile(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
var
  LocalPath, RemotePath, Sess, Err: string;
  FS: TFileStream;
  Data: TBytes;
  O: TShellJson;
begin
  AText := '';
  AIsError := False;
  LocalPath := Args.GetString('local_path', '');
  RemotePath := Args.GetString('remote_path', '');
  Sess := Args.GetString('session_id', FDefaultSession);
  if Trim(LocalPath) = '' then
    begin
      AText := 'missing required argument: local_path';
      AIsError := True;
      Exit(False);
    end;
  LocalPath := ExpandFileName(Trim(LocalPath));
  if not FileExists(LocalPath) then
    begin
      AText := 'local file not found: ' + LocalPath;
      AIsError := True;
      Exit(False);
    end;
  if Trim(RemotePath) = '' then
    RemotePath := BaseNameOf(LocalPath);
  if not EnsureSession(Sess, '', Err) then
    begin
      AText := Err;
      AIsError := True;
      Exit(False);
    end;
  try
    FS := TFileStream.Create(LocalPath, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Data, FS.Size);
      if FS.Size > 0 then
        FS.ReadBuffer(Data[0], FS.Size);
    finally
      FS.Free;
    end;
  except
    on E: Exception do
      begin
        AText := 'read local file failed: ' + E.Message;
        AIsError := True;
        Exit(False);
      end;
  end;
  if not FClient.PutFile(RemotePath, Data, Err, Sess, 30000) then
    begin
      AText := 'put_file failed: ' + Err;
      AIsError := True;
      Exit(False);
    end;
  O := JsonObj;
  try
    O.AddObjectItem('ok', jkBool).BoolVal := True;
    O.AddObjectItem('local_path', jkString).StrVal := LocalPath;
    O.AddObjectItem('remote_path', jkString).StrVal := RemotePath;
    O.AddObjectItem('session_id', jkString).StrVal := Sess;
    O.AddObjectItem('bytes', jkNumber).NumVal := Length(Data);
    AText := O.AsJson;
  finally
    O.Free;
  end;
  Result := True;
end;

function TShellMCPCore.ToolGetFile(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
var
  RemotePath, LocalPath, Sess, Err: string;
  Data: TBytes;
  FS: TFileStream;
  O: TShellJson;
begin
  AText := '';
  AIsError := False;
  RemotePath := Args.GetString('remote_path', '');
  LocalPath := Args.GetString('local_path', '');
  Sess := Args.GetString('session_id', FDefaultSession);
  if Trim(RemotePath) = '' then
    begin
      AText := 'missing required argument: remote_path';
      AIsError := True;
      Exit(False);
    end;
  if not EnsureSession(Sess, '', Err) then
    begin
      AText := Err;
      AIsError := True;
      Exit(False);
    end;
  if not FClient.GetFile(RemotePath, Data, Err, Sess, 30000) then
    begin
      AText := 'get_file failed: ' + Err;
      AIsError := True;
      Exit(False);
    end;
  if Trim(LocalPath) = '' then
    LocalPath := IncludeTrailingPathDelimiter(FDownloadDir) + BaseNameOf(RemotePath);
  LocalPath := ExpandFileName(Trim(LocalPath));
  if not ForceDirectories(ExtractFileDir(LocalPath)) then
    begin
      AText := 'cannot create local dir: ' + ExtractFileDir(LocalPath);
      AIsError := True;
      Exit(False);
    end;
  try
    FS := TFileStream.Create(LocalPath, fmCreate);
    try
      if Length(Data) > 0 then
        FS.WriteBuffer(Data[0], Length(Data));
    finally
      FS.Free;
    end;
  except
    on E: Exception do
      begin
        AText := 'write local file failed: ' + E.Message;
        AIsError := True;
        Exit(False);
      end;
  end;
  O := JsonObj;
  try
    O.AddObjectItem('ok', jkBool).BoolVal := True;
    O.AddObjectItem('remote_path', jkString).StrVal := RemotePath;
    O.AddObjectItem('local_path', jkString).StrVal := LocalPath;
    O.AddObjectItem('session_id', jkString).StrVal := Sess;
    O.AddObjectItem('bytes', jkNumber).NumVal := Length(Data);
    AText := O.AsJson;
  finally
    O.Free;
  end;
  Result := True;
end;

function TShellMCPCore.ToolListJobs(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
var
  Sess, Err: string;
  Req: TShellRequest;
  Resp: TShellResponse;
  O: TShellJson;
begin
  AText := '';
  AIsError := False;
  Sess := Args.GetString('session_id', FDefaultSession);
  if not EnsureSession(Sess, '', Err) then
    begin
      AText := Err;
      AIsError := True;
      Exit(False);
    end;
  Req := NewShellRequest(C_ZSHELL_OP_JOBS);
  Req.SessionID := Sess;
  Resp := FClient.Call(Req, 15000);
  O := JsonObj;
  try
    O.AddObjectItem('ok', jkBool).BoolVal := Resp.Ok;
    O.AddObjectItem('session_id', jkString).StrVal := Sess;
    O.AddObjectItem('jobs', jkString).StrVal := TruncateText(Resp.Text, C_MCP_MAX_TEXT);
    O.AddObjectItem('error', jkString).StrVal := Resp.Error;
    AText := O.AsJson;
  finally
    O.Free;
  end;
  AIsError := not Resp.Ok;
  Result := Resp.Ok;
end;

function TShellMCPCore.ToolKillJob(Args: TShellJson; out AText: string; out AIsError: Boolean): Boolean;
var
  Sess, JobID, Err: string;
  Req: TShellRequest;
  Resp: TShellResponse;
  O: TShellJson;
begin
  AText := '';
  AIsError := False;
  JobID := Args.GetString('job_id', '');
  Sess := Args.GetString('session_id', FDefaultSession);
  if Trim(JobID) = '' then
    begin
      AText := 'missing required argument: job_id';
      AIsError := True;
      Exit(False);
    end;
  if not EnsureSession(Sess, '', Err) then
    begin
      AText := Err;
      AIsError := True;
      Exit(False);
    end;
  Req := NewShellRequest(C_ZSHELL_OP_KILL);
  Req.SessionID := Sess;
  Req.JobID := JobID;
  Resp := FClient.Call(Req, 15000);
  O := JsonObj;
  try
    O.AddObjectItem('ok', jkBool).BoolVal := Resp.Ok;
    O.AddObjectItem('job_id', jkString).StrVal := JobID;
    O.AddObjectItem('state', jkString).StrVal := Resp.State;
    O.AddObjectItem('error', jkString).StrVal := Resp.Error;
    AText := O.AsJson;
  finally
    O.Free;
  end;
  AIsError := not Resp.Ok;
  Result := Resp.Ok;
end;

function TShellMCPCore.ExecuteTool(const AName: string; Args: TShellJson;
  out AText: string; out AIsError: Boolean): Boolean;
begin
  Inc(FToolCallCount);
  AText := '';
  AIsError := False;
  if AName = 'zshell_ping' then
    Result := ToolPing(Args, AText, AIsError)
  else if AName = 'zshell_exec' then
    Result := ToolExec(Args, AText, AIsError)
  else if AName = 'zshell_put_file' then
    Result := ToolPutFile(Args, AText, AIsError)
  else if AName = 'zshell_get_file' then
    Result := ToolGetFile(Args, AText, AIsError)
  else if AName = 'zshell_list_jobs' then
    Result := ToolListJobs(Args, AText, AIsError)
  else if AName = 'zshell_kill_job' then
    Result := ToolKillJob(Args, AText, AIsError)
  else
    begin
      AText := 'unknown tool: ' + AName;
      AIsError := True;
      Result := False;
    end;
end;

function TShellMCPCore.HandleJson(const AReqText: string; out ARespText: string): Boolean;
var
  Root, IdNode, Params, NameNode, ArgsNode, OwnedArgs, Res, ToolsRes: TShellJson;
  Err, Method, ToolName, ToolText, IdJson, Protocol: string;
  HasId, IsNotification, ToolIsError, ToolOk: Boolean;
  IdIsNumber: Boolean;
begin
  ARespText := '';
  FLastError := '';
  Root := nil;
  if not JsonParse(AReqText, Root, Err) then
    begin
      FLastError := 'parse error: ' + Err;
      ARespText := MakeError('null', -32700, FLastError);
      Exit(False);
    end;
  try
    if (Root.Kind <> jkObject) or (Root.Find('method') = nil) or
      (Root.Find('method').Kind <> jkString) then
      begin
        IdNode := Root.Find('id');
        if IdNode <> nil then IdJson := IdNode.AsJson else IdJson := 'null';
        ARespText := MakeError(IdJson, -32600, 'invalid JSON-RPC request');
        Exit(False);
      end;

    Method := Root.Find('method').StrVal;
    IdNode := Root.Find('id');
    HasId := (IdNode <> nil) and (IdNode.Kind <> jkNull);
    IdIsNumber := (IdNode <> nil) and (IdNode.Kind = jkNumber);
    if HasId then
      IdJson := IdNode.AsJson
    else
      IdJson := 'null';
    IsNotification := (not HasId) or (Pos('notifications/', Method) = 1);

    Params := Root.Find('params');
    if (Params = nil) or (Params.Kind <> jkObject) then
      ArgsNode := nil
    else
      ArgsNode := Params;

    if Method = 'notifications/initialized' then
      begin
        ARespText := '';
        Exit(True);
      end;

    if Method = 'initialize' then
      begin
        Protocol := C_ZSHELL_MCP_PROTOCOL_DEFAULT;
        if (ArgsNode <> nil) then
          begin
            Err := ArgsNode.GetString('protocolVersion', '');
            if (Err = '2025-06-18') or (Err = '2025-03-26') or (Err = '2024-11-05') then
              Protocol := Err;
          end;
        Res := JsonObj;
        try
          Res.AddObjectItem('protocolVersion', jkString).StrVal := Protocol;
          Res.AddObjectItem('capabilities', jkObject);
          Res.Find('capabilities').AddObjectItem('tools', jkObject);
          Res.Find('capabilities').Find('tools').AddObjectItem('listChanged', jkBool).BoolVal := False;
          Res.AddObjectItem('serverInfo', jkObject);
          Res.Find('serverInfo').AddObjectItem('name', jkString).StrVal := FServerName;
          Res.Find('serverInfo').AddObjectItem('version', jkString).StrVal := C_ZSHELL_MCP_VERSION;
          Res.AddObjectItem('instructions', jkString).StrVal :=
            'zShell MCP gateway: call zshell_ping first, then zshell_exec / zshell_put_file / zshell_get_file to run remote commands and exchange files over LingoFuse.';
          ARespText := MakeResult(IdJson, Res);
        finally
          Res.Free;
        end;
        Exit(True);
      end;

    if Method = 'ping' then
      begin
        Res := JsonObj;
        try
          ARespText := MakeResult(IdJson, Res);
        finally
          Res.Free;
        end;
        Exit(True);
      end;

    if Method = 'tools/list' then
      begin
        ToolsRes := JsonObj;
        try
          ToolsRes.Keys.Add('tools');
          ToolsRes.Values.Add(ToolDefinitions);
          ARespText := MakeResult(IdJson, ToolsRes);
        finally
          ToolsRes.Free;
        end;
        Exit(True);
      end;

    if Method = 'tools/call' then
      begin
        if ArgsNode = nil then
          begin
            if IsNotification then Exit(True);
            ARespText := MakeError(IdJson, -32602, 'missing params');
            Exit(False);
          end;
        NameNode := ArgsNode.Find('name');
        if (NameNode = nil) or (NameNode.Kind <> jkString) or (Trim(NameNode.StrVal) = '') then
          begin
            if IsNotification then Exit(True);
            ARespText := MakeError(IdJson, -32602, 'missing tool name');
            Exit(False);
          end;
        ToolName := NameNode.StrVal;
        OwnedArgs := nil;
        ArgsNode := ArgsNode.Find('arguments');
        if (ArgsNode = nil) or (ArgsNode.Kind <> jkObject) then
          begin
            OwnedArgs := JsonObj;
            ArgsNode := OwnedArgs;
          end;
        try
          ToolOk := ExecuteTool(ToolName, ArgsNode, ToolText, ToolIsError);
        finally
          FreeAndNil(OwnedArgs);
        end;
        ARespText := '{"jsonrpc":"2.0","id":' + IdJson + ',"result":' +
          ResultEnvelope(ToolText, ToolIsError) + '}';
        Exit(ToolOk);
      end;

    if Method = 'resources/list' then
      begin
        Res := JsonObj;
        try
          Res.AddObjectItem('resources', jkArray);
          ARespText := MakeResult(IdJson, Res);
        finally
          Res.Free;
        end;
        Exit(True);
      end;

    if Method = 'prompts/list' then
      begin
        Res := JsonObj;
        try
          Res.AddObjectItem('prompts', jkArray);
          ARespText := MakeResult(IdJson, Res);
        finally
          Res.Free;
        end;
        Exit(True);
      end;

    if IsNotification then
      begin
        ARespText := '';
        Exit(True);
      end;
    FLastError := 'method not found: ' + Method;
    ARespText := MakeError(IdJson, -32601, FLastError);
    Result := False;
  finally
    Root.Free;
  end;
end;

function TShellMCPCore.HandleHttp(const ABody, AAuthHeader: string;
  out AHttpStatus: Integer; out ARespBody: string): Boolean;
var
  Resp: string;
begin
  ARespBody := '';
  if not HandleJson(ABody, Resp) then
    begin
      if Resp <> '' then
        begin
          AHttpStatus := 200;
          ARespBody := Resp;
        end
      else
        begin
          AHttpStatus := 400;
          ARespBody := Resp;
        end;
      Exit(False);
    end;
  if Resp = '' then
    begin
      AHttpStatus := 202;
      ARespBody := '';
      Exit(True);
    end;
  AHttpStatus := 200;
  ARespBody := Resp;
  Result := True;
end;

// ---------------------------------------------------------------------------
// Streamable HTTP listener
// ---------------------------------------------------------------------------

type
  TShellMCPHttpThread = class(TThread)
  private
    FServer: TShellMCPHttpServer;
  protected
    procedure Execute; override;
  public
    constructor Create(AServer: TShellMCPHttpServer);
  end;

constructor TShellMCPHttpThread.Create(AServer: TShellMCPHttpServer);
begin
  FServer := AServer;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TShellMCPHttpThread.Execute;
var
  Sock: Integer;
begin
  while (not FServer.FStopping) and (FServer.FListenSocket >= 0) do
    begin
      if TSocketAPI.Readable(FServer.FListenSocket, 100) <= 0 then
        Continue;
      Sock := fpAccept(FServer.FListenSocket, nil, nil);
      if Sock < 0 then
        Continue;
      try
        FServer.HandleClient(Sock);
      except
      end;
      CloseSocket(Sock);
    end;
end;

constructor TShellMCPHttpServer.Create(ACore: TShellMCPCore; const ABindAddr,
  APath: string; const AToken: string);
var
  HostPart, PathPart, Txt: string;
begin
  inherited Create;
  FCore := ACore;
  FBindHost := '127.0.0.1';
  FPort := 19891;
  FPath := C_ZSHELL_MCP_HTTP_PATH;
  if Trim(APath) <> '' then
    FPath := Trim(APath);
  FToken := AToken;
  Txt := Trim(ABindAddr);
  if Pos('http://', LowerCase(Txt)) = 1 then
    Delete(Txt, 1, 7);
  // Allow either host:port or host:port/mcp
  if Pos('/', Txt) > 0 then
    begin
      PathPart := Copy(Txt, Pos('/', Txt), MaxInt);
      Txt := Copy(Txt, 1, Pos('/', Txt) - 1);
      if PathPart <> '' then
        FPath := PathPart;
    end;
  if ParseHostPort(Txt, HostPart, FPort) then
    FBindHost := HostPart;
  FListenSocket := -1;
  FThread := nil;
  FStarted := False;
  FStopping := False;
  FLastError := '';
  FRequestCount := 0;
end;

destructor TShellMCPHttpServer.Destroy;
begin
  Stop;
  inherited Destroy;
end;

function TShellMCPHttpServer.Start: Boolean;
var
  Addr: TInetSockAddr;
  Opt: Integer;
  Sock: Integer;
begin
  Result := False;
  FLastError := '';
  if FStarted then
    Exit(True);
  try
    Sock := fpSocket(AF_INET, SOCK_STREAM, 0);
    if Sock < 0 then
      begin
        FLastError := 'socket() failed';
        Exit;
      end;
    Opt := 1;
    fpSetSockOpt(Sock, SOL_SOCKET, SO_REUSEADDR, @Opt, SizeOf(Opt));
    FillChar(Addr, SizeOf(Addr), 0);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(FPort);
    Addr.sin_addr.s_addr := StrToNetAddr(FBindHost).s_addr;
    if fpBind(Sock, @Addr, SizeOf(Addr)) <> 0 then
      begin
        FLastError := Format('bind %s:%d failed', [FBindHost, FPort]);
        CloseSocket(Sock);
        Exit;
      end;
    if fpListen(Sock, 16) <> 0 then
      begin
        FLastError := Format('listen %s:%d failed', [FBindHost, FPort]);
        CloseSocket(Sock);
        Exit;
      end;
    FListenSocket := Sock;
    FStopping := False;
    FThread := TShellMCPHttpThread.Create(Self);
    FStarted := True;
    Result := True;
  except
    on E: Exception do
      begin
        FLastError := E.Message;
        Result := False;
      end;
  end;
end;

procedure TShellMCPHttpServer.Stop;
begin
  if not FStarted then
    Exit;
  FStopping := True;
  FStarted := False;
  if FListenSocket >= 0 then
    begin
      try
        CloseSocket(FListenSocket);
      except
      end;
      FListenSocket := -1;
    end;
  if FThread <> nil then
    begin
      try
        TShellMCPHttpThread(FThread).WaitFor;
      except
      end;
      FreeAndNil(FThread);
    end;
end;

function HeaderValue(const Headers, AName: string): string;
var
  Lines: TStringList;
  I, C: Integer;
  L: string;
begin
  Result := '';
  Lines := TStringList.Create;
  try
    Lines.Text := Headers;
    for I := 0 to Lines.Count - 1 do
      begin
        L := Lines[I];
        C := Pos(':', L);
        if C > 0 then
          if LowerCase(Trim(Copy(L, 1, C - 1))) = LowerCase(AName) then
            Exit(Trim(Copy(L, C + 1, MaxInt)));
      end;
  finally
    Lines.Free;
  end;
end;

procedure SendHttpResponse(ASock: Integer; AStatus: Integer; const AContentType, ABody: string);
var
  Reason, Head, Resp: string;
begin
  case AStatus of
    200: Reason := 'OK';
    202: Reason := 'Accepted';
    204: Reason := 'No Content';
    400: Reason := 'Bad Request';
    401: Reason := 'Unauthorized';
    404: Reason := 'Not Found';
    405: Reason := 'Method Not Allowed';
  else
    Reason := 'Error';
  end;
  Head := 'HTTP/1.1 ' + IntToStr(AStatus) + ' ' + Reason + #13#10 +
    'Content-Type: ' + AContentType + #13#10 +
    'Content-Length: ' + IntToStr(Length(ABody)) + #13#10 +
    'Connection: close' + #13#10 + #13#10;
  Resp := Head + ABody;
  if Length(Resp) > 0 then
    fpSend(ASock, @Resp[1], Length(Resp), 0);
end;

procedure TShellMCPHttpServer.HandleClient(ASock: Integer);
var
  Data, Header, Body, RespBody, Auth, TokenGot, Line: string;
  Buf: array[0..8191] of Char;
  N, HeaderEnd, ContentLen, I, Status, LineEnd: Integer;
  Method, Target, PathOnly: string;
  Guard: Integer;
  AuthOk: Boolean;
begin
  Inc(FRequestCount);
  Data := '';
  HeaderEnd := 0;
  Guard := 0;
  while (HeaderEnd <= 0) and (Length(Data) < 65536) and (Guard < 200) do
    begin
      if TSocketAPI.Readable(ASock, 3000) <= 0 then
        Break;
      N := fpRecv(ASock, @Buf[0], SizeOf(Buf), 0);
      if N <= 0 then
        Break;
      SetLength(Line, N);
      Move(Buf[0], Line[1], N);
      Data := Data + Line;
      HeaderEnd := Pos(#13#10#13#10, Data);
      Inc(Guard);
    end;
  if HeaderEnd <= 0 then
    begin
      SendHttpResponse(ASock, 400, 'application/json', '{"ok":false,"error":"bad request"}');
      Exit;
    end;
  Header := Copy(Data, 1, HeaderEnd - 1);
  Body := Copy(Data, HeaderEnd + 4, MaxInt);

  LineEnd := Pos(#13#10, Header);
  if LineEnd > 0 then
    Line := Copy(Header, 1, LineEnd - 1)
  else
    Line := Header;
  I := Pos(' ', Line);
  Method := Copy(Line, 1, I - 1);
  if I > 0 then
    begin
      Target := Copy(Line, I + 1, MaxInt);
      I := Pos(' ', Target);
      if I > 0 then
        Target := Copy(Target, 1, I - 1);
    end
  else
    Target := '';

  // Strip query string
  PathOnly := Target;
  if Pos('?', PathOnly) > 0 then
    PathOnly := Copy(PathOnly, 1, Pos('?', PathOnly) - 1);
  if PathOnly = '' then
    PathOnly := '/';

  ContentLen := StrToIntDef(HeaderValue(Header, 'Content-Length'), 0);
  if ContentLen > C_MCP_MAX_BODY then
    begin
      SendHttpResponse(ASock, 400, 'application/json', '{"ok":false,"error":"body too large"}');
      Exit;
    end;
  Guard := 0;
  while (Length(Body) < ContentLen) and (Guard < 500) do
    begin
      if TSocketAPI.Readable(ASock, 5000) <= 0 then
        Break;
      N := fpRecv(ASock, @Buf[0], SizeOf(Buf), 0);
      if N <= 0 then
        Break;
      SetLength(Line, N);
      Move(Buf[0], Line[1], N);
      Body := Body + Line;
      Inc(Guard);
    end;
  if Length(Body) > ContentLen then
    Body := Copy(Body, 1, ContentLen);

  if (Method = 'GET') and ((PathOnly = '/health') or (PathOnly = '/')) then
    begin
      RespBody := '{"ok":true,"service":"' + JsonEscape(FCore.ServerName) +
        '","transport":"streamable-http","mcp_path":"' + JsonEscape(FPath) +
        '","auth":' + BoolToStr(FToken <> '', 'true', 'false') +
        ',"tools":6,"version":"' + C_ZSHELL_MCP_VERSION + '"}';
      SendHttpResponse(ASock, 200, 'application/json', RespBody);
      Exit;
    end;

  if Method = 'OPTIONS' then
    begin
      SendHttpResponse(ASock, 204, 'text/plain', '');
      Exit;
    end;

  if Method <> 'POST' then
    begin
      SendHttpResponse(ASock, 405, 'application/json', '{"ok":false,"error":"use POST /mcp"}');
      Exit;
    end;

  if PathOnly <> FPath then
    begin
      SendHttpResponse(ASock, 404, 'application/json', '{"ok":false,"error":"unknown path"}');
      Exit;
    end;

  if FToken <> '' then
    begin
      Auth := HeaderValue(Header, 'Authorization');
      TokenGot := HeaderValue(Header, 'X-MCP-Token');
      AuthOk := False;
      if (Pos('Bearer ', Auth) = 1) and (Trim(Copy(Auth, 8, MaxInt)) = FToken) then
        AuthOk := True;
      if (TokenGot <> '') and (TokenGot = FToken) then
        AuthOk := True;
      if not AuthOk then
        begin
          RespBody := '{"jsonrpc":"2.0","id":null,"error":{"code":-32001,"message":"unauthorized"}}';
          SendHttpResponse(ASock, 401, 'application/json', RespBody);
          Exit;
        end;
    end;

  if not FCore.HandleHttp(Body, Header, Status, RespBody) then
    begin
      if RespBody = '' then
        begin
          RespBody := '{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"parse error"}}';
          Status := 200;
        end;
      SendHttpResponse(ASock, Status, 'application/json', RespBody);
      Exit;
    end;
  if Status = 202 then
    SendHttpResponse(ASock, 202, 'application/json', '')
  else
    SendHttpResponse(ASock, Status, 'application/json', RespBody);
end;

// ---------------------------------------------------------------------------
// Minimal HTTP POST client (plain HTTP, Content-Length response)
// ---------------------------------------------------------------------------

function ShellMCPHttpPost(const AUrl, ABearerToken, ABody: string;
  out AStatusCode: Integer; out ARespBody, AError: string; ATimeoutMS: Integer): Boolean;
var
  Url, Rest, Host, HostOnly, Path, Req, Resp, Headers, StatusLine: string;
  Port, Sock, N, HeaderEnd, LenPos, LineEnd, ContentLen: Integer;
  Addr: TInetSockAddr;
  Buf: array[0..8191] of Char;
  P: Integer;
  Got: string;
  Guard: Integer;
begin
  Result := False;
  AStatusCode := 0;
  ARespBody := '';
  AError := '';
  Url := Trim(AUrl);
  if Pos('http://', LowerCase(Url)) <> 1 then
    begin
      AError := 'only http:// URLs are supported: ' + Url;
      Exit;
    end;
  Rest := Copy(Url, 8, MaxInt);
  P := Pos('/', Rest);
  if P > 0 then
    begin
      Host := Copy(Rest, 1, P - 1);
      Path := Copy(Rest, P, MaxInt);
    end
  else
    begin
      Host := Rest;
      Path := '/';
    end;
  if not ParseHostPort(Host, HostOnly, Port) then
    begin
      AError := 'invalid host:port in URL: ' + AUrl;
      Exit;
    end;
  Host := HostOnly;
  Sock := fpSocket(AF_INET, SOCK_STREAM, 0);
  if Sock < 0 then
    begin
      AError := 'socket() failed';
      Exit;
    end;
  try
    FillChar(Addr, SizeOf(Addr), 0);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(Port);
    Addr.sin_addr.s_addr := StrToNetAddr(Host).s_addr;
    if fpConnect(Sock, @Addr, SizeOf(Addr)) <> 0 then
      begin
        AError := 'connect failed: ' + Host + ':' + IntToStr(Port);
        Exit;
      end;
    Req := 'POST ' + Path + ' HTTP/1.1' + #13#10 +
      'Host: ' + Host + ':' + IntToStr(Port) + #13#10 +
      'Content-Type: application/json' + #13#10 +
      'Accept: application/json, text/event-stream' + #13#10 +
      'Connection: close' + #13#10 +
      'Content-Length: ' + IntToStr(Length(ABody)) + #13#10;
    if Trim(ABearerToken) <> '' then
      Req := Req + 'Authorization: Bearer ' + Trim(ABearerToken) + #13#10;
    Req := Req + #13#10 + ABody;
    if fpSend(Sock, @Req[1], Length(Req), 0) < 0 then
      begin
        AError := 'send failed';
        Exit;
      end;
    Resp := '';
    Guard := 0;
    while Guard < 400 do
      begin
        if TSocketAPI.Readable(Sock, ATimeoutMS) <= 0 then
          begin
            AError := 'timeout waiting for response';
            Exit;
          end;
        N := fpRecv(Sock, @Buf[0], SizeOf(Buf), 0);
        if N <= 0 then
          Break;
        SetLength(Got, N);
        Move(Buf[0], Got[1], N);
        Resp := Resp + Got;
        HeaderEnd := Pos(#13#10#13#10, Resp);
        if HeaderEnd > 0 then
          begin
            Headers := Copy(Resp, 1, HeaderEnd - 1);
            ContentLen := StrToIntDef(HeaderValue(Headers, 'Content-Length'), -1);
            if (ContentLen >= 0) and (Length(Resp) >= HeaderEnd + 3 + ContentLen) then
              Break;
          end;
        Inc(Guard);
      end;
    HeaderEnd := Pos(#13#10#13#10, Resp);
    if HeaderEnd <= 0 then
      begin
        AError := 'malformed HTTP response';
        Exit;
      end;
    Headers := Copy(Resp, 1, HeaderEnd - 1);
    StatusLine := Headers;
    LineEnd := Pos(#13#10, Headers);
    if LineEnd > 0 then
      StatusLine := Copy(Headers, 1, LineEnd - 1);
    P := Pos(' ', StatusLine);
    if P > 0 then
      AStatusCode := StrToIntDef(Copy(StatusLine, P + 1, 3), 0);
    ARespBody := Copy(Resp, HeaderEnd + 4, MaxInt);
    // Handle chunked transfer if present (case-insensitive marker).
    if Pos('transfer-encoding: chunked', LowerCase(Headers)) > 0 then
      begin
        Got := '';
        P := 1;
        while P <= Length(ARespBody) do
          begin
            LenPos := Pos(#13#10, Copy(ARespBody, P, MaxInt));
            if LenPos <= 0 then Break;
            LenPos := P + LenPos - 1;
            N := StrToIntDef('$' + Trim(Copy(ARespBody, P, LenPos - P)), 0);
            if N <= 0 then Break;
            Got := Got + Copy(ARespBody, LenPos + 2, N);
            P := LenPos + 2 + N + 2;
          end;
        ARespBody := Got;
      end;
    Result := True;
  finally
    CloseSocket(Sock);
  end;
end;

end.