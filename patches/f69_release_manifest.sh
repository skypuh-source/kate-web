#!/bin/sh
# патч f69 (2026-12-05): release-манифест без android:debuggable (T02).
#
# f4 ставит android:debuggable="true", чтобы работал run-as и диагностика.
# В публичном релизе это лишняя поверхность атаки: любой может подключиться
# к debuggable-процессу через adb и выгрузить/изменить данные.
#
# Патч опциональный и ничего не меняет по умолчанию:
#   * KATE_RELEASE=1 — android:debuggable="true" -> "false";
#   * иначе          — манифест остаётся как после f4 (debug-сборка).
#
# Релизная сборка: scripts/build-release.sh (выставляет KATE_RELEASE=1).
# Обычная сборка (scripts/build.sh после apply.sh без флага) остаётся
# debuggable и пригодна для run-as.
#
# Порядок: применяется после f4 (тот добавляет атрибут).
K="$(dirname "$0")/../"
cd "$K" || exit 1

if [ "${KATE_RELEASE:-0}" != "1" ]; then
    echo "f69: KATE_RELEASE!=1, debuggable оставлен (debug-сборка)"
    exit 0
fi

python3 - decode/AndroidManifest.xml <<'EOF'
import sys

f = sys.argv[1]
s = open(f, encoding="utf-8").read()

if 'android:debuggable="false"' in s:
    print("f69: debuggable уже false")
    sys.exit(0)

old = 'android:debuggable="true"'
if s.count(old) != 1:
    print("f69: android:debuggable=\"true\" не найден/не уникален")
    sys.exit(1)

s = s.replace(old, 'android:debuggable="false"', 1)
open(f, "w", encoding="utf-8").write(s)
print("f69: AndroidManifest.xml: debuggable=false")
EOF
