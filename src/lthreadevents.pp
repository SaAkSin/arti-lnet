unit lThreadEvents;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs,
  lNet, lEvents;
  
type
  TLThreadedEventer = class;

  { TWorkThread }

  TLWorkThread = class(TThread)
   private
    FEventer: TLEventer;
    FWorking: Boolean;
    FQuit: Boolean;
    FOwner: TLThreadedEventer;
    FNew: TFPList; // arti-studio: handles that the thread still has to take over
    FHolding: Boolean;
    FHeld: string; // arti-studio: an error that came meanwhile
    procedure PassError(const msg: string; Sender: TLEventer);
   public
    constructor Create(CreateSuspended: Boolean; const StackSize: SizeUInt=
                     DefaultStackSize);
    destructor Destroy; override;
    procedure Execute; override;
    property Working: Boolean read FWorking;
    property Quit: Boolean read FQuit write FQuit;
    property Eventer: TLEventer read FEventer;
  end;

  { TLThreadedEventer }

  TLThreadedEventer = class(TLEventer)
   protected
    FWorkThread: array of TLWorkThread;
    FThreadCount: Integer;
    FThreadsCreated: Boolean;
    FTimeout: Integer;
    FLock: TCriticalSection; // arti-studio: for the lists of new handles
    FThreadsEnded: Boolean;
    procedure CreateWorkThreads(aEventerClass: TLEventerClass);
    
    function GetWorkThread(const i: Integer): TLWorkThread;
    function GetCount: Integer; override;
    function GetTimeout: Integer; override;
    procedure SetTimeout(const aValue: Integer); override;
    procedure SetThreadCount(const aValue: Integer);
    procedure SetWait(aThread: TLWorkThread);
    procedure HandleDispose(aHandle: TLHandle); override;
    procedure InternalUnplugHandle(aHandle: TLHandle); override;
    procedure TakeHandles(aThread: TLWorkThread);
    procedure EndThreads;
   public
    constructor Create(const aThreadCount: Integer);
    constructor Create; override;
    destructor Destroy; override;
    { AddHandle is called from within lNet unit as FEventer.AddHandle
      base on TLConnection's eventer, which means this eventer }
    function AddHandle(aHandle: TLHandle): Boolean; override;
    function CallAction: Boolean; override;
    procedure StopThreads; override;
   public
    property WorkThreads[i: Integer]: TLWorkThread read GetWorkThread;
    property ThreadCount: Integer read FThreadCount write SetThreadCount;
  end;
  TLThreadedEventerClass = class of TLThreadedEventer;

implementation

const
  MAX_WAIT = 50; // arti-studio: ms until a thread sees a new handle

{ TLWorkThread }

constructor TLWorkThread.Create(CreateSuspended: Boolean;
  const StackSize: SizeUInt);
begin
  FWorking := True; // needed for special case
  FNew := TFPList.Create;
  
  inherited Create(CreateSuspended, StackSize);
end;

destructor TLWorkThread.Destroy;
begin
  FEventer.Free;

  inherited Destroy;
  FNew.Free;
end;

// arti-studio: the handler is called in this thread, like all others
procedure TLWorkThread.PassError(const msg: string; Sender: TLEventer);
begin
  if FHolding then
    FHeld := msg
  else if Assigned(FOwner) and Assigned(FOwner.OnError) then
    FOwner.OnError(msg, FOwner);
end;

procedure TLWorkThread.Execute;
begin
  FWorking := True;
  
  // arti-studio: an exception of a handler ended the thread, and its sockets got no events anymore
  while not FQuit do
    try
      try
        FOwner.TakeHandles(Self);
        FEventer.CallAction;
      except
        on E: Exception do
          PassError(E.Message, FEventer);
      end;
    except
      // the handler of OnError has raised one itself
    end;

  FWorking := False;
  FQuit := False; // auto-flip
end;

{ TLThreadedEventer }

procedure TLThreadedEventer.CreateWorkThreads(aEventerClass: TLEventerClass);
var
  i: Integer;
begin
  SetLength(FWorkThread, FThreadCount);

  for i := 0 to FThreadCount - 1 do begin
    FWorkThread[i] := TLWorkThread.Create(True);
    FWorkThread[i].FOwner := Self;
    FWorkThread[i].FEventer := aEventerClass.Create;
    FWorkThread[i].FEventer.OnError := @FWorkThread[i].PassError;
    SetWait(FWorkThread[i]);
    FWorkThread[i].Start;
  end;
  
  FThreadsCreated := True;
end;

function TLThreadedEventer.GetWorkThread(const i: Integer): TLWorkThread;
begin
  Result := FWorkThread[i];
end;

function TLThreadedEventer.GetCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FWorkThread) do // arti-studio: there are none before the first handle
    Result := Result + FWorkThread[i].Eventer.Count + FWorkThread[i].FNew.Count;
end;

function TLThreadedEventer.GetTimeout: Integer;
begin
  Result := FTimeout;
end;

procedure TLThreadedEventer.SetTimeout(const aValue: Integer);
var
  i: Integer;
begin
  if aValue < 0 then
    raise Exception.Create('TThreadedEventer must have Timeout >= 0');

  FTimeout := aValue;
  if FThreadsCreated then
    for i := 0 to FThreadCount - 1 do
      SetWait(FWorkThread[i]);
end;

