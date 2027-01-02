{ Tests of the HTTP server and client, of CGI and of FastCGI. The other side is made of plain
  sockets here, so that it can say odd things. A file with a key and a certificate as the parameter
  adds the tests of TLS. }
program HttpTests;

{$mode delphi}{$H+}
{$APPTYPE CONSOLE}

uses
  {$ifdef UNIX} BaseUnix, {$endif} {$ifdef WINDOWS} Windows, {$endif}
  SysUtils, Classes, Math, Types, lCommon, Sockets, Testing, lEvents, lNet, lNetSSL, lHTTP, lHTTPUtil, lWebServer,
  lProcess, lFastCGI, FastCGI_Base, lStrBuffer, lSpawnFCGI;

const
  CRLF = #13#10;
  MaxWait = 5000;

type
  TLHTTPStatusArray = array of TLHTTPStatus;
  TTestTLS = procedure(Mine, Its: TLSession);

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
    Stops: Boolean;     // closes the connection when a part of the answer comes
    Quits: Boolean;     // the same when an answer is done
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
  public
    procedure Answer;
  end;

  TForm = class(TFormOutput)
  protected
    function FillBuffer: TWriteBlockStatus; override;
  end;

var
  Later: TPage;       // has not answered yet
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
  if Stops then Socket.Disconnect;
end;

procedure TClient.Done(Socket: TLHTTPClientSocket);
var
  URI: string;
begin
  Log := Log + 'done' + IntToStr(Socket.ResponseStatusCode) + ' ';
  Status := Socket.ResponseStatus;
  if Quits then Http.Disconnect;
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
  if Socket <> nil then
    Failed := TLHTTPClientSocket(Socket).Error;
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
  Seen: Integer;      // in this much of Got it is not
begin
  Start := GetTickCount64;
  Seen := 0;
  repeat
    Result := Pos(Text, Peer.Got, Seen + 1) > 0;
    Seen := Max(0, Length(Peer.Got) - Length(Text));
    if Result or (Peer.Closes > 0) and not Peer.Ready then Exit;
    Loop.CallAction;
  until GetTickCount64 - Start > Time;
end;

{ Until the end has a connection that it can use, and the one with this number if it is a server }
function WaitReady(Peer: TEnd; Number: Integer = 0; Time: Integer = MaxWait): Boolean;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Result := Peer.Ready and (Peer.Accepts >= Number);
    if Result then Exit;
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
function Unchunk(const Text: string): string;
var
  Size, At, Start: Integer;
begin
  Result := '';
  Start := Pos(CRLF + CRLF, Text) + 4;
  repeat
    At := Pos(CRLF, Text, Start);
    if At = 0 then Exit('no size after ' + IntToStr(Length(Result)) + ' bytes');
    if not TryStrToInt('$' + Copy(Text, Start, At - Start), Size) then
      Exit('a wrong size after ' + IntToStr(Length(Result)) + ' bytes');
    if Copy(Text, At + 2 + Size, 2) <> CRLF then
      Exit('a wrong end after ' + IntToStr(Length(Result)) + ' bytes');
    Result := Result + Copy(Text, At + 2, Size);
    Start := At + 2 + Size + 2;
  until Size = 0;
end;

{ A text in which each part is different }
function LongText(Size: Integer): string;
var
  I, At, Count: Integer;
  Part: ShortString;
begin
  SetLength(Result, Size);
  At := 0;
  I := 0;
  while At < Size do
  begin
    Inc(I);
    Str(I, Part);
    Part := Part + ' ';
    Count := Min(Length(Part), Size - At);
    Move(Part[1], Result[At + 1], Count);
    Inc(At, Count);
  end;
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
    Closes: Integer;
    Act: string;          // what OnAccess does once: soft for Disconnect(False), server for freeing the
                          // server, all for freeing what belongs to it as well
    Cgi: TCGIHandler;
    Php: TPHPCGIHandler;
    constructor Create(Session: TLSession = nil);
    destructor Destroy; override;
    procedure Error(const Text: string; Socket: TLSocket);
    procedure Disconnected(Socket: TLSocket);
    procedure Access(Text: string);
    procedure FreeHandlers; virtual;
    function Ask(const Text: string; const Until_: string = ''): string;
  end;

constructor TServer.Create(Session: TLSession);
begin
  Http := TLHTTPServer.Create(nil);
  Http.Eventer := Loop;
  if Session <> nil then
    Http.Session := Session;
  Http.OnError := Error;
  Http.OnDisconnect := Disconnected;
  Http.OnAccess := Access;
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
  FreeHandlers;
  inherited Destroy;
end;

procedure TServer.FreeHandlers;
begin
  FreeAndNil(Files);
  FreeAndNil(Php);
  FreeAndNil(Cgi);
  FreeAndNil(Handler);
end;

procedure TServer.Error(const Text: string; Socket: TLSocket);
begin
  Errors := Errors + Text + '; ';
end;

procedure TServer.Disconnected(Socket: TLSocket);
begin
  Inc(Closes);
end;

procedure TServer.Access(Text: string);
var
  What: string;
begin
  What := Act;
  Act := '';
  if What = 'soft' then
    Http.Disconnect(False)
  else if What <> '' then
  begin
    FreeAndNil(Http);
    if What = 'all' then
      FreeHandlers;
  end;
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
  if What = 'later' then
    Later := Self
  else
    Answer;
end;

procedure TPage.Answer;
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

{$ifdef UNIX}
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
{$endif}

{ What is in one request after another on the same connection }
procedure TestRequests;
const
  { Windows throws an answer away when the connection is closed before all of the input was read. }
  Lines = {$ifdef WINDOWS} 30 {$else} 60 {$endif};
  More = {$ifdef WINDOWS} 10 {$else} 9000 {$endif};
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
    for Text in TStringArray.Create('DELETE', 'PUT', 'PATCH', 'OPTIONS', 'POST') do
      Ask(Request(Text + ' /echo/', 'Content-Length: 5' + CRLF) + 'hello', '5 hello echo/', 'the method ' + Text);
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
    for I := 1 to Lines do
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
      StringOfChar('x', More)), 'an encoding that nobody knows');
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
  Start: QWord;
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
    { Each part of a long variable made a copy of all of it: 30 MB took 4 seconds and more }
    Peer.Got := '';
    Text := 'a=b&long=' + StringOfChar('y', 30000000);
    Start := GetTickCount64;
    Peer.Send(Request('POST /form', 'Content-Type: application/x-www-form-urlencoded' + CRLF +
      'Content-Length: ' + IntToStr(Length(Text)) + CRLF) + Text);
    WaitFor(Peer, '[long', 20000);
    CheckHas('[a=1 b][long=30000000 yyyyyyyyyyyyyyyyyyyy]', Peer.Got, 'a form with a long variable');
    Check(GetTickCount64 - Start < 2000, Format('a variable of 30 MB in %d ms', [GetTickCount64 - Start]));
  finally
    Peer.Free;
    Server.Free;
    Forms.Free;
    Done;
  end;
end;

{ The folder of the scripts is in the one of the files. There are many ways to write the address of a script, and none
  of them shows its source. }
procedure TestScriptSource;
const
  Close = 'Connection: close' + CRLF;
  Source = 'PASSWORD';
var
  Server: TServer;
  Root, Folder: string;
  {$ifdef WINDOWS}
  Short: array[0..MAX_PATH] of Char;
  {$endif}

  function Get(const Path: string; const Method: string = 'GET'): string;
  begin
    Result := Server.Ask(Request(Method + ' ' + Path, Close));
    CheckHas('HTTP/1.1 ', Result, Path + ' has an answer');
  end;

  { How it is run does not matter. Windows cannot. }
  procedure Hidden(const Path: string);
  begin
    CheckEquals(0, Pos(Source, Get(Path)), Path + ' does not show the source');
    { HEAD would tell the length of it. }
    CheckEquals(0, Pos(Format('Content-Length: %d' + CRLF, [Length(Source)]), Get(Path, 'HEAD')), 'HEAD ' + Path);
  end;

  procedure Shown(const Path, Text: string);
  begin
    CheckEquals(Text, Body(Get(Path)), Path);
  end;

  procedure Scripts(const Prefix, CgiRoot: string);
  begin
    Server.Cgi.FScriptPathPrefix := Prefix;
    Server.Cgi.FCGIRoot := CgiRoot;
  end;

