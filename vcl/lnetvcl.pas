{ Lets lNet wait for its sockets in the event loop of the VCL, so that a program with forms never
  calls CallAction. It takes the place of the unit lclnet, which does this for Lazarus.

  This unit is new. It has the same license as lNet, see LICENSE and LICENSE.ADDON. }
unit lNetVcl;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Vcl.Backend, lEvents, lNet;

type
  { TLVclEventer

    One event has to end before the next one of the same socket, also when a handler shows a
    message and the event loop goes on meanwhile. Other sockets do not wait for that. }

  TLVclEventer = class(TLEventer)
  private
    FPosted: Boolean;
    FPause: TBackendTimer;
    {$ifdef WINDOWS}
    FTimer: TBackendTimer;
    procedure Look;
    function LookOnce: Boolean;
    {$endif}
    procedure FreeUnused;
    procedure FreeLater;
  protected
    procedure HandleIgnoreWrite(aHandle: TLHandle); override;
    procedure HandleIgnoreRead(aHandle: TLHandle); override;
    procedure InternalUnplugHandle(aHandle: TLHandle); override;
  public
    destructor Destroy; override;
    function AddHandle(aHandle: TLHandle): Boolean; override;
    procedure UnregisterHandle(aHandle: TLHandle); override;
    procedure PauseHandle(aHandle: TLHandle); override;
    procedure EndPause; override;
  end;

{ The one that all components on forms share }
function VclEventer: TLVclEventer;
{ Gives a connection this eventer. It is closed when the program ends. }
procedure UseVclEventer(Connection: TLConnection);

implementation

uses
  {$ifdef WINDOWS}
  WinSock2,
  {$else}
  BaseUnix,
  {$endif}
  Sockets, Vcl.Controls;

type
  { What the eventer knows of a handle }
  TSocketWatch = class
  private
    FEventer: TLVclEventer;
    FHandle: TLHandle;
    FBusy: Boolean;
    {$ifndef WINDOWS}
    FWatch: TBackendWatch;
    {$endif}
    procedure Update;
    procedure Stop;
    procedure Ready(CanRead, CanWrite: Boolean);
  public
    destructor Destroy; override;
  end;

  { The connections that use the shared eventer }
  TConnections = class(TComponent)
  private
    FList: TFPList;
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Add(Connection: TLConnection);
    procedure DisconnectAll;
  end;

var
  SharedEventer: TLVclEventer;
  Connections: TConnections;

function VclEventer: TLVclEventer;
begin
  Result := SharedEventer;
end;

procedure UseVclEventer(Connection: TLConnection);
begin
  Connection.Eventer := SharedEventer;
  Connections.Add(Connection);
end;

{ To be called for an exception of an event. The other events of the VCL do the same. }
procedure TellException(Sender: TObject);
begin
  if Assigned(ControlExceptionHandler) then
    ControlExceptionHandler(Sender);
end;

{ TSocketWatch }

destructor TSocketWatch.Destroy;
begin
  Stop;
  inherited Destroy;
end;

{ The system must not be asked about a socket that is closed. }
procedure TSocketWatch.Stop;
begin
  {$ifndef WINDOWS}
  FWatch.Free;
  FWatch := nil;
  {$endif}
end;

{ While one event of the socket is handled, there is no other. None comes from one that is freed after
  the event of another socket, which may show a message for a long time. }
procedure TSocketWatch.Update;
{$ifndef WINDOWS}
var
  Sleeps: Boolean;
{$endif}
begin
  {$ifndef WINDOWS}
  if FWatch = nil then Exit;
  Sleeps := FBusy or FHandle.Freeing;
  FWatch.SetReading(not Sleeps and not FHandle.IgnoreRead);
  FWatch.SetWriting(not Sleeps and not FHandle.IgnoreWrite);
  {$endif}
end;

procedure TSocketWatch.Ready(CanRead, CanWrite: Boolean);
var
  Eventer: TLVclEventer;
  Error: LongInt;
  Size: TSockLen;
  InLoop: Boolean;
