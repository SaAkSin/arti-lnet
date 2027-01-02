{ TLS: both ends in one loop, and peers that do something else }
unit TlsTests;

{$mode delphi}{$H+}

interface

uses
  {$IFDEF LINUX}BaseUnix,{$ENDIF}
  SysUtils, Classes, Math, Sockets, OpenSSL, Testing, MailTools, SmtpTests, lNet, lNetSSL, lSMTP;

procedure TestTls;

implementation

const
  CRLF = #13#10;

{ A server, a client and a secure connection }
procedure OpenPair(out Server: TPeer; out Client: TCaller; out Its, Mine: TLSSLSession);
begin
  Its := TLSSLSession.Create(nil);
  Its.KeyFile := KeyFile;
  Mine := TLSSLSession.Create(nil);
  Server := TPeer.Create(Its, TLaterSocket);
  Client := TCaller.Create(Mine);
  Client.Tcp.Eventer := Server.Tcp.Eventer; // which stays when the client is freed in an event
  Client.Call(Server.Port);
  while Going((Client.Connected = 1) and (Server.Accepted = 1)) do;
end;

procedure ClosePair(Server: TPeer; Client: TCaller; Its, Mine: TLSSLSession);
begin
  Client.Free;
  Server.Free;
  Its.Free;
  Mine.Free;
end;

function Pattern(Size: Integer): string;
var
  i: Integer;
begin
  SetLength(Result, Size);
  for i := 1 to Size do
    Result[i] := Char((i * 7 + i div 256) and 255);
end;

{ The rest of a record comes without waiting for the next one. }
procedure TestRest;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
  Text: string;
begin
  OpenPair(Server, Client, Its, Mine);
  Text := Pattern(10000);
  Client.Piece := 1000;
  Server.Say(Text);
  while Going(Length(Client.Got) >= 10000) do;
  Check(Client.Got = Text, 'the record');
  Client.Got := '';
  Text := Pattern(1000000);
  Client.Piece := 30011;
  Server.Say(Text);
  while Going(Length(Client.Got) >= Length(Text)) do;
  Check(Client.Got = Text, 'many records');
  CheckEquals(0, Client.Errors + Server.Errors, 'no error');
  ClosePair(Server, Client, Its, Mine);
end;

{ A handler that does not read, pauses, closes or frees }
procedure TestHandlers;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
begin
  OpenPair(Server, Client, Its, Mine);
  Client.Piece := -1;
  Server.Say(Pattern(5000));
  while Going(Client.Reads > 0) do;
  Settle(5); // it would hang here
  Client.Piece := 0;
  while Going(Length(Client.Got) = 5000) do;
  Client.Got := '';
  Client.Piece := 1000;
  Client.PauseAt := Client.Reads + 3;
  Server.Say(Pattern(5000));
  while Going(Length(Client.Got) >= 3000) do;
  Settle(10);
  CheckEquals(3000, Length(Client.Got), 'nothing while it pauses');
  Client.Tcp.Iterator.IgnoreRead := False; // the other side sends nothing more
  while Going(Length(Client.Got) >= 5000) do;
  Check(Client.Got = Pattern(5000), 'all of it afterwards');
  Server.Say('more');
  while Going(Length(Client.Got) >= 5004) do;
  Check(Client.Got = Pattern(5000) + 'more', 'and what comes later');
  Client.Got := '';
  Client.CloseAt := Client.Reads + 2;
  Server.Say(Pattern(5000));
  while Going(Server.Closed = 1) do;
  CheckEquals(2000, Length(Client.Got), 'nothing after it was closed');
  ClosePair(Server, Client, Its, Mine);

  OpenPair(Server, Client, Its, Mine);
  Client.Piece := 1000;
  Client.FreeAt := 2;
  Server.Say(Pattern(5000));
  while Going(Server.Closed = 1) do;
  ClosePair(Server, nil, Its, Mine);
end;

{ Goes on with the rest of a record after a pause. There is no event of the socket for it. }
procedure TestGoesOn;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
  Socket: TLSocket;
  Text: string;
  n: Integer;
  Closes: Boolean;
