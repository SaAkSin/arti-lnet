{ Two sockets that are connected to each other, for the tests }
unit SocketPairs;

{$mode delphi}{$H+}

interface

function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
procedure FreeSocket(Handle: THandle);

implementation

uses
  {$ifdef UNIX}BaseUnix, Sockets{$else}WinSock2{$endif};

procedure FreeSocket(Handle: THandle);
begin
  CloseSocket(Handle);
end;

{$ifdef UNIX}
function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
var
  Pair: array[0..1] of cint;
begin
  Result := fpSocketPair(AF_UNIX, SOCK_STREAM, 0, @Pair) = 0;
  if not Result then Exit;
  ReadEnd := Pair[0];
  WriteEnd := Pair[1];
end;
{$else}
{ Windows has no pair of sockets, so two of them connect inside of this computer. }
function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
var
  Listener: TSocket;
  Address: TSockAddrIn;
  Size: LongInt;
  Yes: DWord;
begin
  Listener := WinSock2.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  Address := Default(TSockAddrIn);
  Address.sin_family := AF_INET;
  Address.sin_addr.S_addr := WinSock2.htonl(INADDR_LOOPBACK);
  Size := SizeOf(Address);
  bind(Listener, PSockAddr(@Address), Size);
  listen(Listener, 1);
  getsockname(Listener, PSockAddr(@Address)^, Size);
  WriteEnd := WinSock2.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  Result := connect(WriteEnd, PSockAddr(@Address), Size) = 0;
  ReadEnd := accept(Listener, nil, nil);
  Result := Result and (ReadEnd <> INVALID_SOCKET);
  WinSock2.closesocket(Listener);
  Yes := 1;
  ioctlsocket(ReadEnd, LongInt(FIONBIO), Yes);
  Yes := 1;
  ioctlsocket(WriteEnd, LongInt(FIONBIO), Yes);
end;

var
  Data: TWSAData;

initialization
  WSAStartup($202, Data);
{$endif}

end.
