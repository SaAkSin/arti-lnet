{ Tests of SMTP, FTP, Telnet, TLS and MIME. The servers are small ones in the same loop, which say what a test needs.
  The first argument is a file with a key and a certificate for TLS, the second a part of the names of the tests to run. }
program MailTests;

{$mode delphi}{$H+}
{$APPTYPE CONSOLE}

uses
  SysUtils, Testing, MailTools, SmtpTests, FtpTests, MimeTests, TlsTests;

begin
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'mailfiles' + PathDelim;
  KeyFile := ParamStr(1);
  Filter := ParamStr(2);
  TestSmtp;
  TestFtp;
  TestMime;
  TestTls;
  WriteLn(Checks, ' checks, ', Failures, ' failed');
  if Failures > 0 then
    Halt(1);
end.
