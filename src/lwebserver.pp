{ Web server component, built on the HTTP server component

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

unit lwebserver;

{$mode objfpc}{$h+}
{$inline on}

interface

uses
  sysutils, classes, lhttp, lhttputil, lmimetypes, levents,
  lprocess, process, lfastcgi, fastcgi_base, lstrbuffer;

type
  TLMultipartParameter = (mpContentType, mpContentDisposition, mpContentTransferEncoding,
    mpContentID, mpContentDescription);
  TLMultipartState = (msStart, msBodypartHeader, msBodypartData);

const
  URIParamSepChar: char = '&';
  CookieSepChar: char = ';';
  FormURLContentType: pchar = 'application/x-www-form-urlencoded';
  MultipartContentType: pchar = 'multipart/form-data';
  MPParameterStrings: array[TLMultipartParameter] of string =
    ('Content-Type', 'Content-Disposition', 'Content-Transfer-Encoding',
     'Content-ID', 'Content-Discription');

type
  TDocumentHandler = class;
  TFileHandler = class;
  TPHPFastCGIHandler = class;

  TFileOutput = class(TBufferOutput)
  protected
    FFile: file;
    FFileOpen: boolean; // arti-studio: FEof also tells that enough was sent
    FOpenError: integer;

    function GetSize: int64;
    function FillBuffer: TWriteBlockStatus; override;
  public
    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    function  Open(const AFileName: string): boolean;

    property Size: int64 read GetSize;
  end;

  TCGIOutput = class(TBufferOutput)
  protected
    FParsePos: pchar;
    FReadPos: integer;
    FParsingHeaders: boolean;
    FHasLocation: boolean;
    FHasStatus: boolean;

    procedure AddEnvironment(const AName, AValue: string); virtual; abstract;
    procedure AddHTTPParam(const AName: string; AParam: TLHTTPParameter);
    function  ParseHeaders: boolean;
    procedure CGIOutputError; virtual; abstract;
    procedure WriteCGIBlock;
    function  WriteCGIData: TWriteBlockStatus; virtual; abstract;
  public
    FDocumentRoot: string;
    FExtraPath: string;
    FEnvPath: string;
    FScriptFileName: string;
    FScriptName: string;

    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    function  FillBuffer: TWriteBlockStatus; override;
    procedure StartRequest; virtual;
  end;

  TSimpleCGIOutput = class(TCGIOutput)
  protected
    FProcess: TLProcess;
    FOutputWaits: boolean; // arti-studio: the script may have more, but the browser has to read first

    procedure AddEnvironment(const AName, AValue: string); override;
    procedure CGIProcNeedInput(AHandle: TLHandle);
    procedure CGIProcInputError(AHandle: TLHandle; const AMessage: string);
    procedure CGIProcHasOutput(AHandle: TLHandle);
    procedure CGIProcHasStderr(AHandle: TLHandle);
    {$ifdef UNIX}
    procedure CGIProcForked(ASender: TObject);
    {$endif}
    procedure DoneInput; override;
    function  HandleInput(ABuffer: pchar; ASize: integer): integer; override;
    procedure CGIOutputError; override;
    function  WriteCGIData: TWriteBlockStatus; override;
  public
    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    procedure  StartRequest; override;

    property Process: TLProcess read FProcess;
  end;

  TFastCGIOutput = class(TCGIOutput)
  protected
    FRequest: TLFastCGIRequest;
    FWaitsFor: TPHPFastCGIHandler; // arti-studio: until it has a request for this one
    FNextWaiting: TFastCGIOutput;
    FInputDone: boolean;           // arti-studio: while it waited
    FHandler: TPHPFastCGIHandler;  // arti-studio: nil when it has gone
    FPrevOpen: TFastCGIOutput;
    FNextOpen: TFastCGIOutput;

    procedure BeginRequest(ARequest: TLFastCGIRequest);
    procedure DropRequest;
    procedure HandlerGone;
    procedure AddEnvironment(const AName, AValue: string); override;
    procedure CGIOutputError; override;
    procedure DoneInput; override;
    procedure RequestEnd(ARequest: TLFastCGIRequest);
    procedure RequestNeedInput(ARequest: TLFastCGIRequest);
    procedure RequestHasOutput(ARequest: TLFastCGIRequest);
    procedure RequestHasStderr(ARequest: TLFastCGIRequest);
    function  HandleInput(ABuffer: pchar; ASize: integer): integer; override;
    function  WriteCGIData: TWriteBlockStatus; override;
    function  WriteBlock: TWriteBlockStatus; override;
  public
    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    procedure StartRequest; override;

    property Request: TLFastCGIRequest read FRequest write FRequest;
  end;

  TCGIHandler = class(TURIHandler)
  protected
    function HandleURI(ASocket: TLHTTPServerSocket): TOutputItem; override;
    function TakesFile(const ARoot, AFileName: string): boolean; override;
  public
    FCGIRoot: string;
    FEnvPath: string;
    FDocumentRoot: string;
    FScriptPathPrefix: string;
  end;

  TDocumentRequest = record
    Socket: TLHTTPServerSocket;
    Document: string;
    URIPath: string;
    ExtraPath: string;
    Info: TSearchRec;
    InfoValid: boolean;
  end;

  TDocumentHandler = class(TObject)
  private
    FNext: TDocumentHandler;
  protected
    FFileHandler: TFileHandler;

    procedure RegisterWithEventer(AEventer: TLEventer); virtual;
  public
    function HandleDocument(const ARequest: TDocumentRequest): TOutputItem; virtual; abstract;

    property FileHandler: TFileHandler read FFileHandler;
  end;

  { TFileHandler }

  TFileHandler = class(TURIHandler)
  protected
    FDocHandlerList: TDocumentHandler;
    FDirIndexList: TStrings;
    FMimeTypeFile: string;

    procedure SetMimeTypeFile(const AValue: string);
    function HandleFile(const ARequest: TDocumentRequest): TOutputItem;
    function HandleURI(ASocket: TLHTTPServerSocket): TOutputItem; override;
    procedure RegisterWithEventer(AEventer: TLEventer); override;
  public
    DocumentRoot: string;

    constructor Create;
    destructor Destroy; override;

    procedure RegisterHandler(AHandler: TDocumentHandler);

    property DirIndexList: TStrings read FDirIndexList;
    property MimeTypeFile: string read FMimeTypeFile write SetMimeTypeFile;
  end;

  TPHPCGIHandler = class(TDocumentHandler)
  protected
    FAppName: string;
    FEnvPath: string;
  public
    function HandleDocument(const ARequest: TDocumentRequest): TOutputItem; override;

    property AppName: string read FAppName write FAppName;
    property EnvPath: string read FEnvPath write FEnvPath;
  end;

  TPHPFastCGIHandler = class(TDocumentHandler)
  protected
    FPool: TLFastCGIPool;
    FEnvPath: string;
    FWaiting: TFastCGIOutput; // arti-studio: the first of those that wait for a request
    FWaitingCount: integer;
    FWaitingMax: integer;
    FBeginning: boolean;
    FOpen: TFastCGIOutput; // arti-studio: the first of all pages, also of those that wait

    procedure AddOpen(AOutput: TFastCGIOutput);
    procedure AddWaiting(AOutput: TFastCGIOutput);
    procedure PoolFree(Sender: TObject);
    procedure RemoveOpen(AOutput: TFastCGIOutput);
    procedure RemoveWaiting(AOutput: TFastCGIOutput);
    function  GetAppEnv: string;
    function  GetAppName: string;
    function  GetHost: string;
    function  GetPort: integer;
    procedure RegisterWithEventer(AEventer: TLEventer); override;
    procedure SetAppEnv(NewEnv: string);
    procedure SetAppName(NewName: string);
    procedure SetHost(NewHost: string);
    procedure SetPort(NewPort: integer);
  public
    constructor Create;
    destructor Destroy; override;

    function HandleDocument(const ARequest: TDocumentRequest): TOutputItem; override;

    property AppEnv: string read GetAppEnv write SetAppEnv;
    property AppName: string read GetAppName write SetAppName;
    property EnvPath: string read FEnvPath write FEnvPath;
    property Host: string read GetHost write SetHost;
    property Pool: TLFastCGIPool read FPool;
    property Port: integer read GetPort write SetPort;
    // arti-studio: so many visitors wait at most while all connections are busy. The next one gets
    // the status 500.
    property WaitingMax: integer read FWaitingMax write FWaitingMax;
  end;

  { Forms }

  TFormOutput = class;

  TFillBufferEvent = procedure(AFormOutput: TFormOutput; var AStatus: TWriteBlockStatus);
  THandleInputMethod = function(ABuffer: pchar; ASize: integer): integer of object;

  TFormOutput = class(TBufferOutput)
  protected
    FBoundary: pchar;
    FRequestVars: TStrings;
    FMPParameters: array[TLMultipartParameter] of pchar;
    FMPState: TLMultipartState;
    FOnExtraHeaders: TNotifyEvent;
    FOnFillBuffer: TFillBufferEvent;
    FHandleInput: THandleInputMethod;
    FInputRest: TStringBuffer; // arti-studio: the start of a variable whose end has not come yet

    procedure DoneInput; override;
    function  FillBuffer: TWriteBlockStatus; override;
    function  FindBoundary(ABuffer: pchar): pchar;
    function  HandleInput(ABuffer: pchar; ASize: integer): integer; override;
    function  HandleInputDiscard(ABuffer: pchar; ASize: integer): integer;
    function  HandleInputFormURL(ABuffer: pchar; ASize: integer): integer;
    function  HandleInputMultipart(ABuffer: pchar; ASize: integer): integer;
    procedure ParseMultipartHeader(ABuffer, ALineEnd: pchar);
  public
    constructor Create(ASocket: TLHTTPSocket);
    destructor Destroy; override;

    function AddVariables(Variables: pchar; ASize: integer; SepChar: char): integer;
    procedure DeleteCookie(const AName: string; const APath: string = '/';
        const ADomain: string = '');
    procedure SetCookie(const AName, AValue: string; const AExpires: TDateTime;
        const APath: string = '/'; const ADomain: string = '');

    property OnExtraHeaders: TNotifyEvent read FOnExtraHeaders write FOnExtraHeaders;
    property OnFillBuffer: TFillBufferEvent read FOnFillBuffer write FOnFillBuffer;
  end;

  THandleURIEvent = function(ASocket: TLHTTPServerSocket): TFormOutput;

  TFormHandler = class(TURIHandler)
  protected
    FOnHandleURI: THandleURIEvent;

    function HandleURI(ASocket: TLHTTPServerSocket): TOutputItem; override;
    procedure SelectMultipart(AFormOutput: TFormOutput; AContentType: pchar);
  public
    property OnHandleURI: THandleURIEvent read FOnHandleURI write FOnHandleURI;
  end;

var
  EnableWriteln: Boolean = True;

implementation

uses
  sockets, lcommon {$ifdef UNIX}, lspawnfcgi{$endif};

{ Example handlers }

const
  InputBufferEmptyToWriteStatus: array[boolean] of TWriteBlockStatus =
    (wsPendingData, wsWaitingData);

procedure InternalWrite(const s: string);
begin
  if EnableWriteln then
    Writeln(s);
end;

procedure TDocumentHandler.RegisterWithEventer(AEventer: TLEventer);
begin
end;

function TCGIHandler.HandleURI(ASocket: TLHTTPServerSocket): TOutputItem;
var
  lOutput: TSimpleCGIOutput;
  lExecPath: string;
begin
  if StrLComp(ASocket.FRequestInfo.Argument, PChar(FScriptPathPrefix),
      Length(FScriptPathPrefix)) = 0 then
  begin
    lOutput := TSimpleCGIOutput.Create(ASocket);
    lOutput.FDocumentRoot := FDocumentRoot;
    lOutput.FEnvPath := FEnvPath;
    lOutput.Process.CurrentDirectory := FCGIRoot;
    lExecPath := ASocket.FRequestInfo.Argument+Length(FScriptPathPrefix);
    DoDirSeparators(lExecPath);
    lExecPath := FCGIRoot+lExecPath;
    if SeparatePath(lExecPath, lOutput.FExtraPath, faAnyFile and not faDirectory) then
    begin
      {$IF FPC_FULLVERSION < 30200}
      lOutput.Process.CommandLine := lExecPath;
      {$ELSE}
      lOutput.Process.Executable := lExecPath;
      {$ENDIF}
      lOutput.FScriptFileName := lExecPath;
      lOutput.FScriptName := Copy(lExecPath, Length(FCGIRoot),
        Length(lExecPath)-Length(FCGIRoot)+1);
      lOutput.StartRequest;
      Result := lOutput;
    end else begin
      // arti-studio: the output without a process crashed when the request was complete
      ASocket.FResponseInfo.Status := hsNotFound;
      lOutput.Free;
      Result := nil;
    end;
  end else
    Result := nil;
end;

// arti-studio: './cgi/a', 'cgi\a' and '%2Fcgi/a' do not begin with the prefix, and neither do 'CGI/a'
// where that is the same, a link to the folder, or its short name on Windows. So the system is asked
// which folder it is.
function TCGIHandler.TakesFile(const ARoot, AFileName: string): boolean;
var
  lFolder, lName: string;
  lFolderID, lPrefixID, lID: TFileID;
  lHasPrefix: boolean;
  I: integer;

  function Same(const A, B: TFileID): boolean;
  begin
    Result := (A.Number = B.Number) and (A.Device = B.Device);
  end;

begin
  Result := false;
  lFolder := ARoot+FScriptPathPrefix;
  DoDirSeparators(lFolder);
  lHasPrefix := GetFileID(lFolder, lPrefixID);
  { the prefix may end with the beginning of a name }
  I := LastDelimiter(PathDelim, lFolder);
  lName := Copy(lFolder, I+1, Length(lFolder));
  SetLength(lFolder, I);
  if not GetFileID(lFolder, lFolderID) then exit;
  for I := Length(ARoot) to Length(AFileName) do
    if (I = Length(AFileName)) or (AFileName[I] in AllowDirectorySeparators) then
    begin
      if not GetFileID(Copy(AFileName, 1, I), lID) then continue;
      if lHasPrefix and Same(lID, lPrefixID) then
        exit(true);
      if Same(lID, lFolderID)
        and ({$if defined(WINDOWS) or defined(DARWIN)}StrLIComp{$else}StrLComp{$endif}
          (pchar(AFileName)+I, pchar(lName), Length(lName)) = 0) then
        exit(true);
    end;
end;

constructor TFileHandler.Create;
begin
  inherited;

  FDirIndexList := TStringList.Create;
end;

destructor TFileHandler.Destroy;
begin
  FreeAndNil(FDirIndexList);

  inherited;
end;

procedure TFileHandler.RegisterWithEventer(AEventer: TLEventer);
var
  lHandler: TDocumentHandler;
begin
  lHandler := FDocHandlerList;
  while lHandler <> nil do
  begin
    lHandler.RegisterWithEventer(AEventer);
    lHandler := lHandler.FNext;
  end;
end;

procedure TFileHandler.SetMimeTypeFile(const AValue: string);
begin
  FMimeTypeFile:=AValue;
  InitMimeList(aValue);
end;

function TFileHandler.HandleFile(const ARequest: TDocumentRequest): TOutputItem;
var
  lFileOutput: TFileOutput;
  lReqInfo: PRequestInfo;
  lRespInfo: PResponseInfo;
  lHeaderOut: PHeaderOutInfo;
  lIndex: integer;
begin
  Result := nil;
  if ARequest.InfoValid then
  begin
    lReqInfo := @ARequest.Socket.FRequestInfo;
    lRespInfo := @ARequest.Socket.FResponseInfo;
    lHeaderOut := @ARequest.Socket.FHeaderOut;
    if not (lReqInfo^.RequestType in [hmHead, hmGet]) then
    begin
      lRespInfo^.Status := hsNotAllowed;
    end else begin
      lFileOutput := TFileOutput.Create(ARequest.Socket);
      if lFileOutput.Open(ARequest.Document) then
      begin
        lRespInfo^.Status := hsOK;
        // arti-studio: the file may have changed since it was found
        lHeaderOut^.ContentLength := lFileOutput.Size;
        lRespInfo^.LastModified := LocalTimeToGMT(FileDateToDateTime(ARequest.Info.Time));
        lIndex := -1;
        if Assigned(MimeList) then // arti-studio: there is none without MimeTypeFile
          lIndex := MimeList.IndexOf(ExtractFileExt(ARequest.Document));
        if lIndex >= 0 then
          lRespInfo^.ContentType := TStringObject(MimeList.Objects[lIndex]).Str;
        Result := lFileOutput;
        ARequest.Socket.StartResponse(lFileOutput);
      end else begin
        case lFileOutput.FOpenError of
          4: lRespInfo^.Status := hsInternalError; { too many open files }
          5: lRespInfo^.Status := hsForbidden;
        end;
        lFileOutput.Free;
      end;
    end;
  end;
end;

function TFileHandler.HandleURI(ASocket: TLHTTPServerSocket): TOutputItem;
var
  lDocRequest: TDocumentRequest;
  lHandler: TDocumentHandler;
  lTempDoc: string;
  lDirIndexFound: boolean;
  I: integer;
begin
  Result := nil;
  lDocRequest.Socket := ASocket;
  lDocRequest.URIPath := ASocket.FRequestInfo.Argument;
  lDocRequest.Document := lDocRequest.URIPath;
  DoDirSeparators(LDocRequest.Document);
  lDocRequest.Document := IncludeTrailingPathDelimiter(DocumentRoot)
    + lDocRequest.Document;
  lDocRequest.InfoValid := SeparatePath(lDocRequest.Document,lDocRequest.ExtraPath,
    faAnyFile, @lDocRequest.Info);
  if not lDocRequest.InfoValid then
    exit;
  if (lDocRequest.Info.Attr and faDirectory) <> 0 then
  begin
    lDirIndexFound := false;
    { if non-trivial ExtraPath, then it's not a pure directory request, so do
      not show default directory document }
    if lDocRequest.ExtraPath = PathDelim then
    begin
      lDocRequest.Document := IncludeTrailingPathDelimiter(lDocRequest.Document);
      for I := 0 to FDirIndexList.Count - 1 do
      begin
        lTempDoc := lDocRequest.Document + FDirIndexList.Strings[I];
        lDocRequest.InfoValid := FindFirst(lTempDoc,
          faAnyFile and not faDirectory, lDocRequest.Info) = 0;
        FindClose(lDocRequest.Info);
        if lDocRequest.InfoValid and ((lDocRequest.Info.Attr and faDirectory) = 0) then
        begin
          lDocRequest.Document := lTempDoc;
          lDirIndexFound := true;
          break;
        end;
      end;
    end;
    { requested a directory, but no source to show }
    if not lDirIndexFound then exit;
  end;
  // arti-studio: another way to write the address of a script showed its source
  if TLHTTPServer(ASocket.Creator).FileIsTaken(Self, ASocket,
      IncludeTrailingPathDelimiter(DocumentRoot), lDocRequest.Document) then
    exit;

  lHandler := FDocHandlerList;
  while lHandler <> nil do
  begin
    Result := lHandler.HandleDocument(lDocRequest);
    if Result <> nil then exit;
    if ASocket.FResponseInfo.Status <> hsOK then exit;
    lHandler := lHandler.FNext;
  end;

  { no dynamic handler, see if it's a plain file }
  Result := HandleFile(lDocRequest);
end;

procedure TFileHandler.RegisterHandler(AHandler: TDocumentHandler);
begin
  if AHandler = nil then exit;
  AHandler.FFileHandler := Self;
  AHandler.FNext := FDocHandlerList;
  FDocHandlerList := AHandler;
end;

function TPHPCGIHandler.HandleDocument(const ARequest: TDocumentRequest): TOutputItem;
var
  lOutput: TSimpleCGIOutput;
begin
  // arti-studio: where 'a.PHP' is the same file, it showed the source of the script
  if SameText(ExtractFileExt(ARequest.Document), '.php') then
  begin
    lOutput := TSimpleCGIOutput.Create(ARequest.Socket);
    lOutput.FDocumentRoot := FFileHandler.DocumentRoot;
    {$IF FPC_FULLVERSION < 30200}
    lOutput.Process.CommandLine := FAppName;
    {$ELSE}
    lOutput.Process.Executable := FAppName;
    {$ENDIF}
    lOutput.FScriptName := ARequest.URIPath;
    lOutput.FScriptFileName := ARequest.Document;
    lOutput.FExtraPath := ARequest.ExtraPath;
    lOutput.FEnvPath := FEnvPath;
    lOutput.StartRequest;
    Result := lOutput;
  end else
    Result := nil;
end;

constructor TPHPFastCGIHandler.Create;
begin
  inherited;
  FPool := TLFastCGIPool.Create;
  FPool.OnFree := @PoolFree;
  FWaitingMax := 100;
end;

destructor TPHPFastCGIHandler.Destroy;
var
  lOutput: TFastCGIOutput;
begin
  inherited;
  while FWaiting <> nil do
    RemoveWaiting(FWaiting);
  // arti-studio: the pages went on with requests that are freed here
  while FOpen <> nil do
  begin
    lOutput := FOpen;
    RemoveOpen(lOutput);
    lOutput.HandlerGone;
  end;
  FPool.Free;
end;

procedure TPHPFastCGIHandler.AddOpen(AOutput: TFastCGIOutput);
begin
  AOutput.FHandler := Self;
  AOutput.FNextOpen := FOpen;
  if FOpen <> nil then
    FOpen.FPrevOpen := AOutput;
  FOpen := AOutput;
end;

procedure TPHPFastCGIHandler.RemoveOpen(AOutput: TFastCGIOutput);
begin
  if FOpen = AOutput then
    FOpen := AOutput.FNextOpen
  else
    AOutput.FPrevOpen.FNextOpen := AOutput.FNextOpen;
  if AOutput.FNextOpen <> nil then
    AOutput.FNextOpen.FPrevOpen := AOutput.FPrevOpen;
  AOutput.FPrevOpen := nil;
  AOutput.FNextOpen := nil;
  AOutput.FHandler := nil;
end;

procedure TPHPFastCGIHandler.AddWaiting(AOutput: TFastCGIOutput);
var
  lLast: TFastCGIOutput;
begin
  AOutput.FWaitsFor := Self;
  Inc(FWaitingCount);
  if FWaiting = nil then
    FWaiting := AOutput
  else begin
    lLast := FWaiting;
    while lLast.FNextWaiting <> nil do
      lLast := lLast.FNextWaiting;
    lLast.FNextWaiting := AOutput;
  end;
end;

procedure TPHPFastCGIHandler.RemoveWaiting(AOutput: TFastCGIOutput);
var
  lPrev: TFastCGIOutput;
begin
  if FWaiting = AOutput then
    FWaiting := AOutput.FNextWaiting
  else begin
    lPrev := FWaiting;
    while lPrev.FNextWaiting <> AOutput do
      lPrev := lPrev.FNextWaiting;
    lPrev.FNextWaiting := AOutput.FNextWaiting;
  end;
  Dec(FWaitingCount);
  AOutput.FNextWaiting := nil;
  AOutput.FWaitsFor := nil;
end;

// arti-studio: a request has ended, and the one that has waited longest begins
procedure TPHPFastCGIHandler.PoolFree(Sender: TObject);
var
  lOutput: TFastCGIOutput;
  lRequest: TLFastCGIRequest;
begin
  { what begins here may end at once, and comes back }
  if FBeginning then exit;
  FBeginning := true;
  try
    while FWaiting <> nil do
    begin
      lOutput := FWaiting;
      { the visitor has gone, and the output goes soon }
      if not lOutput.Socket.Connected then
      begin
        RemoveWaiting(lOutput);
        continue;
      end;
      lRequest := FPool.BeginRequest(FCGI_RESPONDER);
      if lRequest = nil then break;
      RemoveWaiting(lOutput);
      lOutput.BeginRequest(lRequest);
    end;
  finally
    FBeginning := false;
  end;
end;

function  TPHPFastCGIHandler.GetAppEnv: string;
begin
  Result := FPool.AppEnv;
end;

function  TPHPFastCGIHandler.GetAppName: string;
begin
  Result := FPool.AppName;
end;

function  TPHPFastCGIHandler.GetHost: string;
begin
  Result := FPool.Host;
end;

function  TPHPFastCGIHandler.GetPort: integer;
begin
  Result := FPool.Port;
end;

procedure TPHPFastCGIHandler.SetAppEnv(NewEnv: string);
begin
  FPool.AppEnv := NewEnv;
end;

procedure TPHPFastCGIHandler.SetAppName(NewName: string);
begin
  FPool.AppName := NewName;
end;

procedure TPHPFastCGIHandler.SetHost(NewHost: string);
begin
  FPool.Host := NewHost;
end;

procedure TPHPFastCGIHandler.SetPort(NewPort: integer);
begin
  FPool.Port := NewPort;
end;

procedure TPHPFastCGIHandler.RegisterWithEventer(AEventer: TLEventer);
begin
  FPool.Eventer := AEventer;
end;

function TPHPFastCGIHandler.HandleDocument(const ARequest: TDocumentRequest): TOutputItem;
var
  lOutput: TFastCGIOutput;
  fcgiRequest: TLFastCGIRequest;
begin
  // arti-studio: where 'a.PHP' is the same file, it showed the source of the script
  if SameText(ExtractFileExt(ARequest.Document), '.php') then
  begin
    fcgiRequest := nil;
    if FWaiting = nil then
      fcgiRequest := FPool.BeginRequest(FCGI_RESPONDER);
    // arti-studio: who came while all connections were busy got an error. With a program that makes
    // one page at a time that was every second visitor.
    if (fcgiRequest <> nil) or (FWaitingCount < FWaitingMax) then
    begin
      lOutput := TFastCGIOutput.Create(ARequest.Socket);
      AddOpen(lOutput);
      lOutput.FDocumentRoot := FFileHandler.DocumentRoot;
      lOutput.FScriptName := ARequest.URIPath;
      lOutput.FScriptFileName := ARequest.Document;
      lOutput.FExtraPath := ARequest.ExtraPath;
      lOutput.FEnvPath := FEnvPath;
      ARequest.Socket.SetupEncoding(lOutput);
      if fcgiRequest <> nil then
      begin
        lOutput.Request := fcgiRequest;
        lOutput.StartRequest;
      end else
        AddWaiting(lOutput);
      Result := lOutput;
    end else begin
      // arti-studio: StartResponse was called here as well, which gave two responses
      ARequest.Socket.FResponseInfo.Status := hsInternalError;
      Result := nil;
    end;
  end else
    Result := nil;
end;

{ Output Items }

constructor TFileOutput.Create(ASocket: TLHTTPSocket);
begin
  inherited;
  FEof := true;
end;

destructor TFileOutput.Destroy;
begin
  inherited;

  if FFileOpen then
    Close(FFile);
end;

function TFileOutput.Open(const AFileName: string): boolean;
var
  lFileMode: byte;
begin
  {$push}{$I-}
  // arti-studio: the other files of the program were opened read-only from then on
  lFileMode := FileMode;
  FileMode := 0;
  Assign(FFile, AFileName);
  Reset(FFile,1);
  FileMode := lFileMode;
  {$pop}
  FOpenError := IOResult;
  Result := FOpenError = 0;
  // arti-studio: a file that could not be opened was closed, which raised an exception
  FFileOpen := Result;
  FEof := not Result;
end;

function TFileOutput.GetSize: int64;
begin
  Result := 0;
  if FFileOpen then
    Result := FileSize(FFile);
end;

function TFileOutput.FillBuffer: TWriteBlockStatus;
var
  lRead: integer;
begin
  if FEof then
    exit(wsDone);
  {$push}{$I-}
  BlockRead(FFile, FBuffer[FBufferPos], FBufferSize-FBufferPos, lRead);
  {$pop}
  // arti-studio: a file that cannot be read anymore is the same as one that has become shorter
  if (IOResult <> 0) or (lRead <= 0) then
    { EOF reached }
    exit(wsDone);
  Inc(FBufferPos, lRead);
  Result := wsPendingData;
end;

constructor TCGIOutput.Create(ASocket: TLHTTPSocket);
begin
  inherited;
  FOfProgram := true;
end;

destructor TCGIOutput.Destroy;
begin
  inherited;
end;

procedure TCGIOutput.AddHTTPParam(const AName: string; AParam: TLHTTPParameter);
var
  lValue: pchar;
begin
  lValue := FSocket.Parameters[AParam];
  if lValue = nil then exit;
  AddEnvironment(AName, lValue);
end;

procedure TCGIOutput.StartRequest;
var
  lServerSocket: TLHTTPServerSocket;
  lAddress: TLSocketAddress;
  lAddressSize: TSockLen;
  tempStr: string;
begin
  lServerSocket := TLHTTPServerSocket(FSocket);
  tempStr := TLHTTPServer(lServerSocket.Creator).ServerSoftware;
  if Length(tempStr) > 0 then
    AddEnvironment('SERVER_SOFTWARE', tempStr);

  AddEnvironment('GATEWAY_INTERFACE', 'CGI/1.1');
  AddEnvironment('SERVER_PROTOCOL', lServerSocket.FRequestInfo.VersionStr);
  AddEnvironment('REQUEST_METHOD', lServerSocket.FRequestInfo.Method);
  AddEnvironment('REQUEST_URI', '/'+lServerSocket.FRequestInfo.Argument);

  if Length(FExtraPath) > 0 then
  begin
    AddEnvironment('PATH_INFO', FExtraPath);
    { do not set PATH_TRANSLATED: bug in PHP }
//    AddEnvironment('PATH_TRANSLATED', DocumentRoot+FExtraPath);
  end;

  AddEnvironment('SCRIPT_NAME', FScriptName);
  AddEnvironment('SCRIPT_FILENAME', FScriptFileName);

  AddEnvironment('QUERY_STRING', lServerSocket.FRequestInfo.QueryParams);
  AddHTTPParam('CONTENT_TYPE', hpContentType);
  AddHTTPParam('CONTENT_LENGTH', hpContentLength);

  AddEnvironment('REMOTE_ADDR', FSocket.PeerAddress);
  // arti-studio: the port of the visitor, as the system gives it
  lAddressSize := sizeof(lAddress);
  if fpGetPeerName(FSocket.Handle, @lAddress, @lAddressSize) = 0 then
    AddEnvironment('REMOTE_PORT', IntToStr(ntohs(lAddress.IPv4.sin_port)));

  { used when user has authenticated in some way to server }
//  AddEnvironment('AUTH_TYPE='+...);
//  AddEnvironment('REMOTE_USER='+...);

  AddEnvironment('DOCUMENT_ROOT', FDocumentRoot);
  AddEnvironment('REDIRECT_STATUS', '200');
  AddHTTPParam('HTTP_HOST', hpHost);
  AddHTTPParam('HTTP_COOKIE', hpCookie);
  AddHTTPParam('HTTP_CONNECTION', hpConnection);
  AddHTTPParam('HTTP_REFERER', hpReferer);
  AddHTTPParam('HTTP_USER_AGENT', hpUserAgent);
  AddHTTPParam('HTTP_ACCEPT', hpAccept);
  AddEnvironment('PATH', FEnvPath);

  FParsingHeaders := true;
  FReadPos := FBufferPos;
  FParsePos := FBuffer+FReadPos;
end;

function  TCGIOutput.ParseHeaders: boolean;
var
  iEnd, lCode, lStart, lEnd: integer;
  lStatus: dword;
  lLength: int64;
  pLineEnd, pNextLine, pValue: pchar;
  lServerSocket: TLHTTPServerSocket;

  procedure AddExtraHeader;
  begin
    AppendString(lServerSocket.FHeaderOut.ExtraHeaders,
      FParsePos + ': ' + pValue + #13#10);
  end;

begin
  lServerSocket := TLHTTPServerSocket(FSocket);
  repeat
    iEnd := IndexByte(FParsePos^, @FBuffer[FReadPos]-FParsePos, 10);
    if iEnd = -1 then exit(false);
    pNextLine := FParsePos+iEnd+1;
    if (iEnd > 0) and (FParsePos[iEnd-1] = #13) then
      dec(iEnd);
    pLineEnd := FParsePos+iEnd;
    pLineEnd^ := #0;
    if pLineEnd = FParsePos then
    begin
      { empty line signals end of headers }
      FParsingHeaders := false;
      lStart := pNextLine-FBuffer;
      lEnd := FReadPos;
      FBufferPos := -1;
      FReadPos := 0;
      // arti-studio: nothing but the script says that this page is not one of hsOK
      if (FHasLocation) and not FHasStatus then
        lServerSocket.FResponseInfo.Status := hsFound;
      lServerSocket.StartResponse(Self, true);
      if FBufferPos < 0 then
      begin
        FBufferOffset := lStart;
        FBufferPos := lEnd;
      end else begin
        // arti-studio: SetupEncoding starts the buffer anew. What came together with the header
        // was lost.
        Move(FBuffer[lStart], FBuffer[FBufferPos], lEnd-lStart);
        Inc(FBufferPos, lEnd-lStart);
      end;
      exit(false);
    end;
    iEnd := IndexByte(FParsePos^, iEnd, ord(':'));
    if iEnd <= 0 then
      break;
    FParsePos[iEnd] := #0;
    // arti-studio: there may be no space after the colon
    pValue := FParsePos+iEnd+1;
    while pValue^ in [' ', #9] do
      inc(pValue);
    if StrIComp(FParsePos, 'Content-type') = 0 then
    begin
      lServerSocket.FResponseInfo.ContentType := pValue;
    end else
    if StrIComp(FParsePos, 'Location') = 0 then
    begin
      // arti-studio: other addresses than http:// were dropped, and the status of the script was
      // replaced by 301, which a browser never asks for again
      FHasLocation := true;
      { add location header as-is to response }
      AddExtraHeader;
    end else
    if StrIComp(FParsePos, 'Status') = 0 then
    begin
      { sometimes we get '<status code> space <reason>' }
      iEnd := IndexByte(pValue^, pLineEnd-pValue, ord(' '));
      if iEnd <> -1 then
        pValue[iEnd] := #0;
      Val(pValue, lStatus, lCode);
      if (lCode <> 0) or (lStatus < 200) or (lStatus > 999) then
        break;
      // arti-studio: a status that the table does not have became 200
      FHasStatus := true;
      with lServerSocket.FResponseInfo do
      begin
        Status := CodeToHTTPStatus(lStatus);
        StatusCode := 0;
        if HTTPStatusCodes[Status] <> lStatus then
          StatusCode := lStatus;
        Reason := '';
        if iEnd <> -1 then
          Reason := pValue+iEnd+1;
      end;
    end else
    if StrIComp(FParsePos, 'Content-Length') = 0 then
    begin
      Val(pValue, lLength, lCode);
      if (lCode <> 0) or (lLength < 0) then
        break;
      lServerSocket.FHeaderOut.ContentLength := lLength;
    end else
    if StrIComp(FParsePos, 'Last-Modified') = 0 then
    begin
      if not TryHTTPDateStrToDateTime(pValue,
          lServerSocket.FResponseInfo.LastModified) then
        InternalWrite('WARNING: unable to parse last-modified string from CGI script: ' + pValue);
    end else
      AddExtraHeader;
    FParsePos := pNextLine;
  until false;

  { error happened }
  lServerSocket.FResponseInfo.Status := hsInternalError;
  lServerSocket.FResponseInfo.StatusCode := 0;
  exit(true);
end;

function TCGIOutput.FillBuffer: TWriteBlockStatus;
begin
  if not FParsingHeaders then
    FReadPos := FBufferPos;
  Result := WriteCGIData;
  if FParsingHeaders then
  begin
    if ParseHeaders then
    begin
      { error while parsing }
      FEof := true;
      exit(wsDone);
    end;
  end else
    FBufferPos := FReadPos;
end;

procedure TCGIOutput.WriteCGIBlock;
begin
  // arti-studio: nobody waits for it, and the server may be gone as well
  if not FSocket.Connected then exit;
  { CGI process has output pending, we can write a block to socket }
  if FParsingHeaders then
  begin
    if (FillBuffer = wsDone) and FParsingHeaders then
    begin
      { still parsing headers ? something's wrong }
      FParsingHeaders := false;
      CGIOutputError;
      TLHTTPServerSocket(FSocket).StartResponse(Self);
    end;
  end;
  if not FParsingHeaders then
    FSocket.WriteBlock;
end;

{ TSimpleCGIOutput }

constructor TSimpleCGIOutput.Create(ASocket: TLHTTPSocket);
begin
  inherited;
  FProcess := TLProcess.Create(nil);
  FProcess.Options := FProcess.Options + [poUsePipes];
  FProcess.OnNeedInput := @CGIProcNeedInput;
  FProcess.InputEvent.OnError := @CGIProcInputError;
  FProcess.OnHasOutput := @CGIProcHasOutput;
  FProcess.OnHasStderr := @CGIProcHasStderr;
  {$ifdef UNIX}
  FProcess.OnForkEvent := @CGIProcForked;
  {$endif}
end;

destructor TSimpleCGIOutput.Destroy;
begin
  inherited;
  FProcess.Free;
end;

function TSimpleCGIOutput.WriteCGIData: TWriteBlockStatus;
var
  lRead, lSize: integer;
begin
  lSize := FBufferSize-FReadPos;
  // arti-studio: what comes after the header moves a bit, see ParseHeaders
  if FParsingHeaders then
    dec(lSize, 32);
  if lSize <= 0 then exit(wsDone);
  lRead := FProcess.ReadOutput(FBuffer[FReadPos], lSize);
  if lRead = 0 then
  begin
    // arti-studio: the event would come again and again
    FOutputWaits := false;
    FProcess.CloseOutput;
    exit(wsDone);
  end;
  if lRead < 0 then
  begin
    // arti-studio: read until there was something, and nobody else was served
    FOutputWaits := false;
    FProcess.OutputEvent.IgnoreRead := false;
    exit(wsWaitingData);
  end;
  Inc(FReadPos, lRead);
  Result := wsPendingData;
end;

procedure TSimpleCGIOutput.AddEnvironment(const AName, AValue: string);
begin
  FProcess.Environment.Add(AName+'='+AValue);
end;

procedure TSimpleCGIOutput.DoneInput;
begin
  FProcess.CloseInput;
  // arti-studio: see StartRequest
  if FProcess.ProcessID = 0 then
    TLHTTPServerSocket(FSocket).StartResponse(Self);
end;

function TSimpleCGIOutput.HandleInput(ABuffer: pchar; ASize: integer): integer;
begin
  Result := 0;
  if ASize = 0 then exit;
  // arti-studio: waited until the script had read all of it, while the script may have waited
  // until somebody reads its output
  Result := FProcess.WriteInput(ABuffer^, ASize);
  if Result < 0 then
  begin
    { the script does not want it }
    FProcess.CloseInput;
    Result := ASize;
  end else
  if Result < ASize then
  begin
    FInputPaused := true;
    FProcess.InputEvent.IgnoreWrite := false;
  end;
end;

procedure TSimpleCGIOutput.StartRequest;
begin
  inherited;

  {$ifdef WINDOWS}
  // arti-studio: no eventer can watch the pipes of a process there. The browser waited for ever.
  TLHTTPServerSocket(FSocket).FResponseInfo.Status := hsNotImplemented;
  {$else}
  FProcess.Eventer := FSocket.Eventer;
  try
    FProcess.Execute;
    FProcess.SetNonBlocking;
    { HandleInput asks for it }
    FProcess.InputEvent.IgnoreWrite := true;
  except
    // arti-studio: left the event handler, and nobody answered
    on E: Exception do
    begin
      LogError(E.Message);
      TLHTTPServerSocket(FSocket).FResponseInfo.Status := hsInternalError;
    end;
  end;
  {$endif}
end;

{$ifdef UNIX}
// arti-studio: the script had the connections of all visitors and the listening socket, and the
// other ends of its own pipes, so that its page did not end before its background processes did
procedure TSimpleCGIOutput.CGIProcForked(ASender: TObject);
begin
  CloseOtherHandles;
end;
{$endif}

procedure TSimpleCGIOutput.CGIOutputError;
var
  ServerSocket: TLHTTPServerSocket;
begin
  ServerSocket := TLHTTPServerSocket(FSocket);
  if FProcess.ExitStatus = 127 then
    ServerSocket.FResponseInfo.Status := hsNotFound
  else
    ServerSocket.FResponseInfo.Status := hsInternalError;
end;

procedure TSimpleCGIOutput.CGIProcNeedInput(AHandle: TLHandle);
begin
  FProcess.InputEvent.IgnoreWrite := true;
  ContinueInput;
end;

// arti-studio: the script has ended without reading the rest
procedure TSimpleCGIOutput.CGIProcInputError(AHandle: TLHandle; const AMessage: string);
begin
  FProcess.CloseInput;
  ContinueInput;
end;

procedure TSimpleCGIOutput.CGIProcHasOutput(AHandle: TLHandle);
begin
  EnterEvent;
  try
    FOutputWaits := true;
    WriteCGIBlock;
    // arti-studio: the event would come again and again while the browser does not read
    if FOutputWaits and not FParsingHeaders then
      FProcess.OutputEvent.IgnoreRead := true;
  finally
    EventDone;
  end;
end;

procedure TSimpleCGIOutput.CGIProcHasStderr(AHandle: TLHandle);
var
  lBuf: array[0..1023] of char;
  lRead: integer;
begin
  lRead := FProcess.ReadStderr(lBuf, sizeof(lBuf)-1);
  if lRead = 0 then
    FProcess.CloseStderr; // arti-studio: the event would come again and again
  if lRead <= 0 then exit;
  lBuf[lRead] := #0;
  if EnableWriteln then
    write(pchar(@lBuf[0]));
end;

{ TFastCGIOutput }

constructor TFastCGIOutput.Create(ASocket: TLHTTPSocket);
begin
  inherited;
end;

destructor TFastCGIOutput.Destroy;
begin
  if FWaitsFor <> nil then
    FWaitsFor.RemoveWaiting(Self);
  if FHandler <> nil then
    FHandler.RemoveOpen(Self);
  DropRequest;
  inherited;
end;

procedure TFastCGIOutput.DropRequest;
var
  lRequest: TLFastCGIRequest;
begin
  if FRequest = nil then exit;
  lRequest := FRequest;
  FRequest := nil;
  lRequest.OnInput := nil;
  lRequest.OnOutput := nil;
  lRequest.OnStderr := nil;
  lRequest.OnEndRequest := nil;
  lRequest.AbortRequest;
end;

// arti-studio: nobody answers anymore, and a part of the page must not look like the whole one. The
// connection ends, as the next request could be one for the same handler.
procedure TFastCGIOutput.HandlerGone;
begin
  EnterEvent;
  try
    DropRequest;
    if FSocket.Connected then
      FSocket.Disconnect;
  finally
    EventDone;
  end;
end;

procedure TFastCGIOutput.AddEnvironment(const AName, AValue: string);
begin
  FRequest.SendParam(AName, AValue);
end;

procedure TFastCGIOutput.CGIOutputError;
begin
  TLHTTPServerSocket(FSocket).FResponseInfo.Status := hsInternalError;
end;

procedure TFastCGIOutput.DoneInput;
begin
  FInputDone := true;
  if FRequest <> nil then
    FRequest.DoneInput;
end;

// arti-studio: after it has waited. The request of the visitor is still in the buffer.
procedure TFastCGIOutput.BeginRequest(ARequest: TLFastCGIRequest);
begin
  EnterEvent;
  try
    FRequest := ARequest;
    StartRequest;
    if FInputDone then
      FRequest.DoneInput
    else
      ContinueInput;
  finally
    EventDone;
  end;
end;

procedure TFastCGIOutput.RequestEnd(ARequest: TLFastCGIRequest);
begin
  EnterEvent;
  try
    FRequest.OnEndRequest := nil;
    FRequest.OnInput := nil;
    FRequest.OnOutput := nil;
    FRequest.OnStderr := nil;
    FRequest := nil;
    if ARequest.Failed and not FParsingHeaders then
      // arti-studio: a part of the page looked like the whole one
      FSocket.Disconnect
    else
      { trigger final write, to flush output to socket }
      WriteCGIBlock;
    // arti-studio: the browser may still be sending
    if FInputPaused then
      ContinueInput;
  finally
    EventDone;
  end;
end;

procedure TFastCGIOutput.RequestNeedInput(ARequest: TLFastCGIRequest);
begin
  ContinueInput;
end;

procedure TFastCGIOutput.RequestHasOutput(ARequest: TLFastCGIRequest);
begin
  EnterEvent;
  try
    WriteCGIBlock;
  finally
    EventDone;
  end;
end;

procedure TFastCGIOutput.RequestHasStderr(ARequest: TLFastCGIRequest);
var
  lBuf: array[0..1023] of char;
  lRead: integer;
begin
  // arti-studio: what was left stood in front of the output for ever
  repeat
    lRead := ARequest.Get(lBuf, sizeof(lBuf)-1);
    lBuf[lRead] := #0;
    if EnableWriteln then
      write(pchar(@lBuf[0]));
  until lRead = 0;
end;

function  TFastCGIOutput.HandleInput(ABuffer: pchar; ASize: integer): integer;
begin
  if FWaitsFor <> nil then
  begin
    FInputPaused := true;
    exit(0);
  end;
  // arti-studio: the program may have ended the request already
  if FRequest = nil then exit(ASize);
  Result := FRequest.SendInput(ABuffer, ASize);
  FInputPaused := Result < ASize;
end;

function  TFastCGIOutput.WriteCGIData: TWriteBlockStatus;
var
  lRead, lSize: integer;
begin
  if FRequest = nil then exit(wsDone);
  if FRequest.OutputDone then exit(wsDone);
  lSize := FBufferSize-FReadPos;
  // arti-studio: what comes after the header moves a bit, see ParseHeaders
  if FParsingHeaders then
    dec(lSize, 32);
  if lSize <= 0 then exit(wsDone);
  lRead := FRequest.Get(@FBuffer[FReadPos], lSize);
  Inc(FReadPos, lRead);
  Result := InputBufferEmptyToWriteStatus[lRead = 0];
end;

function  TFastCGIOutput.WriteBlock: TWriteBlockStatus;
begin
  if (FRequest <> nil) and FRequest.OutputPending then
  begin
    FRequest.ParseClientBuffer;
    Result := wsWaitingData;
  end else
    Result := inherited;
end;

procedure TFastCGIOutput.StartRequest;
begin
  FRequest.OnEndRequest := @RequestEnd;
  FRequest.OnInput := @RequestNeedInput;
  FRequest.OnOutput := @RequestHasOutput;
  FRequest.OnStderr := @RequestHasStderr;
  inherited;
  FRequest.DoneParams;
end;

{ TFormOutput }

constructor TFormOutput.Create(ASocket: TLHTTPSocket);
begin
  inherited;
  FRequestVars := TStringList.Create;
  FInputRest := InitStringBuffer(256);
end;

destructor TFormOutput.Destroy;
var
  I: integer;
  tmpObj: TObject;
begin
  for I := 0 to FRequestVars.Count - 1 do
  begin
    tmpObj := FRequestVars.Objects[I];
    Finalize(string(tmpObj));
    FRequestVars.Objects[I] := nil;
  end;
  FRequestVars.Free;
  FreeMem(FInputRest.Memory);
  inherited;
end;

function TFormOutput.AddVariables(Variables: pchar; ASize: integer; SepChar: char): integer;
var
  varname, sep, next: pchar;
  strName, strValue: string;
  tmpObj: TObject;
  i: integer;
begin
  if Variables = nil then
    exit(0);
  if ASize = -1 then
    ASize := StrLen(Variables);
  varname := Variables;
  repeat
    sep := varname + IndexChar(varname^, ASize, '=');
    if sep < varname then
      break;
    dec(ASize, sep-varname);
    next := sep + IndexChar(sep^, ASize, SepChar);
    if next < sep then
    begin
      next := sep + ASize;
      ASize := 0;
    end else
      dec(ASize, next+1-sep);
    if sep > varname then
    begin
      setlength(strName, sep-varname);
      move(varname[0], strName[1], sep-varname);
      setlength(strValue, next-sep-1);
      if next > sep+1 then
        move(sep[1], strValue[1], next-sep-1);
      i := FRequestVars.Add(strName);
      tmpObj := nil;
      string(tmpObj) := strValue;
      FRequestVars.Objects[i] := tmpObj;
    end;
    varname := next+1;
  until false;
  Result := ASize;
end;

procedure TFormOutput.DoneInput;
begin
  AddVariables(FInputRest.Memory, FInputRest.Pos-FInputRest.Memory, URIParamSepChar);
  ClearStringBuffer(FInputRest);
  if Assigned(FOnExtraHeaders) then
    FOnExtraHeaders(Self);
  TLHTTPServerSocket(FSocket).StartResponse(Self);
end;

function TFormOutput.HandleInputFormURL(ABuffer: pchar; ASize: integer): integer;
var
  lSize: integer;
begin
  // arti-studio: a variable that came in two parts became two wrong ones. The buffer doubles
  // its size when it is full, so that a long variable is not copied again with each part.
  lSize := ASize;
  while (lSize > 0) and (ABuffer[lSize-1] <> URIParamSepChar) do
    dec(lSize);
  if lSize > 0 then
  begin
    AppendString(FInputRest, ABuffer, lSize);
    AddVariables(FInputRest.Memory, FInputRest.Pos-FInputRest.Memory, URIParamSepChar);
    ClearStringBuffer(FInputRest);
  end;
  AppendString(FInputRest, ABuffer+lSize, ASize-lSize);
  Result := ASize;
end;

procedure TFormOutput.ParseMultipartHeader(ABuffer, ALineEnd: pchar);
var
  I: TLMultipartParameter;
  len: integer;
begin
  for I := Low(TLMultipartParameter) to High(TLMultipartParameter) do
  begin
    len := Length(MPParameterStrings[I]);
    if ABuffer+len >= ALineEnd then
      continue;
    if (ABuffer[len] = ':')
      and (StrLIComp(ABuffer, PChar(MPParameterStrings[I]), len) = 0) then
    begin
      Inc(ABuffer, len+2);
      repeat
        if ABuffer = ALineEnd then exit;
        if ABuffer^ <> ' ' then break;
        inc(ABuffer);
      until false;
      FMPParameters[I] := ABuffer;
      if I = mpContentType then
      begin
        repeat
          if ABuffer = ALineEnd then exit;
          if ABuffer = ';' then break;
          inc(ABuffer);
        until false;

      end;
      break;
    end;
  end;
end;

function TFormOutput.FindBoundary(ABuffer: pchar): pchar;
begin
  {$warning TODO}
  Result := nil;
end;

function TFormOutput.HandleInputMultipart(ABuffer: pchar; ASize: integer): integer;
var
  pos, next, endline: pchar;
begin
  pos := ABuffer;
  repeat
    case FMPState of
      msStart:
      begin
        { discard until first boundary }
        next := FindBoundary(pos);
        if next = nil then
          exit(ASize);
        FMPState := msBodypartHeader;
      end;
      msBodypartHeader:
      begin
        endline := pos + IndexChar(pos, ASize, #10);
        if endline < pos then
          exit(pos-ABuffer);
        next := endline+1;
        if (endline > pos) and ((endline-1)^ = #13) then
          dec(endline);
        endline^ := #0;
        if endline > pos then
          ParseMultipartHeader(pos, endline)
        else
          FMPState := msBodypartData;
      end;
      msBodypartData:
      begin
        { decode based on content-transfer-encoding ? }
        { CRLF before boundary, belongs to boundary, not data! }
        next := FindBoundary(ABuffer);
      end;
    else
      exit(ASize);
    end;
    dec(ASize, next-pos);
    pos := next;
  until false;
end;

function TFormOutput.HandleInputDiscard(ABuffer: pchar; ASize: integer): integer;
begin
  Result := ASize;
end;

function TFormOutput.HandleInput(ABuffer: pchar; ASize: integer): integer;
begin
  Result := FHandleInput(ABuffer, ASize);
end;

function TFormOutput.FillBuffer: TWriteBlockStatus;
begin
  Result := wsDone;
  if Assigned(FOnFillBuffer) then
    FOnFillBuffer(Self, Result);
end;

procedure TFormOutput.DeleteCookie(const AName: string; const APath: string = '/';
  const ADomain: string = '');
begin
  { cookies expire when expires is in the past, duh }
  SetCookie(AName, '', Now - 7.0, APath, ADomain);
end;

procedure TFormOutput.SetCookie(const AName, AValue: string; const AExpires: TDateTime;
  const APath: string = '/'; const ADomain: string = '');
var
  headers: PStringBuffer;
begin
  headers := @TLHTTPServerSocket(FSocket).FHeaderOut.ExtraHeaders;
  AppendString(headers^, 'Set-Cookie: ' + HTTPEncode(AName) + '=' + HTTPEncode(AValue));
  AppendString(headers^, ';path=' + APath + ';expires=' + HTTPFormatDateTime(HTTPDateFormat, AExpires));
  if Length(ADomain) > 0 then
  begin
    AppendString(headers^, ';domain=');
    AppendString(headers^, ADomain);
  end;
  AppendString(headers^, #13#10);
end;

{ TFormHandler }

procedure TFormHandler.SelectMultipart(AFormOutput: TFormOutput; AContentType: pchar);
var
  boundary, endquote: pchar;
begin
  boundary := StrScan(AContentType, '=');
  if boundary <> nil then
  begin
    Inc(boundary);
    if boundary^ = '"' then
    begin
      Inc(boundary);
      endquote := StrScan(boundary, '"');
      if endquote <> nil then
        endquote^ := #0;
    end;
  end;

  AFormOutput.FBoundary := boundary;
  AFormOutput.FHandleInput := @AFormOutput.HandleInputMultipart;
end;

function TFormHandler.HandleURI(ASocket: TLHTTPServerSocket): TOutputItem;
var
  newFormOutput: TFormOutput;
  contentType: pchar;
begin
  if not Assigned(FOnHandleURI) then
    exit(nil);

  newFormOutput := FOnHandleURI(ASocket);
  if newFormOutput = nil then
    exit(nil);

  newFormOutput.AddVariables(ASocket.FRequestInfo.QueryParams, -1, URIParamSepChar);
  newFormOutput.AddVariables(ASocket.Parameters[hpCookie], -1, CookieSepChar);
  contentType := TLHTTPServerSocket(ASocket).Parameters[hpContentType];
  // arti-studio: there is no type without a body, and it may end with '; charset=UTF-8'
  if contentType = nil then
    newFormOutput.FHandleInput := @newFormOutput.HandleInputDiscard
  else if (StrLIComp(contentType, FormURLContentType, StrLen(FormURLContentType)) = 0)
    and (contentType[StrLen(FormURLContentType)] in [#0, ';', ' ', #9]) then
    newFormOutput.FHandleInput := @newFormOutput.HandleInputFormURL
  else if StrIComp(contentType, MultipartContentType) = 0 then
    SelectMultipart(newFormOutput, contentType)
  else
    newFormOutput.FHandleInput := @newFormOutput.HandleInputDiscard;

  Result := newFormOutput;
end;

end.
