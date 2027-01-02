{ Asynchronous process support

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

unit lProcess;

{$mode objfpc}{$h+}

interface

uses
  sysutils, classes, process, levents, pipes;

type
  TLInputPipeStream = class(TInputPipeStream)
  protected
    FEvent: TLHandle;
  public
    function Read(var Buffer; Count: longint): longint; override;
  end;

  TLOutputPipeStream = class(TOutputPipeStream)
  protected
    FEvent: TLHandle;
  public
    function Write(const Buffer; Count: longint): longint; override;          
  end;

  TLProcess = class(TProcess)
  protected
    FInputEvent: TLHandle;
    FOutputEvent: TLHandle;
    FStderrEvent: TLHandle;
    FEventer: TLEventer;

    function  GetOnNeedInput: TLHandleEvent;
    function  GetOnHasOutput: TLHandleEvent;
    function  GetOnHasStderr: TLHandleEvent;
    procedure SetOnNeedInput(NewOnInput: TLHandleEvent);
    procedure SetOnHasOutput(NewOnOutput: TLHandleEvent);
    procedure SetOnHasStderr(NewOnStderr: TLHandleEvent);
    procedure RenewEvent(var AEvent: TLHandle);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    
    procedure CloseInput; override;
    procedure CloseOutput; override;
    procedure CloseStderr; override;
    procedure Execute; override;

    // arti-studio: for a program that must not wait for the process, after Execute and with an
    // Eventer. Only for Unix, as the eventers cannot watch pipes on Windows.
    procedure SetNonBlocking;
    { the number of bytes, 0 at the end, -1 when there is nothing yet }
    function  ReadOutput(out ABuffer; ACount: longint): longint;
    function  ReadStderr(out ABuffer; ACount: longint): longint;
    { the number of bytes, 0 when the pipe is full, -1 when nobody reads it anymore }
    function  WriteInput(const ABuffer; ACount: longint): longint;

    property InputEvent: TLHandle read FInputEvent;
    property OutputEvent: TLHandle read FOutputEvent;
    property StderrEvent: TLHandle read FStderrEvent;
    property Eventer: TLEventer read FEventer write FEventer;
    property OnNeedInput: TLHandleEvent read GetOnNeedInput write SetOnNeedInput;
    property OnHasOutput: TLHandleEvent read GetOnHasOutput write SetOnHasOutput;
    property OnHasStderr: TLHandleEvent read GetOnHasStderr write SetOnHasStderr;
  end;

implementation

{$ifdef UNIX}
uses
  BaseUnix, lCommon;

// arti-studio: a process that has ended stays in the list of the system until somebody asks for
// its result. These ones were still running when their TLProcess was freed.
var
  Children: array of TPid;
  ChildrenLock: TRTLCriticalSection;

procedure AskChildren(ANew: TPid);
var
  I, lCount: integer;
  lStatus: cint;
  lResult: TPid;
begin
  EnterCriticalSection(ChildrenLock);
  try
    if ANew > 0 then
    begin
      SetLength(Children, Length(Children)+1);
      Children[High(Children)] := ANew;
    end;
    lCount := 0;
    for I := 0 to High(Children) do
    begin
      lResult := FpWaitPid(Children[I], @lStatus, WNOHANG);
      if (lResult = 0) or ((lResult < 0) and (fpgeterrno = ESysEINTR)) then
      begin
        Children[lCount] := Children[I];
        Inc(lCount);
      end;
    end;
    SetLength(Children, lCount);
  finally
    LeaveCriticalSection(ChildrenLock);
  end;
end;

function ReadPipe(AHandle: THandle; out ABuffer; ACount: longint): longint;
begin
  repeat
    Result := FpRead(AHandle, @ABuffer, ACount);
  until (Result >= 0) or (fpgeterrno <> ESysEINTR);
  if (Result < 0) and not IsBlockError(fpgeterrno) then
    Result := 0;
end;

function WritePipe(AHandle: THandle; const ABuffer; ACount: longint): longint;
{$ifdef LINUX}
var
  lSignal, lOld: TSigSet;
  lNoTime: TTimeSpec;
{$endif}
begin
  {$ifdef LINUX}
  // arti-studio: a process that does not read its input ended this program with SIGPIPE
  FpSigEmptySet(lSignal);
  FpSigAddSet(lSignal, SIGPIPE);
  FpSigEmptySet(lOld);
  FpSigProcMask(SIG_BLOCK, @lSignal, @lOld);
  {$endif}
  repeat
    Result := FpWrite(AHandle, @ABuffer, ACount);
  until (Result >= 0) or (fpgeterrno <> ESysEINTR);
  if (Result < 0) and IsBlockError(fpgeterrno) then
    Result := 0;
  {$ifdef LINUX}
  if (Result < 0) and (FpSigIsMember(lOld, SIGPIPE) = 0) then
  begin
    lNoTime.tv_sec := 0;
    lNoTime.tv_nsec := 0;
    FpSigTimedWait(lSignal, nil, @lNoTime);
  end;
  FpSigProcMask(SIG_SETMASK, @lOld, nil);
  {$endif}
end;
{$endif}

function TLInputPipeStream.Read(var Buffer; Count: longint): longint;
begin
  Result := inherited;
  FEvent.IgnoreRead := false;
end;

function TLOutputPipeStream.Write(const Buffer; Count: longint): longint;
begin
  Result := inherited;
  FEvent.IgnoreWrite := false;
end;

constructor TLProcess.Create(AOwner: TComponent);
begin
  inherited;

  FInputEvent := TLHandle.Create;
  FOutputEvent := TLHandle.Create;
  FStderrEvent := TLHandle.Create;
end;

destructor TLProcess.Destroy;
begin
  // arti-studio: before the pipes are closed, as the eventer may not forget them otherwise
  RenewEvent(FInputEvent);
  RenewEvent(FOutputEvent);
  RenewEvent(FStderrEvent);
  {$ifdef UNIX}
  if Running then
    AskChildren(Handle)
  else
    AskChildren(0);
  {$endif}
  inherited;
  FInputEvent.Free;
  FOutputEvent.Free;
  FStderrEvent.Free;
end;

// arti-studio: in an event the eventer frees a handle that has left it after the event. It was
// freed here a second time.
procedure TLProcess.RenewEvent(var AEvent: TLHandle);
var
  lOld: TLHandle;
begin
  lOld := AEvent;
  if lOld.Eventer = nil then exit;
  AEvent := TLHandle.Create;
  AEvent.OnRead := lOld.OnRead;
  AEvent.OnWrite := lOld.OnWrite;
  AEvent.OnError := lOld.OnError;
  AEvent.UserData := lOld.UserData;
  AEvent.Handle := THandle(-1);
  lOld.Eventer.UnregisterHandle(lOld);
  lOld.Handle := THandle(-1);
  lOld.OnRead := nil;
  lOld.OnWrite := nil;
  lOld.OnError := nil;
  lOld.Dispose := true;
  lOld.Free;
end;

procedure TLProcess.CloseInput;
begin
  RenewEvent(FInputEvent);
  inherited;
end;

procedure TLProcess.CloseOutput;
begin
  RenewEvent(FOutputEvent);
  inherited;
end;

procedure TLProcess.CloseStderr;
begin
  RenewEvent(FStderrEvent);
  inherited;
end;

procedure TLProcess.SetNonBlocking;
{$ifdef UNIX}

  procedure Prepare(AHandle: THandle);
  begin
    lCommon.SetBlocking(AHandle, false);
    // arti-studio: another process would have it as well, and keep the pipe open
    FpFcntl(AHandle, F_SETFD, 1); { FD_CLOEXEC }
  end;

begin
  if FInputEvent.Eventer <> nil then
  begin
    Prepare(FInputEvent.Handle);
    {$ifdef DARWIN}
    FpFcntl(FInputEvent.Handle, 73, 1); { F_SETNOSIGPIPE }
    {$endif}
  end;
  if FOutputEvent.Eventer <> nil then
    Prepare(FOutputEvent.Handle);
  if FStderrEvent.Eventer <> nil then
    Prepare(FStderrEvent.Handle);
end;
{$else}
begin
end;
{$endif}

function TLProcess.ReadOutput(out ABuffer; ACount: longint): longint;
begin
  Result := 0;
  if FOutputEvent.Eventer = nil then exit;
  {$ifdef UNIX}
  Result := ReadPipe(FOutputEvent.Handle, ABuffer, ACount);
  {$else}
  Result := Output.Read(ABuffer, ACount);
  {$endif}
end;

function TLProcess.ReadStderr(out ABuffer; ACount: longint): longint;
begin
  Result := 0;
  if FStderrEvent.Eventer = nil then exit;
  {$ifdef UNIX}
  Result := ReadPipe(FStderrEvent.Handle, ABuffer, ACount);
  {$else}
  Result := Stderr.Read(ABuffer, ACount);
  {$endif}
end;

function TLProcess.WriteInput(const ABuffer; ACount: longint): longint;
begin
  Result := -1;
  if FInputEvent.Eventer = nil then exit;
  {$ifdef UNIX}
  Result := WritePipe(FInputEvent.Handle, ABuffer, ACount);
  {$else}
  Result := Input.Write(ABuffer, ACount);
  {$endif}
end;

procedure TLProcess.Execute;
begin
  inherited;

  if (poUsePipes in Options) and (FEventer <> nil) then
  begin
    if Input <> nil then
    begin
      FInputEvent.Handle := Input.Handle;
      FInputEvent.IgnoreRead := true;
      FEventer.AddHandle(FInputEvent);
    end;
    if Output <> nil then
    begin
      FOutputEvent.Handle := Output.Handle;
      FOutputEvent.IgnoreWrite := true;
      FEventer.AddHandle(FOutputEvent);
    end;
    if Stderr <> nil then
    begin
      FStderrEvent.Handle := Stderr.Handle;
      FStderrEvent.IgnoreWrite := true;
      FEventer.AddHandle(FStderrEvent);
    end;
  end;
end;

function TLProcess.GetOnNeedInput: TLHandleEvent;
begin
  Result := FInputEvent.OnWrite;
end;

function TLProcess.GetOnHasOutput: TLHandleEvent;
begin
  Result := FOutputEvent.OnRead;
end;

function TLProcess.GetOnHasStderr: TLHandleEvent;
begin
  Result := FStderrEvent.OnRead;
end;

procedure TLProcess.SetOnNeedInput(NewOnInput: TLHandleEvent);
begin
  FInputEvent.OnWrite := NewOnInput;
end;

procedure TLProcess.SetOnHasOutput(NewOnOutput: TLHandleEvent);
begin
  FOutputEvent.OnRead := NewOnOutput;
end;

procedure TLProcess.SetOnHasStderr(NewOnStderr: TLHandleEvent);
begin
  FStderrEvent.OnRead := NewOnStderr;
end;

{$ifdef UNIX}
initialization
  InitCriticalSection(ChildrenLock);

finalization
  DoneCriticalSection(ChildrenLock);
{$endif}

end.