begin
  if FBusy then Exit;
  if FHandle.Dispose or FHandle.Freeing then
  begin
    Stop;
    Exit;
  end;
  { A handler may let go of all others. }
  Eventer := FEventer;
  Eventer.AddRef;
  FBusy := True;
  Update;
  InLoop := Eventer.FInLoop;
  Eventer.FInLoop := True;
  try
    try
      { A connection that was refused is only something to read on some systems. lNet looks for
        it when it can write. }
      if not CanWrite and not FHandle.IgnoreWrite then
      begin
        Error := 0;
        Size := SizeOf(Error);
        CanWrite := (fpGetSockOpt(FHandle.Handle, SOL_SOCKET, SO_ERROR, @Error, @Size) = 0) and
          (Error <> 0);
      end;
      if CanWrite and not FHandle.IgnoreWrite and Assigned(FHandle.OnWrite) then
        FHandle.OnWrite(FHandle);
      if CanRead and not FHandle.Dispose and not FHandle.Freeing and not FHandle.IgnoreRead and
        Assigned(FHandle.OnRead) then
        FHandle.OnRead(FHandle);
    except
      if (FHandle is TLSocket) and not FHandle.Freeing then
        TellException(TLSocket(FHandle).Creator)
      else
        TellException(Eventer);
    end;
  finally
    FBusy := False;
    if FHandle.Dispose then
      Stop
    else
      Update;
    Eventer.FInLoop := InLoop;
    { This may free the handle and this object. }
    if not InLoop then
      Eventer.FreeUnused;
    Eventer.DeleteRef;
  end;
end;

{ TLVclEventer }

destructor TLVclEventer.Destroy;
begin
  inherited Destroy;
  FPause.Free;
  {$ifdef WINDOWS}
  FTimer.Free;
  {$endif}
end;

function TLVclEventer.AddHandle(aHandle: TLHandle): Boolean;
var
  Watch: TSocketWatch;
begin
  Result := inherited AddHandle(aHandle);
  if not Result then Exit;
  Watch := TSocketWatch.Create;
  Watch.FEventer := Self;
  Watch.FHandle := aHandle;
  SetInternalData(aHandle, Watch);
  {$ifdef WINDOWS}
  if FTimer = nil then
    FTimer := Backend.CreateTimer(15, Look);
  {$else}
  Watch.FWatch := Backend.CreateWatch(aHandle.Handle, Watch.Ready);
  {$endif}
  Watch.Update;
end;

{ lNet calls this before it closes the socket. }
procedure TLVclEventer.UnregisterHandle(aHandle: TLHandle);
begin
  if GetInternalData(aHandle) <> nil then
    TSocketWatch(GetInternalData(aHandle)).Stop;
  { A socket that was closed outside of an event is freed from the event loop. Other eventers
    do so when they wait the next time. }
  if not FInLoop and not FPosted and (Self = SharedEventer) then
  begin
    FPosted := True;
    Backend.Post(FreeLater);
  end;
end;

procedure TLVclEventer.InternalUnplugHandle(aHandle: TLHandle);
begin
  if (aHandle.Eventer = Self) and not FInLoop then
  begin
    TObject(GetInternalData(aHandle)).Free;
    SetInternalData(aHandle, nil);
  end;
  inherited InternalUnplugHandle(aHandle);
end;

procedure TLVclEventer.HandleIgnoreWrite(aHandle: TLHandle);
begin
  if GetInternalData(aHandle) <> nil then
    TSocketWatch(GetInternalData(aHandle)).Update;
end;

procedure TLVclEventer.HandleIgnoreRead(aHandle: TLHandle);
begin
  HandleIgnoreWrite(aHandle);
end;

{ Nothing else would wake up the program when the pause is over. }
procedure TLVclEventer.PauseHandle(aHandle: TLHandle);
begin
  inherited PauseHandle(aHandle);
  if FPause = nil then
    FPause := Backend.CreateTimer(100, EndPause);
end;

procedure TLVclEventer.EndPause;
begin
  FreeAndNil(FPause);
  inherited EndPause;
end;

procedure TLVclEventer.FreeLater;
begin
  FPosted := False;
  if not FInLoop then
    FreeUnused;
end;

