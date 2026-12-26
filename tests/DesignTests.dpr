{ What the IDE of Arti Studio makes of the package. It is given the .dpk. }
program DesignTests;

{$APPTYPE CONSOLE}

uses
  SysUtils, Classes, TypInfo, Vcl.Forms, Ide.Components, Ide.Icons, Ide.Packages, Ide.Designer,
  DesignIntf, DesignEditors, lNetVcl, lNetComponents, lNetReg;

var
  Failed: Integer;

procedure Check(const Name: string; Good: Boolean);
begin
  if Good then
    WriteLn('ok   ', Name)
  else
  begin
    WriteLn('FAIL ', Name);
    Inc(Failed);
  end;
end;

procedure TestPackage(const FileName: string);
var
  List: TPackageList;
  Item: TPackage;
  I: Integer;
begin
  List := TPackageList.Create;
  try
    Item := List.Add(FileName);
    Check('no error: ' + Item.Error, Item.Error = '');
    Check('missing: ' + Item.Missing.CommaText, Item.Missing.Count = 0);
    Check('unit with Register: ' + Item.RegisterUnits.CommaText,
      SameText(Item.RegisterUnits.CommaText, 'lNetReg'));
    Check('pictures', Item.Icons.Count = 1);
    for I := 0 to Item.Icons.Count - 1 do
      LoadIcons(Item.Icons[I]);
  finally
    List.Free;
  end;
end;

procedure TestPalette;
var
  I, Count: Integer;
begin
  RegisterUnit('lNetReg', Register);
  Check('no errors: ' + RegisterErrors, RegisterErrors = '');
  Count := 0;
  for I := 0 to High(PaletteItems) do
    if PaletteItems[I].Page = 'lNet' then
    begin
      Inc(Count);
      if FindIcon(PaletteItems[I].ComponentClass.ClassName) = nil then
        Check('picture of ' + PaletteItems[I].ComponentClass.ClassName, False);
    end;
  Check('components: ' + IntToStr(Count), Count = 8);
  Check('unit of TLTCPComponent', SameText(UnitOfClass(TLTCPComponent), 'lNetComponents'));
end;



{ The object inspector offers a window for the file with the key. }
procedure TestKeyFile(Designer: TFormDesigner);
var
  Session: TLSSLSessionComponent;
  Found: IDesignerSelections;
  Prop: IProperty;
begin
  Session := TLSSLSessionComponent(Designer.AddComponent(TLSSLSessionComponent, Designer.Form,
    Bounds(300, 300, 0, 0)));
  Found := CreateSelectionList;
  Found.Add(Session);
  Prop := CreatePropertyEditor(FindPropertyEditor(Session, GetPropInfo(Session, 'KeyFile')),
    GetPropInfo(Session, 'KeyFile'), Found, Designer.Link);
  Check('a window for the file', paDialog in Prop.GetAttributes);
  Prop.SetValue('server.pem');
  Check('the file with the key', Session.KeyFile = 'server.pem');
end;

{ All components on a form, and the form file read again }
procedure TestDesigner;
var
  Form: TForm;
  Designer: TFormDesigner;
  Problems: TStringList;
  I: Integer;
  Text: string;
begin
  Form := TForm.CreateNew(nil);
  Problems := TStringList.Create;
  try
    Form.SetBounds(0, 0, 900, 700);
    Designer := TFormDesigner.Create(Form);
    Designer.Parent := Form;
    Designer.SetBounds(0, 0, 900, 700);
    Designer.LoadText('object Form1: TForm1' + LineEnding + '  ClientHeight = 600' + LineEnding +
      '  ClientWidth = 800' + LineEnding + 'end' + LineEnding, Problems);
    Form.Show;
    for I := 0 to High(PaletteItems) do
      if PaletteItems[I].Page = 'lNet' then
        Designer.AddComponent(PaletteItems[I].ComponentClass, Designer.Form,
          Bounds(8, 8 + 30 * (I mod 17), 200, 100));
    Text := Designer.Text;
    Designer.LoadText(Text, Problems);
    Check('no problems: ' + Problems.Text, Problems.Count = 0);
    Check('the same form file', Designer.Text = Text);
    Check('nothing is open', VclEventer.Count = 0);
    TestKeyFile(Designer);
  finally
    Problems.Free;
    Form.Free;
  end;
end;

begin
  Application.Initialize;
  TestPackage(ParamStr(1));
  TestPalette;
  TestDesigner;
  if Failed > 0 then
  begin
    WriteLn(Failed, ' failed');
    Halt(1);
  end;
  WriteLn('All tests of the package for the IDE passed');
end.
