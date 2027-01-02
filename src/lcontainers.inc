constructor TLFront.Create(const DefaultItem: __front_type__);
begin
  FEmptyItem:=DefaultItem;
  Clear;
end;

function TLFront.GetEmpty: Boolean;
begin
  Result:=FCount = 0;
end;

function TLFront.First: __front_type__;
begin
  Result:=FEmptyItem;
  if FCount > 0 then
    Result:=FItems[FBottom];
end;

function TLFront.Remove: __front_type__;
begin
  Result:=FEmptyItem;
  if FCount > 0 then begin
    Result:=FItems[FBottom];
    FItems[FBottom]:=FEmptyItem; // arti-studio: lets go of the text of a mail
    Dec(FCount);
    Inc(FBottom);
    if FBottom >= Length(FItems) then
      FBottom:=0;
  end;
end;

// arti-studio: a full queue was not noticed, and a mail to ten people lost its end
function TLFront.Insert(const Value: __front_type__): Boolean;
var
  i, OldLength: Integer;
begin
  Result:=True;
  OldLength:=Length(FItems);
  if FCount >= OldLength then begin
    if OldLength = 0 then
      SetLength(FItems, MAX_FRONT_ITEMS)
    else
      SetLength(FItems, OldLength * 2);
    for i:=0 to FBottom - 1 do begin // what had gone round to the start comes after the old end
      FItems[OldLength + i]:=FItems[i];
      FItems[i]:=FEmptyItem;
    end;
    FTop:=FBottom + FCount;
  end;
  if FTop >= Length(FItems) then
    FTop:=0;
  FItems[FTop]:=Value;
  Inc(FCount);
  Inc(FTop);
end;

procedure TLFront.Clear;
begin
  FItems:=nil;
  FCount:=0;
  FBottom:=0;
  FTop:=0;
end;

