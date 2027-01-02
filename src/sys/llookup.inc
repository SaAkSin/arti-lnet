{% llookup.inc included by lnet.pp }

// arti-studio: new. Looks up the address of a name in a thread, so that the program goes on
// meanwhile. The thread knows nothing of the objects of lNet.

const
  HOST_NOT_FOUND = 'Host not found: ';

type
  TLLookupAnswer = record
    Address, Local: TLSocketAddress;
    HasLocal: Boolean;
    Missing: string; // the name that nobody knows
  end;

  { What the thread and the event loop share. The last one of them frees it. }

  PLLookupData = ^TLLookupData;
  TLLookupData = record
    Owners: LongInt;
    Net: Integer;
    Host, Intf: string;
    Port: Word;
    Answer: TLLookupAnswer;
    Reader, Writer: TSocket; // one socket that talks to itself on Windows
  end;

  { TLLookup

    There is something to read when the thread is done. So every eventer can wait for it. }

  TLLookup = class(TLHandle)
   protected
    FData: PLLookupData;
   public
    OnGone: TLHandleEvent; // somebody else frees it, as the eventer does when it goes away
    destructor Destroy; override;
    function Answer: TLLookupAnswer;
  end;

var
  LookupsEnd: Boolean = False; // the program ends, and what a thread needs may be gone already
  LookupCount: LongInt = 0;    // the threads that still work

function IsAnyAddress(const Address: string): Boolean;
begin
  Result := (Address = '') or (Address = LADDR_ANY) or (Address = LADDR6_ANY) or (Address = '::');
end;

procedure ReleaseLookup(aData: PLLookupData);
begin
  if InterlockedDecrement(aData^.Owners) > 0 then
    Exit;
  CloseSocket(aData^.Reader);
  if aData^.Writer <> aData^.Reader then
    CloseSocket(aData^.Writer);
  Dispose(aData);
end;

function LookupThread(aParam: Pointer): PtrInt;
var
  Data: PLLookupData;
  Sign: Byte;
begin
  Result := 0;
  Data := aParam;
  with Data^ do
    try
      if not FindAddressInfo(Answer.Address, Net, Host, Port) then
        Answer.Missing := Host
      else if Answer.HasLocal and not FindAddressInfo(Answer.Local, Net, Intf, 0) then
        Answer.Missing := Intf;
    except
      Answer.Missing := Host;
    end;
  if not LookupsEnd then begin
    Sign := 1;
    fpSend(Data^.Writer, @Sign, 1, LMSG);
    ReleaseLookup(Data);
  end;
  InterlockedDecrement(LookupCount);
  EndThread(0); // on Unix, this lets go of the thread. Nobody waits for it.
end;

function NewSignal(out aReader, aWriter: TSocket): Boolean;
{$ifdef UNIX}
var
  Pair: array[0..1] of cint;
begin
  Result := fpSocketPair(AF_UNIX, SOCK_STREAM, 0, @Pair) = 0;
  if Result then begin
    aReader := Pair[0];
    aWriter := Pair[1];
    SetCloseOnExec(aReader);
    SetCloseOnExec(aWriter);
    SetBlocking(aReader, False);
  end;
end;
{$else}
var
  Address: TLSocketAddress;
  Size: TSocklen;
begin
  aReader := fpSocket(AF_INET, SOCK_DGRAM, LPROTO_UDP);
  aWriter := aReader;
  if aReader = INVALID_SOCKET then
    Exit(False);
  SetCloseOnExec(aReader);
  FillChar(Address, SizeOf(Address), 0);
  FillAddressInfo(Address, LAF_INET, LADDR_LO, 0);
  Size := SizeOf(Address.IPv4);
  Result := (fpBind(aReader, @Address, Size) = 0)
        and (fpGetSockName(aReader, @Address, @Size) = 0)
        and (fpConnect(aReader, @Address, Size) = 0)
        and SetBlocking(aReader, False);
  if not Result then
    CloseSocket(aReader);
end;
{$endif}

{$ifdef UNIX}
// A program without cthreads has a thread manager that only stops the program.
function HasThreads: Boolean;
var
  Manager: TThreadManager;
begin
  Result := GetThreadManager(Manager) and Assigned(Manager.InitManager);
end;

// netdb divides the list of domains in resolv.conf when it looks up the first name, which several
// threads must not do at once. So this is done before there are threads. Without a server, it asks
// nobody.
procedure PrepareLookups;
{$ifndef ANDROID}
var
  Servers: TDNSServerArray;
  Entry: THostEntry;
{$endif}
begin
  {$ifndef ANDROID}
  if DefaultDomainList <> '' then begin
    Servers := DNSServers;
    DNSServers := nil;
    ResolveHostByName('a', Entry);
    DNSServers := Servers;
  end;
  {$endif}
end;
{$endif}

// A thread that is nearly done would find that the heap has gone. Nobody waits for a name server that
// does not answer.
procedure EndLookups;
const
  WAIT_TIME = 100; // ms
var
  Start: QWord;
begin
  LookupsEnd := True;
  Start := GetTickCount64;
  while (InterlockedExchangeAdd(LookupCount, 0) > 0) and (GetTickCount64 - Start < WAIT_TIME) do
    Sleep(1);
end;

// nil when it is not possible in a thread
function NewLookup(const aNet: Integer; const aHost: string; const aPort: Word;
  const aIntf: string): TLLookup;
var
  Data: PLLookupData;
  Thread, Id: TThreadID;
begin
  Result := nil;
  {$ifdef UNIX}
  if not HasThreads then
    Exit;
  {$endif}

  New(Data);
  if not NewSignal(Data^.Reader, Data^.Writer) then begin
    Dispose(Data);
    Exit;
  end;
  Data^.Owners := 2;
  Data^.Net := aNet;
  Data^.Host := aHost;
  Data^.Intf := aIntf;
  UniqueString(Data^.Host); // the program goes on with its own text
  UniqueString(Data^.Intf);
  Data^.Port := aPort;
  FillChar(Data^.Answer.Address, SizeOf(TLSocketAddress), 0);
  FillChar(Data^.Answer.Local, SizeOf(TLSocketAddress), 0);
  Data^.Answer.HasLocal := not IsAnyAddress(aIntf);

  Result := TLLookup.Create;
  Result.FData := Data;
  Result.Handle := Data^.Reader;
  Result.IgnoreWrite := True;
  Result.IgnoreError := True;

  InterlockedIncrement(LookupCount);
  Thread := BeginThread(@LookupThread, Data, Id);
  if Thread = TThreadID(0) then begin
    InterlockedDecrement(LookupCount);
    Data^.Owners := 1;
    TObject(Result).Free;
    Result := nil;
  end else
    CloseThread(Thread);
end;

{ TLLookup }

destructor TLLookup.Destroy;
begin
  if Assigned(OnGone) then
    OnGone(Self);
  inherited Destroy; // the eventer has to let go of the socket before it is closed
  ReleaseLookup(FData);
end;

function TLLookup.Answer: TLLookupAnswer;
begin
  Result := FData^.Answer;
end;
