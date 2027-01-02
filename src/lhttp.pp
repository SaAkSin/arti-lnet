{ HTTP server and client components

  Copyright (C) 2006-2008 Micha Nelissen

  This library is Free software; you can redistribute it and/or modify it
  under the terms of the GNU Library General Public License as published by
  the Free Software Foundation; either version 2 of the License, or (at your
  option) any later version.

  This program is distributed in the hope that it will be useful, but WITHOUT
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

unit lhttp;

{$mode objfpc}{$h+}
{$inline on}

interface

uses
  classes, sysutils, lnet, lnetssl, levents, lhttputil, lstrbuffer;

type
  TLHTTPMethod = (hmHead, hmGet, hmPost, hmDelete, hmUnknown, hmPut, hmPatch, hmOptions);
  TLHTTPMethods = set of TLHTTPMethod;
  TLHTTPParameter = (hpConnection, hpContentLength, hpContentType,
    hpAccept, hpAcceptCharset, hpAcceptEncoding, hpAcceptLanguage, hpHost,
    hpFrom, hpReferer, hpUserAgent, hpRange, hpTransferEncoding,
    hpIfModifiedSince, hpIfUnmodifiedSince, hpCookie, hpXRequestedWith,
    hpAuthorization);
  TLHTTPStatus = (hsUnknown, hsOK, hsNoContent, hsPartialContent,
    hsMovedPermanently, hsFound, hsNotModified,
    hsBadRequest, hsUnauthorized, hsForbidden, hsNotFound, hsPreconditionFailed, hsRequestTooLong,
    hsInternalError, hsNotImplemented, hsNotAllowed);
  TLHTTPTransferEncoding = (teIdentity, teChunked);
  TLHTTPClientError = (ceNone, ceMalformedStatusLine, ceVersionNotSupported,
    ceUnsupportedEncoding, ceMalformedResponse, ceIncompleteResponse);

const
  HTTPDisconnectStatuses = [hsBadRequest, hsRequestTooLong, hsForbidden,
    hsInternalError, hsNotAllowed];
  HTTPMethodStrings: array[TLHTTPMethod] of string =
    ('HEAD', 'GET', 'POST', 'DELETE', '', 'PUT', 'PATCH', 'OPTIONS');
  HTTPParameterStrings: array[TLHTTPParameter] of string =
    ('CONNECTION', 'CONTENT-LENGTH', 'CONTENT-TYPE', 'ACCEPT',
     'ACCEPT-CHARSET', 'ACCEPT-ENCODING', 'ACCEPT-LANGUAGE', 'HOST',
     'FROM', 'REFERER', 'USER-AGENT', 'RANGE', 'TRANSFER-ENCODING',
     'IF-MODIFIED-SINCE', 'IF-UNMODIFIED-SINCE', 'COOKIE', 'X-REQUESTED-WITH',
     'AUTHORIZATION');
  HTTPStatusCodes: array[TLHTTPStatus] of dword =
    (0, 200, 204, 206, 301, 302, 304, 400, 401, 403, 404, 412, 414, 500, 501, 405);
  HTTPTexts: array[TLHTTPStatus] of string =
    ('', 'OK', 'No Content', 'Partial Content', 'Moved Permanently', 'Found',
     'Not Modified', 'Bad Request', 'Unauthorized', 'Forbidden',
     'Not Found', 'Precondition Failed', 'Request Too Long', 'Internal Error',
     'Method Not Implemented', 'Method Not Allowed');
  HTTPDescriptions: array[TLHTTPStatus] of string = (
      { hsUnknown }
    '',
      { hsOK }
    '',
      { hsNoContent }
    '',
      { hsPartialContent }
    '',
      { hsMovedPermanently }
    '',
      { hsFound }
    '',
      { hsNotModified }
    '',
      { hsBadRequest }
    '<html><head><title>400 Bad Request</title></head><body>'+#10+
    '<h1>Bad Request</h1>'+#10+
    '<p>Your browser did a request this server did not understand.</p>'+#10+
    '</body></html>'+#10,
      { hsUnauthorized }
    '<html><head><title>401 Unauthorized</title></head><body>'+#10+
    '<h1>Unauthorized</h1>'+#10+
    '<p>You must provide valid credentials to access this resource.</p>'+#10+
    '</body></html>'+#10,
      { hsForbidden }
    '<html><head><title>403 Forbidden</title></head><body>'+#10+
    '<h1>Forbidden</h1>'+#10+
    '<p>You do not have permission to access this resource.</p>'+#10+
    '</body></html>'+#10,
      { hsNotFound }
    '<html><head><title>404 Not Found</title></head><body>'+#10+
    '<h1>Not Found</h1>'+#10+
    '<p>The requested URL was not found on this server.</p>'+#10+
    '</body></html>'+#10,
      { hsPreconditionFailed }
    '<html><head><title>412 Precondition Failed</title></head><body>'+#10+
    '<h1>Precondition Failed</h1>'+#10+
    '<p>The precondition on the request evaluated to false.</p>'+#10+
    '</body></html>'+#10,
      { hsRequestTooLong }
    '<html><head><title>414 Request Too Long</title></head><body>'+#10+
    '<h1>Bad Request</h1>'+#10+
    '<p>Your browser did a request that was too long for this server to parse.</p>'+#10+
    '</body></html>'+#10,
      { hsInternalError }
    '<html><head><title>500 Internal Error</title></head><body>'+#10+
    '<h1>Internal Error</h1>'+#10+
    '<p>An error occurred while generating the content for this request.</p>'+#10+
    '</body></html>'+#10,
      { hsNotImplemented }
    '<html><head><title>501 Method Not Implemented</title></head><body>'+#10+
    '<h1>Method Not Implemented</h1>'+#10+
    '<p>The method used in the request is invalid.</p>'+#10+
    '</body></html>'+#10,
      { hsNotAllowed }
    '<html><head><title>405 Method Not Allowed</title></head><body>'+#10+
    '<h1>Method Not Allowed</h1>'+#10+
    '<p>The method used in the request is not allowed on the resource specified in the URL.</p>'+#10+
    '</body></html>'+#10);


type
  TLHTTPSocket = class;
  TLHTTPConnection = class;
  TLHTTPClientSocket = class;

  PRequestInfo = ^TRequestInfo;
  TRequestInfo = record
    RequestType: TLHTTPMethod;
    DateTime: TDateTime;
    Method: pchar;
    Argument: pchar;
    QueryParams: pchar;
    VersionStr: pchar;
    Version: dword;
  end;

  PClientRequest = ^TClientRequest;
  TClientRequest = record
    Method: TLHTTPMethod;
    URI: string;
    QueryParams: string;
    RangeStart: qword;
    RangeEnd: qword;
  end;

  PClientResponse = ^TClientResponse;
  TClientResponse = record
    Status: TLHTTPStatus;
    Version: dword;
    Reason: string;
    StatusCode: dword; // arti-studio: the number itself, as Status has only some of them
  end;

  PHeaderOutInfo = ^THeaderOutInfo;
  THeaderOutInfo = record
    ContentLength: int64;
    TransferEncoding: TLHTTPTransferEncoding;
    ExtraHeaders: TStringBuffer;
    Version: dword;
  end;

  PResponseInfo = ^TResponseInfo;
  TResponseInfo = record
    Status: TLHTTPStatus;
    ContentType: string;
    ContentCharset: string;
    LastModified: TDateTime;
    // arti-studio: for a status that TLHTTPStatus does not have. Status is then a similar one.
    StatusCode: dword;
    Reason: string;
  end;

  TWriteBlockStatus = (wsPendingData, wsWaitingData, wsDone);
  TWriteBlockMethod = function: TWriteBlockStatus of object;

  TOutputItem = class(TObject)
  protected
    FBuffer: pchar;
    FBufferPos: integer;
    FBufferSize: integer;
    FBufferOffset: integer;
    FOutputPending: boolean;
    FInputPaused: boolean; // arti-studio: ContinueInput comes when HandleInput may be called again
    FOfProgram: boolean;   // arti-studio: comes from another program, which may never say anything
    FEof: boolean;
    FPrev: TOutputItem;
    FNext: TOutputItem;
    FPrevDelayFree: TOutputItem;
    FNextDelayFree: TOutputItem;
    FSocket: TLHTTPSocket;
    FWriteBlock: TWriteBlockMethod;

    procedure DoneInput; virtual;
    function  HandleInput(ABuffer: pchar; ASize: integer): integer; virtual;
    function  WriteBlock: TWriteBlockStatus; virtual;
    procedure ContinueInput;
    procedure EnterEvent;
    procedure EventDone;
  public
    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    procedure LogError(const AMessage: string);

    property Socket: TLHTTPSocket read FSocket;
  end;

  TProcMethod = procedure of object;

  TBufferOutput = class(TOutputItem)
  protected
    FPrepareBuffer: TProcMethod;
    FFinishBuffer: TProcMethod;
    FBufferMemSize: integer;
    FChunked: boolean;
    FLimited: boolean;  // arti-studio: FRemaining is what is missing of the announced length
    FRemaining: int64;

    procedure PrepareBuffer;
    procedure PrepareChunk;
    procedure FinishBuffer;
    procedure FinishChunk;
    procedure SelectChunked;
    procedure SelectPlain;
    procedure NewBuffer(MinBufferSize: integer);
    procedure PrependBufferOutput(MinBufferSize: integer);
    procedure PrependStreamOutput(AStream: TStream; AFree: boolean);
    procedure PrependText(const AText: string);
    function TakeLength(ASize: int64): int64;
    function FillBuffer: TWriteBlockStatus; virtual; abstract;
    function WriteChunk: TWriteBlockStatus;
    function WritePlain: TWriteBlockStatus;
    function WriteBlock: TWriteBlockStatus; override;
  public
    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    procedure Add(ABuf: pointer; ASize: integer);
    procedure Add(const AStr: string);
    procedure Add(AStream: TStream; AQueue: boolean = false; AFree: boolean = true);
  end;

  TMemoryOutput = class(TOutputItem)
  protected
    FFreeBuffer: boolean;
  public
    constructor Create(ASocket: TLHTTPSocket; ABuffer: pointer;
      ABufferOffset, ABufferSize: integer; AFreeBuffer: boolean);
    destructor Destroy; override;
  end;

  TStreamOutput = class(TBufferOutput)
  protected
    FStream: TStream;
    FFreeStream: boolean;
    FStreamSize: int64;

    function FillBuffer: TWriteBlockStatus; override;
  public
    constructor Create(ASocket: TLHTTPSocket; AStream: TStream; AFreeStream: boolean);
    destructor Destroy; override;
  end;

  TMemoryStreamOutput = class(TOutputItem)
  protected
    FFreeStream: boolean;
    FStream: TMemoryStream;

    function WriteBlock: TWriteBlockStatus; override;
  public
    constructor Create(ASocket: TLHTTPSocket; AStream: TMemoryStream; AFreeStream: boolean);
    destructor Destroy; override;
  end;

  TChunkState = (csInitial, csData, csDataEnd, csTrailer, csFinished);
  TLHTTPParameterArray = array[TLHTTPParameter] of pchar;

  TParseBufferMethod = function: boolean of object;
  TLInputEvent = function(ASocket: TLHTTPClientSocket; ABuffer: pchar; ASize: integer): integer of object;
  TLCanWriteEvent = procedure(ASocket: TLHTTPClientSocket; var OutputEof: TWriteBlockStatus) of object;
  TLHTTPClientEvent = procedure(ASocket: TLHTTPClientSocket) of object;

  TLHTTPConnection = class(TLTcp)
  protected
    procedure CanSendEvent(aSocket: TLHandle); override;
    procedure LogAccess(const AMessage: string); virtual;
    procedure ReceiveEvent(aSocket: TLHandle); override;
  public
    destructor Destroy; override;
  end;

  TLHTTPSocket = class(TLSSLSocket)
  protected
    FBuffer: pchar;
    FBufferPos: pchar;
    FBufferEnd: pchar;
    FBufferSize: integer;
    FRequestBuffer: pchar;
    FRequestPos: pchar;
    FRequestInputDone: boolean;
    FRequestHeaderDone: boolean;
    FOutputDone: boolean;
    FInputRemaining: int64;
    FHeaderSize: integer; // arti-studio: of a header in the big buffer, else 0
    FInputStatus: TLHTTPStatus; // arti-studio: what ProcessEncoding says to a wrong request
    FChunkState: TChunkState;
    FCurrentInput: TOutputItem;
    FCurrentOutput: TOutputItem;
    FLastOutput: TOutputItem;
    FKeepAlive: boolean;
    FLengthUnknown: boolean; // arti-studio: the header says no length
    FReceiving: boolean;
    FInputEnded: boolean; // arti-studio: the other side has closed the connection, without an error
    FInputLost: boolean;  // arti-studio: the item that has paused the input is gone
    FParseBuffer: TParseBufferMethod;
    FParameters: TLHTTPParameterArray;
    FDelayFreeItems: TOutputItem;
    FEventDepth: integer; // arti-studio: one event may come amid another one

    function  CalcAvailableBufferSpace: integer;
    procedure ContinueInput;
    procedure DelayFree(AOutputItem: TOutputItem);
    function  DoGet(out aData; const aSize: integer): integer; override;
    procedure DoneInput; virtual;
    procedure DropItems;
    procedure EnterEvent;
    procedure EventDone;
    procedure FreeDelayFreeItems;
    function  HandleInput(ABuffer: pchar; ASize: integer): integer; virtual;
    procedure LogAccess(const AMessage: string); virtual;
    procedure LogMessage; virtual;
    procedure FlushRequest; virtual;
    procedure InputClosed; virtual;
    procedure InputError; virtual;
    function  NextInput: boolean; virtual;
    function  NextOutput: boolean; virtual;
    procedure PackRequestBuffer;
    procedure PackInputBuffer;
    function  ParseRequest: boolean;
    function  ParseEntityPlain: boolean;
    function  ParseEntityChunked: boolean;
    procedure ParseLine(pLineEnd: pchar); virtual;
    procedure ParseParameterLine(pLineEnd: pchar);
    procedure PrepareNextRequest;
    function  ProcessEncoding: boolean;
    procedure ProcessHeaders; virtual; abstract;
    procedure RelocateVariable(var AVar: pchar);
    procedure RelocateVariables; virtual;
    procedure ResetDefaults; virtual;
    procedure SetOptions; override;
    function  SetupEncoding(AOutputItem: TBufferOutput; AHeaderOut: PHeaderOutInfo): boolean;
    procedure WriteError(AStatus: TLHTTPStatus); virtual;
  public
    constructor Create; override;
    destructor Destroy; override;

    procedure AddToOutput(AOutputItem: TOutputItem);
    procedure Disconnect(const Forced: Boolean = True); override;
    procedure PrependOutput(ANewItem, AItem: TOutputItem);
    procedure RemoveOutput(AOutputItem: TOutputItem);
    procedure HandleReceive;
    function  ParseBuffer: boolean;
    procedure WriteBlock;

    property Parameters: TLHTTPParameterArray read FParameters;
  end;

  { http server }

  TSetupEncodingState = (seNone, seWaitHeaders, seStartHeaders);

  TLHTTPServerSocket = class(TLHTTPSocket)
  protected
    FLogMessage: TStringBuffer;
    FSetupEncodingState: TSetupEncodingState;

    procedure FlushRequest; override;
    function  HandleURI: TOutputItem; virtual;
    procedure LogAccess(const AMessage: string); override;
    procedure LogMessage; override;
    procedure RelocateVariables; override;
    procedure ResetDefaults; override;
    procedure ParseLine(pLineEnd: pchar); override;
    procedure ParseRequestLine(pLineEnd: pchar);
    function  PrepareResponse(AOutputItem: TOutputItem; ACustomErrorMessage: boolean): boolean;
    procedure ProcessHeaders; override;
    function  ResponseCode: dword;
    procedure WriteError(AStatus: TLHTTPStatus); override;
    procedure WriteHeaders(AHeaderResponse, ADataResponse: TOutputItem);
  public
    FHeaderOut: THeaderOutInfo;
    FRequestInfo: TRequestInfo;
    FResponseInfo: TResponseInfo;

    constructor Create; override;
    destructor Destroy; override;

    function  SetupEncoding(AOutputItem: TBufferOutput): boolean;
    procedure StartMemoryResponse(AOutputItem: TMemoryOutput; ACustomErrorMessage: boolean = false);
    procedure StartResponse(AOutputItem: TBufferOutput; ACustomErrorMessage: boolean = false);
  end;

  TURIHandler = class(TObject)
  private
    FNext: TURIHandler;
    FMethods: TLHTTPMethods;
  protected
    function HandleURI(ASocket: TLHTTPServerSocket): TOutputItem; virtual; abstract;
    procedure RegisterWithEventer(AEventer: TLEventer); virtual;
    // arti-studio: whether this file in the folder ARoot is one that an address of this handler
    // stands for
    function TakesFile(const ARoot, AFileName: string): boolean; virtual;
  public
    constructor Create;

    property Methods: TLHTTPMethods read FMethods write FMethods;
  end;

  TLAccessEvent = procedure(AMessage: string) of object;

  TLHTTPServer = class(TLHTTPConnection)
  protected
    FHandlerList: TURIHandler;
    FLogMessageTZString: string;
    FServerSoftware: string;
    FOnAccess: TLAccessEvent;

    function HandleURI(ASocket: TLHTTPServerSocket): TOutputItem;
  protected
    procedure LogAccess(const AMessage: string); override;
    procedure RegisterWithEventer; override;
  public
    constructor Create(AOwner: TComponent); override;

    procedure RegisterHandler(AHandler: TURIHandler);
    // arti-studio: for a handler that gives out files: another one that is asked before it takes the
    // usual address of this file, and may not want it to be seen
    function FileIsTaken(AHandler: TURIHandler; ASocket: TLHTTPServerSocket;
      const ARoot, AFileName: string): boolean;

    property ServerSoftware: string read FServerSoftware write FServerSoftware;
    property OnAccess: TLAccessEvent read FOnAccess write FOnAccess;
  end;

  { http client }

  TLHTTPClientSocket = class(TLHTTPSocket)
  protected
    FRequest: PClientRequest;
    FResponse: PClientResponse;
    FHeaderOut: PHeaderOutInfo;
    FError: TLHTTPClientError;
    FStatusDone: boolean; // arti-studio: the status line of this response is read
    FMethods: array of TLHTTPMethod; // arti-studio: of the requests that wait for their response
    FUntilClose: boolean; // arti-studio: the end of the connection is the end of this response
    FCloseAfter: boolean; // arti-studio: the server answers nothing more after this response
    FClosed: boolean; // arti-studio: after it we have closed the connection ourselves

    function  GetResponseReason: string;
    function  GetResponseStatus: TLHTTPStatus;
    function  GetResponseStatusCode: dword;
    procedure Cancel(AError: TLHTTPClientError);
    procedure DoneInput; override;
    function  HandleInput(ABuffer: pchar; ASize: integer): integer; override;
    procedure InputClosed; override;
    procedure InputError; override;
    function  NextInput: boolean; override;
    function  NextOutput: boolean; override;
    procedure ParseLine(pLineEnd: pchar); override;
    procedure ParseStatusLine(pLineEnd: pchar);
    procedure ProcessHeaders; override;
    procedure ResetDefaults; override;
    procedure WriteError(AStatus: TLHTTPStatus); override;
  public
    constructor Create; override;

    procedure SendRequest;

    property Error: TLHTTPClientError read FError write FError;
    property Response: PClientResponse read FResponse;
    property ResponseReason: string read GetResponseReason;
    property ResponseStatus: TLHTTPStatus read GetResponseStatus;
    property ResponseStatusCode: dword read GetResponseStatusCode;
  end;

  TLHTTPClientState = (hcsIdle, hcsWaiting, hcsReceiving);

  { TLHTTPClient }

  TLHTTPClient = class(TLHTTPConnection)
  protected
    FRequest: TClientRequest;
    FResponse: TClientResponse;
    FHeaderOut: THeaderOutInfo;
    FState: TLHTTPClientState;
    FPendingResponses: integer;
    FOutputEof: boolean;
    FOnCanWrite: TLCanWriteEvent;
    FOnDoneInput: TLHTTPClientEvent;
    FOnInput: TLInputEvent;
    FOnProcessHeaders: TLHTTPClientEvent;

    procedure ConnectEvent(aSocket: TLHandle); override;
    procedure DisconnectEvent(aSocket: TLHandle); override;
    procedure DoDoneInput(ASocket: TLHTTPClientSocket);
    function  DoHandleInput(ASocket: TLHTTPClientSocket; ABuffer: pchar; ASize: integer): integer;
    procedure DoProcessHeaders(ASocket: TLHTTPClientSocket);
    function  DoWriteBlock(ASocket: TLHTTPClientSocket): TWriteBlockStatus;
    function  InitSocket(aSocket: TLSocket): TLSocket; override;
    procedure InternalSendRequest;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure AddExtraHeader(const AHeader: string);
    procedure AddCookie(const AName, AValue: string; const APath: string = '';
      const ADomain: string = ''; const AVersion: string = '0');
    procedure ClearExtraHeaders;
    procedure Disconnect(const Forced: Boolean = True); override;
    procedure ResetRange;
    procedure SendRequest;

    property ContentLength: int64 read FHeaderOut.ContentLength write FHeaderOut.ContentLength;
    property Method: TLHTTPMethod read FRequest.Method write FRequest.Method;
    property PendingResponses: integer read FPendingResponses;
    property RangeStart: qword read FRequest.RangeStart write FRequest.RangeStart;
    property RangeEnd: qword read FRequest.RangeEnd write FRequest.RangeEnd;
    property Request: TClientRequest read FRequest;
    property State: TLHTTPClientState read FState;
    property URI: string read FRequest.URI write FRequest.URI;
    property Response: TClientResponse read FResponse;
    property OnCanWrite: TLCanWriteEvent read FOnCanWrite write FOnCanWrite;
    property OnDoneInput: TLHTTPClientEvent read FOnDoneInput write FOnDoneInput;
    property OnInput: TLInputEvent read FOnInput write FOnInput;
    property OnProcessHeaders: TLHTTPClientEvent read FOnProcessHeaders write FOnProcessHeaders;
  end;

  function CodeToHTTPStatus(ACode: dword): TLHTTPStatus;

implementation

uses
  lCommon;

const
  RequestBufferSize = 4*1024;
  DataBufferSize = 32*1024;

  BufferEmptyToWriteStatus: array[boolean] of TWriteBlockStatus =
    (wsPendingData, wsDone);
  EofToWriteStatus: array[boolean] of TWriteBlockStatus =
    (wsWaitingData, wsDone);

{ helper functions }

function TrySingleDigit(ADigit: char; out OutDigit: byte): boolean;
begin
  Result := (ord(ADigit) >= ord('0')) and (ord(ADigit) <= ord('9'));
  if not Result then exit;
  OutDigit := ord(ADigit) - ord('0');
end;

function HTTPVersionCheck(AStr, AStrEnd: pchar; out AVersion: dword): boolean;
var
  lMajorVersion, lMinorVersion: byte;
begin
  Result := ((AStrEnd-AStr) = 8)
    and CompareMem(AStr, pchar('HTTP/'), 5)
    and TrySingleDigit(AStr[5], lMajorVersion)
    and (AStr[6] = '.')
    and TrySingleDigit(AStr[7], lMinorVersion);
  AVersion := lMajorVersion * 10 + lMinorVersion;
end;

function CodeToHTTPStatus(ACode: dword): TLHTTPStatus;
begin
  for Result := Low(TLHTTPStatus) to High(TLHTTPStatus) do
    if HTTPStatusCodes[Result] = ACode then exit;
  // arti-studio: the others are treated as the general one of their class
  case ACode div 100 of
    1: Result := hsUnknown;
    2: Result := hsOK;
    3: if ACode = 308 then
         Result := hsMovedPermanently
       else
         Result := hsFound;
    4: Result := hsBadRequest;
  else
    Result := hsInternalError;
  end;
end;

const
   HexDigits: array[0..15] of char = '0123456789ABCDEF';

function HexReverse(AValue: dword; ABuffer: pchar): integer;
begin
  Result := 0;
  repeat
    ABuffer^ := HexDigits[AValue and $F];
    AValue := AValue shr 4;
    Dec(ABuffer);
    Inc(Result);
  until AValue = 0;
end;

// arti-studio: false when there is no number, when it is too big, or when something else than an
// extension of the chunk follows
function ParseChunkSize(ABuffer: pchar; out AValue: int64): boolean;
var
  lDigit: integer;
  lStart: pchar;
begin
  AValue := 0;
  lStart := ABuffer;
  repeat
    case ABuffer^ of
      '0'..'9': lDigit := ord(ABuffer^) - ord('0');
      'A'..'F': lDigit := ord(ABuffer^) - ord('A') + 10;
      'a'..'f': lDigit := ord(ABuffer^) - ord('a') + 10;
    else
      break;
    end;
    if AValue > high(AValue) shr 4 then
      exit(false);
    AValue := (AValue shl 4) + lDigit;
    Inc(ABuffer);
  until false;
  Result := (ABuffer > lStart) and (ABuffer^ in [#0, ' ', #9, ';']);
end;

// arti-studio: Val takes '$10' and '+5' as well, which another server in front reads differently
function ParseLength(ABuffer: pchar; out AValue: int64): boolean;
begin
  AValue := 0;
  Result := ABuffer^ <> #0;
  while ABuffer^ <> #0 do
  begin
    if not (ABuffer^ in ['0'..'9'])
      or (AValue > (high(AValue) - (ord(ABuffer^) - ord('0'))) div 10) then
      exit(false);
    AValue := AValue * 10 + (ord(ABuffer^) - ord('0'));
    Inc(ABuffer);
  end;
end;

function EscapeCookie(const AInput: string): string;
begin
  Result := StringReplace(AInput, ';', '%3B', [rfReplaceAll]);
end;

{ TURIHandler }

constructor TURIHandler.Create;
begin
  FMethods := [hmHead, hmGet, hmPost, hmDelete, hmPut, hmPatch, hmOptions];
end;

procedure TURIHandler.RegisterWithEventer(AEventer: TLEventer);
begin
end;

function TURIHandler.TakesFile(const ARoot, AFileName: string): boolean;
begin
  Result := false;
end;

{ TOutputItem }

constructor TOutputItem.Create(ASocket: TLHTTPSocket);
begin
  FSocket := ASocket;
  inherited Create;
end;

destructor TOutputItem.Destroy;
begin
  // arti-studio: FreeAndNil destroyed this object a second time
  if FSocket.FCurrentInput = Self then
  begin
    FSocket.FCurrentInput := nil;
    FSocket.FInputLost := FInputPaused;
  end;

  // arti-studio: an item outside of the list emptied the whole list
  if FPrevDelayFree = nil then begin
    if FSocket.FDelayFreeItems = Self then
      FSocket.FDelayFreeItems := FNextDelayFree;
  end else
    FPrevDelayFree.FNextDelayFree := FNextDelayFree;
  if FNextDelayFree <> nil then
    FNextDelayFree.FPrevDelayFree := FPrevDelayFree;

  inherited;
end;

procedure TOutputItem.DoneInput;
begin
end;

function TOutputItem.HandleInput(ABuffer: pchar; ASize: integer): integer;
begin
  { discard input }
  Result := ASize;
end;

// arti-studio: for the events of something else than the connection, like a process. This item may
// be freed afterwards.
procedure TOutputItem.ContinueInput;
var
  lSocket: TLHTTPSocket;
begin
  lSocket := FSocket;
  FInputPaused := false;
  lSocket.EnterEvent;
  try
    lSocket.ContinueInput;
  finally
    lSocket.EventDone;
  end;
end;

// arti-studio: these two are around such an event, as they are around the ones of the connection.
// This item may be freed by the second one.
procedure TOutputItem.EnterEvent;
begin
  FSocket.EnterEvent;
end;

procedure TOutputItem.EventDone;
begin
  FSocket.EventDone;
end;

procedure TOutputItem.LogError(const AMessage: string);
begin
  FSocket.LogError(AMessage, 0);
end;

function TOutputItem.WriteBlock: TWriteBlockStatus;
var
  lWritten: integer;
begin
  if FOutputPending then
  begin
    if FBufferSize > FBufferPos then
    begin
      lWritten := FSocket.Send(FBuffer[FBufferPos], FBufferSize-FBufferPos);
      Inc(FBufferPos, lWritten);
    end;
    FOutputPending := FBufferPos < FBufferSize;
    Result := BufferEmptyToWriteStatus[not FOutputPending];
  end else
    Result := EofToWriteStatus[FEof];
end;

const
  ReserveChunkBytes = 12;

constructor TBufferOutput.Create(ASocket: TLHTTPSocket);
begin
  inherited;
  GetMem(FBuffer, DataBufferSize);
  FWriteBlock := @WritePlain;
  FPrepareBuffer := @PrepareBuffer;
  FFinishBuffer := @FinishBuffer;
  FBufferMemSize := DataBufferSize;
  // arti-studio: was 0 until SetupEncoding, so nothing was read from a CGI script
  PrepareBuffer;
end;

destructor TBufferOutput.Destroy;
begin
  inherited;
  FreeMem(FBuffer);
end;

procedure TBufferOutput.Add(ABuf: pointer; ASize: integer);
var
  copySize: integer;
begin
  // arti-studio: what waits to be sent was overwritten
  if FOutputPending then
  begin
    FSocket.PrependOutput(TMemoryOutput.Create(FSocket, FBuffer, FBufferPos, FBufferSize, true), Self);
    FOutputPending := false;
    NewBuffer(ASize);
  end;
  repeat
    copySize := FBufferSize-FBufferPos;
    if copySize > ASize then
      copySize := ASize;
    Move(ABuf^, FBuffer[FBufferPos], copySize);
    Inc(FBufferPos, copySize);
    Inc(ABuf, copySize); // arti-studio: the start was sent again and again
    Dec(ASize, copySize);
    if ASize = 0 then
      break;
    PrependBufferOutput(ASize);
  until false;
end;

procedure TBufferOutput.Add(const AStr: string);
begin
  Add(PChar(AStr), Length(AStr));
end;

// arti-studio: how many of these bytes belong to the length that was announced
function TBufferOutput.TakeLength(ASize: int64): int64;
begin
  Result := ASize;
  if not FLimited then exit;
  if Result > FRemaining then
    Result := FRemaining;
  Dec(FRemaining, Result);
end;

procedure TBufferOutput.PrependText(const AText: string);
var
  lBuffer: pchar;
begin
  lBuffer := GetMem(Length(AText));
  Move(AText[1], lBuffer^, Length(AText));
  FSocket.PrependOutput(TMemoryOutput.Create(FSocket, lBuffer, 0, Length(AText), true), Self);
end;

procedure TBufferOutput.PrependStreamOutput(AStream: TStream; AFree: boolean);
var
  lSize: int64;
  lOutput: TStreamOutput;
begin
  lSize := AStream.Size-AStream.Position;
  if lSize <= 0 then
  begin
    if AFree then
      AStream.Free;
    exit;
  end;
  // arti-studio: the stream was sent between the chunks without being one
  if FChunked then
    PrependText(IntToHex(lSize, 1)+#13#10);
  if TakeLength(lSize) < lSize then
    FSocket.FKeepAlive := false;
  if AStream is TMemoryStream then
    FSocket.PrependOutput(TMemoryStreamOutput.Create(FSocket, TMemoryStream(AStream), AFree), Self)
  else begin
    lOutput := TStreamOutput.Create(FSocket, AStream, AFree);
    lOutput.FLimited := true;
    lOutput.FRemaining := lSize;
    FSocket.PrependOutput(lOutput, Self);
  end;
  if FChunked then
    PrependText(#13#10);
end;

procedure TBufferOutput.Add(AStream: TStream; AQueue: boolean = false;
  AFree: boolean = true);
var
  size: int64;
  copySize: integer;
begin
  size := AStream.Size - AStream.Position;
  // arti-studio: went on to copy and to queue the same stream again and again
  if AQueue and (size > FBufferSize-FBufferPos) then
  begin
    PrependBufferOutput(0);
    PrependStreamOutput(AStream, AFree);
    exit;
  end;
  while size > 0 do
  begin
    copySize := FBufferSize-FBufferPos;
    if copySize = 0 then
    begin
      PrependBufferOutput(0);
      continue;
    end;
    if copySize > size then
      copySize := size;
    copySize := AStream.Read(FBuffer[FBufferPos], copySize);
    if copySize <= 0 then
      break;
    Inc(FBufferPos, copySize);
    Dec(size, copySize);
  end;
  if AQueue and AFree then
    AStream.Free;
end;

procedure TBufferOutput.PrepareChunk;
begin
  { 12 bytes for starting space, 7 bytes to end: <CR><LF>0<CR><LF><CR><LF> }
  FBufferPos := ReserveChunkBytes;
  FBufferOffset := FBufferPos;
  FBufferSize := FBufferMemSize-7;
end;

procedure TBufferOutput.FinishChunk;
var
  lOffset: integer;
begin
  lOffset := HexReverse(FBufferPos-FBufferOffset, FBuffer+FBufferOffset-3);
  FBuffer[FBufferOffset-2] := #13;
  FBuffer[FBufferOffset-1] := #10;
  FBuffer[FBufferPos] := #13;
  FBuffer[FBufferPos+1] := #10;
  FBufferSize := FBufferPos+2;
  FBufferPos := FBufferOffset-lOffset-2;
end;

procedure TBufferOutput.PrepareBuffer;
  { also for "plain" encoding }
begin
  FBufferPos := 0;
  FBufferOffset := 0;
  FBufferSize := FBufferMemSize;
end;

procedure TBufferOutput.FinishBuffer;
begin
  FBufferSize := FBufferPos;
  FBufferPos := FBufferOffset;
end;

procedure TBufferOutput.NewBuffer(MinBufferSize: integer);
begin
  FBufferMemSize := MinBufferSize;
  if FBufferMemSize < DataBufferSize then
    FBufferMemSize := DataBufferSize;
  FBuffer := GetMem(FBufferMemSize);
  FPrepareBuffer();
end;

procedure TBufferOutput.PrependBufferOutput(MinBufferSize: integer);
begin
  FBufferPos := FBufferOffset + TakeLength(FBufferPos-FBufferOffset);
  // arti-studio: a chunk without anything in it would end the answer
  if FBufferPos > FBufferOffset then
  begin
    // arti-studio: FinishChunk changes the position and the size, and the item got the wrong ones
    FFinishBuffer();
    FSocket.PrependOutput(TMemoryOutput.Create(FSocket, FBuffer, FBufferPos,
      FBufferSize, true), Self);
  end else
    FreeMem(FBuffer);
  NewBuffer(MinBufferSize);
end;

function TBufferOutput.WriteChunk: TWriteBlockStatus;
begin
  if not FOutputPending and not FEof then
  begin
    Result := FillBuffer;
    FEof := Result = wsDone;
    FOutputPending := FBufferPos > FBufferOffset;
    if FOutputPending then
      FinishChunk;
    if FEof then
    begin
      if not FOutputPending then
      begin
        { FBufferPos/Size still in "fill mode" }
        FBufferSize := 0;
        FBufferPos := 0;
        FOutputPending := true;
      end;
      FBuffer[FBufferSize] := '0';
      FBuffer[FBufferSize+1] := #13;
      FBuffer[FBufferSize+2] := #10;
      { no trailer }
      FBuffer[FBufferSize+3] := #13;
      FBuffer[FBufferSize+4] := #10;
      inc(FBufferSize, 5);
    end;
    // arti-studio: what Add has put before this item goes first
    if FSocket.FCurrentOutput <> Self then
      exit(wsPendingData);
  end else
    Result := EofToWriteStatus[FEof];
  if FOutputPending then
  begin
    Result := inherited WriteBlock;
    if (Result = wsDone) and not FEof then
    begin
      Result := wsPendingData;
      PrepareChunk;
    end;
  end;
end;

function TBufferOutput.WritePlain: TWriteBlockStatus;
begin
  if not FOutputPending and not FEof then
  begin
    Result := FillBuffer;
    // arti-studio: no more than the announced length, or the client takes the rest for the next
    // answer
    FBufferSize := FBufferOffset + TakeLength(FBufferPos-FBufferOffset);
    FBufferPos := FBufferOffset;
    FOutputPending := FBufferSize > FBufferPos;
    FEof := (Result = wsDone) or (FLimited and (FRemaining = 0));
    if FSocket.FCurrentOutput <> Self then
      exit(wsPendingData);
    // arti-studio: asked for more without an end when there was nothing yet
    if (Result = wsWaitingData) and not FOutputPending and not FEof then
    begin
      PrepareBuffer;
      exit;
    end;
  end;
  Result := inherited WriteBlock;
  if Result <> wsPendingData then
  begin
    PrepareBuffer;
    if not FEof then
      Result := wsPendingData
    else if FLimited and (FRemaining > 0) then
      FSocket.FKeepAlive := false;
  end;
end;

function TBufferOutput.WriteBlock: TWriteBlockStatus;
begin
  Result := FWriteBlock();
end;

procedure TBufferOutput.SelectChunked;
begin
  FChunked := true;
  FPrepareBuffer := @PrepareChunk;
  FWriteBlock := @WriteChunk;
  FFinishBuffer := @FinishChunk;
  PrepareChunk;
end;

procedure TBufferOutput.SelectPlain;
begin
  FChunked := false;
  FPrepareBuffer := @PrepareBuffer;
  FWriteBlock := @WritePlain;
  FFinishBuffer := @FinishBuffer;
  PrepareBuffer;
end;

{ TMemoryOutput }

constructor TMemoryOutput.Create(ASocket: TLHTTPSocket; ABuffer: pointer;
  ABufferOffset, ABufferSize: integer; AFreeBuffer: boolean);
begin
  inherited Create(ASocket);

  FBuffer := ABuffer;
  FBufferPos := ABufferOffset;
  FBufferSize := ABufferSize;
  FFreeBuffer := AFreeBuffer;
  FOutputPending := true;
end;

destructor TMemoryOutput.Destroy;
begin
  inherited;
  if FFreeBuffer then
    FreeMem(FBuffer);
end;

{ TStreamOutput }

constructor TStreamOutput.Create(ASocket: TLHTTPSocket; AStream: TStream; AFreeStream: boolean);
begin
  inherited Create(ASocket);
  FStream := AStream;
  FFreeStream := AFreeStream;
  FStreamSize := AStream.Size;
end;

destructor TStreamOutput.Destroy;
begin
  if FFreeStream then
    FStream.Free;
  inherited;
end;

function TStreamOutput.FillBuffer: TWriteBlockStatus;
var
  lRead: integer;
begin
  lRead := FStream.Read(FBuffer[FBufferPos], FBufferSize-FBufferPos);
  Inc(FBufferPos, lRead);
  // arti-studio: a stream that has become shorter never ended
  Result := BufferEmptyToWriteStatus[(lRead <= 0) or (FStream.Position >= FStreamSize)];
end;

{ TMemoryStreamOutput }

constructor TMemoryStreamOutput.Create(ASocket: TLHTTPSocket; AStream: TMemoryStream;
  AFreeStream: boolean);
begin
  inherited Create(ASocket);
  FStream := AStream;
  FFreeStream := AFreeStream;
  FOutputPending := true;
end;

destructor TMemoryStreamOutput.Destroy;
begin
  if FFreeStream then
    FStream.Free;
  inherited;
end;

function TMemoryStreamOutput.WriteBlock: TWriteBlockStatus;
var
  lSize: int64;
begin
  lSize := FStream.Size-FStream.Position;
  if lSize > high(integer) then
    lSize := high(integer);
  if lSize > 0 then
    FStream.Position := FStream.Position
      + FSocket.Send(PByte(FStream.Memory)[FStream.Position], lSize);
  FOutputPending := FStream.Position < FStream.Size;
  FEof := not FOutputPending;
  // arti-studio: waited for an event after a part was sent, which only comes when nothing fits in
  Result := BufferEmptyToWriteStatus[FEof];
end;

{ TLHTTPSocket }

constructor TLHTTPSocket.Create;
begin
  inherited;

  FBuffer := GetMem(RequestBufferSize);
  FBufferSize := RequestBufferSize;
  FBufferPos := FBuffer;
  FBufferEnd := FBufferPos;
  FBuffer[0] := #0;
  FKeepAlive := true;
end;

destructor TLHTTPSocket.Destroy;
begin
  inherited;
  FreeDelayFreeItems; // arti-studio: after Disconnect, which adds to them
  FreeMem(FBuffer);
  FreeMem(FRequestBuffer); // arti-studio: was lost when the socket closed amid a big request
end;

procedure TLHTTPSocket.Disconnect(const Forced: Boolean = True);
begin
  inherited Disconnect(Forced);
  DropItems;
  // arti-studio: nobody would notice that the other side has closed the connection
  if FConnectionStatus = scDisconnecting then
    IgnoreRead := false;
end;

// arti-studio: an item that finds out while it sends was freed under its feet
procedure TLHTTPSocket.DropItems;
begin
  while FCurrentOutput <> nil do
  begin
    DelayFree(FCurrentOutput);
    FCurrentOutput := FCurrentOutput.FNext;
  end;
  FLastOutput := nil;
  DelayFree(FCurrentInput);
  FCurrentInput := nil;
end;

procedure TLHTTPSocket.FreeDelayFreeItems;
var
  lItem: TOutputItem;
begin
  while FDelayFreeItems <> nil do
  begin
    // arti-studio: out of the list first, as others may come into it while this one is freed
    lItem := FDelayFreeItems;
    FDelayFreeItems := lItem.FNextDelayFree;
    if FDelayFreeItems <> nil then
      FDelayFreeItems.FPrevDelayFree := nil;
    lItem.FNextDelayFree := nil;
    lItem.Free;
  end;
end;

procedure TLHTTPSocket.EnterEvent;
begin
  Inc(FEventDepth);
end;

// arti-studio: frees the items that are done, when none of them is at work anymore
procedure TLHTTPSocket.EventDone;
begin
  if FEventDepth > 1 then
  begin
    Dec(FEventDepth);
    exit;
  end;
  try
    // arti-studio: lost while something was sent. A program behind an item need not go on. After
    // Disconnect(False) its answer may have put the item, which is freed below, into the output again.
    if FConnectionStatus <> scConnected then
      DropItems;
    FreeDelayFreeItems;
    if FInputLost then
    begin
      // arti-studio: throws the rest of the input away, which the next request comes after
      FInputLost := false;
      ContinueInput;
      FreeDelayFreeItems;
    end;
  finally
    FEventDepth := 0;
  end;
end;

procedure TLHTTPSocket.DelayFree(AOutputItem: TOutputItem);
begin
  if AOutputItem = nil then exit;
  { check whether already in delayed free list }
  if AOutputItem = FDelayFreeItems then exit;
  if AOutputItem.FPrevDelayFree <> nil then exit;
  if FDelayFreeItems <> nil then
    FDelayFreeItems.FPrevDelayFree := AOutputItem;
  AOutputItem.FNextDelayFree := FDelayFreeItems;
  FDelayFreeItems := AOutputItem;
end;

procedure TLHTTPSocket.LogMessage;
begin
end;

procedure TLHTTPSocket.LogAccess(const AMessage: string);
begin
end;

procedure TLHTTPSocket.WriteError(AStatus: TLHTTPStatus);
begin
end;

procedure TLHTTPSocket.AddToOutput(AOutputItem: TOutputItem);
begin
  AOutputItem.FPrev := FLastOutput;
  if FLastOutput <> nil then
  begin
    FLastOutput.FNext := AOutputItem;
  end else begin
    FCurrentOutput := AOutputItem;
  end;
  FLastOutput := AOutputItem;
end;

procedure TLHTTPSocket.PrependOutput(ANewItem, AItem: TOutputItem);
begin
  ANewItem.FPrev := AItem.FPrev;
  ANewItem.FNext := AItem;
  // arti-studio: the item before did not know of the new one
  if ANewItem.FPrev <> nil then
    ANewItem.FPrev.FNext := ANewItem;
  AItem.FPrev := ANewItem;
  if FCurrentOutput = AItem then
    FCurrentOutput := ANewItem;
end;

procedure TLHTTPSocket.RemoveOutput(AOutputItem: TOutputItem);
begin
  if AOutputItem.FPrev <> nil then
    AOutputItem.FPrev.FNext := AOutputItem.FNext;
  if AOutputItem.FNext <> nil then
    AOutputItem.FNext.FPrev := AOutputItem.FPrev;
  if FLastOutput = AOutputItem then
    FLastOutput := AOutputItem.FPrev;
  if FCurrentOutput = AOutputItem then
    FCurrentOutput := AOutputItem.FNext;
  AOutputItem.FPrev := nil;
  AOutputItem.FNext := nil;
end;

procedure TLHTTPSocket.ResetDefaults;
begin
  FParseBuffer := @ParseRequest;
  FInputStatus := hsOK;
  FHeaderSize := 0;
  FLengthUnknown := false;
end;

procedure TLHTTPSocket.FlushRequest;
begin
  FillDWord(FParameters, sizeof(FParameters) div 4, 0);
  ResetDefaults;
end;

function TLHTTPSocket.CalcAvailableBufferSpace: integer;
begin
  Result := FBufferSize-(FBufferEnd-FBuffer)-1;
end;

procedure TLHTTPSocket.ContinueInput;
begin
  if FConnectionStatus <> scConnected then exit;
  if ParseBuffer and (IgnoreRead or (ssSSLActive in FSocketState)) then
    HandleReceive;
  if FIgnoreWrite then
    WriteBlock;
end;

// arti-studio: in the two parts of a response the second one waited until the other side had
// confirmed the first one, which it does 40 ms later
procedure TLHTTPSocket.SetOptions;
begin
  inherited;
  {$if declared(ssNoDelay)}
  if FConnectionStatus = scNone then
    lCommon.SetNoDelay(FHandle, true);
  {$endif}
end;

function TLHTTPSocket.DoGet(out aData; const aSize: integer): integer;
begin
  Result := inherited DoGet(aData, aSize);
  // arti-studio: after Disconnect(False) this is what the program has waited for
  if (Result = 0) and (FConnectionStatus = scConnected) then
    FInputEnded := true;
end;

procedure TLHTTPSocket.InputClosed;
begin
end;

procedure TLHTTPSocket.HandleReceive;
const
  MaxRounds = 8; // arti-studio: then the other connections get their turn
var
  lRead, lSpace, lRounds: integer;
begin
  // arti-studio: WriteBlock comes back to here
  if FReceiving then exit;
  // arti-studio: nobody wants it after Disconnect(False). TLTcp.ReceiveAction drops what comes.
  if FConnectionStatus = scDisconnecting then exit;
  if FRequestInputDone then
  begin
    // arti-studio: nobody noticed that the visitor had gone while a program said nothing. What he
    // has sent for the next request stays in the buffer.
    lSpace := CalcAvailableBufferSpace;
    if (lSpace > 0) and (FCurrentInput <> nil) and FCurrentInput.FOfProgram then
    begin
      Inc(FBufferEnd, Get(FBufferEnd^, lSpace));
      FBufferEnd^ := #0;
    end else
      IgnoreRead := true;
    exit;
  end;

  FReceiving := true;
  try
    lRounds := 0;
    repeat
      lRead := 0;
      lSpace := CalcAvailableBufferSpace;
      { if buffer has filled up, keep ignoring and continue parsing requests }
      if lSpace > 0 then
      begin
        IgnoreRead := false;
        lRead := Get(FBufferEnd^, lSpace);
        if lRead = 0 then
        begin
          if FInputEnded then
            InputClosed;
          exit;
        end;
        Inc(FBufferEnd, lRead);
        FBufferEnd^ := #0;
      end;
      ParseBuffer;

      if FIgnoreWrite then
        WriteBlock;
      if (FConnectionStatus <> scConnected) or FRequestInputDone then exit;
      if CalcAvailableBufferSpace = 0 then
      begin
        // arti-studio: the event came again and again while nobody took the input
        if (FCurrentInput <> nil) and FCurrentInput.FInputPaused then
          IgnoreRead := true;
        exit;
      end;
      Inc(lRounds);
      // arti-studio: no event tells of what OpenSSL has decrypted already. It is one record at
      // most, and nothing is left of it when the space was not filled.
      if (lRead < lSpace) and not (ssSSLActive in FSocketState) then exit;
    until (lRounds >= MaxRounds) and ((lRead < lSpace) or not (ssSSLActive in FSocketState));
  finally
    FReceiving := false;
  end;
end;

procedure TLHTTPSocket.RelocateVariable(var AVar: pchar);
begin
  if AVar = nil then exit;
  AVar := FBuffer + (AVar - FRequestPos);
end;

procedure TLHTTPSocket.RelocateVariables;
var
  I: TLHTTPParameter;
begin
  for I := Low(TLHTTPParameter) to High(TLHTTPParameter) do
    RelocateVariable(FParameters[I]);
end;

procedure TLHTTPSocket.PackRequestBuffer;
var
  lBytesLeft: integer;
  lFreeBuffer: pchar;
begin
  if FRequestPos = nil then
    FRequestPos := FBuffer;
  lBytesLeft := FBufferEnd-FRequestPos;
  { include null-terminator, where FBufferEnd is pointing at }
  // arti-studio: only looked at what comes after FBufferPos. The rest of a request did not fit in.
  if (FRequestBuffer <> nil) and (lBytesLeft+1 <= RequestBufferSize) then
  begin
    { switch back to normal size buffer }
    lFreeBuffer := FBuffer;
    FBuffer := FRequestBuffer;
    FBufferSize := RequestBufferSize;
    FRequestBuffer := nil;
  end else
    lFreeBuffer := nil;
  if FRequestPos <> FBuffer then
  begin
    FBufferEnd := FBuffer+lBytesLeft;
    RelocateVariable(FBufferPos);
    RelocateVariables;
    Move(FRequestPos^, FBuffer^, lBytesLeft+1);
  end;
  FRequestPos := nil;
  if lFreeBuffer <> nil then
    FreeMem(lFreeBuffer);
end;

procedure TLHTTPSocket.PackInputBuffer;
var
  lBytesLeft: integer;
  lBuffer: pchar;
begin
  { use bigger buffer for more speed }
  if FRequestBuffer = nil then
  begin
    FRequestBuffer := FBuffer;
    FBuffer := GetMem(DataBufferSize);
    FBufferSize := DataBufferSize;
  end else
  if FHeaderSize > 0 then
  begin
    // arti-studio: the header is in this buffer, too, when the request came right behind another
    // one. The body overwrote it, and the address of the request became what the body said.
    if FRequestPos = nil then
      FRequestPos := FBuffer;
    if FHeaderSize > RequestBufferSize then
      ReallocMem(FRequestBuffer, FHeaderSize);
    Move(FRequestPos^, FRequestBuffer^, FHeaderSize);
    lBuffer := FBuffer;
    FBuffer := FRequestBuffer;
    RelocateVariables;
    FBuffer := lBuffer;
  end;
  FHeaderSize := 0;
  FRequestPos := nil;
  lBytesLeft := FBufferEnd-FBufferPos;
  Move(FBufferPos^, FBuffer^, lBytesLeft);
  FBufferEnd := FBuffer+lBytesLeft;
  FBufferEnd^ := #0;
  FBufferPos := FBuffer;
end;

function TLHTTPSocket.HandleInput(ABuffer: pchar; ASize: integer): integer;
begin
  { if no output item to feed into, discard }
  if FCurrentInput <> nil then
    Result := FCurrentInput.HandleInput(ABuffer, ASize)
  else
    Result := ASize;
end;

procedure TLHTTPSocket.DoneInput;
begin
  if FCurrentInput <> nil then
    FCurrentInput.DoneInput;
end;

function TLHTTPSocket.ParseEntityPlain: boolean;
var
  lNumBytes: int64;
begin
  // arti-studio: once was not enough when only a part was taken, as no event tells of the rest
  repeat
    lNumBytes := FBufferEnd - FBufferPos;
    if lNumBytes > FInputRemaining then
      lNumBytes := FInputRemaining;
    if lNumBytes = 0 then
      break;
    lNumBytes := HandleInput(FBufferPos, lNumBytes);
    if lNumBytes <= 0 then
      break;
    inc(FBufferPos, lNumBytes);
    dec(FInputRemaining, lNumBytes);
  until false;
  Result := FInputRemaining > 0;
  { prepare for more data, if more data coming }
  // arti-studio: one byte of the buffer is for the #0, so a body that ended with the buffer never
  // ended
  if Result and (FInputRemaining >= FBuffer+FBufferSize-FBufferPos) then
    PackInputBuffer;
end;

// arti-studio: what follows cannot be understood anymore
procedure TLHTTPSocket.InputError;
begin
  Disconnect;
end;

function TLHTTPSocket.ParseEntityChunked: boolean;
var
  lLineEnd, lNextLine: pchar;
begin
  repeat
    if FChunkState = csFinished then
      exit(false);
    if FChunkState = csData then
      if ParseEntityPlain then
        exit(true)
      else
        FChunkState := csDataEnd;

    lLineEnd := StrScan(FBufferPos, #10);
    if lLineEnd = nil then
    begin
      // arti-studio: nothing more was read when the line began at the end of a full buffer
      if CalcAvailableBufferSpace = 0 then
      begin
        PackInputBuffer;
        if CalcAvailableBufferSpace = 0 then
        begin
          FChunkState := csFinished;
          InputError;
          exit(false);
        end;
      end;
      exit(true);
    end;

    lNextLine := lLineEnd+1;
    if (lLineEnd > FBufferPos) and ((lLineEnd-1)^ = #13) then
      dec(lLineEnd);
    case FChunkState of
      csInitial:
      begin
        lLineEnd^ := #0;
        // arti-studio: a negative length moved the buffer back
        if not ParseChunkSize(FBufferPos, FInputRemaining) then
        begin
          FChunkState := csFinished;
          InputError;
          exit(false);
        end;
        if FInputRemaining = 0 then
          FChunkState := csTrailer
        else
          FChunkState := csData;
      end;
      csDataEnd:
      begin
        { skip empty line }
        if lLineEnd <> FBufferPos then
        begin
          FChunkState := csFinished;
          InputError;
          exit(false);
        end;
        FChunkState := csInitial;
      end;
      csTrailer:
      begin
        { trailer is optional, empty line indicates end }
        // arti-studio: its lines replaced the ones of the header, although the request was
        // accepted with those
        if lLineEnd = FBufferPos then
          FChunkState := csFinished;
      end;
    end;
    FBufferPos := lNextLine;
  until false;
end;

function TLHTTPSocket.ParseRequest: boolean;
var
  pNextLine, pLineEnd: pchar;
begin
  if FRequestHeaderDone then exit(not FRequestInputDone);
  repeat
    pLineEnd := StrScan(FBufferPos, #10);
    if pLineEnd = nil then
    begin
      if (FRequestBuffer <> nil) or (FRequestPos <> nil) then
        PackRequestBuffer;
      // arti-studio: nobody noticed when the big buffer was full
      if CalcAvailableBufferSpace = 0 then
        WriteError(hsRequestTooLong);
      exit(true);
    end;

    pNextLine := pLineEnd+1;
    if (pLineEnd > FBufferPos) and ((pLineEnd-1)^ = #13) then
      dec(pLineEnd);
    pLineEnd^ := #0;
    if FRequestBuffer <> nil then
    begin
      FHeaderSize := pNextLine-FBuffer;
      if FRequestPos <> nil then
        FHeaderSize := pNextLine-FRequestPos;
    end;
    ParseLine(pLineEnd);
    FBufferPos := pNextLine;
    if FRequestHeaderDone then
      exit(not FRequestInputDone);
  until false;
end;

procedure TLHTTPSocket.ParseParameterLine(pLineEnd: pchar);
var
  lPos: pchar;
  I: TLHTTPParameter;
  lLen: integer;
begin
  // arti-studio: looked for the space after the colon, which may be missing like the value
  lPos := FBufferPos;
  while not (lPos^ in [#0, ':', ' ', #9]) do
    inc(lPos);
  if (lPos = FBufferPos) or (lPos^ <> ':') then
  begin
    WriteError(hsBadRequest);
    exit;
  end;

  { null-terminate at colon }
  lPos^ := #0;
  StrUpper(FBufferPos);
  lLen := lPos-FBufferPos;
  for I := Low(TLHTTPParameter) to High(TLHTTPParameter) do
    if (Length(HTTPParameterStrings[I]) = lLen)
    and CompareMem(FBufferPos, PChar(HTTPParameterStrings[I]), lLen) then
    begin
      repeat
        inc(lPos);
      until not (lPos^ in [' ', #9]);
      while (pLineEnd > lPos) and ((pLineEnd-1)^ in [' ', #9]) do
        dec(pLineEnd);
      pLineEnd^ := #0;
      // arti-studio: who decides for one of two different lengths reads another request in it than
      // a server in front
      if (I in [hpContentLength, hpTransferEncoding]) and (FParameters[I] <> nil)
        and (StrComp(FParameters[I], lPos) <> 0) then
        FInputStatus := hsBadRequest;
      FParameters[I] := lPos;
      break;
    end;
end;

procedure TLHTTPSocket.ParseLine(pLineEnd: pchar);
begin
  if FBufferPos[0] = #0 then
  begin
    FRequestHeaderDone := true;
    ProcessHeaders;
  end else
    ParseParameterLine(pLineEnd);
end;

function TLHTTPSocket.ParseBuffer: boolean;
var
  lParseFunc: TParseBufferMethod;
begin
  repeat
    lParseFunc := FParseBuffer;
    Result := FParseBuffer();
    if not Result and not FRequestInputDone then
    begin
      FRequestInputDone := true;
      DoneInput;
      if NextInput then
      begin
        Result := true;
        lParseFunc := nil;
      end;
    end;
    { if parse func changed mid-run, then we should continue calling the new
      one: header + data }
  until (lParseFunc = FParseBuffer) or not Result;
end;

// arti-studio: true when what comes next does not wait for the output
function TLHTTPSocket.NextInput: boolean;
begin
  Result := false;
end;

function TLHTTPSocket.ProcessEncoding: boolean;
begin
  if FParameters[hpTransferEncoding] <> nil then
  begin
    if StrIComp(FParameters[hpTransferEncoding], 'chunked') = 0 then
    begin
      FParseBuffer := @ParseEntityChunked;
      FChunkState := csInitial;
    end else
      FInputStatus := hsNotImplemented;
  end else
  if FParameters[hpContentLength] <> nil then
  begin
    FParseBuffer := @ParseEntityPlain;
    if not ParseLength(FParameters[hpContentLength], FInputRemaining) then
      FInputStatus := hsBadRequest;
  end else
    // arti-studio: nothing says that more follows. The server took the next request for the body
    // of this one, unless the client had asked to keep the connection.
    FRequestInputDone := true;
  Result := FInputStatus = hsOK;
  if not Result then
  begin
    { nobody knows where this one ends }
    FParseBuffer := @ParseEntityPlain;
    FInputRemaining := high(FInputRemaining);
  end;
end;

function TLHTTPSocket.SetupEncoding(AOutputItem: TBufferOutput; AHeaderOut: PHeaderOutInfo): boolean;
begin
  if AHeaderOut^.ContentLength = 0 then
  begin
    if AHeaderOut^.Version >= 11 then
    begin
      { we can use chunked encoding }
      AHeaderOut^.TransferEncoding := teChunked;
      AOutputItem.SelectChunked;
    end else begin
      // arti-studio: the end of the connection is the end of the response. To find the length, the
      // response was kept in memory, but parts of it were lost or came before the header.
      AHeaderOut^.TransferEncoding := teIdentity;
      AOutputItem.SelectPlain;
      FLengthUnknown := true;
      FKeepAlive := false;
    end;
  end else begin
    AHeaderOut^.TransferEncoding := teIdentity;
    AOutputItem.SelectPlain;
    AOutputItem.FLimited := true;
    AOutputItem.FRemaining := AHeaderOut^.ContentLength;
  end;
  Result := true;
end;

procedure TLHTTPSocket.PrepareNextRequest;
begin
  { next request }
  FRequestInputDone := false;
  FRequestHeaderDone := false;
  FOutputDone := false;
  // arti-studio: after HEAD it is not freed yet, and got the body of a next request that is wrong
  DelayFree(FCurrentInput);
  FCurrentInput := nil;
  FRequestPos := FBufferPos;
  FlushRequest;
  { rewind buffer pointers if at end of buffer anyway }
  if FBufferPos = FBufferEnd then
    PackRequestBuffer;
end;

function TLHTTPSocket.NextOutput: boolean;
begin
  Result := false;
  if not FOutputDone or (not FRequestInputDone and FKeepAlive) then
    exit;

  if not FKeepAlive then
  begin
    // arti-studio: a system that closes a socket with unread input tells the other side to forget
    // what is still on its way, and the end of the page was lost
    Disconnect(FRequestInputDone);
    exit;
  end;

  PrepareNextRequest;
  if ParseBuffer and (IgnoreRead or (ssSSLActive in FSocketState)) then
  begin
    { end of input buffer reached, try reading more }
    HandleReceive;
  end;

  Result := FCurrentOutput <> nil;
end;

procedure TLHTTPSocket.WriteBlock;
var
  lOutput: TOutputItem;
begin
  while FConnectionStatus = scConnected do
  begin
    if (FCurrentOutput = nil) and not NextOutput then
      break;

    { if we cannot send, then the send buffer is full }
    if (FConnectionStatus <> scConnected) or not (ssCanSend in FSocketState) then
      break;

    lOutput := FCurrentOutput;
    case lOutput.WriteBlock of
      wsDone:
      // arti-studio: there is none left when the connection was lost
      if FCurrentOutput = lOutput then
      begin
        if FCurrentOutput = FLastOutput then
          FLastOutput := nil;
        { some output items may trigger this parse/write loop }
        DelayFree(FCurrentOutput);
        FCurrentOutput := FCurrentOutput.FNext;
      end;
      wsWaitingData:
      begin
        { wait for more data from external source }
        break;
      end;
    end;
    { nothing left to write, request was busy and now completed }
    if (FCurrentOutput = nil) and (FConnectionStatus = scConnected) then
    begin
      LogMessage;
      FOutputDone := true;
    end;
  end;
end;

{ TLHTTPServerSocket }

constructor TLHTTPServerSocket.Create;
begin
  inherited;

  FLogMessage := InitStringBuffer(256);
  FHeaderOut.ExtraHeaders := InitStringBuffer(256);
  ResetDefaults;
end;

destructor TLHTTPServerSocket.Destroy;
begin
  FreeMem(FLogMessage.Memory);
  FreeMem(FHeaderOut.ExtraHeaders.Memory);
  inherited;
end;

procedure TLHTTPServerSocket.LogAccess(const AMessage: string);
begin
  TLHTTPConnection(FCreator).LogAccess(AMessage);
end;

procedure TLHTTPServerSocket.LogMessage;
begin
  { log a message about this request,
    '<StatusCode> <Length> "<Referer>" "<User-Agent>"' }
  AppendString(FLogMessage, IntToStr(ResponseCode));
  AppendChar(FLogMessage, ' ');
  AppendString(FLogMessage, IntToStr(FHeaderOut.ContentLength));
  AppendString(FLogMessage, ' "');
  AppendString(FLogMessage, FParameters[hpReferer]);
  AppendString(FLogMessage, '" "');
  AppendString(FLogMessage, FParameters[hpUserAgent]);
  AppendChar(FLogMessage, '"');
  AppendChar(FLogMessage, #0);
  LogAccess(FLogMessage.Memory);
end;

function TLHTTPServerSocket.ResponseCode: dword;
begin
  Result := FResponseInfo.StatusCode;
  if Result = 0 then
    Result := HTTPStatusCodes[FResponseInfo.Status];
end;

procedure TLHTTPServerSocket.ResetDefaults;
begin
  inherited;
  FRequestInfo.RequestType := hmUnknown;
  FSetupEncodingState := seNone;
  with FResponseInfo do
  begin
    Status := hsOK;
    ContentType := 'application/octet-stream';
    ContentCharset := '';
    LastModified := 0.0;
    StatusCode := 0;
    Reason := '';
  end;
end;

procedure TLHTTPServerSocket.FlushRequest;
  { reset structure to zero, not called from constructor }
begin
  with FRequestInfo do
  begin
    { request }
    Argument := nil;
    QueryParams := nil;
    Version := 0;
  end;
  with FHeaderOut do
  begin
    ContentLength := 0;
    TransferEncoding := teIdentity;
    ExtraHeaders.Pos := ExtraHeaders.Memory;
    Version := 0;
  end;
  inherited;
end;

procedure TLHTTPServerSocket.RelocateVariables;
begin
  RelocateVariable(FRequestInfo.Method);
  RelocateVariable(FRequestInfo.Argument);
  RelocateVariable(FRequestInfo.QueryParams);
  RelocateVariable(FRequestInfo.VersionStr);
  inherited;
end;

procedure TLHTTPServerSocket.ParseLine(pLineEnd: pchar);
begin
  if FRequestInfo.RequestType = hmUnknown then
  begin
    ParseRequestLine(pLineEnd);
    exit;
  end;

  inherited;
end;

procedure TLHTTPServerSocket.ParseRequestLine(pLineEnd: pchar);
var
  lPos, lHost: pchar;
  I: TLHTTPMethod;
  NowLocal: TDateTime;
begin
  { make a timestamp for this request }
  NowLocal := Now;
  FRequestInfo.DateTime := LocalTimeToGMT(NowLocal);
  { begin log message }
  FLogMessage.Pos := FLogMessage.Memory;
  AppendString(FLogMessage, PeerAddress);
  AppendString(FLogMessage, ' - [');
  AppendString(FLogMessage, HTTPFormatDateTime('dd/mmm/yyyy:hh:nn:ss', NowLocal));
  AppendString(FLogMessage, TLHTTPServer(FCreator).FLogMessageTZString);
  AppendString(FLogMessage, FBufferPos, pLineEnd-FBufferPos);
  AppendString(FLogMessage, '" ');

  { decode version }
  lPos := pLineEnd;
  repeat
    if lPos^ = ' ' then break;
    dec(lPos);
    if lPos < FBufferPos then
    begin
      WriteError(hsBadRequest);
      exit;
    end;
  until false;

  lPos^ := #0;
  inc(lPos);
  { lPos = version string }
  if not HTTPVersionCheck(lPos, pLineEnd, FRequestInfo.Version) then
  begin
    WriteError(hsBadRequest);
    exit;
  end;
  FRequestInfo.VersionStr := lPos;
  FHeaderOut.Version := FRequestInfo.Version;

  { trim spaces at end of URI }
  dec(lPos);
  repeat
    if lPos = FBufferPos then break;
    dec(lPos);
    if lPos^ <> ' ' then break;
    lPos^ := #0;
  until false;

  { decode method }
  FRequestInfo.Method := FBufferPos;
  lPos := StrScan(FBufferPos, ' ');
  if lPos = nil then
  begin
    WriteError(hsBadRequest);
    exit;
  end;

  lPos^ := #0;
  // arti-studio: stopped at hmUnknown, so PUT, PATCH and OPTIONS behind it were never understood
  for I := Low(TLHTTPMethod) to High(TLHTTPMethod) do
    if (I <> hmUnknown) and ((lPos-FBufferPos) = Length(HTTPMethodStrings[I]))
      and CompareMem(FBufferPos, PChar(HTTPMethodStrings[I]), lPos-FBufferPos) then
      FRequestInfo.RequestType := I;
  repeat
    inc(lPos);
  until lPos^ <> ' ';
  FRequestInfo.Argument := lPos;

  // arti-studio: this looked for an address that is nothing but 'http://', and then crashed
  if StrLIComp(FRequestInfo.Argument, 'http://', 7) = 0 then
  begin
    { absolute URI }
    lPos := FRequestInfo.Argument+7;
    while (lPos^ = '/') do
      Inc(lPos);
    lHost := lPos;
    while not (lPos^ in ['/', '?', #0]) do
      Inc(lPos);
    FRequestInfo.Argument := lPos;
    if lPos = lHost then
    begin
      WriteError(hsBadRequest);
      exit;
    end;
    { one to the left, where there is a slash, to make room for the #0 }
    Move(lHost^, (lHost-1)^, lPos-lHost);
    (lPos-1)^ := #0;
    FParameters[hpHost] := lHost-1;
    { no path is the same as '/' }
    if lPos^ <> '/' then
      exit;
  end;
  { FRequestInfo.Argument now points to an "abs_path" }
  if FRequestInfo.Argument[0] <> '/' then
  begin
    WriteError(hsBadRequest);
    exit;
  end;
  repeat
    Inc(FRequestInfo.Argument);
  until FRequestInfo.Argument[0] <> '/';
end;

procedure TLHTTPServerSocket.ProcessHeaders;
  { process request }
var
  lPos, lConnParam: pchar;
begin
  { do HTTP/1.1 Host-field present check }
  if (FRequestInfo.Version > 10) and (FParameters[hpHost] = nil) then
  begin
    WriteError(hsBadRequest);
    exit;
  end;

  lPos := StrScan(FRequestInfo.Argument, '?');
  if lPos <> nil then
  begin
    lPos^ := #0;
    FRequestInfo.QueryParams := lPos+1;
  end;

  FKeepAlive := FRequestInfo.Version > 10;
  lConnParam := FParameters[hpConnection];
  if lConnParam <> nil then
  begin
    if StrIComp(lConnParam, 'keep-alive') = 0 then
      FKeepAlive := true
    else
    if StrIComp(lConnParam, 'close') = 0 then
      FKeepAlive := false;
  end;

  // arti-studio: the result was not used, so names with spaces or Korean were never found
  StrPCopy(FRequestInfo.Argument, URLDecode(FRequestInfo.Argument));
  if not CheckPermission(FRequestInfo.Argument) then
  begin
    WriteError(hsForbidden);
  end else begin
    // arti-studio: a wrong length was answered twice, and after an unknown encoding the connection
    // stayed open for ever
    if (FParameters[hpContentLength] <> nil) and (FParameters[hpTransferEncoding] <> nil) then
      FInputStatus := hsBadRequest;
    if not ProcessEncoding then
    begin
      FKeepAlive := false;
      WriteError(FInputStatus);
      exit;
    end;

    FCurrentInput := HandleURI;
    { if we have a valid outputitem, wait until it is ready
      to produce its response }
    if FCurrentInput = nil then
    begin
      if FResponseInfo.Status = hsOK then
        WriteError(hsNotFound)
      else
        WriteError(FResponseInfo.Status);
    end else if FRequestInputDone then
      FCurrentInput.DoneInput;
  end;
end;

function TLHTTPServerSocket.PrepareResponse(AOutputItem: TOutputItem; ACustomErrorMessage: boolean): boolean;
var
  lDateTime: TDateTime;
begin
  { check modification date }
  if FResponseInfo.Status < hsBadRequest then
  begin
    if (FParameters[hpIfModifiedSince] <> nil)
      and (FResponseInfo.LastModified <> 0.0) then
    begin
      if TryHTTPDateStrToDateTime(FParameters[hpIfModifiedSince], lDateTime) then
      begin
        // arti-studio: a date to come is to be ignored, and no reason to refuse the page
        if (lDateTime <= FRequestInfo.DateTime) and (FResponseInfo.LastModified <= lDateTime) then
          FResponseInfo.Status := hsNotModified;
      end;
    end else
    if (FParameters[hpIfUnmodifiedSince] <> nil) then
    begin
      if TryHTTPDateStrToDateTime(FParameters[hpIfUnmodifiedSince], lDateTime) then
      begin
        if (FResponseInfo.LastModified = 0.0)
          or (lDateTime < FResponseInfo.LastModified) then
          FResponseInfo.Status := hsPreconditionFailed;
      end;
    end;
  end;

  if (FResponseInfo.Status < hsOK) or (FResponseInfo.Status in [hsNoContent, hsNotModified]) then
  begin
    { RFC says we MUST not include a response for these statuses }
    ACustomErrorMessage := false;
    FHeaderOut.ContentLength := 0;
  end;

  Result := (FResponseInfo.Status = hsOK) or ACustomErrorMessage;
  if not Result then
  begin
    WriteError(FResponseInfo.Status);
    DelayFree(AOutputItem);
  end;
end;

procedure TLHTTPServerSocket.StartMemoryResponse(AOutputItem: TMemoryOutput; ACustomErrorMessage: boolean = false);
begin
  if PrepareResponse(AOutputItem, ACustomErrorMessage) then
  begin
    // arti-studio: was 0 for HEAD, which has to say what GET would say
    FHeaderOut.ContentLength := AOutputItem.FBufferSize-AOutputItem.FBufferPos;
    WriteHeaders(nil, AOutputItem);
  end;
end;

function TLHTTPServerSocket.SetupEncoding(AOutputItem: TBufferOutput): boolean;
const
  SetupEncodingToState: array[boolean] of TSetupEncodingState = (seWaitHeaders, seStartHeaders);
begin
  if FSetupEncodingState > seNone then
    exit(FSetupEncodingState = seStartHeaders);
  Result := inherited SetupEncoding(AOutputItem, @FHeaderOut);
  FSetupEncodingState := SetupEncodingToState[Result];
end;

procedure TLHTTPServerSocket.StartResponse(AOutputItem: TBufferOutput; ACustomErrorMessage: boolean = false);
begin
  if PrepareResponse(AOutputItem, ACustomErrorMessage) then
  begin
    if FRequestInfo.RequestType = hmHead then
      FLengthUnknown := FHeaderOut.ContentLength = 0
    else if not SetupEncoding(AOutputItem) then
      exit;
    WriteHeaders(nil, AOutputItem);
  end;
end;

function TLHTTPServerSocket.HandleURI: TOutputItem; {inline;} {<--- triggers IE}
begin
  Result := TLHTTPServer(FCreator).HandleURI(Self);
end;

procedure TLHTTPServerSocket.WriteError(AStatus: TLHTTPStatus);
var
  lMessage: string;
  lMsgOutput: TMemoryOutput;
begin
  if AStatus in HTTPDisconnectStatuses then
    FKeepAlive := false;
  lMessage := HTTPDescriptions[AStatus];
  FRequestHeaderDone := true;
  FResponseInfo.Status := AStatus;
  FResponseInfo.StatusCode := 0;
  FHeaderOut.ContentLength := Length(lMessage);
  FHeaderOut.TransferEncoding := teIdentity;
  FLengthUnknown := false;
  if Length(lMessage) > 0 then
  begin
    FResponseInfo.ContentType := 'text/html';
    lMsgOutput := TMemoryOutput.Create(Self, PChar(lMessage), 0, Length(lMessage), false)
  end else begin
    FResponseInfo.ContentType := '';
    lMsgOutput := nil;
  end;
  WriteHeaders(nil, lMsgOutput);
end;

procedure TLHTTPServerSocket.WriteHeaders(AHeaderResponse, ADataResponse: TOutputItem);
var
  lTemp: string[23];
  lMessage: TStringBuffer;
  tempStr: string;
begin
  lMessage := InitStringBuffer(504);

  AppendString(lMessage, 'HTTP/1.1 ');
  Str(ResponseCode, lTemp);
  AppendString(lMessage, lTemp);
  AppendChar(lMessage, ' ');
  if FResponseInfo.StatusCode = 0 then
    AppendString(lMessage, HTTPTexts[FResponseInfo.Status])
  else
    AppendString(lMessage, FResponseInfo.Reason);
  AppendString(lMessage, #13#10+'Date: ');
  AppendString(lMessage, HTTPFormatDateTime(HTTPDateFormat, FRequestInfo.DateTime));
  AppendString(lMessage, ' GMT');
  tempStr := TLHTTPServer(FCreator).ServerSoftware;
  if Length(tempStr) > 0 then
  begin
    AppendString(lMessage, #13#10+'Server: ');
    AppendString(lMessage, tempStr);
  end;
  if Length(FResponseInfo.ContentType) > 0 then
  begin
    AppendString(lMessage, #13#10+'Content-Type: ');
    AppendString(lMessage, FResponseInfo.ContentType);
    if Length(FResponseInfo.ContentCharset) > 0 then
    begin
      AppendString(lMessage, '; charset=');
      AppendString(lMessage, FResponseInfo.ContentCharset);
    end;
  end;
  if FHeaderOut.TransferEncoding = teIdentity then
  begin
    // arti-studio: 0 is not the length of what the client has, and is forbidden with 204
    if not FLengthUnknown and not (FResponseInfo.Status in [hsNoContent, hsNotModified]) then
    begin
      AppendString(lMessage, #13#10+'Content-Length: ');
      Str(FHeaderOut.ContentLength, lTemp);
      AppendString(lMessage, lTemp);
    end;
  end else begin
    { only other possibility: teChunked }
    AppendString(lMessage, #13#10+'Transfer-Encoding: chunked');
  end;
  if FResponseInfo.LastModified <> 0.0 then
  begin
    AppendString(lMessage, #13#10+'Last-Modified: ');
    AppendString(lMessage, HTTPFormatDateTime(HTTPDateFormat, FResponseInfo.LastModified));
    AppendString(lMessage, ' GMT');
  end;
  AppendString(lMessage, #13#10+'Connection: ');
  if FKeepAlive then
    AppendString(lMessage, 'keep-alive')
  else
    AppendString(lMessage, 'close');
  AppendString(lMessage, #13#10);
  with FHeaderOut.ExtraHeaders do
    AppendString(lMessage, Memory, Pos-Memory);
  AppendString(lMessage, #13#10);
  if AHeaderResponse <> nil then
  begin
    AHeaderResponse.FBuffer := lMessage.Memory;
    AHeaderResponse.FBufferSize := lMessage.Pos-lMessage.Memory;
  end else
    AddToOutput(TMemoryOutput.Create(Self, lMessage.Memory, 0,
      lMessage.Pos-lMessage.Memory, true));

  if ADataResponse <> nil then
  begin
    if FRequestInfo.RequestType = hmHead then
      DelayFree(ADataResponse)
    else
      AddToOutput(ADataResponse);
  end;
end;

{ TLHTTPConnection }

destructor TLHTTPConnection.Destroy;
begin
  inherited;
end;

procedure TLHTTPConnection.LogAccess(const AMessage: string);
begin
end;

procedure TLHTTPConnection.ReceiveEvent(aSocket: TLHandle);
begin
  TLHTTPSocket(aSocket).EnterEvent;
  try
    TLHTTPSocket(aSocket).HandleReceive;
  finally
    TLHTTPSocket(aSocket).EventDone;
  end;
end;

procedure TLHTTPConnection.CanSendEvent(aSocket: TLHandle);
begin
  TLHTTPSocket(aSocket).EnterEvent;
  try
    TLHTTPSocket(aSocket).WriteBlock;
  finally
    TLHTTPSocket(aSocket).EventDone;
  end;
end;

{ TLHTTPServer }

constructor TLHTTPServer.Create(AOwner: TComponent);
var
  TZSign: char;
  TZSecsAbs: integer;
begin
  inherited Create(AOwner);

  FPort := 80; // default port
  SocketClass := TLHTTPServerSocket;
  if TZSeconds >= 0 then
    TZSign := '+'
  else
    TZSign := '-';
  TZSecsAbs := Abs(TZSeconds);
  FLogMessageTZString := Format(' %s%.2d%.2d] "',
    [TZSign, TZSecsAbs div 3600, (TZSecsAbs div 60) mod 60]);
end;

function TLHTTPServer.HandleURI(ASocket: TLHTTPServerSocket): TOutputItem;
var
  lHandler: TURIHandler;
begin
  Result := nil;
  lHandler := FHandlerList;
  while lHandler <> nil do
  begin
    if ASocket.FRequestInfo.RequestType in lHandler.Methods then
    begin
      Result := lHandler.HandleURI(ASocket);
      if ASocket.FResponseInfo.Status <> hsOK then break;
      if Result <> nil then break;
    end;
    lHandler := lHandler.FNext;
  end;
end;

procedure TLHTTPServer.LogAccess(const AMessage: string);
begin
  if Assigned(FOnAccess) then
    FOnAccess(AMessage);
end;

procedure TLHTTPServer.RegisterHandler(AHandler: TURIHandler);
begin
  if AHandler = nil then exit;
  AHandler.FNext := FHandlerList;
  FHandlerList := AHandler;
  if Eventer <> nil then
    AHandler.RegisterWithEventer(Eventer);
end;

function TLHTTPServer.FileIsTaken(AHandler: TURIHandler; ASocket: TLHTTPServerSocket;
  const ARoot, AFileName: string): boolean;
var
  lHandler: TURIHandler;
begin
  Result := false;
  lHandler := FHandlerList;
  while (lHandler <> nil) and (lHandler <> AHandler) and not Result do
  begin
    Result := (ASocket.FRequestInfo.RequestType in lHandler.Methods)
      and lHandler.TakesFile(ARoot, AFileName);
    lHandler := lHandler.FNext;
  end;
end;

procedure TLHTTPServer.RegisterWithEventer;
var
  lHandler: TURIHandler;
begin
  inherited;
  lHandler := FHandlerList;
  while lHandler <> nil do
  begin
    lHandler.RegisterWithEventer(Eventer);
    lHandler := lHandler.FNext;
  end;
end;

{ TClientInput }

type
  // arti-studio: each request has one of its own. It was the same for all of them and for the
  // input, and was never freed.
  TClientOutput = class(TOutputItem)
  public
    function  WriteBlock: TWriteBlockStatus; override;
  end;

function  TClientOutput.WriteBlock: TWriteBlockStatus;
begin
  Result := TLHTTPClient(TLHTTPClientSocket(FSocket).FCreator).
    DoWriteBlock(TLHTTPClientSocket(FSocket));
end;

{ TLHTTPClientSocket }

const
  HTTPClientErrorTexts: array[TLHTTPClientError] of string = ('',
    'The status line of the response is malformed',
    'The HTTP version of the response is not supported',
    'The encoding of the response is not supported',
    'The response is malformed',
    'The connection was closed before the end of the response');

constructor TLHTTPClientSocket.Create;
begin
  inherited Create;

  ResetDefaults;
end;

procedure TLHTTPClientSocket.Cancel(AError: TLHTTPClientError);
begin
  FError := AError;
  Disconnect;
end;

procedure TLHTTPClientSocket.InputError;
begin
  Cancel(ceMalformedResponse);
end;

// arti-studio: lines of the header that are wrong are only ignored
procedure TLHTTPClientSocket.WriteError(AStatus: TLHTTPStatus);
var
  lBuffer: pchar;
begin
  if AStatus <> hsRequestTooLong then exit;
  if FRequestBuffer <> nil then
  begin
    Cancel(ceMalformedResponse);
    exit;
  end;
  // arti-studio: a header of more than 4 KB stopped everything. Now it goes on in the big buffer.
  lBuffer := FBuffer;
  FRequestPos := FBuffer;
  FBuffer := GetMem(DataBufferSize);
  FBufferSize := DataBufferSize;
  Move(lBuffer^, FBuffer^, FBufferEnd-lBuffer+1);
  FBufferEnd := FBuffer + (FBufferEnd-lBuffer);
  RelocateVariable(FBufferPos);
  RelocateVariables;
  FRequestPos := nil;
  FRequestBuffer := lBuffer;
end;

function TLHTTPClientSocket.HandleInput(ABuffer: pchar; ASize: integer): integer;
begin
  Result := ASize;
  if not Freeing and ((FConnectionStatus = scConnected) or FInputEnded) then
    Result := TLHTTPClient(FCreator).DoHandleInput(Self, ABuffer, ASize);
end;

procedure TLHTTPClientSocket.DoneInput;
var
  I: integer;
begin
  if Freeing or not ((FConnectionStatus = scConnected) or FInputEnded) then exit;
  for I := 1 to High(FMethods) do
    FMethods[I-1] := FMethods[I];
  if Length(FMethods) > 0 then
    SetLength(FMethods, Length(FMethods)-1);
  // arti-studio: before the event, in which SendRequest has to open a new connection
  if FCloseAfter then
  begin
    FClosed := true;
    Disconnect;
  end;
  TLHTTPClient(FCreator).DoDoneInput(Self);
  // arti-studio: SendRequest has opened another connection in the event, so DisconnectEvent does
  // not come anymore. It does not tell of the other requests of this one.
  if Freeing and (FClosed or FInputEnded) and (Length(FMethods) > 0)
    and (FConnection <> nil) and (FConnection.Iterator <> nil) then
  begin
    FMethods := nil;
    FError := ceIncompleteResponse;
    LogError(HTTPClientErrorTexts[FError], 0);
  end;
end;

function TLHTTPClientSocket.NextInput: boolean;
begin
  Result := not Freeing and (FConnectionStatus = scConnected);
  if Result then
    PrepareNextRequest;
end;

function TLHTTPClientSocket.NextOutput: boolean;
begin
  Result := false;
end;

// arti-studio: a response without a length ends here, but it was waited for
procedure TLHTTPClientSocket.InputClosed;
begin
  if not FUntilClose or FRequestInputDone then exit;
  ParseBuffer;
  if Freeing or FRequestInputDone or (FBufferPos < FBufferEnd) then exit;
  FRequestInputDone := true;
  DoneInput;
end;

function TLHTTPClientSocket.GetResponseReason: string;
begin
  Result := FResponse^.Reason;
end;

function TLHTTPClientSocket.GetResponseStatus: TLHTTPStatus;
begin
  Result := FResponse^.Status;
end;

function TLHTTPClientSocket.GetResponseStatusCode: dword;
begin
  Result := FResponse^.StatusCode;
end;

procedure TLHTTPClientSocket.SendRequest;
var
  lMessage: TStringBuffer;
  lTemp: string[23];
  hasRangeStart, hasRangeEnd: boolean;
begin
  lMessage := InitStringBuffer(504);

  AppendString(lMessage, HTTPMethodStrings[FRequest^.Method]);
  AppendChar(lMessage, ' ');
  AppendString(lMessage, FRequest^.URI);
  AppendChar(lMessage, ' ');
  AppendString(lMessage, 'HTTP/1.1'+#13#10+'Host: ');
  AppendString(lMessage, TLHTTPClient(FCreator).Host);
  if TLHTTPClient(FCreator).Port <> 80 then
  begin
    AppendChar(lMessage, ':');
    Str(TLHTTPClient(FCreator).Port, lTemp);
    AppendString(lMessage, lTemp);
  end;
  AppendString(lMessage, #13#10);
  if FHeaderOut^.ContentLength > 0 then
  begin
    AppendString(lMessage, 'Content-Length: ');
    Str(FHeaderOut^.ContentLength, lTemp);
    AppendString(lMessage, lTemp+#13#10);
  end;
  hasRangeStart := TLHTTPClient(FCreator).RangeStart <> high(qword);
  hasRangeEnd := TLHTTPClient(FCreator).RangeEnd <> high(qword);
  if hasRangeStart or hasRangeEnd then
  begin
    AppendString(lMessage, 'Range: bytes=');
    if hasRangeStart then
    begin
      Str(TLHTTPClient(FCreator).RangeStart, lTemp);
      AppendString(lMessage, lTemp);
    end;
    AppendChar(lMessage, '-');
    if hasRangeEnd then
    begin
      Str(TLHTTPClient(FCreator).RangeEnd, lTemp);
      AppendString(lMessage, lTemp);
    end;
    AppendString(lMessage, #13#10);
  end;
  with FHeaderOut^.ExtraHeaders do
    AppendString(lMessage, Memory, Pos-Memory);
  AppendString(lMessage, #13#10);
  AddToOutput(TMemoryOutput.Create(Self, lMessage.Memory, 0,
    lMessage.Pos-lMessage.Memory, true));
  AddToOutput(TClientOutput.Create(Self));
  SetLength(FMethods, Length(FMethods)+1);
  FMethods[High(FMethods)] := FRequest^.Method;

  // arti-studio: also began with the next response, although this one may still be under way
  WriteBlock;
end;

procedure TLHTTPClientSocket.ParseLine(pLineEnd: pchar);
begin
  if FError <> ceNone then
    exit;

  // arti-studio: asked for hsUnknown, so all later responses kept the status of the first one
  if not FStatusDone then
  begin
    FStatusDone := true;
    // arti-studio: nobody has asked. It must not be the response to the next request.
    if Length(FMethods) = 0 then
      Cancel(ceMalformedResponse)
    else
      ParseStatusLine(pLineEnd);
    exit;
  end;

  inherited;
end;

procedure TLHTTPClientSocket.ParseStatusLine(pLineEnd: pchar);
var
  lPos: pchar;
begin
  lPos := FBufferPos;
  repeat
    if lPos >= pLineEnd then
    begin
      Cancel(ceMalformedStatusLine);
      exit;
    end;
    if lPos^ = ' ' then
      break;
    Inc(lPos);
  until false;
  if not HTTPVersionCheck(FBufferPos, lPos, FResponse^.Version) then
  begin
    Cancel(ceMalformedStatusLine);
    exit;
  end;

  if (FResponse^.Version > 11) then
  begin
    Cancel(ceVersionNotSupported);
    exit;
  end;

  { status code }
  Inc(lPos);
  // arti-studio: some servers give no reason, and no space then
  if (lPos+3 > pLineEnd) or not (lPos[0] in ['1'..'9']) or not (lPos[1] in ['0'..'9'])
    or not (lPos[2] in ['0'..'9']) or ((lPos+3 < pLineEnd) and (lPos[3] <> ' ')) then
  begin
    Cancel(ceMalformedStatusLine);
    exit;
  end;
  FResponse^.StatusCode := (ord(lPos[0])-ord('0'))*100
    + (ord(lPos[1])-ord('0'))*10 + (ord(lPos[2])-ord('0'));
  FResponse^.Status := CodeToHTTPStatus(FResponse^.StatusCode);

  Inc(lPos, 4);
  FResponse^.Reason := '';
  if lPos < pLineEnd then
    FResponse^.Reason := lPos;
end;

procedure TLHTTPClientSocket.ProcessHeaders;
var
  lConnParam: pchar;
begin
  // arti-studio: the real response comes after the ones of 1xx
  if (FResponse^.StatusCode < 200) and (FResponse^.StatusCode <> 101) then
  begin
    FRequestHeaderDone := false;
    FRequestPos := FBufferPos;
    FillDWord(FParameters, sizeof(FParameters) div 4, 0);
    ResetDefaults;
    exit;
  end;

  lConnParam := FParameters[hpConnection];
  if FResponse^.Version > 10 then
    FCloseAfter := (lConnParam <> nil) and (StrIComp(lConnParam, 'close') = 0)
  else
    FCloseAfter := (lConnParam = nil) or (StrIComp(lConnParam, 'keep-alive') <> 0);

  if (FMethods[0] = hmHead) or (FResponse^.StatusCode < 200)
    or (FResponse^.StatusCode = 204) or (FResponse^.StatusCode = 304) then
  begin
    // arti-studio: there is no body, whatever the header says about its length
    FParseBuffer := @ParseEntityPlain;
    FInputRemaining := 0;
  end else
  if not ProcessEncoding then
  begin
    if FInputStatus = hsNotImplemented then
      Cancel(ceUnsupportedEncoding)
    else
      Cancel(ceMalformedResponse);
  end else
  if FRequestInputDone then
  begin
    FRequestInputDone := false;
    FUntilClose := true;
    FParseBuffer := @ParseEntityPlain;
    FInputRemaining := high(FInputRemaining);
  end;

  TLHTTPClient(FCreator).DoProcessHeaders(Self);
end;

procedure TLHTTPClientSocket.ResetDefaults;
begin
  inherited;

  FStatusDone := false;
  FUntilClose := false;
  FCloseAfter := false;
  FError := ceNone;
end;

{ TLHTTPClient }

constructor TLHTTPClient.Create(AOwner: TComponent);
begin
  inherited;

  FPort := 80;
  SocketClass := TLHTTPClientSocket;
  FRequest.Method := hmGet;
  FHeaderOut.ExtraHeaders := InitStringBuffer(256);
  ResetRange;
end;

destructor TLHTTPClient.Destroy;
begin
  FreeMem(FHeaderOut.ExtraHeaders.Memory);
  inherited;
end;

procedure TLHTTPClient.AddExtraHeader(const AHeader: string);
begin
  AppendString(FHeaderOut.ExtraHeaders, AHeader);
  AppendString(FHeaderOut.ExtraHeaders, #13#10);
end;

procedure TLHTTPClient.AddCookie(const AName, AValue: string; const APath: string = '';
  const ADomain: string = ''; const AVersion: string = '0');
var
  lHeader: string;
begin
  lHeader := 'Cookie: $Version='+AVersion+'; '+AName+'='+EscapeCookie(AValue);
  if Length(APath) > 0 then
    lHeader := lHeader+';$Path='+APath;
  if Length(ADomain) > 0 then
    lHeader := lHeader+';$Domain='+ADomain;
  AddExtraHeader(lHeader);
end;

procedure TLHTTPClient.ClearExtraHeaders;
begin
  ClearStringBuffer(FHeaderOut.ExtraHeaders);
end;

procedure TLHTTPClient.ConnectEvent(aSocket: TLHandle);
begin
  inherited;
  // arti-studio: OnConnect may have ended the connection
  if (FIterator = aSocket) and not aSocket.Freeing then
    InternalSendRequest;
end;

procedure TLHTTPClient.DisconnectEvent(aSocket: TLHandle);
var
  lSocket: TLHTTPClientSocket;
  lTell: boolean;
begin
  lSocket := TLHTTPClientSocket(aSocket);
  // arti-studio: nobody told that a response was malformed, or that the connection has ended
  // before the responses did. There is no error when the program itself has closed it.
  lTell := lSocket.FError <> ceNone;
  if (Length(lSocket.FMethods) > 0) and not lTell then
  begin
    lSocket.FError := ceIncompleteResponse;
    lTell := lSocket.FInputEnded or lSocket.FClosed;
  end;
  if lTell then
    lSocket.LogError(HTTPClientErrorTexts[lSocket.FError], 0);
  if aSocket.Freeing then exit;
  inherited;
  if aSocket.Freeing or (FIterator <> aSocket) then exit;
  // arti-studio: these responses do not come anymore
  FPendingResponses := 0;
  FState := hcsIdle;
end;

procedure TLHTTPClient.Disconnect(const Forced: Boolean = True);
begin
  inherited Disconnect(Forced);
  FPendingResponses := 0;
  FState := hcsIdle;
end;

procedure TLHTTPClient.DoDoneInput(ASocket: TLHTTPClientSocket);
begin
  if FPendingResponses > 0 then
    Dec(FPendingResponses);
  if FPendingResponses = 0 then
    FState := hcsIdle
  else
    FState := hcsWaiting;
  if Assigned(FOnDoneInput) then
    FOnDoneInput(ASocket);
end;

function  TLHTTPClient.DoHandleInput(ASocket: TLHTTPClientSocket; ABuffer: pchar; ASize: integer): integer;
begin
  FState := hcsReceiving;
  if Assigned(FOnInput) then
    Result := FOnInput(ASocket, ABuffer, ASize)
  else
    Result := ASize;
end;

procedure TLHTTPClient.DoProcessHeaders(ASocket: TLHTTPClientSocket);
begin
  if Assigned(FOnProcessHeaders) then
    FOnProcessHeaders(ASocket);
end;

function  TLHTTPClient.DoWriteBlock(ASocket: TLHTTPClientSocket): TWriteBlockStatus;
begin
  Result := wsDone;
  if not FOutputEof then
    if Assigned(FOnCanWrite) then
      FOnCanWrite(ASocket, Result)
end;

function  TLHTTPClient.InitSocket(aSocket: TLSocket): TLSocket;
begin
  TLHTTPClientSocket(aSocket).FHeaderOut := @FHeaderOut;
  TLHTTPClientSocket(aSocket).FRequest := @FRequest;
  TLHTTPClientSocket(aSocket).FResponse := @FResponse;
  Result := inherited;
end;

procedure TLHTTPClient.InternalSendRequest;
begin
  FOutputEof := false;
  // arti-studio: before, as the connection may end while it sends
  Inc(FPendingResponses);
  if FState = hcsIdle then
    FState := hcsWaiting;
  TLHTTPClientSocket(FIterator).SendRequest;
end;

procedure TLHTTPClient.ResetRange;
begin
  FRequest.RangeStart := High(FRequest.RangeStart);
  FRequest.RangeEnd := High(FRequest.RangeEnd);
end;

procedure TLHTTPClient.SendRequest;
begin
  if not Connected then
    Connect(FHost, FPort)
  else
    InternalSendRequest;
end;

end.

