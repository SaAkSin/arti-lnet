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

클라이언트는 `Listen` 대신 `Connect`를 부르고, `OnConnect`가 온 다음에 보냅니다. `Connect`에는 주소나 이름을 줍니다. 이름이면 주소를 찾는 동안에도 프로그램이 멈추지 않고, 찾지 못하면 `OnError`가 옵니다.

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
- `TLTcp.Connect`에 이름을 주면 바로 True로 돌아오고, 주소는 스레드에서 찾습니다. 리눅스와 macOS에서 `cthreads` 없이 만든 프로그램은 스레드를 쓸 수 없으므로, 찾을 때까지 `Connect`가 기다립니다.
- UDP의 `Connect`와 `Send`는 이름을 찾을 때까지 기다립니다. 멈추면 안 되는 프로그램은 주소를 주세요.
- `Disconnect(False)`는 더 보낼 것이 없다고만 알립니다. 상대가 닫을 때까지 `OnReceive`가 더 올 수 있고, `OnDisconnect`는 그다음에 옵니다. 상대가 닫지 않으면 계속 기다리므로, 바로 닫으려면 `Disconnect(True)`를 부릅니다.
- `TLTcp`와 `TLUdp`는 한 스레드에서만 씁니다. `TLThreadedEventer`는 소켓을 여러 스레드에 나눠 맡기므로, 이벤트가 여러 스레드에서 함께 옵니다. 스레드가 둘 이상이면 `OnAccept`가 끝나기 전에 그 소켓의 다른 이벤트가 올 수 있습니다.
- **TLS 클라이언트는 서버의 인증서를 확인하지 않습니다.** 원본도 같습니다. 엿듣는 것은 막지만 가짜 서버는 가려내지 못하므로, 인터넷의 HTTPS 주소를 부르는 데는 쓰지 마세요.
- STARTTLS로 TLS를 나중에 켜려면 `TLSSLSessionComponent`의 `SSLActive`를 False로 두고 `Session`에 넣은 다음 `StartTLS`를 부릅니다. 서버가 거절하면 기다리던 명령은 모두 `OnFailure`로 끝나고, 아무것도 평문으로 나가지 않습니다.
- FTP, 텔넷과 TLS 없는 SMTP, HTTP는 암호와 내용을 그대로 보냅니다.
- FTP와 SMTP 컴포넌트는 `OnControl`이나 `OnReceive` 이벤트에서 `GetMessage`를 불러야 다음 단계로 넘어갑니다.
- SMTP와 FTP에서 주소, 파일 이름, 사용자 이름처럼 명령에 들어가는 글에 줄바꿈이 있으면 예외가 납니다.
- 메일의 내용을 스트림으로 보내면, `ssData`의 `OnSuccess`나 `OnFailure`가 올 때까지 그 스트림을 해제하지 마세요.
- FTP와 SMTP에서 서버가 연결을 닫으면, 응답을 기다리던 명령마다 `OnFailure`가 먼저 옵니다.
- FTP의 수동 모드는 서버가 알린 주소 대신 지금 연결된 서버의 주소로 자료 연결을 엽니다.
- HTTP 서버가 받는 요청의 머리는 4KB까지이고, 클라이언트가 받는 응답의 머리는 32KB까지입니다.
- HTTP 서버에는 시간 제한이 없습니다. 느린 방문자와 끝나지 않는 CGI, FastCGI 프로그램을 계속 기다립니다.
- HTTP 서버는 웹 양식을 크기 제한 없이 메모리에 받습니다. 인터넷에 여는 서버라면 `OnHandleURI`에서 길이를 보고 거절하세요. 파일을 올리는 양식(`multipart/form-data`)은 읽지 못합니다.
- CGI 스크립트의 폴더는 `DocumentRoot` 밖에 두는 것이 좋습니다. 안에 둘 때는 `FScriptPathPrefix`가 그 폴더의 주소와 같아야 합니다. 다르면 스크립트의 소스가 보입니다.
- CGI와 FastCGI의 페이지를 기다리는 방문자가 보내는 쪽만 닫아도(`nc -N`) 떠난 것으로 보고 연결을 끊습니다.
- FastCGI 프로그램이 바쁘면 방문자가 100명까지 기다리고, 그다음 방문자는 500을 받습니다. 수는 `TPHPFastCGIHandler.WaitingMax`로 바꿉니다.
- 윈도우즈에서는 CGI를 쓸 수 없고, 서버가 501로 답합니다. FastCGI는 따로 실행해 둔 프로그램에만 연결합니다.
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

소켓과 이름

