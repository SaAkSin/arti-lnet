{ SMTP: a server that answers as a test needs it, and what it gets }
unit SmtpTests;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math, Base64, Testing, MailTools, lEvents, lNet, lNetSSL, lSMTP, lMimeWrapper, lMimeStreams;

type
  { It can switch a connection to TLS after STARTTLS, which no server of lNet can do }
  TLaterSocket = class(TLSSLSocket)
  public
    procedure GoPlain;
    procedure GoSecure;
  end;

  TLaterSession = class(TLSSLSession)
  public
    procedure InitHandle(aHandle: TLHandle); override;
  end;

  TSmtpServer = class(TPeer)
  protected
    FData: Boolean;
    procedure Greet; override;
    procedure Line(const Text: string); override;
  public
    Hello: string;      // the answer to EHLO
    Inject: string;     // in plain text after the answer to STARTTLS
    Banner: string;
    DataAnswer: string;
    LoginAnswer: string;
    Mails: array of string;
    constructor Create(Session: TLSession = nil; SocketClass: TLSocketClass = nil);
    function HasMails(Count: Integer): Boolean;
  end;

  TOpenSmtp = class(TLSMTPClient)
  public
    function Idle: Boolean;
  end;

  TDoing = (doNothing, doFree, doMail, doHello, doQuit);

  TMailer = class(TPlayer)
  protected
    procedure Receive(Socket: TLSocket);
    procedure Success(Socket: TLSocket; const Status: TLSMTPStatus);
    procedure Failure(Socket: TLSocket; const Status: TLSMTPStatus);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure Connect_(Socket: TLSocket);
  public
    Smtp: TOpenSmtp;
    Log, LastError, Got: string;
    Errors: Integer;
    Doing: TDoing;
    DoOn: string; // in the event with this name
    PieceSize: Integer; // for Get, 0: GetMessage
    constructor Create(Session: TLSession = nil);
    destructor Destroy; override;
    procedure Step; override;
    function Happened(const Name: string): Boolean;
    function Idle: Boolean;
  end;

function NewMailer(Server: TSmtpServer; Session: TLSession = nil): TMailer;
procedure TestSmtp;

implementation

const
  NAMES: array[TLSMTPStatus] of string = ('none', 'con', 'helo', 'ehlo', 'login', 'plain', 'tls', 'mail', 'rcpt', 'data',
    'rset', 'quit', 'last');

{ TLaterSocket }

procedure TLaterSocket.GoPlain;
begin
  FSocketState := FSocketState - [ssSSLActive];
end;

procedure TLaterSocket.GoSecure;
begin
  FSocketState := FSocketState + [ssSSLActive];
  FSession.AcceptEvent(Self);
end;

procedure TLaterSession.InitHandle(aHandle: TLHandle);
begin
  inherited InitHandle(aHandle);
  TLaterSocket(aHandle).GoPlain;
end;

{ TSmtpServer }

constructor TSmtpServer.Create(Session: TLSession; SocketClass: TLSocketClass);
begin
  inherited Create(Session, SocketClass);
  Hello := '250 at your service' + CRLF;
  Banner := '220 test' + CRLF;
  DataAnswer := '250 queued' + CRLF;
  LoginAnswer := '235 welcome' + CRLF;
end;

function TSmtpServer.HasMails(Count: Integer): Boolean;
begin
  Result := (Length(Mails) = Count) and not FData;
end;

procedure TSmtpServer.Greet;
begin
  FData := False;
  if Lines.Count = 0 then // comes again after a handshake
    Say(Banner);
end;

procedure TSmtpServer.Line(const Text: string);

  function Is_(const Command: string): Boolean;
  begin
    Result := Pos(Command, Text) = 1;
  end;

begin
  if FData then
  begin
    if Text <> '.' then
      Exit;
    FData := False;
    Mails[High(Mails)] := Copy(Got, Length(Mails[High(Mails)]) + 1, MaxInt);
    Say(DataAnswer);
  end
  else if Is_('EHLO') or Is_('HELO') then
    Say(Hello)
  else if Is_('STARTTLS') then
  begin
    Socket.SendMessage('220 go ahead' + CRLF + Inject);
    TLaterSocket(Socket).GoSecure;
  end
  else if Is_('AUTH') then
    Say('334 ' + CRLF)
  else if Is_('MAIL') or Is_('RCPT') or Is_('RSET') then
    Say('250 good' + CRLF)
  else if Is_('DATA') then
  begin
    FData := True;
    SetLength(Mails, Length(Mails) + 1);
    Mails[High(Mails)] := Got; // where it begins
    Say('354 go ahead' + CRLF);
  end
  else if Is_('QUIT') then
    Say('221 bye' + CRLF)
  else if (Lines.Count > 1) and (Pos('AUTH LOGIN', Lines[Lines.Count - 2]) = 1) then
    Say('334 ' + CRLF)
  else
    Say(LoginAnswer);
