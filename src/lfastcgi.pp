{ FastCGI requester support for lNet

  Copyright (C) 2006-2008 Micha Nelissen

  This library is Free software; you can redistribute it and/or modify it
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

  This license has been modified. See file LICENSE.ADDON for more information.
  Should you find these sources without a LICENSE File, please contact
  me at ales@chello.sk
}

unit lfastcgi;

{$mode objfpc}{$h+}

interface

uses
  classes, sysutils, fastcgi_base, lnet, levents, lstrbuffer, ltimer;

type
  TLFastCGIClient = class;
  TLFastCGIRequest = class;
  TLFastCGIPool = class;

  TLFastCGIRequestEvent = procedure(ARequest: TLFastCGIRequest) of object;

  PLFastCGIRequest = ^TLFastCGIRequest;
  TLFastCGIRequest = class(TObject)
  protected
    FID: integer;
    FClient: TLFastCGIClient;
    FBuffer: TStringBuffer;
    FBufferSendPos: integer;
    FHeader: FCGI_Header;
    FHeaderPos: integer;
    FContentLength: integer;
    FBufferStart: integer; // arti-studio: of this request, as FCGI_GET_VALUES may come before it
    FParamsEnd: integer;   // arti-studio: the program may begin when it has the buffer up to here
    FAsks: boolean;        // arti-studio: FCGI_GET_VALUES is in the buffer before this request
    FRepeatable: boolean;  // arti-studio: of a method that may be carried out twice
    FInputSize: integer;   // arti-studio: what is missing of the input record that was begun
    FInputDone: boolean;
    FQueued: boolean;      // arti-studio: in the list of TLFastCGIClient.FSendRequest
    FSent: boolean;        // arti-studio: input was sent that is not in the buffer
    FAnswered: boolean;
    FRetried: boolean;
    FFailed: boolean;
    FOutputDone: boolean;
    FStderrDone: boolean;
    FOutputPending: boolean;
    FNextFree: TLFastCGIRequest;
    FNextSend: TLFastCGIRequest;
    FOnEndRequest: TLFastCGIRequestEvent;
    FOnInput: TLFastCGIRequestEvent;
    FOnOutput: TLFastCGIRequestEvent;
    FOnStderr: TLFastCGIRequestEvent;

    procedure HandleReceive;
    procedure HandleReceiveEnd;
    procedure HandleSend;
    function  Active: boolean;
    procedure AddContent(AReqType: integer; AData: pchar; ASize: integer);
    function  CanResend: boolean;
    procedure DoEndRequest;
    procedure DoOutput;
    procedure DoStderr;
    procedure DropBuffer;
    procedure DropGetValues;
    procedure EndRequest;
    procedure FillInput;
    procedure RewindBuffer;
    procedure SetContentLength(NewLength: integer);
    procedure SendEmptyRec(AType: integer);
    procedure SendGetValues;
    procedure SetID(const NewID: integer);
  public
    constructor Create;
    destructor Destroy; override;

    procedure AbortRequest;
    function  Get(ABuffer: pchar; ASize: integer): integer;
    procedure ParseClientBuffer;
    function  SendBuffer: integer;
    function  SendPrivateBuffer: boolean;
    procedure SendBeginRequest(AType: integer);
    procedure SendParam(const AName, AValue: string; AReqType: integer = FCGI_PARAMS);
    function  SendInput(const ABuffer: pchar; ASize: integer): integer;
    procedure DoneParams;
    procedure DoneInput;

    // arti-studio: in OnEndRequest, the connection was lost or there was none
    property Failed: boolean read FFailed;
    property ID: integer read FID write SetID;
    property StderrDone: boolean read FStderrDone;
    property OutputDone: boolean read FOutputDone;
    property OutputPending: boolean read FOutputPending;
    property OnEndRequest: TLFastCGIRequestEvent read FOnEndRequest write FOnEndRequest;
    property OnInput: TLFastCGIRequestEvent read FOnInput write FOnInput;
    property OnOutput: TLFastCGIRequestEvent read FOnOutput write FOnOutput;
    property OnStderr: TLFastCGIRequestEvent read FOnStderr write FOnStderr;
  end;

  TFastCGIClientState = (fsIdle, fsConnecting, fsConnectingAgain,
    fsStartingServer, fsHeader, fsData, fsFlush);

  PLFastCGIClient = ^TLFastCGIClient;
  TLFastCGIClient = class(TLTcp)
  protected
    FRequests: PLFastCGIRequest;
    FRequestsCount: integer;
    FNextRequestID: integer;
    FRequestsSent: integer;
    FFreeRequest: TLFastCGIRequest;
    FSendRequest: TLFastCGIRequest;
    FRequest: TLFastCGIRequest;
    FState: TFastCGIClientState;
    FNextFree: TLFastCGIClient;
    FPool: TLFastCGIPool;
    FBuffer: pchar;
    FBufferEnd: pchar;
    FBufferPos: pchar;
    FBufferSize: dword;
    FReqType: byte;
    FContentLength: integer;
    FPaddingLength: integer;
    FConnects: integer; // arti-studio: how often Connect was called
    FInConnect: boolean;
    FNewRequest: TLFastCGIRequest; // arti-studio: nobody has its events yet
    FParsing: boolean;
    FValuesAsked: boolean; // arti-studio: in this connection
    FValuesLost: integer;  // arti-studio: how often the connection ended instead of an answer
    FValuesKnown: boolean;

    procedure ConnectEvent(ASocket: TLHandle); override;
    procedure DisconnectEvent(ASocket: TLHandle); override;
    procedure ErrorEvent(ASocket: TLHandle; const msg: string); override;
    function  CreateRequester: TLFastCGIRequest;
    procedure HandleGetValuesResult;
    procedure HandleReceive(ASocket: TLSocket);
    procedure HandleSend(ASocket: TLSocket);
    function  Busy(AExcept: TLFastCGIRequest): boolean;
    procedure CloseConnection;
    procedure ConnectFailed;
    procedure DoParseBuffer;
    procedure DropBuffers;
    procedure FailRequests(AResend: boolean);
    function  OutputWaits: boolean;
    procedure ParseBuffer;
    procedure RemoveFromSendQueue(ARequest: TLFastCGIRequest);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure AddToSendQueue(ARequest: TLFastCGIRequest);
    function  BeginRequest(AType: integer): TLFastCGIRequest;
    procedure EndRequest(ARequest: TLFastCGIRequest);
    procedure Flush;
    function  GetBuffer(ABuffer: pchar; ASize: integer): integer;
    function Connect: Boolean; override;

    property ReqType: byte read FReqType;
    property RequestsSent: integer read FRequestsSent;
  end;

  TSpawnState = (ssNone, ssSpawning, ssSpawned);

  TLFastCGIPool = class(TObject)
  protected
    FClients: PLFastCGIClient;
    FClientsCount: integer;
    FClientsAvail: integer;
    FClientsMax: integer;
    FMaxRequestsConn: integer;
    FFreeClient: TLFastCGIClient;
    FTimer: TLTimer;
    FEventer: TLEventer;
    FAppName: string;
    FAppEnv: string;
    FHost: string;
    FPort: integer;
    FSpawnState: TSpawnState;
    FOnFree: TNotifyEvent;

    procedure AddToFreeClients(AClient: TLFastCGIClient);
    procedure RemoveFromFreeClients(AClient: TLFastCGIClient);
    function  CreateClient: TLFastCGIClient;
    procedure DoFree;
    function  StartServer: boolean;
  public
    constructor Create;
    destructor Destroy; override;

    function  BeginRequest(AType: integer): TLFastCGIRequest;
    procedure EndRequest(AClient: TLFastCGIClient);

    property AppEnv: string read FAppEnv write FAppEnv;
    property AppName: string read FAppName write FAppName;
    property ClientsMax: integer read FClientsMax write FClientsMax;
    property Eventer: TLEventer read FEventer write FEventer;
    property MaxRequestsConn: integer read FMaxRequestsConn write FMaxRequestsConn;
    property Host: string read FHost write FHost;
    property Port: integer read FPort write FPort;
    property Timer: TLTimer read FTimer;
    // arti-studio: BeginRequest may give a request again, after it gave nil
    property OnFree: TNotifyEvent read FOnFree write FOnFree;
  end;

