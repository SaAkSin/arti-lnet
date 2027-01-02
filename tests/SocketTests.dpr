{ Tests of TLTcp and TLUdp with every eventer: what happens when something goes wrong, when a handler
  raises an exception or frees the connection, and how names are looked up. With WITH_VCL, the
  eventer for forms is one of them. Without cthreads, names are looked up in the calling thread.

  SocketTests [part of a name] runs only those tests. }
program SocketTests;

{$mode delphi}{$H+}
{$APPTYPE CONSOLE}

uses
  {$ifdef UNIX}BaseUnix, NetDB, lSpawnFCGI, {$else}WinSock2, Windows, {$endif}
  SysUtils, Classes, Sockets,
  {$ifdef WITH_VCL}
  Vcl.Forms, {$ifndef WINDOWS}Vcl.Backend.Headless, {$endif}lNetVcl,
  {$endif}
  Testing, SocketPairs, lCommon, lEvents, lNet, lThreadEvents;

type
  TWhat = (evNone, evConnect, evAccept, evReceive, evCanSend, evDisconnect, evError);

  { Counts what it hears, and does something in one of the events }
  TEvents = class
  public
    Connected, Accepted, Received, Spaces, Gone, Errors, Raised: Integer;
    Error, Text: string;
    { In this event }
    What: TWhat;
    Victim: TLConnection;
    FreeSocket, Fail, Close, Again: Boolean;
    Port: Word;
    Host: string;
    procedure Act(Event: TWhat; Socket: TLSocket);
    procedure Connect(Socket: TLSocket);
    procedure Accept(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure CanSend(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
    procedure ErrorCame(const Msg: string; Socket: TLSocket);
    procedure EventerError(const Msg: string; Sender: TLEventer);
    procedure HandleException(Sender: TObject; E: Exception);
    procedure Use(Connection: TLConnection);
  end;

  { An eventer as other programs have them. It knows nothing of what lNet has learned since. }
  TOtherEventer = class(TLEventer)
  private
    FTimeout: Integer;
  protected
    function GetTimeout: Integer; override;
    procedure SetTimeout(const Value: Integer); override;
  public
    function CallAction: Boolean; override;
  end;

  { Takes as much as one record of TLS in one go }
  TSlowSocket = class(TLSocket)
  protected
    function DoSend(const Data; const Size: Integer): Integer; override;
  end;

  { Its network does not know the way }
  TLostSocket = class(TLSocket)
  protected
    function DoSend(const Data; const Size: Integer): Integer; override;
  end;

  {$ifdef WINDOWS}
  { Windows tells it here when nobody has received an earlier datagram. Wine does not. }
  TResetSocket = class(TLSocket)
  protected
    function DoGet(out Data; const Size: Integer): Integer; override;
  end;
  {$endif}

  TOpenTcp = class(TLTcp)
  public
    procedure AcceptNobody;
  end;

  TBadHandle = class(TLHandle)
  public
    destructor Destroy; override;
  end;

  TPollItem = record
    {$ifdef UNIX}
    fd: cint;
    {$else}
    fd: THandle;
    {$endif}
    events, revents: SmallInt;
  end;

const
  Nobody = 'nobody.invalid';
  {$ifdef UNIX}
  POLL_READ = 1;
  POLL_WRITE = 4;
  {$else}
  POLL_READ = $300;
  POLL_WRITE = $10;
  {$endif}

var
  Kind: TLEventerClass;
  Eventer: TLEventer;
  Events, Others: TEvents;
  Server, Client: TLTcp;
  Talker: TLUdp;
  Only: string;
  Threads: Boolean;

{$ifdef WINDOWS}
function WSAPoll(Items: Pointer; Count: DWord; Timeout: LongInt): LongInt; stdcall;
  external 'ws2_32.dll';
{$endif}

{ TOtherEventer }

function TOtherEventer.GetTimeout: Integer;
begin
  Result := FTimeout;
end;

procedure TOtherEventer.SetTimeout(const Value: Integer);
begin
  FTimeout := Value;
end;

function TOtherEventer.CallAction: Boolean;
var
  Items: array[0..99] of TPollItem;
  Handles: array[0..99] of TLHandle;
  Handle: TLHandle;
  Count, I: Integer;
begin
  Result := False;
  if FInLoop then Exit;
  Count := 0;
  Handle := FRoot;
  while Handle <> nil do
  begin
    Items[Count].events := 0;
    if not Handle.IgnoreRead then
      Items[Count].events := POLL_READ;
    if not Handle.IgnoreWrite then
      Items[Count].events := Items[Count].events or POLL_WRITE;
    if (Items[Count].events <> 0) and not Handle.Dispose then
    begin
      Items[Count].fd := Handle.Handle;
      Items[Count].revents := 0;
      Handles[Count] := Handle;
      Inc(Count);
    end;
    Handle := Handle.Next;
  end;
  if Count = 0 then Exit;
  {$ifdef UNIX}
  if fpPoll(@Items[0], Count, FTimeout) <= 0 then Exit;
  {$else}
  if WSAPoll(@Items[0], Count, FTimeout) <= 0 then Exit;
  {$endif}
  Result := True;
  FInLoop := True;
  try
    for I := 0 to Count - 1 do
    begin
      Handle := Handles[I];
      if Items[I].revents = 0 then Continue;
      if (Items[I].revents and not POLL_READ <> 0) and not Handle.Dispose and
        not Handle.IgnoreWrite and Assigned(Handle.OnWrite) then
        Handle.OnWrite(Handle);
      if (Items[I].revents and not POLL_WRITE <> 0) and not Handle.Dispose and
        not Handle.IgnoreRead and Assigned(Handle.OnRead) then
        Handle.OnRead(Handle);
      if Handle.Dispose then
        AddForFree(Handle);
    end;
  finally
    FInLoop := False;
    FreeHandles;
  end;
end;

function TSlowSocket.DoSend(const Data; const Size: Integer): Integer;
begin
  if Size > 16384 then
    Result := inherited DoSend(Data, 16384)
  else
    Result := inherited DoSend(Data, Size);
end;

function TLostSocket.DoSend(const Data; const Size: Integer): Integer;
begin
  {$ifdef UNIX}
  fpSetErrno(ESysEHOSTUNREACH);
  {$else}
  WSASetLastError(WSAEHOSTUNREACH);
  {$endif}
  Result := -1;
end;

{$ifdef WINDOWS}
function TResetSocket.DoGet(out Data; const Size: Integer): Integer;
begin
  Result := -1;
  if UserData = nil then
    WSASetLastError(WSAECONNRESET)
  else
    Result := inherited DoGet(Data, Size);
  UserData := Pointer(1);
end;
{$endif}

procedure TOpenTcp.AcceptNobody;
begin
  AcceptAction(Iterator);
end;

destructor TBadHandle.Destroy;
begin
  inherited Destroy;
  raise Exception.Create('bad handle');
end;

{ TEvents }

procedure TEvents.Act(Event: TWhat; Socket: TLSocket);
var
  Connection: TLConnection;
begin
  if What <> Event then Exit;
  if Victim <> nil then
  begin
    Connection := Victim;
    Victim := nil;
    if Connection = Client then
      Client := nil;
    if Connection = Server then
      Server := nil;
    if Connection = Talker then
      Talker := nil;
    Connection.Free;
  end;
  if FreeSocket then
    Socket.Free;
  if Close then
    Socket.Disconnect(True);
  if Again then
  begin
    Again := False;
    Client.Connect(Host, Port);
  end;
  if Fail then
  begin
    Fail := False;
    raise Exception.Create('wanted');
  end;
end;

procedure TEvents.Connect(Socket: TLSocket);
begin
  Inc(Connected);
  Act(evConnect, Socket);
end;

procedure TEvents.Accept(Socket: TLSocket);
begin
  Inc(Accepted);
  Act(evAccept, Socket);
end;

procedure TEvents.Receive(Socket: TLSocket);
var
  Part: string;
begin
  Inc(Received);
  if Socket.GetMessage(Part) > 0 then
    Text := Text + Part;
  Act(evReceive, Socket);
end;

procedure TEvents.CanSend(Socket: TLSocket);
begin
  Inc(Spaces);
  Act(evCanSend, Socket);
end;

procedure TEvents.Disconnect(Socket: TLSocket);
begin
  Inc(Gone);
  Act(evDisconnect, Socket);
end;

procedure TEvents.ErrorCame(const Msg: string; Socket: TLSocket);
begin
  Inc(Errors);
  Error := Msg;
  Act(evError, Socket);
end;

procedure TEvents.EventerError(const Msg: string; Sender: TLEventer);
begin
  Inc(Errors);
  Error := Msg;
end;

procedure TEvents.HandleException(Sender: TObject; E: Exception);
begin
  Inc(Raised);
  Error := E.Message;
end;

procedure TEvents.Use(Connection: TLConnection);
begin
  Connection.Eventer := Eventer;
  Connection.OnReceive := Receive;
  Connection.OnCanSend := CanSend;
  Connection.OnDisconnect := Disconnect;
  Connection.OnError := ErrorCame;
  if Connection is TLTcp then
  begin
    TLTcp(Connection).OnConnect := Connect;
    TLTcp(Connection).OnAccept := Accept;
  end;
end;

{$if defined(WITH_VCL) and not defined(WINDOWS)}
var
  { The timer of the last turn, and when it fires }
  LastTimer: TObject;
  NextTimer: QWord;

{ Nobody fires the timers without a screen. The eventer has only one at a time. }
procedure FireTimers;
var
  Timer: THeadlessTimer;
begin
  Timer := nil;
  if Headless.Timers.Count > 0 then
    Timer := THeadlessTimer(Headless.Timers[0]);
  if Timer <> LastTimer then
  begin
    LastTimer := Timer;
    if Timer <> nil then
      NextTimer := GetTickCount64 + Timer.Interval;
  end
  else if (Timer <> nil) and (GetTickCount64 >= NextTimer) then
  begin
    LastTimer := nil;
    Timer.Method();
  end;
end;
{$endif}

{ One turn of the event loop. An exception of a handler comes to Events.Raised. }
procedure Step(Timeout: Integer = 10);
var
  Connection: TLConnection;
begin
  {$ifdef WITH_VCL}
  if Eventer = VclEventer then
  begin
    Application.ProcessMessages;
    {$ifndef WINDOWS}
    FireTimers;
    {$endif}
    Sleep(1);
    Exit;
  end;
  {$endif}
  Connection := Server;
  if Connection = nil then
    Connection := Client;
  if Connection = nil then
    Connection := Talker;
  try
    Eventer.Timeout := Timeout;
    if Connection <> nil then
      Connection.CallAction
    else
      Eventer.CallAction;
  except
    on E: Exception do
      Events.HandleException(nil, E);
  end;
end;

procedure WaitFor(var Counter: Integer; Value: Integer; Limit: Integer = 5000);
var
  Start: QWord;
begin
  Start := GetTickCount64;
  while (Counter < Value) and (GetTickCount64 - Start < QWord(Limit)) do
    Step;
end;

{ Until nothing can come anymore that is on its way }
procedure Settle(Time: Integer = 30);
var
  Start: QWord;
begin
  Start := GetTickCount64;
  repeat
    Step;
  until GetTickCount64 - Start >= QWord(Time);
end;

function PortOf(Socket: THandle): Word;
var
  Address: TLSocketAddress;
  Size: TSockLen;
begin
  Size := SizeOf(Address);
  fpGetSockName(Socket, @Address, @Size);
  Result := ntohs(Address.IPv4.sin_port);
end;

function NewServer(const Host: string = '127.0.0.1'): Word;
begin
  Server := TLTcp.Create(nil);
  Events.Use(Server);
  Server.ListenBacklog := 100;
  Check(Server.Listen(0, Host), 'listens');
  Result := PortOf(Server.Iterator.Handle);
end;

procedure NewClient(Port: Word; const Host: string = '127.0.0.1');
begin
  Client := TLTcp.Create(nil);
  Others.Use(Client);
  Check(Client.Connect(Host, Port), 'Connect says that it has begun');
end;

{ Connected with a socket that only the test knows }
function RawClient(Port: Word): THandle;
var
  Address: TLSocketAddress;
begin
  Result := fpSocket(AF_INET, SOCK_STREAM, 0);
  FillChar(Address, SizeOf(Address), 0);
  FillAddressInfo(Address, AF_INET, '127.0.0.1', Port);
  if fpConnect(Result, @Address, SizeOf(Address.IPv4)) <> 0 then
    raise Exception.Create('no connection');
end;

{ The last one has gone, so that it cannot be connected to. }
function ClosedPort: Word;
var
  Socket: THandle;
  Address: TLSocketAddress;
begin
  Socket := fpSocket(AF_INET, SOCK_STREAM, 0);
  FillChar(Address, SizeOf(Address), 0);
  FillAddressInfo(Address, AF_INET, '127.0.0.1', 0);
  fpBind(Socket, @Address, SizeOf(Address.IPv4));
  Result := PortOf(Socket);
  FreeSocket(Socket);
end;

procedure RawSend(Port: Word; const Text: string);
var
  Socket: THandle;
  Address: TLSocketAddress;
begin
  Socket := fpSocket(AF_INET, SOCK_DGRAM, 0);
  FillChar(Address, SizeOf(Address), 0);
  FillAddressInfo(Address, AF_INET, '127.0.0.1', Port);
  fpSendTo(Socket, PChar(Text), Length(Text), 0, @Address, SizeOf(Address.IPv4));
  FreeSocket(Socket);
end;

procedure ShowName(const Name: string);
begin
  WriteLn(Name);
  Flush(Output);
end;

{ Runs the test with a new eventer of each kind. }
procedure RunAll(const Name: string; Test: TProcedure);
const
  Count = {$ifdef WITH_VCL}3{$else}2{$endif};
var
  I: Integer;
begin
  for I := 0 to Count do
  begin
    Kind := nil;
    case I of
      0: Kind := BestEventerClass;
      1: Kind := TLSelectEventer;
      2: Kind := TOtherEventer;
      {$ifdef WITH_VCL}
      3: Kind := TLVclEventer;
      {$endif}
    end;
    CurrentTest := Name + ', ' + Kind.ClassName;
    if (Only <> '') and (Pos(Only, CurrentTest) = 0) then Continue;
    if Only <> '' then
      ShowName(CurrentTest);
    {$ifdef WITH_VCL}
    if Kind = TLVclEventer then
      Eventer := VclEventer
    else
    {$endif}
      Eventer := Kind.Create;
    Events := TEvents.Create;
    Others := TEvents.Create;
    Eventer.OnError := Events.EventerError;
    {$ifdef WITH_VCL}
    Application.OnException := Events.HandleException;
    {$endif}
    Server := nil;
    Client := nil;
    Talker := nil;
    try
      try
        Test;
      except
        on E: Exception do
          Check(False, E.ClassName + ': ' + E.Message);
      end;
    finally
      FreeAndNil(Client);
      FreeAndNil(Server);
      FreeAndNil(Talker);
      Step(0);
      CheckEquals(0, Eventer.Count, 'no socket is left');
      Eventer.OnError := nil;
      {$ifdef WITH_VCL}
      if Eventer <> VclEventer then
      {$endif}
        Eventer.DeleteRef;
      Eventer := nil;
      Events.Free;
      Others.Free;
    end;
  end;
end;

procedure RunOne(const Name: string; Test: TProcedure);
begin
  if (Only <> '') and (Pos(Only, Name) = 0) then Exit;
  if Only <> '' then
    ShowName(Name);
  Run(Name, Test);
end;

{ ---- Sending ---- }

{ Send has taken only a part. The program waits for OnCanSend, as README.md says. }
procedure TestPart;
const
  Size = 32 * 1024 * 1024;
var
  Raw: THandle;
  Text: string;
  Sent, Count, Got, I: Integer;
begin
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 1);
  Settle;
  SetLength(Text, Size);
  Sent := Server.Socks[1].Send(Text[1], Size);
  Check(Sent > 0, 'something is sent');
  if Sent < Size then { Windows may take it all. }
  begin
    Settle;
    CheckEquals(0, Events.Spaces, 'there is no space yet');
    Got := 0;
    while Got < Sent do
    begin
      Count := fpRecv(Raw, @Text[1], Size, 0);
      if Count <= 0 then Break;
      Inc(Got, Count);
      Step(0);
    end;
    WaitFor(Events.Spaces, 1);
    Settle;
    CheckEquals(1, Events.Spaces, 'there is space again');
  end;
  CheckEquals(0, Events.Errors, 'no errors');
  { Those who go on until nothing is taken, and have no OnCanSend, hear nothing of it. }
  Server.OnCanSend := nil;
  I := 0;
  repeat
    Count := Server.Socks[1].Send(Text[1], Size);
    Inc(I);
  until (Count <= 0) or (I = 100);
  CheckEquals(0, Events.Errors, 'no errors either');
  FreeSocket(Raw);
end;

{ TLS takes one record of a longer text, and the system has space for more all the time. }
procedure TestRecord;
var
  Raw: THandle;
  Text: string;
  Sent: Integer;
begin
  Server := TLTcp.Create(nil);
  Events.Use(Server);
  Server.SocketClass := TSlowSocket;
  Check(Server.Listen(0, '127.0.0.1'), 'listens');
  Raw := RawClient(PortOf(Server.Iterator.Handle));
  WaitFor(Events.Accepted, 1);
  Settle;
  SetLength(Text, 40000);
  Sent := Server.Socks[1].Send(Text[1], 40000);
  CheckEquals(16384, Sent, 'one record');
  WaitFor(Events.Spaces, 1);
  CheckEquals(1, Events.Spaces, 'and the next one can come');
  CheckEquals(16384, Server.Socks[1].Send(Text[1], 40000 - Sent), 'the second');
  CheckEquals(40000 - 2 * 16384, Server.Socks[1].Send(Text[1], 40000 - 2 * 16384), 'the rest');
  Settle;
  CheckEquals(1, Events.Spaces, 'nobody waits for space anymore');
  FreeSocket(Raw);
end;

procedure TestTooEarly;
begin
  NewClient(NewServer);
  CheckEquals(0, Client.SendMessage('early'), 'not connected yet');
  CheckEquals(1, Others.Errors, 'one error');
  Check(Client.Connecting, 'it still connects');
  WaitFor(Others.Connected, 1);
  CheckEquals(1, Others.Connected, 'and is connected');
  CheckEquals(4, Client.SendMessage('late'), 'now it is sent');
  WaitFor(Events.Received, 1);
  CheckEquals('late', Events.Text, 'the text');
  CheckEquals(1, Others.Errors, 'still one error');
end;

{ ---- Exceptions and signals ---- }

{ The others that have connected at the same time still hear of it. }
procedure TestException;
var
  Clients: array[0..4] of TLTcp;
  I: Integer;
  Port: Word;
begin
  Port := NewServer;
  for I := 0 to High(Clients) do
  begin
    Clients[I] := TLTcp.Create(nil);
    Others.Use(Clients[I]);
    Clients[I].Connect('127.0.0.1', Port);
  end;
  Others.What := evConnect;
  Others.Fail := True;
  Sleep(50);
  WaitFor(Others.Connected, 5);
  CheckEquals(1, Events.Raised, 'an exception');
  CheckEquals(5, Others.Connected, 'all have connected');
  CheckEquals('wanted', Events.Error, 'its text');
  { The one that has closed the socket before }
  WaitFor(Events.Accepted, 5);
  Events.What := evReceive;
  Events.Fail := True;
  FreeAndNil(Clients[0]);
  WaitFor(Events.Gone, 1);
  CheckEquals(2, Events.Raised, 'another one');
  CheckEquals(1, Events.Gone, 'the end of the connection is not forgotten');
  Clients[1].SendMessage('x');
  WaitFor(Events.Received, 2);
  CheckEquals('x', Events.Text, 'reading goes on');
  for I := 1 to High(Clients) do
    Clients[I].Free;
  WaitFor(Events.Gone, 5);
  CheckEquals(5, Events.Gone, 'all have gone');
end;

{$ifdef UNIX}
var
  Signals: Integer;

procedure CountSignal(Signal: cint); cdecl;
begin
  Inc(Signals);
end;

function Ring(Data: Pointer): PtrInt;
begin
  Sleep(50);
  fpKill(fpGetPid, SIGUSR2);
  Result := 0;
end;

procedure TestSignal;
var
  Id: TThreadID;
begin
  if not Threads then Exit;
  Signals := 0;
  fpSignal(SIGUSR2, SignalHandler(@CountSignal));
  NewServer;
  BeginThread(@Ring, nil, Id);
  Step(300);
  WaitFor(Signals, 1);
  Settle;
  CheckEquals(1, Signals, 'the signal has come');
  fpSignal(SIGUSR2, SignalHandler(SIG_DFL));
  CheckEquals(0, Events.Errors, 'a signal is no error: ' + Events.Error);
end;
{$endif}

{ ---- Accepting ---- }

procedure TestNobody;
var
  Tcp: TOpenTcp;
begin
  Tcp := TOpenTcp.Create(nil);
  Server := Tcp;
  Events.Use(Tcp);
  Check(Tcp.Listen(0, '127.0.0.1'), 'listens');
  Step;
  Tcp.AcceptNobody;
  CheckEquals(0, Events.Errors, 'nobody is there, which is no error: ' + Events.Error);
  CheckEquals(1, Tcp.Count, 'the number of sockets');
end;

{$ifdef UNIX}
procedure TestNoDescriptors;
const
  RLIMIT_NOFILE = {$ifdef LINUX}7{$else}8{$endif};
var
  Before, Limit: TRLimit;
  Waste: array of cint;
  First, Raw: THandle;
  Port: Word;
  Start: QWord;
  Turns: Integer;

  procedure Fill;
  begin
    repeat
      SetLength(Waste, Length(Waste) + 1);
      Waste[High(Waste)] := fpOpen('/dev/null', O_RDONLY);
    until Waste[High(Waste)] < 0;
    SetLength(Waste, Length(Waste) - 1);
  end;

begin
  Port := NewServer;
  First := RawClient(Port);
  WaitFor(Events.Accepted, 1);
  Raw := RawClient(Port);
  fpGetRLimit(RLIMIT_NOFILE, @Before);
  Limit := Before;
  Limit.rlim_cur := 200;
  fpSetRLimit(RLIMIT_NOFILE, @Limit);
  Waste := nil;
  try
    Fill;
    Start := GetTickCount64;
    Turns := 0;
    while (GetTickCount64 - Start < 250) and (Turns < 100000) do
    begin
      Step;
      Inc(Turns);
    end;
    CheckEquals(1, Events.Errors, 'one error');
    CheckHas('accept', Events.Error, 'the error');
    Check(Turns < 400, 'it does not run in circles: ' + IntToStr(Turns));
    CheckEquals(2, Server.Count, 'the number of sockets');
    { A connection that ends makes room, and the next one comes at once. }
    FreeSocket(First);
    Fill;
    Start := GetTickCount64;
    WaitFor(Events.Accepted, 2);
    CheckEquals(2, Events.Accepted, 'there is room for the one that waits');
    FreeSocket(Raw);
    WaitFor(Events.Gone, 2);
    CheckEquals(2, Events.Gone, 'both have gone');
    { It also goes on when somebody else makes room. }
    Raw := fpSocket(AF_INET, SOCK_STREAM, 0);
    FreeSocket(Raw);
    FreeSocket(Waste[0]);
    Waste[0] := -1;
    Raw := RawClient(Port);
    Fill;
    Events.Errors := 0;
    Settle(250);
    CheckEquals(1, Events.Errors, 'again one error');
    FreeSocket(Waste[1]);
    Waste[1] := -1;
    WaitFor(Events.Accepted, 3);
    CheckEquals(3, Events.Accepted, 'accepted after a while');
    FreeSocket(Raw);
    WaitFor(Events.Gone, 3);
    CheckEquals(1, Server.Count, 'only the server is left');
  finally
    for Turns := 0 to High(Waste) do
      if Waste[Turns] >= 0 then
        fpClose(Waste[Turns]);
    fpSetRLimit(RLIMIT_NOFILE, @Before);
  end;
end;
{$endif}

{ ---- The end of a connection ---- }

procedure TestClosedElsewhere;
var
  Raw, Raw2: THandle;
  Port: Word;
begin
  Port := NewServer;
  Raw := RawClient(Port);
  Raw2 := RawClient(Port);
  WaitFor(Events.Accepted, 2);
  CheckEquals(3, Eventer.Count, 'three sockets');
  Server.Socks[1].Disconnect(True);
  { It may be that nothing happens for a long time. }
  Step;
  Step;
  CheckEquals(2, Eventer.Count, 'the closed one is freed');
  CheckEquals(2, Server.Count, 'and nobody counts it');
  CheckEquals(0, Events.Gone, 'the program has closed it itself');
  CheckEquals(0, Events.Errors, 'no errors');
  Server.Disconnect;
  CheckEquals(0, Server.Count, 'nothing is left');
  Step;
  CheckEquals(0, Eventer.Count, 'not in the eventer either');
  FreeSocket(Raw);
  FreeSocket(Raw2);
end;

{ The other end has gone, and the program finds out when it sends something. }
procedure TestLostWrite;
var
  Raw: THandle;
  I: Integer;
  Linger: array[0..1] of {$ifdef UNIX}LongInt{$else}Word{$endif};
begin
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 1);
  Settle;
  Linger[0] := 1;
  Linger[1] := 0;
  fpSetSockOpt(Raw, SOL_SOCKET, SO_LINGER, @Linger, SizeOf(Linger));
  FreeSocket(Raw);
  I := 0;
  while (Events.Errors = 0) and (I < 1000) do
  begin
    Server.SendMessage('is somebody there?');
    Inc(I);
    if I > 5 then
      Sleep(1);
  end;
  CheckEquals(1, Events.Errors, 'an error');
  CheckEquals(0, Events.Gone, 'OnDisconnect comes only from the event loop');
  Step;
  Step;
  CheckEquals(1, Events.Gone, 'OnDisconnect');
  CheckEquals(1, Server.Count, 'the socket is freed');
  CheckEquals(1, Eventer.Count, 'also in the eventer');
  Settle;
  CheckEquals(1, Events.Gone, 'and only once');
