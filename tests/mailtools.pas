{ What the tests of SMTP, FTP, Telnet and TLS have in common: servers and clients in one loop }
unit MailTools;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math, Sockets, Testing, lNet;

const
  CRLF = #13#10;
  TIME_LIMIT = 10000;

type
  { Whatever takes part in the loop }
  TPlayer = class
  public
    constructor Create;
    destructor Destroy; override;
    procedure Step; virtual; abstract;
  end;

  { A server that keeps what it gets. Its descendants answer. }
  TPeer = class(TPlayer)
  protected
    FRest, FOut: string;
    procedure Accept(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure Greet; virtual;
    procedure Line(const Text: string); virtual;
  public
    Tcp: TLTcp;
    Socket: TLSocket; // the last one
    Got, Log, LastError: string;
    Accepted, Closed, Errors: Integer;
    Lines: TStringList;
    Slow: Boolean;  // one byte with every turn
    Deaf: Boolean;  // does not read
    constructor Create(Session: TLSession = nil; SocketClass: TLSocketClass = nil);
    destructor Destroy; override;
    procedure Say(const Text: string);
    procedure Step; override;
    function Port: Word;
    function AllLines: string;
  end;

  { A plain or secure connection }
  TCaller = class(TPlayer)
  protected
    procedure Connect_(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure CanSend(Socket: TLSocket);
  public
    Tcp: TLTcp;
    Got, LastError, Greeting: string;
    Connected, Closed, Errors, CanSends, Reads: Integer;
    Piece: Integer;       // reads only so much in an event, 0 is everything
    PauseAt: Integer;     // IgnoreRead after so many events
    Ends: Boolean;        // Disconnect(False) after the greeting
    ByTcp: Boolean;       // reads without naming the socket
    Sent: Integer;        // of the greeting
    FreeAt: Integer;      // frees itself after so many events
    CloseAt: Integer;
    constructor Create(Session: TLSession = nil);
    destructor Destroy; override;
    procedure Step; override;
    procedure Call(Port: Word; const Host: string = '127.0.0.1');
  end;

var
  Players: TList;
  Dir: string;    // for files
  KeyFile: string; // with the certificate, empty without TLS
  Filter: string;  // only tests that have this in the name

function Part(const Buffer: array of Char; Count: Integer): string;
procedure Add(var Text, Rest: string; const Line: string);
procedure Pump;
function Going(Done: Boolean): Boolean;
procedure Settle(Count: Integer = 30);
procedure CutOff(Socket: TLSocket);
procedure RunOne(const Name: string; Test: TProcedure);

implementation

type
  TOpenSocket = class(TLSocket); // for what is protected

var
  Deadline: QWord;
  Turns: Integer;

{ Copy would end at the first #0. }
function Part(const Buffer: array of Char; Count: Integer): string;
begin
  SetString(Result, PChar(@Buffer[0]), Max(Count, 0));
end;

{ Text + Rest is the whole. A new text for each of many lines would take gigabytes when heaptrc keeps the old ones. }
procedure Add(var Text, Rest: string; const Line: string);
begin
  Rest := Rest + Line;
  if Length(Rest) > 2000 then
  begin
    Text := Text + Rest;
    Rest := '';
  end;
end;

constructor TPlayer.Create;
begin
  inherited Create;
  Players.Add(Self);
end;

destructor TPlayer.Destroy;
var
  i: Integer;
begin
  i := Players.IndexOf(Self);
  if i >= 0 then
    Players[i] := nil; // the loop may be there
  inherited Destroy;
end;

procedure Pump;
var
  i: Integer;
begin
  i := 0;
  while i < Players.Count do
  begin
    if Assigned(Players[i]) then
      TPlayer(Players[i]).Step;
    Inc(i);
  end;
  Players.Pack;
  Inc(Turns);
  if Turns and 7 = 0 then
    Sleep(1);
end;

{ while Going(Done) do; calls the loop until Done or the time is over. }
function Going(Done: Boolean): Boolean;
begin
  Result := False;
  if not Done then
    if Deadline = 0 then
    begin
      Deadline := GetTickCount64 + TIME_LIMIT;
      Result := True;
    end
    else
    begin
      Result := GetTickCount64 < Deadline;
      if not Result then
        Check(False, 'the time is over');
    end;
  if Result then
    Pump
  else
    Deadline := 0;
end;

{ For what must not happen }
procedure Settle(Count: Integer = 30);
begin
  while Count > 0 do
  begin
    Pump;
    Dec(Count);
  end;
end;

{ Closes the connection without a word to the other side. As there is something to read, its next message ends in an
  error. After shutdown, which Disconnect(True) calls as well, macOS would have thrown the text away, and the other
  side would see a normal end. }
procedure CutOff(Socket: TLSocket);
begin
  TOpenSocket(Socket).HardDisconnect(True);
end;

{ TPeer }

constructor TPeer.Create(Session: TLSession; SocketClass: TLSocketClass);
begin
  inherited Create;
  Lines := TStringList.Create;
  Tcp := TLTcp.Create(nil);
  if Assigned(SocketClass) then
    Tcp.SocketClass := SocketClass;
  Tcp.Session := Session;
  Tcp.Timeout := 0;
  Tcp.OnAccept := Accept;
  Tcp.OnReceive := Receive;
  Tcp.OnDisconnect := Disconnect;
  Tcp.OnError := Error;
  Check(Tcp.Listen(0, '127.0.0.1'), 'listens');
end;

destructor TPeer.Destroy;
begin
  Tcp.Free;
  Lines.Free;
  inherited Destroy;
end;

procedure TPeer.Accept(Socket: TLSocket);
begin
  Inc(Accepted);
  Log := Log + 'accept ';
  Self.Socket := Socket;
  Socket.SetState(ssNoDelay);
  FRest := '';
  FOut := '';
  Greet;
end;

procedure TPeer.Receive(Socket: TLSocket);
var
  s: string;
  i: Integer;
begin
  if Deaf then
    Exit;
  Socket.GetMessage(s);
  Got := Got + s;
  FRest := FRest + s;
  repeat
    i := Pos(#10, FRest);
    if i = 0 then
      Break;
    s := TrimRight(Copy(FRest, 1, i - 1));
    Delete(FRest, 1, i);
    Lines.Add(s);
    Line(s);
  until False;
end;

procedure TPeer.Disconnect(Socket: TLSocket);
begin
  Inc(Closed);
  Log := Log + 'disconnect ';
  if Socket = Self.Socket then
    Self.Socket := nil;
end;

procedure TPeer.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  LastError := Text;
  Log := Log + 'error(' + Text + ') ';
end;

procedure TPeer.Greet;
begin
end;

procedure TPeer.Line(const Text: string);
begin
end;

procedure TPeer.Say(const Text: string);
begin
  FOut := FOut + Text;
end;

procedure TPeer.Step;
var
  n: Integer;
begin
  Tcp.CallAction;
  if (FOut <> '') and Assigned(Socket) and (Socket.ConnectionStatus = scConnected) then
  begin
    n := Length(FOut);
    if Slow then
      n := 1;
    n := Socket.Send(FOut[1], n);
    if n > 0 then
      Delete(FOut, 1, n);
  end;
end;

function TPeer.Port: Word;
var
  Address: TInetSockAddr;
  Size: TSockLen;
begin
  Size := SizeOf(Address);
  Tcp.IterReset;
  fpGetSockName(Tcp.Iterator.Handle, @Address, @Size);
  Result := ntohs(Address.sin_port);
end;

function TPeer.AllLines: string;
begin
  Result := StringReplace(Trim(Lines.Text), LineEnding, '|', [rfReplaceAll]);
end;

{ TCaller }

constructor TCaller.Create(Session: TLSession);
begin
  inherited Create;
  Tcp := TLTcp.Create(nil);
  Tcp.Session := Session;
  Tcp.Timeout := 0;
  Tcp.OnConnect := Connect_;
  Tcp.OnReceive := Receive;
  Tcp.OnDisconnect := Disconnect;
  Tcp.OnError := Error;
  Tcp.OnCanSend := CanSend;
end;

destructor TCaller.Destroy;
begin
  Tcp.Free;
  inherited Destroy;
end;

procedure TCaller.Call(Port: Word; const Host: string);
begin
  Check(Tcp.Connect(Host, Port), 'connects');
end;

procedure TCaller.Step;
begin
  Tcp.CallAction;
end;

procedure TCaller.Connect_(Socket: TLSocket);
var
  n: Integer;
begin
  Inc(Connected);
  if Greeting <> '' then
  begin
    repeat
      n := Socket.SendMessage(Copy(Greeting, Sent + 1, 16000));
      Inc(Sent, n);
    until (n = 0) or (Sent = Length(Greeting));
    if Ends then
      Socket.Disconnect(False);
  end;
end;

procedure TCaller.Receive(Socket: TLSocket);
var
  Buffer: array[0..99999] of Char;
  n: Integer;
begin
  Inc(Reads);
  if Piece >= 0 then
  begin
    n := Piece;
    if n = 0 then
      n := SizeOf(Buffer);
    if ByTcp then
      n := Tcp.Get(Buffer, n)
    else
      n := Socket.Get(Buffer, n);
    Got := Got + Part(Buffer, n);
  end;
  if Reads = PauseAt then
    Socket.IgnoreRead := True;
  if Reads = CloseAt then
    Tcp.Disconnect(True);
  if Reads = FreeAt then
    Free;
end;

procedure TCaller.Disconnect(Socket: TLSocket);
begin
  Inc(Closed);
end;

procedure TCaller.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  LastError := Text;
end;

procedure TCaller.CanSend(Socket: TLSocket);
begin
  Inc(CanSends);
end;

procedure RunOne(const Name: string; Test: TProcedure);
var
  i, Before: Integer;
begin
  if (Filter <> '') and (Pos(Filter, Name) = 0) then
    Exit;
  Before := Failures;
  Deadline := 0;
  Run(Name, Test);
  for i := Players.Count - 1 downto 0 do // what a test that has failed has left
    TObject(Players[i]).Free;
  Players.Clear;
  if Failures = Before then
    WriteLn('ok   ', Name);
end;

initialization
  Players := TList.Create;

finalization
  Players.Free;

end.
