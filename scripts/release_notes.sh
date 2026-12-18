#!/bin/sh
# Формирует текст release notes для kate-web.
# Приоритет: аннотированный тег (если тело не пустое) -> секция версии в
# CHANGELOG.md -> запасная строка "kate-web VN (versionCode VC)".
# Использование: release_notes.sh VN VC [TAG]
set -eu

VN="${1:-${VN:-}}"
VC="${2:-${VC:-}}"
TAG="${3:-}"

if [ -z "$VN" ]; then
  echo "release_notes: не задан versionName" >&2
  exit 1
fi
[ -n "$VC" ] || VC=0

find_notes() {
  notes=""
  if [ -n "$TAG" ] && [ "$(git cat-file -t "refs/tags/$TAG" 2>/dev/null || true)" = "tag" ]; then
    notes=$(git for-each-ref "refs/tags/$TAG" --format='%(contents)' 2>/dev/null \
      | sed -e 's/[[:space:]]*$//' \
      | awk 'NF{n=NR} {a[NR]=$0} END{for(i=1;i<=n;i++) print a[i]}')
  fi
  printf '%s' "$notes"
}

TAG_NOTES=$(find_notes)
if [ -n "$TAG_NOTES" ]; then
  printf '%s\n' "$TAG_NOTES"
  exit 0
fi

if [ -f CHANGELOG.md ]; then
  CHANGELOG_NOTES=$(VN="$VN" python3 - <<'PY'
import os
import re

vn = os.environ["VN"]
pat = re.compile(r"^##\s+\[?v?" + re.escape(vn) + r"\]?(?:\s|—|-|$)")
out = []
found = False
with open("CHANGELOG.md", encoding="utf-8") as f:
    for line in f:
        if line.startswith("## "):
            if found:
                break
            if pat.match(line.rstrip("\n")):
                found = True
                continue
        if found:
            out.append(line.rstrip("\n"))
print("\n".join(out).strip())
PY
  )
  if [ -n "$CHANGELOG_NOTES" ]; then
    printf '%s\n' "$CHANGELOG_NOTES"
    exit 0
  fi
fi

printf 'kate-web %s (versionCode %s)\n' "$VN" "$VC"