end;

{ It comes once as well when the program closes the socket in OnError. }
procedure TestLostAndClosed;
begin
  Events.What := evError;
  Events.Close := True;
  TestLostWrite;
end;

{ But not to somebody who has freed the socket }
procedure TestLostAndFreed;
var
  Raw: THandle;
  I: Integer;
begin
  Events.What := evError;
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 1);
  FreeSocket(Raw);
  I := 0;
  while (Events.Errors = 0) and (I < 1000) do
  begin
    Server.SendMessage('is somebody there?');
    Inc(I);
    if I > 5 then
      Sleep(1);
  end;
  Server.Socks[1].Free;
  Settle;
  CheckEquals(0, Events.Gone, 'no OnDisconnect');
  CheckEquals(1, Server.Count, 'the socket is freed');
end;

{ Disconnect(False) waits for the other end. The connection may be freed meanwhile. }
procedure TestSoft;
var
  Raw: THandle;
begin
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 1);
  Server.Disconnect(False);
  CheckEquals(0, Server.Count, 'the list is empty');
  Step;
  Step;
  CheckEquals(1, Eventer.Count, 'one still waits');
  FreeSocket(Raw);
  WaitFor(Events.Gone, 1);
  Step;
  CheckEquals(1, Events.Gone, 'it has gone');
  CheckEquals(0, Server.Count, 'the list is still empty');
  Server.Free;
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 2);
  Server.Disconnect(False);
  FreeAndNil(Server);
  FreeSocket(Raw);
  Settle;
  CheckEquals(1, Events.Gone, 'nobody hears of it anymore');
