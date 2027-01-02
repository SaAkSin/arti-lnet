{ Tests of lNet without the VCL: the eventers, and what an HTTP server answers to odd requests }
program CoreTests;

{$mode delphi}{$H+}
{$APPTYPE CONSOLE}

uses
  SysUtils, Sockets, Testing, LnetTests, lCommon, lNet, lHTTP, lWebServer;

{ What the server answers to these bytes, until it is quiet for a moment }
function Answer(Server: TLHTTPServer; const Request: string): string;
var
  Address: TInetSockAddr;
  Size: TSockLen;
  Socket: Tsocket;
  Client: TLTcp;
  Text: string;
  Start: QWord;
begin
  Result := '';
  Size := SizeOf(Address);
  Server.IterReset;
  Socket := Server.Iterator.Handle;
  fpGetSockName(Socket, @Address, @Size);
  Client := TLTcp.Create(nil);
  try
    Client.Timeout := 0;
    Client.Connect('127.0.0.1', ntohs(Address.sin_port));
    Start := GetTickCount64;
    while not Client.Connected and (GetTickCount64 - Start < 2000) do
    begin
      Client.CallAction;
      Server.CallAction;
    end;
    Client.SendMessage(Request);
    Start := GetTickCount64;
    while GetTickCount64 - Start < 100 do
    begin
      Server.CallAction;
      Client.CallAction;
      if Client.Connected and (Client.GetMessage(Text) > 0) then
        Result := Result + Text;
      Sleep(1);
    end;
  finally
    Client.Free;
  end;
end;

procedure TestRequests;
var
  Server: TLHTTPServer;
  Files: TFileHandler;
  Dir: string;

  procedure Expect(const Request, Part, What: string);
  begin
    CheckHas(Part, Answer(Server, Request), What);
  end;

  procedure Get(const Path, Part: string);
  begin
    Expect('GET ' + Path + ' HTTP/1.1'#13#10'Host: a'#13#10#13#10, Part, Path);
  end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'arti-lnet-' + IntToStr(GetProcessID) +
    PathDelim;
  SaveText(Dir + 'secret.txt', 'secret');
  SaveText(Dir + 'root' + PathDelim + 'index.html', 'welcome');
  SaveText(Dir + 'root' + PathDelim + 'a b.txt', 'a space');
  SaveText(Dir + 'root' + PathDelim + '..c.txt', 'two dots');
  Files := TFileHandler.Create;
  Server := TLHTTPServer.Create(nil);
  try
    Files.DocumentRoot := Dir + 'root';
    Files.DirIndexList.Add('index.html');
    Files.Methods := [hmGet, hmHead];
    Server.RegisterHandler(Files);
    Server.Timeout := 0;
    Check(Server.Listen(0, '127.0.0.1'), 'listens');
    Get('/', 'welcome');
    Get('/index.html?x=1', 'welcome');
    Get('/a%20b.txt', 'a space');
    Get('/..c.txt', 'two dots');
    Get('/none', ' 404 ');
    Get('/../secret.txt', ' 403 ');
    Get('//../secret.txt', ' 403 ');
    Get('/%2e%2e/secret.txt', ' 403 ');
    Get('/..%5csecret.txt', ' 403 ');
    Get('/index.html/../../secret.txt', ' 403 ');
    Get('/%', ' 404 ');
    Expect('GET /index.html HTTP/1.1'#13#10#13#10, ' 400 ', 'no host');
    Expect('POST / HTTP/1.1'#13#10'Host: a'#13#10'Content-Length: -500'#13#10#13#10, ' 400 ',
      'a negative length');
    Answer(Server, 'POST / HTTP/1.1'#13#10'Host: a'#13#10'Transfer-Encoding: chunked'#13#10#13#10 +
      'FFFFFF00'#13#10'x'#13#10);
    Get('/', 'welcome');
  finally
    Server.Free;
    Files.Free;
    DeleteFile(Dir + 'secret.txt');
    DeleteFile(Dir + 'root' + PathDelim + 'index.html');
    DeleteFile(Dir + 'root' + PathDelim + 'a b.txt');
    DeleteFile(Dir + 'root' + PathDelim + '..c.txt');
    RemoveDir(Dir + 'root');
    RemoveDir(Dir);
  end;
end;

{ The dates of HTTP need what has to be added to GMT. The system functions count the other way round, in minutes. }
procedure TestTimeZone;
begin
  CheckEquals(-GetLocalTimeOffset * 60, TZSeconds, 'the time zone');
end;

begin
  TestLnet;
  Run('time zone', TestTimeZone);
  Run('http: requests', TestRequests);
  WriteLn(Checks, ' checks, ', Failures, ' failed');
  if Failures > 0 then
    Halt(1);
end.