begin
  for Closes := False to True do
  begin
    OpenPair(Server, Client, Its, Mine);
    Client.Piece := 1000;
    Client.PauseAt := 3;
    Client.ByTcp := Closes;
    Socket := Client.Tcp.Iterator;
    Server.Say(Pattern(5000));
    while Going(Client.Reads = 3) do;
    Settle(5);
    if Closes then
    begin
      { The component has no socket any more, and the event still has one. }
      Client.Tcp.Disconnect(False);
      Socket.IgnoreRead := False;
    end
    else
    begin
      { Send takes one record. Then it does not need OnCanSend any more, but the rest still needs the event. }
      Text := Pattern(20000);
      n := Socket.SendMessage(Text);
      Check((n > 0) and (n < Length(Text)), 'a part of the text goes out');
      Socket.IgnoreRead := False;
      CheckEquals(Length(Text) - n, Socket.SendMessage(Copy(Text, n + 1, MaxInt)), 'and then the rest');
    end;
    while Going((Length(Client.Got) >= 5000) or (Client.Errors > 0)) do;
    Settle(5);
    Check(Client.Got = Pattern(5000), 'the record, got ' + IntToStr(Length(Client.Got)));
    CheckEquals('', Client.LastError, 'no error');
    ClosePair(Server, Client, Its, Mine);
  end;
end;

{ One error that says what is wrong, and no connection }
procedure TestRubbish;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
begin
  Its := TLSSLSession.Create(nil);
  Its.KeyFile := KeyFile;
  Server := TPeer.Create(Its);
  Client := TCaller.Create;
  Client.Greeting := 'GET / HTTP/1.0' + CRLF + CRLF;
  Client.Call(Server.Port);
  while Going(Client.Closed + Client.Errors > 0) do;
  Settle(5);
  CheckEquals(1, Server.Errors, 'one error at the server: ' + Server.Log);
  CheckHas('SSL accept error: error:', Server.LastError, 'the text');
  CheckHas('SSL routines', Server.LastError, 'the text');
  CheckEquals(0, Server.Accepted + Server.Closed, 'nobody was accepted, and nobody has left');
  Client.Free;
  { The same when the handshake has begun already }
  Client := TCaller.Create;
  Client.Call(Server.Port);
  while Going(Client.Connected = 1) do;
  Settle(5);
  Client.Tcp.SendMessage('GET / HTTP/1.0' + CRLF + CRLF);
  while Going(Client.Closed + Client.Errors > 0) do;
  Settle(5);
  CheckEquals(2, Server.Errors, 'one more error at the server: ' + Server.Log);
  CheckEquals(0, Server.Accepted + Server.Closed, 'nobody was accepted, and nobody has left');
  Server.Free;
  Client.Free;
  Its.Free;

  Mine := TLSSLSession.Create(nil);
  Server := TPeer.Create;
  Client := TCaller.Create(Mine);
  Client.Call(Server.Port);
  while Going(Assigned(Server.Socket)) do;
  Server.Say('220 I only speak plain text, and a lot of it' + CRLF);
  while Going(Client.Errors > 0) do;
  Settle(5);
  CheckEquals(1, Client.Errors, 'one error at the client');
  CheckHas('SSL connect error: error:', Client.LastError, 'the text');
  CheckEquals(0, Client.Connected + Client.Closed, 'no connection, and no end of it');
  Client.Free;
  { The other side closes in the middle of the handshake. }
  Client := TCaller.Create(Mine);
  Server.Socket := nil;
  Client.Call(Server.Port);
  while Going(Assigned(Server.Socket)) do;
  Server.Socket.Disconnect(True);
  while Going(Client.Errors > 0) do;
  Settle(5);
  CheckEquals(1, Client.Errors, 'one error when it has closed');
  CheckHas('SSL connect error', Client.LastError, 'the text'); // Windows resets the connection, which has a number
  Check(Pos('not permitted', Client.LastError) = 0, 'it is not about permissions: ' + Client.LastError);
  CheckEquals(0, Client.Connected + Client.Closed, 'no connection, and no end of it');
  Client.Free;
  Server.Free;
  Mine.Free;
end;

{ What a stranger sends is no error of another connection. }
procedure TestStranger;
var
  Server: TPeer;
  Client, Stranger: TCaller;
  Its, Mine: TLSSLSession;
  Good: TLSocket;
  s: string;
  i: Integer;