end;

{ TOpenSmtp }

function TOpenSmtp.Idle: Boolean;
begin
  Result := FStatus.Empty and FCommandFront.Empty;
end;

{ TMailer }

constructor TMailer.Create(Session: TLSession);
begin
  inherited Create;
  Smtp := TOpenSmtp.Create(nil);
  Smtp.Session := Session;
  Smtp.Timeout := 0;
  Smtp.OnReceive := Receive;
  Smtp.OnSuccess := Success;
  Smtp.OnFailure := Failure;
  Smtp.OnError := Error;
  Smtp.OnConnect := Connect_;
end;

destructor TMailer.Destroy;
begin
  Smtp.Free;
  inherited Destroy;
end;

procedure TMailer.Step;
begin
  if Assigned(Smtp) then
    Smtp.CallAction;
end;

procedure TMailer.Connect_(Socket: TLSocket);
begin
  Log := Log + 'connect ';
end;

procedure TMailer.Receive(Socket: TLSocket);
var
  s: string;
  Buffer: array[0..9999] of Char;
  n: Integer;
begin
  if PieceSize = 0 then
    Smtp.GetMessage(s)
  else
  begin
    n := Smtp.Get(Buffer, PieceSize);
    s := Part(Buffer, n);
  end;
  Got := Got + s;
end;

procedure TMailer.Success(Socket: TLSocket; const Status: TLSMTPStatus);
begin
  Log := Log + NAMES[Status] + ' ';
  if NAMES[Status] = DoOn then
  begin
    DoOn := '';
    case Doing of
      doFree: FreeAndNil(Smtp);
      doMail: Smtp.SendMail('from@a', 'to@b', 'second', 'from the event');
      doHello: Smtp.Ehlo('secret');
      doQuit: Smtp.Quit;
    end;
  end;
end;

procedure TMailer.Failure(Socket: TLSocket; const Status: TLSMTPStatus);
begin
  Log := Log + 'no-' + NAMES[Status] + ' ';
  if 'no-' + NAMES[Status] = DoOn then
  begin
    DoOn := '';
    if Doing = doFree then
      FreeAndNil(Smtp);
  end;
end;

procedure TMailer.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  LastError := Text;
  Log := Log + 'error ';
  if DoOn = 'error' then
  begin
    DoOn := '';
    FreeAndNil(Smtp);
  end;
end;

function TMailer.Happened(const Name: string): Boolean;
begin
  Result := Pos(' ' + Name + ' ', ' ' + Log) > 0;
end;

function TMailer.Idle: Boolean;
begin
  Result := Smtp.Idle;
end;

function NewMailer(Server: TSmtpServer; Session: TLSession): TMailer;
begin
  Result := TMailer.Create(Session);
  Result.Smtp.Eventer := Server.Tcp.Eventer; // which stays when a test frees the client in an event
  Check(Result.Smtp.Connect('127.0.0.1', Server.Port), 'connects');
  while Going(Result.Happened('con') or Server.Slow) do;
end;

{ What the lines of a mail were before the dots were stuffed, and that no line is too long }
function Body(const Mail: string): string;
var
  Lines: TStringList;
  i, Longest: Integer;
  s: string;
