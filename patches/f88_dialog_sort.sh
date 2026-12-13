#!/bin/sh
# патч f88 (2026-12-13): непрочитанные диалоги — выше прочитанных.
#
# Проблема: DataHelper.fetchDialogs сортировал список как
#   ORDER BY fixed DESC, m2.message_id DESC
# `message_id` уникален только внутри диалога: в web-канале встречаются
# старые локальные id (например, 450 у чата с новым сообщением при 506xxx
# у остальных), поэтому диалог с непрочитанным уезжал в конец списка, а
# счётчик «1» на вкладке «Сообщения» оставался без видимой причины.
#
# Что делает патч (идемпотентно):
#   * закреплённые (`fixed`) остаются первыми;
#   * далее непрочитанные (`ch.unread_count > 0`) выше прочитанных;
#   * внутри групп — по дате последнего сообщения, при равенстве дат —
#     по `message_id` (детерминированный порядок);
#   * сами данные, счётчики и id не меняются.
#
# Откат: пересобрать из orig/ либо вернуть строку
# `ORDER BY fixed DESC, m2.message_id DESC`.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/db/"
MARK = "f88_dialog_sort"
p = BASE + "DataHelper.smali"

with open(p, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f88: DataHelper — уже применён")
else:
    old = '''    invoke-virtual {v2, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    const-string p5, "m2.message_id DESC"'''
    new = '''    invoke-virtual {v2, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    # f88_dialog_sort: непрочитанные выше, затем свежие по дате
    const-string p5, "CASE WHEN ch.unread_count>0 THEN 1 ELSE 0 END DESC, m2.date DESC, m2.message_id DESC"'''
    assert s.count(old) == 1, "f88: ORDER BY в fetchDialogs не найден"
    s = s.replace(old, new, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f88: DataHelper.fetchDialogs — сортировка обновлена")
PYEOF