begin
  Root := Dir + 'root' + PathDelim;
  Folder := Root + 'sub' + PathDelim + 'scripts-here' + PathDelim;
  SaveText(Folder + 'run', Source);
  SaveText(Folder + 'page.php', Source);
  SaveText(Folder + 'more' + PathDelim + 'index.html', Source);
  SaveText(Root + 'run-one', Source);
  SaveText(Root + 'sub' + PathDelim + 'page.php', Source);
  SaveText(Root + 'sub' + PathDelim + 'run', 'a file');
  SaveText(Root + 'sub' + PathDelim + 'scripts-her', 'another file');
  SaveText(Root + '.well-known' + PathDelim + 'x', 'well known');
  SaveText(Root + '..two' + PathDelim + '.hidden', 'dots');
  {$ifdef UNIX}
  fpSymlink(PChar(ExcludeTrailingPathDelimiter(Folder)), PChar(Root + 'link'));
  {$endif}
  Fresh;
  Server := TServer.Create;
  try
    { It would answer everything else. }
    Server.Handler.Methods := [];
    Server.Files.DirIndexList.Add('index.html');
    Shown('/sub/run', 'a file');
    { The one that is asked last would give out files that nobody else takes. }
    Scripts('sub/scripts-here/', Folder);
    Hidden('/sub/scripts-here/run');
    Hidden('//sub/scripts-here//run');
    Hidden('/./sub/scripts-here/run');
    Hidden('/%2e/sub/scripts-here/run');
    Hidden('/sub/./scripts-here/./run');
    Hidden('/sub//scripts-here/run');
    Hidden('/%2Fsub/scripts-here/run');
    Hidden('/%2F./%5C.%5Csub/scripts-here/run');
    Hidden('/sub\scripts-here\run');
    Hidden('/sub%5Cscripts-here%5Crun');
    Hidden('/sub%5Cscripts-here/run/and/more');
    Hidden('/SUB/Scripts-Here/RUN');
    Hidden('/sub/scripts-here%2E/run');
    Hidden('/sub/scripts-here%20/run');
    Hidden('/sub%5Cscripts-here/run%2E');
    Hidden('/sub%5Cscripts-here/run%20');
    Hidden('/sub%5Cscripts-here/run/.');
    Hidden('/sub%5Cscripts-here/run::$DATA');
    Hidden('/sub/scripts-here::$INDEX_ALLOCATION/run');
    Hidden('/sub%5Cscripts-here/more/');
    Hidden('/SUB/scripts-here/more/');
    Hidden('/link/run');
    Hidden('/link/more/');
    {$ifdef WINDOWS}
    if (GetShortPathName(PChar(Folder), @Short[0], MAX_PATH) > 0) and
      not SameText(ExcludeTrailingPathDelimiter(Short), ExcludeTrailingPathDelimiter(Folder)) then
      Hidden('/sub/' + ExtractFileName(ExcludeTrailingPathDelimiter(Short)) + '/run')
    else
      WriteLn('there are no short names here');
    {$endif}
    { A page of PHP is a script as well. }
    Hidden('/sub%5Cscripts-here/page.php');
    Hidden('/sub/page.php');
    Hidden('/sub/page.php/');
    Hidden('/sub/page.php/.');
    Hidden('/sub/page.php/./more');
    Hidden('/sub/page.php%5C.');
    Hidden('/sub/page.php/%20');
    Hidden('/sub/page.PHP');
    Hidden('/sub/page.php%2E');
    Hidden('/sub/page.php%20');
    Hidden('/sub/page.php%20.');
    Hidden('/sub/page.php::$DATA');
    Hidden('/sub/page.ph%3F');
    Hidden('/sub/page.ph*');
    Hidden('/sub/page.php%00.txt');
    { Files go on. }
    Shown('/sub/run', 'a file');
    Shown('/sub/scripts-her', 'another file');
    Shown('/sub%5Crun', 'a file');
    Shown('/.well-known/x', 'well known');
    Shown('/..two/.hidden', 'dots');
    {$ifdef UNIX}
    Shown('/./sub/run', 'a file');
    {$endif}
    { Without the last slash, which a handler does not need }
    Scripts('sub/scripts-here', ExcludeTrailingPathDelimiter(Folder));
    Hidden('/sub/scripts-here/run');
    Hidden('/./sub/scripts-here/run');
    Hidden('/SUB/scripts-here/run');
    Hidden('/link/run');
    Shown('/sub/scripts-her', 'another file');
    { One script }
    Scripts('run-one', Root + 'run-one');
    Hidden('/run-one');
    Hidden('/./run-one');
    Hidden('/%2Frun-one');
    Hidden('/RUN-ONE');
    Shown('/sub/run', 'a file');
    { The beginning of a name }
    Scripts('run-', Root + 'run-');
    Hidden('/run-one');
    Hidden('/.//run-one');
    Hidden('/%2Frun-one');
    Hidden('/RUN-one');
    Shown('/sub/run', 'a file');
    { The scripts are somewhere else, and the folder has files. Who is asked first has it. }
    Scripts('sub/', Dir + 'cgi' + PathDelim);
    CheckHas(' 404 ', Get('/sub/run'), 'the scripts first');
    Server.Cgi.Methods := [hmPost];
    Shown('/sub/run', 'a file');
    CheckHas(' 403 ', Get('/sub/../run-one'), 'the folder above');
  finally
    Server.Free;
    Done;
    {$ifdef UNIX}
    fpUnlink(PChar(Root + 'link'));
    {$endif}
    DeleteFile(Folder + 'run');
    DeleteFile(Folder + 'page.php');
    DeleteFile(Folder + 'more' + PathDelim + 'index.html');
    RemoveDir(Folder + 'more');
    RemoveDir(Folder);
    DeleteFile(Root + 'run-one');
    DeleteFile(Root + 'sub' + PathDelim + 'page.php');
    DeleteFile(Root + 'sub' + PathDelim + 'run');
    DeleteFile(Root + 'sub' + PathDelim + 'scripts-her');
    RemoveDir(Root + 'sub');
    DeleteFile(Root + '.well-known' + PathDelim + 'x');
    RemoveDir(Root + '.well-known');
    DeleteFile(Root + '..two' + PathDelim + '.hidden');
    RemoveDir(Root + '..two');
  end;
end;

{ The server closes the connection after its answer while the visitor still sends. He gets all of it, also when he
  reads slowly. A system that closes a socket with unread input tells the other side to forget what is on its way. }
procedure EarlyAnswer(Mine, Its: TLSession);
const
  Size = 3000000;
var
  Server: TServer;
  Peer: TEnd;
  Input, Text: string;
  Count: Integer;
  Start: QWord;
  Kind: string;
begin
  Input := LongText(Size);
  SaveText(Dir + 'root' + PathDelim + 'big.txt', Input);
  Fresh;
  Server := TServer.Create(Its);
  Peer := nil;
  try
    Count := Server.Http.Count;
    for Kind in TStringDynArray.Create('/big.txt HTTP/1.1', '/big.txt HTTP/1.0', '/..\a HTTP/1.1') do
    begin
      FreeAndNil(Peer);
      Peer := TEnd.Connect(Server.Port, Mine);
      Check(WaitReady(Peer), Kind + ': the connection');
      Peer.Send('GET ' + Kind + CRLF + 'Host: a' + CRLF + 'Connection: close' + CRLF +
        'Content-Length: 30000000' + CRLF + CRLF + Input);
      { He has more to send as long as the connection is there, and reads a bit now and then. }
      Start := GetTickCount64;
      while (Peer.Closes = 0) and (GetTickCount64 - Start < MaxWait) do
      begin
        Peer.Pause(True);
        Settle(0);
        Settle(0);
        if Peer.Closes > 0 then Break;
        Peer.Pause(False);
        Settle(0);
      end;
      Text := Peer.Got;
      Check(Peer.Closes > 0, Kind + ': the server closes');
      if Kind[2] = 'b' then
        CheckSame(Input, Body(Text), Kind + ': the page')
      else
        CheckHas('</html>', Text, Kind + ': an error');
      CheckEquals('', Peer.Errors, Kind + ': errors of the visitor');
      Start := GetTickCount64;
      while (Server.Http.Count > Count) and (GetTickCount64 - Start < MaxWait) do
        Loop.CallAction;
      CheckEquals(Count, Server.Http.Count, Kind + ': connections');
    end;
    CheckEquals('', Server.Errors, 'errors of the server');
  finally
    Peer.Free;
    Server.Free;
    Done;
    DeleteFile(Dir + 'root' + PathDelim + 'big.txt');
  end;
end;

procedure TestEarlyAnswer;
begin
  EarlyAnswer(nil, nil);
end;

{ With a session for the visitors and one for the server }
procedure WithTLS(Test: TTestTLS);
var
  Mine, Its: TLSSLSession;
begin
  Its := TLSSLSession.Create(nil);
  Mine := TLSSLSession.Create(nil);
  try
    Its.KeyFile := KeyFile;
    Its.SSLActive := True;
    Mine.SSLActive := True;
    Test(Mine, Its);
  finally
    Mine.Free;
    Its.Free;
  end;
end;