begin
  Result := '';
  Longest := 0;
  Check(Pos(#10, StringReplace(Mail, CRLF, '', [rfReplaceAll])) = 0, 'every line ends with CR LF');
  Lines := TStringList.Create;
  try
    Lines.Text := Mail;
    for i := 0 to Lines.Count - 2 do
    begin
      s := Lines[i];
      Longest := Max(Longest, Length(s));
      if Copy(s, 1, 1) = '.' then
      begin
        Check(Length(s) > 1, 'no dot ends the mail in the middle');
        Delete(s, 1, 1);
      end;
      Result := Result + s + #10;
    end;
    Check(Lines[Lines.Count - 1] = '.', 'a dot at the end');
  finally
    Lines.Free;
  end;
  Check(Longest <= 999, 'lines of not more than 998 bytes and a dot, got ' + IntToStr(Longest));
end;

{ After the first empty line }
function Content(const Mail: string): string;
begin
  Result := Body(Mail);
  Delete(Result, 1, Pos(#10#10, Result) + 1);
end;

{ All commands at once wait for their turn. }
procedure TestQueue;
var
  Server: TSmtpServer;
  Mailer: TMailer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Mailer.Smtp.Ehlo('me');
  Mailer.Smtp.AuthLogin('user', 'secret');
  Mailer.Smtp.AuthPlain('user', 'secret');
  Mailer.Smtp.Mail('a@b');
  Mailer.Smtp.Rset;
  while Going(Mailer.Idle) do;
  CheckEquals('EHLO me|AUTH LOGIN|dXNlcg==|c2VjcmV0|AUTH PLAIN|AHVzZXIAc2VjcmV0|MAIL FROM:<a@b>|RSET', Server.AllLines,
    'the commands');
  CheckEquals('connect con ehlo login plain mail rset ', Mailer.Log, 'the events');
  Mailer.Free;
  Server.Free;
end;

{ The text of AUTH PLAIN has no = in the middle, whatever the lengths are. }
procedure TestAuthPlain;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  i, j: Integer;
  s: string;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  for i := 1 to 3 do
    for j := 1 to 3 do
    begin
      Server.Lines.Clear;
      Mailer.Smtp.AuthPlain(Copy('abc', 1, i), Copy('xyz', 1, j));
      while Going(Mailer.Idle) do;
      if Server.Lines.Count = 2 then
      begin
        s := Server.Lines[1];
        CheckEquals(#0 + Copy('abc', 1, i) + #0 + Copy('xyz', 1, j), DecodeStringBase64(s), 'the login in ' + s);
        Check(Pos(' ', TrimRight(StringReplace(s, '=', ' ', [rfReplaceAll]))) = 0, 'not in the middle: ' + s);
      end
      else
        Check(False, 'two lines: ' + Server.AllLines);
    end;
  Mailer.Free;
  Server.Free;
end;

{ A server that asks again and again does not get the password again and again. }
procedure TestAuthAgain;
var
  Server: TSmtpServer;
  Mailer: TMailer;
begin
  Server := TSmtpServer.Create;
  Server.LoginAnswer := '334 ' + CRLF;
  Mailer := NewMailer(Server);
  Mailer.Smtp.AuthPlain('user', 'secret');
  Mailer.Smtp.AuthLogin('user', 'secret');
  while Going(Mailer.Idle or (Server.Lines.Count > 20)) do;
  CheckEquals(5, Server.Lines.Count, 'each login once: ' + Server.AllLines);
  CheckEquals('connect con no-plain no-login ', Mailer.Log, 'the events');
  Mailer.Free;
  Server.Free;
end;

procedure TestManyRecipients;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  List, Mail: string;
  i, n: Integer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  List := '';
  for i := 1 to 200 do
    List := List + 'somebody' + IntToStr(i) + '@example.com, ';
  Mailer.Smtp.SendMail('me@example.com', List, 'many', 'hello');
  Mailer.Smtp.SendMail('me@example.com', 'one@example.com', 'another', 'hello again');
  while Going(Server.HasMails(2)) do;
  while Going(Mailer.Idle) do;
  n := 0;
  for i := 0 to Server.Lines.Count - 1 do
    if Pos('RCPT TO:<somebody', Server.Lines[i]) = 1 then
    begin
      Inc(n);
      CheckEquals('RCPT TO:<somebody' + IntToStr(n) + '@example.com>', Server.Lines[i], 'in their order');
    end;
  CheckEquals(200, n, 'the recipients');
  Mail := Body(Server.Mails[0]);
  CheckHas('somebody200@example.com', Mail, 'the last in the head');
  CheckHas('hello', Content(Server.Mails[0]), 'the text');
  CheckHas('hello again', Content(Server.Mails[1]), 'the other mail');
  Check(Pos('no-', Mailer.Log) = 0, 'nothing has failed');
  Mailer.Free;
  Server.Free;
end;

{ Every byte of the answers alone, with Get in small pieces as well }
procedure Pieces(PieceSize: Integer);
var
  Server: TSmtpServer;
  Mailer: TMailer;
begin
  Server := TSmtpServer.Create;
  Server.Slow := True;
  Server.Banner := '220-hello' + CRLF + '220-250 is not the end' + CRLF + '220 test' + CRLF;
  Server.Hello := '250-test' + CRLF + '250-SIZE 1000' + CRLF + '250-AUTH LOGIN PLAIN' + CRLF + '250 STARTTLS' + CRLF;
  Mailer := NewMailer(Server);
  Mailer.PieceSize := PieceSize;
  Mailer.Smtp.Ehlo('me');
  while Going(Mailer.Happened('ehlo')) do;
  Check(Mailer.Smtp.HasFeature('SIZE'), 'SIZE');
  Check(Mailer.Smtp.HasFeature('AUTH PLAIN'), 'AUTH PLAIN');
  Check(Mailer.Smtp.HasFeature('STARTTLS'), 'STARTTLS');
  Mailer.Smtp.SendMail('a@b', 'c@d', 'x', 'y');
  while Going(Mailer.Happened('data')) do;
  CheckEquals('connect con ehlo mail rcpt data ', Mailer.Log, 'the events');
  CheckEquals(1, Length(Server.Mails), 'one mail');
  Mailer.Free;
  Server.Free;
end;

procedure TestPieces;
begin
  Pieces(0);
end;

procedure TestSmallGet;
begin
  Pieces(3);
end;

{ A line that never ends }
procedure TestEndless;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Count: Integer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Mailer.Smtp.Ehlo('me');
  while Going(Server.Lines.Count = 1) do;
  Mailer.Log := '';
  Count := 0;
  while (Mailer.Errors = 0) and (Count < 2000) do
  begin
    Inc(Count);
    Server.Say(StringOfChar('2', 1000));
    Pump;
  end;
  CheckHas('no end', Mailer.LastError, 'the error');
  CheckEquals(1, Mailer.Errors, 'once');
  Settle;
  Check(not Mailer.Smtp.Connected, 'the connection is closed');
  Mailer.Free;
  Server.Free;
end;

{ Each mail with its own stream }
procedure TestStreams;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  One, Two: TStringStream;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  One := TStringStream.Create(CRLF + 'the first' + CRLF + '.' + CRLF + 'MAIL FROM:<evil@x>');
  Two := TStringStream.Create(CRLF + 'the second');
  Mailer.Smtp.SendMail('a@b', 'c@d', 'one', One);
  Mailer.Smtp.SendMail('a@b', 'c@d', 'two', Two);
  Mailer.Smtp.SendMail('a@b', 'c@d', 'three', 'the third');
  while Going(Server.HasMails(3)) do;
  while Going(Mailer.Idle) do;
  CheckEquals('the first'#10'.'#10'MAIL FROM:<evil@x>'#10, Content(Server.Mails[0]), 'the first mail');
  CheckEquals('the second'#10, Content(Server.Mails[1]), 'the second mail');
  CheckEquals('the third'#10, Content(Server.Mails[2]), 'the third mail');
  Mailer.Free;
  Server.Free;
  One.Free;
  Two.Free;
end;

{ Texts with all kinds of line ends, long lines and dots, as text and as stream }
procedure TestTexts;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Stream: TStringStream;

  procedure Try_(const Text, Wanted, Name: string);
  var
    Before: Integer;
  begin
    Before := Length(Server.Mails);
    Mailer.Smtp.SendMail('a@b', 'c@d', 'x', Text);
    Stream := TStringStream.Create(CRLF + Text);
    Mailer.Smtp.SendMail('a@b', 'c@d', 'x', Stream);
    while Going(Server.HasMails(Before + 2)) do;
    while Going(Mailer.Idle) do;
    Check(Content(Server.Mails[Before]) = Wanted + #10, Name + ' as text');
    Check(Content(Server.Mails[Before + 1]) = Wanted + #10, Name + ' as stream');
    Stream.Free;
  end;

begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Try_('one'#10'two'#10#10'four', 'one'#10'two'#10#10'four', 'LF');
  Try_('one'#13'two'#13#13'four', 'one'#10'two'#10#10'four', 'CR');
  Try_('.'#13#10'..'#10'.x'#13#10'.'#13#10, '.'#10'..'#10'.x'#10'.'#10, 'dots');
  Mailer.Free;
  Server.Free;
end;

procedure TestLongLines;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Text, Mail: string;
  i: Integer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Text := '';
  for i := 1 to 3000 do
    Text := Text + 'ab.'#$EA#$B0#$80; // three ASCII characters, one of three bytes
  Mailer.Smtp.SendMail('a@b', 'c@d', 'x', Text);
  Mailer.Smtp.SendMail('a@b', 'c@d', 'x', StringOfChar('.', 5000));
  while Going(Server.HasMails(2)) do;
  while Going(Mailer.Idle) do;
  Mail := Content(Server.Mails[0]);
  Check(StringReplace(Mail, #10, '', [rfReplaceAll]) = Text, 'the text without the new line ends');
  Check(Pos(#$EA#10, Mail) + Pos(#$B0#10, Mail) = 0, 'no character is cut');
  Mail := Content(Server.Mails[1]);
  Check(StringReplace(Mail, #10, '', [rfReplaceAll]) = StringOfChar('.', 5000), 'nothing but dots');
  Mailer.Free;
  Server.Free;
end;

{ A line end at every place around the end of the piece that is read from a stream }
procedure TestBigStream;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Stream: TStringStream;
  Text: string;
  i: Integer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Text := '';
  for i := 1 to 30000 do
    Text := Text + Copy('.' + IntToStr(i), 1, 1 + i mod 5) + CRLF;
  Stream := TStringStream.Create(CRLF + Text);
  Mailer.Smtp.SendMail('a@b', 'c@d', 'x', Stream);
  while Going(Server.HasMails(1)) do;
  Check(Content(Server.Mails[0]) = StringReplace(Text, CRLF, #10, [rfReplaceAll]) + #10, 'the same text');
  Mailer.Free;
  Server.Free;
  Stream.Free;
end;

{ No argument can have a command of its own. }
procedure TestInjection;
var
  Server: TSmtpServer;
  Mailer: TMailer;

  procedure Refused(const From, Recipient, Name: string);
  var
    Raised: Boolean;
  begin
    Raised := False;
    try
      Mailer.Smtp.SendMail(From, Recipient, 'x', 'y');
    except
      Raised := True;
    end;
    Check(Raised, Name + ' raises an exception');
    Settle;
  end;

begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Refused('a@b>' + CRLF + 'RCPT TO:<evil@x', 'c@d', 'a line end in the sender');
  Refused('a@b', '"c@d>' + CRLF + 'DATA' + CRLF + '"', 'a line end in a recipient');
  Refused('a@b'#10'RSET', 'c@d', 'a line feed');
  Server.Lines.Clear;
  Mailer.Smtp.SendMail('a@b', 'c@d', 'hello' + CRLF + 'Bcc: evil@x', 'y');
  while Going(Server.HasMails(1)) do;
  Check(Pos(#10'Bcc', Body(Server.Mails[High(Server.Mails)])) = 0, 'no other line in the head');
  Check(Pos('evil@x>', Server.AllLines) = 0, 'no other recipient');
  Mailer.Free;
  Server.Free;
end;

{ A subject that is not ASCII }
procedure TestSubject;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Subject, s, Decoded: string;
  i: Integer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Subject := '';
  for i := 1 to 30 do
    Subject := Subject + #$ED#$8E#$B8#$EC#$A7#$80' ';
  Mailer.Smtp.SendMail('a@b', 'c@d', Subject, 'y');
  Mailer.Smtp.SendMail('a@b', 'c@d', 'plain = ? text', 'y');
  while Going(Server.HasMails(2)) do;
  s := Body(Server.Mails[0]);
  CheckHas(#10'Subject: =?UTF-8?B?', s, 'encoded');
  Delete(s, 1, Pos('Subject: ', s) + 8);
  s := Copy(s, 1, Pos(#10'To:', s) - 1);
  Decoded := '';
  while s <> '' do
  begin
    i := Pos(#10' ', s + #10' ');
    Check(i <= 76, 'a short line');
    CheckEquals('=?UTF-8?B?', Copy(s, 1, 10), 'the start of a word');
    CheckEquals('?=', Copy(s, i - 2, 2), 'the end of a word');
    Decoded := Decoded + DecodeStringBase64(Copy(s, 11, i - 13));
    Delete(s, 1, i + 1);
  end;
  CheckEquals(Subject, Decoded, 'the subject');
  CheckHas(#10'Subject: plain = ? text'#10, Body(Server.Mails[1]), 'ASCII stays');
  Mailer.Free;
  Server.Free;
end;

{ Nothing of a connection is left for the next one. }
procedure TestReconnect;
var
  Server: TSmtpServer;
  Mailer: TMailer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Mailer.Smtp.Ehlo('me');
  Server.Hello := '250 half';
  while Going(Pos('half', Mailer.Got) > 0) do;
  Server.DataAnswer := '';
  Server.Lines.Clear;
  Server.Hello := '250 fine' + CRLF;
  Mailer.Log := '';
  Mailer.Smtp.Mail('waits@in.the.queue');
  Check(Mailer.Smtp.Connect('127.0.0.1', Server.Port), 'connects again');
  while Going(Mailer.Happened('con')) do;
  Mailer.Smtp.Ehlo('again');
  while Going(Mailer.Idle) do;
  CheckEquals('connect con ehlo ', Mailer.Log, 'the events');
  CheckEquals('EHLO again', Server.AllLines, 'the commands');
  Mailer.Free;
  Server.Free;
end;

{ The program frees the client in an event, while answers and commands wait. }
procedure TestFreeInEvent;

  procedure Once(const Event: string; const Answer: string);
  var
    Server: TSmtpServer;
    Mailer: TMailer;
  begin
    Server := TSmtpServer.Create;
    Server.Hello := Answer;
    Mailer := NewMailer(Server);
    Mailer.DoOn := Event;
    Mailer.Doing := doFree;
    Mailer.Smtp.Ehlo('me');
    Mailer.Smtp.Mail('a@b');
    Mailer.Smtp.Mail('a@b');
    while Going(not Assigned(Mailer.Smtp)) do;
    Settle(5);
    Mailer.Free;
    Server.Free;
  end;

begin
  Once('ehlo', '250 good' + CRLF + '250 more' + CRLF + '250 more' + CRLF);
  Once('no-ehlo', '500 bad' + CRLF + '250 more' + CRLF);
  Once('no-ehlo', StringOfChar('1', 20000));
  Once('error', StringOfChar('1', 20000));
  Once('mail', '250 good' + CRLF);
end;

{ The client goes while a mail waits for its answer. }
procedure TestFreeWithMail;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Stream: TStringStream;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Stream := TStringStream.Create(StringOfChar('x', 3000000));
  Mailer.Smtp.SendMail('a@b', 'c@d', 'x', Stream);
  while Going(Server.FData) do;
  Mailer.Free;
  Settle;
  CheckEquals(1, Server.Closed, 'closed');
  Server.Free;
  Stream.Free;
end;

{ With PipeLine nothing waits for an answer but the text. }
procedure TestPipeLine;
var
  Server: TSmtpServer;
  Mailer: TMailer;
begin
  Server := TSmtpServer.Create;
  Mailer := NewMailer(Server);
  Mailer.Smtp.PipeLine := True;
  Mailer.Smtp.Ehlo('me');
  Mailer.Smtp.SendMail('a@b', 'c@d, e@f', 'x', 'text');
  while Going(Mailer.Idle) do;
  CheckEquals('connect con ehlo mail rcpt rcpt data ', Mailer.Log, 'the events');
  CheckEquals('text'#10, Content(Server.Mails[0]), 'the mail');
  Mailer.Free;
  Server.Free;
end;

procedure TestSmtp;
begin
  RunOne('smtp: commands at once', TestQueue);
  RunOne('smtp: pipeline', TestPipeLine);
  RunOne('smtp: auth plain', TestAuthPlain);
  RunOne('smtp: auth again', TestAuthAgain);
  RunOne('smtp: 200 recipients', TestManyRecipients);
  RunOne('smtp: answers in pieces', TestPieces);
  RunOne('smtp: small reads', TestSmallGet);
  RunOne('smtp: endless answer', TestEndless);
  RunOne('smtp: streams', TestStreams);
  RunOne('smtp: line ends', TestTexts);
  RunOne('smtp: long lines', TestLongLines);
  RunOne('smtp: big stream', TestBigStream);
  RunOne('smtp: injection', TestInjection);
  RunOne('smtp: subject', TestSubject);
  RunOne('smtp: connects again', TestReconnect);
  RunOne('smtp: freed in an event', TestFreeInEvent);
  RunOne('smtp: freed with a mail', TestFreeWithMail);
end;

end.
