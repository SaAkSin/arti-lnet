{ lCommon

  CopyRight (C) 2004-2008 Ales Katona

  This library is Free software; you can rediStribute it and/or modify it
  under the terms of the GNU Library General Public License as published by
  the Free Software Foundation; either version 2 of the License, or (at your
  option) any later version.

  This program is diStributed in the hope that it will be useful, but WITHOUT
  ANY WARRANTY; withOut even the implied warranty of MERCHANTABILITY or
  FITNESS FOR A PARTICULAR PURPOSE. See the GNU Library General Public License
  for more details.

  You should have received a Copy of the GNU Library General Public License
  along with This library; if not, Write to the Free Software Foundation,
  Inc., 59 Temple Place - Suite 330, Boston, MA 02111-1307, USA.

  This license has been modified. See File LICENSE.ADDON for more inFormation.
  Should you find these sources without a LICENSE File, please contact
  me at ales@chello.sk
}

unit lCommon;

{$mode objfpc}{$H+}
{$inline on}

interface

uses
  {$i sys/osunits.inc}

const
  {$IFDEF WINDOWS}
  SOL_SOCKET = $ffff;
  LMSG = 0;
  SOCKET_ERROR = WinSock2.SOCKET_ERROR;
  SHUT_RDWR = SD_BOTH;
  SHUT_WR = SD_SEND;
  {$ENDIF}

  {$IFDEF OS2}
  SOL_SOCKET = WinSock.SOL_SOCKET;
  LMSG = 0;
  SOCKET_ERROR = WinSock.SOCKET_ERROR;
  {$ENDIF}

  {$IFDEF NETWARE}
  SOL_SOCKET = WinSock.SOL_SOCKET;
  LMSG = 0;
  SOCKET_ERROR = WinSock.SOCKET_ERROR;
  {$ENDIF}

  {$IFDEF UNIX}
  INVALID_SOCKET = -1;
  SOCKET_ERROR = -1;
    {$IFDEF LINUX} // TODO: fix this crap, some don't even have MSG_NOSIGNAL
    LMSG = MSG_NOSIGNAL;
    {$ELSE}
      {$IFDEF FREEBSD}
        LMSG = $20000; // FPC BUG in 2.0.4-, freeBSD value
      {$ELSE}
        LMSG = 0;
      {$ENDIF}
    {$ENDIF}

    {$IFDEF DARWIN}
    SO_NOSIGPIPE = $1022; // for fpc 2.0.4
    {$ENDIF}
  {$ENDIF}
  { Default Values }
  LDEFAULT_BACKLOG = 5;
  BUFFER_SIZE = 262144;
  { Net types }
  LAF_INET      =  AF_INET;
  LAF_INET6     = AF_INET6;
  { Address constants }
  LADDR_ANY = '0.0.0.0';
  LADDR_BR  = '255.255.255.255';
  LADDR_LO  = '127.0.0.1';
  LADDR6_ANY = '::0';
  LADDR6_LO  = '::1';
  { ICMP }
  LICMP_ECHOREPLY     = 0;
  LICMP_UNREACH       = 3;
  LICMP_ECHO          = 8;
  LICMP_TIME_EXCEEDED = 11;
  { Protocols }
  LPROTO_IP     =     0;
  LPROTO_ICMP   =     1;
  LPROTO_IGMP   =     2;
  LPROTO_TCP    =     6;
  LPROTO_UDP    =    17;
  LPROTO_IPV6   =    41;
  LPROTO_ICMPV6 =    58;
  LPROTO_RAW    =   255;
  LPROTO_MAX    =   256;

  { Multicast constants - IPv4 }
  {$IF defined(WINDOWS) or defined(BSD)} // arti-studio: macOS has the numbers of Windows, and not those of Linux
  IP_MULTICAST_IF      = 9;
  IP_MULTICAST_TTL     = 10;
  IP_MULTICAST_LOOP    = 11;
  IP_ADD_MEMBERSHIP    = 12;
  IP_DROP_MEMBERSHIP   = 13;
  {$ELSE}
  IP_MULTICAST_IF      = 32;
  IP_MULTICAST_TTL     = 33;
  IP_MULTICAST_LOOP    = 34;
  IP_ADD_MEMBERSHIP    = 35;
  IP_DROP_MEMBERSHIP   = 36;
  {$ENDIF}

  { Multicast constants - IPv6 }
  {$IF defined(WINDOWS) or defined(BSD)} // arti-studio
  IPV6_MULTICAST_IF    = 9;
  IPV6_MULTICAST_HOPS  = 10;
  IPV6_MULTICAST_LOOP  = 11;
  IPV6_ADD_MEMBERSHIP  = 12;
  IPV6_DROP_MEMBERSHIP = 13;
  IPV6_JOIN_GROUP      = 12;  // Alias for IPV6_ADD_MEMBERSHIP
  IPV6_LEAVE_GROUP     = 13;  // Alias for IPV6_DROP_MEMBERSHIP
  {$ELSE}
  IPV6_MULTICAST_IF    = 17;
  IPV6_MULTICAST_HOPS  = 18;
  IPV6_MULTICAST_LOOP  = 19;
  IPV6_ADD_MEMBERSHIP  = 20;
  IPV6_DROP_MEMBERSHIP = 21;
  IPV6_JOIN_GROUP      = 20;  // Alias for IPV6_ADD_MEMBERSHIP
  IPV6_LEAVE_GROUP     = 21;  // Alias for IPV6_DROP_MEMBERSHIP
  {$ENDIF}

  IPPROTO_IPV6         = 41;

