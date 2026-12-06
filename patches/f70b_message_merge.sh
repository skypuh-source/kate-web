#!/bin/sh
# патч f70b (2026-12-06): merge-upsert истории сообщений (T07, находка D-03).
#
# Было: DataHelper.recreateMessages после messages.getHistory делал
#   deleteMessageThread(...)  -> удалить весь тред
#   createOrUpdateMessages(...) -> вставить полученную страницу
# Если сервер вернул меньше страницы (усечение, сбой web-канала), локальный
# офлайн-хвост терялся. Из-за f63 обновление идёт при каждом открытии чата.
#
# Стало: deleteMessageThread из recreateMessages убран; страница вливается
# через createOrUpdateMessages, который для каждого сообщения делает
# updateMessage, а при отсутствии — createMessage. То есть upsert по
# (account_id, group_id, chat_id, message_id): старые строки остаются,
# изменённые обновляются, дублей нет. Транзакция сохранена.
#
# Удаления не ломаются: deleteMessageThread по-прежнему вызывается из
# long-poll/ручного удаления. Ограничение: сообщение, удалённое на сервере
# при закрытом приложении, может остаться локально до события/очистки.
K="$(dirname "$0")/../"
cd "$K" || exit 1

F=decode/smali/com/perm/kate/db/DataHelper.smali

python3 - "$F" <<'EOF'
import sys

f = sys.argv[1]
s = open(f, encoding="utf-8").read()

if "f70b_message_merge" in s:
    print("f70b: уже применён")
    sys.exit(0)

old = """    :try_start_0
    sget-object v2, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    move-wide v3, p2

    move-wide v5, p4

    move-wide/from16 v7, p6

    move-wide/from16 v9, p8

    invoke-virtual/range {v2 .. v10}, Lcom/perm/kate/db/DataHelper;->deleteMessageThread(JJJJ)V

    .line 3590
    sget-object v3, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;"""

new = """    :try_start_0
    # f70b_message_merge: не удаляем тред целиком, вливаем страницу upsert'ом
    .line 3590
    sget-object v3, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;"""

assert s.count(old) == 1, "f70b: блок deleteMessageThread в recreateMessages не найден однозначно"
s = s.replace(old, new, 1)

open(f, "w", encoding="utf-8").write(s)
print("f70b: recreateMessages -> merge-upsert")
EOF