implementation

uses
  {$ifdef UNIX} BaseUnix, {$endif} lCommon, lSpawnFCGI;

const
  DataBufferSize = 64*1024-1;
  MaxContent = $fff8; // arti-studio: of a record, and no padding after it
  PaddingBuffer: array[0..7] of char = (#0, #0, #0, #0, #0, #0, #0, #0);

{ TLFastCGIRequest }

constructor TLFastCGIRequest.Create;
begin
  inherited;

  FBuffer := InitStringBuffer(504);
  FHeader.Version := FCGI_VERSION_1;
  FHeaderPos := -1;
end;

destructor TLFastCGIRequest.Destroy;
begin
  inherited;
  FreeMem(FBuffer.Memory);
end;

// arti-studio: false while it waits for its next use
function TLFastCGIRequest.Active: boolean;
begin
  Result := FNextFree = nil;
end;

procedure TLFastCGIRequest.HandleReceive;
begin
  // arti-studio: a program may say that it does not know these questions
  if FClient.ReqType in [FCGI_GET_VALUES_RESULT, FCGI_UNKNOWN_TYPE] then
  begin
    FClient.HandleGetValuesResult;
    exit;
  end;
  // arti-studio: a second FCGI_END_REQUEST gave the request free twice
  if not Active then
  begin
    FClient.Flush;
    exit;
  end;
  FAnswered := true;
  case FClient.ReqType of
    FCGI_STDOUT: DoOutput;
    FCGI_STDERR: DoStderr;
    FCGI_END_REQUEST: EndRequest;
  else
    FClient.Flush;
  end;
end;

procedure TLFastCGIRequest.HandleReceiveEnd;
begin
  case FClient.ReqType of
    FCGI_STDOUT: FOutputDone := true;
    FCGI_STDERR: FStderrDone := true;
    FCGI_GET_VALUES_RESULT:
    begin
      FClient.HandleGetValuesResult;
      exit;
    end;
  end;
  FAnswered := true;
end;

procedure TLFastCGIRequest.HandleSend;
begin
  if FOnInput <> nil then
    FOnInput(Self);
end;

// arti-studio: nobody took the output when the browser had gone, and the others waited behind it
procedure TLFastCGIRequest.DoOutput;
begin
  if FOnOutput <> nil then
    FOnOutput(Self)
  else
    FClient.Flush;
end;

procedure TLFastCGIRequest.DoStderr;
begin
  if FOnStderr <> nil then
    FOnStderr(Self)
  else
    FClient.Flush;
end;

procedure TLFastCGIRequest.DoEndRequest;
begin
  if FOnEndRequest <> nil then
    FOnEndRequest(Self);
end;

procedure TLFastCGIRequest.EndRequest;
begin
  FOutputDone := false;
  FStderrDone := false;
  FOutputPending := false;
  if not FFailed then
  begin
    // arti-studio: first, as the connection may end below
    FClient.Flush;
    // arti-studio: the program may not have waited for all of the input
    FillInput;
  end;
  if SendPrivateBuffer then
    DropBuffer;
  FClient.EndRequest(Self);
  DoEndRequest;
  FClient.FPool.DoFree;
end;

// arti-studio: the other side waits for the whole record, or takes the next ones for its rest
procedure TLFastCGIRequest.FillInput;
var
  lRest: pchar;
begin
  if FInputSize = 0 then exit;
  lRest := AllocMem(FInputSize);
  AppendString(FBuffer, lRest, FInputSize);
  FreeMem(lRest);
  AppendString(FBuffer, @PaddingBuffer[0], FHeader.PaddingLength);
  FInputSize := 0;
end;

procedure TLFastCGIRequest.DropBuffer;
begin
  FClient.RemoveFromSendQueue(Self);
  RewindBuffer;
  FInputSize := 0;
end;

// arti-studio: whether a request may be sent once more when the connection ends. PHP closes it
// after it has answered FCGI_GET_VALUES, and a kept connection may end at any time. But the program
// may have done what the request says before the connection ended, and an order must not be carried
// out twice.
function TLFastCGIRequest.CanResend: boolean;
begin
  Result := not FFailed and not FRetried and not FSent and not FAnswered
    and ((FBufferSendPos < FParamsEnd)
      or (FRepeatable and (FAsks or (FClient.RequestsSent > 1))));
end;

// arti-studio: a request that cannot be sent again does not go behind FCGI_GET_VALUES, as the
// connection may end after it. Another request asks.
procedure TLFastCGIRequest.DropGetValues;
var
  lSize: integer;
begin
  if not FAsks or (FBufferSendPos > 0) then exit;
  lSize := FBuffer.Pos-FBuffer.Memory-FBufferStart;
  Move(FBuffer.Memory[FBufferStart], FBuffer.Memory^, lSize);
  FBuffer.Pos := FBuffer.Memory+lSize;
  Dec(FParamsEnd, FBufferStart);
  FBufferStart := 0;
  FHeaderPos := -1;
  FAsks := false;
  FClient.FValuesAsked := false;
end;

// arti-studio: gives nothing when the output of another request is there
function TLFastCGIRequest.Get(ABuffer: pchar; ASize: integer): integer;
begin
  if (FClient.FRequest = Self) and (FClient.FState = fsData) then
    Result := FClient.GetBuffer(ABuffer, ASize)
  else
    Result := 0;
end;

procedure TLFastCGIRequest.ParseClientBuffer;
begin
  FOutputPending := false;
  FClient.ParseBuffer;
end;

procedure TLFastCGIRequest.SetID(const NewID: integer);
begin
  FID := NewID;
  FHeader.RequestIDB0 := byte(NewID and $FF);
  FHeader.RequestIDB1 := byte((NewID shr 8) and $FF);
end;

procedure TLFastCGIRequest.SetContentLength(NewLength: integer);
begin
  FContentLength := NewLength;
  FHeader.ContentLengthB0 := byte(NewLength and $FF);
  FHeader.ContentLengthB1 := byte((NewLength shr 8) and $FF);
  FHeader.PaddingLength := byte(7-((NewLength+7) and 7));
end;

type
  TLFastCGIStringSize = record
    Size: integer;
    SizeBuf: array[0..3] of char;
  end;

function GetFastCGIStringSize(ABufferPos: pbyte; var ASize: integer): integer;
begin
  ASize := ABufferPos[0];
  if ASize >= 128 then
  begin
    ASize := ((ABufferPos[0] and $7f) shl 24) or (ABufferPos[1] shl 16)
      or (ABufferPos[2] shl 8) or ABufferPos[3];
    Result := 4;
  end else
    Result := 1;
end;

procedure FillFastCGIStringSize(const AStr: string; var AFastCGIStr: TLFastCGIStringSize);
var
  lLen: dword;
begin
  lLen := dword(Length(AStr));
  if lLen > 127 then
  begin
    AFastCGIStr.Size := 4;
    AFastCGIStr.SizeBuf[0] := char($80 + ((lLen shr 24) and $ff));
    AFastCGIStr.SizeBuf[1] := char((lLen shr 16) and $ff);
    AFastCGIStr.SizeBuf[2] := char((lLen shr 8) and $ff);
    AFastCGIStr.SizeBuf[3] := char(lLen and $ff);
  end else begin
    AFastCGIStr.Size := 1;
    AFastCGIStr.SizeBuf[0] := char(lLen);
  end;
end;

procedure TLFastCGIRequest.SendBeginRequest(AType: integer);
var
  lBody: FCGI_BeginRequestBody;
begin
  FillChar(lBody, sizeof(lBody), 0); // arti-studio: sent what was on the stack in the reserved bytes
  lBody.roleB1 := byte((AType shr 8) and $ff);
  lBody.roleB0 := byte(AType and $ff);
  lBody.flags := FCGI_KEEP_CONN;
  FBufferStart := FBuffer.Pos-FBuffer.Memory;
  FHeader.ReqType := FCGI_BEGIN_REQUEST;
  SetContentLength(sizeof(lBody));
  AppendString(FBuffer, @FHeader, sizeof(FHeader));
  AppendString(FBuffer, @lBody, sizeof(lBody));
end;

// arti-studio: longer parameters, which a long address is enough for, gave a wrong length, and the
// program took a part of them for other records
procedure TLFastCGIRequest.AddContent(AReqType: integer; AData: pchar; ASize: integer);
var
  lSize: integer;
begin
  while ASize > 0 do
  begin
    lSize := ASize;
    if (FHeader.ReqType = AReqType) and (FBufferSendPos = 0) and (FContentLength < MaxContent)
      and (0 <= FHeaderPos) and (FHeaderPos < FBuffer.Pos - FBuffer.Memory) then
    begin
      if lSize > MaxContent-FContentLength then
        lSize := MaxContent-FContentLength;
      { undo padding }
      Dec(FBuffer.Pos, FHeader.PaddingLength);
      SetContentLength(FContentLength+lSize);
      Move(FHeader, FBuffer.Memory[FHeaderPos], sizeof(FHeader));
    end else begin
      if lSize > MaxContent then
        lSize := MaxContent;
      FHeader.ReqType := AReqType;
      SetContentLength(lSize);
      FHeaderPos := FBuffer.Pos - FBuffer.Memory;
      AppendString(FBuffer, @FHeader, sizeof(FHeader));
    end;
    AppendString(FBuffer, AData, lSize);
    AppendString(FBuffer, @PaddingBuffer[0], FHeader.PaddingLength);
    Inc(AData, lSize);
    Dec(ASize, lSize);
  end;
end;

procedure TLFastCGIRequest.SendParam(const AName, AValue: string; AReqType: integer = FCGI_PARAMS);
var
  lNameLen: TLFastCGIStringSize;
  lValueLen: TLFastCGIStringSize;
begin
  if AName = 'REQUEST_METHOD' then
    FRepeatable := (AValue = 'GET') or (AValue = 'HEAD') or (AValue = 'OPTIONS') or (AValue = 'PUT')
      or (AValue = 'DELETE');
  FillFastCGIStringSize(AName, lNameLen);
  FillFastCGIStringSize(AValue, lValueLen);
  AddContent(AReqType, @lNameLen.SizeBuf[0], lNameLen.Size);
  AddContent(AReqType, @lValueLen.SizeBuf[0], lValueLen.Size);
  AddContent(AReqType, pchar(AName), Length(AName));
  AddContent(AReqType, pchar(AValue), Length(AValue));
end;

procedure TLFastCGIRequest.SendGetValues;
var
  lRequestID: integer;
begin
  FAsks := true;
  FClient.FValuesAsked := true;
  { management record type has request id 0 }
  lRequestID := ID;
  ID := 0;
  SendParam('FCGI_MAX_REQS', '', FCGI_GET_VALUES);
  // arti-studio: FCGI_MAX_REQS is for all connections together
  SendParam('FCGI_MPXS_CONNS', '', FCGI_GET_VALUES);
  { if we're the first connection, ask max. # connections }
  if FClient.FPool.FClientsAvail = 1 then
    SendParam('FCGI_MAX_CONNS', '', FCGI_GET_VALUES);
  ID := lRequestID;
end;

// arti-studio: ABuffer begins with what was not taken the last time, but may be somewhere else now.
// The rest was sent from the old place.
function  TLFastCGIRequest.SendInput(const ABuffer: pchar; ASize: integer): integer;
var
  lSize, lWritten: integer;
begin
  { nobody wants it }
  if FFailed then exit(ASize);
  DropGetValues;
  Result := 0;
  while Result < ASize do
  begin
    if FInputSize = 0 then
    begin
      lSize := ASize-Result;
      if lSize > MaxContent then
        lSize := MaxContent;
      FInputSize := lSize;
      FHeader.ReqType := FCGI_STDIN;
      SetContentLength(FInputSize);
      AppendString(FBuffer, @FHeader, sizeof(FHeader));
    end;
    if not SendPrivateBuffer then
      exit;
    lSize := ASize-Result;
    if lSize > FInputSize then
      lSize := FInputSize;
    lWritten := FClient.Send(ABuffer[Result], lSize);
    if lWritten <= 0 then
    begin
      FClient.AddToSendQueue(Self);
      exit;
    end;
    FSent := true;
    RewindBuffer;
    Inc(Result, lWritten);
    Dec(FInputSize, lWritten);
    if FInputSize = 0 then
    begin
      // arti-studio: another request may send only when the whole record is out
      AppendString(FBuffer, @PaddingBuffer[0], FHeader.PaddingLength);
      if not SendPrivateBuffer then
        exit;
      { the others get their turn }
      FClient.RemoveFromSendQueue(Self);
    end;
  end;
  SendPrivateBuffer;
end;

procedure TLFastCGIRequest.RewindBuffer;
begin
  FBufferSendPos := 0;
  FBufferStart := 0;
  FHeaderPos := -1;
  { rewind stringbuffer }
  FBuffer.Pos := FBuffer.Memory;
end;

function TLFastCGIRequest.SendPrivateBuffer: boolean;
var
  lWritten: integer;
begin
  { nothing to send ? }
  if (FBuffer.Pos-FBuffer.Memory = FBufferSendPos) or FFailed then
    exit(true);
  Result := false;
  { already a queue and we are not first in line ? no use in trying to send then }
  // arti-studio: was sent before there was a connection, which ended it
  if ((FClient.FSendRequest = nil) or (FClient.FSendRequest = Self)) and FClient.Connected then
  repeat
    lWritten := FClient.Send(FBuffer.Memory[FBufferSendPos],
      FBuffer.Pos-FBuffer.Memory-FBufferSendPos);
    // arti-studio: one time was not enough, as OnCanSend comes after one that has sent nothing
    if lWritten <= 0 then
      break;
    Inc(FBufferSendPos, lWritten);
    Result := FBufferSendPos = FBuffer.Pos-FBuffer.Memory;
  until Result;
  // arti-studio: the buffer stays as it is, see CanResend
  if not Result then
    FClient.AddToSendQueue(Self)
  else
  if FInputSize = 0 then
    FClient.RemoveFromSendQueue(Self);
end;

// arti-studio: gives how much input it has sent, which SendInput does alone now
function TLFastCGIRequest.SendBuffer: integer;
begin
  SendPrivateBuffer;
  Result := 0;
end;

procedure TLFastCGIRequest.SendEmptyRec(AType: integer);
begin
  FHeader.ReqType := AType;
  SetContentLength(0);
  AppendString(FBuffer, @FHeader, sizeof(FHeader));
  { no padding needed for empty string }
end;

procedure TLFastCGIRequest.DoneParams;
begin
  SendEmptyRec(FCGI_PARAMS);
  FParamsEnd := FBuffer.Pos-FBuffer.Memory;
  if not FRepeatable then
    DropGetValues;
end;

procedure TLFastCGIRequest.DoneInput;
begin
  FInputDone := true;
  // arti-studio: the connection failed in BeginRequest, when there was nobody to tell it to
  if FFailed then
  begin
    EndRequest;
    exit;
  end;
  SendEmptyRec(FCGI_STDIN);
  SendPrivateBuffer;
end;

procedure TLFastCGIRequest.AbortRequest;
begin
  // arti-studio: the program is through with it, or as good as that, and does not expect
  // FCGI_ABORT_REQUEST anymore
  if FOutputDone and FInputDone and not FFailed then exit;
  if not FFailed and not FClient.Busy(Self) then
  begin
    // arti-studio: it may have much to say until it looks for FCGI_ABORT_REQUEST, if it does at
    // all. The end of the connection says the same when it has no other request.
    FClient.CloseConnection;
    FFailed := true;
  end;
  if FFailed then
  begin
    EndRequest;
    exit;
  end;
  FillInput;
  if FOutputDone then
    SendEmptyRec(FCGI_STDIN)
  else
    SendEmptyRec(FCGI_ABORT_REQUEST);
  FInputDone := true;
  SendPrivateBuffer;
  // arti-studio: nobody takes the rest of the output now, and the others wait behind it
  if FOutputPending then
    ParseClientBuffer;
end;

{ TLFastCGIClient }

constructor TLFastCGIClient.Create(AOwner: TComponent);
begin
  inherited;

  FBuffer := GetMem(DataBufferSize+1);
  FBufferPos := FBuffer;
  FBufferEnd := FBuffer;
  FRequests := AllocMem(sizeof(TLFastCGIRequest));
  FRequestsCount := 1;
  FFreeRequest := nil;
  OnReceive := @HandleReceive;
  OnCanSend := @HandleSend;
end;

destructor TLFastCGIClient.Destroy;
var
  I: integer;
begin
  FState := fsIdle; { no events for the requests }
  for I := 0 to FNextRequestID-1 do
    FRequests[I].Free;
  FreeMem(FRequests);
  FreeMem(FBuffer);
  inherited;
end;

function TLFastCGIClient.GetBuffer(ABuffer: pchar; ASize: integer): integer;
begin
  Result := FBufferEnd - FBufferPos;
  if Result > FContentLength then
    Result := FContentLength;
  if Result > ASize then
    Result := ASize;
  Move(FBufferPos^, ABuffer^, Result);
  Inc(FBufferPos, Result);
  Dec(FContentLength, Result);
  { buffer empty? reset }
  if FBufferPos = FBufferEnd then
  begin
    FBufferPos := FBuffer;
    FBufferEnd := FBuffer;
  end;
end;

procedure TLFastCGIClient.ConnectEvent(ASocket: TLHandle);
begin
  if FPool.FSpawnState = ssSpawning then
    FPool.FSpawnState := ssSpawned;
  FState := fsHeader;
  if FPool <> nil then
    FPool.AddToFreeClients(Self);

  // arti-studio: input waited until the program had confirmed the beginning of the request
  {$if declared(ssNoDelay)}
  TLSocket(ASocket).SetState(ssNoDelay);
  {$endif}
  inherited;
  // arti-studio: the requests have waited for this
  HandleSend(nil);
end;

function TLFastCGIClient.Busy(AExcept: TLFastCGIRequest): boolean;
var
  I: integer;
begin
  for I := 0 to FNextRequestID-1 do
    if FRequests[I].Active and (FRequests[I] <> AExcept) then
      exit(true);
  Result := false;
end;

procedure TLFastCGIClient.CloseConnection;
begin
  if FState in [fsIdle, fsStartingServer] then exit;
  Disconnect;
  FState := fsIdle;
  DropBuffers;
end;

procedure TLFastCGIClient.DropBuffers;
var
  I: integer;
begin
  for I := 0 to FNextRequestID-1 do
    if not FRequests[I].Active or FRequests[I].FFailed then
      FRequests[I].DropBuffer;
end;

// arti-studio: there is no connection anymore. All requests that wait for something are told, or
// sent again.
procedure TLFastCGIClient.FailRequests(AResend: boolean);
var
  I: integer;
  needReconnect: boolean;
begin
  FState := fsIdle;
  needReconnect := false;
  { all of them first, as the events may begin with other requests }
  for I := 0 to FNextRequestID-1 do
    if FRequests[I].Active then
    begin
      FRequests[I].FOutputPending := false;
      if AResend and FRequests[I].CanResend then
      begin
        needReconnect := true;
        // arti-studio: this program does not like the question, and it is not asked again
        if FRequests[I].FAsks and not FValuesKnown then
        begin
          Inc(FValuesLost);
          FValuesKnown := FValuesLost = 2;
        end;
        FRequests[I].FRetried := true;
        FRequests[I].FBufferSendPos := FRequests[I].FBufferStart;
        AddToSendQueue(FRequests[I]);
      end else
        FRequests[I].FFailed := true;
    end;
  DropBuffers;
  for I := 0 to FNextRequestID-1 do
    if FRequests[I].Active and FRequests[I].FFailed and (FRequests[I] <> FNewRequest) then
      FRequests[I].EndRequest;
  if needReconnect and (FState = fsIdle) then
    Connect;
end;

procedure TLFastCGIClient.DisconnectEvent(ASocket: TLHandle);
begin
  inherited;
  // arti-studio: there may be another connection already. The requests whose buffer was sent
  // were waited for, and the others, which could be sent again, were ended.
  if (FState in [fsHeader, fsData, fsFlush]) and not Connected then
    FailRequests(true);
end;

procedure TLFastCGIClient.ErrorEvent(ASocket: TLHandle; const msg: string);
begin
  // arti-studio: an error in Connect is handled there, when there is no socket left of it
  if not FInConnect and (FState in [fsConnecting, fsConnectingAgain]) then
    ConnectFailed;
end;

procedure TLFastCGIClient.ConnectFailed;
begin
  if (FState = fsConnecting) and FPool.StartServer then
  begin
    FState := fsStartingServer;
    // arti-studio: waited for a timer that the program had to call, but did not know of
    Connect;
  end else
    // arti-studio: only the first request was ended, and before the next one could begin
    FailRequests(false);
end;

// arti-studio: the lengths that the program told were believed
procedure TLFastCGIClient.HandleGetValuesResult;
var
  lNameLen, lValueLen, lIntVal, lCode, lMaxReqs: integer;
  lBufferPtr, lEnd: pchar;
  lName, lValue: string;
begin
  { wait for all of it }
  if FBufferEnd-FBufferPos < FContentLength then exit;
  lMaxReqs := 0;
  lBufferPtr := FBufferPos;
  lEnd := FBufferPos+FContentLength;
  while lEnd-lBufferPtr >= 8 do
  begin
    Inc(lBufferPtr, GetFastCGIStringSize(PByte(lBufferPtr), lNameLen));
    Inc(lBufferPtr, GetFastCGIStringSize(PByte(lBufferPtr), lValueLen));
    if (lNameLen > lEnd-lBufferPtr) or (lValueLen > lEnd-lBufferPtr-lNameLen) then
      break;
    SetString(lName, lBufferPtr, lNameLen);
    SetString(lValue, lBufferPtr+lNameLen, lValueLen);
    Inc(lBufferPtr, lNameLen+lValueLen);
    Val(lValue, lIntVal, lCode);
    if (lCode <> 0) or (lIntVal < 0) then
      continue;
    if (lName = 'FCGI_MAX_REQS') and (lMaxReqs = 0) then
      lMaxReqs := lIntVal
    else if (lName = 'FCGI_MPXS_CONNS') and (lIntVal = 0) then
      lMaxReqs := 1
    else if (lName = 'FCGI_MAX_CONNS') and (lIntVal > 0) then
      FPool.ClientsMax := lIntVal;
  end;
  Inc(FBufferPos, FContentLength);
  FContentLength := 0;
  FValuesKnown := true;

  { an id has two bytes }
  if lMaxReqs > $ffff then
    lMaxReqs := $ffff;
  if (lMaxReqs > 0) and (lMaxReqs < FNextRequestID) then
    lMaxReqs := FNextRequestID;
  if (lMaxReqs > 0) and (lMaxReqs <> FRequestsCount) then
  begin
    ReallocMem(FRequests, sizeof(TLFastCGIRequest)*lMaxReqs);
    // arti-studio: whatever was there was taken for requests
    if lMaxReqs > FRequestsCount then
      FillChar(FRequests[FRequestsCount], sizeof(TLFastCGIRequest)*(lMaxReqs-FRequestsCount), 0);
    FRequestsCount := lMaxReqs;
  end;
  FPool.AddToFreeClients(Self);
  FPool.DoFree;
end;

// arti-studio: it stays in the buffer until the request wants it
function TLFastCGIClient.OutputWaits: boolean;
begin
  Result := (FState = fsData) and (FBufferPos < FBufferEnd)
    and not (FReqType in [FCGI_GET_VALUES_RESULT, FCGI_UNKNOWN_TYPE]);
end;

procedure TLFastCGIClient.HandleReceive(ASocket: TLSocket);
var
  lRead, lSize: integer;
begin
  // arti-studio: the end of the buffer was never used again while the output went on, and a read
  // of nothing raises an exception
  if FBufferPos > FBuffer then
  begin
    lSize := FBufferEnd-FBufferPos;
    Move(FBufferPos^, FBuffer^, lSize);
    FBufferPos := FBuffer;
    FBufferEnd := FBuffer+lSize;
  end;
  lSize := DataBufferSize-(FBufferEnd-FBuffer);
  if (lSize = 0) or OutputWaits then
  begin
    if Iterator <> nil then
      Iterator.IgnoreRead := true;
    exit;
  end;
  lRead := Get(FBufferEnd^, lSize);
  if lRead = 0 then exit;
  Inc(FBufferEnd, lRead);
  ParseBuffer;
end;

procedure TLFastCGIClient.HandleSend(ASocket: TLSocket);
var
  lRequest: TLFastCGIRequest;
begin
  while FSendRequest <> nil do
  begin
    lRequest := FSendRequest;
    if not lRequest.SendPrivateBuffer then exit;
    if lRequest.FInputSize = 0 then
      RemoveFromSendQueue(lRequest);
    lRequest.HandleSend;
    { it has come back, or is amid a record }
    if FSendRequest = lRequest then exit;
  end;
end;

// arti-studio: the first one in this list is the one that sends. It was the last one, so that the
// requests were mixed up.
procedure TLFastCGIClient.AddToSendQueue(ARequest: TLFastCGIRequest);
var
  lRequest: TLFastCGIRequest;
begin
  if ARequest.FQueued then exit;

  ARequest.FQueued := true;
  ARequest.FNextSend := nil;
  if FSendRequest = nil then
    FSendRequest := ARequest
  else begin
    lRequest := FSendRequest;
    while lRequest.FNextSend <> nil do
      lRequest := lRequest.FNextSend;
    lRequest.FNextSend := ARequest;
  end;
end;

procedure TLFastCGIClient.RemoveFromSendQueue(ARequest: TLFastCGIRequest);
var
  lRequest: TLFastCGIRequest;
begin
  if not ARequest.FQueued then exit;

  if FSendRequest = ARequest then
    FSendRequest := ARequest.FNextSend
  else begin
    lRequest := FSendRequest;
    while lRequest.FNextSend <> ARequest do
      lRequest := lRequest.FNextSend;
    lRequest.FNextSend := ARequest.FNextSend;
  end;
  ARequest.FNextSend := nil;
  ARequest.FQueued := false;
  { the next one has waited for this }
  if (FSendRequest <> nil) and Connected then
    Iterator.IgnoreWrite := false;
end;

procedure TLFastCGIClient.ParseBuffer;
begin
  { the events of the requests come back here }
  if FParsing then exit;
  FParsing := true;
  try
    DoParseBuffer;
  finally
    FParsing := false;
  end;
  // arti-studio: the event would come again and again while nobody takes the output
  if Connected then
    Iterator.IgnoreRead := OutputWaits;
end;

procedure TLFastCGIClient.DoParseBuffer;
var
  lHeader: PFCGI_Header;
  lReqIndex, lConnects, lLeft: integer;
begin
  lConnects := FConnects;
  repeat
    case FState of
      fsHeader:
      begin
        if FBufferEnd-FBufferPos < sizeof(FCGI_Header) then
          exit;
        lHeader := PFCGI_Header(FBufferPos);
        FReqType := lHeader^.ReqType;
        lReqIndex := (lHeader^.RequestIDB1 shl 8) or lHeader^.RequestIDB0;
        FContentLength := (lHeader^.ContentLengthB1 shl 8) or lHeader^.ContentLengthB0;
        FPaddingLength := lHeader^.PaddingLength;
        Inc(FBufferPos, sizeof(lHeader^));
        if lReqIndex > 0 then
          Dec(lReqIndex);
        if (lReqIndex < FRequestsCount) and (FRequests[lReqIndex] <> nil) then
        begin
          FRequest := FRequests[lReqIndex];
          if FContentLength > 0 then
            FState := fsData
          else begin
            FRequest.HandleReceiveEnd;
            Flush;
          end;
        end else
          Flush;
      end;
      fsData:
      begin
        lLeft := FContentLength;
        FRequest.HandleReceive;
        // arti-studio: the connection may be another one now
        if FConnects <> lConnects then exit;
        if FState <> fsData then continue;
        if FContentLength = 0 then
          Flush
        else
        if not OutputWaits then
          exit
        else
        // arti-studio: it may want the rest at once. Nobody would ask for it again.
        if FContentLength = lLeft then
        begin
          if (FReqType = FCGI_STDOUT) and (FRequest.FOnOutput <> nil) then
          begin
            FRequest.FOutputPending := true;
            exit;
          end;
          Flush;
        end;
      end;
      fsFlush: Flush;
    else
      exit;
    end;
  until FBufferPos = FBufferEnd;
end;

procedure TLFastCGIClient.Flush;

  function FlushSize(var ANumBytes: integer): boolean;
  var
    lFlushBytes: integer;
  begin
    lFlushBytes := ANumBytes;
    if lFlushBytes > FBufferEnd - FBufferPos then
      lFlushBytes := FBufferEnd - FBufferPos;
    Dec(ANumBytes, lFlushBytes);
    Inc(FBufferPos, lFlushBytes);
    Result := ANumBytes = 0;
  end;

begin
  FState := fsFlush;
  if FlushSize(FContentLength) and FlushSize(FPaddingLength) then
  begin
    { buffer empty? reset }
    if FBufferPos = FBufferEnd then
    begin
      FBufferPos := FBuffer;
      FBufferEnd := FBuffer;
    end;
    FState := fsHeader;
    FRequest := nil;
  end;
end;

function TLFastCGIClient.CreateRequester: TLFastCGIRequest;
begin
  if FRequests[FNextRequestID] = nil then
    FRequests[FNextRequestID] := TLFastCGIRequest.Create;
  Result := FRequests[FNextRequestID];
  Inc(FNextRequestID);
  Result.FClient := Self;
  Result.ID := FNextRequestID;  { request ids start at 1 }
end;

function TLFastCGIClient.Connect: Boolean;
var
  I: integer;
begin
  if FState <> fsStartingServer then
    FState := fsConnecting
  else
    FState := fsConnectingAgain;
  Inc(FConnects);
  // arti-studio: was 0 after the other side had closed, and went on after this one had. Some
  // requests may have waited for this connection.
  FRequestsSent := 0;
  for I := 0 to FNextRequestID-1 do
    if FRequests[I].Active and (FRequests[I] <> FNewRequest) then
      Inc(FRequestsSent);
  // arti-studio: the rest of the last connection was taken for the beginning of this one
  FBufferPos := FBuffer;
  FBufferEnd := FBuffer;
  FContentLength := 0;
  FPaddingLength := 0;
  FRequest := FRequests[0];
  FValuesAsked := false;
  FInConnect := true;
  Result := inherited Connect(FPool.Host, FPool.Port);
  FInConnect := false;
  if not Result then
    ConnectFailed;
end;

function TLFastCGIClient.BeginRequest(AType: integer): TLFastCGIRequest;
begin
  // arti-studio: the program may have ended the connection since the last request, and what is sent
  // now would be lost
  if (FState = fsHeader) and Connected and not FParsing and not Busy(nil) then
    HandleReceive(nil);
  // arti-studio: it was lost while something was sent, and DisconnectEvent has not come yet
  if (FState in [fsHeader, fsData, fsFlush]) and not Connected then
    FailRequests(true);

  if FFreeRequest <> nil then
  begin
    Result := FFreeRequest.FNextFree;
    if FFreeRequest = FFreeRequest.FNextFree then
      FFreeRequest := nil
    else
      FFreeRequest.FNextFree := FFreeRequest.FNextFree.FNextFree;
    Result.FNextFree := nil;
  end else
  if FNextRequestID >= FRequestsCount then
    exit(nil)
  else begin
    Result := CreateRequester;
  end;

  Result.FInputDone := false;
  Result.FOutputDone := false;
  Result.FStderrDone := false;
  Result.FSent := false;
  Result.FAnswered := false;
  Result.FRetried := false;
  Result.FFailed := false;
  Result.FAsks := false;
  Result.FRepeatable := false;
  Result.FParamsEnd := high(Result.FParamsEnd);

  // arti-studio: began again while it was connecting
  if FState = fsIdle then
  begin
    FNewRequest := Result;
    Connect;
    FNewRequest := nil;
  end;

  // arti-studio: was only asked in a new connection
  if not FValuesKnown and not FValuesAsked and not Result.FFailed
    and (Result.FBuffer.Pos = Result.FBuffer.Memory) then
    Result.SendGetValues;
  Result.SendBeginRequest(AType);
  Inc(FRequestsSent);
end;

procedure TLFastCGIClient.EndRequest(ARequest: TLFastCGIRequest);
begin
  if FFreeRequest <> nil then
    ARequest.FNextFree := FFreeRequest.FNextFree
  else
    FFreeRequest := ARequest;
  FFreeRequest.FNextFree := ARequest;
  if FPool <> nil then
    FPool.EndRequest(Self);
end;

{ TLFastCGIPool }

constructor TLFastCGIPool.Create;
begin
  FClientsMax := 1;
  FMaxRequestsConn := 1;
  inherited;
end;

destructor TLFastCGIPool.Destroy;
var
  I: integer;
begin
  for I := 0 to FClientsAvail-1 do
    FClients[I].Free;
  FreeMem(FClients);
  if FTimer <> nil then
    FTimer.Free;
  inherited;
end;

function  TLFastCGIPool.CreateClient: TLFastCGIClient;
begin
  if FClientsAvail = FClientsCount then
  begin
    Inc(FClientsCount, 64);
    ReallocMem(FClients, FClientsCount*sizeof(TLFastCGIRequest));
  end;
  Result := TLFastCGIClient.Create(nil);
  Result.FPool := Self;
  Result.Eventer := FEventer;
  FClients[FClientsAvail] := Result;
  Inc(FClientsAvail);
end;

// arti-studio: all requests went to the same connection, and waited there when one visitor did not
// read its output. An idle one comes first, then a new one, and then the ones without such output.
function  TLFastCGIPool.BeginRequest(AType: integer): TLFastCGIRequest;
var
  lClient, lBest: TLFastCGIClient;
  I, lBusy, lBestBusy: integer;
begin
  Result := nil;
  repeat
    lBest := nil;
    lBestBusy := 0;
    lClient := FFreeClient;
    if lClient <> nil then
    repeat
      lClient := lClient.FNextFree;
      lBusy := ord(lClient.Busy(nil)) + ord(lClient.OutputWaits);
      if (lBest = nil) or (lBusy < lBestBusy) then
      begin
        lBest := lClient;
        lBestBusy := lBusy;
      end;
    until (lBestBusy = 0) or (lClient = FFreeClient);

    if ((lBest = nil) or (lBestBusy > 0)) and (FClientsAvail < FClientsMax) then
      exit(CreateClient.BeginRequest(AType));
    { all clients busy }
    if lBest = nil then exit;
    { another one will soon be free }
    if lBestBusy > 1 then
      for I := 0 to FClientsAvail-1 do
        if FClients[I].FNextFree = nil then exit;
    Result := lBest.BeginRequest(AType);
    if Result <> nil then exit;
    { Result = nil -> no free requesters on this client }
    RemoveFromFreeClients(lBest);
  until false;
end;

procedure TLFastCGIPool.DoFree;
begin
  if FOnFree <> nil then
    FOnFree(Self);
end;

procedure TLFastCGIPool.EndRequest(AClient: TLFastCGIClient);
begin
  // arti-studio: other requests ended with it, and only the first connection was closed
  if (AClient.RequestsSent >= FMaxRequestsConn) and not AClient.Busy(nil) then
    AClient.CloseConnection;
  AddToFreeClients(AClient);
end;

procedure TLFastCGIPool.AddToFreeClients(AClient: TLFastCGIClient);
begin
  if AClient.FNextFree <> nil then exit;

  if FFreeClient = nil then
    FFreeClient := AClient
  else
    AClient.FNextFree := FFreeClient.FNextFree;
  FFreeClient.FNextFree := AClient;
end;

procedure TLFastCGIPool.RemoveFromFreeClients(AClient: TLFastCGIClient);
var
  lPrev: TLFastCGIClient;
begin
  if AClient.FNextFree = nil then exit;

  lPrev := AClient;
  while lPrev.FNextFree <> AClient do
    lPrev := lPrev.FNextFree;
  if lPrev = AClient then
    FFreeClient := nil
  else begin
    lPrev.FNextFree := AClient.FNextFree;
    if FFreeClient = AClient then
      FFreeClient := lPrev;
  end;
  AClient.FNextFree := nil;
end;

// arti-studio: nobody listens at the port. True when somebody does now, also when the program had
// ended since it was started the last time.
function TLFastCGIPool.StartServer: boolean;
var
  lIntf: string;
  lResult: integer;
begin
  if FAppName = '' then exit(false);
  // arti-studio: whoever reaches the port of PHP can have it run anything
  lIntf := LADDR_ANY;
  if (FHost = '') or SameText(FHost, 'localhost') then
    lIntf := LADDR_LO
  else if Copy(FHost, 1, 4) = '127.' then
    lIntf := FHost;
  lResult := SpawnFCGIProcess(FAppName, FAppEnv, FPort, lIntf);
  if lResult = 0 then
    FSpawnState := ssSpawning;
  Result := (lResult = 0)
    {$ifdef UNIX} or (lResult = ESysEADDRINUSE) {$endif}; { another client was faster }
end;

end.
