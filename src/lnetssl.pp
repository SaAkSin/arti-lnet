unit lNetSSL;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, cTypes, OpenSSL,
  lNet, lEvents;
  
type
  // Set preferred protocol order
  // FreeBSD (12), macOS (10,12+) and Windows (10) choose TLS v1.3
  // Linux (Ubuntu 21.10) chooses TLS v1.2
  TLSSLMethod = (msTLS, msTLSv1_2);

  TLSSLStatus = (slNone, slConnect, slActivateTLS, slShutdown);

  TLPasswordCB = function(buf: pChar; num, rwflag: cInt; userdata: Pointer): cInt; cdecl;

  // arti-studio: what TLSSLSocket.CallSSL does
  TLSSLCall = (slcRead, slcWrite, slcConnect, slcAccept, slcShutdown);

  { TLSSLSocket }

  TLSSLSocket = class(TLSocket)
   protected
    FSSL: PSSL;
    FSSLContext: PSSL_CTX;
    FSSLStatus: TLSSLStatus;
    FIsAcceptor: Boolean;
    FSystemError: cInt;   // arti-studio: of the last CallSSL
    FGotSome: Boolean;    // arti-studio: Get had something for the handler
    FSendWaits: Boolean;  // arti-studio: Send can go on when something has been read
    FGetWaits: Boolean;   // arti-studio: Get can go on when something has been written
    FHalfSent: Boolean;   // arti-studio: a part of a record has gone out, and only the next Send can go on with it
    FEndWaits: Boolean;   // arti-studio: there was no room yet to say that nothing more comes
    function GetConnected: Boolean; override; deprecated;
    function GetConnectionStatus: TLSocketConnectionStatus; override;

    function DoSend(const aData; const aSize: Integer): Integer; override;
    function DoGet(out aData; const aSize: Integer): Integer; override;
    
    function HandleResult(const aResult: Integer; aOp: TLSocketOperation): Integer; override;

    function SetActiveSSL(const AValue: Boolean): Boolean;

    function CallSSL(const aCall: TLSSLCall; aData: Pointer = nil; const aSize: Integer = 0): Integer;
    function ErrorText(const aError: cInt): string;
    function UsesSSL: Boolean;
    function InHandshake: Boolean;
    function ServerName: string;

    procedure SetupSSLSocket;
    procedure ActivateTLSEvent;
    procedure ConnectEvent;
    procedure AcceptEvent;
    procedure ConnectSSL;
    procedure AcceptSSL;
    procedure ShutdownSSL;
    procedure EndSending;
    procedure SetIgnoreRead(const aValue: Boolean); override;
   public
    destructor Destroy; override;
    
    function SetState(const aState: TLSocketState; const TurnOn: Boolean = True): Boolean; override;

    procedure Disconnect(const Forced: Boolean = True); override;
   public
    property SSLStatus: TLSSLStatus read FSSLStatus;
  end;

  { TLSSLSession }

  TLSSLSession = class(TLSession)
   protected
    FOnSSLConnect: TLSocketEvent;
    FOnSSLAccept: TLSocketEvent;
    FSSLActive: Boolean;
    FSSLContext: PSSL_CTX;
    FPassword: string;
    FCAFile: string;
    FKeyFile: string;
    FMethod: TLSSLMethod;
    FPasswordCallback: TLPasswordCB;
    
    procedure CallOnSSLConnect(aSocket: TLSocket);
    procedure CallOnSSLAccept(aSocket: TLSocket);

    procedure SetSSLActive(const AValue: Boolean);
    procedure SetCAFile(AValue: string);
    procedure SetKeyFile(AValue: string);
    procedure SetPassword(const AValue: string);
    procedure SetMethod(const AValue: TLSSLMethod);
    procedure SetPasswordCallback(const AValue: TLPasswordCB);
    
    procedure CreateSSLContext; virtual;
    procedure NewSSLContext;
    function NeedSSLContext: PSSL_CTX;
    procedure Handshake(aSocket: TLSSLSocket);
    procedure GoOn(aSocket: TLSSLSocket);
   public
    constructor Create(aOwner: TComponent); override;
    destructor Destroy; override;
    
    procedure RegisterWithComponent(aConnection: TLConnection); override;
    
    procedure InitHandle(aHandle: TLHandle); override;
    
    procedure ConnectEvent(aHandle: TLHandle); override;
    procedure ReceiveEvent(aHandle: TLHandle); override;
    procedure SendEvent(aHandle: TLHandle); override;
    procedure AcceptEvent(aHandle: TLHandle); override;
    function HandleSSLConnection(aSocket: TLSSLSocket; const DoAccept: Boolean = False): Boolean;
   public
    property Password: string read FPassword write SetPassword;
    property CAFile: string read FCAFile write SetCAFile;
    property KeyFile: string read FKeyFile write SetKeyFile;
    property Method: TLSSLMethod read FMethod write SetMethod;
    property PasswordCallback: TLPasswordCB read FPasswordCallback write SetPasswordCallback;
    property SSLContext: PSSL_CTX read FSSLContext;
    property SSLActive: Boolean read FSSLActive write SetSSLActive;
    property OnSSLConnect: TLSocketEvent read FOnSSLConnect write FOnSSLConnect;
    property OnSSLAccept: TLSocketEvent read FOnSSLAccept write FOnSSLAccept;
  end;
  
  function IsSSLBlockError(const anError: Longint): Boolean; inline;
  function IsSSLNonFatalError(const anError, aRet: Longint): Boolean; inline;
  