type

  { TLSocketAddress }

  TLSocketAddress = record
    case Integer of
      LAF_INET  : (IPv4: TInetSockAddr);
      LAF_INET6 : (IPv6: TInetSockAddr6);
  end;

  { TIPMreq - IPv4 Multicast }

  TImReq = packed record
    imr_multicast:      TInAddr;
    imr_interface:      TInAddr;
  end;

  { TIPv6MReq - IPv6 Multicast }

  TIPv6MReq = packed record
    ipv6mr_multiaddr:   TIn6Addr;
    ipv6mr_interface:   Cardinal;
  end;

  { Base functions }
  {$IFNDEF UNIX}
  function fpSelect(const nfds: Integer; const readfds, writefds, exceptfds: PFDSet;
                    const timeout: PTimeVal): Integer; inline;
  function fpFD_ISSET(const Socket: Integer; var FDSet: TFDSet): Integer; inline;
  procedure fpFD_SET(const Socket: Integer; var FDSet: TFDSet); inline;
  procedure fpFD_CLR(const Socket: Integer; var FDSet: TFDSet); inline; // arti-studio
  procedure fpFD_ZERO(var FDSet: TFDSet); inline;
  {$ENDIF}
  { DNS }
  function GetHostName(const Address: string): string;
  function GetHostIP(const Name: string): string;
  function GetHostName6(const Address: string): string;
  function GetHostIP6(const Name: string): string;

  function LStrError(const Ernum: Longint; const UseUTF8: Boolean = True): string;
  function LSocketError: Longint;

  function SetBlocking(const aHandle: Integer; const aValue: Boolean): Boolean;
  function SetNoDelay(const aHandle: Integer; const aValue: Boolean): Boolean;
  // arti-studio: programs that this one starts do not get the socket
  procedure SetCloseOnExec(const aHandle: THandle);

  function IsBlockError(const anError: Integer): Boolean; inline;
  function IsInterruptError(const anError: Integer): Boolean; inline;
  // arti-studio: this visitor has gone, and the next one may be there
  function IsAcceptRetryError(const anError: Integer): Boolean;
  function IsNonFatalError(const anError: Integer): Boolean; inline;
  function IsPipeError(const anError: Integer): Boolean; inline;

  function TZSeconds: Integer; inline;

  function StrToHostAddr(const IP: string): Cardinal; inline;
  function HostAddrToStr(const Entry: Cardinal): string; inline;
  function StrToNetAddr(const IP: string): Cardinal; inline;
  function NetAddrToStr(const Entry: Cardinal): string; inline;

  procedure FillAddressInfo(var aAddrInfo: TLSocketAddress; const aFamily: sa_family_t;
                            const Address: string; const aPort: Word);
  // arti-studio: as FillAddressInfo, but False when there is no such host
  function FindAddressInfo(var aAddrInfo: TLSocketAddress; const aFamily: sa_family_t;
                           const Address: string; const aPort: Word): Boolean;
  // arti-studio: False for a text that is an address, for which nobody is asked
  function IsHostName(const Address: string): Boolean;

