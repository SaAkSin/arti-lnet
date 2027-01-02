{ lNet v0.6.2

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

unit lNet;

{$mode objfpc}{$H+}{$T-}
{$interfaces corba}

interface

uses
  Classes, lEvents, lCommon,
  {$i sys/osunits.inc}

const
  { API compatibility, these had to be moved to prevent circular unit usage and a
    fpc bug with inline }
  LADDR_ANY   = lCommon.LADDR_ANY;
  LADDR_BR    = lCommon.LADDR_BR;
  LADDR_LO    = lCommon.LADDR_LO;
  LADDR6_ANY  = lCommon.LADDR6_ANY;
  LADDR6_LO   = lCommon.LADDR6_LO;

type
  TLSocket = class;
  TLComponent = class;
  TLConnection = class;
  TLSession = class;

  { Callback Event procedure for errors }
  TLSocketErrorEvent = procedure(const msg: string; aSocket: TLSocket) of object;

  { Callback Event procedure for others }
  TLSocketEvent = procedure(aSocket: TLSocket) of object;

  { Callback Event procedure for progress reports}
  TLSocketProgressEvent = procedure (aSocket: TLSocket; const Bytes: Integer) of object;

  { TLSocketState }
  TLSocketState = (ssServerSocket, ssBlocking, ssReuseAddress, ssCanSend,
                   ssCanReceive, ssSSLActive, ssNoDelay);

  { TLSocketStates }
  TLSocketStates = set of TLSocketState;

  { TLSocketConnection }
  TLSocketConnectionStatus = (scNone, scConnecting, scConnected, scDisconnecting);

  { TLSocketOperation }
  TLSocketOperation = (soSend, soReceive);

  { TLSocket }

  TLSocket = class(TLHandle)
   protected
    FAddress: TLSocketAddress;
    FPeerAddress: TLSocketAddress;
    FReuseAddress: Boolean;
    FExclusiveAddress: Boolean; // arti-studio: see TLTcp.ExclusiveAddress
    FConnectionStatus: TLSocketConnectionStatus;
    FNextSock: TLSocket;
    FPrevSock: TLSocket;
    FSocketState: TLSocketStates;
    FOnFree: TLSocketEvent;
    FBlocking: Boolean;
    FListenBacklog: Integer;
    FProtocol: Integer;
    FSocketType: Integer;
    FSocketNet: Integer;
    FCreator: TLComponent;
    FSession: TLSession;
    FConnection: TLConnection;
    FRestWaits: Boolean;    // arti-studio: IgnoreWrite is False because Send took only a part
    FLost: Boolean;         // arti-studio: OnDisconnect has to come, see TellEnd
    FHasRead: Boolean;      // arti-studio: the handler of this event has called Get
    FKeep: Boolean;         // arti-studio: DropSocket still needs it
    FAddressLater: Boolean; // arti-studio: see TLTcp.StartLookup
   protected
    function GetConnected: Boolean; virtual; deprecated;
    function GetConnecting: Boolean; virtual; deprecated;
    function GetConnectionStatus: TLSocketConnectionStatus; virtual;
    function GetIPAddressPointer: psockaddr;
    function GetIPAddressLength: TSocklen;

    function SetupSocket(const APort: Word; const Address: string): Boolean; virtual;
    
    function DoSend(const aData; const aSize: Integer): Integer; virtual;
    function DoGet(out aData; const aSize: Integer): Integer; virtual;

    function HandleResult(const aResult: Integer; aOp: TLSocketOperation): Integer; virtual;
    
    function GetLocalPort: Word;
    function GetPeerPort: Word;
    function GetPeerAddress: string;
    function GetLocalAddress: string;
    function SendPossible: Boolean; inline;
    function ReceivePossible: Boolean; inline;

    procedure SetOptions; virtual;
    procedure SetBlocking(const aValue: Boolean);
    procedure SetReuseAddress(const aValue: Boolean);
    procedure SetNoDelay(const aValue: Boolean);

    procedure HardDisconnect(const NoShutdown: Boolean = False);
    procedure SoftDisconnect;

    procedure MarkLost;
    function TellEnd: Boolean; override;
    procedure Forget;
    function Complain(const msg: string): Boolean;
    function TryAccept(const SerSock: TSocket; out aError: Integer): Boolean;
    function ConnectFrom(const aLocal: psockaddr): Boolean;

    function Bail(const msg: string; const ernum: Integer): Boolean;
    
    function LogError(const msg: string; const ernum: Integer): Boolean; virtual;
    
    property SocketType: Integer read FSocketType write FSocketType; // inherit and publicize if you need to set this outside
   public
    constructor Create; override;
    destructor Destroy; override;
    procedure Free; override;
    function Connects: Boolean; override;
    
    function SetState(const aState: TLSocketState; const TurnOn: Boolean = True): Boolean; virtual;
    
    function Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean;
    function Accept(const SerSock: TSocket): Boolean;
    function Connect(const Address: string; const APort: Word; const AIntf: string = LADDR_ANY): Boolean;
    
    function Send(const aData; const aSize: Integer): Integer; virtual;
    function SendMessage(const msg: string): Integer;
    
    function Get(out aData; const aSize: Integer): Integer; virtual;
    function GetMessage(out msg: string): Integer;
    
    procedure Disconnect(const Forced: Boolean = True); virtual;
   public
    property Connected: Boolean read GetConnected; deprecated;
    property Connecting: Boolean read GetConnecting; deprecated;
    property ConnectionStatus: TLSocketConnectionStatus read GetConnectionStatus;
    property ListenBacklog: Integer read FListenBacklog write FListenBacklog;
    property Protocol: Integer read FProtocol write FProtocol;
    property SocketNet: Integer read FSocketNet write FSocketNet;
    property PeerAddress: string read GetPeerAddress;
    property PeerPort: Word read GetPeerPort;
    property LocalAddress: string read GetLocalAddress;
    property LocalPort: Word read GetLocalPort;
    property NextSock: TLSocket read FNextSock write FNextSock;
    property PrevSock: TLSocket read FPrevSock write FPrevSock;
    property SocketState: TLSocketStates read FSocketState;
    property Creator: TLComponent read FCreator;
    property Session: TLSession read FSession;
  end;
  TLSocketClass = class of TLSocket;
  
  { this is the socket used by TLConnection }
  
  TLActionEnum = (acConnect, acAccept, acSend, acReceive, acError);

  { Base interface common to ALL connections }
  
  ILComponent = interface
    procedure Disconnect(const Forced: Boolean = True);
    procedure CallAction;
    
    property SocketClass: TLSocketClass;
    property Host: string;
    property Port: Word;
  end;
  
  { Interface for protools with direct send/get capabilities }

  ILDirect = interface
    function Get(out aData; const aSize: Integer; aSocket: TLSocket = nil): Integer;
    function GetMessage(out msg: string; aSocket: TLSocket = nil): Integer;

    function Send(const aData; const aSize: Integer; aSocket: TLSocket = nil): Integer;
    function SendMessage(const msg: string; aSocket: TLSocket = nil): Integer;
  end;
  
  { Interface for all servers }
  
  ILServer = interface
    function Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean;
  end;

  { Interface for all clients }
  
  ILClient = interface
    function Connect(const Address: string; const APort: Word; const AIntf: string = LADDR_ANY): Boolean; overload;
    function Connect: Boolean; overload;
  end;
  
  { TLComponent }

  TLComponent = class(TComponent, ILComponent)
   protected
    FHost: string;
    FPort: Word;
    FCreator: TLComponent;
    FActive: Boolean;
    procedure SetCreator(AValue: TLComponent); virtual;
   public
    constructor Create(aOwner: TComponent); override;
    procedure Disconnect(const Forced: Boolean = True); virtual; abstract;
    procedure CallAction; virtual; abstract;
   public
    SocketClass: TLSocketClass;
    property Host: string read FHost write FHost;
    property Port: Word read FPort write FPort;
    property Creator: TLComponent read FCreator write SetCreator;
    property Active: Boolean read FActive;
  end;
  
  { TLConnection
    Common ancestor for TLTcp and TLUdp classes. Holds Event properties
    and common variables. }

  TLConnection = class(TLComponent, ILDirect, ILServer, ILClient)
   protected
    FTimeVal: TTimeVal;
    FOnReceive: TLSocketEvent;
    FOnAccept: TLSocketEvent;
    FOnConnect: TLSocketEvent;
    FOnDisconnect: TLSocketEvent;
    FOnCanSend: TLSocketEvent;
    FOnError: TLSocketErrorEvent;
    FRootSock: TLSocket;
    FIterator: TLSocket;
    FID: Integer; // internal number for server
    FEventer: TLEventer;
    FEventerClass: TLEventerClass;
    FTimeout: Integer;
    FListenBacklog: Integer;
    FSession: TLSession;
    FHeldError: string; // arti-studio: see HoldErrors
    FLeft: TLSocket;    // arti-studio: the first one that has left the list of FRootSock, but still waits to be freed
   protected
    function InitSocket(aSocket: TLSocket): TLSocket; virtual;
    
    function GetConnected: Boolean; virtual; abstract;
    function GetCount: Integer; virtual;
    function GetItem(const i: Integer): TLSocket;
    
    function GetTimeout: Integer;
    procedure SetTimeout(const AValue: Integer);
    
    procedure SetEventer(Value: TLEventer);
    procedure SetSession(aSession: TLSession);
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;

    procedure ConnectAction(aSocket: TLHandle); virtual;
    procedure AcceptAction(aSocket: TLHandle); virtual;
    procedure ReceiveAction(aSocket: TLHandle); virtual;
    procedure SendAction(aSocket: TLHandle); virtual;
    procedure ErrorAction(aSocket: TLHandle; const msg: string); virtual;
    
    procedure ConnectEvent(aSocket: TLHandle); virtual;
    procedure DisconnectEvent(aSocket: TLHandle); virtual;
    procedure AcceptEvent(aSocket: TLHandle); virtual;
    procedure ReceiveEvent(aSocket: TLHandle); virtual;
    procedure CanSendEvent(aSocket: TLHandle); virtual;
    procedure ErrorEvent(aSocket: TLHandle; const msg: string); virtual;
    procedure EventerError(const msg: string; Sender: TLEventer);
    
    procedure RegisterWithEventer; virtual;
    procedure LeaveEventer;
    
    procedure FreeSocks(const Forced: Boolean); virtual;
    procedure CloseSocks(aSocket: TLSocket; const Forced: Boolean);
    procedure FreeLeft;
    procedure AddLeft(aSocket: TLSocket);
    procedure RemoveLeft(aSocket: TLSocket);

    procedure HoldError(aSocket: TLHandle; const msg: string);
    procedure HoldErrors(aSocket: TLSocket);
    procedure TellHeld;
    procedure DropSocket(aSocket: TLSocket; msg: string);
    procedure TellError(aSocket: TLSocket; const msg: string);
   public
    constructor Create(aOwner: TComponent); override;
    destructor Destroy; override;
    procedure BeforeDestruction; override;

    function Connect(const Address: string; const APort: Word; const AIntf: string = LADDR_ANY): Boolean; virtual; overload;
    function Connect: Boolean; virtual; overload;
    
    function Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean; virtual; abstract; overload;
    function Listen: Boolean; virtual; overload;
    
    function Get(out aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; virtual; abstract;
    function GetMessage(out msg: string; aSocket: TLSocket = nil): Integer; virtual; abstract;
    
    function Send(const aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; virtual; abstract;
    function SendMessage(const msg: string; aSocket: TLSocket = nil): Integer; virtual; abstract;
    
    function IterNext: Boolean; virtual; abstract;
    procedure IterReset; virtual; abstract;
   public
    property OnError: TLSocketErrorEvent read FOnError write FOnError;
    property OnReceive: TLSocketEvent read FOnReceive write FOnReceive;
    property OnDisconnect: TLSocketEvent read FOnDisconnect write FOnDisconnect;
    property OnCanSend: TLSocketEvent read FOnCanSend write FOnCanSend;
    property Socks[index: Integer]: TLSocket read GetItem; default;
    property Count: Integer read GetCount;
    property Connected: Boolean read GetConnected;
    property ListenBacklog: Integer read FListenBacklog write FListenBacklog;
    property Iterator: TLSocket read FIterator;
    property Timeout: Integer read GetTimeout write SetTimeout;
    property Eventer: TLEventer read FEventer write SetEventer;
    property EventerClass: TLEventerClass read FEventerClass write FEventerClass;
    property Session: TLSession read FSession write SetSession;

    procedure CallAction; override;
  end;
  
  { TLUdp }

  TLUdp = class(TLConnection)
   protected
    FReuseAddress: Boolean;
    function InitSocket(aSocket: TLSocket): TLSocket; override;
    
    function GetConnected: Boolean; override;
    
    procedure ReceiveAction(aSocket: TLHandle); override;
    procedure ErrorAction(aSocket: TLHandle; const msg: string); override;
    
    function Bail(const msg: string): Boolean;
    
    function SetAddress(const Address: string): Boolean;
    procedure SetReuseAddress(const aValue: Boolean);
    procedure SocketGone(aSocket: TLSocket);
   public
    constructor Create(aOwner: TComponent); override;

    function Connect(const Address: string; const APort: Word; const AIntf: string = LADDR_ANY): Boolean; override;
    function Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean; override;
    
    function Get(out aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; override;
    function GetMessage(out msg: string; aSocket: TLSocket = nil): Integer; override;
    
    function SendMessage(const msg: string; aSocket: TLSocket = nil): Integer; override;
    function SendMessage(const msg: string; const Address: string): Integer; overload;
    
    function Send(const aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; override;
    function Send(const aData; const aSize: Integer; const Address: string): Integer; overload;
    
    function IterNext: Boolean; override;
    procedure IterReset; override;

    procedure Disconnect(const Forced: Boolean = True); override;

    { Multicast methods }
    function JoinMulticastGroup(const GroupIP: string; const Intf: string): Boolean;
    function LeaveMulticastGroup(const GroupIP: string; const Intf: string): Boolean;
    function SetMulticastTTL(const TTL: Byte): Boolean;
    function SetMulticastLoop(const Loop: Boolean): Boolean;
   public
    property ReuseAddress: Boolean read FReuseAddress write SetReuseAddress;
  end;
  
  { TLTcp }

  TLTcp = class(TLConnection)
   protected
    FSocketNet: Integer;
    FCount: Integer;
    FReuseAddress: Boolean;
    FExclusiveAddress: Boolean;
    FAcceptFailed: Boolean; // arti-studio: OnError has told it already
    FAcceptTime: QWord;     // arti-studio: of the last failure
    FLookup: TLHandle;      // arti-studio: while a thread looks up the address
    FOnlyList: Boolean;     // arti-studio: see DisconnectList
    function InitSocket(aSocket: TLSocket): TLSocket; override;

    function GetConnected: Boolean; override;
    function GetConnecting: Boolean;
    function GetCount: Integer; override;
    function GetValidSocket: TLSocket;

    procedure SetReuseAddress(const aValue: Boolean);
    procedure SetSocketNet(const aValue: Integer);

    procedure ConnectAction(aSocket: TLHandle); override;
    procedure AcceptAction(aSocket: TLHandle); override;
    procedure ReceiveAction(aSocket: TLHandle); override;
    procedure DropInput(aSocket: TLSocket);
    function SocketInEvent: TLSocket;
    procedure SendAction(aSocket: TLHandle); override;
    procedure ErrorAction(aSocket: TLHandle; const msg: string); override;

    function Bail(const msg: string; aSocket: TLSocket): Boolean;

    procedure SocketDisconnect(aSocket: TLSocket);
    procedure FreeSocks(const Forced: Boolean); override;
    procedure DisconnectList;

    function StartLookup(aSocket: TLSocket; const Address: string; const APort: Word;
                         const AIntf: string): Boolean;
    procedure StopLookup;
    procedure LookupAction(aHandle: TLHandle);
    procedure LookupGone(aHandle: TLHandle);
   public
    constructor Create(aOwner: TComponent); override;

    function Connect(const Address: string; const APort: Word; const AIntf: string = LADDR_ANY): Boolean; override;
    function Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean; override;

    function Get(out aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; override;
    function GetMessage(out msg: string; aSocket: TLSocket = nil): Integer; override;

    function Send(const aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; override;
    function SendMessage(const msg: string; aSocket: TLSocket = nil): Integer; override;

    function IterNext: Boolean; override;
    procedure IterReset; override;

    procedure Disconnect(const Forced: Boolean = True); override;
   public
    property Connecting: Boolean read GetConnecting;
    property OnAccept: TLSocketEvent read FOnAccept write FOnAccept;
    property OnConnect: TLSocketEvent read FOnConnect write FOnConnect;
    property ReuseAddress: Boolean read FReuseAddress write SetReuseAddress;
    // arti-studio: for the next Listen. Without it, Windows lets a program listen on a port of every address while
    // another one has the port of 127.0.0.1, and connections to that address go to the other one. The other systems
    // never allow this.
    property ExclusiveAddress: Boolean read FExclusiveAddress write FExclusiveAddress;
    property SocketNet: Integer read FSocketNet write SetSocketNet;
  end;

  { TLSession }

  TLSession = class(TComponent)
   protected
    FActive: Boolean;
   public
    procedure RegisterWithComponent(aConnection: TLConnection); virtual;

    procedure InitHandle(aHandle: TLHandle); virtual;

    procedure ReceiveEvent(aHandle: TLHandle); virtual;
    procedure SendEvent(aHandle: TLHandle); virtual;
    procedure ErrorEvent(aHandle: TLHandle; const msg: string); virtual;
    procedure ConnectEvent(aHandle: TLHandle); virtual;
    procedure AcceptEvent(aHandle: TLHandle); virtual;
    procedure DisconnectEvent(aHandle: TLHandle); virtual;

    procedure CallReceiveEvent(aHandle: TLHandle); inline;
    procedure CallSendEvent(aHandle: TLHandle); inline;
    procedure CallErrorEvent(aHandle: TLHandle; const msg: string); inline;
    procedure CallConnectEvent(aHandle: TLHandle); inline;
    procedure CallAcceptEvent(aHandle: TLHandle); inline;
    procedure CallDisconnectEvent(aHandle: TLHandle); inline;
   public
    property Active: Boolean read FActive;
  end;

implementation

{$i sys/llookup.inc}

threadvar
  InEvent: TLSocket; // arti-studio: for which OnReceive is called in this thread

//********************************TLSocket*************************************

constructor TLSocket.Create;
begin
  inherited Create;
  FHandle := INVALID_SOCKET;
  FListenBacklog := LDEFAULT_BACKLOG;
  FPrevSock := nil;
  FNextSock := nil;
  FSocketState := [ssCanSend];
  FConnectionStatus := scNone;
  FSocketType := SOCK_STREAM;
  FSocketNet := LAF_INET;
  FProtocol := LPROTO_TCP;
end;

destructor TLSocket.Destroy;
begin
  if Assigned(FOnFree) then
    FOnFree(Self);

  inherited Destroy; // important! must be called before disconnect
  Disconnect(True);
end;

procedure TLSocket.Free;
begin
  FLost := False; // arti-studio: who frees it himself does not want to hear of it
  if not FKeep then
    inherited Free;
end;

// arti-studio: one that is connected may wait to write as well, and has no errors for select then
function TLSocket.Connects: Boolean;
begin
  Result := FConnectionStatus = scConnecting;
end;

function TLSocket.SetState(const aState: TLSocketState; const TurnOn: Boolean = True): Boolean;
begin
  Result := False;

  case aState of
    ssServerSocket      : if TurnOn then
                            FSocketState := FSocketState + [aState]
                          else
                            raise Exception.Create('Can not turn off server socket feature');
                            
    ssBlocking          : SetBlocking(TurnOn);
    ssReuseAddress      : SetReuseAddress(TurnOn);

    ssCanSend,
    ssCanReceive        : if TurnOn then
                            FSocketState := FSocketState + [aState]
                          else
                            FSocketState := FSocketState - [aState];
    
    ssSSLActive         : raise Exception.Create('Can not turn SSL/TLS on in TLSocket instance');
    ssNoDelay           : SetNoDelay(TurnOn);
  end;
  
  Result := True;
end;

procedure TLSocket.Disconnect(const Forced: Boolean = True);
begin
  if Forced then
    HardDisconnect
  else
    SoftDisconnect;
end;

function TLSocket.LogError(const msg: string; const ernum: Integer): Boolean;
begin
  Result := False;
  if Assigned(FOnError) then
    if ernum > 0 then
      FOnError(Self, msg + LStrError(ernum))
    else
      FOnError(Self, msg);
end;

function TLSocket.Bail(const msg: string; const ernum: Integer): Boolean;
var
  Temp: TLHandleErrorEvent;
begin
  Result := False; // return the result for the caller
  if FDispose then // why?
    Exit;
  MarkLost;
  // arti-studio: the handler may free this socket, so it is called only once, and last
  Temp := FOnError;
  FOnError := nil;
  Disconnect(True);
  FOnError := Temp;
  LogError(msg, ernum);
end;

function TLSocket.GetPeerAddress: string;
begin
  Result := '';
  if FSocketType = SOCK_STREAM then
    begin
     If FSocketNet = LAF_INET6 then
          Result := NetAddrtoStr6(FAddress.IPv6.sin6_addr)
       else
          Result := NetAddrtoStr(FAddress.IPv4.sin_addr);
    end
  else
    begin
    if FSocketNet = LAF_INET6 then
        Result :=  NetAddrtoStr6(FPeerAddress.IPv6.sin6_addr)
      else
        Result := NetAddrtoStr(FPeerAddress.IPv4.sin_addr);
    end;
end;

// arti-studio: was made for IPv4 only
function TLSocket.GetLocalAddress: string;
var
  a: TLSocketAddress;
  l: TSocklen;
begin
  Result := '';
  l := SizeOf(a);
  if fpGetSockName(FHandle, @a, @l) = 0 then
    if FSocketNet = LAF_INET6 then
      Result := NetAddrtoStr6(a.IPv6.sin6_addr)
    else
      Result := NetAddrToStr(a.IPv4.sin_addr);
end;

// arti-studio: only tells of it, while TLTcp.ErrorAction ends a connection that is not there yet
function TLSocket.Complain(const msg: string): Boolean;
begin
  Result := False;
  if Assigned(FConnection) and (ConnectionStatus = scConnecting) then
    FConnection.TellError(Self, msg)
  else
    LogError(msg, -1);
end;

function TLSocket.SendPossible: Boolean; inline;
begin
  Result := True;
  if FConnectionStatus <> scConnected then
    Exit(Complain('Can''t send when not connected'));

  if not (ssCanSend in FSocketState) then begin
    if not Assigned(FConnection)
    or not Assigned(FConnection.FOnCanSend) then
      Complain('Send buffer full, try again later'); // arti-studio: TLS may still connect
    Exit(False);
  end;

  if ssServerSocket in FSocketState then
    Exit(LogError('Can''t send on server socket', -1));
end;

function TLSocket.ReceivePossible: Boolean; inline;
begin
  Result := (FConnectionStatus in [scConnected, scDisconnecting])
    and (ssCanReceive in FSocketState) and not (ssServerSocket in FSocketState);
end;

procedure TLSocket.SetOptions;
begin
  SetBlocking(FBlocking);
end;

procedure TLSocket.SetBlocking(const aValue: Boolean);
begin
  if FHandle = INVALID_SOCKET then
    FBlocking := aValue // arti-studio: SetOptions does it later
  else // we already set our socket
    if not lCommon.SetBlocking(FHandle, aValue) then
      Bail('Error on SetBlocking', LSocketError)
    else begin
      FBlocking := aValue;
      if aValue then
        FSocketState := FSocketState + [ssBlocking]
      else
        FSocketState := FSocketState - [ssBlocking];
    end;
end;

procedure TLSocket.SetReuseAddress(const aValue: Boolean);
begin
  if FConnectionStatus = scNone then begin
    FReuseAddress := aValue;
    if aValue then
      FSocketState := FSocketState + [ssReuseAddress]
    else
      FSocketState := FSocketState - [ssReuseAddress];
  end;
end;

procedure TLSocket.HardDisconnect(const NoShutdown: Boolean = False);
var
  NeedsShutdown: Boolean;
  Temp: THandle;
  Problem: string;
begin
  NeedsShutdown := (FConnectionStatus = scConnected) and (FSocketType = SOCK_STREAM)
               and (not (ssServerSocket in FSocketState));
  if NoShutdown then begin
    NeedsShutdown := False;
    MarkLost;
  end;

  Dispose := True;
  FSocketState := FSocketState + [ssCanSend, ssCanReceive];
  FIgnoreWrite := True;
  // arti-studio: scDisconnecting was missing, so Disconnect(False) never closed the socket. One
  // that has never connected nor listened has a handle as well.
  if (FConnectionStatus in [scConnected, scConnecting, scDisconnecting])
  or (FHandle <> INVALID_SOCKET) then begin
    FConnectionStatus := scNone;
    Problem := '';
    if NeedsShutdown then
      // arti-studio: macOS says ENOTCONN when the other end has closed already, which is no error
      if (fpShutDown(FHandle, SHUT_RDWR) <> 0) and (LSocketError <> EsockENOTCONN) then
        Problem := 'Shutdown error' + LStrError(LSocketError);

    if Assigned(FEventer) then
      FEventer.UnregisterHandle(Self);

    Temp := FHandle;
    FHandle := INVALID_SOCKET;
    if (CloseSocket(Temp) <> 0) and (Problem = '') then
      Problem := 'Closesocket error' + LStrError(LSocketError);
    if Problem <> '' then
      LogError(Problem, 0); // arti-studio: last, as the handler may free this socket
  end;
end;

// arti-studio: the other side has ended the connection, or something has gone wrong with it
procedure TLSocket.MarkLost;
begin
  if (FConnectionStatus in [scConnected, scDisconnecting]) and (FSocketType = SOCK_STREAM)
  and not (ssServerSocket in FSocketState)
  and (ConnectionStatus in [scConnected, scDisconnecting]) then // TLS may not be there yet
    FLost := True;
end;

// arti-studio: OnDisconnect comes from here when it did not come from ReceiveAction
function TLSocket.TellEnd: Boolean;
begin
  Result := FLost and Assigned(FConnection);
  FLost := False;
  if Result then
    FConnection.DisconnectEvent(Self);
end;

// arti-studio: the connection goes away, and the eventer may free the socket later
procedure TLSocket.Forget;
begin
  FOnFree := nil;
  FOnRead := nil;
  FOnWrite := nil;
  FOnError := nil;
  FConnection := nil;
end;

procedure TLSocket.SoftDisconnect;
begin
  if FConnectionStatus in [scConnected, scConnecting] then begin
    if  (FConnectionStatus = scConnected) and (not (ssServerSocket in FSocketState))
    and (FSocketType = SOCK_STREAM) then begin
      FConnectionStatus := scDisconnecting;
      IgnoreRead := False; // arti-studio: or nobody would hear that the other side has closed as well
      // arti-studio: as in HardDisconnect. The eventer finds out that the other end has gone.
      if (fpShutDown(FHandle, SHUT_WR) <> 0) and (LSocketError <> EsockENOTCONN) then
        LogError('Shutdown error', LSocketError);
    end else
      HardDisconnect; // UDP or ServerSocket
  end;
end;

procedure TLSocket.SetNoDelay(const aValue: Boolean);
begin
  if FHandle <> INVALID_SOCKET then // we already set our socket
    if not lCommon.SetNoDelay(FHandle, aValue) then
      Bail('Error on SetNoDelay', LSocketError)
    else begin
      if aValue then
        FSocketState := FSocketState + [ssNoDelay]
      else
        FSocketState := FSocketState - [ssNoDelay];
    end;
end;

function TLSocket.GetMessage(out msg: string): Integer;
begin
  Result := 0;
  SetLength(msg, BUFFER_SIZE);
  SetLength(msg, Get(PChar(msg)^, Length(msg)));
  Result := Length(msg);
end;

function TLSocket.Get(out aData; const aSize: Integer): Integer;
begin
  Result := 0;
  
  if aSize = 0 then
    raise Exception.Create('Invalid buffer size 0 in Get');

  if ReceivePossible then begin
    FHasRead := True;
    Result := DoGet(aData, aSize);

    // arti-studio: an empty datagram is a message like any other
    if (Result = 0) and (FSocketType = SOCK_STREAM) then begin
      MarkLost;
      Disconnect(True);
    end;
      
    Result := HandleResult(Result, soReceive);
  end;
end;

function TLSocket.GetConnected: Boolean;
begin
  Result := (FConnectionStatus = scConnected);
end;

function TLSocket.GetConnecting: Boolean;
begin
  Result := FConnectionStatus = scConnecting;
end;

function TLSocket.GetConnectionStatus: TLSocketConnectionStatus;
begin
  Result := FConnectionStatus;
end;

function TLSocket.GetIPAddressPointer: psockaddr;
begin
  case FSocketNet of
    LAF_INET  : Result := psockaddr(@FAddress.IPv4);
    LAF_INET6 : Result := psockaddr(@FAddress.IPv6);
  else
    raise Exception.Create('Unknown socket network type (not IPv4 or IPv6)');
  end;
end;

function TLSocket.GetIPAddressLength: TSocklen;
begin
  case FSocketNet of
    LAF_INET  : Result := SizeOf(FAddress.IPv4);
    LAF_INET6 : Result := SizeOf(FAddress.IPv6);
  else
    raise Exception.Create('Unknown socket network type (not IPv4 or IPv6)');
  end;
end;

function TLSocket.SetupSocket(const APort: Word; const Address: string): Boolean;
var
  Done: Boolean;
  Arg, Opt: Integer;
begin
  Result := false;
  if FConnectionStatus = scNone then begin
    Done := true;
    FHandle := fpSocket(FSocketNet, FSocketType, FProtocol);
    if FHandle = INVALID_SOCKET then
      Exit(Bail('Socket error', LSocketError));
    SetCloseOnExec(FHandle);
    SetOptions;

    Arg := 1;
    if FSocketType = SOCK_DGRAM then begin
      if fpsetsockopt(FHandle, SOL_SOCKET, SO_BROADCAST, @Arg, Sizeof(Arg)) = SOCKET_ERROR then
        Exit(Bail('SetSockOpt error', LSocketError));		
    end;
	
    if FReuseAddress then begin
      Opt := SO_REUSEADDR;
      // Workaround ONLY for ancient Windows NT/2000/XP
      // Modern Windows (Vista+) and all x64 versions don't need this
      {$ifdef WIN32}
      if (Win32Platform = 2) and (Win32MajorVersion < 6) then
        Opt := Integer(not Opt);
      {$endif}
      if fpsetsockopt(FHandle, SOL_SOCKET, Opt, @Arg, Sizeof(Arg)) = SOCKET_ERROR then
        Exit(Bail('SetSockOpt error', LSocketError));
    end;
    {$ifdef WINDOWS}
    if FExclusiveAddress and not FReuseAddress then
      if fpsetsockopt(FHandle, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, @Arg, Sizeof(Arg)) = SOCKET_ERROR then
        Exit(Bail('SetSockOpt error', LSocketError));
    {$endif}
    
    {$ifdef darwin}
    Arg := 1;
    if fpsetsockopt(FHandle, SOL_SOCKET, SO_NOSIGPIPE, @Arg, Sizeof(Arg)) = SOCKET_ERROR then
      Exit(Bail('SetSockOpt error', LSocketError));
    {$endif}
    
    FillAddressInfo(FPeerAddress, FSocketNet, LADDR_BR, aPort);
    if FAddressLater then
      FillAddressInfo(FAddress, FSocketNet, LADDR_ANY, aPort)
    else if not FindAddressInfo(FAddress, FSocketNet, Address, aPort) then
      Exit(Bail(HOST_NOT_FOUND + Address, 0));

    Result  :=  Done;
  end;
end;

function TLSocket.DoSend(const aData; const aSize: Integer): Integer;
begin
  if FSocketType = SOCK_STREAM then
    Result := Sockets.fpSend(FHandle, @aData, aSize, LMSG)
  else
    // arti-studio: was the length of an IPv6 address, which macOS refuses for IPv4
    Result := sockets.fpsendto(FHandle, @aData, aSize, LMSG, @FPeerAddress, GetIPAddressLength);
end;

function TLSocket.DoGet(out aData; const aSize: Integer): Integer;
var
  AddressLength: Longint = SizeOf(FPeerAddress);
begin
  if FSocketType = SOCK_STREAM then
    Result := sockets.fpRecv(FHandle, @aData, aSize, LMSG)
  else begin
    Result := sockets.fpRecvfrom(FHandle, @aData, aSize, LMSG, @FPeerAddress, @AddressLength);
    {$ifdef WINDOWS}
    // arti-studio: the other systems give the first part of a datagram that is too long as well
    if (Result = SOCKET_ERROR) and (LSocketError = WSAEMSGSIZE) then
      Result := aSize;
    {$endif}
  end;
end;

function TLSocket.HandleResult(const aResult: Integer; aOp: TLSocketOperation): Integer;
const
  GSStr: array[TLSocketOperation] of string = ('Send', 'Get');
var
  LastError: Longint;
begin
  Result := aResult;
  if Result = SOCKET_ERROR then begin
    LastError := LSocketError;
    if IsBlockError(LastError) then case aOp of
      soSend:
         begin
           FSocketState := FSocketState - [ssCanSend];
           IgnoreWrite := False;
         end;
      soReceive:
         begin
           FSocketState := FSocketState - [ssCanReceive];
           IgnoreRead := False;
         end;
    end
    {$ifdef WINDOWS}
    // arti-studio: nobody has received an earlier datagram. This one is not to blame.
    else if (FSocketType = SOCK_DGRAM) and (aOp = soReceive)
    and ((LastError = WSAECONNRESET) or (LastError = WSAENETRESET)) then
    {$endif}
    // arti-studio: one address that cannot be reached is no reason to stop talking to the others
    else if IsNonFatalError(LastError) or ((aOp = soSend) and (FSocketType = SOCK_DGRAM)) then
      LogError(GSStr[aOp] + ' error', LastError) // non fatals don't cause disconnect
    else if (aOp = soSend) and IsPipeError(LastError) then begin
      HardDisconnect(True); {$warning check if we need aOp = soSend in the IF, perhaps bad recv is possible?}
      LogError(GSStr[aOp] + ' error', LastError); // arti-studio: last, as the handler may free it
    end else
      Bail(GSStr[aOp] + ' error', LastError);
      
    Result := 0;
  end;
end;

// arti-studio: FAddress has the other end when this one has connected or was accepted
function TLSocket.GetLocalPort: Word;
var
  a: TLSocketAddress;
  l: TSocklen;
begin
  l := SizeOf(a);
  if fpGetSockName(FHandle, @a, @l) = 0 then
    Result := ntohs(a.IPv4.sin_port)
  else
    Result := ntohs(FAddress.IPv4.sin_port);
end;

function TLSocket.GetPeerPort: Word;
begin
  if (FSocketType = SOCK_STREAM) and not (ssServerSocket in FSocketState) then
    Result := ntohs(FAddress.IPv4.sin_port)
  else
    Result := ntohs(FPeerAddress.IPv4.sin_port);
end;

function TLSocket.Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean;
begin
  Result := False;

  if FConnectionStatus <> scNone then
    Disconnect(True);

  if not SetupSocket(APort, AIntf) then
    Exit;
  if fpBind(FHandle, GetIPAddressPointer, GetIPAddressLength) = SOCKET_ERROR then
    Bail('Error on bind', LSocketError)
  else
    Result := true;
  if (FSocketType = SOCK_STREAM) and Result then
    if fpListen(FHandle, FListenBacklog) = SOCKET_ERROR then
      Result := Bail('Error on Listen', LSocketError)
    else
      Result := true;
end;

function TLSocket.Accept(const sersock: TSocket): Boolean;
var
  Error: Integer;
begin
  Result := TryAccept(sersock, Error);
  if Error <> 0 then
    Bail('Error on accept', Error);
end;

function TLSocket.TryAccept(const SerSock: TSocket; out aError: Integer): Boolean;
var
  AddressLength: tsocklen;
begin
  Result := false;
  aError := 0;
  AddressLength := GetIPAddressLength;

  if FConnectionStatus <> scNone then
    Disconnect(True);

  FHandle := fpAccept(sersock, GetIPAddressPointer, @AddressLength);
  if FHandle <> INVALID_SOCKET then begin
    SetCloseOnExec(FHandle);
    SetOptions;
    Result := FHandle <> INVALID_SOCKET;
  end else
    aError := LSocketError;
end;

function TLSocket.Connect(const Address: string; const aPort: Word; const AIntf: string): Boolean;
var
  Target: string;
  LocalAddr: TLSocketAddress;
begin
  Result := False;

  if FConnectionStatus <> scNone then
    Disconnect(True);

  Target := Address;
  {$ifdef WINDOWS}
  // arti-studio: zeros mean this computer only on the other systems
  if (Target = '') and (FSocketNet = LAF_INET) then
    Target := GetHostIP('');
  {$endif}
  if SetupSocket(APort, Target) then begin
    // Bind to local interface if specified
    if not IsAnyAddress(AIntf) then begin
      FillChar(LocalAddr, SizeOf(LocalAddr), 0);
      if not FindAddressInfo(LocalAddr, FSocketNet, AIntf, 0) then
        Exit(Bail(HOST_NOT_FOUND + AIntf, 0));
      Result := ConnectFrom(@LocalAddr);
    end else
      Result := ConnectFrom(nil);
  end;
end;

function TLSocket.ConnectFrom(const aLocal: psockaddr): Boolean;
{$ifndef LINUX}
var
  Error: Integer;
{$endif}
begin
  if Assigned(aLocal) and (fpBind(FHandle, aLocal, GetIPAddressLength) = SOCKET_ERROR) then
    Exit(Bail('Error binding to local interface', LSocketError));

  {$ifdef LINUX}
  fpConnect(FHandle, GetIPAddressPointer, GetIPAddressLength);
  {$else}
  // arti-studio: only Linux tells of it later when it fails at once
  if fpConnect(FHandle, GetIPAddressPointer, GetIPAddressLength) = SOCKET_ERROR then begin
    Error := LSocketError;
    if (Error <> {$ifdef UNIX}ESysEINPROGRESS{$else}WSAEINPROGRESS{$endif})
    and not IsBlockError(Error) and not IsInterruptError(Error) then
      Exit(Bail('Error on connect', Error));
  end;
  {$endif}
  FConnectionStatus := scConnecting;
  Result := True;
end;

function TLSocket.SendMessage(const msg: string): Integer;
begin
  Result := Send(PChar(msg)^, Length(msg));
end;

function TLSocket.Send(const aData; const aSize: Integer): Integer;
begin
  Result := 0;
  
  if aSize = 0 then
    raise Exception.Create('Invalid buffersize 0 in Send');

  if SendPossible then begin
    if aSize <= 0 then begin
      LogError('Send error: Size <= 0', -1);
      Exit(0);
    end;

    Result := HandleResult(DoSend(aData, aSize), soSend);

    // arti-studio: OnCanSend comes when there is space for the rest. Another Send may take it
    // before. After a result of 0, a handler may have freed this socket.
    if (Result > 0) and (Result < aSize) and IgnoreWrite then begin
      FRestWaits := True;
      IgnoreWrite := False;
    end else if (Result >= aSize) and FRestWaits then begin
      FRestWaits := False;
      IgnoreWrite := True;
    end;
  end;
end;

//*******************************TLComponent*********************************

procedure TLComponent.SetCreator(AValue: TLComponent);
begin
  FCreator := aValue;
end;

constructor TLComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  FCreator := Self;
end;

//*******************************TLConnection*********************************

constructor TLConnection.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);

  FHost := '';
  FPort := 0;
  FListenBacklog := LDEFAULT_BACKLOG;
  FTimeout := 0;
  SocketClass := TLSocket;
  FOnReceive := nil;
  FOnError := nil;
  FOnDisconnect := nil;
  FOnCanSend := nil;
  FOnConnect := nil;
  FOnAccept := nil;
  FTimeVal.tv_sec := 0;
  FTimeVal.tv_usec := 0;
  FIterator := nil;
  FEventer := nil;
  FEventerClass := BestEventerClass;
end;

destructor TLConnection.Destroy;

  procedure ForgetAll(aSocket: TLSocket);
  begin
    while Assigned(aSocket) do begin
      aSocket.Forget;
      aSocket := aSocket.NextSock;
    end;
  end;

begin
  // arti-studio: in an event, the eventer frees the sockets after this object has gone
  ForgetAll(FRootSock);
  ForgetAll(FLeft);
  FreeSocks(True);
  FreeLeft;
  LeaveEventer;
  inherited Destroy;
end;

// arti-studio: before the first destructor, as the events of the other threads need all that is here
procedure TLConnection.BeforeDestruction;
begin
  if Assigned(FEventer) then
    FEventer.StopThreads;
  inherited BeforeDestruction;
end;

function TLConnection.Connect(const Address: string; const APort: Word; const AIntf: string): Boolean;
begin
  FHost := Address;
  FPort := aPort;
  Result := False;
end;

function TLConnection.Connect: Boolean;
begin
  Result := Connect(FHost, FPort);
end;

function TLConnection.Listen: Boolean;
begin
  Result := Listen(FPort, FHost);
end;

procedure TLConnection.SetSession(aSession: TLSession);
begin
  if FSession = aSession then Exit;

  if FActive then
    raise Exception.Create('Cannot change session on active component');

  FSession := aSession;
  if Assigned(FSession) then begin
    FSession.FreeNotification(Self);
    FSession.RegisterWithComponent(Self);
  end;
end;

procedure TLConnection.Notification(AComponent: TComponent;
  Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  
  if (Operation = opRemove) and (AComponent = FSession) then
    FSession := nil;
end;

function TLConnection.InitSocket(aSocket: TLSocket): TLSocket;
begin
  FActive := True; // once we got a socket, we're considered active
  aSocket.OnRead := @ReceiveAction;
  aSocket.OnWrite := @SendAction;
  aSocket.OnError := @ErrorAction;
  aSocket.ListenBacklog := FListenBacklog;
  aSocket.FCreator := FCreator;
  aSocket.FConnection := Self;
  aSocket.FSession := FSession;
  if Assigned(FSession) then
    FSession.InitHandle(aSocket);
  Result := aSocket;
end;

function TLConnection.GetCount: Integer;
begin
  Result := 1;
end;

function TLConnection.GetItem(const i: Integer): TLSocket;
var
  Tmp: TLSocket;
  Jumps: Integer;
begin
  Result := nil;
  Tmp := FRootSock;
  Jumps := 0;
  if not Assigned(Tmp) then
    Exit;
  while Assigned(Tmp.NextSock) and (Jumps < i) do begin
    Tmp := Tmp.NextSock;
    Inc(Jumps);
  end;
  if Jumps = i then
    Result := Tmp;
end;

function TLConnection.GetTimeout: Integer;
begin
  if Assigned(FEventer) then
    Result := FEventer.Timeout
  else
    Result := FTimeout;
end;

procedure TLConnection.ConnectAction(aSocket: TLHandle);
begin
end;

procedure TLConnection.AcceptAction(aSocket: TLHandle);
begin
end;

procedure TLConnection.ReceiveAction(aSocket: TLHandle);
begin
end;

procedure TLConnection.SendAction(aSocket: TLHandle);
begin
  with TLSocket(aSocket) do begin
    SetState(ssCanSend);
    FRestWaits := False;
    IgnoreWrite := True;

    if Assigned(FSession) then
      FSession.SendEvent(aSocket)
    else
      CanSendEvent(aSocket);
  end;
end;

procedure TLConnection.ErrorAction(aSocket: TLHandle; const msg: string);
begin
end;

procedure TLConnection.ConnectEvent(aSocket: TLHandle);
begin
  if Assigned(FOnConnect) then
    FOnConnect(TLSocket(aSocket));
end;

procedure TLConnection.DisconnectEvent(aSocket: TLHandle);
begin
  if Assigned(FOnDisconnect) then
    FOnDisconnect(TLSocket(aSocket));
end;

procedure TLConnection.AcceptEvent(aSocket: TLHandle);
begin
  if Assigned(FOnAccept) then
    FOnAccept(TLSocket(aSocket));
end;

procedure TLConnection.ReceiveEvent(aSocket: TLHandle);
begin
  if Assigned(FOnReceive) then
    FOnReceive(TLSocket(aSocket));
end;

procedure TLConnection.CanSendEvent(aSocket: TLHandle);
begin
  if Assigned(FOnCanSend) then
    FOnCanSend(TLSocket(aSocket));
end;

procedure TLConnection.ErrorEvent(aSocket: TLHandle; const msg: string);
begin
  if Assigned(FOnError) then
    FOnError(msg, TLSocket(aSocket));
end;

procedure TLConnection.SetTimeout(const AValue: Integer);
begin
  if Assigned(FEventer) then
    FEventer.Timeout := aValue;
  FTimeout := aValue;
end;

procedure TLConnection.SetEventer(Value: TLEventer);
begin
  if FEventer = Value then
    Exit;
  LeaveEventer;
  FEventer := Value;
  if Assigned(FEventer) then
    FEventer.AddRef;
end;

// arti-studio: others may still use the eventer, and its errors came here
procedure TLConnection.LeaveEventer;
var
  Temp: TLEventer;
  Handler: TLEventerErrorEvent;
begin
  Temp := FEventer;
  FEventer := nil;
  if not Assigned(Temp) then
    Exit;
  Handler := Temp.OnError;
  if TMethod(Handler).Data = Pointer(Self) then
    Temp.OnError := nil;
  Temp.DeleteRef;
end;

procedure TLConnection.EventerError(const msg: string; Sender: TLEventer);
begin
  ErrorEvent(nil, msg);
end;

procedure TLConnection.RegisterWithEventer;
begin
  if not Assigned(FEventer) then begin
    FEventer := FEventerClass.Create;
    FEventer.OnError := @EventerError;
  end;

  if Assigned(FRootSock) and not FRootSock.FAddressLater then
    FEventer.AddHandle(FRootSock);

  if (FEventer.Timeout = 0) and (FTimeout <> 0) then
    FEventer.Timeout := FTimeout
  else
    FTimeout := FEventer.Timeout;
end;

procedure TLConnection.FreeSocks(const Forced: Boolean);
var
  Tmp: TLSocket;
begin
  Tmp := FRootSock;
  FRootSock := nil; // arti-studio: they leave the list all at once
  FIterator := nil;
  FHeldError := '';
  CloseSocks(Tmp, Forced);
end;

// arti-studio: those that still wait for the other end after Disconnect(False), or for the end of an event. They may
// be in another eventer than the one that this object has now.
procedure TLConnection.FreeLeft;
var
  Tmp: TLSocket;
begin
  Tmp := FLeft;
  FLeft := nil;
  CloseSocks(Tmp, True);
end;

procedure TLConnection.CloseSocks(aSocket: TLSocket; const Forced: Boolean);
var
  Tmp, Tmp2: TLSocket;
  Temp: TLHandleErrorEvent;
begin
  Tmp := aSocket;
  while Assigned(Tmp) do begin
    Tmp2 := Tmp;
    Tmp := Tmp.NextSock;
    Tmp2.FOnFree := nil;
    // arti-studio: the handler of OnError may free the others, so it comes after the last one
    Temp := Tmp2.FOnError;
    if TMethod(Temp).Data = Pointer(Self) then
      Tmp2.FOnError := @HoldError;
    Tmp2.Disconnect(Forced);
    Tmp2.FOnError := Temp;
    if not Forced or (Assigned(Tmp2.Eventer) and Tmp2.Eventer.InLoop) then
      AddLeft(Tmp2);
    if Forced then
      Tmp2.Free;
  end;
end;

// arti-studio: a socket leaves FLeft when it is freed, which may be in another thread
procedure TLConnection.AddLeft(aSocket: TLSocket);
begin
  if aSocket.FConnection <> Self then // Destroy does not want to hear of it
    Exit;
  LockHandles;
  aSocket.FOnFree := @RemoveLeft;
  aSocket.FPrevSock := nil;
  aSocket.FNextSock := FLeft;
  if Assigned(FLeft) then
    FLeft.FPrevSock := aSocket;
  FLeft := aSocket;
  UnlockHandles;
end;

procedure TLConnection.RemoveLeft(aSocket: TLSocket);
begin
  LockHandles;
  if aSocket = FLeft then
    FLeft := aSocket.FNextSock;
  if Assigned(aSocket.FPrevSock) then
    aSocket.FPrevSock.FNextSock := aSocket.FNextSock;
  if Assigned(aSocket.FNextSock) then
    aSocket.FNextSock.FPrevSock := aSocket.FPrevSock;
  UnlockHandles;
end;

// arti-studio: the last thing that Disconnect does
procedure TLConnection.TellHeld;
var
  Problem: string;
begin
  Problem := FHeldError;
  FHeldError := '';
  if Problem <> '' then
    TellError(nil, Problem);
end;

procedure TLConnection.HoldError(aSocket: TLHandle; const msg: string);
begin
  if FHeldError = '' then
    FHeldError := msg;
end;

// arti-studio: what goes wrong while a socket is set up is told by DropSocket, when this object
// does not need the socket anymore
procedure TLConnection.HoldErrors(aSocket: TLSocket);
begin
  FHeldError := '';
  aSocket.OnError := @HoldError;
end;

// arti-studio: for a socket that is in no eventer. The handler of OnError may connect again or
// free this object, so nothing comes after it. msg is not const, as FHeldError changes then.
procedure TLConnection.DropSocket(aSocket: TLSocket; msg: string);
begin
  if aSocket = FRootSock then
    FRootSock := nil;
  if aSocket = FIterator then
    FIterator := nil;
  aSocket.FOnFree := nil;
  aSocket.Disconnect(True);
  aSocket.FKeep := True;
  try
    if msg <> '' then
      TellError(aSocket, msg);
  finally
    aSocket.FKeep := False;
    aSocket.Forget;
    aSocket.Free;
  end;
end;

// arti-studio: a session finds its connection through the socket
procedure TLConnection.TellError(aSocket: TLSocket; const msg: string);
begin
  if Assigned(FSession) and Assigned(aSocket) then
    FSession.ErrorEvent(aSocket, msg)
  else
    ErrorEvent(aSocket, msg);
end;

procedure TLConnection.CallAction;
var
  Temp: TLEventer;
begin
  Temp := FEventer;
  if not Assigned(Temp) then
    Exit;
  Temp.AddRef; // arti-studio: an event may free this object, and the eventer with it
  try
    if not Temp.CheckHandles then
      Temp.CallAction;
  finally
    Temp.DeleteRef;
  end;
end;

//*******************************TLUdp*********************************

constructor TLUdp.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  FTimeVal.tv_usec := 0;
  FTimeVal.tv_sec := 0;
end;

procedure TLUdp.Disconnect(const Forced: Boolean = True);
begin
  FreeSocks(True); // arti-studio: in an event, the eventer frees the socket afterwards
  TellHeld;
end;

function TLUdp.Connect(const Address: string; const APort: Word; const AIntf: string): Boolean;
var
  Sock: TLSocket;
  LocalAddr: TLSocketAddress;
begin
  Result := inherited Connect(Address, aPort, AIntf);

  if Assigned(FRootSock) then
    Disconnect(True);

  Sock := InitSocket(SocketClass.Create);
  FRootSock := Sock;
  FIterator := Sock;
  HoldErrors(Sock);

  Result := Sock.SetupSocket(APort, LADDR_ANY);

  // Bind to local interface if specified
  if Result and not IsAnyAddress(AIntf) then begin
    FillChar(LocalAddr, SizeOf(LocalAddr), 0);
    if not FindAddressInfo(LocalAddr, Sock.FSocketNet, AIntf, 0) then
      Result := Sock.Bail(HOST_NOT_FOUND + AIntf, 0)
    else if fpBind(Sock.FHandle, @LocalAddr, Sock.GetIPAddressLength) = SOCKET_ERROR then
      Result := Sock.Bail('Error binding to local interface', LSocketError);
  end;

  if Result and not FindAddressInfo(Sock.FPeerAddress, Sock.FSocketNet, Address, aPort) then
    Result := Sock.Bail(HOST_NOT_FOUND + Address, 0);

  if Result then begin
    Sock.OnError := @ErrorAction;
    Sock.FConnectionStatus := scConnected;
    RegisterWithEventer;
  end else
    DropSocket(Sock, FHeldError);
end;

function TLUdp.Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean;
var
  Sock: TLSocket;
begin
  if Assigned(FRootSock) then
    Disconnect(True);

  Sock := InitSocket(SocketClass.Create);
  FRootSock := Sock;
  FIterator := Sock;
  HoldErrors(Sock);

  Sock.SetReuseAddress(FReuseAddress);
  Result := Sock.Listen(APort, AIntf);
  if Result then begin
    Sock.OnError := @ErrorAction;
    FillAddressInfo(Sock.FPeerAddress, Sock.FSocketNet, LADDR_BR, aPort);
  
    Sock.FConnectionStatus := scConnected;
    RegisterWithEventer;
  end else
    DropSocket(Sock, FHeldError);
end;

function TLUdp.Bail(const msg: string): Boolean;
begin
  Result := False;

  Disconnect(True);

  TellError(nil, msg);
end;

// arti-studio: False when there is no such host. Then the address stays as it was.
function TLUdp.SetAddress(const Address: string): Boolean;
var
  n: Integer;
  s: string;
  p: Word;
  Info: TLSocketAddress;
begin
  s := Address;
  p := FRootSock.PeerPort;
  // arti-studio: an IPv6 address has colons itself, and stands in brackets before a port
  n := LastDelimiter(':', Address);
  if (n > 1) and ((Pos(':', Address) = n) or (Address[n - 1] = ']')) then begin
    s := Copy(Address, 1, n-1);
    p := Word(StrToInt(Copy(Address, n+1, Length(Address))));
  end;
  if (s <> '') and (s[1] = '[') and (s[Length(s)] = ']') then
    s := Copy(s, 2, Length(s) - 2);

  Info := FRootSock.FPeerAddress;
  Result := FindAddressInfo(Info, FRootSock.FSocketNet, s, p);
  if Result then
    FRootSock.FPeerAddress := Info
  else
    FRootSock.LogError(HOST_NOT_FOUND + s, 0);
end;

procedure TLUdp.SetReuseAddress(const aValue: Boolean);
begin
  if (not FActive) or (not Assigned(FRootSock)) then
    FReuseAddress := aValue;
end;

function TLUdp.InitSocket(aSocket: TLSocket): TLSocket;
begin
  aSocket.SocketType := SOCK_DGRAM;
  aSocket.Protocol := LPROTO_UDP;
  aSocket.FOnFree := @SocketGone;
  Result := inherited InitSocket(aSocket); // call last, to make sure sessions get their turn in overriding
end;

// arti-studio: the eventer frees it after an error
procedure TLUdp.SocketGone(aSocket: TLSocket);
begin
  if aSocket = FRootSock then
    FRootSock := nil;
  if aSocket = FIterator then
    FIterator := nil;
end;

procedure TLUdp.ReceiveAction(aSocket: TLHandle);
begin
  with TLSocket(aSocket) do begin
    SetState(ssCanReceive);
    if Assigned(FSession) then
      FSession.ReceiveEvent(aSocket)
    else
      ReceiveEvent(aSocket);
  end;
end;

procedure TLUdp.ErrorAction(aSocket: TLHandle; const msg: string);
begin
  if Assigned(FSession) then
    FSession.ErrorEvent(aSocket, msg)
  else
    ErrorEvent(aSocket, msg);
end;

function TLUdp.IterNext: Boolean;
begin
  Result := False;
end;

procedure TLUdp.IterReset;
begin
end;

function TLUdp.JoinMulticastGroup(const GroupIP: string; const Intf: string): Boolean;
var
  err: integer;
  mreq4: TImReq;
  mreq6: TIPv6MReq;
  InterfaceIndex: Cardinal;
begin
  Result := False;
  if not Assigned(FRootSock) then
    Exit;

  // Check if IPv4 or IPv6
  if FRootSock.SocketNet = LAF_INET then begin
    // IPv4 multicast
    FillChar(mreq4, SizeOf(mreq4), 0);
    mreq4.imr_multicast.s_addr := StrToNetAddr(GroupIP).s_addr;
    mreq4.imr_interface.s_addr := StrToNetAddr(Intf).s_addr;

    err := fpSetSockOpt(FRootSock.Handle, IPPROTO_IP, lCommon.IP_ADD_MEMBERSHIP, @mreq4, SizeOf(mreq4));
    Result := (err = 0);
  end
  else if FRootSock.SocketNet = LAF_INET6 then begin
    // IPv6 multicast
    FillChar(mreq6, SizeOf(mreq6), 0);
    mreq6.ipv6mr_multiaddr := StrToNetAddr6(GroupIP);

    // Intf for IPv6 is interface index as string (e.g., "0" for any, "1" for first interface)
    // If empty or "0", use 0 (any interface)
    if (Intf = '') or (Intf = '0') or (Intf = '::') then
      InterfaceIndex := 0
    else
      InterfaceIndex := StrToIntDef(Intf, 0);

    mreq6.ipv6mr_interface := InterfaceIndex;

    err := fpSetSockOpt(FRootSock.Handle, lCommon.IPPROTO_IPV6, lCommon.IPV6_ADD_MEMBERSHIP, @mreq6, SizeOf(mreq6));
    Result := (err = 0);
  end;
end;

function TLUdp.LeaveMulticastGroup(const GroupIP: string; const Intf: string): Boolean;
var
  err: integer;
  mreq4: TImReq;
  mreq6: TIPv6MReq;
  InterfaceIndex: Cardinal;
begin
  Result := False;
  if not Assigned(FRootSock) then
    Exit;

  // Check if IPv4 or IPv6
  if FRootSock.SocketNet = LAF_INET then begin
    // IPv4 multicast
    FillChar(mreq4, SizeOf(mreq4), 0);
    mreq4.imr_multicast.s_addr := StrToNetAddr(GroupIP).s_addr;
    mreq4.imr_interface.s_addr := StrToNetAddr(Intf).s_addr;

    err := fpSetSockOpt(FRootSock.Handle, IPPROTO_IP, lCommon.IP_DROP_MEMBERSHIP, @mreq4, SizeOf(mreq4));
    Result := (err = 0);
  end
  else if FRootSock.SocketNet = LAF_INET6 then begin
    // IPv6 multicast
    FillChar(mreq6, SizeOf(mreq6), 0);
    mreq6.ipv6mr_multiaddr := StrToNetAddr6(GroupIP);

    if (Intf = '') or (Intf = '0') or (Intf = '::') then
      InterfaceIndex := 0
    else
      InterfaceIndex := StrToIntDef(Intf, 0);

    mreq6.ipv6mr_interface := InterfaceIndex;

    err := fpSetSockOpt(FRootSock.Handle, lCommon.IPPROTO_IPV6, lCommon.IPV6_DROP_MEMBERSHIP, @mreq6, SizeOf(mreq6));
    Result := (err = 0);
  end;
end;

function TLUdp.SetMulticastTTL(const TTL: Byte): Boolean;
var
  err: integer;
  Value: Byte;
  Hops: Integer;
begin
  Result := False;
  if not Assigned(FRootSock) then
    Exit;

  // Check if IPv4 or IPv6
  if FRootSock.SocketNet = LAF_INET then begin
    // IPv4 uses TTL (byte)
    Value := TTL;
    err := fpSetSockOpt(FRootSock.Handle, IPPROTO_IP, lCommon.IP_MULTICAST_TTL, @Value, SizeOf(Value));
    Result := (err = 0);
  end
  else if FRootSock.SocketNet = LAF_INET6 then begin
    // IPv6 uses Hops (integer)
    Hops := TTL;
    err := fpSetSockOpt(FRootSock.Handle, lCommon.IPPROTO_IPV6, lCommon.IPV6_MULTICAST_HOPS, @Hops, SizeOf(Hops));
    Result := (err = 0);
  end;
end;

function TLUdp.SetMulticastLoop(const Loop: Boolean): Boolean;
var
  err: integer;
  {$IFDEF WINDOWS}
  Value: Cardinal;
  {$ELSE}
  Value: Byte;
  {$ENDIF}
  Value6: Integer;
begin
  Result := False;
  if not Assigned(FRootSock) then
    Exit;

  if FRootSock.SocketNet = LAF_INET then begin
    if Loop then
      Value := 1
    else
      Value := 0;
    err := fpSetSockOpt(FRootSock.Handle, IPPROTO_IP, lCommon.IP_MULTICAST_LOOP, @Value, SizeOf(Value));
    Result := (err = 0);
  end
  else if FRootSock.SocketNet = LAF_INET6 then begin
    if Loop then
      Value6 := 1
    else
      Value6 := 0;
    err := fpSetSockOpt(FRootSock.Handle, lCommon.IPPROTO_IPV6, lCommon.IPV6_MULTICAST_LOOP, @Value6, SizeOf(Value6));
    Result := (err = 0);
  end;
end;

function TLUdp.GetConnected: Boolean;
begin
  Result := False;
  if Assigned(FRootSock) then
  Result := FRootSock.ConnectionStatus = scConnected;
end;

function TLUdp.Get(out aData; const aSize: Integer; aSocket: TLSocket): Integer;
begin
  Result := 0;
  if Assigned(FRootSock) then
    Result := FRootSock.Get(aData, aSize);
end;

function TLUdp.GetMessage(out msg: string; aSocket: TLSocket): Integer;
begin
  Result := 0;
  if Assigned(FRootSock) then
    Result := FRootSock.GetMessage(msg);
end;

function TLUdp.SendMessage(const msg: string; aSocket: TLSocket = nil): Integer;
begin
  Result := 0;
  if Assigned(FRootSock) then
    Result := FRootSock.SendMessage(msg)
end;

function TLUdp.SendMessage(const msg: string; const Address: string): Integer;
begin
  Result := 0;
  if Assigned(FRootSock) and SetAddress(Address) then
    Result := FRootSock.SendMessage(msg);
end;

function TLUdp.Send(const aData; const aSize: Integer; aSocket: TLSocket): Integer;
begin
  Result := 0;
  if Assigned(FRootSock) then
    Result := FRootSock.Send(aData, aSize)
end;

function TLUdp.Send(const aData; const aSize: Integer; const Address: string
  ): Integer;
begin
  Result := 0;
  if Assigned(FRootSock) and SetAddress(Address) then
    Result := FRootSock.Send(aData, aSize);
end;

//******************************TLTcp**********************************

constructor TLTcp.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  FSocketNet := LAF_INET; // default to IPv4
  FIterator  := nil;
  FCount     := 0;
  FRootSock  := nil;
end;

function TLTcp.Connect(const Address: string; const APort: Word; const AIntf: string): Boolean;
var
  Sock: TLSocket;
begin
  Result := inherited Connect(Address, aPort, AIntf);

  if Assigned(FRootSock) then
    DisconnectList;

  Sock := InitSocket(SocketClass.Create);
  FRootSock := Sock;
  HoldErrors(Sock);
  // arti-studio: the program does not wait for a name server
  if (IsHostName(Address) or IsHostName(AIntf)) and StartLookup(Sock, Address, aPort, AIntf) then
    Result := Sock.SetupSocket(aPort, Address)
  else
    Result := Sock.Connect(Address, aPort, AIntf);

  if Result then begin
    Sock.OnError := @ErrorAction;
    Sock.FConnectionStatus := scConnecting;
    Inc(FCount);
    FIterator := Sock;
    RegisterWithEventer;
    if Assigned(FLookup) then
      FEventer.AddHandle(FLookup);
  end else begin
    StopLookup;
    DropSocket(Sock, FHeldError);
  end;
end;

function TLTcp.Listen(const APort: Word; const AIntf: string = LADDR_ANY): Boolean;
var
  Sock: TLSocket;
begin
  if Assigned(FRootSock) then
    DisconnectList;
  
  Sock := InitSocket(SocketClass.Create);
  FRootSock := Sock;
  FAcceptFailed := False;
  HoldErrors(Sock);
  Sock.SetReuseAddress(FReuseAddress);
  Sock.FExclusiveAddress := FExclusiveAddress;
  Result := Sock.Listen(APort, AIntf);
  if Result then begin
    Sock.OnError := @ErrorAction;
    Sock.SetState(ssServerSocket);
    Sock.FConnectionStatus := scConnected;
    FIterator := Sock;
    Inc(FCount);
    RegisterWithEventer;
  end else
    DropSocket(Sock, FHeldError);
end;

function TLTcp.Bail(const msg: string; aSocket: TLSocket): Boolean;
begin
  Result  :=  False;

  // arti-studio: the handler may connect again or free this object, so Disconnect comes first
  if not Assigned(aSocket) then
    DisconnectList;

  try
    TellError(aSocket, msg);
  finally // arti-studio: or the eventer tells it again and again
    if Assigned(aSocket) then
      aSocket.Disconnect(True);
  end;
end;

// arti-studio: a thread looks up the name, and the socket connects in LookupAction. False when this
// program cannot have threads. Then Connect waits.
function TLTcp.StartLookup(aSocket: TLSocket; const Address: string; const APort: Word;
  const AIntf: string): Boolean;
begin
  FLookup := NewLookup(aSocket.SocketNet, Address, APort, AIntf);
  Result := Assigned(FLookup);
  if Result then begin
    FLookup.OnRead := @LookupAction;
    TLLookup(FLookup).OnGone := @LookupGone;
  end;
  aSocket.FAddressLater := Result;
end;

// arti-studio: nobody waits for the thread, which finds out that it is alone when it is done
procedure TLTcp.StopLookup;
var
  Temp: TLHandle;
begin
  Temp := FLookup;
  FLookup := nil;
  if Assigned(Temp) then begin
    Temp.OnRead := nil;
    TLLookup(Temp).OnGone := nil;
    Temp.IgnoreRead := True; // in an event it is freed later, and there may be something to read
    Temp.Free;
  end;
end;

// arti-studio: the eventer has been freed. Its sockets go with it, and so does the one that waits.
procedure TLTcp.LookupGone(aHandle: TLHandle);
begin
  FLookup := nil;
  FreeSocks(True);
end;

procedure TLTcp.LookupAction(aHandle: TLHandle);
var
  Home: TLEventer;
  Sock: TLSocket;
  Answer: TLLookupAnswer;
  Local: psockaddr;
begin
  Answer := TLLookup(aHandle).Answer;
  Home := aHandle.Eventer; // FEventer may be another one by now
  StopLookup;
  Sock := FRootSock;
  Sock.FAddressLater := False;

  // arti-studio: the program has closed the socket itself
  if Sock.FDispose then begin
    Sock.Free;
    Exit;
  end;

  if Answer.Missing <> '' then
    FHeldError := HOST_NOT_FOUND + Answer.Missing
  else begin
    Sock.FAddress := Answer.Address;
    Local := nil;
    if Answer.HasLocal then
      Local := @Answer.Local;
    Sock.FConnectionStatus := scNone;
    HoldErrors(Sock);
    if Sock.ConnectFrom(Local) then begin
      Sock.OnError := @ErrorAction;
      Home.AddHandle(Sock);
      Exit;
    end;
  end;

  SocketDisconnect(Sock);
  DropSocket(Sock, FHeldError);
end;

procedure TLTcp.SocketDisconnect(aSocket: TLSocket);
begin
  if aSocket = FIterator then begin
    if Assigned(FIterator.NextSock) then
      FIterator := FIterator.NextSock
    else if Assigned(FIterator.PrevSock) then
      FIterator := FIterator.PrevSock
    else FIterator := nil; // NOT iterreset, not reorganized yet
    if Assigned(FIterator) and (ssServerSocket in FIterator.SocketState) then
      FIterator := nil;
  end;

  if aSocket.FAddressLater then
    StopLookup;

  if aSocket = FRootSock then
    FRootSock := aSocket.NextSock;
  if Assigned(aSocket.PrevSock) then
    aSocket.PrevSock.NextSock := aSocket.NextSock;
  if Assigned(aSocket.NextSock) then
    aSocket.NextSock.PrevSock := aSocket.PrevSock;
    
  Dec(FCount);

  // arti-studio: now there is a descriptor for the next visitor. The eventer of another thread is not to be touched,
  // and ends the pause itself.
  if FAcceptFailed and Assigned(FRootSock) and Assigned(FRootSock.Eventer)
  and (FRootSock.Eventer = aSocket.Eventer) then
    FRootSock.Eventer.EndPause;
end;

procedure TLTcp.FreeSocks(const Forced: Boolean);
begin
  // arti-studio: no eventer has the socket yet that would free it
  if Assigned(FLookup) then begin
    StopLookup;
    inherited FreeSocks(True);
  end else
    inherited FreeSocks(Forced);
  FCount := 0;
end;

function TLTcp.InitSocket(aSocket: TLSocket): TLSocket;
begin
  aSocket.SocketType := SOCK_STREAM;
  aSocket.Protocol := LPROTO_TCP;
  aSocket.SocketNet := FSocketNet;
  aSocket.FOnFree := @SocketDisconnect;

  Result := inherited InitSocket(aSocket); // call last to make sure session can override options
end;

function TLTcp.IterNext: Boolean;
begin
  Result := False;
  if Assigned(FIterator) and Assigned(FIterator.NextSock) then begin
    FIterator := FIterator.NextSock;
    Result := True;
  end else IterReset;
end;

procedure TLTcp.IterReset;
begin
  FIterator := FRootSock;
end;

procedure TLTcp.Disconnect(const Forced: Boolean = True);
var
  OnlyList: Boolean;
begin
  OnlyList := FOnlyList;
  FOnlyList := False;
  if Forced and not OnlyList then
    FreeLeft; // arti-studio: also those that still wait after Disconnect(False)
  FreeSocks(Forced);
  TellHeld;
end;

// arti-studio: to connect or to listen again, or without a socket to send with. What was said to the others before
// Disconnect(False) still has to reach them, and OnDisconnect comes as ever.
procedure TLTcp.DisconnectList;
begin
  FOnlyList := True;
  Disconnect(True);
end;

procedure TLTcp.ConnectAction(aSocket: TLHandle);
var
  a: TLSocketAddress; // arti-studio: Windows gives an error when an IPv6 address has no room
  l: Longint;
begin
  with TLSocket(aSocket) do begin
    l := SizeOf(a);
    if Sockets.fpGetPeerName(FHandle, @a, @l) <> 0 then
      Self.Bail('Error on connect: connection refused', TLSocket(aSocket))
    else begin
      FConnectionStatus := scConnected;
      IgnoreWrite := True;
      if Assigned(FSession) then
        FSession.ConnectEvent(aSocket)
      else
        ConnectEvent(aSocket);
    end;
  end;
end;

procedure TLTcp.AcceptAction(aSocket: TLHandle);
var
  Tmp: TLSocket;
  Error: Integer;
  Again: Boolean;
begin
  Tmp := InitSocket(SocketClass.Create);
  
  if Tmp.TryAccept(FRootSock.FHandle, Error) then begin
    FAcceptFailed := False;
    LockHandles; // arti-studio: SocketDisconnect may come in another thread, and has the lock of TLHandle.Free
    if Assigned(FRootSock.FNextSock) then begin
      Tmp.FNextSock := FRootSock.FNextSock;
      FRootSock.FNextSock.FPrevSock := Tmp;
    end;
    
    FRootSock.FNextSock := Tmp;
    Tmp.FPrevSock := FRootSock;
    
    if not Assigned(FIterator)      // if we don't have (bug?) an iterator yet
    or (ssServerSocket in FIterator.SocketState) then // or if it's the first socket accepted
      FIterator := Tmp;  // assign it as iterator (don't assign later acceptees)
      
    Inc(FCount);
    UnlockHandles;
    Tmp.FConnectionStatus := scConnected;
    Tmp.IgnoreWrite := True;
    FEventer.AddHandle(Tmp);

    if Assigned(FSession) then
      FSession.AcceptEvent(Tmp)
    else
      AcceptEvent(Tmp);
  end else begin
    Tmp.FOnFree := nil;
    if (Error <> 0) and not IsAcceptRetryError(Error) then begin
      // arti-studio: most likely there are no descriptors left. The visitor still waits, so the
      // eventer would call this again and again. It is not FEventer when that has threads.
      if Assigned(aSocket.Eventer) then
        aSocket.Eventer.PauseHandle(aSocket);
      // The next try is much sooner than a second, so a failure after that time is another one. macOS drops the
      // connection, and there may be no other for hours.
      Again := FAcceptFailed and (GetTickCount64 - FAcceptTime < 1000);
      FAcceptTime := GetTickCount64;
      if not Again then begin
        FAcceptFailed := True;
        DropSocket(Tmp, 'Error on accept' + LStrError(Error));
        Exit;
      end;
    end;
    Tmp.Free;
  end;
end;

{ arti-studio: after Disconnect(False), what was sent before is still on its way, and the other side may still send.
  Closing when something comes would cut off both, so this waits for the end of the other side. What the program does
  not read is dropped, or the eventer would tell of it again and again. }
procedure TLTcp.DropInput(aSocket: TLSocket);
var
  Buffer: array[0..16383] of Byte;
  i: Integer;
begin
  i := 16; // the others wait
  repeat
    Dec(i);
  until (aSocket.Get(Buffer, SizeOf(Buffer)) <= 0) or aSocket.Freeing or (i = 0);
end;

// arti-studio: what the program means with Get(aData, aSize) and GetMessage(msg) in OnReceive, when Disconnect(False)
// has taken all sockets out of the list
function TLTcp.SocketInEvent: TLSocket;
begin
  Result := GetValidSocket;
  if not Assigned(Result) and Assigned(InEvent) and (InEvent.FConnection = Self) then
    Result := InEvent;
end;

procedure TLTcp.ReceiveAction(aSocket: TLHandle);
var
  Outer: TLSocket;
begin
  if (TLSocket(aSocket) = FRootSock) and (ssServerSocket in TLSocket(aSocket).SocketState) then
    AcceptAction(aSocket)
  else with TLSocket(aSocket) do begin
    if FConnectionStatus in [scConnected, scDisconnecting] then begin
      SetState(ssCanReceive);
      FHasRead := False;
      Outer := InEvent;
      InEvent := TLSocket(aSocket);
      try
        if Assigned(FSession) then
          FSession.ReceiveEvent(aSocket)
        else
          ReceiveEvent(aSocket);
      finally
        InEvent := Outer;
      end;

      // arti-studio: the handler may have freed this connection with all its sockets
      if Freeing then Exit;
      if (FConnectionStatus = scDisconnecting) and not FHasRead then begin
        DropInput(TLSocket(aSocket));
        if Freeing then Exit;
      end;
      if not (FConnectionStatus in [scConnected, scDisconnecting]) then begin
        FLost := False;
        try
          DisconnectEvent(aSocket);
        finally // arti-studio: or it comes again
          aSocket.Free;
        end;
      end;
    end;
  end;
end;

procedure TLTcp.SendAction(aSocket: TLHandle);
var
  Outer: TLSocket;
begin
  if TLSocket(aSocket).FConnectionStatus = scConnecting then
    ConnectAction(aSocket)
  else begin
    Outer := InEvent;
    InEvent := TLSocket(aSocket); // arti-studio: with TLS, OnReceive can come from here as well
    try
      inherited SendAction(aSocket);
    finally
      InEvent := Outer;
    end;
  end;
end;

procedure TLTcp.ErrorAction(aSocket: TLHandle; const msg: string);
begin
  if TLSocket(aSocket).ConnectionStatus = scConnecting then begin
    Self.Bail('Error on connect: connection refused', TLSocket(aSocket));
    Exit;
  end;
  
  if Assigned(FSession) then
    FSession.ErrorEvent(aSocket, msg)
  else
    ErrorEvent(aSocket, msg);
end;

function TLTcp.GetConnected: Boolean;
var
  Tmp: TLSocket;
begin
  Result := False;
  Tmp := FRootSock;
  while Assigned(Tmp) do begin
    if Tmp.ConnectionStatus = scConnected then begin
      Result := True;
      Exit;
    end else Tmp := Tmp.NextSock;
  end;
end;

function TLTcp.GetConnecting: Boolean;
begin
  Result := False;
  if Assigned(FRootSock) then
    Result := FRootSock.ConnectionStatus = scConnecting;
end;

function TLTcp.GetCount: Integer;
begin
  Result := FCount;
end;

function TLTcp.GetValidSocket: TLSocket;
begin
  Result := nil;
  
  if Assigned(FIterator) and not (ssServerSocket in FIterator.SocketState) then
    Result := FIterator
  else if Assigned(FRootSock) and Assigned(FRootSock.FNextSock) then
    Result := FRootSock.FNextSock;
end;

procedure TLTcp.SetReuseAddress(const aValue: Boolean);
begin
  if not Assigned(FRootSock)
  or (FRootSock.FConnectionStatus = scNone) then
    FReuseAddress := aValue;
end;

procedure TLTcp.SetSocketNet(const aValue: Integer);
begin
  if GetConnected then
    raise Exception.Create('Cannot set socket network on a connected system');

  FSocketNet := aValue;
end;

function TLTcp.Get(out aData; const aSize: Integer; aSocket: TLSocket): Integer;
begin
  Result := 0;

  if not Assigned(aSocket) then
    aSocket := SocketInEvent;

  if Assigned(aSocket) then
    Result := aSocket.Get(aData, aSize)
  else
    Bail('No connected socket to get through', nil);
end;

function TLTcp.GetMessage(out msg: string; aSocket: TLSocket): Integer;
begin
  Result := 0;

  if not Assigned(aSocket) then
    aSocket := SocketInEvent;

  if Assigned(aSocket) then
    Result := aSocket.GetMessage(msg)
  else
    Bail('No connected socket to get through', nil);
end;

function TLTcp.Send(const aData; const aSize: Integer; aSocket: TLSocket): Integer;
begin
  Result := 0;

  if not Assigned(aSocket) then
    aSocket := GetValidSocket;

  if Assigned(aSocket) then
    Result := aSocket.Send(aData, aSize)
  else
    Bail('No connected socket to send through', nil);
end;

function TLTcp.SendMessage(const msg: string; aSocket: TLSocket): Integer;
begin
  Result := Send(PChar(msg)^, Length(msg), aSocket);
end;

//*******************************TLSession*********************************

procedure TLSession.RegisterWithComponent(aConnection: TLConnection);
begin
  if not Assigned(aConnection) then
    raise Exception.Create('Cannot register session with nil connection');
end;

procedure TLSession.InitHandle(aHandle: TLHandle);
begin
  TLSocket(aHandle).FSession := Self;
end;

procedure TLSession.ReceiveEvent(aHandle: TLHandle);
begin
  FActive := True;
  CallReceiveEvent(aHandle);
end;

procedure TLSession.SendEvent(aHandle: TLHandle);
begin
  FActive := True;
  CallSendEvent(aHandle);
end;

procedure TLSession.ErrorEvent(aHandle: TLHandle; const msg: string);
begin
  FActive := True;
  CallErrorEvent(aHandle, msg);
end;

procedure TLSession.ConnectEvent(aHandle: TLHandle);
begin
  FActive := True;
  CallConnectEvent(aHandle);
end;

procedure TLSession.AcceptEvent(aHandle: TLHandle);
begin
  FActive := True;
  CallAcceptEvent(aHandle);
end;

procedure TLSession.DisconnectEvent(aHandle: TLHandle);
begin
  FActive := True;
  CallDisconnectEvent(aHandle);
end;

procedure TLSession.CallReceiveEvent(aHandle: TLHandle); inline;
begin
  if Assigned(TLSocket(aHandle).FConnection) then // arti-studio: an event may have freed it
    TLSocket(aHandle).FConnection.ReceiveEvent(TLSocket(aHandle));
end;

procedure TLSession.CallSendEvent(aHandle: TLHandle); inline;
begin
  if Assigned(TLSocket(aHandle).FConnection) then
    TLSocket(aHandle).FConnection.CanSendEvent(TLSocket(aHandle));
end;

procedure TLSession.CallErrorEvent(aHandle: TLHandle; const msg: string);
  inline;
begin
  if Assigned(TLSocket(aHandle).FConnection) then
    TLSocket(aHandle).FConnection.ErrorEvent(TLSocket(aHandle), msg);
end;

procedure TLSession.CallConnectEvent(aHandle: TLHandle); inline;
begin
  if Assigned(TLSocket(aHandle).FConnection) then
    TLSocket(aHandle).FConnection.ConnectEvent(TLSocket(aHandle));
end;

procedure TLSession.CallAcceptEvent(aHandle: TLHandle); inline;
begin
  if Assigned(TLSocket(aHandle).FConnection) then
    TLSocket(aHandle).FConnection.AcceptEvent(TLSocket(aHandle));
end;

procedure TLSession.CallDisconnectEvent(aHandle: TLHandle); inline;
begin
  if Assigned(TLSocket(aHandle).FConnection) then
    TLSocket(aHandle).FConnection.DisconnectEvent(TLSocket(aHandle));
end;

{$ifdef UNIX}
initialization
  PrepareLookups;
{$endif}

finalization
  EndLookups;

end.
