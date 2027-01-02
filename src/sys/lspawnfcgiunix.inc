uses
  Classes, BaseUnix {$ifdef LINUX}, Syscall{$endif};

// arti-studio: nothing here may use the memory manager, which another thread may have been using
procedure CloseOtherHandles(const aExcept: Integer);
const
  MAX_HANDLES = 65536;
{$ifdef LINUX}
  CLOSE_RANGE = 436; // of Linux 5.9, the same number for all processors
{$endif}
var
{$if declared(FpGetRLimit)}
  Limit: TRLimit;
{$endif}
  i, Last: cint;
begin
{$ifdef LINUX}
  if aExcept < 3 then
    i:=do_syscall(CLOSE_RANGE, 3, -1, 0)
  else begin
    i:=do_syscall(CLOSE_RANGE, aExcept + 1, -1, 0);
    if (i = 0) and (aExcept > 3) then
      i:=do_syscall(CLOSE_RANGE, 3, aExcept - 1, 0);
  end;
  if i = 0 then
    Exit;
{$endif}
  Last:=MAX_HANDLES;
{$if declared(FpGetRLimit)}
  if (FpGetRLimit(RLIMIT_NOFILE, @Limit) = 0) and (Limit.rlim_cur < MAX_HANDLES) then
    Last:=Limit.rlim_cur;
{$endif}
  for i:=3 to Last - 1 do
    if i <> aExcept then
      FpClose(i);
end;

// arti-studio: gives 0 or the error of the system. The copy of this program that the fork makes went
// on with everything when something was wrong, and nobody was told. The socket listens already when
// this returns.
function SpawnFCGIProcess(App, Enviro: string; const aPort: Word;
  const aIntf: string = LADDR_ANY): Integer;
var
  Address: TInetSockAddr;
  Pipes: TFilDes;
  Sock, Opt, i: cint;
  Child: TPid;
  SL: TStringList;
  ppEnv: ppChar;
  Args: array[0..1] of pChar;
begin
  Sock:=fpSocket(AF_INET, SOCK_STREAM, 0);
  if Sock < 0 then
    Exit(LSocketError);

  // arti-studio: old connections would keep the port for a while after the program has ended
  Opt:=1;
  fpSetSockOpt(Sock, SOL_SOCKET, SO_REUSEADDR, @Opt, SizeOf(Opt));
  FillChar(Address, SizeOf(Address), 0);
  Address.sin_family:=AF_INET;
  Address.sin_port:=htons(aPort);
  Address.sin_addr.s_addr:=StrToNetAddr(aIntf);

  if (fpBind(Sock, @Address, SizeOf(Address)) <> 0) or (fpListen(Sock, 128) <> 0)
  or (FpPipe(Pipes) <> 0) then begin
    Result:=LSocketError;
    CloseSocket(Sock);
    Exit;
  end;
  FpFcntl(Pipes[1], F_SETFD, 1); // FD_CLOEXEC

  Args[0]:=pChar(App); // arti-studio: some programs crash without their own name
  Args[1]:=nil;
  SL:=TStringList.Create;
  while Length(Enviro) > 0 do begin
    i:=Pos(':', Enviro);
    if i = 0 then
      i:=Length(Enviro) + 1;
    SL.Add(Copy(Enviro, 1, i - 1));
    Delete(Enviro, 1, i);
  end;
  GetMem(ppEnv, SizeOf(pChar) * (SL.Count + 1));
  for i:=0 to SL.Count-1 do
    ppEnv[i]:=pChar(SL[i]);
  ppEnv[SL.Count]:=nil;

  Child:=FpFork;
  if Child = 0 then begin
    // arti-studio: another fork, as nobody would ask how the program has ended
    Child:=FpFork;
    if Child = 0 then begin
      FpDup2(Sock, StdInputHandle);
      FpFcntl(StdInputHandle, F_SETFD, 0);
      CloseOtherHandles(Pipes[1]);
      FpExecve(pChar(App), @Args, ppEnv);
    end;
    if Child <= 0 then begin
      Result:=fpGetErrno;
      FpWrite(Pipes[1], Result, SizeOf(Result));
    end;
    FpExit(127);
  end;

  Result:=0; // it went ok
  if Child < 0 then
    Result:=fpGetErrno;
  CloseSocket(Sock);
  FpClose(Pipes[1]);
  if Child > 0 then begin
    while (FpWaitPid(Child, i, 0) < 0) and (fpGetErrno = ESysEINTR) do;
    // arti-studio: the pipe ends without anything in it when the program has started
    repeat
      i:=FpRead(Pipes[0], Result, SizeOf(Result));
    until (i >= 0) or (fpGetErrno <> ESysEINTR);
    if i <> SizeOf(Result) then
      Result:=0;
  end;
  FpClose(Pipes[0]);
  FreeMem(ppEnv);
  SL.Free;
end;