implementation

uses
  StrUtils

{$IFNDEF UNIX}

{$IFDEF WINDOWS}
  , Windows, lws2tcpip, ctypes;

{$IFDEF WINCE}

function LStrError(const Ernum: Longint; const UseUTF8: Boolean = True): string;
const
  MAX_ERROR = 1024;
var
  Tmp: string;
  TmpW: widestring;
begin
  Result := '[' + IntToStr(Ernum) + '] ';
    SetLength(TmpW, MAX_ERROR);
    SetLength(TmpW, FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM or
                                   FORMAT_MESSAGE_IGNORE_INSERTS or
                                   FORMAT_MESSAGE_ARGUMENT_ARRAY,
                                   nil, Ernum, 0, @TmpW[1], MAX_ERROR, nil));
    Tmp := UTF8Encode(TmpW);
  if Length(Tmp) > 2 then
    Delete(Tmp, Length(Tmp)-1, 2);
  Result := Tmp;
end;

{$ELSE} // any other windows

function LStrError(const Ernum: Longint; const UseUTF8: Boolean = True): string;
const
  MAX_ERROR = 1024;
var
  Tmp: string;
  TmpW: widestring;
begin
  Result := ' [' + IntToStr(Ernum) + ']: ';
  if USEUtf8 then begin
    SetLength(TmpW, MAX_ERROR);
    SetLength(TmpW, FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM or
                                   FORMAT_MESSAGE_IGNORE_INSERTS or
                                   FORMAT_MESSAGE_ARGUMENT_ARRAY,
                                   nil, Ernum, 0, @TmpW[1], MAX_ERROR, nil));
    Tmp := UTF8Encode(TmpW);
  end else begin
    SetLength(Tmp, MAX_ERROR);
    SetLength(Tmp, FormatMessage(FORMAT_MESSAGE_FROM_SYSTEM or
                                 FORMAT_MESSAGE_IGNORE_INSERTS or
                                 FORMAT_MESSAGE_ARGUMENT_ARRAY,
                                 nil, Ernum, 0, @Tmp[1], MAX_ERROR, nil));
  end;
  if Length(Tmp) > 2 then
    Delete(Tmp, Length(Tmp)-1, 2);
  Result := Result + Tmp;
end;

{$ENDIF}

function TZSeconds: integer; inline;
var
  lInfo: Windows.TIME_ZONE_INFORMATION;
begin
  { lInfo.Bias is in minutes }
  // arti-studio: it is what has to be added to the local time to get GMT, so the sign was wrong
  case Windows.GetTimeZoneInformation(@lInfo) of
    0: Result := -lInfo.Bias * 60;
    1: Result := -(lInfo.Bias + lInfo.StandardBias) * 60;
    2: Result := -(lInfo.Bias + lInfo.DaylightBias) * 60;
  else
    Result := 0;
  end;
end;

{$ELSE}
  ; // uses

function LStrError(const Ernum: Longint; const UseUTF8: Boolean = True): string;
begin
  Result := IntToStr(Ernum); // TODO: fix for non-windows winsock users
end;

function TZSeconds: integer; inline;
begin
  Result := 0; // todo: fix for non-windows non unix
end;

{$ENDIF}

function LSocketError: Longint;
begin
  Result := WSAGetLastError;
end;

function CleanError(const Ernum: Longint): Byte;
begin
  Result := Byte(Ernum - 10000);
