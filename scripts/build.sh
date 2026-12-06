#!/bin/sh
set -eu
K="$(dirname "$0")/.."
cd "$K"
mkdir -p dist
TS=$(date +%Y-%m-%d)
# KATE_RELEASE=1 — релизная сборка (f69: debuggable=false); имя отдельное,
# чтобы не путать с debug-сборкой того же дня.
if [ "${KATE_RELEASE:-0}" = "1" ]; then
  # Имя release-файла не должно обманывать: проверяем, что f69 применился.
  if ! grep -q 'android:debuggable="false"' decode/AndroidManifest.xml; then
    echo "build: KATE_RELEASE=1, но debuggable не false." >&2
    echo "build: нужен цикл decode.sh -> KATE_RELEASE=1 apply.sh -> build.sh" >&2
    exit 1
  fi
  OUT="dist/kate_web-release-$TS.apk"
else
  OUT="dist/kate_web-$TS.apk"
fi
java -jar tools/apktool_2.12.1.jar b decode -o dist/_unsigned.apk
jarsigner -keystore keys/debug.keystore -storepass android \
  -signedjar "$OUT" dist/_unsigned.apk androiddebugkey
jarsigner -verify "$OUT"
if command -v md5 >/dev/null 2>&1; then
  MD5=$(md5 -q "$OUT")
else
  MD5=$(md5sum "$OUT" | awk '{print $1}')
fi
echo "OK: $OUT (md5 $MD5)"