end;

procedure TestEmpty;
var
  Tcp: TLTcp;
  Socket: TLSocket;
begin
  Tcp := TLTcp.Create(nil);
  try
    Socket := Tcp.Socks[0];
    Check(Socket = nil, 'there is no socket');
    Check(not Tcp.IterNext, 'nor a next one');
    Check(not Tcp.Connect(Nobody, 1, Nobody) or True, 'no crash');
  finally
    Tcp.Free;
  end;
end;

{ ---- Freeing in events ---- }

{ The eventer belongs to the connection that goes away, or others use it as well. }
procedure FreeIn(Event: TWhat; Own: Boolean);
var
  Port: Word;
  Raw: THandle;
  Start: QWord;
  Names: string;
  Peer: TLTcp;
  Heard: TEvents;
begin
  Names := 'event ' + IntToStr(Ord(Event)) + ', own eventer ' + IntToStr(Ord(Own));
  Raw := THandle(-1);
  Peer := nil;
  Heard := TEvents.Create;
  try
    Peer := TLTcp.Create(nil);
    Heard.Use(Peer);
    if Event in [evConnect, evError] then
    begin
      if Own then
      begin
        Peer.Eventer := Kind.Create;
        Peer.Eventer.DeleteRef;
      end;
      Port := ClosedPort;
      if Event = evConnect then
        Port := NewServer;
      Peer.Connect('127.0.0.1', Port);
    end
    else
    begin
      if Own then
      begin
        Peer.Eventer := Kind.Create;
        Peer.Eventer.DeleteRef;
      end;
      Peer.Listen(0, '127.0.0.1');
      Raw := RawClient(PortOf(Peer.Iterator.Handle));
    end;
    Heard.What := Event;
    Heard.Victim := Peer;
    Start := GetTickCount64;
    while (Heard.Victim <> nil) and (GetTickCount64 - Start < 5000) do
    begin
      if not Own then
        Step
      else
      begin
        Peer.Timeout := 10;
        Peer.CallAction;
      end;
      if Heard.Accepted = 1 then
      begin
        Inc(Heard.Accepted);
        case Event of
          evReceive: fpSend(Raw, PChar('abc'), 3, 0);
          evCanSend: Peer.Socks[1].IgnoreWrite := False;
          evDisconnect: FreeSocket(Raw);
        end;
      end;
    end;
    Check(Heard.Victim = nil, Names + ': it has come');
  finally
    Heard.Victim.Free;
    Heard.Destroy;
    if (Raw <> THandle(-1)) and (Event <> evDisconnect) then
      FreeSocket(Raw);
  end;
  Settle(20);
  FreeAndNil(Server);
