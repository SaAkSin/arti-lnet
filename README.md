# lNet
> 아띠 스튜디오 패키지로 만든 lNet. TCP, UDP와 그 위의 HTTP, FTP, SMTP, 텔넷, TLS를 다루는 컴포넌트입니다

연결을 기다리는 동안 프로그램이 멈추지 않습니다. 연결되거나 자료가 오면 이벤트가 옵니다. 폼에 놓으면 VCL의 이벤트 루프가 소켓을 함께 기다리므로 스레드도, `CallAction`을 부르는 반복문도 필요 없습니다. macOS, 리눅스, 윈도우즈에서 됩니다.

소스는 Aleš Katona의 [lNet](https://github.com/almindor/lnet) 0.6.6(커밋 `b66c1c6`)에서 가져와 고쳤습니다. 원본 프로젝트가 만든 공식 패키지는 아닙니다. 바꾼 것은 [원본과 다른 점](#원본과-다른-점)에 있습니다.

## 설치

아띠 스튜디오의 **Component > Install Packages**에서 **Add from GitHub...**를 누르고 `saaksin/arti-lnet`을 더합니다. 팔레트에 **lNet** 쪽이 생깁니다.

폼에 놓지 않고 코드에서만 쓰려면 **Project > Manage Packages...**나 터미널에서 설치합니다.

```sh
arti add saaksin/arti-lnet
```

[Paravel](https://github.com/SaAkSin/Paravel)도 0.6.0부터 이 패키지를 씁니다. 0.5.0까지는 lNet이 Paravel 안에 들어 있어, 함께 설치하면 `arti`가 이름이 같은 유닛이 있다고 알리고 멈춥니다. Paravel을 먼저 올리세요.

## 사용 예

받은 글을 그대로 돌려주는 서버입니다. `TLTCPComponent`를 폼에 놓고 `Port`를 정한 다음 이벤트를 씁니다.

```pascal
procedure TForm1.FormCreate(Sender: TObject);
begin
  LTCPComponent1.Listen;
end;

procedure TForm1.LTCPComponent1Receive(aSocket: TLSocket);
var
  Text: string;
begin
  if aSocket.GetMessage(Text) > 0 then
    aSocket.SendMessage(Text);
end;

procedure TForm1.LTCPComponent1Error(const msg: string; aSocket: TLSocket);
begin
  Memo1.Lines.Add(msg);
end;
```

클라이언트는 `Listen` 대신 `Connect`를 부르고, `OnConnect`가 온 다음에 보냅니다.

| 컴포넌트 | 하는 일 |
| --- | --- |
| `TLTCPComponent` | TCP 서버와 클라이언트 |
| `TLUDPComponent` | UDP |
| `TLHTTPClientComponent`, `TLHTTPServerComponent` | HTTP/1.1 클라이언트와 서버. 파일과 CGI는 `lwebserver` 유닛의 `TFileHandler`, `TCGIHandler`를 `RegisterHandler`로 더합니다 |
| `TLFTPClientComponent` | FTP |
| `TLSMTPClientComponent` | 메일 보내기 |
| `TLTelnetClientComponent` | 텔넷 |
| `TLSSLSessionComponent` | TLS. 다른 컴포넌트의 `Session`에 이것을 넣습니다. OpenSSL 라이브러리가 있어야 합니다 |

폼이 없는 프로그램은 `lNet` 유닛의 `TLTcp`, `TLUdp` 등을 만들고 `CallAction`을 되풀이해 부릅니다. 이때는 리눅스에서 epoll, macOS에서 kqueue, 윈도우즈에서 소켓 드라이버(AFD)와 IOCP를 씁니다. 그래서 연결이 많아도 기다리는 데 드는 시간이 늘지 않습니다. `src`의 유닛은 VCL 없이 Free Pascal만으로도 컴파일됩니다.

## 알아 둘 것

- `Send`와 `SendMessage`는 자료의 일부만 보낼 수 있습니다. 보낸 바이트 수를 돌려주므로, 나머지는 `OnCanSend`가 왔을 때 이어서 보냅니다.
- 호스트 이름을 찾는 동안에는 프로그램이 멈춥니다. IP 주소로 연결하면 멈추지 않습니다.
- **TLS 클라이언트는 서버의 인증서를 확인하지 않습니다.** 서버 이름(SNI)도 보내지 않습니다. 원본도 같습니다. 엿듣는 것은 막지만 가짜 서버는 가려내지 못하므로, 인터넷의 HTTPS 주소를 부르는 데는 쓰지 마세요.
- FTP, 텔넷과 TLS 없는 SMTP, HTTP는 암호와 내용을 그대로 보냅니다.
- FTP와 SMTP 컴포넌트는 `OnControl`이나 `OnReceive` 이벤트에서 `GetMessage`를 불러야 다음 단계로 넘어갑니다.
- 동시에 오는 연결이 많은 서버는 `ListenBacklog`를 키웁니다. 기본값 5는 윈도우즈에서 특히 작습니다.
- 윈도우즈에서 폼에 놓은 컴포넌트는 15밀리초마다 소켓을 살펴봅니다. 답이 그만큼 늦을 수 있습니다.

## 원본과 다른 점

VCL에 맞게 바꾼 것:

- 라자루스의 LCL에 맞춘 유닛 대신, VCL의 이벤트 루프로 기다리는 `lNetVcl`을 새로 만들었습니다. 한 소켓의 이벤트가 끝나야 그 소켓의 다음 이벤트가 옵니다. 이벤트 안에서 메시지 창을 띄워도 다른 소켓은 계속 움직입니다.
- 팔레트 아이콘을 아띠 스튜디오의 모양으로 새로 그렸습니다.
- 디자이너에서는 `TLSSLSessionComponent`가 OpenSSL을 부르지 않습니다. 인증서 파일이 없어도 폼이 열립니다.
- 오류 문장은 언제나 UTF-8입니다.
- 윈도우즈에서 연결이 많아도 느려지지 않는 `TLAfdEventer`를 새로 만들었습니다. 원본에는 `select`만 있습니다.

고친 버그:

- HTTP 서버가 `GET /../파일`에 문서 폴더 밖의 파일을 내주었습니다. 지금은 403으로 답합니다.
- HTTP 서버가 `%20`이나 한글이 든 주소의 파일을 찾지 못했습니다.
- HTTP 서버가 음수로 적힌 길이를 받으면 버퍼 밖을 읽을 수 있었습니다.
- HTTP 서버에서 `MimeTypeFile`을 정하지 않으면 파일을 내줄 때 오류가 났습니다.
- HTTP 클라이언트가 두 번째 응답부터 상태 번호를 첫 응답의 것으로 알렸습니다.
- SMTP에서 점 하나만 있는 줄이 메일을 끝냈고, 그 뒤의 글이 명령으로 읽혔습니다.
- TLS 서버에 연결이 와도 `OnAccept`가 오지 않았습니다.
- 이벤트 안에서 컴포넌트를 해제하면 오류가 났습니다.
- `Disconnect(False)`가 소켓을 닫지 않았습니다.
- macOS에서 IPv4 주소로 UDP를 보내지 못했습니다. 상대가 먼저 닫은 연결을 닫을 때 오류 이벤트가 왔습니다.
- epoll과 kqueue에서 연결이 많을 때 이벤트를 놓치거나, 기다리는 시간이 맞지 않거나, 닫은 소켓의 번호가 다시 쓰일 때 오류가 났습니다.

`src`의 차이는 모두 `scripts/arti.patch`에 있습니다.

## 버전

0.6.6은 원본 0.6.6에서 만든 첫 버전입니다. 그 뒤로는 이 패키지의 버전을 매깁니다.

| 버전 | 달라진 것 |
| --- | --- |
| 0.6.7 | 윈도우즈의 `TLAfdEventer` |
| 0.6.6 | 첫 버전 |

원본의 새 소스를 가져올 때는 lNet의 태그나 커밋을 적습니다.

```sh
scripts/update.sh b66c1c6ad6d8887e280d56d1d234d7987a96d70b
git diff
tests/run.sh
```

팔레트 아이콘의 원본은 `design/icons`의 SVG입니다. 고친 다음 `scripts/icons.py`로 `design/lNetReg.dcr`을 만듭니다.

## 시험

Free Pascal 3.2.4, OpenSSL, 아띠 스튜디오의 소스가 필요합니다. 옆 폴더에 없으면 `ARTI_STUDIO`에 위치를 적습니다. 이 컴퓨터 안에서만 연결하며, 화면 없이 됩니다.

```sh
tests/run.sh
```

## 라이선스

원본과 같은 수정된 LGPL 2입니다. 링크 예외가 있어, 이 유닛을 쓰는 프로그램의 라이선스는 자유롭게 정할 수 있고 소스를 공개하지 않아도 됩니다. 이 유닛을 고쳐서 배포하면 고친 소스를 공개해야 합니다.

| 파일 | 내용 |
| --- | --- |
| [LICENSE.ADDON](LICENSE.ADDON) | 링크 예외 |
| [LICENSE](LICENSE) | LGPL 전문 |

저작권은 각 유닛의 머리말에 적힌 사람들에게 있습니다. 이 저장소에서 더한 유닛, 스크립트, 시험, 아이콘도 같은 라이선스입니다.