implementation

uses
  {$ifdef LINUX}BaseUnix,{$endif}
  {$ifdef UNIX}initc,{$endif}
  Sockets, lCommon;

function PasswordCB(buf: pChar; num, rwflag: cInt; userdata: Pointer): cInt; cdecl;
var
  S: TLSSLSession;
begin
  S := TLSSLSession(userdata);
  
  if num < Length(S.Password) + 1 then
    Exit(0);

  Move(S.Password[1], buf[0], Length(S.Password));
  Result := Length(S.Password);
end;

function IsSSLBlockError(const anError: Longint): Boolean; inline;
begin
  Result := (anError = SSL_ERROR_WANT_READ) or (anError = SSL_ERROR_WANT_WRITE);
end;

function IsSSLNonFatalError(const anError, aRet: Longint): Boolean; inline;
var
  tmp: Longint;
begin
  Result := False;
  if anError = SSL_ERROR_SYSCALL then repeat
    tmp := ErrGetError();
    if tmp = 0 then begin // we neet to check the ret
      if aRet <= 0 then Exit; // EOF or BIO crap, we skip those
      Result := IsNonFatalError(aRet);
    end else // check what exactly
      Result := IsNonFatalError(tmp);
  until tmp <= 0; // we need to empty the queue
end;

{ TLSSLSocket }

{ arti-studio: every call goes through here. OpenSSL takes an error that is still in its queue for one of
  this call, so what a stranger sent on one connection would end another one.
  And it writes without MSG_NOSIGNAL: on a connection that the other side has closed, the system sends SIGPIPE,
  which ends the program. The signal is held back in this thread for the time of the call and taken away, so that
  the program keeps its own way with it. SSL_read writes as well, and SSL_accept may return 1 after a write has failed. }
function TLSSLSocket.CallSSL(const aCall: TLSSLCall; aData: Pointer; const aSize: Integer): Integer;
{$ifdef LINUX}
var
  PipeSignal, OldMask: TSigSet;
  NoTime: TTimeSpec;
{$endif}
begin
  {$ifdef LINUX}
  fpSigEmptySet(PipeSignal);
  fpSigAddSet(PipeSignal, SIGPIPE);
  fpSigProcMask(SIG_BLOCK, @PipeSignal, @OldMask);
  {$endif}

  ErrClearError;
  Result := -1;
  case aCall of
    slcRead     : Result := SSLRead(FSSL, aData, aSize);
    slcWrite    : Result := SSLWrite(FSSL, aData, aSize);
    slcConnect  : Result := SSLConnect(FSSL);
    slcAccept   : Result := SSLAccept(FSSL);
    slcShutdown : Result := SSLShutdown(FSSL);
  end;
  {$ifdef UNIX}
  FSystemError := fpgetCerrno; // OpenSSL uses the one of libc
  {$else}
  FSystemError := LSocketError;
  {$endif}

  {$ifdef LINUX}
  NoTime.tv_sec := 0;
  NoTime.tv_nsec := 0;
  repeat
  until (fpSigTimedWait(PipeSignal, nil, @NoTime) >= 0) or (fpGetErrno <> ESysEINTR);
  fpSigProcMask(SIG_SETMASK, @OldMask, nil);
  {$endif}
