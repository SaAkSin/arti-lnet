{ Tests of the HTTP server and client, of CGI and of FastCGI. The other side is made of plain
  sockets here, so that it can say odd things. A file with a key and a certificate as the parameter
  adds the tests of TLS. }
program HttpTests;

{$mode delphi}{$H+}
{$APPTYPE CONSOLE}

uses
  {$ifdef UNIX} BaseUnix, {$endif}
  SysUtils, Classes, Types, Sockets, Testing, lEvents, lNet, lNetSSL, lHTTP, lHTTPUtil, lWebServer, lProcess,
  lFastCGI, lStrBuffer;

const
  CRLF = #13#10;
  MaxWait = 5000;

type
  TLHTTPStatusArray = array of TLHTTPStatus;

  { One end of a connection that sends and gets bytes as they are }
  TEnd = class
  private
    Rest: string;
    procedure Connected(Socket: TLSocket);
    procedure Accepted(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure CanSend(Socket: TLSocket);
    procedure Disconnected(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure Make;
  public
    Tcp: TLTcp;
    Socket: TLSocket;
    Port: Word;
    Got, Errors: string;
    Count: Int64;       // of all bytes, also of those that Got does not have anymore
    Accepts, Closes: Integer;
    Keep: Integer;      // so many bytes at most are left in Got, 0 for all
    Ready: Boolean;
    constructor Connect(APort: Word; Session: TLSession = nil);
    constructor Listen(Session: TLSession = nil);
    destructor Destroy; override;
    procedure Send(const Text: string);
    procedure SendAndClose(const Text: string);
    procedure Pause(On_: Boolean);
  end;

  { A client of the library }
  TClient = class
  private
    procedure Headers(Socket: TLHTTPClientSocket);
    function Input(Socket: TLHTTPClientSocket; Buffer: PChar; Size: Integer): Integer;
    procedure Done(Socket: TLHTTPClientSocket);
    procedure Disconnected(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
  public
    Http: TLHTTPClient;
    Log, Got: string;
    Next: string;       // asks for this when an answer is done
    Take: Integer;      // so many bytes at most at a time, 0 for all
    Failed: TLHTTPClientError;
    Status: TLHTTPStatus;
    constructor Create(APort: Word);
    destructor Destroy; override;
    procedure Ask(const URI: string; Method: TLHTTPMethod = hmGet);
  end;

  { Answers what the address says, for example /add/100000 }
  THandler = class(TURIHandler)
  protected
    function HandleURI(ASocket: TLHTTPServerSocket): TOutputItem; override;
  end;

  TPage = class(TBufferOutput)
  private
    What, Input: string;
    Size, Round: Integer;
  protected
    procedure DoneInput; override;
    function HandleInput(ABuffer: PChar; ASize: Integer): Integer; override;
    function FillBuffer: TWriteBlockStatus; override;
  end;

  TForm = class(TFormOutput)
  protected
    function FillBuffer: TWriteBlockStatus; override;
  end;

var
  Loop: TLEventer;
  Dir: string;        // with a folder root for the server
  KeyFile: string;

{ TEnd }

procedure TEnd.Make;
begin
  Tcp := TLTcp.Create(nil);
  Tcp.Eventer := Loop;
  Tcp.OnConnect := Connected;
  Tcp.OnAccept := Accepted;
  Tcp.OnReceive := Receive;
  Tcp.OnCanSend := CanSend;
  Tcp.OnDisconnect := Disconnected;
  Tcp.OnError := Error;
end;

constructor TEnd.Connect(APort: Word; Session: TLSession);
begin
  Make;
  if Session <> nil then
    Tcp.Session := Session;
  Tcp.Connect('127.0.0.1', APort);
end;

function PortOf(Connection: TLTcp): Word;
var
  Address: TInetSockAddr;
  Size: TSockLen;
begin
  Size := SizeOf(Address);
  Connection.IterReset;
  fpGetSockName(Connection.Iterator.Handle, @Address, @Size);
  Result := ntohs(Address.sin_port);
end;

constructor TEnd.Listen(Session: TLSession);
begin
  Make;
  if Session <> nil then
    Tcp.Session := Session;
  Check(Tcp.Listen(0, '127.0.0.1'), 'listens');
  Port := PortOf(Tcp);
end;

destructor TEnd.Destroy;
begin
  Tcp.Free;
  inherited Destroy;
end;

procedure TEnd.Connected(Socket: TLSocket);
begin
  Self.Socket := Socket;
  Ready := True;
  CanSend(Socket);
end;

procedure TEnd.Accepted(Socket: TLSocket);
begin
  Self.Socket := Socket;
  Inc(Accepts);
  Ready := True;
  CanSend(Socket);
end;

procedure TEnd.Receive(Socket: TLSocket);
var
  Text: string;
begin
  while Socket.GetMessage(Text) > 0 do
  begin
    Inc(Count, Length(Text));
    Got := Got + Text;
    if (Keep > 0) and (Length(Got) > Keep) then
      SetLength(Got, Keep);
  end;
end;

procedure TEnd.CanSend(Socket: TLSocket);
var
  Sent: Integer;
begin
  while Ready and (Socket = Self.Socket) and (Rest <> '') do
  begin
    Sent := Socket.Send(Rest[1], Length(Rest));
    if Sent <= 0 then Break;
    Delete(Rest, 1, Sent);
  end;
end;

procedure TEnd.Disconnected(Socket: TLSocket);
begin
  Inc(Closes);
  if Socket <> Self.Socket then Exit;
  Ready := False;
  Self.Socket := nil;
end;

procedure TEnd.Error(const Text: string; Socket: TLSocket);
begin
  Errors := Errors + Text + '; ';
end;

procedure TEnd.Send(const Text: string);
begin
  Rest := Rest + Text;
  if Ready then
    CanSend(Socket);
end;

procedure TEnd.SendAndClose(const Text: string);
begin
  Send(Text);
  while Rest <> '' do
    Loop.CallAction;
  Socket.Disconnect;
end;

{ Reads nothing for now }
procedure TEnd.Pause(On_: Boolean);
begin
  Socket.IgnoreRead := On_;
end;

{ TClient }

constructor TClient.Create(APort: Word);
begin
  Http := TLHTTPClient.Create(nil);
  Http.Eventer := Loop;
  Http.Host := '127.0.0.1';
  Http.Port := APort;
  Http.OnProcessHeaders := Headers;
  Http.OnInput := Input;
  Http.OnDoneInput := Done;
  Http.OnDisconnect := Disconnected;
  Http.OnError := Error;
end;

destructor TClient.Destroy;
begin
  Http.Free;
  inherited Destroy;
end;

procedure TClient.Ask(const URI: string; Method: TLHTTPMethod);
begin
  Http.Method := Method;
  Http.URI := URI;
  Http.SendRequest;
end;

procedure TClient.Headers(Socket: TLHTTPClientSocket);
begin
  Log := Log + 'headers ';
end;

function TClient.Input(Socket: TLHTTPClientSocket; Buffer: PChar; Size: Integer): Integer;
var
  Text: string;
begin
  if (Take > 0) and (Size > Take) then
    Size := Take;
  SetString(Text, Buffer, Size);
  Got := Got + Text;
  Result := Size;
end;

procedure TClient.Done(Socket: TLHTTPClientSocket);
var
  URI: string;
begin
  Log := Log + 'done' + IntToStr(Socket.ResponseStatusCode) + ' ';
  Status := Socket.ResponseStatus;
  if Next = '' then Exit;
  URI := Next;
  Next := '';
  Ask(URI);
end;

procedure TClient.Disconnected(Socket: TLSocket);
begin
  Log := Log + 'disconnect ';
  Failed := TLHTTPClientSocket(Socket).Error;
end;

procedure TClient.Error(const Text: string; Socket: TLSocket);
begin
  Log := Log + 'error ';
end;

{ The common things }

{ An event loop of its own for each test. What one test leaves behind does not disturb the next. }
procedure Fresh;
begin
  Loop := BestEventerClass.Create;
  Loop.Timeout := 5;
end;

procedure Done;
begin
  Loop.DeleteRef;
  Loop := nil;
end;

procedure Settle(Time: Integer = 60);
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Loop.CallAction;
  until GetTickCount64 - Start >= Time;
end;

{ Until the end has got this text, or its connection is closed }
function WaitFor(Peer: TEnd; const Text: string; Time: Integer = MaxWait): Boolean;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Result := Pos(Text, Peer.Got) > 0;
    if Result or (Peer.Closes > 0) and not Peer.Ready then Exit;
    Loop.CallAction;
  until GetTickCount64 - Start > Time;
end;

function WaitLog(Client: TClient; const Text: string; Time: Integer = MaxWait): Boolean;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Result := Pos(Text, Client.Log) > 0;
    if Result then Exit;
    Loop.CallAction;
  until GetTickCount64 - Start > Time;
end;

function WaitClosed(Peer: TEnd; Time: Integer = MaxWait): Boolean;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Result := Peer.Closes > 0;
    if Result then Exit;
    Loop.CallAction;
  until GetTickCount64 - Start > Time;
end;

function WaitCount(Peer: TEnd; Count: Int64; Time: Integer = MaxWait): Boolean;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Result := Peer.Count >= Count;
    if Result or (Peer.Closes > 0) and not Peer.Ready then Exit;
    Loop.CallAction;
  until GetTickCount64 - Start > Time;
end;

{ How often the loop has something to do although nothing happens }
function Idle(Time: Integer = 100): Integer;
var
  Start: QWord;
begin
  Result := 0;
  Start := GetTickCount64;
  repeat
    if Loop.CallAction then
      Inc(Result);
  until GetTickCount64 - Start >= Time;
end;

function Body(const Answer: string): string;
begin
  Result := Copy(Answer, Pos(CRLF + CRLF, Answer) + 4, MaxInt);
end;

{ The body of a chunked answer, or what is wrong with it }
function Unchunk(Text: string): string;
var
  Size, At: Integer;
begin
  Result := '';
  Text := Body(Text);
  repeat
    At := Pos(CRLF, Text);
    if At = 0 then Exit('no size after ' + IntToStr(Length(Result)) + ' bytes');
    if not TryStrToInt('$' + Copy(Text, 1, At - 1), Size) then
      Exit('a wrong size after ' + IntToStr(Length(Result)) + ' bytes');
    Delete(Text, 1, At + 1);
    if Copy(Text, Size + 1, 2) <> CRLF then
      Exit('a wrong end after ' + IntToStr(Length(Result)) + ' bytes');
    Result := Result + Copy(Text, 1, Size);
    Delete(Text, 1, Size + 2);
  until Size = 0;
end;

{ A text in which each part is different }
function LongText(Size: Integer): string;
var
  I: Integer;
begin
  Result := '';
  I := 0;
  while Length(Result) < Size do
  begin
    Inc(I);
    Result := Result + IntToStr(I) + ' ';
  end;
  SetLength(Result, Size);
end;

procedure CheckHas(const Part, Text, What: string);
begin
  Check(Pos(Part, Text) > 0, Format('%s: "%s" is not in "%s"', [What, Copy(Part, 1, 100),
    Copy(Text, 1, 300)]));
end;

procedure CheckSame(const Expected, Actual, What: string);
var
  I: Integer;
begin
  I := 1;
  while (I <= Length(Expected)) and (I <= Length(Actual)) and (Expected[I] = Actual[I]) do
    Inc(I);
  Check(Expected = Actual, Format('%s: %d bytes, expected %d, the first difference at %d', [What,
    Length(Actual), Length(Expected), I]));
end;

function HowOften(const Part, Text: string): Integer;
var
  At: Integer;
begin
  Result := 0;
  At := Pos(Part, Text);
  while At > 0 do
  begin
    Inc(Result);
    At := Pos(Part, Text, At + 1);
  end;
end;

function Request(const Line: string; const Headers: string = ''): string;
begin
  Result := Line + ' HTTP/1.1' + CRLF + 'Host: a' + CRLF + Headers + CRLF;
end;

type
  { A server of the library with files, and with what THandler answers }
  TServer = class
    Http: TLHTTPServer;
    Files: TFileHandler;
    Handler: THandler;
    Port: Word;
    Errors: string;
    Cgi: TCGIHandler;
    Php: TPHPCGIHandler;
    constructor Create(Session: TLSession = nil);
    destructor Destroy; override;
    procedure Error(const Text: string; Socket: TLSocket);
    function Ask(const Text: string; const Until_: string = ''): string;
  end;

constructor TServer.Create(Session: TLSession);
begin
  Http := TLHTTPServer.Create(nil);
  Http.Eventer := Loop;
  if Session <> nil then
    Http.Session := Session;
  Http.OnError := Error;
  { The one that came last is asked first. }
  Handler := THandler.Create;
  Http.RegisterHandler(Handler);
  Files := TFileHandler.Create;
  Files.DocumentRoot := Dir + 'root';
  Files.Methods := [hmGet, hmHead];
  Php := TPHPCGIHandler.Create;
  Files.RegisterHandler(Php);
  Http.RegisterHandler(Files);
  Cgi := TCGIHandler.Create;
  Cgi.FCGIRoot := Dir + 'cgi' + PathDelim;
  Cgi.FScriptPathPrefix := 'cgi/';
  Cgi.FEnvPath := '/bin:/usr/bin';
  Http.RegisterHandler(Cgi);
  Check(Http.Listen(0, '127.0.0.1'), 'the server listens');
  Port := PortOf(Http);
end;

destructor TServer.Destroy;
begin
  Http.Free;
  Files.Free;
  Php.Free;
  Cgi.Free;
  Handler.Free;
  inherited Destroy;
end;

procedure TServer.Error(const Text: string; Socket: TLSocket);
begin
  Errors := Errors + Text + '; ';
end;

{ What the server answers to this on a new connection, until this text comes or it closes }
function TServer.Ask(const Text, Until_: string): string;
var
  Peer: TEnd;
begin
  Peer := TEnd.Connect(Port);
  try
    Peer.Send(Text);
    if Until_ <> '' then
      WaitFor(Peer, Until_)
    else
      WaitClosed(Peer);
    Result := Peer.Got;
  finally
    Peer.Free;
  end;
end;

{ THandler }

function THandler.HandleURI(ASocket: TLHTTPServerSocket): TOutputItem;
var
  Page: TPage;
  Path: string;
  At: Integer;
begin
  Result := nil;
  Path := ASocket.FRequestInfo.Argument;
  At := Pos('/', Path);
  if At = 0 then Exit;
  Page := TPage.Create(ASocket);
  Page.What := Copy(Path, 1, At - 1);
  Page.Size := StrToIntDef(Copy(Path, At + 1, 20), 0);
  if Page.What = 'known' then
    ASocket.FHeaderOut.ContentLength := Page.Size;
  Result := Page;
end;

{ TPage }

function TPage.HandleInput(ABuffer: PChar; ASize: Integer): Integer;
var
  Text: string;
begin
  SetString(Text, ABuffer, ASize);
  Input := Input + Text;
  Result := ASize;
end;

procedure TPage.DoneInput;
begin
  TLHTTPServerSocket(Socket).StartResponse(Self);
end;

function TPage.FillBuffer: TWriteBlockStatus;
var
  Text: string;
  Stream: TStream;
begin
  Result := wsDone;
  Inc(Round);
  if What = 'echo' then
    Add(Format('%d %s %s', [Length(Input), Input, TLHTTPServerSocket(Socket).FRequestInfo.Argument]))
  else if (What = 'add') or (What = 'known') then
    Add(LongText(Size))
  else if What = 'parts' then
  begin
    { The same text in three calls }
    Text := LongText(Size);
    Add(Copy(Text, 1 + (Round - 1) * (Size div 3), Size div 3));
    if Round < 3 then
      Result := wsPendingData
    else
      Add(Copy(Text, 1 + 3 * (Size div 3), Size));
  end
  else if (What = 'memory') or (What = 'stream') then
  begin
    Text := LongText(Size);
    if What = 'memory' then
      Stream := TMemoryStream.Create
    else
      Stream := TStringStream.Create(Text);
    if What = 'memory' then
      Stream.WriteBuffer(Text[1], Length(Text));
    Stream.Position := 0;
    Add('before ');
    Add(Stream, True);
    Add(' after');
  end
  else if What = 'nothing' then
  else
    Add('what?');
end;

{ TForm }

function TForm.FillBuffer: TWriteBlockStatus;
var
  I: Integer;
  Value: string;
begin
  for I := 0 to FRequestVars.Count - 1 do
  begin
    Value := string(Pointer(FRequestVars.Objects[I]));
    Add(Format('[%s=%d %s]', [FRequestVars[I], Length(Value), Copy(Value, 1, 20)]));
  end;
  Result := wsDone;
end;

function NewForm(ASocket: TLHTTPServerSocket): TFormOutput;
begin
  Result := nil;
  if StrComp(ASocket.FRequestInfo.Argument, 'form') = 0 then
    Result := TForm.Create(ASocket);
end;

{ The server }

procedure SaveSparse(const Name: string; Size: Int64);
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(Name, fmCreate);
  try
    Stream.Size := Size;
  finally
    Stream.Free;
  end;
end;

{ Files that are found, but cannot be opened }
procedure TestUnreadable;
var
  Server: TServer;
  {$ifdef UNIX}
  Socket: Longint;
  Address: sockaddr_un;
  Limit, Small: TRLimit;
  Peer: TEnd;
  {$endif}
  Root, Text: string;
begin
  Fresh;
  Root := Dir + 'root' + PathDelim;
  Server := TServer.Create;
  try
    SaveText(Root + 'small.txt', 'small');
    {$ifdef UNIX}
    { One that is no file }
    Socket := fpSocket(AF_UNIX, SOCK_STREAM, 0);
    FillChar(Address, SizeOf(Address), 0);
    Address.sun_family := AF_UNIX;
    StrPCopy(@Address.sun_path, Root + 'socket');
    Check(fpBind(Socket, @Address, SizeOf(Address)) = 0, 'a socket in the folder');
    Text := Server.Ask(Request('GET /socket', 'Connection: close' + CRLF));
    CheckHas(' 404 ', Text, 'a file that is no file');
    CloseSocket(Socket);
    DeleteFile(Root + 'socket');
    { One without permission. The superuser may read it all the same. }
    if fpGetUid <> 0 then
    begin
      SaveText(Root + 'closed.txt', 'closed');
      fpChmod(Root + 'closed.txt', 0);
      Text := Server.Ask(Request('GET /closed.txt'));
      CheckHas(' 403 ', Text, 'a file without permission');
      DeleteFile(Root + 'closed.txt');
    end;
    { No descriptor is left }
    Peer := TEnd.Connect(Server.Port);
    try
      Peer.Send(Request('GET /small.txt'));
      Check(WaitFor(Peer, 'small'), 'a small file');
      Peer.Got := '';
      fpGetRLimit(RLIMIT_NOFILE, @Limit);
      Small := Limit;
      Small.rlim_cur := 3;
      fpSetRLimit(RLIMIT_NOFILE, @Small);
      try
        Peer.Send(Request('GET /small.txt', 'Connection: close' + CRLF));
        WaitFor(Peer, CRLF + CRLF);
      finally
        fpSetRLimit(RLIMIT_NOFILE, @Limit);
      end;
      CheckHas(' 500 ', Peer.Got, 'a file without a free descriptor');
    finally
      Peer.Free;
    end;
    {$endif}
    Text := Server.Ask(Request('GET /small.txt'), 'small');
    CheckHas(' 200 ', Text, 'the server goes on');
    CheckEquals(2, FileMode, 'the program may write to files afterwards');
  finally
    Server.Free;
    Done;
    DeleteFile(Root + 'small.txt');
  end;
end;

procedure TestLengths;
const
  Size = Int64(5) * 1024 * 1024 * 1024;
var
  Server: TServer;
  Peer: TEnd;
  Name, Text: string;
begin
  Fresh;
  Name := Dir + 'root' + PathDelim + 'huge.bin';
  SaveSparse(Name, Size + 7);
  Server := TServer.Create;
  try
    Text := Server.Ask(Request('HEAD /huge.bin'), CRLF + CRLF);
    CheckHas('Content-Length: 5368709127' + CRLF, Text, 'the length of a huge file');
    Peer := TEnd.Connect(Server.Port);
    Peer.Keep := 500;
    try
      Peer.Send(Request('GET /huge.bin'));
      Check(WaitCount(Peer, 200000), 'its start');
      CheckHas('Content-Length: 5368709127' + CRLF, Peer.Got, 'the length with it');
    finally
      Peer.Free;
    end;
    { What the server gets }
    Peer := TEnd.Connect(Server.Port);
    try
      Peer.Send(Request('POST /echo/', 'Content-Length: 5368709127' + CRLF) + 'start');
      Settle;
      CheckSame('', Peer.Got, 'a huge body is awaited');
      Check(Peer.Ready, 'the connection stays');
    finally
      Peer.Free;
    end;
    CheckHas(' 400 ', Server.Ask(Request('POST /echo/', 'Content-Length: 99999999999999999999' + CRLF)),
      'more than there can be');
    CheckHas(' 400 ', Server.Ask(Request('POST /echo/', 'Content-Length: $10' + CRLF)),
      'a length in another system');
    CheckHas(' 400 ', Server.Ask(Request('POST /echo/', 'Content-Length: +5' + CRLF)),
      'a length with a sign');
    Text := Server.Ask(Request('POST /echo/', 'Content-Length: -5' + CRLF));
    CheckEquals(1, HowOften('HTTP/1.1 ', Text), 'one answer to a negative length');
    CheckHas(' 400 ', Server.Ask(Request('POST /echo/', 'Content-Length: 5' + CRLF +
      'Content-Length: 6' + CRLF) + '12345'), 'two lengths');
    CheckHas(' 400 ', Server.Ask(Request('POST /echo/', 'Content-Length: 5' + CRLF +
      'Transfer-Encoding: chunked' + CRLF) + '0' + CRLF + CRLF), 'a length and chunks');
  finally
    Server.Free;
    Done;
    DeleteFile(Name);
  end;
end;

{ The file changes while the answer is under way }
procedure TestChangingFile;
const
  Size = 20 * 1024 * 1024;
var
  Server: TServer;
  Peer: TEnd;
  Name, Text: string;
  Stream: TFileStream;
  I, Length_: Integer;
begin
  Fresh;
  Name := Dir + 'root' + PathDelim + 'change.bin';
  Server := TServer.Create;
  try
    for I := 1 to 2 do
    begin
      SaveSparse(Name, Size);
      Peer := TEnd.Connect(Server.Port);
      try
        Peer.Keep := 300;
        Peer.Send(Request('GET /change.bin'));
        WaitFor(Peer, CRLF + CRLF);
        Peer.Pause(True);
        Settle;
        Check(Peer.Count < Size, 'not all is sent');
        Length_ := Pos(CRLF + CRLF, Peer.Got) + 3;
        Stream := TFileStream.Create(Name, fmOpenReadWrite or fmShareDenyNone);
        if I = 1 then
          Stream.Size := Size + 1000
        else
          Stream.Size := Size div 2;
        Stream.Free;
        Peer.Pause(False);
        if I = 1 then
        begin
          WaitCount(Peer, Length_ + Size);
          Settle;
          CheckEquals(Length_ + Size, Peer.Count, 'as much as was said');
          Peer.Got := '';
          Peer.Send(Request('GET /none'));
          WaitFor(Peer, CRLF + CRLF);
          CheckHas('HTTP/1.1 404 ', Copy(Peer.Got, 1, 20), 'the next answer');
        end
        else
        begin
          Check(WaitClosed(Peer), 'closes when there is less');
          Check(Peer.Count < Length_ + Size, 'no more than there is');
        end;
      finally
        Peer.Free;
      end;
    end;
    SaveText(Name, '');
    Text := Server.Ask(Request('GET /change.bin'), CRLF + CRLF);
    CheckHas(' 200 ', Text, 'an empty file');
  finally
    Server.Free;
    Done;
    DeleteFile(Name);
  end;
end;

{ What is in one request after another on the same connection }
procedure TestRequests;
var
  Server: TServer;
  Peer: TEnd;
  Text, Big: string;
  I: Integer;

  procedure Ask(const Request, Answer, What: string);
  begin
    { After a failure the next one gets another try. }
    if not Peer.Ready or (Pos('HTTP/', Peer.Got) = 0) then
    begin
      Peer.Free;
      Peer := TEnd.Connect(Server.Port);
    end;
    Peer.Got := '';
    Peer.Send(Request);
    WaitFor(Peer, Answer);
    CheckHas(Answer, Peer.Got, What);
  end;

begin
  Fresh;
  Server := TServer.Create;
  SaveText(Dir + 'root' + PathDelim + 'small.txt', 'small');
  Peer := TEnd.Connect(Server.Port);
  try
    for I := 1 to 3 do
      Ask(Request('GET /small.txt'), 'small', Format('request %d without a word of keeping', [I]));
    Ask('GET /small.txt HTTP/1.1' + CRLF + 'Host:a' + CRLF + CRLF, 'small', 'no space after the colon');
    Ask(Request('GET /small.txt', 'Accept:' + CRLF), 'small', 'an empty value');
    Ask(Request('GET /small.txt', 'Accept: ' + CRLF), 'small', 'a space as the value');
    Ask(Request('POST /echo/', 'Content-Length: ' + #9 + ' 5 ' + #9 + CRLF) + 'hello', '5 hello echo/',
      'blanks around a value');
    Ask(Request('POST /echo/', 'Content-Length:5' + CRLF) + 'hello', '5 hello echo/',
      'a length without a space');
    Ask(Request('POST /echo/', 'Transfer-Encoding: chunked' + CRLF) + '5;a=b' + CRLF + 'hello' + CRLF +
      '0' + CRLF + 'Host: b' + CRLF + 'Something odd' + CRLF + CRLF, '5 hello echo/', 'chunks');
    CheckEquals(1, HowOften('HTTP/1.1 ', Peer.Got), 'one answer to a trailer');
    Ask(Request('GET http://a/small.txt'), 'small', 'a whole address');
    Ask(Request('GET /small.txt', 'If-Modified-Since: Sun, 99 Nov 1994 08:49:37 GMT' + CRLF), 'small',
      'a date that does not exist');
    Ask(Request('GET /small.txt', 'If-Modified-Since: Sun, 06 Nov 2094 08:49:37 GMT' + CRLF), 'small',
      'a date to come');
    { All of them at once }
    Peer.Got := '';
    Text := '';
    for I := 1 to 300 do
      Text := Text + Request('GET /small.txt?' + IntToStr(I));
    Peer.Send(Text + Request('GET /none'));
    WaitFor(Peer, ' 404 ');
    CheckEquals(300, HowOften(CRLF + CRLF + 'small', Peer.Got), 'answers to what came at once');
    { A body that ends just where the buffer ends, and around it }
    for I := 4090 to 4100 do
    begin
      Text := Request('POST /echo/', 'Content-Length: 4000' + CRLF);
      Text := Request('POST /echo/', 'Content-Length: 4000' + CRLF + 'X: ' +
        StringOfChar('x', I - 4000 - Length(Text) - 5) + CRLF);
      CheckEquals(I, Length(Text) + 4000, 'the size of the request');
      Ask(Text + StringOfChar('b', 4000), '4000 b', Format('a request of %d bytes', [I]));
      WaitFor(Peer, 'echo/');
    end;
    { A big body, and a big head right behind it }
    Big := LongText(100000);
    Text := Request('POST /echo/', 'Content-Length: 100000' + CRLF) + Big + 'GET /small.txt HTTP/1.1' +
      CRLF + 'Host: a' + CRLF;
    for I := 1 to 60 do
      Text := Text + 'X-' + IntToStr(I) + ': ' + StringOfChar('y', 100) + CRLF;
    Peer.Got := '';
    Peer.Send(Text);
    Check(WaitFor(Peer, ' echo/'), 'a big body');
    CheckHas('100000 ' + Big, Unchunk(Peer.Got), 'the text of a big body');
    { It is too long when it does not come in one piece. }
    Peer.Send('X: 1' + CRLF + CRLF);
    Check(WaitFor(Peer, 'small') or WaitFor(Peer, ' 414 '), 'a big head behind it');
  finally
    Peer.Free;
  end;
  try
    { A second request with a body in the big buffer. The address of the request has to stay. }
    Peer := TEnd.Connect(Server.Port);
    try
      Big := LongText(40000);
      Peer.Send(Request('POST /echo/1', 'Content-Length: 40000' + CRLF) + Big +
        Request('POST /echo/second', 'Content-Length: 40000' + CRLF) + Big);
      WaitFor(Peer, 'echo/second');
      Delete(Peer.Got, 1, Pos('HTTP/1.1 ', Peer.Got, 2) - 1);
      CheckSame('40000 ' + Big + ' echo/second', Unchunk(Peer.Got), 'the address after a big body');
    finally
      Peer.Free;
    end;
    { Chunks of every size, so that their lines are everywhere in the buffer }
    Peer := TEnd.Connect(Server.Port);
    try
      Big := LongText(300000);
      Text := Request('POST /echo/', 'Transfer-Encoding: chunked' + CRLF);
      I := 1;
      while I <= Length(Big) do
      begin
        Text := Text + IntToHex(Length(Copy(Big, I, 777)), 1) + CRLF + Copy(Big, I, 777) + CRLF;
        Inc(I, 777);
      end;
      Peer.Send(Text + '0' + CRLF + CRLF);
      Check(WaitFor(Peer, ' echo/'), 'many chunks');
      CheckHas('300000 ' + Big, Unchunk(Peer.Got), 'their text');
    finally
      Peer.Free;
    end;
    { Wrong ones }
    CheckHas(' 400 ', Server.Ask(Request('GET /small.txt', 'Accept : x' + CRLF)), 'a space before the colon');
    CheckHas(' 400 ', Server.Ask(Request('GET /small.txt', 'nothing' + CRLF)), 'no colon');
    CheckHas(' 400 ', Server.Ask(Request('GET /small.txt', ': nothing' + CRLF)), 'no name');
    CheckHas('HTTP/1.1 ', Server.Ask(Request('GET http://', 'Connection: close' + CRLF)),
      'an address without anything');
    CheckHas(' 404 ', Server.Ask(Request('GET http://a', 'Connection: close' + CRLF)),
      'an address without a path');
    CheckHas(' 501 ', Server.Ask(Request('POST /echo/', 'Transfer-Encoding: gzip' + CRLF) +
      StringOfChar('x', 9000)), 'an encoding that nobody knows');
    for Text in TStringArray.Create('10000000000000005' + CRLF + 'hello' + CRLF,
      'x' + CRLF + 'hello' + CRLF, '5' + CRLF + 'helloGET' + CRLF, '5x' + CRLF + 'hello' + CRLF,
      '5;' + StringOfChar('x', 40000)) do
    begin
      Big := Server.Ask(Request('POST /echo/', 'Transfer-Encoding: chunked' + CRLF) + Text + '0' + CRLF +
        CRLF);
      Check(Pos(' 200 ', Big) = 0, 'a wrong chunk: ' + Copy(Text, 1, 30));
    end;
  finally
    Server.Free;
    Done;
    DeleteFile(Dir + 'root' + PathDelim + 'small.txt');
  end;
end;

{ What a handler gives with Add }
procedure TestAdd;
var
  Server: TServer;

  procedure Expect(const Path, Text, What: string);
  var
    Answer: string;
  begin
    Answer := Server.Ask(Request('GET /' + Path, 'Connection: close' + CRLF));
    CheckSame(Text, Unchunk(Answer), What + ' in chunks');
    Answer := Server.Ask('GET /' + Path + ' HTTP/1.0' + CRLF + CRLF);
    CheckSame(Text, Body(Answer), What + ' for HTTP/1.0');
    CheckHas('HTTP/1.1 200 ', Copy(Answer, 1, 13), What + ' for HTTP/1.0 starts with the status');
  end;

var
  Size: Integer;
begin
  Fresh;
  Server := TServer.Create;
  try
    Expect('add/5', LongText(5), 'little');
    Expect('nothing/', '', 'nothing');
    for Size in TIntegerDynArray.Create(32740, 32750, 32760, 32768, 32800, 100000, 1000000) do
    begin
      Expect('add/' + IntToStr(Size), LongText(Size), IntToStr(Size));
      Expect('parts/' + IntToStr(Size), LongText(Size), IntToStr(Size) + ' in parts');
    end;
    for Size in TIntegerDynArray.Create(10, 40000, 500000) do
    begin
      Expect('memory/' + IntToStr(Size), 'before ' + LongText(Size) + ' after',
        'a memory stream of ' + IntToStr(Size));
      Expect('stream/' + IntToStr(Size), 'before ' + LongText(Size) + ' after',
        'a stream of ' + IntToStr(Size));
    end;
    CheckSame(LongText(100000), Body(Server.Ask(Request('GET /known/100000', 'Connection: close' + CRLF))),
      'with a known length');
  finally
    Server.Free;
    Done;
  end;
end;

procedure TestForms;
var
  Server: TServer;
  Forms: TFormHandler;
  Peer: TEnd;
  Text: string;
  I: Integer;
begin
  Fresh;
  Forms := TFormHandler.Create;
  Forms.OnHandleURI := NewForm;
  Server := TServer.Create;
  Server.Http.RegisterHandler(Forms);
  Peer := TEnd.Connect(Server.Port);
  try
    Peer.Send(Request('GET /form?a=1&b=22'));
    WaitFor(Peer, '[b=');
    CheckHas('[a=1 1][b=2 22]', Peer.Got, 'variables of the address');
    Peer.Got := '';
    Text := 'first=' + StringOfChar('x', 50000) + '&second=hello&third=';
    Peer.Send(Request('POST /form', 'Content-Type: application/x-www-form-urlencoded; charset=UTF-8' +
      CRLF + 'Content-Length: ' + IntToStr(Length(Text)) + CRLF));
    { In pieces }
    I := 1;
    while I <= Length(Text) do
    begin
      Peer.Send(Copy(Text, I, 9973));
      Inc(I, 9973);
      Settle(5);
    end;
    WaitFor(Peer, '[third');
    CheckHas('[first=50000 xxxxxxxxxxxxxxxxxxxx][second=5 hello][third=0 ]', Peer.Got, 'a form in pieces');
  finally
    Peer.Free;
    Server.Free;
    Forms.Free;
    Done;
  end;
end;

{ The client }

{ The client of the library asks once, and gets this as the answer }
procedure Answer(const Text, Log, Body, What: string; Method: TLHTTPMethod = hmGet;
  Close: Boolean = False; Failed: TLHTTPClientError = ceNone; Take: Integer = 0);
var
  Web: TEnd;
  Client: TClient;
  Last: string;
begin
  Web := TEnd.Listen;
  Client := TClient.Create(Web.Port);
  try
    Client.Take := Take;
    Client.Ask('/', Method);
    if not WaitFor(Web, CRLF + CRLF) then
    begin
      Check(False, What + ': no request');
      Exit;
    end;
    if Close then
      Web.SendAndClose(Text)
    else
      Web.Send(Text);
    Last := Trim(Log);
    Delete(Last, 1, LastDelimiter(' ', Last));
    WaitLog(Client, Last);
    { Nothing more comes }
    Loop.CallAction;
    Loop.CallAction;
    CheckEquals(Log, Client.Log, What);
    CheckSame(Body, Client.Got, What + ', the body');
    CheckEquals(0, Client.Http.PendingResponses, What + ', answers that are missing');
    Check(Client.Http.State = hcsIdle, What + ', idle');
    Check(Client.Failed = Failed, What + Format(', the error is %d', [Ord(Client.Failed)]));
  finally
    Client.Free;
    Web.Free;
  end;
end;

const
  Ok = 'HTTP/1.1 200 OK' + CRLF;
  Two = 'Content-Length: 2' + CRLF + CRLF + 'ok';

procedure TestStatus;
var
  Web: TEnd;
  Client: TClient;
  Code, I: Integer;
  Text: string;
begin
  Fresh;
  try
    for Code in TIntegerDynArray.Create(200, 201, 202, 206, 226, 300, 302, 303, 307, 308, 400, 404,
      418, 429, 500, 502, 503, 599, 999) do
      Answer(Format('HTTP/1.1 %d Some reason', [Code]) + CRLF + Two, Format('headers done%d ', [Code]), 'ok',
        'status ' + IntToStr(Code));
    Answer('HTTP/1.1 200' + CRLF + Two, 'headers done200 ', 'ok', 'no reason');
    Answer('HTTP/1.1 200 ' + CRLF + Two, 'headers done200 ', 'ok', 'an empty reason');
    for Text in TStringArray.Create('2x0 OK', '099 OK', '20', '2000 OK', '', '-20 OK') do
      Answer('HTTP/1.1 ' + Text + CRLF + Two, 'disconnect ', '', 'a wrong status: ' + Text, hmGet, False,
        ceMalformedStatusLine);
    { The ones of 1xx come before the answer. }
    Text := 'HTTP/1.1 100 Continue' + CRLF + CRLF + 'HTTP/1.1 103 Early Hints' + CRLF + 'Link: x' + CRLF +
      'Content-Length: 5' + CRLF + CRLF;
    Answer(Text + Ok + Two, 'headers done200 ', 'ok', 'answers of 1xx before');
    Answer('HTTP/1.1 101 Switching Protocols' + CRLF + CRLF, 'headers done101 ', '', 'another protocol');
    { The same in pieces of one byte }
    Web := TEnd.Listen;
    Client := TClient.Create(Web.Port);
    try
      Client.Ask('/');
      Check(WaitFor(Web, CRLF + CRLF), 'a request');
      Text := Text + 'HTTP/1.1 404 No' + CRLF + Two;
      for I := 1 to Length(Text) do
      begin
        Web.Send(Text[I]);
        Loop.CallAction;
      end;
      WaitLog(Client, 'done');
      CheckEquals('headers done404 ', Client.Log, 'an answer in pieces');
      CheckEquals('ok', Client.Got, 'its body');
    finally
      Client.Free;
      Web.Free;
    end;
    { What the enumeration says of a number that it does not have }
    for I := 0 to 5 do
    begin
      Web := TEnd.Listen;
      Client := TClient.Create(Web.Port);
      try
        Client.Ask('/');
        Check(WaitFor(Web, CRLF + CRLF), 'a request');
        Code := TIntegerDynArray.Create(201, 307, 308, 429, 503, 404)[I];
        Web.Send('HTTP/1.1 ' + IntToStr(Code) + ' X' + CRLF + Two);
        Check(WaitLog(Client, 'done'), 'an answer');
        Check(Client.Status = TLHTTPStatusArray.Create(hsOK, hsFound, hsMovedPermanently, hsBadRequest,
          hsInternalError, hsNotFound)[I], 'the class of ' + IntToStr(Code));
      finally
        Client.Free;
        Web.Free;
      end;
    end;
  finally
    Done;
  end;
end;

{ Where the body of an answer ends }
procedure TestBodies;
var
  Text: string;
  I: Integer;
begin
  Fresh;
  try
    Answer(Ok + 'Content-Length: 5000' + CRLF + CRLF, 'headers done200 ', '', 'HEAD', hmHead);
    Answer(Ok + 'Transfer-Encoding: chunked' + CRLF + CRLF, 'headers done200 ', '', 'HEAD in chunks', hmHead);
    Answer(Ok + CRLF, 'headers done200 ', '', 'HEAD without a length', hmHead);
    Answer('HTTP/1.1 204 No Content' + CRLF + 'Content-Length: 5' + CRLF + CRLF, 'headers done204 ', '', '204');
    Answer('HTTP/1.1 304 Not Modified' + CRLF + 'Content-Length: 1234' + CRLF + CRLF, 'headers done304 ', '',
      '304');
    Answer('HTTP/1.1 304 Not Modified' + CRLF + CRLF, 'headers done304 ', '', '304 without a length');
    Answer(Ok + 'Content-Length: 0' + CRLF + CRLF, 'headers done200 ', '', 'an empty body');
    Answer(Ok + 'Content-Length:2' + CRLF + CRLF + 'ok', 'headers done200 ', 'ok', 'no space after the colon');
    Answer(Ok + 'Transfer-Encoding: chunked' + CRLF + CRLF + '2;x' + CRLF + 'ok' + CRLF + '00' + CRLF + 'A: b' +
      CRLF + CRLF, 'headers done200 ', 'ok', 'chunks');
    { Until the connection ends }
    Answer(Ok + CRLF + 'all of this', 'headers done200 disconnect ', 'all of this', 'until the end', hmGet,
      True);
    Answer('HTTP/1.0 200 OK' + CRLF + CRLF + 'all', 'headers done200 disconnect ', 'all',
      'until the end with HTTP/1.0', hmGet, True);
    Answer(Ok + CRLF, 'headers done200 disconnect ', '', 'nothing until the end', hmGet, True);
    Text := LongText(300000);
    Answer(Ok + CRLF + Text, 'headers done200 disconnect ', Text, 'much until the end', hmGet, True);
    { The connection ends too early. }
    Answer(Ok + 'Content-Length: 10' + CRLF + CRLF + 'hello', 'headers error disconnect ', 'hello',
      'less than was said', hmGet, True, ceIncompleteResponse);
    Answer(Ok + 'Transfer-Encoding: chunked' + CRLF + CRLF + '5' + CRLF + 'hello' + CRLF,
      'headers error disconnect ', 'hello', 'no last chunk', hmGet, True, ceIncompleteResponse);
    Answer(Ok + 'Content-Len', 'error disconnect ', '', 'half a header', hmGet, True, ceIncompleteResponse);
    Answer('', 'error disconnect ', '', 'no answer', hmGet, True, ceIncompleteResponse);
    { A program that takes only a part each time }
    Text := LongText(50000);
    Answer(Ok + 'Content-Length: 50000' + CRLF + CRLF + Text, 'headers done200 ', Text, 'taken in parts',
      hmGet, False, ceNone, 777);
    Answer(Ok + 'Transfer-Encoding: chunked' + CRLF + CRLF + 'C350' + CRLF + Text + CRLF + '0' + CRLF + CRLF,
      'headers done200 ', Text, 'a chunk taken in parts', hmGet, False, ceNone, 777);
    Answer(Ok + CRLF + Text, 'headers done200 disconnect ', Text, 'taken in parts until the end', hmGet, True,
      ceNone, 777);
    { Headers of every size }
    for I := 1 to 3 do
    begin
      Text := 'X-Long: ' + StringOfChar('x', I * 1500) + CRLF;
      Answer(Ok + Text + Text + Text + Two, 'headers done200 ', 'ok', Format('a header of %d bytes',
        [3 * Length(Text)]));
    end;
    Text := 'X-Long: ' + StringOfChar('x', 20000) + CRLF;
    Answer(Ok + Text + 'Content-Length: 30000' + CRLF + CRLF + LongText(30000), 'headers done200 ',
      LongText(30000), 'a big body after a big header');
    Answer(Ok + Text + Text, 'disconnect ', '', 'a header without an end', hmGet, False, ceMalformedResponse);
    { Nonsense }
    Answer(Ok + 'Content-Length: 2' + CRLF + 'Content-Length: 3' + CRLF + CRLF + 'abc', 'headers disconnect ',
      '', 'two lengths', hmGet, False, ceMalformedResponse);
    Answer(Ok + 'Content-Length: 99999999999999999999' + CRLF + CRLF + 'abc', 'headers disconnect ', '',
      'an impossible length', hmGet, False, ceMalformedResponse);
    Answer(Ok + 'Transfer-Encoding: gzip' + CRLF + CRLF + 'abc', 'headers disconnect ', '',
      'an encoding that nobody knows', hmGet, False, ceUnsupportedEncoding);
    Answer(Ok + 'Transfer-Encoding: chunked' + CRLF + CRLF + 'FFFFFFFFFFFFFFFFFF' + CRLF + 'abc',
      'headers disconnect ', '', 'an impossible chunk', hmGet, False, ceMalformedResponse);
  finally
    Done;
  end;
end;

{ More than one request }
procedure TestPipeline;
var
  Web: TEnd;
  Client: TClient;
  Text: string;
  I: Integer;
begin
  Fresh;
  Web := TEnd.Listen;
  Client := TClient.Create(Web.Port);
  try
    Client.Ask('/first', hmHead);
    Check(WaitFor(Web, '/first'), 'the first request');
    Client.Ask('/second');
    Client.Ask('/third', hmHead);
    Client.Ask('/fourth');
    Check(WaitFor(Web, '/fourth'), 'four requests');
    CheckEquals(4, HowOften(' HTTP/1.1' + CRLF, Web.Got), 'each once');
    CheckEquals(4, Client.Http.PendingResponses, 'four answers are missing');
    Text := Ok + 'Content-Length: 100' + CRLF + CRLF + Ok + 'Content-Length: 3' + CRLF + CRLF + 'two' + Ok +
      'Content-Length: 100' + CRLF + CRLF + Ok + 'Content-Length: 4' + CRLF + CRLF + 'four';
    Web.Send(Text);
    Settle;
    CheckEquals('headers done200 headers done200 headers done200 headers done200 ', Client.Log, 'four answers');
    CheckEquals('twofour', Client.Got, 'their bodies');
    CheckEquals(0, Client.Http.PendingResponses, 'none is missing');
    { One more on the same connection, and it asks again when the answer is there }
    Client.Log := '';
    Client.Got := '';
    Web.Got := '';
    Client.Next := '/sixth';
    Client.Ask('/fifth');
    Check(WaitFor(Web, '/fifth'), 'the fifth request');
    Web.Send(Ok + Two);
    Check(WaitFor(Web, '/sixth'), 'the sixth request');
    Web.Send(Ok + Two);
    Settle;
    CheckEquals('headers done200 headers done200 ', Client.Log, 'the answers');
    CheckEquals(1, Web.Accepts, 'one connection');
    { The server closes after this one. The next request needs another connection. }
    Client.Log := '';
    Web.Got := '';
    Client.Next := '/eighth';
    Client.Ask('/seventh');
    Check(WaitFor(Web, '/seventh'), 'the seventh request');
    Web.Send(Ok + 'Connection: close' + CRLF + Two);
    Check(WaitFor(Web, '/eighth'), 'the eighth request');
    CheckEquals(2, Web.Accepts, 'another connection');
    Web.Send(Ok + Two);
    Check(WaitLog(Client, 'done200 headers done200'), 'its answer');
    CheckEquals(0, Client.Http.PendingResponses, 'none is missing again');
    { Nobody has asked for this one. }
    Client.Log := '';
    Web.Send(Ok + Two);
    WaitLog(Client, 'disconnect');
    CheckEquals('disconnect ', Client.Log, 'an answer to nothing');
    CheckEquals(0, Client.Http.PendingResponses, 'not less than none');
    { After the end }
    Client.Log := '';
    Web.Got := '';
    Client.Ask('/ninth');
    Check(WaitFor(Web, '/ninth'), 'the ninth request');
    Web.SendAndClose(Ok + Two);
    WaitLog(Client, 'disconnect');
    CheckEquals('headers done200 disconnect ', Client.Log, 'the server closes');
  finally
    Client.Free;
    Web.Free;
  end;
  { One of two is missing at the end. }
  Web := TEnd.Listen;
  Client := TClient.Create(Web.Port);
  try
    Client.Ask('/1');
    Check(WaitFor(Web, '/1'), 'one');
    Client.Ask('/2');
    Check(WaitFor(Web, '/2'), 'two');
    Web.Send(Ok + 'Connection: close' + CRLF + Two);
    WaitLog(Client, 'disconnect');
    CheckEquals('headers done200 disconnect ', Client.Log, 'one of two');
    Check(Client.Failed = ceIncompleteResponse, 'the other one is missing');
  finally
    Client.Free;
    Web.Free;
  end;
  { More than 2 GB }
  Web := TEnd.Listen;
  Client := TClient.Create(Web.Port);
  try
    Client.Ask('/');
    Check(WaitFor(Web, CRLF + CRLF), 'a request');
    Web.Send(Ok + 'Content-Length: 5368709120' + CRLF + CRLF + 'start');
    Settle;
    CheckEquals('headers ', Client.Log, 'the start of 5 GB');
    CheckEquals('start', Client.Got, 'its text');
  finally
    Client.Free;
    Web.Free;
  end;
  { The program ends the connection amid the answer. }
  Web := TEnd.Listen;
  Client := TClient.Create(Web.Port);
  try
    Client.Ask('/');
    Check(WaitFor(Web, CRLF + CRLF), 'a request');
    for I := 1 to 3 do
      Client.Http.Disconnect;
    Settle;
    CheckEquals('', Client.Log, 'the program has ended it');
    CheckEquals(0, Client.Http.PendingResponses, 'nothing is expected');
  finally
    Client.Free;
    Web.Free;
  end;
  Done;
end;

{ A body that the client sends }
type
  TUpload = class
    Text: string;
    At: Integer;
    procedure CanWrite(Socket: TLHTTPClientSocket; var Status: TWriteBlockStatus);
  end;

procedure TUpload.CanWrite(Socket: TLHTTPClientSocket; var Status: TWriteBlockStatus);
begin
  if At < Length(Text) then
    Inc(At, Socket.Send(Text[At + 1], Length(Text) - At));
  if At < Length(Text) then
    Status := wsPendingData;
end;

procedure TestUpload;
var
  Server: TServer;
  Client: TClient;
  Upload: TUpload;
  I: Integer;
begin
  Fresh;
  Server := TServer.Create;
  Client := TClient.Create(Server.Port);
  Upload := TUpload.Create;
  try
    Client.Http.OnCanWrite := Upload.CanWrite;
    for I := 1 to 2 do
    begin
      Upload.Text := LongText(I * 3000000);
      Upload.At := 0;
      Client.Log := '';
      Client.Got := '';
      Client.Http.ContentLength := Length(Upload.Text);
      Client.Ask('/echo/', hmPost);
      Check(WaitLog(Client, 'done200'), 'an upload');
      CheckSame(Format('%d %s echo/', [Length(Upload.Text), Upload.Text]), Client.Got, 'what the server got');
    end;
  finally
    Client.Free;
    Server.Free;
    Upload.Free;
    Done;
  end;
end;

{ One record of TLS is up to 16 KB. What is left of it in OpenSSL comes without another event. }
procedure TestTLS;
var
  Mine, Its: TLSSLSession;
  Server: TServer;
  Peer, Web: TEnd;
  Client: TClient;
  Big: string;
begin
  Fresh;
  Its := TLSSLSession.Create(nil);
  Its.KeyFile := KeyFile;
  Its.SSLActive := True;
  Mine := TLSSLSession.Create(nil);
  Mine.SSLActive := True;
  try
    Big := LongText(15000);
    Server := TServer.Create(Its);
    try
      Peer := TEnd.Connect(Server.Port, Mine);
      try
        Peer.Send(Request('POST /echo/', 'Content-Length: 15000' + CRLF) + Big);
        Check(WaitFor(Peer, ' echo/'), 'a request in one record');
        CheckSame('15000 ' + Big + ' echo/', Unchunk(Peer.Got), 'its body');
        { Several requests in one record, the first ones with a long answer }
        Peer.Got := '';
        Peer.Send(Request('GET /add/3000000') + Request('GET /add/300000', 'X: ' + Copy(Big, 1, 2500) + CRLF) +
          Request('GET /add/5', 'X: ' + Copy(Big, 1, 3000) + CRLF) + Request('POST /echo/',
          'Connection: close' + CRLF + 'Content-Length: 5000' + CRLF) + Copy(Big, 1, 5000));
        Check(WaitClosed(Peer), 'the last one closes');
        CheckEquals(4, HowOften('HTTP/1.1 200 OK', Peer.Got), 'answers to requests in one record');
        CheckHas(CRLF + '5000 1 2 3', Peer.Got, 'the last answer');
      finally
        Peer.Free;
      end;
    finally
      Server.Free;
    end;
    Web := TEnd.Listen(Its);
    Client := TClient.Create(Web.Port);
    try
      Client.Http.Session := Mine;
      Client.Ask('/');
      Check(WaitFor(Web, CRLF + CRLF), 'the client asks');
      Web.Send(Ok + 'Content-Length: 15000' + CRLF + CRLF + Big);
      Check(WaitLog(Client, 'done200'), 'an answer in one record');
      CheckSame(Big, Client.Got, 'the body');
      { Until the end }
      Client.Got := '';
      Client.Log := '';
      Client.Ask('/');
      Settle(20);
      Web.SendAndClose(Ok + CRLF + Big);
      Check(WaitLog(Client, 'disconnect'), 'an answer until the end');
      CheckEquals('headers done200 disconnect ', Client.Log, 'what it told');
      CheckSame(Big, Client.Got, 'the body of it');
    finally
      Client.Free;
      Web.Free;
    end;
  finally
    Mine.Free;
    Its.Free;
    Done;
  end;
end;

{ Programs that the server starts }

{$ifdef UNIX}
procedure SaveScript(const Name, Text: string);
begin
  SaveText(Dir + 'cgi' + PathDelim + Name, '#!/bin/sh' + #10 + Text + #10);
  fpChmod(Dir + 'cgi' + PathDelim + Name, &755);
end;

procedure DeleteScripts;
var
  Info: TSearchRec;
begin
  if FindFirst(Dir + 'cgi' + PathDelim + '*', faAnyFile and not faDirectory, Info) = 0 then
    repeat
      DeleteFile(Dir + 'cgi' + PathDelim + Info.Name);
    until FindNext(Info) <> 0;
  FindClose(Info);
end;

const
  Header = 'printf "Content-Type: text/plain\r\n\r\n"; ';
  { Waits until the file go is there, but not for ever }
  WaitGo = 'i=0; while [ ! -e go ] && [ $i -lt 100 ]; do sleep 0.02; i=$((i+1)); done; ';

procedure TestCGI;
var
  Server: TServer;
  Peer, Other: TEnd;
  Text, Big: string;
  I: Integer;
  Code: cint;
begin
  Fresh;
  EnableWriteln := False;
  Server := TServer.Create;
  Peer := nil;
  Other := nil;
  SaveText(Dir + 'root' + PathDelim + 'small.txt', 'small');
  try
    SaveScript('simple', 'printf "Content-Type: text/x\r\n\r\nhello $QUERY_STRING"');
    Text := Server.Ask(Request('GET /cgi/simple?a=b', 'Connection: close' + CRLF));
    CheckHas('HTTP/1.1 200 ', Text, 'a script');
    CheckHas('Content-Type: text/x' + CRLF, Text, 'its type');
    CheckEquals('hello a=b', Unchunk(Text), 'header and body in one piece');
    Text := Server.Ask('GET /cgi/simple?a=b HTTP/1.0' + CRLF + CRLF);
    CheckEquals('hello a=b', Body(Text), 'for HTTP/1.0');
    Text := Server.Ask(Request('HEAD /cgi/simple', 'Connection: close' + CRLF));
    CheckHas('HTTP/1.1 200 ', Text, 'HEAD');
    CheckEquals('', Body(Text), 'HEAD without a body');
    { The header of a script }
    SaveScript('head', 'printf "$QUERY_STRING\r\nX-Mine: 1\r\n\r\nbody"');
    Text := Server.Ask(Request('GET /cgi/head?Status:503%20Too%20Busy', 'Connection: close' + CRLF));
    { The address is not decoded here. }
    CheckHas('HTTP/1.1 500 ', Text, 'a status that is no number');
    SaveScript('head', 'printf "Status:503 Too Busy\r\nX-Mine: 1\r\n\r\nbody"');
    Text := Server.Ask(Request('GET /cgi/head', 'Connection: close' + CRLF));
    CheckHas('HTTP/1.1 503 Too Busy' + CRLF, Text, 'a status that the library does not know');
    CheckHas('X-Mine: 1' + CRLF, Text, 'another line');
    CheckEquals('body', Unchunk(Text), 'the body with it');
    SaveScript('head', 'printf "Location: /there\r\n\r\n"');
    Text := Server.Ask(Request('GET /cgi/head', 'Connection: close' + CRLF));
    CheckHas('HTTP/1.1 302 Found' + CRLF, Text, 'another address');
    CheckHas('Location: /there' + CRLF, Text, 'which one');
    SaveScript('head', 'printf "Status: 307 Later\r\nLocation: http://a/there\r\nContent-Length: 4\r\n\r\nbody"');
    Text := Server.Ask(Request('GET /cgi/head', 'Connection: close' + CRLF));
    CheckHas('HTTP/1.1 307 Later' + CRLF, Text, 'another address for now');
    CheckHas('Content-Length: 4' + CRLF, Text, 'the length of the script');
    CheckEquals('body', Body(Text), 'the body of this length');
    SaveScript('head', 'printf "Content-Length: 5000000000\r\n\r\nbody"');
    Text := Server.Ask(Request('GET /cgi/head', ''));
    CheckHas('Content-Length: 5000000000' + CRLF, Text, 'less than the script has said');
    { Wrong ones }
    CheckHas(' 404 ', Server.Ask(Request('GET /cgi/none', 'Connection: close' + CRLF)), 'no such script');
    SaveScript('wrong', 'exit 0');
    CheckHas(' 500 ', Server.Ask(Request('GET /cgi/wrong')), 'a script that says nothing');
    SaveScript('wrong', 'echo; echo hello');
    CheckHas(' 200 ', Server.Ask(Request('GET /cgi/wrong', 'Connection: close' + CRLF)), 'an empty header');
    SaveScript('wrong', 'echo hello; echo; echo hello');
    CheckHas(' 500 ', Server.Ask(Request('GET /cgi/wrong')), 'a script without a header');
    SaveScript('wrong', 'printf "X: "; head -c 50000 /dev/zero | tr "\\0" x; echo; echo');
    CheckHas(' 500 ', Server.Ask(Request('GET /cgi/wrong')), 'a header that is too long');
    SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
    CheckHas(' 500 ', Server.Ask(Request('GET /a.php')), 'a program that is not there');
    RenameFile(Dir + 'root' + PathDelim + 'a.php', Dir + 'root' + PathDelim + 'a.PHP');
    Server.Php.AppName := Dir + 'cgi' + PathDelim + 'php';
    SaveScript('php', Header + 'echo "file: $SCRIPT_FILENAME"');
    Text := Server.Ask(Request('GET /a.PHP', 'Connection: close' + CRLF));
    CheckHas('file: ' + Dir + 'root', Text, 'a script in capital letters is not shown');
    DeleteFile(Dir + 'root' + PathDelim + 'a.PHP');
    { A script that works for a while does not stop the others. }
    Peer := TEnd.Connect(Server.Port);
    Other := TEnd.Connect(Server.Port);
    SaveScript('slow', Header + 'echo start; ' + WaitGo + 'echo end');
    Peer.Send(Request('GET /cgi/slow'));
    Check(WaitFor(Peer, 'start'), 'the start of a slow script');
    CheckEquals(0, Pos('end', Peer.Got), 'it is not ready');
    Other.Send(Request('GET /small.txt'));
    Check(WaitFor(Other, 'small'), 'another visitor');
    CheckEquals(0, Pos('end', Peer.Got), 'it is still not ready');
    Check(Idle < 20, 'the server has nothing to do');
    { One that waits for the end of its input. The slow one does not hold it open. }
    SaveScript('cat', Header + 'cat');
    Other.Got := '';
    Other.Send(Request('POST /cgi/cat', 'Content-Length: 10' + CRLF) + '12345');
    Settle;
    Peer.Free;
    Peer := TEnd.Connect(Server.Port);
    Peer.Send(Request('GET /cgi/slow'));
    Check(WaitFor(Peer, 'start'), 'a slow script again');
    Other.Send('67890');
    Check(WaitFor(Other, '0' + CRLF + CRLF), 'the end of the input');
    CheckEquals('1234567890', Unchunk(Other.Got), 'what came in two parts');
    CheckEquals(0, Pos('end', Peer.Got), 'the slow one is not ready');
    SaveText(Dir + 'cgi' + PathDelim + 'go', '');
    Check(WaitFor(Peer, 'end'), 'the slow one ends');
    { Much in both directions at once }
    Big := LongText(1000000);
    Other.Got := '';
    Other.Send(Request('POST /cgi/cat', 'Content-Length: 1000000' + CRLF) + Big);
    Check(WaitFor(Other, CRLF + '0' + CRLF + CRLF), 'much input');
    CheckSame(Big, Unchunk(Other.Got), 'much input');
    { A script that complains a lot }
    SaveScript('complain', 'head -c 300000 /dev/zero | tr "\\0" e >&2; ' + Header + 'echo done');
    Other.Got := '';
    Other.Send(Request('GET /cgi/complain'));
    Check(WaitFor(Other, 'done'), 'much to stderr');
    WaitFor(Other, '0' + CRLF + CRLF);
    { One that does not read its input }
    for I := 1 to 2 do
    begin
      SaveScript('deaf', 'exec < /dev/null; ' + Header + 'echo done');
      Other.Got := '';
      Other.Send(Request('POST /cgi/deaf', 'Content-Length: 1000000' + CRLF) + Big);
      Check(WaitFor(Other, 'done'), 'a script that does not read');
      Check(WaitFor(Other, '0' + CRLF + CRLF), 'its end');
    end;
    Other.Got := '';
    Other.Send(Request('GET /small.txt'));
    Check(WaitFor(Other, 'small'), 'the connection goes on');
    { A visitor that does not read, and one that goes }
    SaveScript('much', Header + 'head -c 20000000 /dev/zero; printf X');
    Peer.Free;
    Peer := TEnd.Connect(Server.Port);
    Peer.Keep := 300;
    Peer.Send(Request('GET /cgi/much', 'Connection: close' + CRLF));
    Check(WaitFor(Peer, CRLF + CRLF), 'a script with much to say');
    Peer.Pause(True);
    Settle(200);
    Check(Idle < 20, 'nobody reads, and the server waits');
    Peer.Pause(False);
    Check(WaitClosed(Peer), 'all of it');
    Check(Peer.Count > 20000000, 'not less');
    FreeAndNil(Peer);
    for I := 1 to 5 do
    begin
      Peer := TEnd.Connect(Server.Port);
      Peer.Send(Request('GET /cgi/much', 'Connection: close' + CRLF));
      Check(WaitFor(Peer, CRLF + CRLF), 'once more');
      FreeAndNil(Peer);
      Settle(20);
    end;
    { Those that have ended are no longer in the list of the system. One may be there, until the
      next one starts. }
    Settle(100);
    Server.Ask(Request('GET /cgi/simple', 'Connection: close' + CRLF));
    Settle(100);
    I := 0;
    while fpWaitPid(-1, @Code, WNOHANG) > 0 do
      Inc(I);
    Check(I <= 2, Format('%d processes that nobody has asked', [I]));
  finally
    Peer.Free;
    Other.Free;
    Server.Free;
    Done;
    DeleteScripts;
    DeleteFile(Dir + 'root' + PathDelim + 'small.txt');
  end;
end;
{$endif}

{ The second parameter is the name of the only test to run. }
procedure Run(const Name: string; Test: TProcedure);
begin
  if (ParamStr(2) = '') or (ParamStr(2) = Name) then
    Testing.Run(Name, Test);
end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'arti-http-' + IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(Dir + 'root');
  ForceDirectories(Dir + 'cgi');
  KeyFile := ParamStr(1);
  Run('files that cannot be read', TestUnreadable);
  Run('lengths', TestLengths);
  Run('a file that changes', TestChangingFile);
  Run('requests', TestRequests);
  Run('add', TestAdd);
  Run('forms', TestForms);
  Run('status of an answer', TestStatus);
  Run('bodies of answers', TestBodies);
  Run('requests one after another', TestPipeline);
  Run('an upload', TestUpload);
  if (KeyFile <> '') and (KeyFile <> '-') then
    Run('TLS', TestTLS);
  {$ifdef UNIX}
  Run('scripts', TestCGI);
  {$endif}
  RemoveDir(Dir + 'root');
  RemoveDir(Dir + 'cgi');
  RemoveDir(Dir);
  WriteLn(Checks, ' checks, ', Failures, ' failed');
  if Failures > 0 then
    Halt(1);
end.
