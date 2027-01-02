{ MIME Streams

  CopyRight (C) 2006-2008 Micha Nelissen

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

  This license has been modified. See File LICENSE.ADDON for more inFormation.
  Should you find these sources without a LICENSE File, please contact
  me at ales@chello.sk
}

unit lMimeStreams;

{$mode objfpc}{$H+}

interface

uses
  Classes;
  
const
  CRLF = #13#10;

type
  TStreamNotificationEvent = procedure(const aSize: Integer) of object;

  { TMimeOutputStream }

  TMimeOutputStream = class(TStream)
   protected
    FInputData: string;
    FNotificationEvent: TStreamNotificationEvent;
    function GetSize: Int64; override;
    procedure AddInputData(const s: string);
   public
    constructor Create(aNotificationEvent: TStreamNotificationEvent);
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(Offset: Longint; Origin: Word): Longint; overload; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; overload; override;
    procedure Reset;
  end;

  { TBogusStream }

  TBogusStream = class(TStream)
   protected
    FData: string;
    function GetSize: Int64; override;
   public
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(Offset: Longint; Origin: Word): Longint; overload; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; overload; override;
    procedure Reset;
  end;
  
  function EncodeMimeHeaderText(const s: string): string;
  function FoldMimeHeaderText(const s: string): string;
  
implementation

uses
  Math, Base64;

type
  TByteArray = array of Byte;

const
  // arti-studio: 998 are allowed, with the name of the header. After them TLSMTPClient begins a new line, which would
  // be a header of its own.
  MAX_HEADER_LINE = 900;

{ arti-studio: a text that is too long for a line of the head goes on in the next one, which begins with a space.
  That is one of the text, unless it has none in so many bytes. }
function FoldMimeHeaderText(const s: string): string;
var
  n, Start: Integer;
begin
  Result := s;
  Start := 1;
  while Length(Result) - Start >= MAX_HEADER_LINE do begin
    n := MAX_HEADER_LINE;
    while (n > 1) and (Result[Start + n] <> ' ') do
      Dec(n);
    if n = 1 then begin
      n := MAX_HEADER_LINE;
      Insert(' ', Result, Start + n);
    end;
    Insert(CRLF, Result, Start + n);
    Inc(Start, n + Length(CRLF));
  end;
end;

{ arti-studio: a text in the head of a mail has no line ends, which would begin another line of the head,
  and only ASCII. The rest is written as RFC 2047 says, in words that are short enough for a line and have whole
  characters. So is a text that is too long for a line. One that is not UTF-8 stays as it is, as nobody knows what it
  is, and is only folded. }
function EncodeMimeHeaderText(const s: string): string;
const
  MAX_WORD = 39;
var
  i, n, Start: Integer;
  Plain: Boolean = True;
  Text: string;
begin
  Text := s;
  for i := 1 to Length(Text) do
    if Text[i] in [#0..#31, #127] then
      Text[i] := ' '
    else if Text[i] > #127 then
      Plain := False;
  Result := FoldMimeHeaderText(Text);
  if Plain and (Length(Text) <= MAX_HEADER_LINE) then
    Exit;

  i := 1;
  while i <= Length(Text) do begin
    n := Utf8CodePointLen(@Text[i], Length(Text) - i + 1, False);
    if n <= 0 then
      Exit;
    Inc(i, n);
  end;

  Result := '';
  Start := 1;
  while Start <= Length(Text) do begin
    n := Min(MAX_WORD, Length(Text) - Start + 1);
    if Start + n <= Length(Text) then
      while Ord(Text[Start + n]) and $C0 = $80 do
        Dec(n);
    if Start > 1 then
      Result := Result + CRLF + ' ';
    Result := Result + '=?UTF-8?B?' + EncodeStringBase64(Copy(Text, Start, n)) + '?=';
    Inc(Start, n);
  end;
end;

{ TMimeOutputStream }

function TMimeOutputStream.GetSize: Int64;
begin
  Result := Length(FInputData);
end;

procedure TMimeOutputStream.AddInputData(const s: string);

{  function RightPos(const What, Where: string): Integer;
  var
    i, j: Integer;
  begin
    Result := 0;

    j := Length(What);
    for i := Length(Where) downto 1 do
      if Where[i] = What[j] then begin
        Dec(j);
        if j = 0 then Exit(i);
      end else
        j := Length(What);
  end;

var
  n: Integer;}
begin
{  n := RightPos(CRLF, s);
  if n > 0 then
    Inc(FLastCRLF, (Length(FInputData) - FLastCRLF) + n);}

  FInputData := FInputData + s;

{  while Length(FInputData) - FLastCRLF >= 74 do begin
    Insert(CRLF, FInputData, FLastCRLF + 75);
    Inc(FLastCRLF, 77);
  end;}
end;

constructor TMimeOutputStream.Create(aNotificationEvent: TStreamNotificationEvent);
begin
  inherited Create;
  
  FNotificationEvent := aNotificationEvent;
end;

function TMimeOutputStream.Read(var Buffer; Count: Longint): Longint;
begin
  if Assigned(FNotificationEvent) then
    FNotificationEvent(Count);

  Result := Min(Count, Length(FInputData));
  
  if Result <= 0 then
    Exit(0);
  
  Move(FInputData[1], Buffer, Result);
  Delete(FInputData, 1, Result);
end;

function TMimeOutputStream.Write(const Buffer; Count: Longint): Longint;
var
  s: string;
begin
  if Count <= 0 then
    Exit(0);

  SetLength(s, Count);
  Move(Buffer, s[1], Count);
  AddInputData(s);
  Result := Count;
end;

function TMimeOutputStream.Seek(Offset: Longint; Origin: Word): Longint;
begin
  Result := Offset;
end;

function TMimeOutputStream.Seek(const Offset: Int64; Origin: TSeekOrigin
  ): Int64;
begin
  Result := Offset;
end;

procedure TMimeOutputStream.Reset;
begin
  FInputData := '';
end;

{ TBogusStream }

function TBogusStream.GetSize: Int64;
begin
  Result := Length(FData);
end;

function TBogusStream.Read(var Buffer; Count: Longint): Longint;
begin
  Result := Min(Count, Length(FData));
  if Result <= 0 then
    Exit(0);
  
  Move(FData[1], Buffer, Result);
  Delete(FData, 1, Result);
end;

function TBogusStream.Write(const Buffer; Count: Longint): Longint;
var
  l: Integer;
begin
  if Count <= 0 then
    Exit(0);

  l := Length(FData);
  Result := Count;
  SetLength(FData, l + Count);
  Inc(l);
  Move(Buffer, FData[l], Count);
end;

function TBogusStream.Seek(Offset: Longint; Origin: Word): Longint;
begin
  Result := Offset;
end;

function TBogusStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  Result := Offset;
end;

procedure TBogusStream.Reset;
begin
  FData := '';
end;

end.