end;

// arti-studio: what has gone wrong in the last CallSSL. aError is what SSL_get_error says about it.
function TLSSLSocket.ErrorText(const aError: cInt): string;
var
  Code: cInt;
begin
  Result := '';
  Code := ErrGetError;
  if Code <> 0 then begin
    SetLength(Result, 256); // arti-studio: in Free Pascal 3.2.4 it only fills what is there
    ErrErrorString(Code, Result, Length(Result));
    Result := ': ' + PChar(Result);
  end else if (aError = SSL_ERROR_SYSCALL) and (FSystemError <> 0) then
    Result := LStrError(FSystemError)
  else
    Result := ': the other side has closed the connection';
  ErrClearError;
end;

// arti-studio: after Disconnect(False) the other side still sends, and that is encrypted
function TLSSLSocket.UsesSSL: Boolean;
begin
  Result := (ssSSLActive in FSocketState)
         or ((FSSLStatus = slShutdown) and (FConnectionStatus = scDisconnecting) and Assigned(FSSL));
end;

function TLSSLSocket.InHandshake: Boolean;
begin
  Result := (ssSSLActive in FSocketState) and (FSSLStatus in [slConnect, slActivateTLS]);
end;

// arti-studio: the name that was given to Connect, for SNI. An address is no name.
function TLSSLSocket.ServerName: string;
var
  i: Integer;
  HasLetter: Boolean = False;
begin
  Result := '';
  if not Assigned(FConnection) then
    Exit;
  Result := FConnection.Host;
  if (Length(Result) > 0) and (Result[Length(Result)] = '.') then
    SetLength(Result, Length(Result) - 1);
  for i := 1 to Length(Result) do
    case Result[i] of
      'a'..'z', 'A'..'Z', '-', '_' : HasLetter := True;
      '0'..'9', '.'                : begin end;
    else
      Exit('');
    end;
  if not HasLetter or (Length(Result) > TLSEXT_MAXLEN_host_name) then
    Result := '';
end;

function TLSSLSocket.SetActiveSSL(const AValue: Boolean): Boolean;
begin
  Result := False;
  
  if (ssSSLActive in FSocketState) = AValue then Exit(True);
  case aValue of
    True  : FSocketState := FSocketState + [ssSSLActive];
    False : FSocketState := FSocketState - [ssSSLActive];
  end;
  
  if aValue and (FConnectionStatus = scConnected) then
    ActivateTLSEvent;

  if not aValue then begin
    if ConnectionStatus = scConnected then
      ShutdownSSL
    else if FSSLStatus in [slConnect, slActivateTLS] then
      raise Exception.Create('Switching SSL mode on socket during SSL handshake is not supported');
  end;
  
  Result := True;
end;

procedure TLSSLSocket.SetupSSLSocket;
var
  Name: string;
  {$ifdef DARWIN}
  Arg: Integer;
  {$endif}