// arti-studio: nobody wakes up a thread for a new handle, so it does not wait for long
procedure TLThreadedEventer.SetWait(aThread: TLWorkThread);
begin
  if FTimeout < MAX_WAIT then
    aThread.Eventer.Timeout := FTimeout
  else
    aThread.Eventer.Timeout := MAX_WAIT;
end;

procedure TLThreadedEventer.SetThreadCount(const aValue: Integer);
begin
  if FThreadsCreated then // arti-studio: they all run already
    Exit;
  if aValue > 0 then
    FThreadCount := aValue
  else
    FThreadCount := 1;
end;

constructor TLThreadedEventer.Create(const aThreadCount: Integer);
begin
  inherited Create;

  FLock := TCriticalSection.Create;
  FTimeout := 50; // default, good enough
  SetThreadCount(aThreadCount);
end;

constructor TLThreadedEventer.Create;
begin
  Create(1);
end;

destructor TLThreadedEventer.Destroy;
var
  i: Integer;
begin
  if FThreadsCreated then begin
    EndThreads;
    for i := 0 to FThreadCount - 1 do
      while FWorkThread[i].FNew.Count > 0 do
        TLHandle(FWorkThread[i].FNew[0]).Free;

    for i := 0 to FThreadCount - 1 do begin
      FWorkThread[i].FOwner := nil;
      // arti-studio: an event has freed the last connection. This thread cannot wait for itself.
      if FWorkThread[i].ThreadID = GetCurrentThreadId then
        FWorkThread[i].FreeOnTerminate := True
      else
        FWorkThread[i].Free;
    end;
  end;

  inherited Destroy;
  FLock.Free;
end;

// arti-studio: waits for them, apart from the one that calls this in an event. That one ends after the event.
procedure TLThreadedEventer.EndThreads;
var
  i: Integer;
begin
  if FThreadsEnded then // nobody can wait twice for a thread
    Exit;
  FThreadsEnded := True;
  for i := 0 to High(FWorkThread) do // tell them all to quit at once, so we wait max DEF_TIMEOUT ms
    if FWorkThread[i].Working then
      FWorkThread[i].Quit := True;
  for i := 0 to High(FWorkThread) do
    if FWorkThread[i].ThreadID <> GetCurrentThreadId then
      FWorkThread[i].WaitFor;
end;

// arti-studio: a connection that goes away calls this, as the threads work with its sockets
procedure TLThreadedEventer.StopThreads;
begin
  if FReferences <= 1 then
    EndThreads;
end;

// arti-studio: TakeHandles looks at Dispose, and the list of closed handles knows no lock
procedure TLThreadedEventer.HandleDispose(aHandle: TLHandle);
begin

end;

// arti-studio: one that no thread has taken over yet
procedure TLThreadedEventer.InternalUnplugHandle(aHandle: TLHandle);
var
  i: Integer;
begin
  FLock.Enter;
  try
    for i := 0 to High(FWorkThread) do
      FWorkThread[i].FNew.Remove(aHandle);
    inherited InternalUnplugHandle(aHandle);
  finally
    FLock.Leave;
  end;
end;

// arti-studio: a handle changes the eventer while nobody else can add it. What calls the program or
// needs the lock of TLHandle.Free comes after the lock.
procedure TLThreadedEventer.TakeHandles(aThread: TLWorkThread);
var
  Temp, Closed: TLHandle;
  Found: Boolean;
  Problem: string;
begin
  repeat
    Closed := nil;
    FLock.Enter;
    aThread.FHolding := True;
    try
      Found := aThread.FNew.Count > 0;
      if Found then begin
        Temp := TLHandle(aThread.FNew[0]);
        InternalUnplugHandle(Temp);
        if Temp.Dispose then
          Closed := Temp
        else
          aThread.Eventer.AddHandle(Temp);
      end;
    finally
      aThread.FHolding := False;
      FLock.Leave;
    end;
    if Assigned(Closed) then
      Closed.Free;
    Problem := aThread.FHeld;
    aThread.FHeld := '';
    if Problem <> '' then
      aThread.PassError(Problem, aThread.Eventer);
  until not Found or aThread.Quit; // OnError may have freed this object
end;

function TLThreadedEventer.AddHandle(aHandle: TLHandle): Boolean;
var
  i, j, n, c: Integer;
  Own: Boolean;
begin
  Result := False;
  FLock.Enter;
  try
    if not FThreadsCreated then
      CreateWorkThreads(BestEventerClass);

    { Find the thread with lowest count }
    c := High(Integer);
    j := 0;
    for i := 0 to FThreadCount - 1 do begin
      n := FWorkThread[i].Eventer.Count + FWorkThread[i].FNew.Count;
      if n < c then begin
        c := n;
        j := i;
      end;
    end;
    { And add the new handle to it }
    Own := FWorkThread[j].ThreadID = GetCurrentThreadId;
    if not Own then begin
      // arti-studio: an eventer knows no lock, so only its thread changes it. Sockets stay as they
      // are: one that blocks would stop all others of the thread.
      Result := not Assigned(aHandle.Eventer);
      if Result then begin
        SetHandleEventer(aHandle);
        FWorkThread[j].FNew.Add(aHandle);
      end;
    end;
  finally
    FLock.Leave;
  end;
  if Own then
    Result := FWorkThread[j].Eventer.AddHandle(aHandle);
end;

function TLThreadedEventer.CallAction: Boolean;
begin
  Result := inherited;

  Sleep(FTimeout);
end;

end.

