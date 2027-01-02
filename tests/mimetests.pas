{ The MIME streams that a mail is made of }
unit MimeTests;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math, Base64, Testing, MailTools, lMimeWrapper, lMimeStreams;

procedure TestMime;

implementation

const
  CRLF = #13#10;

function ReadAll(Stream: TStream; Piece, Limit: Integer): string;
var
  Buffer: array[0..65535] of Char;
  n, Empty: Integer;
begin
  Result := '';
  Empty := 0;
  while (Stream.Size > 0) and (Length(Result) < Limit) and (Empty < 10) do
  begin
    n := Stream.Read(Buffer, Piece);
    if n <= 0 then
      Inc(Empty)
    else
      Empty := 0;
    Result := Result + Part(Buffer, n);
  end;
  Check(Empty < 10, 'the stream ends');
end;

{ The body of the only section, without the line ends of base64 }
function Decoded(const Mail: string): string;
var
  Lines: TStringList;
  i: Integer;
begin
  Result := Copy(Mail, Pos(CRLF + CRLF, Mail) + 4, MaxInt);
  Check(Copy(Result, Length(Result) - 1, 2) = CRLF, 'a line end at the end');
  Lines := TStringList.Create;
  Lines.Text := Result;
  Result := '';
  for i := 0 to Lines.Count - 1 do
  begin
    if (Length(Lines[i]) > 76) or ((i < Lines.Count - 1) and (Length(Lines[i]) <> 76)) then
      Check(False, 'line ' + IntToStr(i) + ' of ' + IntToStr(Lines.Count) + ' has ' + IntToStr(Length(Lines[i])));
    Result := Result + Lines[i];
  end;
  Lines.Free;
  Result := DecodeStringBase64(Result);
end;

function SomeText(Size: Integer): string;
var
  i: Integer;
begin
  SetLength(Result, Size);
  for i := 1 to Size do
    Result[i] := Char((i * 7 + i div 256) and 255);
end;

procedure TestBase64;
const
  PIECES: array[0..4] of Integer = (1, 7, 100, 4096, 65536);
var
  Mime: TMimeStream;
  Text, Mail: string;
  i, j, Size: Integer;
begin
  for i := 0 to High(PIECES) do
    for j := 1 to 60 do
    begin
      if j <= 40 then
        Text := SomeText(j * 3 - 2 + j mod 3) // around one and two lines
      else
        Text := SomeText(j * 97);
      Mime := TMimeStream.Create;
      Mime.AddTextSection(Text);
      Mime[0].Encoding := meBase64;
      Size := Mime.Size;
      Mail := ReadAll(Mime, PIECES[i], MaxInt);
      if Decoded(Mail) <> Text then
        Check(False, 'the text of ' + IntToStr(Length(Text)) + ' bytes in pieces of ' + IntToStr(PIECES[i]));
      if Size <> Length(Mail) then
        CheckEquals(Length(Mail), Size, 'the size for ' + IntToStr(Length(Text)) + ' bytes');
      Mime.Free;
    end;
  Check(True, 'done');
end;

{ After Reset nothing is left of a stream that was read in part. }
procedure TestReset;
var
  Mime: TMimeStream;
  Stream: TStringStream;
  First: string;
  i: Integer;
begin
  Stream := TStringStream.Create(SomeText(1000));
  Mime := TMimeStream.Create;
  Mime.AddStreamSection(Stream);
  Mime[0].Encoding := meBase64;
  First := ReadAll(Mime, 100, MaxInt);
  for i := 1 to 20 do
  begin
    Mime.Reset;
    ReadAll(Mime, 10 + i, 200 + i * 7);
    Mime.Reset;
    if ReadAll(Mime, 64, MaxInt) <> First then
      Check(False, 'the same again after ' + IntToStr(200 + i * 7) + ' bytes');
  end;
  Check(Decoded(First) = SomeText(1000), 'the data');
  Mime.Free;
  Stream.Free;
end;

{ A name cannot add lines to the head or end its quoted text. }
procedure TestNames;
var
  Mime: TMimeStream;
  Mail, Name: string;
  Lines: TStringList;
  i, Longest: Integer;
begin
  Name := 'a name.txt';
  {$IFDEF UNIX}
  Name := 'a"; x="b'#10'Evil: yes'#10'.txt';
  {$ENDIF}
  SaveText(Dir + Name, 'text');
  Mime := TMimeStream.Create;
  Mime.AddFileSection(Dir + Name);
  Mime.AddTextSection('hello');
  Mime[1].Description := 'one' + CRLF + 'Evil: yes' + CRLF + CRLF + 'body';
  Mail := ReadAll(Mime, 1000, MaxInt);
  CheckEquals(0, Pos(#10'Evil', Mail), 'no other line');
  CheckHas('Content-Description: one  Evil: yes    body' + CRLF, Mail, 'the description');
  {$IFDEF UNIX}
  CheckHas('; filename="a\"; x=\"b Evil: yes .txt"' + CRLF, Mail, 'the name');
  {$ENDIF}
  Mime.Free;
  { A long one has no line that SMTP would have to break. }
  Mime := TMimeStream.Create;
  Mime.AddTextSection('hello');
  Mime[0].Description := StringOfChar('a', 2000);
  Lines := TStringList.Create;
  Lines.Text := ReadAll(Mime, 1000, MaxInt);
  Longest := 0;
  for i := 0 to Lines.Count - 1 do
    Longest := Max(Longest, Length(Lines[i]));
  Check(Longest <= 998, 'no line of ' + IntToStr(Longest) + ' bytes');
  Lines.Free;
  Mime.Free;
  { Another file for the section }
  Mime := TMimeStream.Create;
  Mime.AddFileSection(Dir + Name);
  SaveText(Dir + 'other.txt', 'other');
  (Mime[0] as TMimeFileSection).FileName := Dir + 'other.txt';
  Mail := ReadAll(Mime, 1000, MaxInt);
  CheckHas('; filename="other.txt"' + CRLF, Mail, 'without the folder');
  CheckEquals('other', Decoded(Mail), 'the other file');
  Mime.Free;
  DeleteFile(Dir + Name);
end;

{ Several sections: the size, and an end after the last one }
procedure TestSections;
var
  Mime: TMimeStream;
  Mail: string;
  Size: Integer;
begin
  Mime := TMimeStream.Create;
  Mime.AddTextSection('hello' + CRLF + '.' + CRLF + 'bye');
  Mime.AddTextSection('');
  Mime.AddStreamSection(TStringStream.Create(SomeText(300)), True);
  Mime[2].Encoding := meBase64;
  Size := Mime.Size;
  Mail := ReadAll(Mime, 1000, MaxInt);
  CheckEquals(Length(Mail), Size, 'the size');
  CheckHas(CRLF + CRLF + 'hello' + CRLF + '.' + CRLF + 'bye' + CRLF + '--' + Mime.Boundary + CRLF, Mail, 'the text');
  CheckHas(CRLF + '--' + Mime.Boundary + '--' + CRLF, Mail, 'the end');
  Mime.Free;
end;

procedure TestMime;
begin
  RunOne('mime: base64', TestBase64);
  RunOne('mime: reset', TestReset);
  RunOne('mime: names', TestNames);
  RunOne('mime: sections', TestSections);
end;

end.