begin
  if Assigned(FSSL) then begin
    SslFree(FSSL);
    FSSL := nil;
  end;

  // arti-studio: the session may have made another context since InitHandle, or none yet, or be gone
  if Assigned(FConnection) then begin
    FSSLContext := nil;
    if FConnection.Session is TLSSLSession then
      try
        FSSLContext := TLSSLSession(FConnection.Session).NeedSSLContext;
      except
        on E: Exception do begin
          Bail(E.Message, -1);
          Exit;
        end;
      end;
  end;

  if Assigned(FSSLContext) then
    FSSL := SSLNew(FSSLContext);
  if not Assigned(FSSL) then begin
    Bail('SSLNew error', -1);
    Exit;
  end;

  {$ifdef DARWIN}
  // arti-studio: here the socket keeps SIGPIPE away. lNet sets it for connecting and listening, not for accepted ones.
  Arg := 1;
  fpsetsockopt(FHandle, SOL_SOCKET, SO_NOSIGPIPE, @Arg, SizeOf(Arg));
  {$endif}

  if SslSetFd(FSSL, FHandle) = 0 then begin
    Bail('SSL setFD error', -1);
    SslFree(FSSL);
    FSSL := nil;
    Exit;
  end;

  if not FIsAcceptor then begin
    Name := ServerName;
    if Length(Name) > 0 then
      SslCtrl(FSSL, SSL_CTRL_SET_TLSEXT_HOSTNAME, TLSEXT_NAMETYPE_host_name, PChar(Name));
  end;
end;

procedure TLSSLSocket.ActivateTLSEvent;
begin
  SetupSSLSocket;
  if not Assigned(FSSL) then
    Exit;
  FSSLStatus := slActivateTLS;
  ConnectSSL;
end;

function TLSSLSocket.GetConnected: Boolean;
begin
  if ssSSLActive in FSocketState then
    Result := Assigned(FSSL) and (FSSLStatus = slNone)
  else
    Result := inherited;
end;

function TLSSLSocket.GetConnectionStatus: TLSocketConnectionStatus;
begin
  // arti-studio: before the connection is there, and when it has gone, it is as without TLS
  if (ssSSLActive in FSocketState) and (FConnectionStatus = scConnected) then case FSSLStatus of
    slNone        : if Assigned(FSSL) then
                      Result := scConnected
                    else
                      Result := scNone;
    slConnect,
    slActivateTLS : Result := scConnecting;
    slShutdown    : Result := scDisconnecting;
  end else
    Result := inherited;
end;

function TLSSLSocket.DoSend(const aData; const aSize: Integer): Integer;
begin
  if InHandshake then
    Result := -1 // arti-studio: HandleResult knows why
  else if ssSSLActive in FSocketState then begin
    Result := CallSSL(slcWrite, @aData, aSize);
    FHalfSent := (Result <= 0) and (SslGetError(FSSL, Result) = SSL_ERROR_WANT_WRITE);
  end else
    Result := inherited DoSend(aData, aSize);
end;

function TLSSLSocket.DoGet(out aData; const aSize: Integer): Integer;
begin
  if InHandshake then
    Result := -1
  else if UsesSSL then begin
    Result := CallSSL(slcRead, @aData, aSize);
    if Result > 0 then
      FGotSome := True;
  end else
    Result := inherited DoGet(aData, aSize);
end;

function TLSSLSocket.HandleResult(const aResult: Integer; aOp: TLSocketOperation): Integer;
const
  GSStr: array[TLSocketOperation] of string = ('SSLWrite', 'SSLRead');
  GSState: array[TLSocketOperation] of TLSocketState = (ssCanSend, ssCanReceive);
var
  LastError: cInt;
begin
  if not UsesSSL then
    Exit(inherited HandleResult(aResult, aOp));
    
  Result := aResult;
  if Result <= 0 then begin
    if InHandshake then
      LastError := SSL_ERROR_WANT_READ
    else
      LastError := SslGetError(FSSL, Result);
    // arti-studio: in a handshake, also a later one, a write can wait for the other side, and a read for
    // room to answer. TLSSLSession.GoOn and SendEvent go on then.
    if IsSSLBlockError(LastError) then begin
      FSocketState := FSocketState - [GSState[aOp]];
      if LastError = SSL_ERROR_WANT_WRITE then begin
        FGetWaits := FGetWaits or (aOp = soReceive);
        IgnoreWrite := False;
      end else if aOp = soSend then
        FSendWaits := True
      else
        IgnoreRead := False;
    end else if (FSSLStatus = slShutdown) and (LastError = SSL_ERROR_SYSCALL) then
      // arti-studio: after Disconnect(False). Many close without reading that TLS ends, and the system tells of a reset.
      HardDisconnect(True)
    else
      Bail(GSStr[aOp] + ' error' + ErrorText(LastError), -1);
    Result := 0;
  end;
