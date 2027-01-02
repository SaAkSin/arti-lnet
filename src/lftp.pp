{ lFTP CopyRight (C) 2005-2008 Ales Katona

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

  This license has been modified. See File LICENSE for more inFormation.
  Should you find these sources withOut a LICENSE File, please contact
  me at ales@chello.sk
}

unit lFTP;

{$mode objfpc}{$H+}
{$inline on}
{$macro on}
//{$define debug}

interface

uses
  Classes, lNet, lTelnet;
  
const
  DEFAULT_FTP_PORT    = 1025;

type
  TLFTP = class;
  TLFTPClient = class;

  TLFTPStatus = (fsNone, fsCon, fsUser, fsPass, fsPasv, fsPort, fsList, fsRetr,
                 fsStor, fsType, fsCWD, fsMKD, fsRMD, fsDEL, fsRNFR, fsRNTO,
                 fsSYS, fsFeat, fsPWD, fsHelp, fsQuit, fsLast);
                 
  TLFTPStatusSet = set of TLFTPStatus;
                 
  TLFTPStatusRec = record
    Status: TLFTPStatus;
    Args: array[1..2] of string;
  end;
  
  TLFTPTransferMethod = (ftActive, ftPassive);
                 
  TLFTPClientStatusEvent = procedure (aSocket: TLSocket;
                                     const aStatus: TLFTPStatus) of object;

  { TLFTPStatusStack }

  { TLFTPStatusFront }
  {$DEFINE __front_type__  :=  TLFTPStatusRec}
  {$i lcontainersh.inc}
  TLFTPStatusFront = TLFront;
  
  TLFTP = class(TLComponent, ILDirect)
   protected
    FControl: TLTelnetClient;
    FData: TLTcp;//TLTcpList;
    FSending: Boolean;
    FTransferMethod: TLFTPTransferMethod;
    FFeatureList: TStringList;
    FFeatureString: string;

    function GetConnected: Boolean; virtual;
    
    function GetTimeout: Integer;
    procedure SetTimeout(const Value: Integer);

    function GetSession: TLSession;
    procedure SetSession(const AValue: TLSession);
    procedure SetCreator(AValue: TLComponent); override;

    function GetSocketClass: TLSocketClass;
    procedure SetSocketClass(Value: TLSocketClass);
   public
    constructor Create(aOwner: TComponent); override;
    destructor Destroy; override;
    
    function Get(out aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; virtual; abstract;
    function GetMessage(out msg: string; aSocket: TLSocket = nil): Integer; virtual; abstract;
    
    function Send(const aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; virtual; abstract;
    function SendMessage(const msg: string; aSocket: TLSocket = nil): Integer; virtual; abstract;
    
   public
    property Connected: Boolean read GetConnected;
    property Timeout: Integer read GetTimeout write SetTimeout;
    property SocketClass: TLSocketClass read GetSocketClass write SetSocketClass;
    property ControlConnection: TLTelnetClient read FControl;
    property DataConnection: TLTCP read FData;
    property TransferMethod: TLFTPTransferMethod read FTransferMethod write FTransferMethod default ftPassive;
    property Session: TLSession read GetSession write SetSession;
    property FeatureList: TStringList read FFeatureList;
  end;

  { TLFTPTelnetClient }
  
  TLFTPTelnetClient = class(TLTelnetClient)
   protected
    procedure React(const Operation, Command: Char); override;
  end;

  { TLFTPClient }

  TLFTPClient = class(TLFTP, ILClient)
   protected
    FStatus: TLFTPStatusFront;
    FCommandFront: TLFTPStatusFront;
    FStoreFile: TFileStream;
    FExpectedBinary: Boolean;
    FPipeLine: Boolean;
    FPassword: string;
    FPWD: string;
    FStatusFlags: array[TLFTPStatus] of Boolean;

    FOnError: TLSocketErrorEvent;
    FOnReceive: TLSocketEvent;
    FOnSent: TLSocketProgressEvent;
    FOnControl: TLSocketEvent;
    FOnConnect: TLSocketEvent;
    FOnSuccess: TLFTPClientStatusEvent;
    FOnFailure: TLFTPClientStatusEvent;

    FChunkSize: Word;
    FLastPort: Word;
    FStartPort: Word;
    FStatusSet: TLFTPStatusSet;
    FSL: TStringList; // for evaluation, I want to prevent constant create/free
    FInput: string;       // arti-studio: an answer line that is not whole yet
    FDropInput: Boolean;  // arti-studio: what comes after the line that is being looked at does not count
    FMultiCode: string;   // arti-studio: of an answer with several lines, as long as it lasts
    FDataFirst: Boolean;  // arti-studio: the server has sent a file or list, but not all of it has been read
    FDataFailed: Boolean; // arti-studio: an error has ended the data connection of this transfer
    FDataComes: Boolean;  // arti-studio: the server has said that it opens the data connection
    FAlone: Boolean;      // arti-studio: nothing goes out behind the last command before its answer, see CanContinue
    FGone: PBoolean;      // arti-studio: set when this is freed in an event
    procedure OnRe(aSocket: TLSocket);
    procedure OnDs(aSocket: TLSocket);
    procedure OnSe(aSocket: TLSocket);
    procedure OnEr(const msg: string; aSocket: TLSocket);
    procedure OnDataCo(aSocket: TLSocket);

    procedure OnControlEr(const msg: string; aSocket: TLSocket);
    procedure OnControlRe(aSocket: TLSocket);
    procedure OnControlCo(aSocket: TLSocket);
    procedure OnControlDs(aSocket: TLSocket);

    procedure StopSending;

    procedure ClearStatusFlags;

    function GetCurrentStatus: TLFTPStatus;
    function GetTransfer: Boolean;

    function GetEcho: Boolean;
    procedure SetEcho(const Value: Boolean);

    procedure ParsePWD(const s: string);

    function GetConnected: Boolean; override;

    function GetBinary: Boolean;
    procedure SetBinary(const Value: Boolean);

    function CanContinue(const aStatus: TLFTPStatus; const Arg1, Arg2: string): Boolean;

    function CleanInput(var s: string): Integer;

    procedure SetStartPor(const Value: Word);

    procedure EvaluateFeatures;
    procedure EvaluateInput(const s: string);
    procedure EvaluateAnswer(const Ans: string);
    function Eventize(const aStatus: TLFTPStatus; const Res: Boolean): Boolean;

    function DataReady: Boolean;
    function DataWaits: Boolean;

    function PasvPort: Boolean;

    function User(const aUserName: string): Boolean;
    function Password(const aPassword: string): Boolean;

    procedure SendChunk(const Event: Boolean);

    procedure ExecuteFrontCommand;
   public
    constructor Create(aOwner: TComponent); override;
    destructor Destroy; override;

    function Get(out aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; override;
    function GetMessage(out msg: string; aSocket: TLSocket = nil): Integer; override;
    
    function Send(const aData; const aSize: Integer; aSocket: TLSocket = nil): Integer; override;
    function SendMessage(const msg: string; aSocket: TLSocket = nil): Integer; override;

    function Connect(const aHost: string; const aPort: Word = 21; const AIntf: string = LADDR_ANY): Boolean; virtual; overload;
    function Connect: Boolean; virtual; overload;
    
    function Authenticate(const aUsername, aPassword: string): Boolean;
    
    function GetData(out aData; const aSize: Integer): Integer;
    function GetDataMessage: string;
    
    function Retrieve(const FileName: string): Boolean;
    function Put(const FileName: string): Boolean; virtual; // because of LCLsocket
    
    function ChangeDirectory(const DestPath: string): Boolean;
    function MakeDirectory(const DirName: string): Boolean;
    function RemoveDirectory(const DirName: string): Boolean;
    
    function DeleteFile(const FileName: string): Boolean;
    function Rename(const FromName, ToName: string): Boolean;
   public
    procedure List(const FileName: string = '');
    procedure Nlst(const FileName: string = '');
    procedure SystemInfo;
    procedure ListFeatures;
    procedure PresentWorkingDirectory;
    procedure Help(const Arg: string);
    // Kiewitz
    procedure Quit;

    procedure Disconnect(const Forced: Boolean = False); override;
    
    procedure CallAction; override;
   public
    property StatusSet: TLFTPStatusSet read FStatusSet write FStatusSet;
    property ChunkSize: Word read FChunkSize write FChunkSize;
    property Binary: Boolean read GetBinary write SetBinary;
    property PipeLine: Boolean read FPipeLine write FPipeLine;
    property Echo: Boolean read GetEcho write SetEcho;
    property StartPort: Word read FStartPort write FStartPort default DEFAULT_FTP_PORT;
    property Transfer: Boolean read GetTransfer;
    property CurrentStatus: TLFTPStatus read GetCurrentStatus;
    property PresentWorkingDirectoryString: string read FPWD;

    property OnError: TLSocketErrorEvent read FOnError write FOnError;
    property OnConnect: TLSocketEvent read FOnConnect write FOnConnect;
    property OnSent: TLSocketProgressEvent read FOnSent write FOnSent;
    property OnReceive: TLSocketEvent read FOnReceive write FOnReceive;
    property OnControl: TLSocketEvent read FOnControl write FOnControl;
    property OnSuccess: TLFTPClientStatusEvent read FOnSuccess write FOnSuccess;
    property OnFailure: TLFTPClientStatusEvent read FOnFailure write FOnFailure;
  end;
  
  function FTPStatusToStr(const aStatus: TLFTPStatus): string;
  
implementation

uses
  SysUtils, Math, lCommon;

const
  FLE             = #13#10;
  MAX_ANSWER      = 8192;  // arti-studio: for one line
  MAX_FEATURES    = 65536;
  MAX_TRIES       = 100;   // arti-studio: for a port that is free
  USE_NLST        = 'NLST'; // arti-studio: in the queue, as both kinds of a list are fsList

  EMPTY_REC: TLFTPStatusRec = (Status: fsNone; Args: ('', ''));

  FTPStatusStr: array[TLFTPStatus] of string = ('None', 'Connect', 'Authenticate', 'Password',
                                                'Passive', 'Active', 'List', 'Retrieve',
                                                'Store', 'Type', 'CWD', 'MKDIR',
                                                'RMDIR', 'Delete', 'RenameFrom',
                                                'RenameTo', 'System', 'Features',
                                                'PWD', 'HELP', 'QUIT', 'LAST');

procedure Writedbg(const ar: array of const);
{$ifdef debug}
var
  i: Integer;
begin
  if High(ar) >= 0 then
    for i := 0 to High(ar) do
      case ar[i].vtype of
        vtInteger: Write(ar[i].vinteger);
        vtString: Write(ar[i].vstring^);
        vtAnsiString: Write(AnsiString(ar[i].vpointer));
        vtBoolean: Write(ar[i].vboolean);
        vtChar: Write(ar[i].vchar);
        vtExtended: Write(Extended(ar[i].vpointer^));
      end;
  Writeln;
end;
{$else}
begin
end;
{$endif}

function MakeStatusRec(const aStatus: TLFTPStatus; const Arg1, Arg2: string): TLFTPStatusRec;
begin
  Result.Status := aStatus;
  Result.Args[1] := Arg1;
  Result.Args[2] := Arg2;
end;

function FTPStatusToStr(const aStatus: TLFTPStatus): string;
begin
  Result := FTPStatusStr[aStatus];
end;

// arti-studio: what comes after a line end would be a command of its own
procedure CheckArgument(const s: string);
begin
  if (Pos(#13, s) > 0) or (Pos(#10, s) > 0) then
    raise Exception.Create('An argument of an FTP command has a line end');
end;

{$i lcontainers.inc}

{ TLFTP }

function TLFTP.GetSession: TLSession;
begin
  Result := FControl.Session;
end;

procedure TLFTP.SetSession(const AValue: TLSession);
begin
  FControl.Session := aValue;
  FData.Session := aValue;
end;

procedure TLFTP.SetCreator(AValue: TLComponent);
begin
  inherited SetCreator(AValue);
  
  FControl.Creator := AValue;
  FData.Creator := AValue;
end;

function TLFTP.GetConnected: Boolean;
begin
  Result := FControl.Connected;
end;

function TLFTP.GetTimeout: Integer;
begin
  Result := FControl.Timeout;
end;

procedure TLFTP.SetTimeout(const Value: Integer);
begin
  FControl.Timeout := Value;
  FData.Timeout := Value;
end;

function TLFTP.GetSocketClass: TLSocketClass;
begin
  Result := FControl.SocketClass;
end;

procedure TLFTP.SetSocketClass(Value: TLSocketClass);
begin
  FControl.SocketClass := Value;
  FData.SocketClass := Value;
end;

constructor TLFTP.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);

  FHost := '';
  FPort := 21;

  FControl := TLFTPTelnetClient.Create(nil);
  FControl.Creator := Self;

  FData := TLTcp.Create(nil);
  FData.Creator := Self;
  FData.SocketClass := TLSocket;

  FTransferMethod  :=  ftPassive; // let's be modern

  FFeatureList := TStringList.Create;
end;

destructor TLFTP.Destroy;
begin
  FControl.Free;
  FData.Free;
  FFeatureList.Free;

  inherited Destroy;
end;

{ TLFTPTelnetClient }

procedure TLFTPTelnetClient.React(const Operation, Command: Char);
begin
  // don't do a FUCK since they broke Telnet in FTP as per-usual
end;

{ TLFTPClient }

constructor TLFTPClient.Create(aOwner: TComponent);
const
  DEFAULT_CHUNK = 8192;
begin
  inherited Create(aOwner);

  FControl.OnReceive := @OnControlRe;
  FControl.OnConnect := @OnControlCo;
  FControl.OnError := @OnControlEr;
  FControl.OnDisconnect := @OnControlDs;

  FData.OnReceive := @OnRe;
  FData.OnDisconnect := @OnDs;
  FData.OnCanSend := @OnSe;
  FData.OnError := @OnEr;
  FData.OnConnect := @OnDataCo;
  FData.OnAccept := @OnDataCo;

  FStatusSet := [fsNone..fsLast]; // full Event set
  FPassWord := '';
  FChunkSize := DEFAULT_CHUNK;
  FStartPort := DEFAULT_FTP_PORT;
  FSL := TStringList.Create;
  FLastPort := FStartPort;

  ClearStatusFlags;

  FStatus := TLFTPStatusFront.Create(EMPTY_REC);
  FCommandFront := TLFTPStatusFront.Create(EMPTY_REC);
  
  FStoreFile := nil;
end;

destructor TLFTPClient.Destroy;
begin
  if Assigned(FGone) then
    FGone^ := True;
  // arti-studio: closing the connections may still report an error, which needs what goes now
  FControl.OnError := nil;
  FControl.OnDisconnect := nil;
  FData.OnError := nil;
  FData.OnDisconnect := nil;
  Disconnect(True);
  FSL.Free;
  FStatus.Free;
  FCommandFront.Free;
  if Assigned(FStoreFile) then
    FreeAndNil(FStoreFile);
  inherited Destroy;
end;

procedure TLFTPClient.OnRe(aSocket: TLSocket);
begin
  if Assigned(FData.Iterator) and (aSocket <> FData.Iterator) then
    Exit; // arti-studio: as in OnDs, or a text of the file before would get into this one

  if Assigned(FOnReceive) then
    FOnReceive(aSocket);
end;

procedure TLFTPClient.OnDs(aSocket: TLSocket);
begin
  Writedbg(['Disconnected']);
  if aSocket <> FData.Iterator then
    Exit; // arti-studio: of the transfer before, which has nothing to do with the file of this one

  StopSending;
  if FDataFirst then begin
    FDataFirst := False;
    Eventize(FStatus.First.Status, True);
  end;
end;

// arti-studio: the server may have asked for the file before
procedure TLFTPClient.OnDataCo(aSocket: TLSocket);
begin
  if Connected and FSending and DataReady then
    SendChunk(False);
end;

procedure TLFTPClient.OnSe(aSocket: TLSocket);
begin
  if Connected and FSending and DataReady then
    SendChunk(True);
end;

procedure TLFTPClient.OnEr(const msg: string; aSocket: TLSocket);
begin
  if Assigned(aSocket) and (aSocket = FData.Iterator) then begin
    FDataFailed := True;
    StopSending;
    if FDataFirst then begin
      FDataFirst := False;
      if not Eventize(FStatus.First.Status, False) then
        Exit;
    end;
  end;

  if Assigned(FOnError) then
    FOnError(msg, aSocket);
end;

procedure TLFTPClient.OnControlEr(const msg: string; aSocket: TLSocket);
var
  Gone: Boolean = False;
  Outer: PBoolean;
  Failed: TLFTPStatusFront;
begin
  StopSending;
  FDataFirst := False;
  ClearStatusFlags;

  // arti-studio: taken away first, so that what the program does in an event, as connecting again, counts
  Failed := FStatus;
  FStatus := TLFTPStatusFront.Create(EMPTY_REC);
  Outer := FGone;
  FGone := @Gone;
  try
    while not Gone and Assigned(FOnFailure) and not Failed.Empty do
      FOnFailure(aSocket, Failed.Remove.Status);
    if not Gone and Assigned(FOnError) then
      FOnError(msg, aSocket);
  finally
    Failed.Free;
    if not Gone then
      FGone := Outer
    else if Assigned(Outer) then
      Outer^ := True;
  end;
end;

procedure TLFTPClient.OnControlRe(aSocket: TLSocket);
begin
  if Assigned(FOnControl) then
    FOnControl(aSocket);
end;

procedure TLFTPClient.OnControlCo(aSocket: TLSocket);
begin
  if Assigned(FOnConnect) then
    FOnConnect(aSocket);
end;

// arti-studio: for what has gone out comes no answer any more. Only the rest of a file that the server has sent still
// comes, and OnDs goes on.
procedure TLFTPClient.OnControlDs(aSocket: TLSocket);
begin
  if not FDataFirst then
    OnControlEr('Connection lost', aSocket)
  else if Assigned(FOnError) then
    FOnError('Connection lost', aSocket);
end;

procedure TLFTPClient.StopSending;
begin
  FSending := False;

  if Assigned(FStoreFile) then
    FreeAndNil(FStoreFile);
end;

procedure TLFTPClient.ClearStatusFlags;
var
  s: TLFTPStatus;
begin
  for s := fsNone to fsLast do
    FStatusFlags[s] := False;
end;

function TLFTPClient.GetCurrentStatus: TLFTPStatus;
begin
  Result := FStatus.First.Status;
end;

function TLFTPClient.GetTransfer: Boolean;
begin
  Result := FData.Connected;
end;

function TLFTPClient.GetEcho: Boolean;
begin
  Result := FControl.OptionIsSet(TS_ECHO);
end;

function TLFTPClient.GetConnected: Boolean;
begin
  Result := FStatusFlags[fsCon] and inherited;
end;

function TLFTPClient.GetBinary: Boolean;
begin
  Result := FStatusFlags[fsType];
end;

function TLFTPClient.CanContinue(const aStatus: TLFTPStatus; const Arg1,
  Arg2: string): Boolean;
begin
  CheckArgument(Arg1);
  CheckArgument(Arg2);

  // arti-studio: also with PipeLine, a transfer has the data connection and the file for itself, and the password comes
  // right after USER. And no command overtakes another one that waits.
  Result := FStatus.Empty or (FPipeLine and not FAlone and FCommandFront.Empty);
  if Result then
    FAlone := aStatus in [fsUser, fsList, fsRetr, fsStor]
  else
    FCommandFront.Insert(MakeStatusRec(aStatus, Arg1, Arg2));
end;

// arti-studio: there is a data connection that can send
function TLFTPClient.DataReady: Boolean;
begin
  Result := Assigned(FData.Iterator) and (FData.Iterator.ConnectionStatus = scConnected)
        and not (ssServerSocket in FData.Iterator.SocketState);
end;

{ arti-studio: the program reads what has come, and there may be more. The server closes the data connection after
  the last byte, and OnDs will know. A program that reads in another way than in OnReceive must not wait for that.
  In active mode the connection of the server may still wait to be accepted, unless it has never said that it opens one. }
function TLFTPClient.DataWaits: Boolean;
var
  Event: TLSocketEvent;
begin
  Event := FData.OnDisconnect;
  Result := Assigned(FOnReceive) and (TMethod(Event).Data = Pointer(Self)) and Assigned(FData.Iterator)
        and (FData.Iterator.ConnectionStatus in [scConnecting, scConnected])
        and (FDataComes or not (ssServerSocket in FData.Iterator.SocketState));
end;

function TLFTPClient.CleanInput(var s: string): Integer;
var
  i: Integer;
begin
  EvaluateInput(s); // arti-studio: an event may free the client, so nothing of it is used after this

  s := StringReplace(s, FLE, LineEnding, [rfReplaceAll]);
  i := Pos('PASS', s);
  if i > 0 then
    s := Copy(s, 1, i-1) + 'PASS';
  Result := Length(s);
end;

procedure TLFTPClient.SetStartPor(const Value: Word);
begin
  FStartPort := Value;
  if Value > FLastPort then
    FLastPort := Value;
end;

procedure TLFTPClient.EvaluateFeatures;
var
  i: Integer;
begin
  FFeatureList.Clear;
  if Length(FFeatureString) = 0 then
    Exit;

  FFeatureList.Text := FFeatureString;
  FFeatureString := '';
  FFeatureList.Delete(0);

  i := 0;
  while i < FFeatureList.Count do begin
    if (Length(Trim(FFeatureList[i])) = 0)
    or (FFeatureList[i][1] <> ' ') then begin
      FFeatureList.Delete(i);
      Continue;
    end;

    FFeatureList[i] := Trim(FFeatureList[i]);

    Inc(i);
  end;
end;

procedure TLFTPClient.SetEcho(const Value: Boolean);
begin
  if Value then
    FControl.SetOption(TS_ECHO)
  else
    FControl.UnSetOption(TS_ECHO);
end;

procedure TLFTPClient.ParsePWD(const s: string);
var
  i: Integer;
begin
  FPWD := '';
  i := Pos('"', s);
  if i = 0 then
    Exit;

  while i < Length(s) do begin
    Inc(i);
    if s[i] = '"' then begin // arti-studio: two are one of the name, and the text after it can have some as well
      if (i = Length(s)) or (s[i + 1] <> '"') then
        Exit;
      Inc(i);
    end;
    FPWD := FPWD + s[i];
  end;
end;

procedure TLFTPClient.SetBinary(const Value: Boolean);
const
  TypeBool: array[Boolean] of string = ('A', 'I');
begin
  if CanContinue(fsType, BoolToStr(Value), '') then begin
    FExpectedBinary := Value;
    FStatus.Insert(MakeStatusRec(fsType, '', ''));
    FControl.SendMessage('TYPE ' + TypeBool[Value] + FLE);
  end;
end;

// arti-studio: an answer comes in pieces of any size. What is not a whole line yet waits for the next piece.
procedure TLFTPClient.EvaluateInput(const s: string);
var
  i, Start: Integer;
  Lines, Line: string;
  Gone: Boolean = False;
  Outer: PBoolean;
begin
  Lines := FInput + s;
  Start := 1;
  FInput := '';
  FDropInput := False;
  Outer := FGone;
  FGone := @Gone;
  try
    for i := 1 to Length(Lines) do
      if Lines[i] in [#13, #10] then begin
        Line := Copy(Lines, Start, i - Start);
        Start := i + 1;
        if Length(Line) > 0 then
          EvaluateAnswer(Line);
        if Gone or FDropInput then
          Exit;
      end;
  finally
    if not Gone then begin
      FGone := Outer;
      if not FDropInput then
        FInput := Copy(Lines, Start, Length(Lines));
    end else if Assigned(Outer) then
      Outer^ := True;
  end;

  if Length(FInput) > MAX_ANSWER then begin
    FInput := '';
    if Assigned(FControl.Connection.Iterator) then
      FControl.Connection.Iterator.Disconnect(True);
    OnControlEr('The answer of the server has no end', FControl.Connection.Iterator);
  end;
end;

// arti-studio: False when the program has freed this in the event
function TLFTPClient.Eventize(const aStatus: TLFTPStatus; const Res: Boolean): Boolean;
var
  Gone: Boolean = False;
  Outer: PBoolean;
begin
  FStatus.Remove;
  Outer := FGone;
  FGone := @Gone;
  try
    if Res then begin
      if Assigned(FOnSuccess) and (aStatus in FStatusSet) then
        FOnSuccess(FData.Iterator, aStatus);
    end else begin
      if Assigned(FOnFailure) and (aStatus in FStatusSet) then
        FOnFailure(FData.Iterator, aStatus);
    end;
    if not Gone and FStatus.Empty and not FCommandFront.Empty then
      ExecuteFrontCommand;
  finally
    if not Gone then
      FGone := Outer
    else if Assigned(Outer) then
      Outer^ := True;
  end;
  Result := not Gone;
end;

procedure TLFTPClient.EvaluateAnswer(const Ans: string);

  function GetNum: Integer;
  begin
    Result := -1;
    if (Length(Ans) >= 3)
    and (Ans[1] in ['0'..'9'])
    and (Ans[2] in ['0'..'9'])
    and (Ans[3] in ['0'..'9']) then
      Result := StrToInt(Copy(Ans, 1, 3));
  end;

  // arti-studio: 0 when there are no six numbers that are an address and a port
  function GetPort(out aIP: string): Word;
  var
    i, n: Integer;
    Value: Integer = -1;
    Numbers: array[1..6] of Integer;
  begin
    Result := 0;
    aIP := '';
    n := 0;
    for i := 5 to Length(Ans) + 1 do
      if (i <= Length(Ans)) and (Ans[i] in ['0'..'9']) then
        Value := Min(Max(Value, 0) * 10 + Ord(Ans[i]) - Ord('0'), 256)
      else begin
        if (Value >= 0) and (Value <= 255) then begin
          Inc(n);
          Numbers[n] := Value;
        end else
          n := 0;
        if n = 6 then begin
          aIP := Format('%d.%d.%d.%d', [Numbers[1], Numbers[2], Numbers[3], Numbers[4]]);
          Exit(Numbers[5] * 256 + Numbers[6]);
        end;
        if (i > Length(Ans)) or (Ans[i] <> ',') then
          n := 0;
        Value := -1;
      end;
  end;

  procedure ParsePortIP;
  var
    aIP: string;
    aPort: Word;
  begin
    FStatus.Remove;
    aPort := GetPort(aIP);
    // arti-studio: the address is the one of the server itself. With another one it could send this computer, and
    // the file, to a third one. And behind a router many give one that is not theirs.
    if Assigned(FControl.Connection.Iterator) and (FControl.Connection.Iterator.SocketNet = LAF_INET) then
      aIP := FControl.Connection.Iterator.PeerAddress;
    Writedbg(['Server PASV addr/port - ', aIP, ' : ', aPort]);
    if aPort = 0 then
      OnEr('The server has not said where its data connection is', FData.Iterator)
    else if FData.Connect(aIP, aPort) then begin
      Writedbg(['Connected after PASV']);
      // Short delay for Windows CE, had aborted connection errors w/o it
      //Sleep(50);
    end;
  end;
  
  procedure SendFile;
  begin
    // arti-studio: once, and there is no file when its data connection has failed
    if FSending or not Assigned(FStoreFile) then
      Exit;
    FStoreFile.Position := 0;
    FSending := True;
    if DataReady then // arti-studio: or OnDataCo
      SendChunk(False);
  end;

  // arti-studio: the end of a file or list that the server has sent
  procedure Received;
  begin
    if DataWaits and not FDataFailed then
      FDataFirst := True // OnDs goes on
    else
      Eventize(FStatus.First.Status, not FDataFailed); // arti-studio: a part of the file has never come
  end;
  
  function ValidResponse(const Answer: string): Boolean; inline;
  begin
    Result := (Length(Ans) >= 3) and
            (Ans[1] in ['1'..'5']) and
            (Ans[2] in ['0'..'9']) and
            (Ans[3] in ['0'..'9']);
            
    if Result then
      Result := (Length(Ans) = 3) or ((Length(Ans) > 3) and (Ans[4] = ' '));
  end;

  // arti-studio: the lines between the first and the last may begin with any number
  function IsLast: Boolean;
  begin
    if Length(FMultiCode) = 0 then begin
      Result := (GetNum < 0) or (Length(Ans) = 3) or (Ans[4] <> '-');
      if not Result then
        FMultiCode := Copy(Ans, 1, 3);
    end else begin
      Result := (Copy(Ans, 1, 3) = FMultiCode) and ((Length(Ans) = 3) or (Ans[4] = ' '));
      if Result then
        FMultiCode := '';
    end;
  end;
  
var
  x: Integer;
begin
  x := GetNum;
  Writedbg(['WOULD EVAL: ', FTPStatusStr[FStatus.First.Status], ' with value: ',
            x, ' from "', Ans, '"']);
  if (FStatus.First.Status = fsFeat) and (Length(FFeatureString) < MAX_FEATURES) then
    FFeatureString := FFeatureString + Ans + FLE; // we need to parse this later

  if not IsLast then
    Exit;

  // arti-studio: nothing goes out behind a transfer, so this answers no command. It only ends the transfer when the
  // program has closed the data connection itself, as there is no OnDs then.
  if FDataFirst then begin
    if ValidResponse(Ans) and not DataWaits then begin
      FDataFirst := False;
      Eventize(FStatus.First.Status, True);
    end;
    Exit;
  end;

  if ValidResponse(Ans) then
    if not FStatus.Empty then begin
      Writedbg(['EVAL: ', FTPStatusStr[FStatus.First.Status], ' with value: ', x]);
      case FStatus.First.Status of
        fsCon  : case x of
                   220:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsUser : case x of
                   230:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   331,
                   332:
                     begin
                       FStatus.Remove;
                       Password(FPassword);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
                 
        fsPass : case x of
                   230:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsPasv : case x of
                   227: ParsePortIP;
                 else
                   FStatus.Remove; // arti-studio: the transfer will fail as well, and say so
                 end;

        fsPort : case x of
                   200:
                     begin
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsType : case x of
                   200:
                     begin
                       FStatusFlags[FStatus.First.Status] := FExpectedBinary;
                       Writedbg(['Binary mode: ', FExpectedBinary]);
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsRetr : case x of
                   125, 150: FDataComes := True;
                   226, 250: Received;
                   else
                     begin
                       FData.Disconnect(True);  // break on purpose, otherwise we get invalidated ugly
                       Writedbg(['Disconnecting data connection']);
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsStor : case x of
                   125, 150: SendFile;
                   
                   226, 250:
                     begin
                       StopSending;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       StopSending;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsCWD  : case x of
                   200, 250:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsPWD  : case x of
                   257:
                     begin
                       ParsePWD(Ans);
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsHelp  : case x of
                   211, 214:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;

        fsList : case x of
                   125, 150: FDataComes := True;
                   226, 250: Received;
                   else
                     begin
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
                 
        fsMKD  : case x of
                   250, 257:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
                 
        fsRMD,
        fsDEL  : case x of
                   250:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
                 
        fsRNFR : case x of
                   350:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
                 
        fsRNTO : case x of
                   250:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
        fsFeat : case x of
                   200..299:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       EvaluateFeatures;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FFeatureString := '';
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
        fsSYS  : case x of
                   200..299:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       FStatusFlags[FStatus.First.Status] := False;
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
        fsQUIT : case x of
                   221:
                     begin
                       FStatusFlags[FStatus.First.Status] := True;
                       Eventize(FStatus.First.Status, True);
                     end;
                   else
                     begin
                       Eventize(FStatus.First.Status, False);
                     end;
                 end;
      end;
    end;
end;

// arti-studio: False when the program has freed this in the event of an error, or has connected again
function TLFTPClient.PasvPort: Boolean;
var
  Drop: Boolean;
  Gone: Boolean = False;
  Outer: PBoolean;

  function StringPair(const aPort: Word): string;
  begin
    Result := IntToStr(aPort div 256);
    Result := Result + ',' + IntToStr(aPort mod 256);
  end;
  
  function StringIP: string;
  begin
    Result := '';
    if Assigned(FControl.Connection.Iterator) then
      Result := StringReplace(FControl.Connection.Iterator.LocalAddress, '.', ',',
                            [rfReplaceAll]) + ',';
  end;

  procedure NextPort;
  begin
    if FLastPort < 65535 then
      Inc(FLastPort)
    else
      FLastPort := FStartPort;
  end;

  { arti-studio: another program can have the port, and would get the file. Only the last try tells its error.
    After an upload, the system holds the port for a minute. ReuseAddress gives it back, on Linux only when it was set
    before as well, and never where somebody listens. On macOS that could happen, so it is for the last try there. }
  function ListenSomewhere: Boolean;
  var
    i: Integer;
    Temp: TLSocketErrorEvent;
  begin
    Result := False;
    Temp := FData.OnError;
    FData.OnError := nil;
    FData.ReuseAddress := {$ifdef LINUX}True{$else}False{$endif};
    FData.ExclusiveAddress := True;
    try
      for i := 2 to MAX_TRIES do begin
        Result := FData.Listen(FLastPort);
        if Result then
          Exit;
        NextPort;
      end;
    finally
      FData.OnError := Temp;
    end;
    {$ifdef UNIX}
    FData.ReuseAddress := True;
    {$endif}
    Result := FData.Listen(FLastPort);
  end;
  
begin
  Outer := FGone;
  FGone := @Gone;
  Drop := FDropInput;
  FDropInput := False;
  try
    // arti-studio: the one of the last transfer may still be there, and its end would be taken for the one of this
    FData.Disconnect(True);
    FDataComes := False;
    FDataFailed := False;
    if Gone or FDropInput then
      Exit;

    if FTransferMethod = ftActive then begin
      Writedbg(['Sent PORT']);
      if not ListenSomewhere then
        Exit; // arti-studio: the server has no port to connect to, so the transfer fails
      FStatus.Insert(MakeStatusRec(fsPort, '', ''));
      FControl.SendMessage('PORT ' + StringIP + StringPair(FLastPort) + FLE);
      if not Gone then
        NextPort;
    end else begin
      Writedbg(['Sent PASV']);
      FStatus.Insert(MakeStatusRec(fsPasv, '', ''));
      FControl.SendMessage('PASV' + FLE);
    end;
  finally
    Result := not Gone and not FDropInput;
    if not Gone then begin
      FGone := Outer;
      FDropInput := FDropInput or Drop;
    end else if Assigned(Outer) then
      Outer^ := True;
  end;
end;

function TLFTPClient.User(const aUserName: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsUser, aUserName, '') then begin
    FStatus.Insert(MakeStatusRec(fsUser, '', ''));
    FControl.SendMessage('USER ' + aUserName + FLE);
    Result := True;
  end;
end;

function TLFTPClient.Password(const aPassword: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsPass, aPassword, '') then begin
    FStatus.Insert(MakeStatusRec(fsPass, '', ''));
    FControl.SendMessage('PASS ' + aPassword + FLE);
    Result := True;
  end;
end;

procedure TLFTPClient.SendChunk(const Event: Boolean);
var
  Buf: array[0..65535] of Byte;
  n: Integer;
  Sent: Integer;
  Gone: Boolean = False;
  Outer: PBoolean;
begin
  Outer := FGone;
  FGone := @Gone;
  try
    repeat
      n := FStoreFile.Read(Buf, FChunkSize);
      if n > 0 then begin
        Sent := FData.Send(Buf, n);
        if Gone or not FSending then // arti-studio: an error, or the program has stopped it in an event
          Exit;
        if Sent < n then
          FStoreFile.Position := FStoreFile.Position - (n - Sent); // so it's tried next time
        if Event and Assigned(FOnSent) and (Sent > 0) then
          FOnSent(FData.Iterator, Sent);
      end else begin
        Sent := 0;
        if Assigned(FOnSent) then
          FOnSent(FData.Iterator, 0);
        if Gone or not FSending then
          Exit;
        StopSending;
        // arti-studio: in passive mode it stays in FData, which closes it with the next transfer at the latest
        if FTransferMethod = ftActive then
          FData.Disconnect(False)
        else if Assigned(FData.Iterator) then
          FData.Iterator.Disconnect(False);
      end;
    until Gone or not FSending or (Sent = 0);
  finally
    if not Gone then
      FGone := Outer
    else if Assigned(Outer) then
      Outer^ := True;
  end;
end;

procedure TLFTPClient.ExecuteFrontCommand;

  // arti-studio: for a file that has gone in the meantime comes no answer, so this has to say it and go on
  procedure PutNext(const aName: string);
  begin
    try
      if Put(aName) then
        Exit;
    except
      on EStreamError do begin end;
    end;
    Eventize(fsStor, False);
  end;

begin
  with FCommandFront.Remove do
    case Status of
      fsNone : Exit;
      fsUser : User(Args[1]);
      fsPass : Password(Args[1]);
      fsList : if Args[2] = USE_NLST then
                 Nlst(Args[1])
               else
                 List(Args[1]);
      fsRetr : Retrieve(Args[1]);
      fsStor : PutNext(Args[1]);
      fsCWD  : ChangeDirectory(Args[1]);
      fsMKD  : MakeDirectory(Args[1]);
      fsRMD  : RemoveDirectory(Args[1]);
      fsDEL  : DeleteFile(Args[1]);
      fsRNFR : Rename(Args[1], Args[2]);
      fsSYS  : SystemInfo;
      fsPWD  : PresentWorkingDirectory;
      fsHelp : Help(Args[1]);
      fsType : SetBinary(StrToBool(Args[1]));
      fsFeat : ListFeatures;
      fsQuit : Quit;
    end;
end;

function TLFTPClient.Get(out aData; const aSize: Integer; aSocket: TLSocket): Integer;
var
  s: string;
begin
  Result := FControl.Get(aData, aSize, aSocket);

  if Result > 0 then begin
    SetString(s, PChar(@aData), Result);
    Result := Min(CleanInput(s), aSize);
    if Result > 0 then
      Move(s[1], aData, Result);
  end;
end;

function TLFTPClient.GetMessage(out msg: string; aSocket: TLSocket): Integer;
begin
  Result := FControl.GetMessage(msg, aSocket);
  if Result > 0 then
    Result := CleanInput(msg);
end;

function TLFTPClient.Send(const aData; const aSize: Integer; aSocket: TLSocket
  ): Integer;
begin
  Result := FControl.Send(aData, aSize);
end;

function TLFTPClient.SendMessage(const msg: string; aSocket: TLSocket
  ): Integer;
begin
  Result := FControl.SendMessage(msg);
end;

function TLFTPClient.GetData(out aData; const aSize: Integer): Integer;
begin
  Result := 0;
  if Assigned(FData.Iterator) then
    Result := FData.Iterator.Get(aData, aSize);
end;

function TLFTPClient.GetDataMessage: string;
begin
  Result := '';
  if Assigned(FData.Iterator) then
    FData.Iterator.GetMessage(Result);
end;

function TLFTPClient.Connect(const aHost: string; const aPort: Word; const AIntf: string): Boolean;
begin
  Result := False;
  Disconnect(True);
  FControl.Output.Clear; // arti-studio: an answer of the server before is none of this one
  if FControl.Connect(aHost, aPort, AIntf) then begin
    FHost := aHost;
    FPort := aPort;
    FStatus.Insert(MakeStatusRec(fsCon, '', ''));
    FAlone := True;
    Result := True;
  end;
  if FData.Eventer <> FControl.Connection.Eventer then
    FData.Eventer := FControl.Connection.Eventer;
end;

function TLFTPClient.Connect: Boolean;
begin
  Result := Connect(FHost, FPort);
end;

function TLFTPClient.Authenticate(const aUsername, aPassword: string): Boolean;
begin
  CheckArgument(aPassword);
  FPassword := aPassWord;
  Result := User(aUserName);
end;

function TLFTPClient.Retrieve(const FileName: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsRetr, FileName, '') then begin
    if not PasvPort then
      Exit(True);
    FStatus.Insert(MakeStatusRec(fsRetr, '', ''));
    FControl.SendMessage('RETR ' + FileName + FLE);
    Result := True;
  end;
end;

function TLFTPClient.Put(const FileName: string): Boolean;
begin
  Result := False;
  if not FileExists(FileName) then
    Exit;

  Result := not FPipeLine;
  if CanContinue(fsStor, FileName, '') then begin
    StopSending; // arti-studio: closes a file whose transfer has never begun
    FStoreFile := TFileStream.Create(FileName, fmOpenRead);
    if not PasvPort then
      Exit(True);
    FStatus.Insert(MakeStatusRec(fsStor, '', ''));
    FControl.SendMessage('STOR ' + ExtractFileName(FileName) + FLE);
    Result := True;
  end;
end;

function TLFTPClient.ChangeDirectory(const DestPath: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsCWD, DestPath, '') then begin
    FStatus.Insert(MakeStatusRec(fsCWD, '', ''));
    FStatusFlags[fsCWD] := False;
    FControl.SendMessage('CWD ' + DestPath + FLE);
    Result := True;
  end;
end;

function TLFTPClient.MakeDirectory(const DirName: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsMKD, DirName, '') then begin
    FStatus.Insert(MakeStatusRec(fsMKD, '', ''));
    FStatusFlags[fsMKD] := False;
    FControl.SendMessage('MKD ' + DirName + FLE);
    Result := True;
  end;
end;

function TLFTPClient.RemoveDirectory(const DirName: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsRMD, DirName, '') then begin
    FStatus.Insert(MakeStatusRec(fsRMD, '', ''));
    FStatusFlags[fsRMD] := False;
    FControl.SendMessage('RMD ' + DirName + FLE);
    Result := True;
  end;
end;

function TLFTPClient.DeleteFile(const FileName: string): Boolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsDEL, FileName, '') then begin
    FStatus.Insert(MakeStatusRec(fsDEL, '', ''));
    FStatusFlags[fsDEL] := False;
    FControl.SendMessage('DELE ' + FileName + FLE);
    Result := True;
  end;
end;

function TLFTPClient.Rename(const FromName, ToName: string): Boolean;
var
  Drop, Again: Boolean;
  Gone: Boolean = False;
  Outer: PBoolean;
begin
  Result := not FPipeLine;
  if CanContinue(fsRNFR, FromName, ToName) then begin
    FStatus.Insert(MakeStatusRec(fsRNFR, '', ''));
    FStatusFlags[fsRNFR] := False;
    Outer := FGone;
    FGone := @Gone;
    Drop := FDropInput;
    FDropInput := False;
    try
      FControl.SendMessage('RNFR ' + FromName + FLE);
    finally
      if not Gone then begin
        FGone := Outer;
        Again := FDropInput;
        FDropInput := Again or Drop;
      end else if Assigned(Outer) then
        Outer^ := True;
    end;
    if Gone or Again then // arti-studio: freed in the event of an error, or connected again
      Exit(True);

    FStatus.Insert(MakeStatusRec(fsRNTO, '', ''));
    FStatusFlags[fsRNTO] := False;
    FControl.SendMessage('RNTO ' + ToName + FLE);

    Result := True;
  end;
end;

procedure TLFTPClient.List(const FileName: string = '');
begin
  if CanContinue(fsList, FileName, '') then begin
    if not PasvPort then
      Exit;
    FStatus.Insert(MakeStatusRec(fsList, '', ''));
    if Length(FileName) > 0 then
      FControl.SendMessage('LIST ' + FileName + FLE)
    else
      FControl.SendMessage('LIST' + FLE);
  end;
end;

procedure TLFTPClient.Nlst(const FileName: string);
begin
  if CanContinue(fsList, FileName, USE_NLST) then begin
    if not PasvPort then
      Exit;
    FStatus.Insert(MakeStatusRec(fsList, '', ''));
    if Length(FileName) > 0 then
      FControl.SendMessage('NLST ' + FileName + FLE)
    else
      FControl.SendMessage('NLST' + FLE);
  end;
end;

procedure TLFTPClient.SystemInfo;
begin
  if CanContinue(fsSYS, '', '') then begin
    FStatus.Insert(MakeStatusRec(fsSYS, '', ''));
    FControl.SendMessage('SYST' + FLE);
  end;
end;

procedure TLFTPClient.ListFeatures;
begin
  if CanContinue(fsFeat, '', '') then begin
    FStatus.Insert(MakeStatusRec(fsFeat, '', ''));
    FControl.SendMessage('FEAT' + FLE);
  end;
end;

procedure TLFTPClient.PresentWorkingDirectory;
begin
  if CanContinue(fsPWD, '', '') then begin
    FStatus.Insert(MakeStatusRec(fsPWD, '', ''));
    FControl.SendMessage('PWD' + FLE);
  end;
end;

procedure TLFTPClient.Help(const Arg: string);
begin
  if CanContinue(fsHelp, Arg, '') then begin
    FStatus.Insert(MakeStatusRec(fsHelp, Arg, ''));
    FControl.SendMessage('HELP ' + Arg + FLE);
  end;
end;

procedure TLFTPClient.Quit;
begin
  if CanContinue(fsQuit, '', '') then begin
    FStatus.Insert(MakeStatusRec(fsQuit, '', ''));
    FControl.SendMessage('QUIT' + FLE);
  end;
end;

procedure TLFTPClient.Disconnect(const Forced: Boolean = False);
begin
  FControl.Disconnect(Forced);
  FStatus.Clear;
  FData.Disconnect(Forced);
  FLastPort := FStartPort;
  ClearStatusFlags;
  FCommandFront.Clear;
  StopSending;
  FDataFirst := False;
  FDropInput := True;
  FInput := '';
  FMultiCode := '';
  FFeatureString := '';
end;

procedure TLFTPClient.CallAction;
begin
  TLFTPTelnetClient(FControl).CallAction;
end;

initialization
  Randomize;

end.