begin
  OpenPair(Server, Client, Its, Mine);
  Good := Server.Socket;
  for i := 1 to 3 do
  begin
    Stranger := TCaller.Create;
    Stranger.Greeting := 'rubbish rubbish rubbish' + CRLF;
    Stranger.Call(Server.Port);
    while Going(Server.Errors = i) do;
    Good.SetState(ssCanReceive);
    Good.GetMessage(s); // nothing there, which is no error
    CheckEquals('', s, 'nothing');
    Check(Good.ConnectionStatus = scConnected, 'the connection is as good as before');
    Stranger.Free;
  end;
  if Good.ConnectionStatus = scConnected then
  begin
    Client.Tcp.SendMessage('hello');
    while Going(Server.Got = 'hello') do;
  end;
  ClosePair(Server, Client, Its, Mine);
end;

{ Sends after the other side has closed. The system would end the program with SIGPIPE. }
procedure TestPipe;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
  i: Integer;
  {$IFDEF LINUX}
  Default, Before, After: SigActionRec;
  Mask: TSigSet;
  {$ENDIF}
begin
  {$IFDEF LINUX}
  { The program that has started this one may have switched it off. }
  FillChar(Default, SizeOf(Default), 0);
  fpSigAction(SIGPIPE, @Default, @Before);
  {$ENDIF}
  OpenPair(Server, Client, Its, Mine);
  Settle(5);
  Server.Deaf := True;
  Server.Socket.Disconnect(True);
  for i := 1 to 2000 do // macOS needs up to 200
    if Client.Tcp.Connected then
    begin
      Client.Tcp.SendMessage('hello');
      Sleep(1);
    end;
  CheckEquals(1, Client.Errors, 'the error comes once');
  CheckHas('SSLWrite error', Client.LastError, 'the text');
  Settle(5);
  Check(not Client.Tcp.Connected, 'not connected any more');
  {$IFDEF LINUX}
  fpSigAction(SIGPIPE, @Before, @After);
  Check(not Assigned(After.sa_handler), 'the program keeps its way with SIGPIPE');
  fpSigProcMask(SIG_BLOCK, nil, @Mask);
  CheckEquals(0, fpSigIsMember(Mask, SIGPIPE), 'and it is not held back');
  {$ENDIF}
  ClosePair(Server, Client, Its, Mine);
end;

{ The name of the server in the first message }
procedure TestServerName;

  function Hello(const Host: string): string;
  var
    Server: TPeer;
    Client: TCaller;
    Mine: TLSSLSession;
  begin
    Mine := TLSSLSession.Create(nil);
    Server := TPeer.Create;
    Client := TCaller.Create(Mine);
    Client.Call(Server.Port, Host);
    while Going(Length(Server.Got) > 100) do;
    Settle(5);
    Result := Server.Got;
    Client.Free;
    Server.Free;
    Mine.Free;
  end;