end;

procedure TLSSLSocket.ConnectEvent;
begin
  SetupSSLSocket;
  if not Assigned(FSSL) then
    Exit;
  FSSLStatus := slConnect;
  ConnectSSL;
end;

procedure TLSSLSocket.AcceptEvent;
begin
  SetupSSLSocket;
  if not Assigned(FSSL) then
    Exit;
  FSSLStatus := slConnect;
  AcceptSSL;
end;

destructor TLSSLSocket.Destroy;
begin
  inherited Destroy;
  if Assigned(FSSL) and IsSSLloaded then // arti-studio: at the end of the program OpenSSL may be gone already
    SslFree(FSSL);
end;

function TLSSLSocket.SetState(const aState: TLSocketState; const TurnOn: Boolean
  ): Boolean;
begin
  case aState of
    ssSSLActive: Result := SetActiveSSL(TurnOn);
  else
    Result := inherited SetState(aState, TurnOn);
  end;
end;

procedure TLSSLSocket.ConnectSSL;
var
  c, e: cInt;
begin
  c := CallSSL(slcConnect);
  if c <= 0 then begin
    e := SslGetError(FSSL, c);
    case e of
      SSL_ERROR_WANT_READ  : begin // make sure we're watching for reads and flag status
                               FSocketState := FSocketState - [ssCanReceive];
                               IgnoreRead := False;
                             end;
      SSL_ERROR_WANT_WRITE : begin // make sure we're watching for writes and flag status
                               FSocketState := FSocketState - [ssCanSend];
                               IgnoreWrite := False;
                             end;
    else
      begin
        Bail('SSL connect error' + ErrorText(e), -1);
        Exit;
      end;
    end;
  end else begin
    FSSLStatus := slNone;
    TLSSLSession(FSession).CallOnSSLConnect(Self);
  end;
end;

procedure TLSSLSocket.AcceptSSL;
var
  c, e: cInt;
begin
  c := CallSSL(slcAccept);
  if c <= 0 then begin
    e := SslGetError(FSSL, c);
    case e of
      SSL_ERROR_WANT_READ  : begin // make sure we're watching for reads and flag status
                               FSocketState := FSocketState - [ssCanReceive];
                               IgnoreRead := False;
                             end;
      SSL_ERROR_WANT_WRITE : begin // make sure we're watching for writes and flag status
                               FSocketState := FSocketState - [ssCanSend];
                               IgnoreWrite := False;
                             end;
    else
      begin
        Bail('SSL accept error' + ErrorText(e), -1);
        Exit;
      end;
    end;
  end else begin
    FSSLStatus := slNone;
    TLSSLSession(FSession).CallOnSSLAccept(Self);
  end;
end;

procedure TLSSLSocket.ShutdownSSL;
var
  c: cInt;
begin
  if Assigned(FSSL) then begin
    FSSLStatus := slNone; // for now
    // arti-studio: OpenSSL does not put the end into the middle of a record, and could not read any more afterwards
    if FHalfSent then
      Exit;
    // arti-studio: the connection ends anyway. An error here, as after a handshake that has failed, is no news.
    c := CallSSL(slcShutdown);
    FEndWaits := (c < 0) and (SslGetError(FSSL, c) = SSL_ERROR_WANT_WRITE);
    ErrClearError;
  end;
end;

{ arti-studio: the end of TLS comes after everything that was sent, so it may have to wait for room, and the end of
  the connection comes after that. The other side may have closed it already, which is no error. }
procedure TLSSLSocket.EndSending;
begin
  if FEndWaits then
    ShutdownSSL;
  FSSLStatus := slShutdown;
  if FEndWaits then begin
    FSocketState := FSocketState - [ssCanSend];
    IgnoreWrite := False;
  end else
    fpShutDown(FHandle, SHUT_WR);
end;

{ arti-studio: OpenSSL may have the rest of a record, for which the socket has no event. TLSSLSession.SendEvent comes
  at the next turn of the eventer, so that no handler is called in here. }