- 이름으로 연결하면 이름 서버가 답할 때까지 프로그램이 멈췄습니다. 답이 늦으면 몇 초씩 걸렸습니다.
- 모르는 이름을 0.0.0.0으로 여겨 이 컴퓨터에 연결했습니다. 지금은 오류입니다.
- `Send`가 일부만 보낸 뒤에 `OnCanSend`가 오지 않았습니다.
- 상대가 끊어져 보내기가 실패하면 `OnDisconnect`가 오지 않았습니다. 지금은 꼭 한 번 옵니다.
- 이벤트에서 예외가 나면 이벤트가 더 오지 않거나 같은 이벤트가 되풀이되었습니다. 지금은 폼에서 다른 VCL 이벤트처럼 `Application.OnException`으로 갑니다.
- 이벤트 안에서 컴포넌트를 해제하면 오류가 났습니다.
- 파일 기술자가 모자라 연결을 받지 못하면 CPU 하나를 다 쓰며 같은 오류를 끝없이 알렸습니다.
- 연결되기 전에 보내면 거짓 '연결 거부'로 끊겼습니다.
- 빈 UDP 메시지를 받으면 소켓이 닫혔습니다. 윈도우즈에서는 받는 쪽이 없는 곳으로 UDP를 보낸 뒤에도 그랬습니다.
- `LocalPort`가 상대의 포트를 알렸습니다.
- `Disconnect(False)`가 소켓을 닫지 않았고, 상대가 무엇이든 보내면 먼저 보낸 자료가 잘렸습니다.
- 프로그램이 실행한 다른 프로그램에 소켓이 넘어갔습니다.
- 상대가 긴급 데이터를 보내면 윈도우즈의 폼과 `TLSelectEventer`가 CPU를 계속 썼습니다.
- 윈도우즈에서 IPv6로 연결하지 못했습니다.
- macOS에서 멀티캐스트 그룹에 들어가지 못했습니다.
- macOS에서 IPv4 주소로 UDP를 보내지 못했고, 상대가 먼저 닫은 연결을 닫을 때 오류 이벤트가 왔고, `ssNoDelay`를 쓸 수 없었습니다.
- epoll과 kqueue에서 연결이 많을 때 이벤트를 놓치거나, 기다리는 시간이 맞지 않거나, 닫은 소켓의 번호가 다시 쓰일 때 오류가 났습니다.

HTTP, CGI, FastCGI

- 서버가 `GET /../파일`에 문서 폴더 밖의 파일을 내주었습니다. 지금은 403으로 답합니다.
- 서버가 `%20`이나 한글이 든 주소의 파일을 찾지 못했습니다.
- 서버가 읽을 수 없는 파일을 요청받거나 `MimeTypeFile`이 없으면 예외가 났습니다.
- 서버가 음수로 적힌 길이를 받거나 큰 본문 뒤에 이어 온 요청을 읽을 때 버퍼 밖을 읽거나 쓸 수 있었습니다.
- 서버가 `Connection: keep-alive` 줄이 없는 두 번째 요청에 답하지 않았고, PUT, PATCH, OPTIONS 요청을 거절했습니다.
- 서버가 32KB보다 큰 글을 한 번에 더하거나 HTTP/1.0으로 답할 때 내용이 빠지거나 되풀이되었습니다.
- 헤더의 날짜가 컴퓨터의 언어로 적혔고, 윈도우즈에서는 시간대의 두 배만큼 틀렸습니다.
- 2GB가 넘는 길이를 다루지 못했습니다.
- 이어 쓰는 연결에서 요청마다 40밀리초쯤 기다렸습니다.
- 클라이언트가 201, 307, 503처럼 표에 없는 상태 번호를 받으면 연결을 끊었고, 두 번째 응답부터 상태 번호를 첫 응답의 것으로 알렸습니다. 지금은 모든 번호를 `ResponseStatusCode`로 알립니다.
- 클라이언트가 HEAD, 204, 304의 응답이나 길이가 적히지 않은 응답에서 `OnDoneInput`을 부르지 않았습니다. 응답이 잘못되었거나 다 오기 전에 끊기면 지금은 `OnError`로 알립니다.
- CGI와 FastCGI가 동작하지 않았습니다. 지금은 스크립트가 오래 걸려도 다른 방문자가 멈추지 않습니다.
- `a.PHP`나 `/./cgi/이름`처럼 다르게 적은 주소에 스크립트의 소스를 보여 줄 수 있었습니다.
- 방문자가 아직 보내는 동안 서버가 답하고 연결을 닫으면 답의 뒷부분이 사라졌습니다.
- 서버가 직접 시작하는 FastCGI 프로그램이 모든 주소에서 연결을 받았습니다. `Host`가 이 컴퓨터이면 지금은 이 컴퓨터에서만 받습니다.
- 웹 양식의 변수가 두 조각으로 나뉘어 오면 틀린 변수 두 개가 되었습니다.