procedure TestEarlyAnswerTLS;
begin
  WithTLS(EarlyAnswer);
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
      Answer('HTTP/1.1 ' + Text + CRLF + Two, 'error disconnect ', '', 'a wrong status: ' + Text, hmGet, False,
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
    Answer(Ok + Text + Text, 'error disconnect ', '', 'a header without an end', hmGet, False, ceMalformedResponse);
    { Nonsense }
    Answer(Ok + 'Content-Length: 2' + CRLF + 'Content-Length: 3' + CRLF + CRLF + 'abc', 'headers error disconnect ',
      '', 'two lengths', hmGet, False, ceMalformedResponse);
    Answer(Ok + 'Content-Length: 99999999999999999999' + CRLF + CRLF + 'abc', 'headers error disconnect ', '',
      'an impossible length', hmGet, False, ceMalformedResponse);
    Answer(Ok + 'Transfer-Encoding: gzip' + CRLF + CRLF + 'abc', 'headers error disconnect ', '',
      'an encoding that nobody knows', hmGet, False, ceUnsupportedEncoding);
    Answer(Ok + 'Transfer-Encoding: chunked' + CRLF + CRLF + 'FFFFFFFFFFFFFFFFFF' + CRLF + 'abc',
      'headers error disconnect ', '', 'an impossible chunk', hmGet, False, ceMalformedResponse);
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
    Check(WaitReady(Web, 2), 'a second connection');
    Check(WaitFor(Web, '/eighth'), 'the eighth request');
    CheckEquals(2, Web.Accepts, 'another connection');
    Web.Send(Ok + Two);
    Check(WaitLog(Client, 'done200 headers done200'), 'its answer');
    CheckEquals(0, Client.Http.PendingResponses, 'none is missing again');
    { Nobody has asked for this one. }
    Client.Log := '';
    Web.Send(Ok + Two);
    WaitLog(Client, 'disconnect');
    CheckEquals('error disconnect ', Client.Log, 'an answer to nothing');
    CheckEquals(0, Client.Http.PendingResponses, 'not less than none');
    { After the end }
    Client.Log := '';
    Web.Got := '';
    Client.Ask('/ninth');
    Check(WaitReady(Web, 3), 'a third connection');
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
    CheckEquals('headers done200 error disconnect ', Client.Log, 'one of two');
    Check(Client.Failed = ceIncompleteResponse, 'the other one is missing');
  finally
    Client.Free;
    Web.Free;
  end;
  { The same when OnDoneInput asks for another one, which opens a new connection. At first the server says that it
    closes, and then it only closes. }
  for I := 1 to 2 do
  begin
    Web := TEnd.Listen;
    Client := TClient.Create(Web.Port);
    try
      Client.Ask('/1');
      Check(WaitFor(Web, '/1'), 'one');
      Client.Ask('/2');
      Check(WaitFor(Web, '/2'), 'two');
      Client.Next := '/3';
      if I = 1 then
        Web.Send(Ok + 'Connection: close' + CRLF + Two)
      else
        Web.SendAndClose(Ok + CRLF + 'up to the end');
      Check(WaitReady(Web, 2), 'a second connection');
      Check(WaitFor(Web, '/3'), 'three');
      CheckEquals('headers done200 error ', Client.Log, 'the one in between is lost');
      Check(Client.Failed = ceIncompleteResponse, 'why');
      CheckEquals(1, Client.Http.PendingResponses, 'the new one is missing');
      Web.Send(Ok + Two);
      Check(WaitLog(Client, 'error headers done200'), 'the answer to the new one');
      CheckEquals(0, Client.Http.PendingResponses, 'none is missing at the end');
    finally
      Client.Free;
      Web.Free;
    end;
  end;
  { It is no error when the program does not want the others anymore. }
  Web := TEnd.Listen;
  Client := TClient.Create(Web.Port);
  try
    Client.Ask('/1');
    Check(WaitFor(Web, '/1'), 'one');
    Client.Ask('/2');
    Check(WaitFor(Web, '/2'), 'two');
    Client.Quits := True;
    Web.Send(Ok + 'Connection: close' + CRLF + Two);
    Check(WaitLog(Client, 'done200'), 'the first answer');
    Settle;
    CheckEquals('headers done200 ', Client.Log, 'the program has ended it in OnDoneInput');
    { It ends the connection, but waits for the other side. }
    Client.Quits := False;
    Client.Log := '';
    Web.Got := '';
    Web.Closes := 0;
    Client.Ask('/4');
    Check(WaitReady(Web, 2), 'a second connection');
    Check(WaitFor(Web, '/4'), 'a request on a new connection');
    Client.Http.Disconnect(False);
    Web.Send(Ok + Two + Ok + Two);
    Check(WaitClosed(Web), 'the server notices it');
    Settle;
    CheckEquals('disconnect ', Client.Log, 'the program has ended it with Disconnect(False)');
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
    { The same in an event, which is no error }
    Web.Got := '';
    Web.Closes := 0;
    Client.Stops := True;
    Client.Ask('/1');
    Check(WaitReady(Web, 2), 'a second connection');
    Check(WaitFor(Web, '/1'), 'a request on a new connection');
    Client.Ask('/2');
    Check(WaitFor(Web, '/2'), 'the next request');
    Web.Send(Ok + 'Connection: close' + CRLF + Two);
    WaitLog(Client, 'disconnect');
    CheckEquals('headers disconnect ', Client.Log, 'the program has ended it in OnInput');
    Check(Client.Failed = ceIncompleteResponse, 'the answers are missing');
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
  Peer, Other, Silent: TEnd;
  Text, Big: string;
  I, Count: Integer;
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
    { A visitor who goes while a script says nothing is noticed. What one who stays sends for his next
      requests is not lost. }
    SaveScript('silent', WaitGo + Header + 'echo at last');
    Count := Server.Http.Count;
    Silent := TEnd.Connect(Server.Port);
    try
      Silent.Send(Request('GET /cgi/silent'));
      Settle(30);
      CheckEquals(Count + 1, Server.Http.Count, 'another connection');
    finally
      Silent.Free;
    end;
    Settle(30);
    CheckEquals(Count, Server.Http.Count, 'connections after the visitor has gone');
    Big := 'X: ' + StringOfChar('x', 1000) + CRLF;
    for I := 1 to 10 do
    begin
      Peer.Send(Request('GET /small.txt', Big));
      Settle(3);
    end;
    CheckEquals(0, Pos('small', Peer.Got), 'their answers wait');
    Check(Idle < 20, 'the server has nothing to do again');
    SaveText(Dir + 'cgi' + PathDelim + 'go', '');
    Check(WaitFor(Peer, 'end'), 'the slow one ends');
    I := 0;
    while (HowOften('small', Peer.Got) < 10) and (I < 500) do
    begin
      Settle(2);
      Inc(I);
    end;
    CheckEquals(10, HowOften('small', Peer.Got), 'answers after the slow one');
    { Much in both directions at once }
    Big := LongText(1000000);
    Other.Got := '';
    Other.Send(Request('POST /cgi/cat', 'Content-Length: 1000000' + CRLF) + Big);
    Check(WaitFor(Other, CRLF + '0' + CRLF + CRLF), 'much input');
    CheckSame(Big, Unchunk(Other.Got), 'much input');
    { A script has no descriptors of the server. So its page ends when it ends, although a process of it
      goes on in the background. }
    SaveScript('open', Header + 'for i in 3 4 5 6 7 8 9; do if (: <&$i) 2>/dev/null; then printf "$i "; fi; ' +
      'if (: >&$i) 2>/dev/null; then printf "$i "; fi; done; echo is open');
    CheckEquals('is open' + #10, Unchunk(Server.Ask(Request('GET /cgi/open', 'Connection: close' + CRLF))),
      'what the script has of the server');
    DeleteFile(Dir + 'cgi' + PathDelim + 'go');
    SaveScript('back', Header + 'echo page; (' + WaitGo + ': > ended) < /dev/null > /dev/null 2>&1 &');
    Text := Server.Ask(Request('GET /cgi/back', 'Connection: close' + CRLF));
    CheckEquals('page' + #10, Unchunk(Text), 'a script with a process in the background');
    Check(not FileExists(Dir + 'cgi' + PathDelim + 'ended'), 'the page ends before this process does');
    SaveText(Dir + 'cgi' + PathDelim + 'go', '');
    I := 0;
    while not FileExists(Dir + 'cgi' + PathDelim + 'ended') and (I < 500) do
    begin
      Settle(5);
      Inc(I);
    end;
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
    { The server closes a connection when the script has ended, and not in an event of the connection.
      lNet has forgotten to free these until the unit lNet was repaired, as lCommon shows here. }
    {$if declared(SetCloseOnExec)}
    FreeAndNil(Other);
    Settle;
    CheckEquals(1, Server.Http.Count, 'connections are left, with the one that listens');
    {$endif}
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

{ Dates in the language of the computer, answers that a browser does not wait for, and what is left in
  the memory }
procedure TestRest;
const
  Close = 'Connection: close' + CRLF;
  Koreans: array[1..12] of string = ('1월', '2월', '3월', '4월', '5월', '6월', '7월', '8월', '9월', '10월',
    '11월', '12월');
var
  Server: TServer;
  Peer: TEnd;
  Client: TClient;
  Saved: TFormatSettings;
  Text, Name, Date: string;
  I, Round: Integer;
  Start: QWord;
  Used: PtrUInt;
begin
  Fresh;
  Saved := DefaultFormatSettings;
  Name := Dir + 'root' + PathDelim + 'small.txt';
  SaveText(Name, 'small');
  FileSetDate(Name, DateTimeToFileDate(EncodeDate(2020, 5, 17) + EncodeTime(12, 30, 40, 0)));
  Server := TServer.Create;
  Peer := nil;
  try
    for I := 1 to 12 do
      DefaultFormatSettings.ShortMonthNames[I] := Koreans[I];
    for I := 1 to 7 do
      DefaultFormatSettings.ShortDayNames[I] := '일';
    DefaultFormatSettings.TimeSeparator := '.';
    DefaultFormatSettings.DateSeparator := '-';
    Text := Server.Ask(Request('GET /small.txt', Close));
    Date := Copy(Text, Pos('Last-Modified: ', Text) + 15, 29);
    { The time depends on the time zone of the computer. }
    CheckEquals('Sun, 17 May 2020 ', Copy(Date, 1, 17), 'a date of a file');
    CheckEquals(':30:40 GMT', Copy(Date, 20, 10), 'its time');
    Text := Server.Ask(Request('GET /small.txt', 'If-Modified-Since: ' + Date + CRLF + Close));
    CheckHas(' 304 ', Text, 'the browser has the file already');
    Text := Server.Ask(Request('GET /small.txt', 'If-Modified-Since: Sat, 16 May 2020 12:00:00 GMT' + CRLF + Close));
    CheckHas(' 200 ', Text, 'the browser has an older one');
    Text := Server.Ask(Request('GET /small.txt', 'If-Modified-Since: Mon, 99 Xyz 2020 99:00:00 GMT' + CRLF + Close));
    CheckHas('HTTP/1.1 ', Text, 'nonsense has an answer as well');
    DefaultFormatSettings := Saved;
    { HEAD }
    Text := Server.Ask(Request('HEAD /small.txt', Close));
    CheckHas('Content-Length: 5' + CRLF, Text, 'the length that GET would have');
    CheckEquals('', Body(Text), 'without the file');
    Text := Server.Ask(Request('HEAD /add/5', Close));
    CheckHas(' 200 ', Text, 'HEAD of a page');
    CheckEquals(0, Pos('Content-Length', Text), 'nobody knows its length');
    { An answer comes in two parts. The second one does not wait until the first one is confirmed. }
    Peer := TEnd.Connect(Server.Port);
    Start := GetTickCount64;
    I := 0;
    repeat
      Inc(I);
      Peer.Got := '';
      Peer.Send(Request('GET /small.txt', 'Connection: keep-alive' + CRLF));
    until not WaitFor(Peer, 'small') or (I = 50);
    CheckEquals(50, I, 'many requests');
    Check(GetTickCount64 - Start < 1300, Format('50 requests in %d ms', [GetTickCount64 - Start]));
    { Browsers that go without a word }
    for I := 1 to 5 do
    begin
      Peer.Free;
      Peer := TEnd.Connect(Server.Port);
      Peer.Send(Request('GET /add/5000000') + Request('GET /small.txt'));
      Check(WaitFor(Peer, CRLF + CRLF), 'the start of much');
    end;
    FreeAndNil(Peer);
    Settle(30);
    CheckHas(CRLF + CRLF + 'small', Server.Ask(Request('GET /small.txt', Close)), 'the server goes on');
    { The same again and again does not need more and more memory. }
    Used := 0;
    for Round := 1 to 2 do
    begin
      Settle(20);
      if Round = 2 then
        Used := GetFPCHeapStatus.CurrHeapUsed;
      for I := 1 to 100 do
      begin
        Client := TClient.Create(Server.Port);
        Client.Ask('/small.txt');
        if not WaitLog(Client, 'done200') then
          Check(False, 'one of many clients');
        Client.Free;
      end;
      Settle(20);
    end;
    { The unit heaptrc may keep what is free. }
    if GetEnvironmentVariable('HEAPTRC') = '' then
      Check(GetFPCHeapStatus.CurrHeapUsed < Used + 3000, Format('100 clients leave %d bytes',
        [PtrInt(GetFPCHeapStatus.CurrHeapUsed - Used)]));
  finally
    DefaultFormatSettings := Saved;
    Peer.Free;
    Server.Free;
    Done;
    DeleteFile(Name);
  end;
end;

{ A program behind FastCGI }

const
  FcgiText = 'Content-Type: text/plain' + CRLF + CRLF;

type
  TAppRequest = record
    Socket: TLSocket;
    Id: Integer;
    Params, Input: string;
    ParamsDone, InputDone, Aborted: Boolean;
  end;

  TAppEnd = class
    Socket: TLSocket;
    Got: string;
    Rest: TStringList;    // records
    At: Integer;          // so much of the first one was sent
    constructor Create;
    destructor Destroy; override;
  end;

  TApp = class
  private
    Ends: TList;
    function EndOf(Socket: TLSocket): TAppEnd;
    procedure Accepted(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure CanSend(Socket: TLSocket);
    procedure Disconnected(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure GotRecord(Peer: TAppEnd; Kind, Id: Integer; const Text: string);
    procedure Ready(N: Integer);
  public
    Tcp: TLTcp;
    Port: Word;
    Requests: array of TAppRequest;
    Values: string;       // what it answers to FCGI_GET_VALUES
    Asked: Integer;       // how often
    Likes: string;        // php: ends the connection after it has answered that; close: ends it
                          // instead; silence: says nothing to it
    Manual: Boolean;      // the test answers
    Accepts, Closes: Integer;
    Errors: string;
    constructor Create;
    destructor Destroy; override;
    procedure SendRecord(Socket: TLSocket; Kind, Id: Integer; const Text: string; Padding: Integer = 0);
    procedure Say(N: Integer; const Text: string);
    procedure Finish(N: Integer);
    procedure Close(N: Integer);
    function Param(N: Integer; const Name: string): string;
  end;

constructor TAppEnd.Create;
begin
  Rest := TStringList.Create;
end;

destructor TAppEnd.Destroy;
begin
  Rest.Free;
  inherited Destroy;
end;

function Pair(const Name, Value: string): string;
begin
  Result := Chr(Length(Name)) + Chr(Length(Value)) + Name + Value;
end;

constructor TApp.Create;
begin
  Ends := TList.Create;
  Tcp := TLTcp.Create(nil);
  Tcp.Eventer := Loop;
  Tcp.OnAccept := Accepted;
  Tcp.OnReceive := Receive;
  Tcp.OnCanSend := CanSend;
  Tcp.OnDisconnect := Disconnected;
  Tcp.OnError := Error;
  Check(Tcp.Listen(0, '127.0.0.1'), 'the program listens');
  Port := PortOf(Tcp);
  Values := Pair('FCGI_MAX_REQS', '1') + Pair('FCGI_MPXS_CONNS', '0') + Pair('FCGI_MAX_CONNS', '1');
end;

destructor TApp.Destroy;
var
  I: Integer;
begin
  Tcp.Free;
  for I := 0 to Ends.Count - 1 do
    TObject(Ends[I]).Free;
  Ends.Free;
  inherited Destroy;
end;

function TApp.EndOf(Socket: TLSocket): TAppEnd;
var
  I: Integer;
begin
  for I := 0 to Ends.Count - 1 do
    if TAppEnd(Ends[I]).Socket = Socket then
      Exit(TAppEnd(Ends[I]));
  Result := nil;
end;

procedure TApp.Accepted(Socket: TLSocket);
var
  Peer: TAppEnd;
begin
  Inc(Accepts);
  {$if declared(ssNoDelay)}
  Socket.SetState(ssNoDelay);
  {$endif}
  { One that was lost without an event had the same address. }
  Peer := EndOf(Socket);
  if Peer <> nil then
    Peer.Socket := nil;
  Peer := TAppEnd.Create;
  Peer.Socket := Socket;
  Ends.Add(Peer);
end;

procedure TApp.Disconnected(Socket: TLSocket);
var
  Peer: TAppEnd;
begin
  Inc(Closes);
  Peer := EndOf(Socket);
  if Peer <> nil then
    Peer.Socket := nil;
end;

procedure TApp.Error(const Text: string; Socket: TLSocket);
begin
end;

procedure TApp.CanSend(Socket: TLSocket);
var
  Peer: TAppEnd;
  Sent: Integer;
  Text: string;
begin
  Peer := EndOf(Socket);
  while (Peer <> nil) and (Peer.Socket <> nil) and (Peer.Rest.Count > 0) do
  begin
    Text := Peer.Rest[0];
    Sent := Socket.Send(Text[Peer.At + 1], Length(Text) - Peer.At);
    if Sent <= 0 then Break;
    Inc(Peer.At, Sent);
    if Peer.At < Length(Text) then Continue;
    Peer.At := 0;
    Peer.Rest.Delete(0);
  end;
end;

procedure TApp.SendRecord(Socket: TLSocket; Kind, Id: Integer; const Text: string; Padding: Integer);
var
  Peer: TAppEnd;
begin
  Peer := EndOf(Socket);
  if Peer = nil then Exit;
  Peer.Rest.Add(#1 + Chr(Kind) + Chr(Id shr 8) + Chr(Id and 255) + Chr(Length(Text) shr 8) +
    Chr(Length(Text) and 255) + Chr(Padding) + #0 + Text + StringOfChar('p', Padding));
  CanSend(Socket);
end;

{ To the output, in records of a size that changes }
procedure TApp.Say(N: Integer; const Text: string);
var
  At, Size: Integer;
begin
  At := 1;
  Size := 1;
  repeat
    SendRecord(Requests[N].Socket, FCGI_STDOUT, Requests[N].Id, Copy(Text, At, Size), Size mod 8);
    Inc(At, Size);
    Size := Size * 7 mod 65521;
  until At > Length(Text);
end;

procedure TApp.Finish(N: Integer);
begin
  SendRecord(Requests[N].Socket, FCGI_STDOUT, Requests[N].Id, '');
  SendRecord(Requests[N].Socket, FCGI_END_REQUEST, Requests[N].Id, #0#0#0#0#0#0#0#0);
end;

procedure TApp.Close(N: Integer);
var
  Peer: TAppEnd;
begin
  Peer := EndOf(Requests[N].Socket);
  if Peer = nil then Exit;
  while (Peer.Socket <> nil) and (Peer.Rest.Count > 0) do
    Loop.CallAction;
  if Peer.Socket <> nil then
    Peer.Socket.Disconnect;
  Peer.Socket := nil;
end;

function TApp.Param(N: Integer; const Name: string): string;
var
  At: Integer;

  function Size: Integer;
  begin
    Result := Ord(Requests[N].Params[At]);
    Inc(At);
    if Result < 128 then Exit;
    Result := (Result and 127) shl 24 + Ord(Requests[N].Params[At]) shl 16 +
      Ord(Requests[N].Params[At + 1]) shl 8 + Ord(Requests[N].Params[At + 2]);
    Inc(At, 3);
  end;

var
  First, Second: Integer;
begin
  At := 1;
  while At <= Length(Requests[N].Params) - 1 do
  begin
    First := Size;
    Second := Size;
    if Copy(Requests[N].Params, At, First) = Name then
      Exit(Copy(Requests[N].Params, At + First, Second));
    Inc(At, First + Second);
  end;
  Result := 'there is no ' + Name;
end;

procedure TApp.Receive(Socket: TLSocket);
var
  Peer: TAppEnd;
  Text: string;
  Size: Integer;
begin
  Peer := EndOf(Socket);
  if (Peer = nil) or (Socket.GetMessage(Text) <= 0) then Exit;
  Peer.Got := Peer.Got + Text;
  while (Peer.Socket <> nil) and (Length(Peer.Got) >= 8) do
  begin
    Size := Ord(Peer.Got[5]) shl 8 + Ord(Peer.Got[6]);
    if Peer.Got[1] <> #1 then
    begin
      Errors := Errors + 'no record; ';
      Peer.Got := '';
      Exit;
    end;
    if Length(Peer.Got) < 8 + Size + Ord(Peer.Got[7]) then Exit;
    Text := Peer.Got;
    Delete(Peer.Got, 1, 8 + Size + Ord(Text[7]));
    GotRecord(Peer, Ord(Text[2]), Ord(Text[3]) shl 8 + Ord(Text[4]), Copy(Text, 9, Size));
  end;
end;

procedure TApp.GotRecord(Peer: TAppEnd; Kind, Id: Integer; const Text: string);
var
  N: Integer;
begin
  if Kind = FCGI_GET_VALUES then
  begin
    Inc(Asked);
    if (Id <> 0) or (Pos('FCGI_MAX_REQS', Text) = 0) then
      Errors := Errors + 'wrong question; ';
    if (Likes = '') or (Likes = 'php') then
      SendRecord(Peer.Socket, FCGI_GET_VALUES_RESULT, 0, Values, 3);
    if (Likes = 'php') or (Likes = 'close') then
    begin
      Peer.Socket.Disconnect;
      Peer.Socket := nil;
    end;
    Exit;
  end;
  N := High(Requests);
  if Kind = FCGI_BEGIN_REQUEST then
  begin
    Inc(N);
    SetLength(Requests, N + 1);
    Requests[N].Socket := Peer.Socket;
    Requests[N].Id := Id;
    if Text <> #0#1#1#0#0#0#0#0 then
      Errors := Errors + 'wrong begin; ';
    Exit;
  end;
  while (N >= 0) and ((Requests[N].Socket <> Peer.Socket) or (Requests[N].Id <> Id)) do
    Dec(N);
  if N < 0 then
    Errors := Errors + Format('%d for nothing; ', [Kind])
  else if Kind = FCGI_ABORT_REQUEST then
  begin
    Requests[N].Aborted := True;
    if not Manual then
      Finish(N);
  end
  else if (Kind = FCGI_PARAMS) and not Requests[N].ParamsDone then
  begin
    Requests[N].Params := Requests[N].Params + Text;
    Requests[N].ParamsDone := Text = '';
  end
  else if (Kind = FCGI_STDIN) and Requests[N].ParamsDone and not Requests[N].InputDone then
  begin
    Requests[N].Input := Requests[N].Input + Text;
    Requests[N].InputDone := Text = '';
    if (Text = '') and not Manual then
      Ready(N);
  end
  else
    Errors := Errors + Format('%d at the wrong time; ', [Kind]);
end;

{ The address says what to answer: ?echo, or ?5000 for a text of this length }
procedure TApp.Ready(N: Integer);
var
  Size: Integer;
begin
  Say(N, FcgiText);
  if TryStrToInt(Param(N, 'QUERY_STRING'), Size) then
    Say(N, LongText(Size))
  else
    Say(N, Format('%d %s', [Length(Requests[N].Input), Requests[N].Input]));
  Finish(N);
end;

type
  { A server with such a program behind it }
  TAppServer = class(TServer)
    App: TApp;
    Fcgi: TPHPFastCGIHandler;
    constructor Create(Session: TLSession = nil);
    destructor Destroy; override;
    procedure FreeHandlers; override;
  end;

constructor TAppServer.Create(Session: TLSession);
begin
  App := TApp.Create;
  inherited Create(Session);
  Files.Methods := Files.Methods + [hmPost];
  Fcgi := TPHPFastCGIHandler.Create;
  Files.RegisterHandler(Fcgi);
  Fcgi.Pool.Eventer := Loop;
  Fcgi.Host := '127.0.0.1';
  Fcgi.Port := App.Port;
end;

destructor TAppServer.Destroy;
begin
  inherited Destroy;
  App.Free;
end;

procedure TAppServer.FreeHandlers;
begin
  inherited FreeHandlers;
  FreeAndNil(Fcgi);
end;

function WaitRequests(App: TApp; Count: Integer): Boolean;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Result := (Length(App.Requests) >= Count) and App.Requests[Count - 1].InputDone;
    if Result then Exit;
    Loop.CallAction;
  until GetTickCount64 - Start > MaxWait;
end;

procedure TestFastCGI;
const
  Close = 'Connection: close' + CRLF;
  Chunked_End = CRLF + '0' + CRLF + CRLF;
var
  Server: TAppServer;
  App: TApp;
  Peer, Other: TEnd;
  Query: TLFastCGIRequest;
  Text, Big: string;
  I: Integer;
begin
  EnableWriteln := False;
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  SaveText(Dir + 'root' + PathDelim + 'small.txt', 'small');
  { Each request of the server gets a connection of its own here. }
  Fresh;
  Server := TAppServer.Create;
  App := Server.App;
  Peer := nil;
  Other := nil;
  try
    Text := Server.Ask(Request('GET /a.php?a=b', Close));
    CheckHas('HTTP/1.1 200 ', Text, 'the first request');
    CheckHas('Content-Type: text/plain' + CRLF, Text, 'its type');
    CheckEquals('0 ', Unchunk(Text), 'its body');
    CheckEquals(1, Length(App.Requests), 'one request');
    if Length(App.Requests) = 0 then Exit;
    CheckEquals('a=b', App.Param(0, 'QUERY_STRING'), 'the program knows the address');
    CheckEquals('GET', App.Param(0, 'REQUEST_METHOD'), 'the method');
    CheckEquals(ExcludeTrailingPathDelimiter(Dir) + PathDelim + 'root' + PathDelim + 'a.php',
      App.Param(0, 'SCRIPT_FILENAME'), 'the file');
    Peer := TEnd.Connect(Server.Port);
    for I := 2 to 4 do
    begin
      Peer.Got := '';
      Peer.Send(Request('GET /a.php?300'));
      Check(WaitFor(Peer, Chunked_End), 'another request');
      CheckEquals(LongText(300), Unchunk(Peer.Got), 'its body');
    end;
    CheckEquals(1, App.Asked, 'the values are asked for once');
    CheckEquals(4, App.Accepts, 'connections');
    { Parameters that do not fit in one record }
    Big := LongText(150000);
    Query := Server.Fcgi.Pool.BeginRequest(FCGI_RESPONDER);
    Check(Query <> nil, 'a request without a visitor');
    for I := 1 to 3 do
      Query.SendParam('P' + IntToStr(I), Copy(Big, 1, I * 40000));
    Query.SendParam('P4', Big);
    Query.SendParam('QUERY_STRING', '1');
    Query.DoneParams;
    Query.DoneInput;
    Check(WaitRequests(App, 5), 'it has come');
    for I := 1 to 3 do
      CheckSame(Copy(Big, 1, I * 40000), App.Param(4, 'P' + IntToStr(I)), 'a long parameter');
    CheckSame(Big, App.Param(4, 'P4'), 'a longer one');
    Settle(20);
    { Input }
    Peer.Got := '';
    Peer.Send(Request('POST /a.php?echo', 'Content-Length: 10' + CRLF) + '12345');
    Settle(20);
    Peer.Send('67890');
    Check(WaitFor(Peer, Chunked_End), 'input in two parts');
    CheckEquals('10 1234567890', Unchunk(Peer.Got), 'what the program got');
    Big := LongText(3000000);
    Peer.Got := '';
    Peer.Send(Request('POST /a.php?echo', 'Content-Length: 3000000' + CRLF) + Big);
    Check(WaitFor(Peer, Chunked_End), 'much input');
    CheckSame('3000000 ' + Big, Unchunk(Peer.Got), 'much input');
    { A program that does not read for a while }
    App.Manual := True;
    I := Length(App.Requests);
    Peer.Got := '';
    Peer.Send(Request('POST /a.php?echo', 'Content-Length: 3000000' + CRLF) + Copy(Big, 1, 10));
    while (Length(App.Requests) <= I) and (Idle(5) < 1000) do;
    App.Requests[I].Socket.IgnoreRead := True;
    Peer.Send(Copy(Big, 11, MaxInt));
    Settle(100);
    Check(Idle < 20, 'the program does not read, and the server waits');
    Other := TEnd.Connect(Server.Port);
    Other.Send(Request('GET /small.txt'));
    Check(WaitFor(Other, 'small'), 'another visitor');
    FreeAndNil(Other);
    App.Requests[I].Socket.IgnoreRead := False;
    Check(WaitRequests(App, I + 1), 'all of the input');
    CheckSame(Big, App.Requests[I].Input, 'the same input');
    App.Say(I, FcgiText + 'done');
    App.SendRecord(App.Requests[I].Socket, FCGI_STDERR, App.Requests[I].Id, LongText(5000));
    App.Say(I, ' all');
    App.Finish(I);
    Check(WaitFor(Peer, Chunked_End), 'its answer');
    CheckEquals('done all', Unchunk(Peer.Got), 'what it said, without the complaints');
    App.Manual := False;
    { Much output for a visitor that does not read for a while }
    Peer.Got := '';
    Peer.Send(Request('GET /a.php?2000000'));
    Check(WaitFor(Peer, CRLF + CRLF), 'some output');
    Peer.Pause(True);
    Settle(100);
    Peer.Pause(False);
    Check(WaitFor(Peer, Chunked_End), 'all of it');
    CheckSame(LongText(2000000), Unchunk(Peer.Got), 'some output');
    Other := TEnd.Connect(Server.Port);
    Other.Keep := 300;
    Other.Send(Request('GET /a.php?20000000', Close));
    Check(WaitFor(Other, CRLF + CRLF), 'much output');
    Other.Pause(True);
    Settle(200);
    Check(Idle < 20, 'nobody reads, and the server waits');
    Other.Pause(False);
    Check(WaitClosed(Other), 'the end of it');
    Check(Other.Count > 20000000, 'not less');
    FreeAndNil(Other);
    { A visitor that goes amid the output }
    for I := 1 to 3 do
    begin
      Other := TEnd.Connect(Server.Port);
      Other.Send(Request('GET /a.php?20000000'));
      Check(WaitFor(Other, CRLF + CRLF), 'much output again');
      FreeAndNil(Other);
      Settle(20);
    end;
    Peer.Got := '';
    Peer.Send(Request('GET /a.php?300'));
    Check(WaitFor(Peer, Chunked_End), 'the next one');
    CheckEquals(LongText(300), Unchunk(Peer.Got), 'its body');
    { What a program may do wrong }
    App.Manual := True;
    I := Length(App.Requests);
    Peer.Got := '';
    Peer.Send(Request('GET /a.php'));
    Check(WaitRequests(App, I + 1), 'a request');
    App.Finish(I);
    Check(WaitFor(Peer, ' 500 '), 'a program that says nothing');
    Check(WaitClosed(Peer), 'the connection is closed');
    Peer.Free;
    Peer := TEnd.Connect(Server.Port);
    Inc(I);
    Peer.Send(Request('GET /a.php'));
    Check(WaitRequests(App, I + 1), 'a request');
    App.Close(I);
    Check(WaitFor(Peer, ' 500 '), 'the program ends before it answers');
    Check(WaitClosed(Peer), 'the connection is closed');
    Peer.Free;
    Peer := TEnd.Connect(Server.Port);
    CheckEquals(I + 1, Length(App.Requests), 'it is not asked again');
    Inc(I);
    Peer.Send(Request('GET /a.php'));
    Check(WaitRequests(App, I + 1), 'a request');
    App.Say(I, FcgiText + 'the start');
    Check(WaitFor(Peer, 'the start'), 'the start of an answer');
    App.Close(I);
    Check(WaitClosed(Peer), 'the program ends amid its answer');
    CheckEquals(0, Pos(Chunked_End, Peer.Got), 'this is not the end of it');
    FreeAndNil(Peer);
    { A record of a request that has ended, and others that nobody knows }
    Peer := TEnd.Connect(Server.Port);
    Inc(I);
    Peer.Send(Request('GET /a.php'));
    Check(WaitRequests(App, I + 1), 'a request');
    App.SendRecord(App.Requests[I].Socket, FCGI_STDOUT, 77, 'nobody');
    App.SendRecord(App.Requests[I].Socket, 99, App.Requests[I].Id, 'nothing');
    App.Say(I, FcgiText + 'hello');
    App.Finish(I);
    App.Finish(I);
    Check(WaitFor(Peer, Chunked_End), 'an answer after other records');
    CheckEquals('hello', Unchunk(Peer.Got), 'its text');
    App.Manual := False;
    CheckEquals('', App.Errors, 'what the program complains about');
  finally
    Peer.Free;
    Other.Free;
    Server.Free;
    Done;
  end;
end;

{ A connection for more than one request }
procedure TestFastCGIKept;
const
  Chunked_End = CRLF + '0' + CRLF + CRLF;
var
  Server: TAppServer;
  App: TApp;
  Peers: array[0..3] of TEnd;
  I, First: Integer;
  Start: QWord;
  Big: string;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  Fresh;
  Server := TAppServer.Create;
  App := Server.App;
  FillChar(Peers, SizeOf(Peers), 0);
  try
    Server.Fcgi.Pool.MaxRequestsConn := 1000;
    App.Values := Pair('FCGI_MPXS_CONNS', '1') + Pair('FCGI_MAX_REQS', '3') + Pair('FCGI_MAX_CONNS', '1') +
      Pair('FCGI_ELSE', 'x');
    for I := 0 to 3 do
      Peers[I] := TEnd.Connect(Server.Port);
    for I := 1 to 3 do
    begin
      Peers[0].Got := '';
      Peers[0].Send(Request('GET /a.php?300'));
      Check(WaitFor(Peers[0], Chunked_End), 'a request');
      CheckEquals(LongText(300), Unchunk(Peers[0].Got), 'its body');
    end;
    { The input does not wait until the program has confirmed what comes before it. }
    Start := GetTickCount64;
    First := 0;
    repeat
      Inc(First);
      Peers[0].Got := '';
      Peers[0].Send(Request('POST /a.php', 'Content-Length: 5' + CRLF) + 'hello');
    until not WaitFor(Peers[0], Chunked_End) or (First = 40);
    CheckEquals(40, First, 'many requests');
    Check(GetTickCount64 - Start < 1000, Format('40 requests in %d ms', [GetTickCount64 - Start]));
    CheckEquals(1, App.Accepts, 'one connection');
    { Three at once, and one too many }
    App.Manual := True;
    First := Length(App.Requests);
    Big := LongText(200000);
    Server.Fcgi.WaitingMax := 0;
    for I := 0 to 3 do
    begin
      Peers[I].Got := '';
      if I < 3 then
      begin
        Peers[I].Send(Request(Format('POST /a.php?%d', [I]), 'Content-Length: 200000' + CRLF) + Big);
        Check(WaitRequests(App, First + I + 1), 'one of three requests');
      end
      else
        Peers[I].Send(Request('GET /a.php'));
    end;
    Check(WaitFor(Peers[3], ' 500 '), 'there is no place for the fourth one');
    CheckEquals(1, App.Accepts, 'one connection for three');
    for I := 0 to 2 do
      CheckSame(Big, App.Requests[First + I].Input, 'its input');
    { The first one has much output that its visitor does not read. The second one does not get it. }
    App.Say(First + 1, FcgiText + 'second');
    Check(WaitFor(Peers[1], 'second'), 'the start of the second one');
    Peers[0].Pause(True);
    App.Say(First, FcgiText + LongText(8000000));
    Settle(50);
    App.Say(First + 1, ' end');
    App.Finish(First + 1);
    App.Say(First + 2, FcgiText + 'third');
    App.Finish(First + 2);
    Settle(50);
    Check(Idle < 20, 'the server waits');
    Peers[0].Pause(False);
    App.Finish(First);
    for I := 0 to 2 do
      Check(WaitFor(Peers[I], Chunked_End), 'its end');
    CheckSame(LongText(8000000), Unchunk(Peers[0].Got), 'the first one');
    CheckEquals('second end', Unchunk(Peers[1].Got), 'the second one');
    CheckEquals('third', Unchunk(Peers[2].Got), 'the third one');
    { A visitor goes, and the others go on. }
    First := Length(App.Requests);
    for I := 0 to 1 do
    begin
      Peers[I].Got := '';
      Peers[I].Send(Request('GET /a.php'));
      Check(WaitRequests(App, First + I + 1), 'one of two requests');
    end;
    Peers[1].Pause(True);
    App.Say(First + 1, FcgiText + LongText(8000000));
    Settle(50);
    App.Say(First, FcgiText + 'still here');
    FreeAndNil(Peers[1]);
    Check(WaitFor(Peers[0], 'still here'), 'the one behind it');
    Settle(20);
    Check(App.Requests[First + 1].Aborted, 'the program knows that the other one has gone');
    App.Finish(First + 1);
    App.Finish(First);
    Check(WaitFor(Peers[0], Chunked_End), 'the end of the one that stays');
    { The program does not want all of the input. }
    First := Length(App.Requests);
    Peers[0].Got := '';
    Peers[0].Send(Request('POST /a.php', 'Content-Length: 8000000' + CRLF) + 'x');
    I := 0;
    while (Length(App.Requests) <= First) and (I < 1000) do
    begin
      Idle(5);
      Inc(I);
    end;
    App.Requests[First].Socket.IgnoreRead := True;
    Peers[0].Send(Copy(LongText(8000000), 2, MaxInt));
    Settle(50);
    App.Say(First, FcgiText + 'enough');
    App.Finish(First);
    Settle(50);
    App.Requests[First].Socket.IgnoreRead := False;
    Check(WaitFor(Peers[0], Chunked_End), 'an answer before the end of the input');
    Peers[0].Got := '';
    Peers[0].Send(Request('GET /a.php?300'));
    Check(WaitRequests(App, First + 2), 'the one after it');
    App.Say(First + 1, FcgiText + 'next');
    App.Finish(First + 1);
    Check(WaitFor(Peers[0], Chunked_End), 'its answer');
    CheckEquals('next', Unchunk(Peers[0].Got), 'the text of it');
    CheckEquals(1, App.Accepts, 'still one connection');
    { The program ends the connection when nobody needs it. }
    App.Close(First + 1);
    Settle(20);
    App.Manual := False;
    Peers[0].Got := '';
    Peers[0].Send(Request('GET /a.php?300'));
    Check(WaitFor(Peers[0], Chunked_End), 'a request with a new connection');
    CheckEquals(2, App.Accepts, 'there are two now');
    { It ends the connection when the next request is on the way. This one is sent again. }
    App.Close(High(App.Requests));
    Peers[0].Got := '';
    Peers[0].Send(Request('GET /a.php?300'));
    Check(WaitFor(Peers[0], Chunked_End), 'a request while the connection ends');
    CheckEquals(LongText(300), Unchunk(Peers[0].Got), 'its body');
    CheckEquals('', App.Errors, 'what the program complains about');
  finally
    for I := 0 to 3 do
      Peers[I].Free;
    Server.Free;
    Done;
  end;
end;

{ Two visitors send a lot over one connection, while the program reads slowly. Their records must not
  get into each other. Each record has padding here. }
procedure TestFastCGITwoUploads;
const
  Size = 4500001;
var
  Server: TAppServer;
  App: TApp;
  Peers: array[0..1] of TEnd;
  Input: array[0..1] of string;
  Socket: TLSocket;
  I, First: Integer;
  Start: QWord;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  Fresh;
  Server := TAppServer.Create;
  App := Server.App;
  FillChar(Peers, SizeOf(Peers), 0);
  try
    Server.Fcgi.Pool.MaxRequestsConn := 1000;
    App.Values := Pair('FCGI_MPXS_CONNS', '1') + Pair('FCGI_MAX_REQS', '10') + Pair('FCGI_MAX_CONNS', '1');
    for I := 0 to 1 do
    begin
      Peers[I] := TEnd.Connect(Server.Port);
      Input[I] := StringOfChar(Chr(Ord('A') + I), Size);
    end;
    Peers[0].Send(Request('GET /a.php?300'));
    Check(WaitFor(Peers[0], CRLF + '0' + CRLF + CRLF), 'a request');
    App.Manual := True;
    First := Length(App.Requests);
    for I := 0 to 1 do
      Peers[I].Send(Request('POST /a.php?echo', Format('Content-Length: %d' + CRLF, [Size])) + Input[I]);
    Start := GetTickCount64;
    repeat
      Loop.CallAction;
      if Length(App.Requests) <= First then Continue;
      { Fills the connection, and then empties it a bit }
      Socket := App.Requests[First].Socket;
      Socket.IgnoreRead := not Socket.IgnoreRead;
      if Socket.IgnoreRead then
        Idle(1);
    until (App.Errors <> '') or (GetTickCount64 - Start > MaxWait) or (Length(App.Requests) = First + 2) and
      App.Requests[First].InputDone and App.Requests[First + 1].InputDone;
    CheckEquals('', App.Errors, 'what the program complains about');
    CheckEquals(2, Length(App.Requests) - First, 'two requests');
    CheckEquals(1, App.Accepts, 'one connection');
    for I := First to High(App.Requests) do
      CheckSame(Input[Ord(Pos('B', App.Requests[I].Input) = 1)], App.Requests[I].Input,
        'the input of one visitor');
  finally
    for I := 0 to 1 do
      Peers[I].Free;
    Server.Free;
    Done;
  end;
end;

{ More visitors than the program can serve at once wait for their turn. }
procedure TestFastCGIWaiting;
const
  Chunked_End = CRLF + '0' + CRLF + CRLF;
var
  Server: TAppServer;
  App: TApp;
  Peers: array[0..5] of TEnd;
  Odd: TEnd;
  I, First: Integer;
  Start: QWord;
  Big: string;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  SaveText(Dir + 'root' + PathDelim + 'small.txt', 'small');
  Big := LongText(300000);
  Fresh;
  Server := TAppServer.Create;
  App := Server.App;
  Odd := nil;
  FillChar(Peers, SizeOf(Peers), 0);
  try
    for I := 0 to 5 do
      Peers[I] := TEnd.Connect(Server.Port);
    Settle(20);
    App.Manual := True;
    Server.Fcgi.WaitingMax := 4;
    for I := 0 to 5 do
    begin
      if I = 2 then
        Peers[I].Send(Request('POST /a.php?2', 'Content-Length: 300000' + CRLF) + Big)
      else
        Peers[I].Send(Request(Format('GET /a.php?%d', [I])));
      if I = 0 then
        Check(WaitRequests(App, 1), 'the first one')
      else
        Settle(10);
    end;
    Check(WaitFor(Peers[5], ' 500 '), 'this is one too many');
    CheckEquals(1, Length(App.Requests), 'the others wait');
    Check(Idle < 20, 'and the server has nothing to do');
    { One of them gives up. }
    FreeAndNil(Peers[3]);
    for I := 0 to 3 do
    begin
      First := I + Ord(I = 3);
      if not WaitRequests(App, I + 1) then
      begin
        Check(False, 'the next one');
        Exit;
      end;
      CheckEquals(IntToStr(First), App.Param(I, 'QUERY_STRING'), 'one after the other');
      if I = 2 then
        CheckSame(Big, App.Requests[I].Input, 'what had to wait');
      App.Say(I, FcgiText + 'page ' + IntToStr(First));
      App.Finish(I);
      Check(WaitFor(Peers[First], Chunked_End), 'its page');
      CheckEquals('page ' + IntToStr(First), Unchunk(Peers[First].Got), 'the text of it');
    end;
    CheckEquals(4, App.Accepts, 'connections');
    Settle(20);
    CheckEquals(4, Length(App.Requests), 'nobody has asked for the one who has gone');
    { The page of HEAD is not needed anymore when the next request of the same visitor comes. }
    App.Manual := False;
    Peers[0].Got := '';
    Peers[0].Send(Request('HEAD /a.php?300000') + Request('GET /a.php?300'));
    Check(WaitFor(Peers[0], Chunked_End), 'HEAD and GET at once');
    CheckEquals(2, HowOften(' 200 OK', Peers[0].Got), 'two answers');
    Delete(Peers[0].Got, 1, Pos('HTTP/1.1 ', Peers[0].Got, 2) - 1);
    CheckEquals(LongText(300), Unchunk(Peers[0].Got), 'the page of GET');
    { The next request is wrong. The program does not get the body of it. }
    Odd := TEnd.Connect(Server.Port);
    Odd.Send(Request('HEAD /a.php?300') + Request('POST /a.php', 'Content-Length: +3' + CRLF) + 'abc' +
      Request('GET /small.txt'));
    Check(WaitFor(Odd, ' 400 '), 'HEAD and a wrong request at once');
    CheckHas(' 200 OK', Odd.Got, 'the answer to HEAD');
    Settle(20);
    CheckEquals('', App.Errors, 'what the program complains about after HEAD');
    { A visitor who has gone is noticed while the program says nothing. }
    App.Manual := True;
    First := Length(App.Requests);
    Peers[0].Got := '';
    Peers[0].Send(Request('GET /a.php') + Request('GET /small.txt'));
    Check(WaitRequests(App, First + 1), 'a request');
    Peers[1].Got := '';
    Peers[1].Send(Request('GET /a.php'));
    Settle(20);
    CheckEquals(First + 1, Length(App.Requests), 'the next one waits');
    FreeAndNil(Peers[0]);
    Check(WaitRequests(App, First + 2), 'it begins when the first visitor has gone');
    App.Say(First + 1, FcgiText + 'next');
    App.Finish(First + 1);
    Check(WaitFor(Peers[1], Chunked_End), 'its page');
    { The program ends, and nobody waits for ever. }
    for I := 1 to 4 do
      if Peers[I] <> nil then
      begin
        Peers[I].Got := '';
        Peers[I].Send(Request('GET /a.php'));
      end;
    Check(WaitRequests(App, First + 3), 'the last one that the program gets');
    Settle(20);
    App.Tcp.Disconnect;
    for I := 1 to 4 do
      if Peers[I] <> nil then
        Check(WaitFor(Peers[I], ' 500 '), 'an answer without the program');
    CheckEquals('', App.Errors, 'what the program complains about');
  finally
    Odd.Free;
    for I := 0 to 5 do
      Peers[I].Free;
    Server.Free;
    Done;
  end;
  { A program that can do more at once. One visitor does not read, and the others do not wait for him. }
  Fresh;
  Server := TAppServer.Create;
  App := Server.App;
  FillChar(Peers, SizeOf(Peers), 0);
  try
    App.Values := Pair('FCGI_MPXS_CONNS', '1') + Pair('FCGI_MAX_REQS', '10') + Pair('FCGI_MAX_CONNS', '2');
    Server.Fcgi.Pool.MaxRequestsConn := 1000;
    for I := 0 to 3 do
      Peers[I] := TEnd.Connect(Server.Port);
    Peers[0].Send(Request('GET /a.php?300'));
    Check(WaitFor(Peers[0], Chunked_End), 'a request');
    Peers[0].Got := '';
    Peers[0].Send(Request('GET /a.php?20000000'));
    Check(WaitFor(Peers[0], CRLF + CRLF), 'a big page');
    Peers[0].Pause(True);
    { Until the page has filled all buffers up to the program }
    Settle(50);
    Start := GetTickCount64;
    while (Idle(20) > 2) and (GetTickCount64 - Start < MaxWait) do ;
    for I := 1 to 3 do
      Peers[I].Send(Request('GET /a.php?300'));
    for I := 1 to 3 do
    begin
      Check(WaitFor(Peers[I], Chunked_End, 2000), 'another visitor');
      CheckEquals(LongText(300), Unchunk(Peers[I].Got), 'his page');
    end;
    CheckEquals(2, App.Accepts, 'not more connections than the program wants');
    CheckEquals('', App.Errors, 'what the program complains about');
  finally
    for I := 0 to 5 do
      Peers[I].Free;
    Server.Free;
    Done;
  end;
end;

{ Visitors in all states: the first one waits for a page of the program, the second one has got a part of one, the
  third one still sends, and the fourth one waits for his turn. The fifth one waits for a script, and the sixth one
  reads nothing for now, but has sent another request already. The last one waits for a page of this program. None of
  them sees that the server closes. }
type
  TPeers = array[0..6] of TEnd;

procedure Visit(Server: TAppServer; Session: TLSession; out Peers: TPeers; Clients: Integer);
var
  I: Integer;
begin
  Server.App.Manual := True;
  Server.Fcgi.Pool.ClientsMax := Clients;
  Server.App.Values := Pair('FCGI_MPXS_CONNS', '0') + Pair('FCGI_MAX_REQS', '1') +
    Pair('FCGI_MAX_CONNS', IntToStr(Clients));
  for I := 0 to High(Peers) do
  begin
    Peers[I] := TEnd.Connect(Server.Port, Session);
    Settle(10);
  end;
  Peers[0].Send(Request('GET /a.php?0'));
  Check(WaitRequests(Server.App, 1), 'the first one');
  Peers[1].Send(Request('GET /a.php?1') + Request('GET /small.txt'));
  if Clients > 1 then
  begin
    Check(WaitRequests(Server.App, 2), 'the second one');
    Server.App.Say(1, FcgiText + LongText(300000));
    Check(WaitFor(Peers[1], ' 300 '), 'a part of his page');
  end;
  Peers[2].Send(Request('POST /a.php?2', 'Content-Length: 100000' + CRLF) + LongText(50000));
  Settle(10);
  Peers[3].Send(Request('GET /a.php?3'));
  {$ifdef UNIX}
  DeleteFile(Dir + 'cgi' + PathDelim + 'go');
  SaveScript('late', WaitGo + Header + 'echo late');
  Peers[4].Send(Request('GET /cgi/late'));
  {$else}
  Peers[4].Send(Request('GET /a.php?4'));
  {$endif}
  Peers[6].Send(Request('GET /later/5'));
  Peers[5].Pause(True);
  Peers[5].Send(Request('GET /add/20000000'));
  Settle;
  Peers[5].Send(Request('GET /small.txt'));
  Settle;
  for I := 0 to High(Peers) do
    Check(Peers[I].Ready, 'he is still there');
  for I := 0 to High(Peers) do
    Peers[I].Pause(True);
end;

procedure Soft(Mine, Its: TLSession);
var
  Server: TAppServer;
  Peers: TPeers;
  Last: TEnd;
  I, Round: Integer;
  Start: QWord;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  SaveText(Dir + 'root' + PathDelim + 'small.txt', 'small');
  for Round := 1 to 4 do
  begin
    Fresh;
    Server := TAppServer.Create(Its);
    Last := nil;
    FillChar(Peers, SizeOf(Peers), 0);
    try
      Visit(Server, Mine, Peers, Round);
      if Round mod 2 = 1 then
        Server.Http.Disconnect(False)
      else
      begin
        Server.Act := 'soft';
        Last := TEnd.Connect(Server.Port, Mine);
        Last.Send(Request('GET /small.txt'));
        Check(WaitFor(Last, 'small'), 'a page before the end');
      end;
      { Now the programs answer. }
      Later.Answer;
      for I := 0 to High(Server.App.Requests) do
      begin
        Server.App.Say(I, FcgiText + 'late');
        Server.App.Finish(I);
      end;
      {$ifdef UNIX}
      SaveText(Dir + 'cgi' + PathDelim + 'go', '');
      {$endif}
      Settle;
      Check(Idle < 20, 'the server has nothing to do');
      for I := 0 to High(Peers) do
      begin
        { One goes without reading anything. }
        if I = 3 then
          FreeAndNil(Peers[I])
        else
        begin
          Peers[I].Pause(False);
          Check(WaitClosed(Peers[I]), 'he sees the end');
        end;
      end;
      Start := GetTickCount64;
      while (Server.Closes < Length(Peers) + Ord(Last <> nil)) and (GetTickCount64 - Start < MaxWait) do
        Loop.CallAction;
      CheckEquals(Length(Peers) + Ord(Last <> nil), Server.Closes, 'the server notices that all have gone');
      CheckEquals('', Server.Errors, 'errors');
    finally
      for I := 0 to High(Peers) do
        Peers[I].Free;
      Last.Free;
      Server.Free;
      Done;
    end;
  end;
  {$ifdef UNIX}
  DeleteScripts;
  {$endif}
end;

{ The program frees the server and what belongs to it while there are visitors, in any order, also in an event. }
procedure FreeAll(Mine, Its: TLSession);
var
  Server: TAppServer;
  Peers: TPeers;
  Last: TEnd;
  I, Round: Integer;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  SaveText(Dir + 'root' + PathDelim + 'small.txt', 'small');
  for Round := 1 to 12 do
  begin
    Fresh;
    Server := TAppServer.Create(Its);
    Last := nil;
    FillChar(Peers, SizeOf(Peers), 0);
    try
      Visit(Server, Mine, Peers, 1 + Round mod 3);
      case (Round - 1) div 3 of
        0: FreeAndNil(Server.Http);
        1:
        begin
          Server.FreeHandlers;
          { The pages of the program end, although the server goes on. }
          for I := 0 to 3 do
          begin
            Peers[I].Pause(False);
            Check(WaitClosed(Peers[I]), 'his page ends with the handler');
          end;
        end;
      else
        Last := TEnd.Connect(Server.Port, Mine);
        Settle(20);
        Server.Act := 'all';
        if Round > 9 then
          Server.Act := 'server';
        Last.Send(Request('GET /small.txt'));
        { What the programs answer comes at the same time. }
        for I := 0 to High(Server.App.Requests) do
          Server.App.Say(I, FcgiText + 'late');
        {$ifdef UNIX}
        SaveText(Dir + 'cgi' + PathDelim + 'go', '');
        Sleep(50);
        {$endif}
        WaitClosed(Last);
        Check(Server.Http = nil, 'it was freed in an event');
      end;
      Server.FreeHandlers;
      FreeAndNil(Server.Http);
      for I := 0 to High(Peers) do
      begin
        if Peers[I].Ready then
          Peers[I].Pause(False);
        Check(WaitClosed(Peers[I]), 'he sees the end');
      end;
      CheckEquals('', Server.App.Errors, 'what the program complains about');
    finally
      for I := 0 to High(Peers) do
        Peers[I].Free;
      Last.Free;
      Server.Free;
      Done;
    end;
  end;
  {$ifdef UNIX}
  DeleteScripts;
  {$endif}
end;

procedure TestSoft;
begin
  Soft(nil, nil);
end;

procedure TestSoftTLS;
begin
  WithTLS(Soft);
end;

procedure TestFree;
begin
  FreeAll(nil, nil);
end;

procedure TestFreeTLS;
begin
  WithTLS(FreeAll);
end;

{ PHP ends the connection after it has answered what it can do. Other programs may end it at once, or
  say nothing. What cannot be sent again does not come behind this question. }
procedure TestFastCGIPhp;
const
  Chunked_End = CRLF + '0' + CRLF + CRLF;
  Sizes: array[1..4] of Integer = (0, 10, 70000, 2000000);
  Kinds: array[1..3] of string = ('php', 'close', 'silence');
  Rounds: array[1..3] of Integer = (1, 2, 2);
  { One that has ended the connection twice is not asked anymore. }
  Questions: array[1..3] of Integer = (1, 2, 3);
var
  Server: TAppServer;
  Peer: TEnd;
  I, Kind, Round: Integer;
  Big: string;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  Big := LongText(2000000);
  for Kind := 1 to 3 do
    for I := 1 to 4 do
    begin
      Fresh;
      Server := TAppServer.Create;
      Server.App.Likes := Kinds[Kind];
      Peer := TEnd.Connect(Server.Port);
      try
        for Round := 1 to Rounds[Kind] do
        begin
          Peer.Got := '';
          Peer.Send(Request('POST /a.php?echo', Format('Content-Length: %d' + CRLF, [Sizes[I]])) +
            Copy(Big, 1, Sizes[I]));
          Check(WaitFor(Peer, Chunked_End), Format('%s: a request with %d bytes', [Kinds[Kind], Sizes[I]]));
          CheckSame(Format('%d %s', [Sizes[I], Copy(Big, 1, Sizes[I])]), Unchunk(Peer.Got), 'its answer');
          CheckEquals(Round * 2 - 1, Length(Server.App.Requests), Kinds[Kind] + ': it has come once');
          CheckEquals(Round - 1, Server.App.Asked, Kinds[Kind] + ': questions before it');
          Peer.Got := '';
          Peer.Send(Request('GET /a.php?300'));
          Check(WaitFor(Peer, Chunked_End), Kinds[Kind] + ': a request that can be sent again');
          CheckEquals(LongText(300), Unchunk(Peer.Got), 'its body');
          CheckEquals(Round, Server.App.Asked, Kinds[Kind] + ': questions');
        end;
        Peer.Got := '';
        Peer.Send(Request('GET /a.php?300'));
        Check(WaitFor(Peer, Chunked_End), Kinds[Kind] + ': the last request');
        CheckEquals(Questions[Kind], Server.App.Asked, Kinds[Kind] + ': all questions');
        CheckEquals('', Server.App.Errors, 'what the program complains about');
      finally
        Peer.Free;
        Server.Free;
        Done;
      end;
    end;
end;

{ The program has got a request and ends before it answers. It may have carried it out, so an order is
  not sent again. }
procedure TestFastCGITwice;
const
  Chunked_End = CRLF + '0' + CRLF + CRLF;
var
  Server: TAppServer;
  App: TApp;
  Peer: TEnd;
  Method, Text: string;
  Kept: Boolean;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  for Kept := False to True do
    for Method in TStringArray.Create('POST', 'POST 10', 'GET', 'PUT') do
    begin
      if Method = 'POST 10' then
        Text := Request('POST /a.php', 'Content-Length: 10' + CRLF) + '1234567890'
      else
        Text := Request(Method + ' /a.php');
      Fresh;
      Server := TAppServer.Create;
      Server.Files.Methods := Server.Files.Methods + [hmPut];
      Server.Fcgi.Pool.MaxRequestsConn := 1000;
      App := Server.App;
      Peer := TEnd.Connect(Server.Port);
      try
        if Kept then
        begin
          Peer.Send(Request('GET /a.php'));
          Check(WaitFor(Peer, Chunked_End), 'a request before');
          Peer.Got := '';
        end;
        App.Manual := True;
        Peer.Send(Text);
        Check(WaitRequests(App, Ord(Kept) + 1), Method + ': it comes');
        App.Close(High(App.Requests));
        if Pos('POST', Method) = 1 then
        begin
          Check(WaitFor(Peer, ' 500 '), Method + ': nobody knows what has happened');
          CheckEquals(Ord(Kept) + 1, Length(App.Requests), Method + ': it has come once');
          Continue;
        end;
        { Others may come twice, but not more often. }
        Check(WaitRequests(App, Ord(Kept) + 2), Method + ': once more');
        App.Close(High(App.Requests));
        Check(WaitFor(Peer, ' 500 '), Method + ': the end of it');
        CheckEquals(Ord(Kept) + 2, Length(App.Requests), Method + ': it has come twice');
      finally
        Peer.Free;
        Server.Free;
        Done;
      end;
    end;
  { The program has ended a kept connection, and the order comes before the server has heard of that. }
  Fresh;
  Server := TAppServer.Create;
  Server.Fcgi.Pool.MaxRequestsConn := 1000;
  App := Server.App;
  Peer := TEnd.Connect(Server.Port);
  try
    Peer.Send(Request('GET /a.php'));
    Check(WaitFor(Peer, Chunked_End), 'a request before the end');
    Settle(10);
    App.Close(0);
    Peer.Got := '';
    Peer.Send(Request('POST /a.php', 'Content-Length: 5' + CRLF) + 'hello');
    Check(WaitFor(Peer, Chunked_End), 'an order after the end');
    CheckEquals('5 hello', Unchunk(Peer.Got), 'its answer');
    CheckEquals('', App.Errors, 'what the program complains about');
  finally
    Peer.Free;
    Server.Free;
    Done;
  end;
end;

{ There is no program. }
procedure TestFastCGINone;
var
  Server: TAppServer;
  Peer: TEnd;
  I: Integer;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  Fresh;
  Server := TAppServer.Create;
  Peer := TEnd.Connect(Server.Port);
  try
    Server.App.Tcp.Disconnect;
    for I := 1 to 3 do
      CheckHas(' 500 ', Server.Ask(Request('POST /a.php', 'Content-Length: 5' + CRLF) + '12345'),
        'nobody is there');
    { With much input }
    Peer.Send(Request('POST /a.php', 'Content-Length: 3000000' + CRLF) + LongText(1000));
    Check(WaitFor(Peer, ' 500 '), 'nobody is there for much input');
    Peer.Send(Copy(LongText(3000000), 1001, MaxInt));
    Check(WaitClosed(Peer), 'the connection is closed');
  finally
    Peer.Free;
    Server.Free;
    Done;
  end;
end;

{$ifdef UNIX}
{ What this program does when the server starts it for FastCGI: it answers what it knows, and ends
  when the address ends with ?end. It does not stay for long. }
procedure RunApp;
var
  Address: TInetSockAddr;
  Size: TSockLen;
  Conn: cint;
  Head: array[0..7] of Byte;
  Text, Params: string;

  function ReadAll(Data: PByte; Count: Integer): Boolean;
  var
    Done: Integer;
  begin
    while Count > 0 do
    begin
      Done := fpRecv(Conn, Data, Count, 0);
      if Done <= 0 then Exit(False);
      Inc(Data, Done);
      Dec(Count, Done);
    end;
    Result := True;
  end;

  procedure Say(Kind: Integer; const Text: string);
  var
    All: string;
  begin
    All := #1 + Chr(Kind) + Chr(Head[2]) + Chr(Head[3]) + Chr(Length(Text) shr 8) + Chr(Length(Text) and 255) +
      #0#0 + Text;
    fpSend(Conn, PChar(All), Length(All), 0);
  end;

begin
  fpAlarm(20);
  Size := SizeOf(Address);
  fpGetSockName(0, @Address, @Size);
  repeat
    Conn := fpAccept(0, nil, nil);
    Params := '';
    while ReadAll(@Head, 8) do
    begin
      SetLength(Text, Head[4] shl 8 + Head[5] + Head[6]);
      if (Text <> '') and not ReadAll(@Text[1], Length(Text)) then Break;
      if Head[1] = FCGI_PARAMS then
        Params := Params + Text;
      if (Head[1] <> FCGI_STDIN) or (Text <> '') then Continue;
      Say(FCGI_STDOUT, FcgiText + Format('name=%s mine=%s other=%s at=%s id=%d', [ParamStr(0),
        GetEnvironmentVariable('ARTI_HTTP_APP'), GetEnvironmentVariable('OTHER'),
        NetAddrToStr(Address.sin_addr), fpGetPid]));
      Say(FCGI_STDOUT, '');
      Say(FCGI_END_REQUEST, #0#0#0#0#0#0#0#0);
      if Pos('QUERY_STRINGend', Params) > 0 then Exit;
    end;
    CloseSocket(Conn);
  until False;
end;

{ Until nobody listens at this port. A program that ends takes connections up to the last moment, and the
  requests in them are lost. }
function WaitNobody(Port: Word): Boolean;
var
  Address: TInetSockAddr;
  Conn: cint;
  Start: QWord;
begin
  FillChar(Address, SizeOf(Address), 0);
  Address.sin_family := AF_INET;
  Address.sin_port := htons(Port);
  Address.sin_addr := StrToNetAddr('127.0.0.1');
  Start := GetTickCount64;
  repeat
    Conn := fpSocket(AF_INET, SOCK_STREAM, 0);
    Result := fpConnect(Conn, @Address, SizeOf(Address)) <> 0;
    CloseSocket(Conn);
    if not Result then
      Settle(2);
  until Result or (GetTickCount64 - Start > MaxWait);
end;

{ The server starts the program when nobody is there. }
procedure TestSpawn;
const
  Close = 'Connection: close' + CRLF;
var
  Server: TAppServer;
  Peer: TEnd;
  Port: Word;
  Me: TPid;
  Code: cint;
  I: Integer;
  Text, Name, Last: string;
begin
  SaveText(Dir + 'root' + PathDelim + 'a.php', 'source');
  Fresh;
  Server := TAppServer.Create;
  Peer := TEnd.Listen;
  try
    { The ones of the other tests }
    while fpWaitPid(-1, @Code, WNOHANG) > 0 do;
    { What cannot work }
    Port := Peer.Port;
    Me := fpGetPid;
    Name := Dir + 'nothing';
    for I := 1 to 2 do
    begin
      Code := SpawnFCGIProcess(Name, '', Port);
      if fpGetPid <> Me then
      begin
        WriteLn('FAILED ', CurrentTest, ': there is a second copy of this program');
        Flush(Output);
        fpKill(fpGetPid, SIGKILL);
      end;
      Check(Code <> 0, 'this cannot be started');
      { The first time the port is taken, and the second time there is no such file. }
      FreeAndNil(Peer);
    end;
    CheckEquals(-1, fpWaitPid(-1, @Code, WNOHANG), 'nobody is left behind');
    Server.Fcgi.Port := Port;
    Server.Fcgi.AppName := Name;
    CheckHas(' 500 ', Server.Ask(Request('GET /a.php', Close)), 'there is no such program');
    { This program. It is started again after it has ended. }
    Name := ExpandFileName(ParamStr(0));
    Server.Fcgi.AppName := Name;
    Server.Fcgi.AppEnv := 'ARTI_HTTP_APP=yes:OTHER=1';
    Name := 'name=' + Name + ' mine=yes other=1 at=127.0.0.1 id=';
    Last := '';
    for I := 1 to 2 do
    begin
      Text := Unchunk(Server.Ask(Request('GET /a.php', Close)));
      CheckEquals(Name, Copy(Text, 1, Length(Name)), 'the program answers');
      Check(Text <> Last, 'it is another one');
      Last := Text;
      CheckEquals(Last, Unchunk(Server.Ask(Request('GET /a.php', Close))), 'it is still there');
      CheckEquals(Last, Unchunk(Server.Ask(Request('GET /a.php?end', Close))), 'its last answer');
      Check(WaitNobody(Port), 'it has ended');
    end;
    CheckEquals(-1, fpWaitPid(-1, @Code, WNOHANG), 'nobody is left behind');
  finally
    Peer.Free;
    Server.Free;
    Done;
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
  {$ifdef UNIX}
  if GetEnvironmentVariable('ARTI_HTTP_APP') <> '' then
  begin
    RunApp;
    Exit;
  end;
  {$endif}
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'arti-http-' + IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(Dir + 'root');
  ForceDirectories(Dir + 'cgi');
  KeyFile := ParamStr(1);
  Run('files that cannot be read', TestUnreadable);
  Run('lengths', TestLengths);
  {$ifdef UNIX}
  Run('a file that changes', TestChangingFile);
  {$endif}
  Run('requests', TestRequests);
  Run('add', TestAdd);
  Run('forms', TestForms);
  Run('the source of scripts', TestScriptSource);
  Run('an answer before the end of the request', TestEarlyAnswer);
  Run('status of an answer', TestStatus);
  Run('bodies of answers', TestBodies);
  Run('requests one after another', TestPipeline);
  Run('an upload', TestUpload);
  Run('the rest', TestRest);
  if (KeyFile <> '') and (KeyFile <> '-') then
  begin
    Run('TLS', TestTLS);
    Run('TLS and an early answer', TestEarlyAnswerTLS);
  end;
  {$ifdef UNIX}
  Run('scripts', TestCGI);
  {$endif}
  Run('FastCGI', TestFastCGI);
  Run('FastCGI with one connection', TestFastCGIKept);
  Run('FastCGI with two uploads at once', TestFastCGITwoUploads);
  Run('FastCGI with many visitors', TestFastCGIWaiting);
  Run('Disconnect(False)', TestSoft);
  Run('the end of the server', TestFree);
  if (KeyFile <> '') and (KeyFile <> '-') then
  begin
    Run('TLS and Disconnect(False)', TestSoftTLS);
    Run('TLS and the end of the server', TestFreeTLS);
  end;
  Run('FastCGI like PHP', TestFastCGIPhp);
  Run('FastCGI and orders', TestFastCGITwice);
  Run('FastCGI without a program', TestFastCGINone);
  {$ifdef UNIX}
  Run('FastCGI with a program that the server starts', TestSpawn);
  {$endif}
  DeleteFile(Dir + 'root' + PathDelim + 'a.php');
  DeleteFile(Dir + 'root' + PathDelim + 'small.txt');
  RemoveDir(Dir + 'root');
  RemoveDir(Dir + 'cgi');
  RemoveDir(Dir);
  WriteLn(Checks, ' checks, ', Failures, ' failed');
  if Failures > 0 then
    Halt(1);
end.