procedure TLSSLSocket.SetIgnoreRead(const aValue: Boolean);
begin
  inherited SetIgnoreRead(aValue);
  if not aValue and UsesSSL and Assigned(FSSL) and not InHandshake and (SslPending(FSSL) > 0) then begin
    FGetWaits := True;
    FRestWaits := False; // or the next whole Send would take this event away
    IgnoreWrite := False;
  end;
end;

procedure TLSSLSocket.Disconnect(const Forced: Boolean = True);
var
  Soft: Boolean;
begin
  if ssSSLActive in FSocketState then begin
    // arti-studio: before the end of the handshake nothing was sent, and nothing can be read
    Soft := not Forced and (ConnectionStatus = scConnected);
    FSSLStatus := slShutdown;
    SetActiveSSL(False);
    FSSLStatus := slShutdown; // arti-studio: see UsesSSL, and a handshake that has failed has not ended well
    if Soft then begin
      FConnectionStatus := scDisconnecting;
      IgnoreRead := False; // arti-studio: as in TLSocket.SoftDisconnect
      EndSending;
    end else
      inherited Disconnect(True);
  end else
    inherited Disconnect(Forced);
end;

{ TLSSLSession }

procedure TLSSLSession.SetSSLActive(const AValue: Boolean);
begin
  if aValue = FSSLActive then Exit;
  FSSLActive := aValue;
  if aValue then
    CreateSSLContext;
end;

procedure TLSSLSession.CallOnSSLConnect(aSocket: TLSocket);
begin
  if Assigned(FOnSSLConnect) then
    FOnSSLConnect(aSocket);
end;

procedure TLSSLSession.CallOnSSLAccept(aSocket: TLSocket);
begin
  if Assigned(FOnSSLAccept) then
    FOnSSLAccept(aSocket);
end;

procedure TLSSLSession.SetCAFile(AValue: string);
begin
  DoDirSeparators(aValue);
  if aValue = FCAFile then Exit;
  FCAFile := aValue;
  CreateSSLContext;
end;

procedure TLSSLSession.SetKeyFile(AValue: string);
begin
  DoDirSeparators(aValue);
  if aValue = FKeyFile then Exit;
  FKeyFile := aValue;
  CreateSSLContext;
end;

procedure TLSSLSession.SetPassword(const AValue: string);
begin
  if aValue = FPassword then Exit;
  FPassword := aValue;
  CreateSSLContext;
end;

procedure TLSSLSession.SetMethod(const AValue: TLSSLMethod);
begin
  if aValue = FMethod then Exit;
  FMethod := aValue;
  CreateSSLContext;
end;

procedure TLSSLSession.SetPasswordCallback(const AValue: TLPasswordCB);
begin
  if aValue = FPasswordCallback then Exit;
  FPasswordCallback := aValue;
  CreateSSLContext;
end;

procedure TLSSLSession.CreateSSLContext;
begin
  // To be sure, to be sure...
  if not IsSSLloaded then
    raise Exception.Create('Unable to initialize SSL library, check your LibreSSL or OpenSSL installation');

  if Assigned(FSSLContext) then begin
    SSLCTXFree(FSSLContext);
    FSSLContext := nil;
  end;
    
  if FSSLActive then
    NewSSLContext;
end;

procedure TLSSLSession.NewSSLContext;
var
  aMethod: PSSL_METHOD;
