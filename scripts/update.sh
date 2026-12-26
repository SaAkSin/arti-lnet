#!/bin/sh
# Replaces src with lNet from a revision of https://github.com/almindor/lnet: a tag, a branch or a commit.
# Usage: scripts/update.sh b66c1c6ad6d8887e280d56d1d234d7987a96d70b
# Then look at the changes with git diff, run tests/run.sh, and change the version in README.md.
# When arti.patch no longer fits, look at each change again.
set -e
if [ $# -ne 1 ]; then
  echo "Usage: $0 <revision of lNet>" >&2
  exit 2
fi
REVISION=$1
cd "$(dirname "$0")/.."
PATCH=$(pwd)/scripts/arti.patch
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$WORK/from" "$WORK/new/src/sys"
curl -fsSL -o "$WORK/lnet.tar.gz" "https://github.com/almindor/lnet/archive/$REVISION.tar.gz"
tar -xzf "$WORK/lnet.tar.gz" -C "$WORK/from" --strip-components 1
FROM="$WORK/from/lib"
for file in fastcgi_base.pp lcommon.pp lcontainers.inc lcontainersh.inc lcontrolstack.pp levents.pp \
  lfastcgi.pp lftp.pp lhttp.pp lhttputil.pp lmimestreams.pp lmimetypes.pp lmimewrapper.pp \
  lnet.pp lnetssl.pp lprocess.pp lsmtp.pp lspawnfcgi.pp lstrbuffer.pp ltelnet.pp \
  lthreadevents.pp ltimer.pp lwebserver.pp lws2override.pp lws2tcpip.pp sys/lepolleventer.inc \
  sys/lepolleventerh.inc sys/lkqueueeventer.inc sys/lkqueueeventerh.inc sys/lspawnfcgiunix.inc \
  sys/lspawnfcgiwin.inc sys/osunits.inc; do
  tr -d '\r' < "$FROM/$file" > "$WORK/new/src/$file"
done
(cd "$WORK/new" && GIT_CEILING_DIRECTORIES="$WORK" git apply --whitespace=nowarn "$PATCH")
rm -rf src
mv "$WORK/new/src" src
cp "$FROM/LICENSE" "$FROM/LICENSE.ADDON" .
find src -type f -exec chmod 644 {} +
echo "src has lNet $REVISION."