{ Frees the handles that are closed. An OnDisconnect may come from here. }
procedure TLVclEventer.FreeUnused;
begin
  AddRef;
  try
    try
      FreeHandles;
    except
      TellException(Self);
    end;
    { Those that were closed meanwhile }
    if (FClosedRoot <> nil) and not FInLoop and not FPosted and (Self = SharedEventer) then
    begin
      FPosted := True;
      Backend.Post(FreeLater);
    end;
    {$ifdef WINDOWS}
    if FRoot = nil then
      FreeAndNil(FTimer);
    {$endif}
  finally
    DeleteRef;
  end;
end;

{$ifdef WINDOWS}
{ The watches of the VCL are for files and pipes there. While data flows, this looks again and again,
  but leaves time for the windows. }
procedure TLVclEventer.Look;
var
  Start: QWord;
begin
  AddRef;
  try
    Start := GetTickCount64;
    while LookOnce and (GetTickCount64 - Start < 10) do ;
  finally
    DeleteRef;
  end;
end;

{ Tells if something has happened }
function TLVclEventer.LookOnce: Boolean;
var
  Watches: TFPList;
  Item: TLHandle;
  Reads, Writes, Errors: TFDSet;
  Time: TTimeVal;
  I: Integer;

  { Handling an event may free others. }
  function IsThere(Watch: TSocketWatch): Boolean;
  var
    Other: TLHandle;
  begin
    Other := FRoot;
    while (Other <> nil) and (GetInternalData(Other) <> Pointer(Watch)) do
      Other := Other.Next;
    Result := Other <> nil;
  end;

begin
  Result := False;
  Watches := TFPList.Create;
  try
    Item := FRoot;
    while Item <> nil do
    begin
      Watches.Add(GetInternalData(Item));
      Item := Item.Next;
    end;
    for I := 0 to Watches.Count - 1 do
    begin
      if not IsThere(TSocketWatch(Watches[I])) then Continue;
      Item := TSocketWatch(Watches[I]).FHandle;
      if Item.Dispose or Item.Freeing or (Item.IgnoreRead and Item.IgnoreWrite) then Continue;
      FD_ZERO(Reads);
      FD_ZERO(Writes);
      FD_ZERO(Errors);
      if not Item.IgnoreRead then
        FD_SET(Item.Handle, Reads);
      if not Item.IgnoreWrite then
        FD_SET(Item.Handle, Writes);
      { A connection that was refused. Urgent data would be there as well, again and again, as nobody takes it. }
      if Item.Connects then
        FD_SET(Item.Handle, Errors);
      Time.tv_sec := 0;
      Time.tv_usec := 0;
      if select(0, @Reads, @Writes, @Errors, @Time) <= 0 then Continue;
      Result := Result or not TSocketWatch(Watches[I]).FBusy;
      TSocketWatch(Watches[I]).Ready(FD_ISSET(Item.Handle, Reads),
        FD_ISSET(Item.Handle, Writes) or FD_ISSET(Item.Handle, Errors));
    end;
  finally
    Watches.Free;
  end;
end;
{$endif}

{ TConnections }

constructor TConnections.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FList := TFPList.Create;
end;

destructor TConnections.Destroy;
begin
  inherited Destroy;
  FList.Free;
end;

procedure TConnections.Add(Connection: TLConnection);
begin
  if FList.IndexOf(Connection) >= 0 then Exit;
  FList.Add(Connection);
  Connection.FreeNotification(Self);
end;

procedure TConnections.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  if (Operation = opRemove) and (FList <> nil) then
    FList.Remove(AComponent);
end;

procedure TConnections.DisconnectAll;
var
  I: Integer;
begin
  for I := 0 to FList.Count - 1 do
    TLConnection(FList[I]).Disconnect(True);
end;

initialization
  SharedEventer := TLVclEventer.Create;
  Connections := TConnections.Create(nil);

finalization
  { The VCL frees the forms after this, and lNet is gone by then. }
  Connections.DisconnectAll;
  Connections.Free;
  Connections := nil;
  { The last component that uses it frees it. }
  SharedEventer.FPosted := True;
  SharedEventer.DeleteRef;
  SharedEventer := nil;
end.