begin
  // Preferred order is set in the type definition of TLSSLMethod above
  case FMethod of
    msTLSv1_2  : aMethod := SslMethodTLSV1_2;
    msTLS      : aMethod := SslTLSMethod;
  end;

  // old C programmer's debugging method
  //WriteLn('TLS method: ', FMethod);

  FSSLContext := SSLCTXNew(aMethod);
  if not Assigned(FSSLContext) then
    raise Exception.Create('Error creating SSL CTX: SSLCTXNew');

  if SSLCTXSetMode(FSSLContext, SSL_MODE_ENABLE_PARTIAL_WRITE) and SSL_MODE_ENABLE_PARTIAL_WRITE <> SSL_MODE_ENABLE_PARTIAL_WRITE then
    raise Exception.Create('Error setting partial write mode on CTX');
  if SSLCTXSetMode(FSSLContext, SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER) and SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER <> SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER then
    raise Exception.Create('Error setting accept moving buffer mode on CTX');

  if Length(FKeyFile) > 0 then begin
    if SslCtxUseCertificateChainFile(FSSLContext, FKeyFile) = 0 then
      raise Exception.Create('Error creating SSL CTX: SslCtxUseCertificateChainFile');

    SslCtxSetDefaultPasswdCb(FSSLContext, FPasswordCallback);
    SslCtxSetDefaultPasswdCbUserdata(FSSLContext, Self);
  
    if SSLCTXUsePrivateKeyFile(FSSLContext, FKeyfile, SSL_FILETYPE_PEM) = 0 then
      raise Exception.Create('Error creating SSL CTX: SSLCTXUsePrivateKeyFile');
  end;

  if Length(FCAFile) > 0 then
    if SSLCTXLoadVerifyLocations(FSSLContext, FCAFile, pChar(nil)) = 0 then
      raise Exception.Create('Error creating SSL CTX: SSLCTXLoadVerifyLocations');

  OPENSSLaddallalgorithms;
end;

// arti-studio: TLS can also begin later on a connection, as with STARTTLS. Then SSLActive is False.
function TLSSLSession.NeedSSLContext: PSSL_CTX;
begin
  if not Assigned(FSSLContext) then
    try
      NewSSLContext;
    except // one without its key is of no use the next time
      if Assigned(FSSLContext) then
        SSLCTXFree(FSSLContext);
      FSSLContext := nil;
      raise;
    end;
  Result := FSSLContext;
end;

constructor TLSSLSession.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  FPasswordCallback := @PasswordCB;
  FSSLActive := True;
  CreateSSLContext;
end;

destructor TLSSLSession.Destroy;
begin
  // arti-studio: connections that still use it keep it
  if Assigned(FSSLContext) and IsSSLloaded then
    SSLCTXFree(FSSLContext);
  inherited Destroy;
end;

procedure TLSSLSession.RegisterWithComponent(aConnection: TLConnection);
begin
  inherited RegisterWithComponent(aConnection);
  
  if not aConnection.SocketClass.InheritsFrom(TLSSLSocket) then
    aConnection.SocketClass := TLSSLSocket;
end;

procedure TLSSLSession.InitHandle(aHandle: TLHandle);
begin
  inherited;
  
  TLSSLSocket(aHandle).FSSLContext := FSSLContext;
  TLSSLSocket(aHandle).SetState(ssSSLActive, FSSLActive);
end;

procedure TLSSLSession.ConnectEvent(aHandle: TLHandle);
begin
  if not (ssSSLActive in TLSSLSocket(aHandle).SocketState) then
    inherited ConnectEvent(aHandle)
  else if HandleSSLConnection(TLSSLSocket(aHandle)) then
    CallConnectEvent(aHandle);
end;

procedure TLSSLSession.Handshake(aSocket: TLSSLSocket);
begin
  case aSocket.SSLStatus of
    slConnect:
      if HandleSSLConnection(aSocket) then begin
        // arti-studio: was ssServerSocket, which only the listening socket has. OnAccept never came.
        case aSocket.FIsAcceptor of
          True  : CallAcceptEvent(aSocket);
          False : CallConnectEvent(aSocket);
        end;
      end else if aSocket.ConnectionStatus = scNone then
        aSocket.Free; // arti-studio: nobody has heard of this connection, so there is no OnDisconnect for it either
    slActivateTLS:
      HandleSSLConnection(aSocket);
  end;
end;

{ arti-studio: comes after the event of the program, which may have closed or freed everything but the socket.
  OpenSSL reads whole records. When the program took only a part of one, the rest is here and not in the socket,
  so there would be no event for it before the other side sends again. }
procedure TLSSLSession.GoOn(aSocket: TLSSLSocket);

  function Usable: Boolean;
  begin
    Result := not aSocket.Freeing and not aSocket.Dispose and aSocket.UsesSSL
          and (aSocket.ConnectionStatus in [scConnected, scDisconnecting]);
  end;

