#!/bin/sh
# Роль 2/3: накатка патчей из patches/ в decode/
# f*.smali — копируются на место; f*.sh — выполняются (точечные правки)
#
# Порядок — лексикографический (`patches/f*`). Он намеренный: суффикс `b`
# (f38b, f68b, f70b, f77b) должен идти ПОСЛЕ базового fNN, в том числе когда
# он отменяет его действие (f38b убирает app_id из f38). Не заменять на
# числовую/version-сортировку: она поставит f38b раньше f38 и изменит сборку.
#
# set -e: падение любого патча (assert/python/копирование) должно прерывать
# накатку, иначе сборка молча уходит с неполным набором правок.
set -e
K="$(dirname "$0")/.."
cd "$K"
for p in patches/f*; do
  base=$(basename "$p")
  if [ -d "$p" ]; then
    for sf in "$p"/*.smali; do
      cp "$sf" "decode/smali/com/perm/kate/api/"
    done
    echo "apply: $base/*.smali -> decode/smali/com/perm/kate/api/"
    continue
  fi
  [ -f "$p" ] || continue
  case "$base" in
    *.smali)
      dst="decode/smali/com/perm/kate/api/WebChannel.smali"
      cp "$p" "$dst"
      echo "apply: $base -> $dst" ;;
    *.sh)
      if ! sh "$p"; then
        echo "apply: ОШИБКА в $base — накатка прервана" >&2
        exit 1
      fi ;;
  esac
done
# Постоянные исправления этапа H (авторизация).
for h in patches/h7_*.sh patches/h8_*.sh patches/h9_*.sh patches/h10_*.sh; do
  [ -f "$h" ] || continue
  if ! sh "$h"; then
    echo "apply: ОШИБКА в $(basename "$h") — накатка прервана" >&2
    exit 1
  fi
done
echo "патчи применены"
