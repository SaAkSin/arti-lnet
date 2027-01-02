{ Uses the components in the event loop of the VCL, without a screen. They talk to each other, or to
  a server that is written here, only within this computer. }
program ComponentTests;

{$APPTYPE CONSOLE}

uses
  {$IFDEF UNIX}cwstring,{$ENDIF}
  SysUtils, Classes, TypInfo, Sockets, Vcl.Controls, Vcl.Forms,
  {$IFNDEF WINDOWS}Vcl.Backend.Headless,{$ENDIF}
  lCommon, lEvents, lNet, lNetSSL, lHTTP, lHTTPUtil, lWebServer, lFTP, lSMTP, lTelnet, lNetVcl,
  lNetComponents;

type
  { Writes down what happens }
  TEvents = class
    Log, Got: string;
    Received, Accepted, Errors, Again: Integer;
    { What OnReceive does }
    Doing: (doRead, doEcho, doWait, doClose, doFree);
    Victim: TComponent;
    { What the server written here has in store: answers to the starts of lines }
    Answers: TStringList;
    Taking: Boolean;
    Rest: string;
    Data: TLTCPComponent;
    procedure Connect(Socket: TLSocket);
    procedure Accept(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure Greet(Socket: TLSocket);
    procedure Answer(Socket: TLSocket);
    procedure GiveFile(Socket: TLSocket);
    function Input(Socket: TLHTTPClientSocket; Buffer: PChar; Size: Integer): Integer;
    procedure DoneInput(Socket: TLHTTPClientSocket);
    procedure SmtpReceive(Socket: TLSocket);
    procedure SmtpSuccess(Socket: TLSocket; const Status: TLSMTPStatus);
    procedure FtpControl(Socket: TLSocket);
    procedure FtpReceive(Socket: TLSocket);
    procedure FtpSuccess(Socket: TLSocket; const Status: TLFTPStatus);
    procedure SslConnect(Socket: TLSocket);
    constructor Create;
    destructor Destroy; override;
  end;

  TNumber = function: Integer of object;

var
  Checks, Failed, Watches: Integer;
  Dir: string;
  Form: TForm;
  A, B: TEvents;

procedure Check(Good: Boolean; const Name: string);
begin
  Inc(Checks);
  if Good then Exit;
  Inc(Failed);
  WriteLn('FAILED ', Name);
end;

procedure CheckText(const Got, Wanted, Name: string);
begin
  Check(Got = Wanted, Name + ': got "' + Copy(Got, 1, 300) + '", wanted "' + Copy(Wanted, 1, 300) + '"');
end;

procedure CheckNumber(Got, Wanted: Integer; const Name: string);
begin
  CheckText(IntToStr(Got), IntToStr(Wanted), Name);
end;

{ TEvents }

constructor TEvents.Create;
begin
  Answers := TStringList.Create;
end;

destructor TEvents.Destroy;
begin
  Answers.Free;
  inherited Destroy;
end;

procedure TEvents.Connect(Socket: TLSocket);
begin
  Log := Log + 'connect ';
end;

procedure TEvents.Accept(Socket: TLSocket);
begin
  Inc(Accepted);
  Log := Log + 'accept ';
end;

procedure TEvents.Disconnect(Socket: TLSocket);
begin
  Log := Log + 'disconnect ';
end;

procedure TEvents.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  Log := Log + 'error ';
  Rest := Text;
end;

procedure TEvents.Receive(Socket: TLSocket);
var
  Text: string;
  I: Integer;
begin
  Inc(Received);
  if Doing <> doWait then
    Socket.GetMessage(Text);
  Got := Got + Text;
  case Doing of
    doEcho:
      { There is none when the other end has closed. }
      if Text <> '' then
        Socket.SendMessage(Text);
    doWait:
      begin
        { As a message box does. The text is still there, and must not come again meanwhile. }
        Inc(Again);
        for I := 1 to 20 do
        begin
          Application.ProcessMessages;
          Sleep(2);
        end;
        Log := Log + 'depth' + IntToStr(Again) + ' ';
        Dec(Again);
        Socket.GetMessage(Text);
        Got := Got + Text;
      end;
    doClose:
      Socket.Disconnect(True);
    doFree:
      FreeAndNil(Victim);
  end;
end;

procedure TEvents.Greet(Socket: TLSocket);
begin
  Inc(Accepted);
  Socket.SendMessage('220 test ESMTP'#13#10);
end;

procedure TEvents.Answer(Socket: TLSocket);
var
  Text, Line: string;
  I: Integer;
begin
  Socket.GetMessage(Text);
  Rest := Rest + Text;
  repeat
    I := Pos(#13#10, Rest);
    if I = 0 then Exit;
    Line := TrimRight(Copy(Rest, 1, I - 1));
    Delete(Rest, 1, I + 1);
    Got := Got + Line + '|';
    if Taking then
    begin
      if Line <> '.' then Continue;
      Taking := False;
      Socket.SendMessage('250 taken'#13#10);
      Continue;
    end;
    Taking := Line = 'DATA';
    for I := 0 to Answers.Count - 1 do
      if Pos(Answers.Names[I], Line) = 1 then
      begin
        Socket.SendMessage(StringReplace(Answers.ValueFromIndex[I], '\', #13#10, [rfReplaceAll]) + #13#10);
        Break;
      end;
  until False;
end;

procedure TEvents.GiveFile(Socket: TLSocket);
begin
  Socket.SendMessage(Got);
  Socket.Disconnect(False);
end;

function TEvents.Input(Socket: TLHTTPClientSocket; Buffer: PChar; Size: Integer): Integer;
var
  Text: string;
begin
  SetString(Text, Buffer, Size);
  Got := Got + Text;
  Result := Size;
end;

procedure TEvents.DoneInput(Socket: TLHTTPClientSocket);
begin
  Log := Log + 'done' + IntToStr(HTTPStatusCodes[Socket.ResponseStatus]) + ' ';
  Socket.Disconnect(True);
end;

procedure TEvents.SmtpReceive(Socket: TLSocket);
var
  Text: string;
begin
  TLSMTPClient(Victim).GetMessage(Text);
end;

procedure TEvents.SmtpSuccess(Socket: TLSocket; const Status: TLSMTPStatus);
begin
  Log := Log + GetEnumName(TypeInfo(TLSMTPStatus), Ord(Status)) + ' ';
end;

procedure TEvents.FtpControl(Socket: TLSocket);
var
  Text: string;
begin
  TLFTPClient(Victim).GetMessage(Text);
end;

procedure TEvents.FtpReceive(Socket: TLSocket);
begin
  Got := Got + TLFTPClient(Victim).GetDataMessage;
end;

procedure TEvents.FtpSuccess(Socket: TLSocket; const Status: TLFTPStatus);
begin
  Log := Log + GetEnumName(TypeInfo(TLFTPStatus), Ord(Status)) + ' ';
end;

procedure TEvents.SslConnect(Socket: TLSocket);
begin
  Log := Log + 'secure ';
end;

{ Lets the event loop run until the text is there, or for a moment }
procedure WaitFor(const Text: string; Events: TEvents; Limit: Integer = 5000);
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Application.ProcessMessages;
    if (Text <> '') and (Pos(Text, Events.Log + Events.Got) > 0) then Exit;
    Sleep(1);
  until GetTickCount64 - Start > QWord(Limit);
end;

procedure Settle;
begin
  WaitFor('', A, 60);
end;

function PortOf(Connection: TLConnection): Word;
var
  Address: TInetSockAddr;
  Size: TSockLen;
begin
  Size := SizeOf(Address);
  fpGetSockName(Connection.Iterator.Handle, @Address, @Size);
  Result := ntohs(Address.sin_port);
end;

procedure Fresh;
begin
  FreeAndNil(Form);
  Application.ProcessMessages;
  A.Free;
  B.Free;
  A := TEvents.Create;
  B := TEvents.Create;
  Form := TForm.CreateNew(nil);
  CheckNumber(VclEventer.Count, 0, 'no sockets are left');
  {$IFNDEF WINDOWS}
  CheckNumber(Headless.Watches.Count, Watches, 'and nothing waits for them');
  {$ENDIF}
end;

function NewServer(Events: TEvents): TLTCPComponent;
begin
  Result := TLTCPComponent.Create(Form);
  Result.OnAccept := Events.Accept;
  Result.OnReceive := Events.Receive;
  Result.OnDisconnect := Events.Disconnect;
  Result.OnError := Events.Error;
  Check(Result.Listen(0, '127.0.0.1'), 'listens');
end;

function NewClient(Events: TEvents): TLTCPComponent;
begin
  Result := TLTCPComponent.Create(Form);
  Result.OnConnect := Events.Connect;
  Result.OnReceive := Events.Receive;
  Result.OnDisconnect := Events.Disconnect;
  Result.OnError := Events.Error;
end;

{ Send takes what the system has room for, and no more. }
procedure SendAll(Client: TLTCPComponent; const Text: string);
var
  Sent, Count: Integer;
begin
  Sent := 0;
  Count := 0;
  while (Sent < Length(Text)) and (Count < 100000) do
  begin
    Inc(Count);
    if ssCanSend in Client.Iterator.SocketState then
      Inc(Sent, Client.Send(Text[Sent + 1], Length(Text) - Sent));
    Application.ProcessMessages;
  end;
end;

procedure TestTcp;
var
  Server, Client: TLTCPComponent;
  Text: string;
  I: Integer;
  Port: Word;
begin
  Fresh;
  A.Doing := doEcho;
  Server := NewServer(A);
  Port := PortOf(Server);
  Client := NewClient(B);
  Check(Client.Connect('127.0.0.1', Port), 'connects');
  WaitFor('accept', A);
  WaitFor('connect', B);
  CheckText(B.Log, 'connect ', 'the client');
  Check(Client.Connected, 'is connected');
  Client.SendMessage('안녕');
  WaitFor('안녕', B);
  CheckText(B.Got, '안녕', 'an echo');

  { More than the buffers of the system take }
  A.Doing := doRead;
  A.Got := '';
  SetLength(Text, 3000000);
  for I := 1 to Length(Text) do
    Text[I] := Chr(33 + I * 7 mod 90);
  SendAll(Client, Text);
  WaitFor('', A, 200);
  Check(A.Got = Text, Format('3 MB: %d of %d', [Length(A.Got), Length(Text)]));

  Client.Disconnect(True);
  WaitFor('disconnect', A);
  CheckText(A.Log, 'accept disconnect ', 'the server');
  Check(not Client.Connected, 'is not connected');
  CheckNumber(Server.Count, 1, 'only the server is left');
  { Again with the same component }
  Client.Connect('127.0.0.1', Port);
  WaitFor('connect connect', B);
  CheckText(B.Log, 'connect connect ', 'again');
end;

procedure TestRefused;
var
  Server, Client: TLTCPComponent;
  Port: Word;
begin
  Fresh;
  Server := NewServer(A);
  Port := PortOf(Server);
  Server.Free;
  Client := NewClient(B);
  Client.Connect('127.0.0.1', Port);
  WaitFor('error', B);
  CheckNumber(B.Errors, 1, 'refused');
  Check(not Client.Connected, 'not connected');
  Settle;
  CheckNumber(VclEventer.Count, 0, 'the socket has gone');
end;

procedure TestMany;
var
  Server: TLTCPComponent;
  Clients: array[1..80] of TLTCPComponent;
  I: Integer;
  Start: QWord;
begin
  Fresh;
  A.Doing := doEcho;
  Server := NewServer(A);
  Server.Disconnect;
  Server.ListenBacklog := High(Clients);
  Server.Listen(0, '127.0.0.1');
  for I := 1 to High(Clients) do
  begin
    Clients[I] := NewClient(B);
    Clients[I].Connect('127.0.0.1', PortOf(Server));
    Application.ProcessMessages;
  end;
  Start := GetTickCount64;
  while (A.Accepted < High(Clients)) and (GetTickCount64 - Start < 5000) do
    Settle;
  CheckNumber(A.Accepted, High(Clients), 'all are accepted');
  for I := 1 to High(Clients) do
    Clients[I].SendMessage('x');
  WaitFor('', A, 300);
  CheckNumber(Length(B.Got), High(Clients), 'all have an answer');
  for I := 1 to High(Clients) do
    if Odd(I) then
      Clients[I].Free;
  WaitFor('', A, 300);
  CheckNumber(Server.Count, 1 + High(Clients) div 2, 'half of them');
end;

{ A handler that lets the event loop run }
procedure TestNested;
var
  Server, First, Second: TLTCPComponent;
begin
  Fresh;
  A.Doing := doWait;
  Server := NewServer(A);
  First := NewClient(B);
  Second := NewClient(B);
  First.Connect('127.0.0.1', PortOf(Server));
  Second.Connect('127.0.0.1', PortOf(Server));
  WaitFor('accept accept', A);
  WaitFor('connect connect', B);
  First.SendMessage('one');
  WaitFor('depth1', A);
  CheckNumber(A.Received, 1, 'the same text comes once');
  A.Received := 0;
  A.Log := '';
  First.SendMessage('two');
  Second.SendMessage('three');
  WaitFor('depth1', A);
  Settle;
  CheckNumber(A.Received, 2, 'the other socket does not wait');
  Check(Pos('depth2', A.Log) > 0, 'its event comes in between: ' + A.Log);
  Check((Pos('two', A.Got) > 0) and (Pos('three', A.Got) > 0), 'all has come: ' + A.Got);
end;

procedure TestClosing;
var
  Server, Client: TLTCPComponent;
begin
  { The handler closes its socket. }
  Fresh;
  A.Doing := doClose;
  Server := NewServer(A);
  Client := NewClient(B);
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('connect', B);
  Client.SendMessage('x');
  WaitFor('disconnect', B);
  CheckText(B.Log, 'connect disconnect ', 'closed by the server');
  Settle;
  CheckNumber(Server.Count, 1, 'the server goes on');

  { The handler frees its component. }
  Fresh;
  Server := NewServer(A);
  Client := NewClient(B);
  B.Doing := doFree;
  B.Victim := Client;
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('accept', A);
  WaitFor('connect', B);
  Server.SendMessage('x', Server.Iterator);
  WaitFor('disconnect', A);
  Check(B.Victim = nil, 'the component is freed');
  CheckText(A.Log, 'accept disconnect ', 'and its connection closed');

  { Closing gently }
  Fresh;
  Server := NewServer(A);
  Client := NewClient(B);
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('accept', A);
  WaitFor('connect', B);
  Client.SendMessage('last words');
  Client.Iterator.Disconnect(False);
  WaitFor('disconnect', A);
  CheckText(A.Got, 'last words', 'what was sent before');
  WaitFor('disconnect', B);
  Settle;
  CheckNumber(VclEventer.Count, 1, 'both ends are closed');
end;

procedure TestUdp;
var
  Server, Client: TLUDPComponent;
  Port: Word;
begin
  Fresh;
  A.Doing := doEcho;
  Server := TLUDPComponent.Create(Form);
  Server.OnReceive := A.Receive;
  Server.OnError := A.Error;
  Check(Server.Listen(0, '127.0.0.1'), 'listens');
  Port := PortOf(Server);
  Client := TLUDPComponent.Create(Form);
  Client.OnReceive := B.Receive;
  Client.OnError := B.Error;
  Check(Client.Connect('127.0.0.1', Port), 'connects');
  Client.SendMessage('hello');
  WaitFor('hello', B, 1000);
  CheckText(B.Got, 'hello', 'an echo');
end;

procedure TestHttp;
var
  Server: TLHTTPServerComponent;
  Client: TLHTTPClientComponent;
  Files: TFileHandler;
  Page: TStringList;
  Big: string;
  I: Integer;

  procedure Get(const URI: string);
  begin
    B.Log := '';
    B.Got := '';
    Client.URI := URI;
    Client.SendRequest;
    WaitFor('done', B);
  end;

begin
  Fresh;
  Page := TStringList.Create;
  Files := TFileHandler.Create;
  try
    Page.Text := '<p>안녕</p>';
    Page.SaveToFile(Dir + 'index.html');
    for I := 1 to 60000 do
      Page.Add('line ' + IntToStr(I));
    Big := Page.Text;
    Page.SaveToFile(Dir + 'big.txt');
    Files.DocumentRoot := ExcludeTrailingPathDelimiter(Dir);
    Files.DirIndexList.Add('index.html');
    Files.Methods := [hmGet, hmHead];
    Server := TLHTTPServerComponent.Create(Form);
    Server.OnError := A.Error;
    Server.RegisterHandler(Files);
    Check(Server.Listen(0, '127.0.0.1'), 'listens');
    Client := TLHTTPClientComponent.Create(Form);
    CheckNumber(Client.Port, 80, 'the port');
    Client.Host := '127.0.0.1';
    Client.Port := PortOf(Server);
    Client.OnInput := B.Input;
    Client.OnDoneInput := B.DoneInput;
    Client.OnError := B.Error;
    Get('/index.html');
    CheckText(B.Log, 'done200 ', 'a page');
    CheckText(Trim(B.Got), '<p>안녕</p>', 'its text');
    Get('/big.txt');
    Check(B.Got = Big, Format('a big file: %d of %d', [Length(B.Got), Length(Big)]));
    { A name with a space and Korean }
    Page.Text := 'ok';
    Page.SaveToFile(Dir + '가 나.txt');
    Get('/' + HTTPEncode('가 나.txt'));
    CheckText(B.Log + Trim(B.Got), 'done200 ok', 'a Korean name');
    { Nothing outside of the root }
    Files.DocumentRoot := Dir + 'root';
    ForceDirectories(Files.DocumentRoot);
    Get('/../index.html');
    CheckText(B.Log, 'done403 ', 'the parent directory');
    Get('/%2e%2e/index.html');
    CheckText(B.Log, 'done403 ', 'the parent directory in another way');
    Get('/none');
    CheckText(B.Log, 'done404 ', 'no page');
  finally
    Page.Free;
    FreeAndNil(Form);
    Files.Free;
  end;
end;

procedure TestTelnet;
var
  Server: TLTCPComponent;
  Client: TLTelnetClientComponent;
begin
  Fresh;
  A.Doing := doEcho;
  Server := NewServer(A);
  Client := TLTelnetClientComponent.Create(Form);
  Client.OnConnect := B.Connect;
  Client.OnError := B.Error;
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('accept', A);
  WaitFor('connect', B);
  Client.SendMessage('hello');
  WaitFor('hello', A);
  Settle;
  CheckText(A.Got, 'hello', 'the server gets');
end;

procedure TestSmtp;
var
  Server: TLTCPComponent;
  Client: TLSMTPClientComponent;
begin
  Fresh;
  A.Answers.Text := 'EHLO=250-test\250 SIZE 1000000'#10'MAIL=250 ok'#10'RCPT=250 ok'#10 +
    'DATA=354 go on'#10'QUIT=221 bye';
  Server := NewServer(A);
  Server.OnAccept := A.Greet;
  Server.OnReceive := A.Answer;
  Client := TLSMTPClientComponent.Create(Form);
  CheckNumber(Client.Port, 25, 'the port');
  Client.OnReceive := B.SmtpReceive;
  Client.OnSuccess := B.SmtpSuccess;
  Client.OnError := B.Error;
  B.Victim := Client;
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('ssCon', B);
  Client.Ehlo('here');
  Client.SendMail('me@example.com', 'you@example.com', 'Hi', 'A letter'#10'.'#10'..and more');
  WaitFor('ssData', B, 1000);
  Client.Quit;
  WaitFor('ssQuit', B);
  CheckText(B.Log, 'ssCon ssEhlo ssMail ssRcpt ssData ssQuit ', 'the steps');
  Check(Pos('EHLO here|MAIL FROM:', A.Got) = 1, 'the commands: ' + A.Got);
  Check(Pos('|A letter|..|...and more|.|QUIT|', A.Got) > 0, 'the letter: ' + A.Got);
  Check(Client.FeatureList.IndexOf('SIZE 1000000') >= 0, 'what the server can do');
  B.Victim := nil;
end;

procedure TestFtp;
var
  Server, Data: TLTCPComponent;
  Files: TEvents;
  Client: TLFTPClientComponent;
begin
  Fresh;
  Files := TEvents.Create;
  try
    Data := NewServer(Files);
    Data.OnAccept := Files.GiveFile;
    Files.Got := 'the file'#13#10;
    A.Answers.Text := 'USER=331 password'#10'PASS=230 welcome'#10'TYPE=200 ok'#10 +
      Format('PASV=227 Entering Passive Mode (127,0,0,1,%d,%d)', [PortOf(Data) div 256,
      PortOf(Data) mod 256]) + #10'RETR=150 here it is\226 done'#10'LIST=150 here\226 done'#10 +
      'PWD=257 "/home"'#10'QUIT=221 bye';
    Server := NewServer(A);
    Server.OnAccept := A.Greet;
    Server.OnReceive := A.Answer;
    Client := TLFTPClientComponent.Create(Form);
    CheckNumber(Client.Port, 21, 'the port');
    Client.OnControl := B.FtpControl;
    Client.OnReceive := B.FtpReceive;
    Client.OnSuccess := B.FtpSuccess;
    Client.OnError := B.Error;
    B.Victim := Client;
    Client.Connect('127.0.0.1', PortOf(Server));
    WaitFor('fsCon', B);
    Check(Client.Authenticate('me', 'secret'), 'signs in');
    WaitFor('fsPass', B);
    Client.PresentWorkingDirectory;
    WaitFor('fsPWD', B);
    CheckText(Client.PresentWorkingDirectoryString, '/home', 'the directory');
    Check(Client.Retrieve('a.txt'), 'asks for a file');
    WaitFor('fsRetr', B);
    WaitFor('the file', B);
    CheckText(B.Got, 'the file'#13#10, 'the file');
    Check(Pos('|RETR a.txt|', A.Got) > 0, 'the commands: ' + A.Got);
    B.Victim := nil;
    FreeAndNil(Form);
  finally
    Files.Free;
  end;
end;

procedure TestTls;
var
  Server, Client: TLTCPComponent;
  Mine, Its: TLSSLSessionComponent;
  Key, Text: string;
begin
  Key := ParamStr(1);
  if Key = '' then
  begin
    WriteLn('TLS is not tested without a file with a key and a certificate.');
    Exit;
  end;
  Fresh;
  A.Doing := doEcho;
  Its := TLSSLSessionComponent.Create(Form);
  Its.KeyFile := Key;
  Mine := TLSSLSessionComponent.Create(Form);
  Mine.OnSSLConnect := B.SslConnect;
  Server := NewServer(A);
  Server.Disconnect(True);
  Server.Free;
  Server := TLTCPComponent.Create(Form);
  Server.Session := Its;
  Server.OnAccept := A.Accept;
  Server.OnReceive := A.Receive;
  Server.OnDisconnect := A.Disconnect;
  Server.OnError := A.Error;
  Check(Server.Listen(0, '127.0.0.1'), 'listens');
  Client := NewClient(B);
  Client.Session := Mine;
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('secure', B);
  WaitFor('accept', A);
  Settle;
  Check(Pos('secure', B.Log) > 0, 'a secure connection: ' + B.Log + B.Rest);
  CheckNumber(A.Accepted, 1, 'accepted: ' + A.Log + A.Rest);
  Text := StringOfChar('x', 50000) + 'end';
  SendAll(Client, Text);
  WaitFor('end', B);
  Check(B.Got = Text, 'an echo of ' + IntToStr(Length(B.Got)));
  Client.Disconnect(True);
  WaitFor('disconnect', A);
  Check(Pos('disconnect', A.Log) > 0, 'closed: ' + A.Log + A.Rest);
end;

{ STARTTLS with a session that is not active: the client begins with TLS when the server says so. }
procedure LaterTls(Session: TLSSLSessionComponent);
var
  Server: TLTCPComponent;
  Client: TLSMTPClientComponent;
  I: Integer;
begin
  if ParamStr(1) = '' then Exit; // as in TestTls
  A.Answers.Text := 'STARTTLS=220 go on';
  Server := NewServer(A);
  Server.OnAccept := A.Greet;
  Server.OnReceive := A.Answer;
  Client := TLSMTPClientComponent.Create(Form);
  Client.OnReceive := B.SmtpReceive;
  Client.OnSuccess := B.SmtpSuccess;
  Client.OnError := B.Error;
  B.Victim := Client;
  Client.Session := Session;
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('ssCon', B);
  Client.StartTLS;
  WaitFor('ssStartTLS', B);
  for I := 1 to 200 do
    if Pos(#22#3, A.Got + A.Rest) = 0 then
      WaitFor('', A, 10);
  CheckText(B.Log, 'ssCon ssStartTLS ', 'the steps');
  Check(Pos('STARTTLS|', A.Got) = 1, 'the command');
  Check(Pos(#22#3, A.Got + A.Rest) > 0, 'the start of TLS');
  B.Victim := nil;
  Client.Free;
  Server.Free;
end;

{ What is set in the Object Inspector comes back from the form file. }
procedure TestStreaming;
var
  Tcp, Copy_: TLTCPComponent;
  Ssl: TLSSLSessionComponent;
  Stream: TMemoryStream;
  Other: TForm;
begin
  Fresh;
  Form.Name := 'Form1';
  Ssl := TLSSLSessionComponent.Create(Form);
  Ssl.Name := 'Ssl1';
  Ssl.SSLActive := False;
  Ssl.Password := 'secret';
  Tcp := TLTCPComponent.Create(Form);
  Tcp.Name := 'Tcp1';
  Tcp.Host := 'example.com';
  Tcp.Port := 1234;
  Tcp.Session := Ssl;
  Stream := TMemoryStream.Create;
  Other := TForm.CreateNew(nil);
  try
    Stream.WriteComponent(Form);
    Stream.Position := 0;
    Stream.ReadComponent(Other);
    Copy_ := Other.FindComponent('Tcp1') as TLTCPComponent;
    CheckText(Copy_.Host, 'example.com', 'the host');
    CheckNumber(Copy_.Port, 1234, 'the port');
    Check(Copy_.Session = Other.FindComponent('Ssl1'), 'the session');
    Check(Copy_.Eventer = VclEventer, 'the event loop');
    CheckText((Copy_.Session as TLSSLSessionComponent).Password, 'secret', 'the password');
    Check(not (Copy_.Session as TLSSLSessionComponent).SSLActive, 'not active');
    Check((Copy_.Session as TLSSLSessionComponent).SSLContext = nil, 'no pointer to what was freed');
    LaterTls(Copy_.Session as TLSSLSessionComponent);
  finally
    Stream.Free;
    Other.Free;
  end;
end;

{ The program ends with open connections on a form that Application owns. }
procedure LeaveOpen;
var
  Server, Client: TLTCPComponent;
  Udp: TLUDPComponent;
  Last: TForm;
begin
  Fresh;
  Last := TForm.CreateNew(Application);
  FreeAndNil(Form);
  Form := Last;
  Server := NewServer(A);
  Client := NewClient(B);
  Client.Connect('127.0.0.1', PortOf(Server));
  WaitFor('accept', A);
  Udp := TLUDPComponent.Create(Last);
  Udp.Listen(0, '127.0.0.1');
end;

procedure Run(const Name: string; Test: TProcedure);
begin
  WriteLn(Name);
  try
    Test;
  except
    on E: Exception do
    begin
      Check(False, Name + ': ' + E.Message);
      DumpExceptionBackTrace(Output);
    end;
  end;
end;

begin
  RegisterClasses([TLTCPComponent, TLSSLSessionComponent]);
  Application.Initialize;
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'arti-lnet-' + IntToStr(GetProcessID) + '/';
  ForceDirectories(Dir);
  A := TEvents.Create;
  B := TEvents.Create;
  {$IFNDEF WINDOWS}
  Watches := Headless.Watches.Count;
  {$ENDIF}
  Run('tcp', TestTcp);
  Run('refused', TestRefused);
  Run('many', TestMany);
  Run('nested', TestNested);
  Run('closing', TestClosing);
  Run('udp', TestUdp);
  Run('http', TestHttp);
  Run('telnet', TestTelnet);
  Run('smtp', TestSmtp);
  Run('ftp', TestFtp);
  Run('tls', TestTls);
  Run('form file', TestStreaming);
  Run('end', LeaveOpen);
  DeleteFile(Dir + 'index.html');
  DeleteFile(Dir + 'big.txt');
  DeleteFile(Dir + '가 나.txt');
  RemoveDir(Dir + 'root');
  RemoveDir(Dir);
  WriteLn(Checks, ' checks, ', Failed, ' failed');
  if Failed > 0 then
    ExitCode := 1;
end.