end;

procedure TestFree;
var
  Event: TWhat;
begin
  for Event := evConnect to evError do
  begin
    FreeIn(Event, False);
    {$ifdef WITH_VCL}
    if Kind <> TLVclEventer then
    {$endif}
      FreeIn(Event, True);
  end;
end;

{ In the OnDisconnect that comes after a failed Send }
procedure TestFreeLost;
var
  Raw: THandle;
  I: Integer;
begin
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 1);
  FreeSocket(Raw);
  Events.What := evDisconnect;
  Events.Victim := Server;
  I := 0;
  while (Events.Errors = 0) and (I < 1000) do
  begin
    Server.SendMessage('is somebody there?');
    Inc(I);
    if I > 5 then
      Sleep(1);
  end;
  WaitFor(Events.Gone, 1);
  Check(Server = nil, 'it is freed');
  Settle(20);
end;

{ The socket alone }
procedure TestFreeSocket;
var
  Raw: THandle;
begin
  Raw := RawClient(NewServer);
  WaitFor(Events.Accepted, 1);
  Events.What := evReceive;
  Events.FreeSocket := True;
  fpSend(Raw, PChar('abc'), 3, 0);
  WaitFor(Events.Received, 1);
  Settle(20);
  CheckEquals(1, Server.Count, 'it has gone');
  CheckEquals(1, Eventer.Count, 'also in the eventer');
  CheckEquals(0, Events.Gone, 'without OnDisconnect');
  FreeSocket(Raw);
end;

procedure TestReconnect;
var
  Port: Word;
begin
  Port := NewServer;
  Others.What := evError;
  Others.Again := True;
  Others.Host := '127.0.0.1';
  Others.Port := Port;
  NewClient(ClosedPort);
  WaitFor(Others.Connected, 1, 10000);
  CheckEquals(1, Others.Errors, 'refused once');
  CheckEquals(1, Others.Connected, 'and then connected');
  CheckEquals(1, Client.Count, 'one socket');
  Settle;
  Check(Client.Connected, 'it stays so');
  { In OnDisconnect }
  Others.What := evDisconnect;
  Others.Again := True;
  Server.Socks[1].Disconnect(True);
  WaitFor(Others.Connected, 2);
  CheckEquals(2, Others.Connected, 'connected again');
  Settle;
  Check(Client.Connected, 'and it stays so');
  CheckEquals(1, Client.Count, 'still one socket');
end;

{ ---- UDP ---- }

function NewTalker: Word;
begin
  Talker := TLUdp.Create(nil);
  Events.Use(Talker);
  Check(Talker.Listen(0, '127.0.0.1'), 'listens');
  Result := PortOf(Talker.Iterator.Handle);
  Settle;
end;

procedure TestUdpEmpty;
var
  Port: Word;
begin
  Port := NewTalker;
  RawSend(Port, '');
  WaitFor(Events.Received, 1);
  CheckEquals(1, Events.Received, 'an empty datagram comes');
  CheckEquals(0, Events.Errors, 'without an error: ' + Events.Error);
  Check(Talker.Connected, 'and the socket is still there');
  RawSend(Port, 'abc');
  WaitFor(Events.Received, 2);
  CheckEquals('abc', Events.Text, 'the next one');
  CheckEquals(1, Eventer.Count, 'one socket');
end;

{ More than the program has room for }
procedure TestUdpLong;
var
  Port: Word;
  Buffer: array[0..9] of AnsiChar;
  Count: Integer;
begin
  Port := NewTalker;
  RawSend(Port, 'abc');
  WaitFor(Events.Received, 1);
  RawSend(Port, '0123456789abcdef');
  Sleep(20);
  Buffer := '';
  Count := Talker.Get(Buffer, 10);
  CheckEquals(10, Count, 'the first part');
  Check(Copy(Buffer, 1, 10) = '0123456789', 'what it is');
  CheckEquals(0, Events.Errors, 'no errors: ' + Events.Error);
  RawSend(Port, 'def');
  WaitFor(Events.Received, 2);
  CheckEquals('abcdef', Events.Text, 'the next one');
end;

procedure TestUdpNobody;
var
  Port: Word;
