{ FTP and Telnet: a server that answers as a test needs it, and what both ends get }
unit FtpTests;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math, Sockets, Testing, MailTools, lNet, lFTP, lTelnet;

type
  TWork = (woNothing, woSend, woReceive);

  TFtpServer = class(TPeer)
  protected
    FWork: TWork;
    FClosed, FWait, FHold: Integer;
    FPort: Word; // of PORT
    FFile: string;
    procedure Greet; override;
    procedure Line(const Text: string); override;
    function DataOpen: Boolean;
    procedure Hold(Yes: Boolean);
  public
    Data: TPeer;         // for PASV
    Caller: TCaller;     // for PORT
    Banner, Pasv, Before, After: string;
    Early: Boolean;      // says that all has been sent, and sends it later
    FileSize: Integer;   // answers as soon as it has so much of a file, and closes the data connection later
    Later: Integer;      // after so many turns
    LateCaller: Boolean; // opens the data connection of PORT only after all its answers
    NoCaller: Boolean;   // never opens it
    Refuse: Boolean;     // does not want the file
    Files: TStringList;  // what it has got
    constructor Create;
    destructor Destroy; override;
    procedure Step; override;
  end;

  TOpenFtp = class(TLFTPClient)
  public
    function Idle: Boolean;
  end;

  TLoader = class(TPlayer)
  protected
    procedure Happens(const Name: string);
    procedure Control(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure ReceiveThis(Socket: TLSocket);
    procedure Success(Socket: TLSocket; const Status: TLFTPStatus);
    procedure Failure(Socket: TLSocket; const Status: TLFTPStatus);
    procedure Error(const Text: string; Socket: TLSocket);
    procedure Sent(Socket: TLSocket; const Bytes: Integer);
  public
    Ftp: TOpenFtp;
    Log, LastError, AllErrors, Got, Text, FreeOn, ConnectOn: string;
    Port: Word; // for ConnectOn, which can be 'error' as well
    Errors, Bytes: Integer;
    PieceSize: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Step; override;
    function Happened(const Name: string): Boolean;
    function Idle: Boolean;
  end;

procedure TestFtp;

implementation

const
  PWD_ANSWER = '257 "/home/""me""" is "here"';
  NAMES: array[TLFTPStatus] of string = ('none', 'con', 'user', 'pass', 'pasv', 'port', 'list', 'retr', 'stor', 'type',
    'cwd', 'mkd', 'rmd', 'del', 'rnfr', 'rnto', 'sys', 'feat', 'pwd', 'help', 'quit', 'last');

{ TFtpServer }

constructor TFtpServer.Create;
begin
  inherited Create;
  Data := TPeer.Create;
  Files := TStringList.Create;
  Banner := '220 test' + CRLF;
  Before := '150 here it comes' + CRLF;
  After := '226 done' + CRLF;
  Pasv := '227 Entering Passive Mode (127,0,0,1,' + IntToStr(Data.Port div 256) + ',' + IntToStr(Data.Port mod 256) +
    ').' + CRLF;
end;

destructor TFtpServer.Destroy;
begin
  Data.Free;
  Caller.Free;
  Files.Free;
  inherited Destroy;
end;

procedure TFtpServer.Greet;
begin
  Say(Banner);
end;

function TFtpServer.DataOpen: Boolean;
begin
  if Assigned(Caller) then
    Result := Caller.Connected > 0
  else
    Result := Assigned(Data.Socket);
end;

{ As long as it does not read, it does not see the end of the connection. }
procedure TFtpServer.Hold(Yes: Boolean);
begin
  Data.Tcp.IterReset;
  while Data.Tcp.IterNext do
    Data.Tcp.Iterator.IgnoreRead := Yes;
end;

{ The file with the name "three" has the word three in many lines. }
procedure TFtpServer.Step;
var
  s: string;
  i: Integer;
begin
  inherited Step;
  if FHold > 0 then
  begin
    Dec(FHold);
    if FHold = 0 then
      Hold(False);
  end;
  if FWait > 0 then
    Dec(FWait)
  else if (FWork = woSend) and LateCaller and (FPort > 0) then
  begin
    Caller.Call(FPort);
    FPort := 0;
  end
  else if (FWork = woSend) and DataOpen then
  begin
    FWork := woNothing;
    s := '';
    for i := 1 to 1000 do
      s := s + FFile + CRLF;
    if Assigned(Caller) then
    begin
      Caller.Tcp.SendMessage(s);
      Caller.Tcp.Disconnect(False);
    end
    else
    begin
      Data.Socket.SendMessage(s);
      Data.Socket.Disconnect(False);
    end;
    if not (Early or LateCaller) then
      Say(After);
  end
  else if FWork = woReceive then
    if Assigned(Caller) then
    begin
      if Caller.Closed > 0 then
      begin
        FWork := woNothing;
        Files.Add(Caller.Got);
        Say(After);
      end;
    end
    else if FileSize > 0 then
    begin
      if Length(Data.Got) = FileSize then
      begin
        FWork := woNothing;
        Files.Add(Data.Got);
        Say(After);
        Hold(True);
        FHold := Later;
      end;
    end
    else if Data.Closed > FClosed then
    begin
      FWork := woNothing;
      Files.Add(Data.Got);
      Say(After);
    end;
end;

procedure TFtpServer.Line(const Text: string);
const
  ANSWERS: array[0..7] of string = ('USER ', '331 and the password?', 'PASS ', '230 welcome', 'TYPE ', '200 fine',
    'SYST', '215 UNIX');
var
  Command, Name: string;
  i: Integer;
  Parts: TStringList;
begin
  Command := Copy(Text + '    ', 1, 4);
  Name := Copy(Text, 6, MaxInt);
  for i := 0 to 3 do
    if Pos(ANSWERS[i * 2], Text) = 1 then
      Say(ANSWERS[i * 2 + 1] + CRLF);
  if Command = 'PASV' then
    Say(Pasv)
  else if Command = 'PORT' then
  begin
    Parts := TStringList.Create;
    Parts.CommaText := Name;
    Check(Parts.Count = 6, 'PORT with six numbers: ' + Text);
    FPort := StrToInt(Parts[4]) * 256 + StrToInt(Parts[5]);
    Parts.Free;
    FreeAndNil(Caller);
    Caller := TCaller.Create;
    Say('200 good' + CRLF);
  end
  else if (Command = 'RETR') or (Command = 'LIST') or (Command = 'NLST') then
  begin
    FWork := woSend;
    FFile := Name;
    FWait := 0;
    Say(Before);
    if Early or LateCaller or NoCaller then
    begin
      Say(After);
      FWait := 20;
    end;
    if NoCaller then
      FWork := woNothing
    else if Assigned(Caller) and not LateCaller then
      Caller.Call(FPort);
  end
  else if Command = 'STOR' then
  begin
    if Refuse then
      Say('553 no' + CRLF)
    else
    begin
      FWork := woReceive;
      FClosed := Data.Closed;
      Data.Got := '';
      Say(Before);
      if Assigned(Caller) then
        Caller.Call(FPort);
    end;
  end
  else if Command = 'FEAT' then
    Say('211-Features:' + CRLF + ' SIZE' + CRLF + ' MDTM' + CRLF + '211 End' + CRLF)
  else if Command = 'PWD ' then
    Say(PWD_ANSWER + CRLF)
  else if (Command = 'CWD ') or (Command = 'DELE') then
    Say('250 good' + CRLF)
  else if Command = 'QUIT' then
    Say('221 bye' + CRLF);
end;

{ TLoader }

function TOpenFtp.Idle: Boolean;
begin
  Result := FStatus.Empty and FCommandFront.Empty;
end;

constructor TLoader.Create;
begin
  inherited Create;
  Ftp := TOpenFtp.Create(nil);
  Ftp.Timeout := 0;
  Ftp.OnControl := Control;
  Ftp.OnReceive := Receive;
  Ftp.OnSuccess := Success;
  Ftp.OnFailure := Failure;
  Ftp.OnError := Error;
  Ftp.OnSent := Sent;
end;

destructor TLoader.Destroy;
begin
  Ftp.Free;
  inherited Destroy;
end;

procedure TLoader.Step;
begin
  if Assigned(Ftp) then
    Ftp.CallAction;
end;

procedure TLoader.Control(Socket: TLSocket);
var
  s: string;
  Buffer: array[0..9999] of Char;
  n: Integer;
begin
  if PieceSize = 0 then
  begin
    Ftp.GetMessage(s);
    Text := Text + s;
  end
  else
    repeat
      n := Ftp.Get(Buffer, PieceSize);
      Text := Text + Part(Buffer, n);
    until n <= 0;
end;

procedure TLoader.Receive(Socket: TLSocket);
begin
  Got := Got + Ftp.GetDataMessage;
end;

{ For OnReceive: reads from the socket of the event, whichever it is }
procedure TLoader.ReceiveThis(Socket: TLSocket);
var
  s: string;
begin
  Socket.GetMessage(s);
  Got := Got + s;
end;

procedure TLoader.Happens(const Name: string);
begin
  if Name <> 'error' then
    Log := Log + Name + ' ';
  if Name = FreeOn then
    FreeAndNil(Ftp)
  else if Name = ConnectOn then
  begin
    ConnectOn := '';
    Check(Ftp.Connect('127.0.0.1', Port), 'connects in the event');
  end;
end;

procedure TLoader.Success(Socket: TLSocket; const Status: TLFTPStatus);
begin
  Happens(NAMES[Status]);
end;

procedure TLoader.Failure(Socket: TLSocket; const Status: TLFTPStatus);
begin
  Happens('no-' + NAMES[Status]);
end;

procedure TLoader.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  LastError := Text;
  AllErrors := AllErrors + Text + '|';
  Happens('error');
end;

procedure TLoader.Sent(Socket: TLSocket; const Bytes: Integer);
begin
  Inc(Self.Bytes, Bytes);
  if FreeOn = 'sent' then
    FreeAndNil(Ftp);
end;

function TLoader.Happened(const Name: string): Boolean;
begin
  Result := Pos(' ' + Name + ' ', ' ' + Log) > 0;
end;

function TLoader.Idle: Boolean;
begin
  Result := not Assigned(Ftp) or Ftp.Idle;
end;

function NewLoader(Server: TFtpServer): TLoader;
begin
  Result := TLoader.Create;
  Result.Ftp.ControlConnection.Connection.Eventer := Server.Tcp.Eventer; // stays when the client is freed in an event
  Result.Port := Server.Port;
  Check(Result.Ftp.Connect('127.0.0.1', Server.Port), 'connects');
  while Going(Result.Happened('con') or (Result.Errors > 0)) do;
end;

{ What the server sends for a name }
function FileOf(const Name: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to 1000 do
    Result := Result + Name + CRLF;
end;

{ All commands at once wait for their turn, and each gets its own answer. }
procedure TestQueue;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Loader.Ftp.Authenticate('me', 'secret');
  Loader.Ftp.SystemInfo;
  Loader.Ftp.PresentWorkingDirectory;
  Loader.Ftp.ListFeatures;
  Loader.Ftp.Nlst('*.txt');
  Loader.Ftp.List('there');
  Loader.Ftp.ChangeDirectory('sub');
  Loader.Ftp.Quit;
  while Going(Loader.Idle) do;
  CheckEquals('USER me|PASS secret|SYST|PWD|FEAT|PASV|NLST *.txt|PASV|LIST there|CWD sub|QUIT', Server.AllLines,
    'the commands');
  CheckEquals('con pass sys pwd feat list list cwd quit ', Loader.Log, 'the events');
  CheckEquals('/home/"me"', Loader.Ftp.PresentWorkingDirectoryString, 'the directory');
  CheckEquals(2, Loader.Ftp.FeatureList.Count, 'the features');
  Check(Loader.Got = FileOf('*.txt') + FileOf('there'), 'both lists');
  CheckHas('215 UNIX', Loader.Text, 'the text of the answers');
  Loader.Free;
  Server.Free;
end;

{ With PipeLine nothing waits, and each command still gets its own answer. }
procedure TestPipeLine;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.Early := True;
  Loader := NewLoader(Server);
  Loader.Ftp.PipeLine := True;
  Loader.Ftp.SystemInfo;
  Loader.Ftp.PresentWorkingDirectory;
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.ListFeatures;
  Loader.Ftp.ChangeDirectory('x');
  while Going(Loader.Idle and (Length(Loader.Got) >= 5000)) do;
  CheckEquals('con sys pwd retr feat cwd ', Loader.Log, 'the events');
  Check(Loader.Got = FileOf('one'), 'the file');
  Loader.Free;
  Server.Free;
end;

{ The transfers, and the password, which belongs to the name before, stay in their order all the same. }
procedure TestPipeLineTransfers;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  SaveText(Dir + 'big.txt', StringOfChar('x', 300000));
  SaveText(Dir + 'small.txt', 'small');
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Loader.Ftp.PipeLine := True;
  Loader.Ftp.Authenticate('me', 'secret');
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.Retrieve('two');
  Loader.Ftp.Put(Dir + 'big.txt');
  Loader.Ftp.Put(Dir + 'small.txt');
  Loader.Ftp.List('three');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  CheckEquals('USER me|PASS secret|PASV|RETR one|PASV|RETR two|PASV|STOR big.txt|PASV|STOR small.txt|PASV|LIST three|PWD',
    Server.AllLines, 'the commands');
  CheckEquals('con pass retr retr stor stor list pwd ', Loader.Log, 'the events');
  Check(Loader.Got = FileOf('one') + FileOf('two') + FileOf('three'), 'all files, got ' + IntToStr(Length(Loader.Got)));
  CheckEquals(2, Server.Files.Count, 'uploads');
  if Server.Files.Count = 2 then
  begin
    CheckEquals(300000, Length(Server.Files[0]), 'the big file');
    CheckEquals('small', Server.Files[1], 'the small file');
  end;
  Loader.Free;
  Server.Free;
end;

procedure Pieces(PieceSize: Integer);
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.Slow := PieceSize = 0;
  { 230 and 550 in the lines between are not the answer. }
  Server.Banner := '220-hello' + CRLF + '230 users' + CRLF + '550 is what you get later' + CRLF + '220 test' + CRLF;
  Loader := TLoader.Create;
  Loader.PieceSize := PieceSize;
  Loader.Ftp.Connect('127.0.0.1', Server.Port);
  while Going(Loader.Idle) do;
  Loader.Ftp.Authenticate('me', 'secret');
  Loader.Ftp.ListFeatures;
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  Settle;
  CheckEquals('con pass feat pwd ', Loader.Log, 'the events');
  CheckEquals(2, Loader.Ftp.FeatureList.Count, 'the features');
  CheckEquals(StringReplace(Server.Banner + '331 and the password?' + CRLF + '230 welcome' + CRLF + '211-Features:' +
    CRLF + ' SIZE' + CRLF + ' MDTM' + CRLF + '211 End' + CRLF + PWD_ANSWER + CRLF, CRLF, #10,
    [rfReplaceAll]), StringReplace(Loader.Text, CRLF, #10, [rfReplaceAll]), 'the text');
  Loader.Free;
  Server.Free;
end;

procedure TestPieces;
begin
  Pieces(0);
end;

procedure TestGet;
begin
  Pieces(7);
end;

{ The address of the data connection }
procedure TestPasv;
var
  Server: TFtpServer;

  procedure Try_(const Answer: string; Good: Boolean);
  var
    Loader: TLoader;
    s: string;
  begin
    s := IntToStr(Server.Data.Port div 256) + ',' + IntToStr(Server.Data.Port mod 256);
    Server.Pasv := Format(Answer, [s]) + CRLF;
    if Good then
      Server.Before := '150 here it comes' + CRLF
    else
      Server.Before := '425 no connection' + CRLF;
    Loader := NewLoader(Server);
    Loader.Ftp.Retrieve('one');
    while Going(Loader.Idle) do;
    if Good then
    begin
      while Going(Length(Loader.Got) = 5000) do;
      Check(Loader.Got = FileOf('one'), 'the file after ' + Server.Pasv);
      CheckEquals('con retr ', Loader.Log, 'the events after ' + Server.Pasv);
    end
    else
    begin
      CheckEquals('con no-retr ', Loader.Log, 'the events after ' + Server.Pasv);
      CheckEquals(1, Loader.Errors, 'an error after ' + Server.Pasv);
    end;
    Server.FWork := woNothing;
    Loader.Free;
    Settle(3);
  end;

begin
  Server := TFtpServer.Create;
  Try_('227 Entering Passive Mode (127,0,0,1,%s).', True);
  Try_('227 Entering Passive Mode. 127,0,0,1,%s', True);
  Try_('227 =127,0,0,1,%s', True);
  Try_('227 in 3 steps, 2 of them at 10,20 (127,0,0,1,%s)', True);
  { Nobody listens there. The connection goes to the server all the same. }
  Try_('227 Entering Passive Mode (127,0,0,99,%s).', True);
  Try_('227', False);
  Try_('227 nothing', False);
  Try_('227 nothing but a long text, and more, and more, and more', False);
  Try_('227 (127,0,0,1,5)', False);
  Try_('227 (1,2,3,4,5)))))))))))))))))', False);
  Try_('227 (127,0,0,1,999,999)', False);
  Try_('227 (127,0,0,1,0,0)', False);
  Try_('227 ,,,,,,,,,,,,,,,,,', False);
  Try_('227 99999999999999999999,1,1,1,1,1', False);
  Server.Free;
end;

{ A server without PASV }
procedure TestNoPasv;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.Pasv := '200 what?' + CRLF;
  Server.Before := '425 no connection' + CRLF;
  Loader := NewLoader(Server);
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  CheckEquals('con no-retr pwd ', Loader.Log, 'the events');
  Loader.Free;
  Server.Free;
end;

{ The answer that all has been sent may come long before the last byte. }
procedure TestEarly;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.Early := True;
  Loader := NewLoader(Server);
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.Retrieve('two');
  Loader.Ftp.List('three');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  Settle;
  Check(Loader.Got = FileOf('one') + FileOf('two') + FileOf('three'), 'all files, got ' + IntToStr(Length(Loader.Got)));
  CheckEquals('con retr retr list pwd ', Loader.Log, 'the events');
  CheckEquals(0, Loader.Errors, 'no error');
  Loader.Free;
  Server.Free;
end;

{ In active mode, the connection of the server may wait to be accepted when its last answer is read. }
procedure TestActiveEarly;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.LateCaller := True;
  Loader := NewLoader(Server);
  Loader.Ftp.TransferMethod := ftActive;
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.Retrieve('two');
  Loader.Ftp.List('three');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  Check(Loader.Got = FileOf('one') + FileOf('two') + FileOf('three'), 'all files, got ' + IntToStr(Length(Loader.Got)));
  CheckEquals('con port retr port retr port list pwd ', Loader.Log, 'the events');
  CheckEquals('', Loader.AllErrors, 'no error');
  { One that has never said that it opens a connection is not waited for. }
  Server.LateCaller := False;
  Server.NoCaller := True;
  Server.Before := '';
  Loader.Ftp.Retrieve('four');
  while Going(Loader.Idle) do;
  CheckEquals('con port retr port retr port list pwd port retr ', Loader.Log, 'the events without a connection');
  Loader.Free;
  Server.Free;
end;

{ The answer to an upload may come before the server closes its data connection. }
procedure TestLateClose;
var
  Server: TFtpServer;
  Loader: TLoader;
  i, j: Integer;
begin
  SaveText(Dir + 'small.txt', 'small');
  SaveText(Dir + 'other.txt', 'other');
  Server := TFtpServer.Create;
  Server.FileSize := 5;
  Loader := NewLoader(Server);
  for i := 1 to 8 do
  begin
    Server.Later := i;
    Server.Files.Clear;
    Loader.Log := '';
    Loader.Ftp.Put(Dir + 'small.txt');
    Loader.Ftp.Put(Dir + 'other.txt');
    Loader.Ftp.Put(Dir + 'small.txt');
    for j := 1 to 1000 do
      if not Loader.Idle then
        Pump;
    CheckEquals('stor stor stor ', Loader.Log, 'the events after ' + IntToStr(i));
    CheckEquals('small,other,small', Server.Files.CommaText, 'the files after ' + IntToStr(i));
  end;
  CheckEquals(0, Loader.Errors, 'no error');
  Loader.Free;
  Server.Free;
end;

{ 250 is as good as 226. }
procedure Test250;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.After := '250 done' + CRLF;
  SaveText(Dir + 'small.txt', 'small');
  Loader := NewLoader(Server);
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.Put(Dir + 'small.txt');
  Loader.Ftp.List;
  while Going(Loader.Idle) do;
  CheckEquals('con retr stor list ', Loader.Log, 'the events');
  Loader.Free;
  Server.Free;
end;

procedure Uploads(Method: TLFTPTransferMethod);
var
  Server: TFtpServer;
  Loader: TLoader;
  Big, Rest: string;
  i: Integer;
begin
  Big := '';
  Rest := '';
  for i := 1 to 100000 do
    Add(Big, Rest, IntToStr(i) + #10);
  Big := Big + Rest;
  SaveText(Dir + 'big.txt', Big);
  SaveText(Dir + 'small.txt', 'small');
  SaveText(Dir + 'empty.txt', '');
  SaveText(Dir + 'gone.txt', 'gone');
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Loader.Ftp.TransferMethod := Method;
  if Method = ftActive then
  begin
    { Somebody has this port, so the client has to take another one. }
    Loader.Ftp.StartPort := Server.Data.Port;
    Loader.Ftp.Disconnect(True);
    Loader.Log := '';
    Loader.Ftp.Connect('127.0.0.1', Server.Port);
    while Going(Loader.Happened('con')) do;
  end;
  Loader.Ftp.Put(Dir + 'big.txt');
  Loader.Ftp.Put(Dir + 'gone.txt');
  Loader.Ftp.Put(Dir + 'empty.txt');
  Loader.Ftp.Put(Dir + 'small.txt');
  Loader.Ftp.Retrieve('one');
  DeleteFile(Dir + 'gone.txt');
  while Going(Loader.Idle) do;
  CheckEquals(3, Server.Files.Count, 'files: ' + Server.AllLines + ' ' + Loader.Log + Loader.LastError);
  if Server.Files.Count = 3 then
  begin
    Check(Server.Files[0] = Big, 'the big file, ' + IntToStr(Length(Server.Files[0])));
    CheckEquals('', Server.Files[1], 'the empty file');
    CheckEquals('small', Server.Files[2], 'the small file');
  end;
  while Going(Length(Loader.Got) >= 5000) do;
  Check(Loader.Got = FileOf('one'), 'a file the other way');
  if Method = ftPassive then
    CheckEquals('con stor no-stor stor stor retr ', Loader.Log, 'the events')
  else
    CheckEquals('con port stor no-stor port stor port stor port retr ', Loader.Log, 'the events');
  CheckEquals(0, Loader.Errors, 'no error: ' + Loader.LastError);
  Loader.Free;
  Server.Free;
end;

procedure TestPut;
begin
  Uploads(ftPassive);
end;

procedure TestActive;
begin
  Uploads(ftActive);
end;

{ Each upload leaves a port that the system holds for a minute. Another client begins with the same ones. }
procedure TestManyActive;
var
  Server: TFtpServer;
  Loader: TLoader;
  i, Round: Integer;
begin
  SaveText(Dir + 'small.txt', 'small');
  Server := TFtpServer.Create;
  for Round := 1 to 2 do
  begin
    Loader := NewLoader(Server);
    Loader.Ftp.TransferMethod := ftActive;
    for i := 1 to 110 do
    begin
      Loader.Ftp.Put(Dir + 'small.txt');
      while Going(Loader.Idle) do;
      if Loader.Errors > 0 then
        Break;
    end;
    CheckEquals('', Loader.LastError, 'no error with client ' + IntToStr(Round));
    CheckEquals(110 * Round, Server.Files.Count, 'files with client ' + IntToStr(Round));
    Loader.Free;
  end;
  Server.Free;
end;

{ Servers that do not play by the rules when they get a file }
procedure TestBadPut;
var
  Server: TFtpServer;
  Loader: TLoader;
  Stream: TFileStream;
begin
  SaveText(Dir + 'small.txt', 'small');
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Check(not Loader.Ftp.Put(Dir + 'nothing.txt'), 'no file');
  Settle(5);
  CheckEquals('', Server.AllLines, 'and no command');
  { It asks for the file again and again. }
  Server.Before := '150 come on' + CRLF + '150 come on' + CRLF + '125 come on' + CRLF;
  Loader.Ftp.Put(Dir + 'small.txt');
  while Going(Loader.Idle) do;
  CheckEquals('con stor ', Loader.Log, 'the events');
  CheckEquals('small', Server.Files[0], 'the file once');
  { It does not want it. The file is closed, so that it can be opened for writing. }
  Server.Refuse := True;
  Loader.Ftp.Put(Dir + 'small.txt');
  while Going(Loader.Idle) do;
  CheckEquals('con stor no-stor ', Loader.Log, 'the events');
  Stream := nil;
  try
    Stream := TFileStream.Create(Dir + 'small.txt', fmOpenReadWrite or fmShareExclusive);
  except
    on E: Exception do
      Check(False, 'the file is still open: ' + E.Message);
  end;
  Stream.Free;
  { Nobody listens where the file should go, but it asks for it. }
  Server.Refuse := False;
  Server.Pasv := '227 (127,0,0,1,0,1)' + CRLF;
  Loader.Ftp.Put(Dir + 'small.txt');
  while Going(Loader.Errors > 0) do;
  Settle;
  Loader.Free;
  Server.Free;
end;

{ No argument can have a command of its own. }
procedure TestInjection;
var
  Server: TFtpServer;
  Loader: TLoader;
  i: Integer;
  Raised: Boolean;
const
  EVIL = 'x'#13#10'DELE important';
begin
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  for i := 0 to 9 do
  begin
    Raised := False;
    try
      case i of
        0: Loader.Ftp.Authenticate(EVIL, 'x');
        1: Loader.Ftp.Authenticate('x', EVIL);
        2: Loader.Ftp.Retrieve(EVIL);
        3: Loader.Ftp.List(EVIL);
        4: Loader.Ftp.Nlst('x'#10'DELE important');
        5: Loader.Ftp.ChangeDirectory(EVIL);
        6: Loader.Ftp.MakeDirectory(EVIL);
        7: Loader.Ftp.DeleteFile(EVIL);
        8: Loader.Ftp.Rename('x', EVIL);
        9: Loader.Ftp.Help(EVIL);
      end;
    except
      Raised := True;
    end;
    Check(Raised, 'an exception for command ' + IntToStr(i));
  end;
  Settle;
  CheckEquals('', Server.AllLines, 'no command');
  Loader.Free;
  Server.Free;
end;

{ Nothing of a connection is left for the next one. }
procedure TestReconnect;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Server.Say('230-half an answer' + CRLF + '2');
  while Going(Pos('half an answer', Loader.Text) > 0) do;
  Settle(3);
  Loader.Ftp.SystemInfo;
  Loader.Ftp.DeleteFile('old');
  while Going(Server.Lines.Count = 1) do;
  Loader.Log := '';
  Server.Lines.Clear;
  Check(Loader.Ftp.Connect('127.0.0.1', Server.Port), 'connects again');
  while Going(Loader.Happened('con')) do;
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  CheckEquals('con pwd ', Loader.Log, 'the events');
  CheckEquals('PWD', Server.AllLines, 'the commands');
  Loader.Free;
  Server.Free;
end;

procedure TestEndless;
var
  Server: TFtpServer;
  Loader: TLoader;
  Count: Integer;
begin
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Count := 0;
  while (Loader.Errors = 0) and (Count < 2000) do
  begin
    Inc(Count);
    Server.Say(StringOfChar('2', 1000));
    Pump;
  end;
  CheckHas('no end', Loader.AllErrors, 'the error');
  Settle;
  Check(not Loader.Ftp.Connected, 'the connection is closed');
  Loader.Free;
  Server.Free;
end;

procedure TestFreeInEvent;

  procedure Once(const Event, After: string);
  var
    Server: TFtpServer;
    Loader: TLoader;
  begin
    SaveText(Dir + 'small.txt', StringOfChar('x', 100000));
    Server := TFtpServer.Create;
    Server.After := After;
    Loader := NewLoader(Server);
    Loader.FreeOn := Event;
    Loader.Ftp.PresentWorkingDirectory;
    Loader.Ftp.Retrieve('one');
    Loader.Ftp.Put(Dir + 'small.txt');
    Loader.Ftp.PresentWorkingDirectory;
    Loader.Ftp.SystemInfo;
    while Going(not Assigned(Loader.Ftp)) do;
    Settle(5);
    Loader.Free;
    Server.Free;
  end;

begin
  Once('pwd', '226 done' + CRLF + '226 done' + CRLF);
  Once('retr', '226 done' + CRLF + '226 done' + CRLF);
  Once('sent', '226 done' + CRLF);
  Once('stor', '226 done' + CRLF);
  Once('no-retr', '500 no' + CRLF + '500 no' + CRLF);
  Once('error', StringOfChar('2', 20000));
end;

{ The server has gone, a command finds out, and the program frees the client in the event of that error. }
procedure TestFreeWhileSending;

  procedure Once(Command: Integer; const Event: string);
  var
    Server: TFtpServer;
    Loader: TLoader;
  begin
    Server := TFtpServer.Create;
    Loader := NewLoader(Server);
    Loader.Ftp.PipeLine := True; // or the next command waits
    Server.Deaf := True;
    Loader.Ftp.SystemInfo;
    Settle(3);
    Server.Socket.Disconnect(True); // resets the connection, as there is something to read
    Loader.FreeOn := Event;
    case Command of
      0: Loader.Ftp.Retrieve('one');
      1: Loader.Ftp.Put(Dir + 'small.txt');
      2: Loader.Ftp.List;
      3: Loader.Ftp.Nlst('x');
      4: Loader.Ftp.Rename('x', 'y');
      5: Loader.Ftp.PresentWorkingDirectory;
      6: begin
           Loader.Ftp.TransferMethod := ftActive;
           Loader.Ftp.Retrieve('one');
         end;
      7: Loader.Ftp.Quit;
    end;
    while Going(not Assigned(Loader.Ftp)) do;
    Settle(3);
    Loader.Free;
    Server.Free;
  end;

var
  i: Integer;
begin
  SaveText(Dir + 'small.txt', 'small');
  for i := 0 to 7 do
  begin
    Once(i, 'error');
    Once(i, 'no-sys');
  end;
end;

{ No port for the data connection of active mode }
procedure TestFreeWhileListening;
var
  Server: TFtpServer;
  Loader: TLoader;
  Holder: TLTcp;
begin
  Holder := TLTcp.Create(nil);
  Holder.Listen(65535); // the last port, so there is no other one to try
  Server := TFtpServer.Create;
  Loader := TLoader.Create;
  Loader.Ftp.StartPort := 65535;
  Loader.Ftp.ControlConnection.Connection.Eventer := Server.Tcp.Eventer;
  Loader.Ftp.TransferMethod := ftActive;
  Loader.Ftp.Connect('127.0.0.1', Server.Port);
  while Going(Loader.Happened('con')) do;
  Loader.FreeOn := 'error';
  Loader.Ftp.Retrieve('one');
  Check(not Assigned(Loader.Ftp), 'freed in the event');
  Loader.Free;
  Server.Free;
  Holder.Free;
end;

{ A connection that is opened in an event is not taken for the one that has just ended. }
procedure TestConnectInEvent;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  { The second command finds out that the connection was reset. }
  Server.Deaf := True;
  Loader.Ftp.SystemInfo;
  Loader.Ftp.SystemInfo;
  Settle(3);
  Server.Socket.SendMessage('215 UNIX' + CRLF);
  Server.Socket.Disconnect(True);
  Loader.ConnectOn := 'no-sys';
  while Going(Loader.Happened('no-sys')) do;
  Server.Deaf := False;
  Loader.Log := '';
  Server.Lines.Clear;
  while Going(Loader.Happened('con')) do;
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  CheckEquals('con pwd ', Loader.Log, 'the events');
  CheckEquals('PWD', Server.AllLines, 'the commands');
  Loader.Free;
  Server.Free;
end;

{ After Disconnect(False), which is what Disconnect does, the old server still speaks. Nobody hears it any more. }
procedure TestOldConnection;
var
  Old, Server: TFtpServer;
  Loader: TLoader;
begin
  SaveText(Dir + 'small.txt', 'small');
  Old := TFtpServer.Create;
  Server := TFtpServer.Create;
  Loader := NewLoader(Old);
  Loader.Ftp.Quit;
  Loader.Ftp.Disconnect; // and then comes the answer
  Loader.Log := '';
  Server.Banner := '';
  Check(Loader.Ftp.Connect('127.0.0.1', Server.Port), 'connects to the other one');
  while Going((Old.Closed = 1) and (Server.Accepted = 1)) do;
  Settle(5);
  CheckEquals('', Loader.Log, 'no events of the old connection');
  Server.Say('220 test' + CRLF);
  while Going(Loader.Happened('con')) do;
  CheckEquals(0, Loader.Errors, 'no error: ' + Loader.AllErrors);
  { The old one ends while this one still waits for the answer to PASV. }
  Loader.Ftp.Disconnect(True);
  Old.Socket := nil;
  Loader.Log := '';
  Loader.Ftp.Connect('127.0.0.1', Old.Port);
  while Going(Loader.Happened('con')) do;
  Old.Socket.IgnoreRead := True;
  Loader.Ftp.Disconnect;
  Loader.Log := '';
  Server.Banner := '220 test' + CRLF;
  Loader.Ftp.Connect('127.0.0.1', Server.Port);
  while Going(Loader.Happened('con')) do;
  Server.Slow := True;
  Loader.Ftp.Put(Dir + 'small.txt');
  Old.Socket.IgnoreRead := False;
  while Going(Old.Closed = 2) do;
  Settle(3);
  Server.Slow := False;
  while Going(Loader.Idle) do;
  CheckEquals('con stor ', Loader.Log, 'the events');
  CheckEquals('small', Server.Files.CommaText, 'the file');
  CheckEquals(0, Loader.Errors, 'no error: ' + Loader.AllErrors);
  Loader.Free;
  Old.Free;
  Server.Free;
end;

{ The rest of a file does not get into the one from the next server. }
procedure TestOldData;
var
  Old, Server: TFtpServer;
  Loader: TLoader;
begin
  Old := TFtpServer.Create;
  Server := TFtpServer.Create;
  Old.NoCaller := True; // the files come from here
  Server.NoCaller := True;
  Old.After := '';
  Server.After := '';
  Loader := NewLoader(Old);
  Loader.Ftp.OnReceive := Loader.ReceiveThis;
  Loader.Ftp.Retrieve('old');
  while Going(Assigned(Old.Data.Socket)) do;
  Old.Data.Socket.SendMessage('old');
  while Going(Loader.Got = 'old') do;
  Old.Data.Socket.IgnoreRead := True; // or it finds out, and closes the connection
  Loader.Ftp.Disconnect;
  Loader.Got := '';
  Loader.Log := '';
  Loader.Ftp.Connect('127.0.0.1', Server.Port);
  while Going(Loader.Happened('con')) do;
  Loader.Ftp.Retrieve('new');
  while Going(Assigned(Server.Data.Socket) and Loader.Ftp.DataConnection.Connected) do;
  Old.Data.Socket.SendMessage('the rest');
  Settle(10);
  Server.Data.Socket.SendMessage('new');
  Server.Data.Socket.Disconnect(False);
  Server.Say('226 done' + CRLF);
  while Going(Loader.Idle) do;
  CheckEquals('new', Loader.Got, 'the file');
  CheckEquals('con retr ', Loader.Log, 'the events');
  Loader.Free;
  Old.Free;
  Server.Free;
end;

{ The connection was reset, a command finds out, and the program connects again in the event of that error. }
procedure TestConnectInError;
var
  Server: TFtpServer;
  Loader: TLoader;
  i: Integer;
begin
  SaveText(Dir + 'small.txt', 'small');
  for i := 0 to 6 do
  begin
    Server := TFtpServer.Create;
    Loader := NewLoader(Server);
    Server.Deaf := True;
    Loader.Ftp.SendMessage('not read');
    Settle(3);
    Server.Socket.Disconnect(True);
    Loader.Log := '';
    Loader.ConnectOn := 'error';
    if i >= 5 then
      Loader.Ftp.TransferMethod := ftActive;
    case i of
      0, 5: Loader.Ftp.Retrieve('one');
      1, 6: Loader.Ftp.Put(Dir + 'small.txt');
      2: Loader.Ftp.List;
      3: Loader.Ftp.Nlst;
      4: Loader.Ftp.Rename('x', 'y');
    end;
    Server.Deaf := False;
    while Going(Loader.Happened('con') or (Loader.Errors > 1)) do;
    Settle(3);
    CheckEquals(1, Loader.Errors, 'one error with command ' + IntToStr(i) + ': ' + Loader.AllErrors + ' ' + Loader.Log);
    Check(Loader.Ftp.Connected, 'the new connection stays with command ' + IntToStr(i));
    Server.Lines.Clear;
    Loader.Ftp.PresentWorkingDirectory;
    while Going(Loader.Happened('pwd') or not Loader.Ftp.Connected) do;
    CheckEquals('PWD', Server.AllLines, 'the commands');
    Loader.Free;
    Server.Free;
  end;
end;

{ An answer to no command, as 421, while the last part of a file is on its way }
procedure TestExtraAnswer;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Server.Early := True;
  Server.After := '226 done' + CRLF + '200 and by the way' + CRLF;
  Loader := NewLoader(Server);
  Loader.Ftp.Retrieve('one');
  Loader.Ftp.Retrieve('two');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Idle) do;
  Check(Loader.Got = FileOf('one') + FileOf('two'), 'both files, got ' + IntToStr(Length(Loader.Got)));
  CheckEquals('con retr retr pwd ', Loader.Log, 'the events');
  { Who closes the data connection himself can still go on. }
  Server.NoCaller := True;
  Server.After := '226 done' + CRLF;
  Loader.Text := '';
  Loader.Ftp.Retrieve('three');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Pos('226 done', Loader.Text) > 0) do;
  Loader.Ftp.DataConnection.Disconnect(True);
  Server.Say('200 and by the way' + CRLF);
  while Going(Loader.Idle) do;
  CheckEquals('con retr retr pwd retr pwd ', Loader.Log, 'the events');
  Loader.Free;
  Server.Free;
end;

{ A data connection that is reset }
type
  TResetSocket = class(TLSocket)
  public
    procedure Reset;
  end;

procedure TResetSocket.Reset;
var
  Linger: packed record
    {$IFDEF WINDOWS}On_, Seconds: Word;{$ELSE}On_, Seconds: Integer;{$ENDIF}
  end;
begin
  Linger.On_ := 1;
  Linger.Seconds := 0;
  fpSetSockOpt(Handle, SOL_SOCKET, SO_LINGER, @Linger, SizeOf(Linger));
  HardDisconnect(True);
end;

{ A part of a file is no file, whatever the server says about it and when. }
procedure TestBrokenData;

  procedure Once(AnswerFirst: Boolean);
  var
    Server: TFtpServer;
    Loader: TLoader;
  begin
    Server := TFtpServer.Create;
    Server.Data.Tcp.SocketClass := TResetSocket;
    Server.NoCaller := True;
    Server.After := '';
    Loader := NewLoader(Server);
    Loader.Ftp.Retrieve('one');
    while Going(Assigned(Server.Data.Socket) and (Pos('150 here', Loader.Text) > 0)) do;
    if AnswerFirst then
      Server.Say('226 done' + CRLF);
    while Going(not AnswerFirst or (Pos('226 done', Loader.Text) > 0)) do;
    Server.Data.Socket.SendMessage('a part');
    while Going(Loader.Got = 'a part') do;
    TResetSocket(Server.Data.Socket).Reset;
    Server.Data.Socket := nil;
    while Going(Loader.Errors > 0) do;
    Settle(3);
    if not AnswerFirst then
      Server.Say('226 done' + CRLF);
    while Going(Loader.Idle) do;
    CheckEquals('con no-retr ', Loader.Log, 'the events');
    { The next one is whole. }
    Server.NoCaller := False;
    Server.After := '226 done' + CRLF;
    Loader.Got := '';
    Loader.Ftp.Retrieve('two');
    while Going(Loader.Idle) do;
    CheckEquals('con no-retr retr ', Loader.Log, 'the events');
    Check(Loader.Got = FileOf('two'), 'the next file');
    Loader.Free;
    Server.Free;
  end;

begin
  Once(True);
  Once(False);
end;

{ The server closes the connection without an answer, or with one. }
procedure TestServerCloses;
var
  Server: TFtpServer;
  Loader: TLoader;
begin
  Server := TFtpServer.Create;
  Loader := NewLoader(Server);
  Loader.Ftp.MakeDirectory('x'); // which this server does not answer
  while Going(Server.Lines.Count = 1) do;
  Server.Socket.Disconnect(True);
  Server.Socket := nil;
  while Going(Loader.Errors > 0) do;
  CheckEquals('con no-mkd ', Loader.Log, 'the command has failed');
  CheckEquals('Connection lost|', Loader.AllErrors, 'and one error');
  Loader.Ftp.PresentWorkingDirectory;
  while Going(Loader.Errors > 1) do;
  CheckEquals('con no-mkd no-pwd ', Loader.Log, 'the next one fails as well');
  Check(Loader.Idle, 'nothing waits');
  Loader.Free;

  { After QUIT nothing has failed. }
  Loader := NewLoader(Server);
  Loader.Ftp.Quit;
  while Going(Loader.Happened('quit')) do;
  Server.Socket.Disconnect(True);
  Server.Socket := nil;
  while Going(Loader.Errors > 0) do;
  CheckEquals('con quit ', Loader.Log, 'the events of a normal end');
  CheckEquals('Connection lost|', Loader.AllErrors, 'the end');
  Loader.Free;

  { A file that the server has sent still comes. }
  Server.Early := True;
  Loader := NewLoader(Server);
  Loader.Ftp.Retrieve('one');
  while Going(Pos('226 done', Loader.Text) > 0) do;
  Server.Socket.Disconnect(True);
  Server.Socket := nil;
  while Going(Loader.Idle) do;
  Check(Loader.Got = FileOf('one'), 'the file, got ' + IntToStr(Length(Loader.Got)));
  CheckEquals('con retr ', Loader.Log, 'the events');
  Loader.Free;
  Server.Free;
end;

{ Telnet }

type
  TTelnet = class(TPlayer)
  protected
    procedure Receive(Socket: TLSocket);
    procedure Disconnect(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
  public
    Telnet: TLTelnetClient;
    Got: string;
    Reads, Closed, Errors: Integer;
    PieceSize: Integer; // 0: GetMessage, less than 0: nothing
    FreeOnError: Boolean;
    constructor Create(Server: TPeer);
    destructor Destroy; override;
    procedure Step; override;
  end;

constructor TTelnet.Create(Server: TPeer);
begin
  inherited Create;
  Telnet := TLTelnetClient.Create(nil);
  Telnet.Connection.Eventer := Server.Tcp.Eventer; // stays when the client is freed in an event
  Telnet.Timeout := 0;
  Telnet.OnReceive := Receive;
  Telnet.OnDisconnect := Disconnect;
  Telnet.OnError := Error; // or the errors are in the text
  Check(Telnet.Connect('127.0.0.1', Server.Port), 'connects');
  while Going(Telnet.Connected and Assigned(Server.Socket)) do;
end;

destructor TTelnet.Destroy;
begin
  Telnet.Free;
  inherited Destroy;
end;

procedure TTelnet.Step;
begin
  if Assigned(Telnet) then
    Telnet.CallAction;
end;

procedure TTelnet.Disconnect(Socket: TLSocket);
begin
  Inc(Closed);
end;

procedure TTelnet.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
  if FreeOnError then
    FreeAndNil(Telnet);
end;

procedure TTelnet.Receive(Socket: TLSocket);
var
  s: string;
  Buffer: array[0..999] of Char;
  n: Integer;
begin
  Inc(Reads);
  if PieceSize = 0 then
  begin
    Telnet.GetMessage(s);
    Got := Got + s;
  end
  else if PieceSize > 0 then
  begin
    n := Telnet.Get(Buffer, PieceSize);
    Got := Got + Part(Buffer, n);
  end;
end;

{ A part of the text, and the rest later }
procedure TestTelnetGet;
var
  Server: TPeer;
  Client: TTelnet;
  Buffer: array[0..999] of Char;
  n: Integer;
begin
  Server := TPeer.Create;
  Client := TTelnet.Create(Server);
  Client.PieceSize := 4;
  Server.Say('0123456789');
  while Going(Client.Reads = 1) do;
  CheckEquals('0123', Client.Got, 'the first part');
  Server.Say('abc');
  while Going(Client.Reads = 2) do;
  CheckEquals('01234567', Client.Got, 'the second part');
  n := Client.Telnet.Get(Buffer, 100);
  CheckEquals('89abc', Part(Buffer, n), 'the rest');
  CheckEquals(0, Client.Telnet.Get(Buffer, 100), 'no more');
  Server.Say('new');
  while Going(Client.Reads = 3) do;
  CheckEquals('01234567new', Client.Got, 'after everything was read');
  Client.Free;
  Server.Free;
end;

{ Commands and the byte 255 in the text, in pieces of any size }
procedure TestTelnetCommands;

  procedure Try_(const Sent, Wanted, Answer: string; Slow: Boolean);
  var
    Server: TPeer;
    Client: TTelnet;
  begin
    Server := TPeer.Create;
    Server.Slow := Slow;
    Client := TTelnet.Create(Server);
    Server.Say(Sent);
    while Going((Length(Client.Got) >= Length(Wanted)) and (Length(Server.Got) >= Length(Answer))) do;
    Settle(5);
    CheckEquals(Wanted, Client.Got, 'the text');
    CheckEquals(Answer, Server.Got, 'the answer');
    Client.Free;
    Server.Free;
  end;

var
  i: Integer;
begin
  for i := 0 to 1 do
  begin
    Try_('a'#255#255, 'a'#255, '', i = 1);
    Try_('a'#255#255'b', 'a'#255'b', '', i = 1);
    Try_(#255#255#255#255#255#255'b', #255#255#255'b', '', i = 1);
    Try_('a'#255#241'b'#255#249'c', 'abc', '', i = 1);
    Try_('a'#249'b', 'a'#249'b', '', i = 1);
    Try_('a'#255#253#1'b'#255#253#99'c', 'abc', #255#251#1#255#252#99, i = 1);
    Try_('a'#255#255#255#253#1'c', 'a'#255'c', #255#251#1, i = 1);
  end;
end;

procedure TestTelnetSend;
var
  Server: TPeer;
  Client: TTelnet;
  s: string;
begin
  Server := TPeer.Create;
  Client := TTelnet.Create(Server);
  Client.Telnet.LocalEcho := True;
  Client.Telnet.SendMessage('a'#255'b'#255#255#255'c'#255);
  while Going(Length(Server.Got) >= 13) do;
  CheckEquals('a'#255#255'b'#255#255#255#255#255#255'c'#255#255, Server.Got, 'every 255 twice');
  Client.Telnet.GetMessage(s);
  CheckEquals('a'#255'b'#255#255#255'c'#255, s, 'the echo');
  Client.Free;
  Server.Free;
end;

{ What did not reach a server does not go to the next one. }
procedure TestTelnetReconnect;
var
  Server, Other: TPeer;
  Client: TTelnet;
begin
  Server := TPeer.Create;
  Other := TPeer.Create;
  Client := TTelnet.Create(Server);
  Server.Say(#255);
  Settle(5);
  Client.Telnet.Disconnect(True);
  Client.Telnet.SendMessage('secret');
  Check(Client.Telnet.Connect('127.0.0.1', Other.Port), 'connects again');
  while Going(Assigned(Other.Socket) and Client.Telnet.Connected) do;
  Client.Telnet.SendMessage('hello');
  Other.Say(#253#1);
  while Going((Length(Other.Got) >= 5) and (Length(Client.Got) >= 2)) do;
  CheckEquals('hello', Other.Got, 'only what was for it');
  CheckEquals(#253#1, Client.Got, 'no half command');
  Client.Free;
  Other.Free;
  Server.Free;
end;

{ What the old server still says after Disconnect(False) is not shown, and not answered to the next one. }
procedure TestTelnetOld;
var
  Server, Other: TPeer;
  Client: TTelnet;
begin
  Server := TPeer.Create;
  Other := TPeer.Create;
  Client := TTelnet.Create(Server);
  Server.Socket.IgnoreRead := True; // it does not know yet
  Client.Telnet.Disconnect;
  Client.Telnet.Connect('127.0.0.1', Other.Port);
  while Going(Assigned(Other.Socket) and Client.Telnet.Connected) do;
  Server.Socket.SendMessage('old text'#255#253#1);
  Settle(5);
  Server.Socket.IgnoreRead := False;
  while Going(Server.Closed = 1) do;
  Settle(3);
  Other.Say('new');
  while Going(Length(Client.Got) >= 3) do;
  CheckEquals('new', Client.Got, 'the text');
  CheckEquals('', Other.Got, 'no answer for the other one');
  CheckEquals(0, Client.Errors + Client.Closed, 'and no events');
  Other.Socket.Disconnect(True);
  while Going(Client.Closed = 1) do;
  Client.Free;
  Other.Free;
  Server.Free;
end;

{ The server has gone, and the program frees the client in the event of the error. }
procedure TestTelnetFree;

  procedure Once(Answer: Boolean);
  var
    Server: TPeer;
    Client: TTelnet;
    s: string;
    i: Integer;
  begin
    Server := TPeer.Create;
    Client := TTelnet.Create(Server);
    Client.FreeOnError := True;
    Server.Deaf := True;
    Client.Telnet.SendMessage('not read');
    Settle(3);
    { Its questions are read before the end, and nobody can take the answers. }
    s := '';
    for i := 1 to 20 do
      s := s + #255#253#1'text';
    Server.Socket.SendMessage(s);
    Server.Socket.Disconnect(True);
    if not Answer then
      Client.Telnet.SendMessage('hello');
    while Going(not Assigned(Client.Telnet)) do;
    Settle(3);
    Client.Free;
    Server.Free;
  end;

begin
  Once(False);
  Once(True);
end;

procedure TestFtp;
begin
  RunOne('ftp: commands at once', TestQueue);
  RunOne('ftp: pipeline', TestPipeLine);
  RunOne('ftp: pipeline with files', TestPipeLineTransfers);
  RunOne('ftp: answers in pieces', TestPieces);
  RunOne('ftp: small reads', TestGet);
  RunOne('ftp: pasv', TestPasv);
  RunOne('ftp: no pasv', TestNoPasv);
  RunOne('ftp: early end', TestEarly);
  RunOne('ftp: early end in active mode', TestActiveEarly);
  RunOne('ftp: late close', TestLateClose);
  RunOne('ftp: 250', Test250);
  RunOne('ftp: put', TestPut);
  RunOne('ftp: active', TestActive);
  RunOne('ftp: active again and again', TestManyActive);
  RunOne('ftp: bad server', TestBadPut);
  RunOne('ftp: injection', TestInjection);
  RunOne('ftp: connects again', TestReconnect);
  RunOne('ftp: endless answer', TestEndless);
  RunOne('ftp: freed in an event', TestFreeInEvent);
  RunOne('ftp: freed while sending', TestFreeWhileSending);
  RunOne('ftp: freed while listening', TestFreeWhileListening);
  RunOne('ftp: connects in an event', TestConnectInEvent);
  RunOne('ftp: old connection', TestOldConnection);
  RunOne('ftp: old data connection', TestOldData);
  RunOne('ftp: connects in an error', TestConnectInError);
  RunOne('ftp: one answer too many', TestExtraAnswer);
  RunOne('ftp: broken data connection', TestBrokenData);
  RunOne('ftp: server closes', TestServerCloses);
  RunOne('telnet: get', TestTelnetGet);
  RunOne('telnet: commands', TestTelnetCommands);
  RunOne('telnet: send', TestTelnetSend);
  RunOne('telnet: connects again', TestTelnetReconnect);
  RunOne('telnet: old connection', TestTelnetOld);
  RunOne('telnet: freed in an event', TestTelnetFree);
end;

end.