end;

function fpSelect(const nfds: Integer; const readfds, writefds, exceptfds: PFDSet;
                  const timeout: PTimeVal): Longint; inline;
begin
  Result := Select(nfds, readfds, writefds, exceptfds, timeout);
end;

function fpFD_ISSET(const Socket: Longint; var FDSet: TFDSet): Integer; inline;
begin
  Result := 0;
  if FD_ISSET(Socket, FDSet) then
    Result := 1;
end;

procedure fpFD_SET(const Socket: Longint; var FDSet: TFDSet); inline;
begin
  FD_SET(Socket, FDSet);
end;

procedure fpFD_CLR(const Socket: Longint; var FDSet: TFDSet); inline;
begin
  FD_CLR(Socket, FDSet);
end;

procedure fpFD_ZERO(var FDSet: TFDSet); inline;
begin
  FD_ZERO(FDSet);
end;

function GetHostName(const Address: string): string;
var
  HE: PHostEnt;
  Addr: DWord;
begin
  Result := '';
  HE := nil;
  Addr := inet_addr(PChar(Address));
  HE := gethostbyaddr(@Addr, SizeOf(Addr), AF_INET);
  if Assigned(HE) then
    Result := HE^.h_name;
end;

function GetHostIP(const Name: string): string;
var
  HE: PHostEnt;
  P: PDWord;
begin
  Result := '';
  HE := nil;
  HE := gethostbyname(PChar(Name));
  if Assigned(HE) then begin
    P := Pointer(HE^.h_addr_list[0]);
    Result := NetAddrToStr(P^);
  end;
end;

// arti-studio: getaddrinfo never tells the name that belongs to an address
function GetHostName6(const Address: string): string;
var
  Info: TLSocketAddress;
  Name: array[0..1024] of AnsiChar;
begin
  Result := '';
  if IsHostName(Address) then
    Exit;
  FillChar(Info, SizeOf(Info), 0);
  if FindAddressInfo(Info, AF_INET6, Address, 0)
  and (getnameinfo(@Info, SizeOf(Info.IPv6), @Name, SizeOf(Name), nil, 0, NI_NAMEREQD) = 0) then
    Result := Name;
end;

function GetHostIP6(const Name: string): string;
var
  H: TAddrInfo;
  R: PAddrInfo;
  n: Integer;
begin
  Result := '';
  ZeroMemory(@H, SizeOf(H));
  H.ai_family := AF_INET6;
  H.ai_socktype := SOCK_STREAM;

  n := getaddrinfo(pChar(Name), nil, @H, R);
  if n <> 0 then
    Exit;
  Result := NetAddrToStr6(PInetSockAddr6(R^.ai_addr)^.sin6_addr);
  freeaddrinfo(R);
end;

function SetBlocking(const aHandle: Integer; const aValue: Boolean): Boolean;
const
  BlockAr: array[Boolean] of DWord = (1, 0);
var
  opt: DWord;
begin
  opt := BlockAr[aValue];
  if ioctlsocket(aHandle, Longint(FIONBIO), opt) = SOCKET_ERROR then
    Exit(False);
  Result := True;
end;

procedure SetCloseOnExec(const aHandle: THandle);
begin
{$IFNDEF WINCE}
  SetHandleInformation(aHandle, HANDLE_FLAG_INHERIT, 0);
{$ENDIF}
end;

function IsBlockError(const anError: Integer): Boolean; inline;
begin
  Result := anError = WSAEWOULDBLOCK;
end;

function IsInterruptError(const anError: Integer): Boolean; inline;
begin
  Result := anError = WSAEINTR;
end;

function IsAcceptRetryError(const anError: Integer): Boolean;
begin
  Result := (anError = WSAEWOULDBLOCK) or (anError = WSAEINTR)
         or (anError = WSAECONNRESET) or (anError = WSAECONNABORTED);
end;