begin
  Port := NewTalker;
  Talker.SendMessage('hello', '127.0.0.1:' + IntToStr(ClosedPort));
  Settle;
  RawSend(Port, 'abc');
  Settle;
  CheckEquals('abc', Events.Text, 'others are still heard');
  CheckEquals(0, Events.Errors, 'no errors: ' + Events.Error);
  Check(Talker.Connected, 'the socket is still there');
end;

procedure TestUdpLost;
begin
  Talker := TLUdp.Create(nil);
  Talker.SocketClass := TLostSocket;
  Events.Use(Talker);
  Talker.Listen(0, '127.0.0.1');
  CheckEquals(0, Talker.SendMessage('abc', '127.0.0.1:9'), 'nothing is sent');
  CheckEquals(1, Events.Errors, 'an error');
  Settle;
  Check(Talker.Connected, 'others can still be reached');
  RawSend(PortOf(Talker.Iterator.Handle), 'abc');
  WaitFor(Events.Received, 1);
  CheckEquals('abc', Events.Text, 'and heard');
end;

{$ifdef WINDOWS}
procedure TestUdpReset;
begin
  Talker := TLUdp.Create(nil);
  Talker.SocketClass := TResetSocket;
  Events.Use(Talker);
  Talker.Listen(0, '127.0.0.1');
  RawSend(PortOf(Talker.Iterator.Handle), 'abc');
  WaitFor(Events.Received, 2);
  CheckEquals('abc', Events.Text, 'the text');
  CheckEquals(0, Events.Errors, 'no errors: ' + Events.Error);
  Check(Talker.Connected, 'the socket is still there');
end;
{$endif}

type
  { Listens again when something is wrong }
  TAgain = class
  public
    Errors: Integer;
    procedure Error(const Text: string; Socket: TLSocket);
  end;

procedure TAgain.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  if Errors = 1 then
    Check(Talker.Listen(0, '127.0.0.1'), 'listens in OnError');
end;

procedure TestUdpAgain;
var
  Again: TAgain;
  Text: string;
  Start: QWord;
begin
  Talker := TLUdp.Create(nil);
  Again := TAgain.Create;
  try
    Events.Use(Talker);
    Talker.OnError := Again.Error;
    Talker.Listen(0, '127.0.0.1');
    RawSend(PortOf(Talker.Iterator.Handle), 'first ');
    WaitFor(Events.Received, 1);
    { Something is wrong with the socket. }
    FreeSocket(Talker.Iterator.Handle);
    Talker.GetMessage(Text);
    Check(Again.Errors >= 1, 'an error');
    Settle;
    Check(Talker.Connected, 'there is a new socket');
    if Talker.Connected then
    begin
      RawSend(PortOf(Talker.Iterator.Handle), 'abc');
      WaitFor(Events.Received, 2);
      CheckEquals('first abc', Events.Text, 'that works');
    end;
    CheckEquals(1, Eventer.Count, 'and only this one');
    { Now nobody does something about it. }
    Again.Errors := 1;
    if Talker.Connected then
      FreeSocket(Talker.Iterator.Handle);
    Talker.GetMessage(Text);
    Settle;
    Check(Talker.Iterator = nil, 'the socket has gone');
    CheckEquals(0, Talker.SendMessage('abc'), 'nothing to send with');
    Check(Talker.Listen(0, '127.0.0.1'), 'it can be used again');
  finally
    FreeAndNil(Talker);
    Again.Free;
  end;
  { Freed in its own event }
  Talker := TLUdp.Create(nil);
  Events.Use(Talker);
  Talker.Listen(0, '127.0.0.1');
  Events.What := evReceive;
  Events.Victim := Talker;
  RawSend(PortOf(Talker.Iterator.Handle), 'abc');
  Start := GetTickCount64;
  while (Events.Victim <> nil) and (GetTickCount64 - Start < 3000) do
    Step;
  Check(Events.Victim = nil, 'freed in OnReceive');
  Settle(20);
end;

{ ---- Names ---- }

{ The same IPv6 address. Its text is not always the same, for example ::1 and ::0001. }
procedure Same(const Expected, Actual, What: string);
var
  A, B: in6_addr;
begin
  A := StrToNetAddr6(Expected);
  B := StrToNetAddr6(Actual);
  if (Actual <> '') and CompareMem(@A, @B, SizeOf(A)) then
    Check(True, What)
  else
    CheckEquals(Expected, Actual, What);
end;

{$ifdef UNIX}
{ A name server that does not answer. Each name takes three times as long. }
procedure NoAnswer(Time: Integer);
begin
  SetLength(DNSServers, 1);
  DNSServers[0] := Sockets.StrToNetAddr('127.0.0.1');
  TimeOutS := 0;
  TimeOutMS := Time;
end;
{$endif}

{ Nobody is asked. }
procedure TestAddresses;

  procedure Expect(Net: Integer; const Address, Wanted: string);
  var
    Info: TLSocketAddress;
    Got: string;
    Start: QWord;
  begin
    FillChar(Info, SizeOf(Info), 0);
    Start := GetTickCount64;
    FillAddressInfo(Info, Net, Address, 80);
    if Net = LAF_INET then
      Got := Sockets.NetAddrToStr(Info.IPv4.sin_addr)
    else
      Got := NetAddrToStr6(Info.IPv6.sin6_addr);
    if Net = LAF_INET6 then
      Same(Wanted, Got, '"' + Address + '"')
    else
      CheckEquals(Wanted, Got, '"' + Address + '"');
    Check(GetTickCount64 - Start < 500, '"' + Address + '": nobody is asked');
  end;

begin
  {$ifdef UNIX}
  NoAnswer(250);
  {$endif}
  Expect(LAF_INET, '1.2.3.4', '1.2.3.4');
  Expect(LAF_INET, LADDR_BR, LADDR_BR);
  Expect(LAF_INET, LADDR_ANY, '0.0.0.0');
  Expect(LAF_INET, '', '0.0.0.0');
  Expect(LAF_INET, '::', '0.0.0.0');
  Expect(LAF_INET, LADDR6_LO, '0.0.0.0');
  Expect(LAF_INET6, '1:2::3', '1:2::3');
  Expect(LAF_INET6, LADDR6_LO, '::1');
  Expect(LAF_INET6, LADDR6_ANY, '::');
  Expect(LAF_INET6, '::', '::');
  Expect(LAF_INET6, LADDR_ANY, '::');
  Expect(LAF_INET6, LADDR_BR, '::');
  Expect(LAF_INET6, '', '::');
  Expect(LAF_INET6, '1:2:3', '::');
  {$ifdef UNIX} { Windows knows it only when it has IPv6. }
  Expect(LAF_INET6, 'localhost', '::1');
  {$endif}
  Expect(LAF_INET6, '1.2.3.4', '::ffff:1.2.3.4');
  {$ifdef UNIX}
  DNSServers := nil;
  {$endif}
end;

function HasIPv6: Boolean;
var
  Socket: THandle;
  Address: TLSocketAddress;
begin
  Socket := fpSocket(AF_INET6, SOCK_STREAM, 0);
  FillChar(Address, SizeOf(Address), 0);
  FillAddressInfo(Address, AF_INET6, LADDR6_LO, 0);
  Result := (Socket <> THandle(-1)) and
    (fpBind(Socket, @Address, SizeOf(Address.IPv6)) = 0);
  if Socket <> THandle(-1) then
    FreeSocket(Socket);
end;

procedure TestIPv6;
var
  Port: Word;
  Start: QWord;
begin
  if not HasIPv6 then Exit;
  Start := GetTickCount64;
  Server := TLTcp.Create(nil);
  Server.SocketNet := LAF_INET6;
  Events.Use(Server);
  Check(Server.Listen(0), 'listens everywhere');
  Port := Server.Iterator.LocalPort;
  Check(Port > 0, 'the port');
  Client := TLTcp.Create(nil);
  Client.SocketNet := LAF_INET6;
  Others.Use(Client);
  Check(Client.Connect(LADDR6_LO, Port), 'connects');
  WaitFor(Others.Connected, 1);
  WaitFor(Events.Accepted, 1);
  CheckEquals(1, Others.Connected, 'connected');
  Check(GetTickCount64 - Start < 1500, 'nobody is asked');
  Same('::1', Client.Iterator.PeerAddress, 'the other end');
  Same('::1', Client.Iterator.LocalAddress, 'this end');
  CheckEquals(Port, Client.Iterator.PeerPort, 'its port');
  CheckEquals(Client.Iterator.LocalPort, Server.Socks[1].PeerPort, 'the port seen from there');
  Same('::1', Server.Socks[1].PeerAddress, 'the address seen from there');
end;

procedure TestEnds;
var
  Port: Word;
