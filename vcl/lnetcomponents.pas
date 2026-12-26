{ lNetComponents v0.6.0

  CopyRight (C) 2004-2008 Ales Katona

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


unit lNetComponents;

{ Changed for Arti Studio on 2026-12-26: the components use the event loop of the VCL. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils,
  lNetVcl, lNet, lTelnet, lFTP, lSMTP, lHTTP, lNetSSL;
  
type

  { TLTCPComponent }

  TLTCPComponent = class(TLTcp)
  public
    constructor Create(aOwner: TComponent); override;
  published
    property Host;
    property Port;
    property OnReceive;
    property OnError;
    property OnDisconnect;
    property OnConnect;
    property OnAccept;
    property OnCanSend;
    property Timeout;
    property ReuseAddress;
    property Session;
  end;
  
  { TLUDPComponent }

  TLUDPComponent = class(TLUdp)
  public
    constructor Create(aOwner: TComponent); override;
  published
    property Host;
    property Port;
    property OnReceive;
    property OnError;
    property Timeout;
    property Session;
    property ReuseAddress;
  end;
  
  { TLTelnetClientComponent }
  
  TLTelnetClientComponent = class(TLTelnetClient)
  public
    constructor Create(aOwner: TComponent); override;
  published
    property Host;
    property Port;
    property OnConnect;
    property OnDisconnect;
    property OnReceive;
    property OnError;
    property Timeout;
    property LocalEcho;
    property Session;
  end;

  { TLFTPClientComponent }

  TLFTPClientComponent = class(TLFTPClient)
  public
    constructor Create(aOwner: TComponent); override;
  published
    property Host;
    property Port default 21;
    property OnConnect;
    property OnSent;
    property OnReceive;
    property OnControl;
    property OnError;
    property OnSuccess;
    property OnFailure;
    property StatusSet default [fsNone..fsLast];
    property PipeLine;
    property StartPort;
    property TransferMethod;
    property Timeout;
    property Session;
  end;
  
  { TLSMTPCientComponent }

  TLSMTPClientComponent = class(TLSMTPClient)
  public
    constructor Create(aOwner: TComponent); override;
  published
    property Host;
    property Port default 25;
    property OnConnect;
    property OnReceive;
    property OnDisconnect;
    property OnError;
    property OnSent;
    property OnSuccess;
    property OnFailure;
    property StatusSet default [ssNone..ssLast];
    property PipeLine;
    property Timeout;
    property Session;
  end;
  
  { TLHTTPClientComponent }

  TLHTTPClientComponent = class(TLHTTPClient)
   public
    constructor Create(aOwner: TComponent); override;
   published
    property Host;
    property Method default hmGet;
    property Port default 80;
    property URI;
    property OnCanWrite;
    property OnDoneInput;
    property OnInput;
    property OnProcessHeaders;
    property OnDisconnect;
    property OnError;
    property Timeout;
    property Session;
  end;
  
  { TLHTTPServerComponent }

  TLHTTPServerComponent = class(TLHTTPServer)
   public
    constructor Create(aOwner: TComponent); override;
   published
    property Host;
    property Port default 80;
    property ServerSoftware;
    property OnAccess;
    property OnReceive;
    property OnError;
    property OnDisconnect;
    property OnAccept;
    property Timeout;
    property Session;
  end;
  
  { TLSSLSessionComponent }

  TLSSLSessionComponent = class(TLSSLSession)
   protected
    procedure CreateSSLContext; override;
    procedure Loaded; override;
   published
    property Password;
    property CAFile;
    property KeyFile;
    property Method;
    property SSLActive default True;
    property OnSSLConnect;
    property OnSSLAccept;
  end;

implementation

{ TLTCPComponent }

constructor TLTCPComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(Self);
end;

{ TLUDPComponent }

constructor TLUDPComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(Self);
end;

{ TLTelnetClientComponent }

constructor TLTelnetClientComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(Connection);
end;

{ TLFTPClientComponent }

constructor TLFTPClientComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(ControlConnection.Connection);
  UseVclEventer(DataConnection);
end;

{ TLSMTPCientComponent }

constructor TLSMTPClientComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(Connection);
end;

{ TLHTTPClientComponent }

constructor TLHTTPClientComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(Self);
end;

{ TLHTTPServerComponent }

constructor TLHTTPServerComponent.Create(aOwner: TComponent);
begin
  inherited Create(aOwner);
  UseVclEventer(Self);
end;

{ TLSSLSessionComponent }

procedure TLSSLSessionComponent.CreateSSLContext;
begin
  { The form file has the key file and its password one after the other. }
  if ComponentState * [csDesigning, csLoading] = [] then
    inherited CreateSSLContext;
end;

procedure TLSSLSessionComponent.Loaded;
begin
  inherited Loaded;
  CreateSSLContext;
end;

end.