function IsNonFatalError(const anError: Integer): Boolean; inline;
begin
  Result := (anError = WSAEINVAL) or (anError = WSAEFAULT)
         or (anError = WSAEOPNOTSUPP) or (anError = WSAEMSGSIZE)
         or (anError = WSAEADDRNOTAVAIL) or (anError = WSAEAFNOSUPPORT)
         or (anError = WSAEDESTADDRREQ);
end;

function IsPipeError(const anError: Integer): Boolean; inline;
begin
  {$WARNING check these ambiguous errors}
  Result := anError = WSAECONNRESET;
end;

{$ELSE}

// unix

  ,Errors, Unix, UnixUtil;

function LStrError(const Ernum: Longint; const UseUTF8: Boolean = True): string;
begin
  Result := ' [' + IntToStr(Ernum) + ']: ' + Errors.StrError(Ernum);
end;

function LSocketError: Longint;
begin
  Result := fpgeterrno;
end;

function CleanError(const Ernum: Longint): Longint; inline;
begin
  Result := Byte(Ernum);
end;

function GetHostName(const Address: string): string;
var
  HE: THostEntry;
begin
  Result := '';
  if GetHostbyAddr(in_addr(StrToHostAddr(Address)), HE) then
    Result := HE.Name
  else if ResolveHostbyAddr(in_addr(StrToHostAddr(Address)), HE) then
    Result := HE.Name;
end;

function GetHostIP(const Name: string): string;
var
  HE: THostEntry;
begin
  Result := '';
  if GetHostByName(Name, HE) then
    Result := HostAddrToStr(Cardinal(HE.Addr)) // for localhost
  else if ResolveHostByName(Name, HE) then
    Result := NetAddrToStr(Cardinal(HE.Addr));
end;

function GetHostName6(const Address: string): string;
var
  HE: THostEntry6;
begin
  Result := '';
{  if GetHostByAddr(StrToHostAddr6(Address), HE) then
    Result := HE.Name
  else} if ResolveHostbyAddr6(StrToHostAddr6(Address), HE) then
    Result := HE.Name;
end;

function GetHostIP6(const Name: string): string;
var
  HE: THostEntry6;
  HE4: THostEntry;
begin
  Result := '';
  // arti-studio: netdb reads only IPv4 addresses from the hosts file
  if SameText(Name, 'localhost') then
    Result := LADDR6_LO
  else if ResolveHostByName6(Name, HE) then
    Result := NetAddrToStr6(HE.Addr)
  else if GetHostByName(Name, HE4) then
    Result := '::ffff:' + HostAddrToStr(Cardinal(HE4.Addr));
end;

function SetBlocking(const aHandle: Integer; const aValue: Boolean): Boolean;
var
  opt: cInt;
begin
  opt := fpfcntl(aHandle, F_GETFL);
  if opt = SOCKET_ERROR then
    Exit(False);

  if aValue then
    opt := opt and not O_NONBLOCK
  else
    opt := opt or O_NONBLOCK;

  if fpfcntl(aHandle, F_SETFL, opt) = SOCKET_ERROR then
    Exit(False);
  Result := True;
end;

procedure SetCloseOnExec(const aHandle: THandle);
begin
  // arti-studio: lspawnfcgi gives a program its socket as descriptor 0
  if aHandle > StdErrorHandle then
    fpfcntl(aHandle, F_SETFD, 1); // FD_CLOEXEC
end;

function IsBlockError(const anError: Integer): Boolean; inline;
begin
  Result := (anError = ESysEWOULDBLOCK) or (anError = ESysENOBUFS);
end;

function IsInterruptError(const anError: Integer): Boolean; inline;
begin
  Result := anError = ESysEINTR;
end;

function IsAcceptRetryError(const anError: Integer): Boolean;
begin
  Result := (anError = ESysEWOULDBLOCK) or (anError = ESysEINTR) or (anError = ESysECONNABORTED);
{$IFDEF LINUX}
  // what has gone wrong with this connection, see accept(2)
  if not Result then
    case anError of
      ESysENETDOWN, ESysEPROTO, ESysENOPROTOOPT, ESysEHOSTDOWN, ESysENONET, ESysEHOSTUNREACH,
      ESysEOPNOTSUPP, ESysENETUNREACH: Result := True;
    end;
{$ENDIF}
end;

