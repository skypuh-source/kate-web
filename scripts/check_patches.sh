#!/bin/sh
# Проверки скриптов и патчей: синтаксис sh, имена патчей, временные файлы.
set -eu

cd "$(git rev-parse --show-toplevel)"

fail=0

for f in scripts/*.sh patches/f*.sh patches/h*.sh; do
  [ -f "$f" ] || continue
  if ! sh -n "$f"; then
    printf 'check_patches: синтаксическая ошибка sh: %s\n' "$f" >&2
    fail=1
  fi
done

files=$(git ls-files --cached --others --exclude-standard)

bad_paths=$(printf '%s\n' "$files" | grep -E '(^|/)_tmp_|\.bak$' || true)
if [ -n "$bad_paths" ]; then
  printf '%s\n' 'check_patches: временные или резервные файлы в дереве:' >&2
  printf '%s\n' "$bad_paths" | sed 's/^/  /' >&2
  fail=1
fi

bad_refs=$(grep -RInE --exclude=check_patches.sh -- '_tmp_|\.bak' scripts patches .github/workflows 2>/dev/null || true)
if [ -n "$bad_refs" ]; then
  printf '%s\n' 'check_patches: ссылки на временные файлы _tmp_/.bak в скриптах или патчах:' >&2
  printf '%s\n' "$bad_refs" | sed 's/^/  /' >&2
  fail=1
fi

bad_names=$(git ls-files patches | grep -Ev '^patches/(f[0-9]+[a-z]?_[^/]+\.(sh|smali)|h[0-9]+_[^/]+\.sh|f[0-9]+[a-z]?_[^/]+/[^/]+\.smali)$' || true)
if [ -n "$bad_names" ]; then
  printf '%s\n' 'check_patches: имена в patches/ не соответствуют fNN_*/hN_*:' >&2
  printf '%s\n' "$bad_names" | sed 's/^/  /' >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  exit 1
fi

printf '%s\n' 'Patch checks passed.'