begin
  Port := NewServer;
  NewClient(Port);
  WaitFor(Others.Connected, 1);
  WaitFor(Events.Accepted, 1);
  CheckEquals(Port, Server.Iterator.LocalPort, 'the port that was free');
  CheckEquals(Port, Client.Iterator.PeerPort, 'the port of the other end');
  CheckEquals(PortOf(Client.Iterator.Handle), Client.Iterator.LocalPort, 'the own port');
  CheckEquals(PortOf(Client.Iterator.Handle), Server.Socks[1].PeerPort, 'the same from there');
  CheckEquals(Port, Server.Socks[1].LocalPort, 'an accepted one');
  CheckEquals('127.0.0.1', Client.Iterator.LocalAddress, 'this end');
  CheckEquals('127.0.0.1', Client.Iterator.PeerAddress, 'the other end');
  Client.Iterator.SetState(ssNoDelay);
  Check(ssNoDelay in Client.Iterator.SocketState, 'sends at once');
  CheckEquals(0, Others.Errors, 'no errors');
end;

{ Nobody can be asked, so each name is unknown at once. }
procedure TestUnknown;
var
  Udp: TLUdp;
begin
  Client := TLTcp.Create(nil);
  Others.Use(Client);
  if Threads then
  begin
    Check(Client.Connect(Nobody, 80), 'Connect says that it has begun');
    Check(Client.Connecting, 'it connects');
    Check(not Client.Connected, 'and is not connected');
    CheckEquals(1, Client.Count, 'one socket');
  end
  else
    Check(not Client.Connect(Nobody, 80), 'Connect finds nobody');
  WaitFor(Others.Errors, 1);
  CheckEquals(1, Others.Errors, 'one error');
  CheckHas(Nobody, Others.Error, 'its text');
  Check(not Client.Connecting, 'it does not connect anymore');
  CheckEquals(0, Client.Count, 'no socket');
  Check(Client.Iterator = nil, 'really not');
  Settle;
  CheckEquals(1, Others.Errors, 'still one error');
  CheckEquals(0, Others.Connected + Others.Gone, 'nothing else');
  { The address of this end }
  Client.Connect('127.0.0.1', 80, Nobody);
  WaitFor(Others.Errors, 2);
  CheckHas(Nobody, Others.Error, 'the own address');
  CheckEquals(2, Others.Errors, 'a second error');

  Server := TLTcp.Create(nil);
  Events.Use(Server);
  Check(not Server.Listen(0, Nobody), 'nobody can listen there');
  CheckEquals(1, Events.Errors, 'an error');
  CheckHas(Nobody, Events.Error, 'its text');
  CheckEquals(0, Server.Count, 'no server');

  Udp := TLUdp.Create(nil);
  try
    Events.Use(Udp);
    Check(not Udp.Listen(0, Nobody), 'the same with UDP');
    CheckEquals(2, Events.Errors, 'an error');
    Check(not Udp.Connect(Nobody, 1), 'UDP: Connect');
    CheckEquals(3, Events.Errors, 'an error');
    Check(not Udp.Connect('127.0.0.1', 1, Nobody), 'UDP: the own address');
    CheckEquals(4, Events.Errors, 'an error');
    Check(Udp.Iterator = nil, 'UDP: no socket');
    Check(Udp.Listen(0, '127.0.0.1'), 'UDP: listens');
    Events.Error := '';
    CheckEquals(0, Udp.SendMessage('abc', Nobody + ':9'), 'UDP: nothing is sent');
    CheckHas(Nobody, Events.Error, 'UDP: the text');
    CheckEquals(5, Events.Errors, 'an error');
    CheckEquals(3, Udp.SendMessage('abc', '127.0.0.1:' + IntToStr(PortOf(Udp.Iterator.Handle))),
      'UDP: another address');
    WaitFor(Events.Received, 1);
    CheckEquals('abc', Events.Text, 'UDP: the socket is still there');
  finally
    Udp.Free;
  end;
end;

{ Handlers of OnError may do what they want. }
procedure TestUnknownAgain;
var
  Port: Word;
begin
  Port := NewServer;
  Client := TLTcp.Create(nil);
  Others.Use(Client);
  Others.What := evError;
  Others.Again := True;
  Others.Host := 'localhost';
  Others.Port := Port;
  Client.Connect(Nobody, 80);
  WaitFor(Others.Connected, 1);
  CheckEquals(1, Others.Errors, 'one error');
  CheckEquals(1, Others.Connected, 'then connected');
  Check(Client.Connected, 'really');
  Settle;
  Check(Client.Connected, 'it stays so');
  CheckEquals(1, Client.Count, 'one socket');
  { Free }
  Others.Victim := Client;
  Others.Errors := 0;
  Client.Connect(Nobody, 80);
  WaitFor(Others.Errors, 1);
  Check(Client = nil, 'freed');
  Settle(20);
end;

procedure TestName;
var
  Port: Word;
begin
  Port := NewServer;
  NewClient(Port, 'localhost');
  Check(Client.Connecting, 'it connects');
  Check(not Client.Connected, 'and is not connected yet');
  Check(Client.Iterator.Handle <> THandle(-1), 'there is a socket');
  { What is set now holds later. }
  Client.Iterator.SetState(ssNoDelay);
  CheckEquals(0, Client.SendMessage('early'), 'not yet');
  CheckEquals(1, Others.Errors, 'an error');
  Check(Client.Connecting, 'it still connects');
  WaitFor(Others.Connected, 1);
  CheckEquals(1, Others.Connected, 'connected: ' + Others.Error);
  Check(Client.Connected, 'the same');
  Check(ssNoDelay in Client.Iterator.SocketState, 'sends at once');
  CheckEquals('127.0.0.1', Client.Iterator.PeerAddress, 'the address');
  CheckEquals(Port, Client.Iterator.PeerPort, 'the port');
  CheckEquals(5, Client.SendMessage('hello'), 'it is sent');
  WaitFor(Events.Received, 1);
  CheckEquals('hello', Events.Text, 'and comes');
  Server.Socks[1].Disconnect(True);
  WaitFor(Others.Gone, 1);
  CheckEquals(1, Others.Gone, 'the end');
  CheckEquals(0, Client.Count, 'no socket');
  CheckEquals(1, Others.Errors, 'no other errors: ' + Others.Error);
  { Nobody listens there. }
  Client.Connect('localhost', ClosedPort);
  WaitFor(Others.Errors, 2, 10000);
  CheckEquals(2, Others.Errors, 'refused');
  CheckEquals(0, Client.Count, 'no socket');
  { Both ends }
  Check(Client.Connect('localhost', Port, 'localhost'), 'connects');
  WaitFor(Others.Connected, 2);
  CheckEquals(2, Others.Connected, 'connected again');
  CheckEquals('127.0.0.1', Client.Iterator.LocalAddress, 'the own address');
end;

{ Nothing comes from a lookup that nobody needs anymore, and nobody waits for it. }
procedure TestStop;
var
  Port: Word;
  Start, Took: QWord;
  I: Integer;
begin
  Port := NewServer;
  Client := TLTcp.Create(nil);
  Others.Use(Client);
  for I := 1 to 5 do
  begin
    Client.Connect('localhost', Port);
    Client.Disconnect(I < 4);
    CheckEquals(0, Client.Count, 'no socket');
    Check(not Client.Connecting, 'it does not connect');
  end;
  Client.Connect('localhost', Port);
  Client.Iterator.Disconnect(True);
  { The socket goes when the thread is done. }
  Start := GetTickCount64;
  while (Client.Count > 0) and (GetTickCount64 - Start < 5000) do
    Step;
  CheckEquals(0, Client.Count, 'no socket either');
  Client.Connect('localhost', Port);
  Client.Iterator.Free;
  CheckEquals(0, Client.Count, 'nor then');
  Settle;
  CheckEquals(0, Others.Connected + Others.Errors + Others.Gone, 'no events');
  Client.Connect(Nobody, Port);
  Client.Connect('localhost', Port);
  WaitFor(Others.Connected, 1);
  CheckEquals(1, Others.Connected, 'the last one connects');
  if Threads then
    CheckEquals(0, Others.Errors, 'without errors');
  Client.Connect('localhost', Port);
  FreeAndNil(Client);
  Settle;
  CheckEquals(1, Others.Connected, 'nobody is there anymore');

  {$ifdef UNIX}
  if not Threads then Exit;
  NoAnswer(100);
  try
    Client := TLTcp.Create(nil);
    Others.Use(Client);
    Start := GetTickCount64;
    Client.Connect(Nobody, Port);
    Client.Disconnect;
    Client.Connect(Nobody, Port);
    Took := GetTickCount64 - Start;
    Step(0);
    Check(Client.Connecting, 'it still looks');
    Client.Connect('localhost', Port);
    WaitFor(Others.Connected, 2);
    CheckEquals(2, Others.Connected, 'another one does not wait for it');
    Start := GetTickCount64;
    Client.Connect(Nobody, Port);
    FreeAndNil(Client);
    Inc(Took, GetTickCount64 - Start);
    Check(Took < 200, 'nobody waits: ' + IntToStr(Took));
    Settle(400);
    CheckEquals(0, Others.Errors, 'nothing comes');
  finally
    DNSServers := nil;
  end;
  {$endif}