function IsNonFatalError(const anError: Integer): Boolean; inline;
begin
  Result := (anError = ESysEINTR) or (anError = ESysEMSGSIZE)
         or (anError = ESysEFAULT) or (anError = ESysEINVAL)
         or (anError = ESysEOPNOTSUPP);
end;

function IsPipeError(const anError: Integer): Boolean; inline;
begin
  Result := anError = ESysEPIPE;
end;

function TZSeconds: Integer; inline;
begin
{$IF FPC_FULLVERSION >= 30204} // arti-studio: was 30301, but 3.2.4 has it as well
  Result := TZInfo.Seconds;
{$ELSE}
  Result := unixutil.TZSeconds;
{$ENDIF}
end;

{$ENDIF}

function SetNoDelay(const aHandle: Integer; const aValue: Boolean): Boolean;
{$IFDEF DARWIN}
const
  TCP_NODELAY = 1;
{$ENDIF}
var
  opt: cbool = false;
begin
  if aValue then
    opt := true;

  if fpsetsockopt(aHandle, LPROTO_TCP, TCP_NODELAY, @opt, SizeOf(opt)) < 0 then
    Exit(False);

  Result := True;
end;

function StrToHostAddr(const IP: string): Cardinal; inline;
begin
  Result := Cardinal(Sockets.StrToHostAddr(IP));
end;

function HostAddrToStr(const Entry: Cardinal): string; inline;
begin
  Result := Sockets.HostAddrToStr(in_addr(Entry));
end;

function StrToNetAddr(const IP: string): Cardinal; inline;
begin
  Result := Cardinal(Sockets.StrToNetAddr(IP));
end;

function NetAddrToStr(const Entry: Cardinal): string; inline;
begin
  Result := Sockets.NetAddrToStr(in_addr(Entry));
end;

function IsHostName(const Address: string): Boolean;
var
  Addr: in_addr;
begin
  // there are names of digits and dots as well
  Result := (Address <> '') and (Pos(':', Address) = 0) and not TryStrToNetAddr(Address, Addr);
end;

function FindAddressInfo(var aAddrInfo: TLSocketAddress; const aFamily: sa_family_t;
  const Address: string; const aPort: Word): Boolean;
var
  Addr: in_addr;
  Addr6: in6_addr;
  IP: string;
begin
  Result := True;
  aAddrInfo.IPv4.sin_family := aFamily;
  aAddrInfo.IPv4.sin_Port := htons(aPort);

  case aFamily of
    LAF_INET  :
      begin
        // arti-studio: nothing and zeros mean every address, for both kinds of sockets
        Addr.s_addr := 0;
        if (Address <> '') and (Address <> '::') and (Address <> LADDR6_ANY)
        and not TryStrToNetAddr(Address, Addr) then begin
          Addr.s_addr := 0;
          Result := IsHostName(Address) and TryStrToNetAddr(GetHostIP(Address), Addr);
          if not Result then
            Addr.s_addr := 0;
        end;
        aAddrInfo.IPv4.sin_Addr := Addr;
      end;
    LAF_INET6 :
      begin
        IP := Address;
        if (IP = '') or (IP = LADDR_ANY) or (IP = LADDR_BR) then
          IP := LADDR6_ANY
        else if TryStrToNetAddr(IP, Addr) then
          IP := '::ffff:' + IP
        else if IsHostName(IP) then
          IP := GetHostIP6(IP);
        Result := TryStrToHostAddr6(IP, Addr6);
        aAddrInfo.IPv6.sin6_addr := StrToNetAddr6(IP);
      end;
  end;
end;

procedure FillAddressInfo(var aAddrInfo: TLSocketAddress; const aFamily: sa_family_t;
  const Address: string; const aPort: Word);
begin
  FindAddressInfo(aAddrInfo, aFamily, Address, aPort);
end;


end.

