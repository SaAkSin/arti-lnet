{ Puts the components of lNet in the palette of Arti Studio. Programs do not use this unit.

  This unit is new. It has the same license as lNet, see LICENSE and LICENSE.ADDON. }
unit lNetReg;

interface

procedure Register;

implementation

{$R lNetReg.dcr}

uses
  Classes, Vcl.Dialogs, DesignIntf, DesignEditors, lNetComponents;

type
  { A file with keys and certificates }
  TKeyFileProperty = class(TStringProperty)
  public
    procedure Edit; override;
    function GetAttributes: TPropertyAttributes; override;
  end;

procedure TKeyFileProperty.Edit;
var
  Dialog: TOpenDialog;
begin
  Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := 'PEM files|*.pem;*.crt;*.cer;*.key|All files|*';
    Dialog.FileName := GetValue;
    if Dialog.Execute then
      SetValue(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

function TKeyFileProperty.GetAttributes: TPropertyAttributes;
begin
  Result := [paDialog, paMultiSelect, paRevertable];
end;

procedure Register;
begin
  RegisterComponents('lNet', [TLTCPComponent, TLUDPComponent, TLHTTPClientComponent,
    TLHTTPServerComponent, TLFTPClientComponent, TLSMTPClientComponent,
    TLTelnetClientComponent, TLSSLSessionComponent]);
  RegisterPropertyEditor(TypeInfo(AnsiString), TLSSLSessionComponent, 'CAFile',
    TKeyFileProperty);
  RegisterPropertyEditor(TypeInfo(AnsiString), TLSSLSessionComponent, 'KeyFile',
    TKeyFileProperty);
end;

end.