메일, FTP, 텔넷

- SMTP에서 받는 사람이 열 명쯤 되면 메일이 가지 않았습니다.
- SMTP와 FTP에서 서버의 응답이 여러 조각으로 오면 알아보지 못했습니다.
- SMTP에서 차례를 기다리던 STARTTLS와 로그인이 사라졌고, STARTTLS 바로 다음 명령이 평문으로 나갈 수 있었습니다.
- SMTP의 AUTH PLAIN이 잘못된 글을 보내 로그인하지 못하는 서버가 많았습니다.
- SMTP에서 점 하나만 있는 줄이 메일을 끝냈고, 그 뒤의 글이 명령으로 읽혔습니다. 아주 긴 제목의 뒷부분은 메일 머리의 다른 줄이 될 수 있었습니다.
- 메일 두 통이 함께 기다리면 내용이 섞였고, 긴 줄과 영어가 아닌 제목을 메일의 규칙대로 보내지 않았습니다.
- MIME의 base64 줄이 76자를 넘었고, 첨부 파일의 이름과 제목의 줄바꿈이 머리 글에 새 줄을 더할 수 있었습니다.
- FTP에서 전송을 여러 개 걸어 두면 멈추거나 파일이 잘리거나 비었습니다.
- FTP의 능동 모드가 다른 프로그램이 쓰는 포트를 알렸고, 파일을 100개 넘게 올린 다음에는 쓸 포트를 찾지 못했습니다.
- FTP에서 받는 도중에 자료 연결이 오류로 끊어져도 성공으로 알렸습니다. 지금은 `OnFailure`가 옵니다.
- FTP와 텔넷의 `Get`이 글을 잃었습니다.
- 앞 연결에서 보내지 못한 글이나 명령이 다음 연결의 서버로 갔습니다.

TLS

- 서버에 연결이 와도 `OnAccept`가 오지 않았습니다.
- 서버에 누가 엉뚱한 글을 보내면 멀쩡한 다른 연결까지 끊어졌습니다.
- 받은 글의 일부만 읽으면, 상대가 다시 보낼 때까지 나머지가 오지 않았습니다.
- 오류의 글이 'Operation not permitted'처럼 엉뚱했고 두 번 왔습니다.
- macOS에서 서로 짝이 아닌 libssl과 libcrypto를 불렀습니다. TLS 오류의 까닭이 비어 있었고, 낯선 상대가 엉터리 자료를 보내면 다른 사람의 TLS 연결까지 끊겼습니다.
- `SSLActive`가 False인 컴포넌트로 TLS를 켤 때 이미 해제한 메모리를 썼습니다.
- 리눅스에서 상대가 닫은 연결에 보내면 프로그램이 끝났습니다.
- 클라이언트가 서버 이름(SNI)을 보내지 않았습니다.

`src`의 차이는 모두 `scripts/arti.patch`에 있습니다.

## 버전

0.6.6은 원본 0.6.6에서 만든 첫 버전입니다. 그 뒤로는 이 패키지의 버전을 매깁니다.

| 버전 | 달라진 것 |
| --- | --- |
| 0.7.0 | 이름을 찾는 동안 멈추지 않는 `Connect`. 소켓, HTTP, CGI, 메일, FTP, 텔넷, TLS의 버그 수정. 달라진 동작은 아래에 |
| 0.6.7 | 윈도우즈의 `TLAfdEventer` |
| 0.6.6 | 첫 버전 |

0.6.x로 만든 프로그램을 0.7.0으로 올릴 때 볼 것:

- 이름으로 부른 `Connect`는 찾기 전에 True를 돌려줍니다. 결과는 `OnConnect`와 `OnError`에서 봅니다.
- 모르는 이름은 오류입니다. 전에는 이 컴퓨터로 연결될 수 있었습니다.
- `LocalPort`는 이쪽 포트입니다. 상대 포트는 `PeerPort`입니다.
- `Disconnect(False)` 뒤의 `OnDisconnect`는 상대가 닫은 다음에 옵니다.
- 이벤트에서 난 예외는 폼에서 `Application.OnException`으로, `CallAction`을 부르는 프로그램에서는 그 부른 곳으로 갑니다.
- HTTP 서버의 처리기에 PUT, PATCH, OPTIONS 요청도 옵니다. 주소만 보고 답하는 처리기는 `RequestType`도 보세요.
- 직접 만든 이벤터는 이름을 찾는 동안 `TLSocket`이 아닌 `TLHandle`도 받습니다. 형을 확인한 다음에 바꿔 쓰세요.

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
