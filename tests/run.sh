#!/bin/sh
# Compiles all units with the options of Arti Studio, and runs the tests without a screen.
# ARTI_STUDIO is the folder of the sources of Arti Studio, when it is not next to this one.
# Set FPC to the compiler to choose another one.
set -e
cd "$(dirname "$0")/.."
ARTI_STUDIO=${ARTI_STUDIO:-$(cd .. && pwd)/arti-studio}
if [ ! -f "$ARTI_STUDIO/src/vcl/Vcl.Controls.pas" ]; then
  echo "There is no Arti Studio in $ARTI_STUDIO. Set ARTI_STUDIO." >&2
  exit 1
fi
. scripts/fpc.sh
OUT=build/tests
rm -rf "$OUT"
mkdir -p "$OUT/core" "$OUT/design"
# The package for the palette has to name every unit. The other two are parts for Windows.
sed -n "s|.* in '\.\./\(.*\)'.*|\1|p" packages/ArtiLNet.dpk | sort > "$OUT/listed"
find src vcl design \( -name '*.pas' -o -name '*.pp' \) ! -name 'lws2*' | sort > "$OUT/found"
diff "$OUT/listed" "$OUT/found"
# The core does without the VCL.
PACKAGE_PATHS="-Fusrc -Fisrc -Futests"
compile -v0e -gl "-FU$OUT/core" "-FE$OUT" tests/CoreTests.dpr
"$OUT/CoreTests"
# Sockets and eventers: first in a program without threads (the last -Fa counts), then with threads
# and with the eventer for forms.
compile -v0e -gl -Factypes "-FU$OUT/core" "-FE$OUT" tests/SocketTests.dpr
"$OUT/SocketTests"
mkdir -p "$OUT/sockets"
compile -v0e -gl -dWITH_VCL -dVCL_HEADLESS -Fuvcl "-Fu$ARTI_STUDIO/src/vcl" \
  "-FU$OUT/sockets" "-FE$OUT" tests/SocketTests.dpr
"$OUT/SocketTests"
# A certificate for the test of TLS
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=localhost \
  -keyout "$OUT/key.pem" -out "$OUT/cert.pem" 2> /dev/null
cat "$OUT/key.pem" "$OUT/cert.pem" > "$OUT/both.pem"
# SMTP, FTP, Telnet, TLS and MIME
compile -v0e -gl "-FU$OUT/core" "-FE$OUT" tests/MailTests.dpr
"$OUT/MailTests" "$OUT/both.pem"
# The server and the client of HTTP, CGI and FastCGI, still without the VCL
compile -v0e -gl "-FU$OUT/core" "-FE$OUT" tests/HttpTests.dpr
"$OUT/HttpTests" "$OUT/both.pem"
PACKAGE_PATHS="-dVCL_HEADLESS -Fusrc -Fisrc -Fuvcl -Fudesign -Fu$ARTI_STUDIO/src/vcl"
compile -v0e -gl "-FU$OUT" "-FE$OUT" tests/ComponentTests.dpr
"$OUT/ComponentTests" "$OUT/both.pem"
PACKAGE_PATHS="$PACKAGE_PATHS -Fu$ARTI_STUDIO/src/ide -Fu$ARTI_STUDIO/src/packages
  -Fu$ARTI_STUDIO/src/terminal -Fu$ARTI_STUDIO/src/sql -Fu$ARTI_STUDIO/src/uml
  -Fu$ARTI_STUDIO/src/paravel/src -Fu$ARTI_STUDIO/src/mcp/src -Fu$ARTI_STUDIO/src/update
  -Fu$ARTI_STUDIO/src/misihi/tools"
compile -v0e -gl "-FU$OUT/design" "-FE$OUT" tests/DesignTests.dpr
"$OUT/DesignTests" "$(pwd)/packages/ArtiLNet.dpk"