begin
  while Usable and aSocket.FGotSome and not aSocket.IgnoreRead and (SslPending(aSocket.FSSL) > 0) do begin
    aSocket.FGotSome := False;
    aSocket.SetState(ssCanReceive);
    CallReceiveEvent(aSocket);
  end;

  if Usable and aSocket.FSendWaits and (aSocket.ConnectionStatus = scConnected) then begin
    aSocket.FSendWaits := False;
    aSocket.SetState(ssCanSend);
    CallSendEvent(aSocket);
  end;
end;

procedure TLSSLSession.ReceiveEvent(aHandle: TLHandle);
var
  aSocket: TLSSLSocket absolute aHandle;
begin
  if not aSocket.UsesSSL then
    inherited ReceiveEvent(aHandle)
  else begin
    aSocket.FGotSome := False;
    if aSocket.InHandshake then
      Handshake(aSocket)
    else
      CallReceiveEvent(aHandle);
    GoOn(aSocket);
  end;
end;

procedure TLSSLSession.SendEvent(aHandle: TLHandle);
var
  aSocket: TLSSLSocket absolute aHandle;
begin
  if not aSocket.UsesSSL then
    inherited SendEvent(aHandle)
  else if aSocket.FEndWaits then
    aSocket.EndSending
  else begin
    aSocket.FGotSome := False;
    if aSocket.InHandshake then
      Handshake(aSocket) // it had to wait for room
    else if aSocket.FGetWaits and not aSocket.IgnoreRead then begin
      aSocket.FGetWaits := False;
      aSocket.SetState(ssCanReceive);
      CallReceiveEvent(aHandle);
      if not aSocket.Freeing and not aSocket.Dispose then
        CallSendEvent(aHandle);
    end else
      CallSendEvent(aHandle);
    GoOn(aSocket);
  end;
end;

procedure TLSSLSession.AcceptEvent(aHandle: TLHandle);
begin
  if not (ssSSLActive in TLSSLSocket(aHandle).SocketState) then
    inherited AcceptEvent(aHandle)
  else if HandleSSLConnection(TLSSLSocket(aHandle), True) then
    CallAcceptEvent(aHandle);
end;

function TLSSLSession.HandleSSLConnection(aSocket: TLSSLSocket; const DoAccept: Boolean = False): Boolean;

  procedure HandleNone;
  begin
    aSocket.FIsAcceptor := DoAccept;

    if aSocket.FIsAcceptor then
      aSocket.AcceptEvent
    else
      aSocket.ConnectEvent;
  end;

  procedure HandleConnect;
  begin
    if aSocket.FIsAcceptor then
      aSocket.AcceptSSL
    else
      aSocket.ConnectSSL;
  end;

begin
  Result := False;
  
  case aSocket.FSSLStatus of
    slNone        : HandleNone;
    slActivateTLS,
    slConnect     : HandleConnect;
    slShutdown    : raise Exception.Create('Got ConnectEvent or AcceptEvent on socket with ssShutdown status');
  end;
  
  Result := aSocket.ConnectionStatus = scConnected;
end;

{$ifdef DARWIN}
{ arti-studio: LibreSSL of macOS gives its two libraries different numbers, but the unit OpenSSL loads two with the
  same one. Then libssl writes its errors into a libcrypto that is not the one read here: the errors have no text,
  and as nobody clears them, one connection ends the others. Does nothing when the program has loaded them already. }
procedure LoadLibreSSLPair;
const
  PAIRS: array[0..4, 0..1] of string[2] = (('48', '46'), ('46', '44'), ('44', '42'), ('43', '41'), ('35', '35'));
var
  i: Integer;
begin
  if LibreSSLSupport = lssFirst then
    for i := Low(PAIRS) to High(PAIRS) do
      if InitSSLInterface('libssl.' + PAIRS[i, 0] + '.dylib', 'libcrypto.' + PAIRS[i, 1] + '.dylib') then
        Exit;
end;
{$endif}

initialization
  {$ifdef DARWIN}
  LoadLibreSSLPair;
  {$endif}
  SslLibraryInit;
  SslLoadErrorStrings;

finalization
  DestroySSLInterface;

end.