begin
  { host_name, a length of two bytes, and the name }
  CheckHas(#0#0#9'localhost', Hello('localhost'), 'a name');
  Check(Pos('127.0.0.1', Hello('127.0.0.1')) = 0, 'an address is none');
end;

{ Whether the session is used at once or later }
procedure TestContext;
var
  Session: TLSSLSession;
  i: Integer;
begin
  Session := TLSSLSession.Create(nil);
  Check(Assigned(Session.SSLContext), 'there is one from the start');
  for i := 1 to 3 do
  begin
    Session.SSLActive := False;
    Session.KeyFile := KeyFile;
    Check(not Assigned(Session.SSLContext), 'none without TLS');
    Session.KeyFile := '';
    Session.Password := 'x';
    Check(not Assigned(Session.SSLContext), 'still none');
  end;
  Session.SSLActive := True;
  Check(Assigned(Session.SSLContext), 'there it is again');
  Session.Free;
end;

{ Sessions and connections give their memory back. }
procedure TestMemory;
{$IFDEF LINUX}
  function Pages: Integer;
  var
    s: string;
    Text: TextFile;
  begin
    AssignFile(Text, '/proc/self/statm');
    Reset(Text);
    ReadLn(Text, s);
    CloseFile(Text);
    Delete(s, 1, Pos(' ', s));
    Result := StrToInt(Copy(s, 1, Pos(' ', s) - 1));
  end;

  procedure Make(Count: Integer);
  var
    Session: TLSSLSession;
  begin
    while Count > 0 do
    begin
      Session := TLSSLSession.Create(nil);
      Session.KeyFile := KeyFile;
      Session.Free;
      Dec(Count);
    end;
  end;

var
  Before: Integer;
begin
  Make(50);
  Before := Pages;
  Make(300);
  Check(Pages - Before < 200, '300 sessions have taken ' + IntToStr(Pages - Before) + ' pages');
end;
{$ELSE}
begin
end;
{$ENDIF}

{ What the client says about itself on the way }
procedure TestStatus;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
begin
  Its := TLSSLSession.Create(nil);
  Its.KeyFile := KeyFile;
  Mine := TLSSLSession.Create(nil);
  Server := TPeer.Create(Its);
  Client := TCaller.Create(Mine);
  Client.Call(Server.Port);
  Check(Client.Tcp.Iterator.ConnectionStatus = scConnecting, 'it is connecting');
  Check(not Client.Tcp.Connected, 'and not connected');
  while Client.Connected = 0 do
  begin
    Check(not Client.Tcp.Connected, 'not connected before the event');
    if not Going(False) then
      Break;
  end;
  Going(True);
  Check(Client.Tcp.Connected, 'connected');
  ClosePair(Server, Client, Its, Mine);

  { Nobody listens. }
  Mine := TLSSLSession.Create(nil);
  Client := TCaller.Create(Mine);
  Client.Call(1);
  while Going(Client.Errors > 0) do;
  Settle(5);
  CheckEquals(1, Client.Errors, 'refused once: ' + Client.LastError);
  CheckEquals(0, Client.Connected, 'no connection');
  Client.Free;
  Mine.Free;
end;

{ After Disconnect(False) this side only listens, and understands what it hears. }
procedure TestHalfClosed;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
begin
  OpenPair(Server, Client, Its, Mine);
  Settle(5);
  Client.Tcp.Iterator.Disconnect(False);
  Server.Socket.SendMessage('a last word');
  while Going(Client.Closed > 0) do;
  CheckEquals('a last word', Client.Got, 'in plain text');
  CheckEquals(0, Client.Errors, 'no error: ' + Client.LastError);
  ClosePair(Server, Client, Its, Mine);

  { The same with the component, which does not list the socket any more }
  OpenPair(Server, Client, Its, Mine);
  Settle(5);
  Client.ByTcp := True;
  Client.Tcp.Disconnect(False);
  Server.Socket.SendMessage('a last word');
  while Going(Client.Closed > 0) do;
  CheckEquals('a last word', Client.Got, 'without naming the socket');
  CheckEquals(0, Client.Errors, 'no error: ' + Client.LastError);
  ClosePair(Server, Client, Its, Mine);

  { The server closes without having read that TLS ends, which resets the connection. }
  OpenPair(Server, Client, Its, Mine);
  Settle(5);
  Server.Socket.IgnoreRead := True;
  Client.Tcp.Iterator.Disconnect(False);
  TLaterSocket(Server.Socket).Vanish;
  Server.Socket := nil;
  while Going(Client.Closed > 0) do;
  CheckEquals(0, Client.Errors, 'no error: ' + Client.LastError);
  ClosePair(Server, Client, Its, Mine);
end;

{ The client sends, says that nothing more comes, and does not read what the server says. All of it arrives. }
procedure TestLastWords;

  procedure Once(Secure: Boolean);
  var
    Server: TPeer;
    Client: TCaller;
    Its, Mine: TLSSLSession;
  begin
    Its := nil;
    Mine := nil;
    if Secure then
    begin
      Its := TLSSLSession.Create(nil);
      Its.KeyFile := KeyFile;
      Mine := TLSSLSession.Create(nil);
    end;
    Server := TPeer.Create(Its);
    Server.Deaf := True;
    Client := TCaller.Create(Mine);
    Client.Greeting := Pattern(10000000);
    Client.Ends := True;
    Client.Piece := -1;
    Client.Call(Server.Port);
    while Going((Client.Connected = 1) and (Server.Accepted = 1)) do;
    Server.Say('welcome');
    Settle;
    Server.Deaf := False;
    while Going(Server.Closed = 1) do;
    Check(Client.Sent > 0, 'sends');
    CheckEquals(Client.Sent, Length(Server.Got), 'everything arrives');
    { A record that did not fit is cut off, and OpenSSL says so. What Send has taken is there. }
    Check((Server.Errors = 0) or Secure, 'and a clean end: ' + Server.LastError);
    while Going(Client.Closed = 1) do;
    CheckEquals('', Client.LastError, 'no error');
    ClosePair(Server, Client, Its, Mine);
  end;

begin
  Once(False);
  Once(True);
end;

type
  { Reads once, pauses, and says that nothing more comes }
  TEnder = class
    Peer: TPeer;
    Text: string;
    Gone: Integer;
    procedure Receive(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
  end;

procedure TEnder.Receive(Socket: TLSocket);
var
  s: string;
begin
  if Socket.GetMessage(s) > 0 then
  begin
    Text := Text + s;
    Socket.IgnoreRead := True;
    Peer.Tcp.Disconnect(False);
  end;
end;

procedure TEnder.Disconnect(Socket: TLSocket);
begin
  Inc(Gone);
end;

{ Disconnect(False) ends a pause, or nobody would hear that the other side has closed. }
procedure TestPauseEnds;
var
  Server: TPeer;
  Client: TCaller;
  Its, Mine: TLSSLSession;
  Ender: TEnder;
begin
  { The rest of a record waits in OpenSSL. }
  OpenPair(Server, Client, Its, Mine);
  Client.Piece := 1000;
  Client.PauseAt := Client.Reads + 3;
  Server.Say(Pattern(5000));
  while Going(Length(Client.Got) >= 3000) do;
  Settle(5);
  CheckEquals(3000, Length(Client.Got), 'it pauses');
  Client.Tcp.Iterator.Disconnect(False);
  while Going((Client.Closed = 1) and (Server.Closed = 1)) do;
  CheckEquals(1, Client.Closed, 'the client has gone');
  Check(Client.Got = Pattern(5000), 'all of it has come');
  CheckEquals('', Client.LastError + Server.LastError, 'no errors');
  ClosePair(Server, Client, Its, Mine);

  { A server pauses and ends in OnReceive. }
  OpenPair(Server, Client, Its, Mine);
  Ender := TEnder.Create;
  Ender.Peer := Server;
  Server.Tcp.OnReceive := Ender.Receive;
  Server.Tcp.OnDisconnect := Ender.Disconnect;
  Client.Tcp.SendMessage('request');
  while Going((Client.Closed = 1) and (Ender.Gone = 1)) do;
  CheckEquals(1, Ender.Gone, 'the server has gone');
  CheckEquals('request', Ender.Text, 'what it has read');
  CheckEquals('', Client.LastError + Server.LastError, 'no errors');
  ClosePair(Server, Client, Its, Mine);
  Ender.Free;

  { Disconnect(True) does not wait for the other side any more. }
  OpenPair(Server, Client, Its, Mine);
  Settle(5);
  Client.Tcp.Iterator.IgnoreRead := True;
  Server.Tcp.Disconnect(False);
  Settle(5);
  CheckEquals(0, Server.Closed, 'it waits');
  Server.Tcp.Disconnect(True);
  Client.Tcp.Iterator.IgnoreRead := False;
  while Going(Client.Closed = 1) do;
  CheckEquals(1, Client.Closed, 'the other side hears of it');
  CheckEquals(0, Server.Closed, 'without OnDisconnect');
  ClosePair(Server, Client, Its, Mine);
end;

{ After Disconnect(False), TLS says that nothing more comes. When there is no room for that, it comes later. }
procedure TestFull;
const
  SIZE = 1000;
var
  Count: Integer;

  { Sends so many bytes, and ends when there was room for them, which is the result. }
  function Fits(Bytes: Integer; Ends: Boolean): Boolean;
  var
    Server: TPeer;
    Client: TCaller;
    Its, Mine: TLSSLSession;
    Text: string;
    n, Left, Space: Integer;
  begin
    OpenPair(Server, Client, Its, Mine);
    Space := 16384;
    fpSetSockOpt(Client.Tcp.Iterator.Handle, SOL_SOCKET, SO_SNDBUF, @Space, SizeOf(Space));
    fpSetSockOpt(Server.Socket.Handle, SOL_SOCKET, SO_RCVBUF, @Space, SizeOf(Space));
    Settle(5);
    Server.Socket.IgnoreRead := True;
    Left := Bytes;
    repeat
      n := Min(Left, SIZE);
      Text := Pattern(n);
      Result := Client.Tcp.SendMessage(Text) = n;
      if Result then
        Dec(Left, n);
    until not Result or (Left = 0);
    Count := Bytes - Left;
    if Ends and Result then
    begin
      TlsEnds := 0;
      Client.Tcp.Iterator.Disconnect(False);
      Settle(5);
      Server.Socket.IgnoreRead := False;
      while Going(Server.Closed = 1) do;
      CheckEquals(Bytes, Length(Server.Got), 'everything');
      CheckEquals(1, TlsEnds, 'and the end of TLS');
    end;
    ClosePair(Server, Client, Its, Mine);
  end;

var
  Low, High, Middle, Tries: Integer;
begin
  { Exactly as much as there is room for }
  Fits(MaxInt, False);
  Low := Count;
  High := Count + SIZE;
  while High - Low > 1 do
  begin
    Middle := (Low + High) div 2;
    if Fits(Middle, False) then
      Low := Middle
    else
      High := Middle;
  end;
  { On macOS every connection has another room. }
  Tries := 1;
  while (Tries < 100) and not Fits(Low, True) do
    Inc(Tries);
  Check(Tries < 100, 'there is room for the text, and nothing more');
end;

{ The server closes the connection as soon as it has said goodbye. }
procedure TestQuit;

  procedure Once(Breaks: Boolean);
  var
    Server: TSmtpServer;
    Mailer: TMailer;
    Its, Mine: TLSSLSession;
  begin
    Its := TLSSLSession.Create(nil);
    Its.KeyFile := KeyFile;
    Mine := TLSSLSession.Create(nil);
    Server := TSmtpServer.Create(Its);
    Server.Leaves := True;
    Server.Breaks := Breaks;
    Mailer := NewMailer(Server, Mine);
    Mailer.Smtp.Quit;
    while Going(Mailer.Happened('quit')) do;
    Settle;
    CheckEquals('connect con quit ', Mailer.Log, 'the events');
    CheckEquals('', Mailer.LastError, 'no error');
    Mailer.Free;
    Server.Free;
    Its.Free;
    Mine.Free;
  end;

begin
  Once(False);
  Once(True);
end;

{ STARTTLS }
type
  TStartTls = (stEvent, stQueue, stPipeLine, stSplitEnd, stSmallGet);

procedure StartTls(Way: TStartTls);
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Its: TLaterSession;
  Mine: TLSSLSession;
begin
  Its := TLaterSession.Create(nil);
  Its.KeyFile := KeyFile;
  Mine := TLSSLSession.Create(nil);
  Mine.SSLActive := False;
  Server := TSmtpServer.Create(Its, TLaterSocket);
  Server.Hello := '250-test' + CRLF + '250 STARTTLS' + CRLF;
  { Anybody on the way can add this. }
  if not (Way in [stSplitEnd, stSmallGet]) then // where TLS would begin before it was read, and fail
    Server.Inject := '250-AUTH PLAIN' + CRLF + '250 CHEAP' + CRLF + '250 CHEAPER' + CRLF + '25';
  Server.SplitEnd := Way = stSplitEnd;
  Mailer := NewMailer(Server, Mine);
  Mailer.Smtp.PipeLine := Way = stPipeLine;
  if Way = stSmallGet then
    Mailer.PieceSize := 1;
  Mailer.Smtp.Ehlo('plain');
  if Way <> stEvent then
  begin
    Mailer.Smtp.StartTLS;
    Mailer.Smtp.Ehlo('secret');
    Mailer.Smtp.SendMail('a@b', 'c@d', 'x', 'this is secret');
  end
  else
  begin
    while Going(Mailer.Idle) do;
    Check(Mailer.Smtp.HasFeature('STARTTLS'), 'the features in plain text');
    Mailer.DoOn := 'tls';
    Mailer.Doing := doHello;
    Mailer.Smtp.StartTLS;
  end;
  Server.Hello := '250-test' + CRLF + '250 EXPENSIVE' + CRLF;
  if Way <> stEvent then
    while Going(Mailer.Idle or (Mailer.Errors > 0)) do
  else
    while Going((Server.Lines.Count = 3) and Mailer.Idle or (Mailer.Errors > 0)) do;
  CheckEquals(0, Mailer.Errors, 'no error: ' + Mailer.LastError);
  CheckEquals(0, Server.Errors, 'no error at the server: ' + Server.LastError);
  if Server.Lines.Count > 2 then
    CheckEquals('EHLO secret', Server.Lines[2], 'the first command in TLS');
  Check(Mailer.Smtp.HasFeature('EXPENSIVE'), 'the features from TLS');
  Check(not Mailer.Smtp.HasFeature('CHEAP') and not Mailer.Smtp.HasFeature('AUTH'), 'and none from plain text');
  if Way <> stEvent then
  begin
    CheckEquals('connect con ehlo tls ehlo mail rcpt data ', Mailer.Log, 'the events');
    CheckEquals(1, Length(Server.Mails), 'the mail');
  end
  else
    CheckEquals('connect con ehlo tls ehlo ', Mailer.Log, 'the events');
  Mailer.Free;
  Server.Free;
  Its.Free;
  Mine.Free;
end;

procedure TestStartTls;
begin
  StartTls(stEvent);
end;

procedure TestStartTlsQueue;
begin
  StartTls(stQueue);
  StartTls(stPipeLine);
end;

{ The LF after the answer is not the start of TLS. }
procedure TestStartTlsPieces;
begin
  StartTls(stSplitEnd);
  StartTls(stSmallGet);
end;

{ Without TLS, nothing that waits for it goes out in plain text. }
procedure TestStartTlsRefused;
var
  Server: TSmtpServer;
  Mailer: TMailer;
  Mine: TLSSLSession;
begin
  Mine := TLSSLSession.Create(nil);
  Mine.SSLActive := False;
  Server := TSmtpServer.Create;
  Server.Refuse := True;
  Mailer := NewMailer(Server, Mine);
  Mailer.Smtp.StartTLS;
  Mailer.Smtp.Ehlo('me');
  Mailer.Smtp.AuthPlain('user', 'secret');
  Mailer.Smtp.SendMail('a@b', 'c@d', 'x', 'this is secret');
  while Going(Mailer.Idle) do;
  Settle;
  CheckEquals('connect con no-tls no-ehlo no-plain no-mail no-rcpt no-data ', Mailer.Log, 'the events');
  CheckEquals('STARTTLS', Server.AllLines, 'the commands');
  { What the program decides in the event counts. }
  Server.Lines.Clear;
  Mailer.Log := '';
  Mailer.DoOn := 'no-tls';
  Mailer.Doing := doMail;
  Mailer.Smtp.StartTLS;
  Mailer.Smtp.AuthPlain('user', 'secret');
  while Going(Mailer.Happened('data')) do;
  CheckEquals('no-tls no-plain mail rcpt data ', Mailer.Log, 'the events');
  CheckEquals('from the event'#10, Copy(Server.Mails[0], Pos('from the event', Server.Mails[0]), 14) + #10, 'its mail');
  CheckEquals(0, Mailer.Errors, 'no error');
  { The server says yes and leaves. }
  Server.Refuse := False;
  Server.Leaves := True;
  Server.Lines.Clear;
  Mailer.Log := '';
  Mailer.Smtp.StartTLS;
  Mailer.Smtp.Ehlo('me');
  Mailer.Smtp.AuthPlain('user', 'secret');
  while Going(Mailer.Errors > 0) do;
  Settle(5);
  CheckEquals('no-tls error ', Mailer.Log, 'one error ends it all');
  CheckEquals('STARTTLS', Server.AllLines, 'the commands');
  Mailer.Free;
  Server.Free;
  Mine.Free;
end;

procedure TestTls;
begin
  if (KeyFile = '') or not IsSSLLoaded then
  begin
    WriteLn('TLS is not tested without OpenSSL and a file with a key and a certificate.');
    Exit;
  end;
  RunOne('tls: rest of a record', TestRest);
  RunOne('tls: handlers', TestHandlers);
  RunOne('tls: goes on', TestGoesOn);
  RunOne('tls: rubbish', TestRubbish);
  RunOne('tls: a stranger', TestStranger);
  RunOne('tls: sigpipe', TestPipe);
  RunOne('tls: server name', TestServerName);
  RunOne('tls: context', TestContext);
  RunOne('tls: memory', TestMemory);
  RunOne('tls: status', TestStatus);
  RunOne('tls: half closed', TestHalfClosed);
  RunOne('tls: last words', TestLastWords);
  RunOne('tls: pause at the end', TestPauseEnds);
  RunOne('tls: no room at the end', TestFull);
  RunOne('tls: quit', TestQuit);
  RunOne('tls: starttls', TestStartTls);
  RunOne('tls: starttls in the queue', TestStartTlsQueue);
  RunOne('tls: starttls in pieces', TestStartTlsPieces);
  RunOne('tls: starttls refused', TestStartTlsRefused);
end;

end.