end;

procedure TestManyNames;
var
  Clients: array[0..29] of TLTcp;
  Port: Word;
  I: Integer;
begin
  Port := NewServer;
  for I := 0 to High(Clients) do
  begin
    Clients[I] := TLTcp.Create(nil);
    Others.Use(Clients[I]);
    if I mod 3 = 2 then
      Clients[I].Connect(Nobody, Port)
    else
      Clients[I].Connect('localhost', Port);
  end;
  WaitFor(Others.Connected, 20);
  WaitFor(Others.Errors, 10);
  CheckEquals(20, Others.Connected, 'all that exist');
  CheckEquals(10, Others.Errors, 'all that do not');
  for I := 0 to High(Clients) do
    Clients[I].Free;
  WaitFor(Events.Gone, 20);
end;

{ ---- The rest ---- }

{ The numbers of those that a program would get that this one starts }
function Inherited_: string;
var
  I: Integer;
  {$ifdef WINDOWS}
  Flags: DWord;
  {$endif}
begin
  Result := '';
  for I := 3 to 2000 do
    {$ifdef UNIX}
    if (fpFcntl(I, F_GETFD) and not 1) = 0 then
      if fpFcntl(I, F_GETFD) = 0 then
        Result := Result + IntToStr(I) + ' ';
    {$else}
    if (I mod 4 = 0) and GetHandleInformation(I, Flags) and (Flags and 1 <> 0) then
      Result := Result + IntToStr(I) + ' ';
    {$endif}
end;

procedure TestInherited;
var
  Before: string;
  Port: Word;
  Start: QWord;
  Tcp, Other: TLTcp;
  Heard: TEvents;
begin
  Heard := TEvents.Create;
  Before := Inherited_;
  Tcp := TLTcp.Create(nil);
  Other := TLTcp.Create(nil);
  try
    Tcp.EventerClass := Kind;
    Tcp.OnAccept := Heard.Accept;
    Check(Tcp.Listen(0, '127.0.0.1'), 'listens');
    Port := PortOf(Tcp.Iterator.Handle);
    Other.Eventer := Tcp.Eventer;
    Other.Connect('localhost', Port);
    CheckEquals(Before, Inherited_, 'while it connects');
    Tcp.Timeout := 10;
    Start := GetTickCount64;
    while (Heard.Accepted = 0) and (GetTickCount64 - Start < 5000) do
      Tcp.CallAction;
    CheckEquals(Before, Inherited_, 'when it is connected');
  finally
    Other.Free;
    Tcp.Free;
    Heard.Destroy;
  end;
end;

{ A handle that leaves the eventer in an event belongs to the one who unplugs it. }
type
  TUnplugger = class
  public
    Reads, Writes: Integer;
    procedure Read(Handle: TLHandle);
    procedure Write(Handle: TLHandle);
  end;

procedure TUnplugger.Read(Handle: TLHandle);
begin
  Inc(Reads);
  Handle.Eventer.UnplugHandle(Handle);
end;

procedure TUnplugger.Write(Handle: TLHandle);
begin
  Inc(Writes);
end;

procedure TestUnplug;
var
  Handle: TLHandle;
  Unplugger: TUnplugger;
  Ends: array[0..1] of THandle;
  Sign: Byte;
begin
  {$ifdef WITH_VCL}
  if Kind = TLVclEventer then Exit;
  {$endif}
  MakeSocketPair(Ends[0], Ends[1]);
  Unplugger := TUnplugger.Create;
  Handle := TLHandle.Create;
  Handle.Handle := Ends[0];
  Handle.OnRead := Unplugger.Read;
  Handle.IgnoreWrite := True;
  Eventer.AddHandle(Handle);
  Sign := 1;
  fpSend(Ends[1], @Sign, 1, 0);
  Step;
  Step;
  CheckEquals(1, Unplugger.Reads, 'one event');
  CheckEquals(0, Eventer.Count, 'it has left');
  Check(Handle.Eventer = nil, 'and knows it');
  Handle.OnRead := nil;
  Handle.OnWrite := Unplugger.Write;
  Handle.IgnoreWrite := False;
  Eventer.AddHandle(Handle);
  Step;
  CheckEquals(1, Unplugger.Writes, 'it can come back');
  Handle.Free;
  Unplugger.Free;
  FreeSocket(Ends[0]);
  FreeSocket(Ends[1]);
end;

var
  Freed: Boolean;

function FreeOne(Data: Pointer): PtrInt;
begin
  TLHandle.Create.Free;
  Freed := True;
  Result := 0;
end;

{ An exception in a destructor must not stop the other threads. }
procedure TestLock;
var
  Id: TThreadID;
  Start: QWord;
  Came: Boolean;
  Handle: TLHandle;
begin
  if not Threads then Exit;
  Came := False;
  Handle := TBadHandle.Create;
  try
    Handle.Free;
  except
    Came := True;
    Handle.FreeInstance;
  end;
  Check(Came, 'the exception comes');
  Freed := False;
  BeginThread(@FreeOne, nil, Id);
  Start := GetTickCount64;
  while not Freed and (GetTickCount64 - Start < 2000) do
    Sleep(1);
  Check(Freed, 'others can free handles');
end;

{ ---- TLThreadedEventer ---- }

type
  { Hears what happens in the threads }
  TListener = class
  public
    Reads, Errors, Bytes, Gone: LongInt;
    Error: string;
    Bad: TLHandle;
    Tcp: TLTcp;
    procedure Read(Handle: TLHandle);
    procedure ErrorCame(const Msg: string; Sender: TLEventer);
    procedure Receive(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
    procedure Wait(var Counter: LongInt; Value: Integer);
  end;

procedure TListener.Read(Handle: TLHandle);
var
  Sign: Byte;
begin
  if fpRecv(Handle.Handle, @Sign, 1, 0) <> 1 then Exit;
  InterlockedIncrement(Reads);
  if Handle = Bad then
    raise Exception.Create('wanted');
end;

procedure TListener.ErrorCame(const Msg: string; Sender: TLEventer);
begin
  Error := Msg;
  InterlockedIncrement(Errors);
end;

{ A program may read until there is nothing left. }
procedure TListener.Receive(Socket: TLSocket);
var
  Buffer: array[0..9] of Byte;
  Count: Integer;
begin
  repeat
    Count := Socket.Get(Buffer, SizeOf(Buffer));
    if Count > 0 then
      InterlockedExchangeAdd(Bytes, Count);
  until Count <= 0;
end;

{ The last one takes the connection with it, and so the eventer and the thread. }
procedure TListener.Disconnect(Socket: TLSocket);
begin
  if Gone = 1 then
    FreeAndNil(Tcp);
  InterlockedIncrement(Gone);
end;

procedure TListener.Wait(var Counter: LongInt; Value: Integer);
var
  Start: QWord;
begin
  Start := GetTickCount64;
  while (InterlockedExchangeAdd(Counter, 0) < Value) and (GetTickCount64 - Start < 5000) do
    Sleep(1);
end;

procedure TestNoHandles;
var
  Threaded: TLThreadedEventer;
begin
  Threaded := TLThreadedEventer.Create(3);
  CheckEquals(0, Threaded.Count, 'no handles');
  Threaded.DeleteRef;
end;

{ Handles come while the threads work, and one raises an exception. }
procedure TestHandles;
const
  Count = 60;
var
  Threaded: TLThreadedEventer;
  Listener: TListener;
  Handle: TLHandle;
  Ends: array[0..Count - 1, 0..1] of THandle;
  I, Round: Integer;
  Sign: Byte;
begin
  if not Threads then Exit;
  Listener := TListener.Create;
  Threaded := TLThreadedEventer.Create(3);
  Threaded.OnError := Listener.ErrorCame;
  Sign := 1;
  for I := 0 to Count - 1 do
  begin
    MakeSocketPair(Ends[I, 0], Ends[I, 1]);
    Handle := TLHandle.Create;
    Handle.Handle := Ends[I, 0];
    Handle.OnRead := Listener.Read;
    Handle.IgnoreWrite := True;
    if I = 10 then
      Listener.Bad := Handle;
    Check(Threaded.AddHandle(Handle), 'is added');
    Check(not Threaded.AddHandle(Handle), 'but not twice');
    fpSend(Ends[I, 1], @Sign, 1, 0);
    { One that goes at once }
    Handle := TLHandle.Create;
    Handle.Handle := THandle(INVALID_SOCKET);
    Handle.Free;
  end;
  CheckEquals(Count, Threaded.Count, 'the number of handles');
  Listener.Wait(Listener.Reads, Count);
  for I := 0 to 2 do
    CheckEquals(Count div 3, Threaded.WorkThreads[I].Eventer.Count, 'the handles of each thread');
  for Round := 2 to 3 do
  begin
    for I := 0 to Count - 1 do
      fpSend(Ends[I, 1], @Sign, 1, 0);
    Listener.Wait(Listener.Reads, Round * Count);
    CheckEquals(Round * Count, Listener.Reads, 'all threads go on');
  end;
  Listener.Wait(Listener.Errors, 3);
  CheckEquals(3, Listener.Errors, 'the exceptions come to OnError');
  CheckEquals('wanted', Listener.Error, 'the text');
  Threaded.DeleteRef;
  Listener.Free;
  for I := 0 to Count - 1 do
  begin
    FreeSocket(Ends[I, 0]);
    FreeSocket(Ends[I, 1]);
  end;
end;

{ One that is closed or freed before its thread has seen it }
procedure TestEarlyEnd;
var
  Threaded: TLThreadedEventer;
  Listener: TListener;
  Handle: TLHandle;
  Ends: array[0..1] of THandle;
  I: Integer;
begin
  if not Threads then Exit;
  Listener := TListener.Create;
  Threaded := TLThreadedEventer.Create(2);
  Threaded.OnError := Listener.ErrorCame;
  for I := 1 to 40 do
  begin
    MakeSocketPair(Ends[0], Ends[1]);
    Handle := TLHandle.Create;
    Handle.Handle := Ends[0];
    Handle.IgnoreWrite := True;
    Handle.Dispose := I mod 2 = 0;
    Threaded.AddHandle(Handle);
    FreeSocket(Ends[1]);
    if I mod 2 = 0 then
      FreeSocket(Ends[0]);
    if I mod 4 = 1 then
      Sleep(1);
  end;
  Threaded.DeleteRef;
  CheckEquals(0, Listener.Errors, 'without an error: ' + Listener.Error);
  Listener.Free;
end;

{$ifdef LINUX}
{ What the eventer of a thread cannot add. epoll tells so at once. }
procedure TestThreadError;
var
  Threaded: TLThreadedEventer;
  Listener: TListener;
  Handle: TLHandle;
begin
  if not Threads or (BestEventerClass = TLSelectEventer) then Exit;
  Listener := TListener.Create;
  Threaded := TLThreadedEventer.Create(1);
  Threaded.OnError := Listener.ErrorCame;
  Handle := TLHandle.Create;
  Handle.Handle := THandle(INVALID_SOCKET);
  Threaded.AddHandle(Handle);
  Listener.Wait(Listener.Errors, 1);
  Check(Listener.Errors > 0, 'the error comes');
  Threaded.DeleteRef;
  Listener.Free;
end;
{$endif}

{ A server in one thread, that ends in one of its events }
procedure TestThreadServer;
var
  Listener: TListener;
  Threaded: TLThreadedEventer;
  Raw: array[0..1] of THandle;
  Port: Word;
  I: Integer;
begin
  if not Threads then Exit;
  Listener := TListener.Create;
  Threaded := TLThreadedEventer.Create;
  Listener.Tcp := TLTcp.Create(nil);
  Listener.Tcp.Eventer := Threaded;
  Threaded.DeleteRef;
  Listener.Tcp.OnReceive := Listener.Receive;
  Listener.Tcp.OnDisconnect := Listener.Disconnect;
  Check(Listener.Tcp.Listen(0, '127.0.0.1'), 'listens');
  Port := PortOf(Listener.Tcp.Iterator.Handle);
  for I := 0 to 1 do
  begin
    Raw[I] := RawClient(Port);
    fpSend(Raw[I], PChar('0123456789abc'), 13, 0);
    Listener.Wait(Listener.Bytes, 13 * (I + 1));
    CheckEquals(13 * (I + 1), Listener.Bytes, 'what came');
  end;
  FreeSocket(Raw[0]);
  FreeSocket(Raw[1]);
  Listener.Wait(Listener.Gone, 2);
  CheckEquals(2, Listener.Gone, 'both have gone');
  Check(Listener.Tcp = nil, 'and the server');
  Sleep(20); // the thread ends
  Listener.Free;
end;

{$ifdef UNIX}
{ A program that SpawnFCGIProcess has started has the socket as its standard input. }
procedure ActAsChild;
var
  Socket: THandle;
begin
  Socket := fpAccept(0, nil, nil);
  if Socket <> THandle(-1) then
    fpSend(Socket, PChar('child'), 5, 0);
  Halt(0);
end;

procedure TestSpawn;
var
  Socket: THandle;
  Address: TLSocketAddress;
  Port: Word;
  Start: QWord;
  Got: Boolean;
  Text: array[0..9] of AnsiChar;
  Status: cint;
begin
  Port := ClosedPort;
  CheckEquals(0, SpawnFCGIProcess(ParamStr(0), 'LNET_CHILD=1', Port), 'starts');
  FillChar(Address, SizeOf(Address), 0);
  FillAddressInfo(Address, AF_INET, '127.0.0.1', Port);
  Start := GetTickCount64;
  repeat
    Socket := fpSocket(AF_INET, SOCK_STREAM, 0);
    Got := fpConnect(Socket, @Address, SizeOf(Address.IPv4)) = 0;
    if not Got then
    begin
      FreeSocket(Socket);
      Sleep(10);
    end;
  until Got or (GetTickCount64 - Start > 5000);
  Check(Got, 'it listens');
  if not Got then Exit;
  Text := '';
  CheckEquals(5, fpRecv(Socket, @Text, 5, MSG_WAITALL), 'it answers');
  CheckEquals('child', Text, 'what it says');
  FreeSocket(Socket);
  fpWaitPid(-1, @Status, 0);
end;

function HasThreads: Boolean;
var
  Manager: TThreadManager;
begin
  Result := GetThreadManager(Manager) and Assigned(Manager.InitManager);
end;
{$endif}

{$ifdef WINDOWS}
var
  Data: TWSAData;
{$endif}

begin
  {$ifdef UNIX}
  if SysUtils.GetEnvironmentVariable('LNET_CHILD') <> '' then
    ActAsChild;
  Threads := HasThreads;
  { Names come from the hosts file. Nobody else knows one, and it takes no time. }
  DNSServers := nil;
  {$else}
  Threads := True;
  WSAStartup($202, Data);
  {$endif}
  Only := ParamStr(1);
  RunAll('part', TestPart);
  RunAll('record', TestRecord);
  RunAll('too early', TestTooEarly);
  RunAll('exception', TestException);
  {$ifdef UNIX}
  RunAll('signal', TestSignal);
  RunAll('no descriptors', TestNoDescriptors);
  {$endif}
  RunAll('nobody', TestNobody);
  RunAll('closed elsewhere', TestClosedElsewhere);
  RunAll('lost write', TestLostWrite);
  RunAll('lost and closed', TestLostAndClosed);
  RunAll('lost and freed', TestLostAndFreed);
  RunAll('soft', TestSoft);
  RunAll('free in events', TestFree);
  RunAll('free when lost', TestFreeLost);
  RunAll('free the socket', TestFreeSocket);
  RunAll('reconnect', TestReconnect);
  RunAll('udp empty', TestUdpEmpty);
  RunAll('udp long', TestUdpLong);
  RunAll('udp nobody', TestUdpNobody);
  RunAll('udp lost', TestUdpLost);
  {$ifdef WINDOWS}
  RunAll('udp reset', TestUdpReset);
  {$endif}
  RunAll('udp again', TestUdpAgain);
  RunOne('addresses', TestAddresses);
  RunAll('ipv6', TestIPv6);
  RunAll('ends', TestEnds);
  RunAll('unknown', TestUnknown);
  RunAll('unknown again', TestUnknownAgain);
  RunAll('name', TestName);
  RunAll('stop', TestStop);
  RunAll('many names', TestManyNames);
  RunAll('unplug', TestUnplug);
  RunOne('empty', TestEmpty);
  RunOne('lock', TestLock);
  RunOne('threads, no handles', TestNoHandles);
  RunOne('threads, handles', TestHandles);
  RunOne('threads, early end', TestEarlyEnd);
  {$ifdef LINUX}
  RunOne('threads, error', TestThreadError);
  {$endif}
  RunOne('threads, server', TestThreadServer);
  Kind := BestEventerClass;
  RunOne('inherited', TestInherited);
  {$ifdef UNIX}
  RunOne('spawn', TestSpawn);
  {$endif}
  if Only = '' then
    WriteLn(Checks, ' checks, ', Failures, ' failed', BoolToStr(Threads, '', ', without threads'));
  if Failures > 0 then
    Halt(1);
end.
