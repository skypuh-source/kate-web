#!/bin/sh
# патч f89 (2026-12-14): последнее сообщение диалога не задваивается.
#
# Найдено на устройстве после v133.31: в переписке последнее сообщение
# видно дважды. В БД два ряда одного сообщения:
#   * превью из messages.getConversations: message_id=506653, cmid=3173;
#   * сообщение из messages.getHistory:      message_id=3173,   cmid=3173.
#
# Причина — в f64 дедупликация по cmid включалась только при mid != cmid.
# messages.getHistory через web-канал возвращает id в пространстве диалога,
# то есть id == cmid, и поиск существующей строки пропускался. updateMessage
# искал message_id=3173, не находил (в базе лежит 506653) и createMessage
# вставлял второй ряд. В итоге история приходила целиком, но последнее
# сообщение дублировалось.
#
# Что делает патч:
#   1. DataHelper.createOrUpdateMessage: поиск строки по cmid выполняется
#      всегда, когда cmid > 0 (независимо от mid). Найденная строка
#      переиспользуется: mid сообщения подменяется на её message_id.
#   2. DataHelper.dedupeMessageRows(Message;JJJ): после найденной строки
#      удаляются прежние дубли этого cmid в треде, кроме строки, которую
#      сейчас обновляем (WHERE ... AND message_id<>?). Так уже накопленные
#      пары «превью + история» чистятся при открытии диалога.
#
# Что НЕ меняется: схема БД, формат id, подпись, сетевые запросы.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
import sys

F = "decode/smali/com/perm/kate/db/DataHelper.smali"
s = open(F, encoding="utf-8").read()

if "f89_dedupe_cmid" in s:
    print("f89: уже применён")
    sys.exit(0)

old = """    # f64_dedupe_cmid: long-poll приносит глобальный id, history — cmid.
    # Если id и cmid расходятся, ищем строку с этим cmid в треде и
    # переиспользуем её message_id, чтобы не вставлять вторую строку.
    iget-wide v0, p1, Lcom/perm/kate/api/Message;->mid:J

    iget v8, p1, Lcom/perm/kate/api/Message;->cmid:I

    if-lez v8, :f64_dedupe_done

    int-to-long v2, v8

    cmp-long v4, v0, v2

    if-eqz v4, :f64_dedupe_done

    iget-object v3, p1, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;

    iget-wide v1, p1, Lcom/perm/kate/api/Message;->uid:J

    move-object v0, p0

    move-wide v4, p2

    move-wide v6, p5

    invoke-virtual/range {v0 .. v8}, Lcom/perm/kate/db/DataHelper;->fetchMessageByCmid(JLjava/lang/Long;JJI)Lcom/perm/kate/api/Message;

    move-result-object v0

    if-eqz v0, :f64_dedupe_done

    iget-wide v1, v0, Lcom/perm/kate/api/Message;->mid:J

    iput-wide v1, p1, Lcom/perm/kate/api/Message;->mid:J

    :f64_dedupe_done
"""

new = """    # f89_dedupe_cmid: cmid уникален внутри треда, поэтому существующую
    # строку ищем всегда при cmid > 0. f64 пропускал поиск при mid == cmid,
    # а именно так выглядит сообщение из messages.getHistory (id в
    # пространстве диалога); превью из getConversations уже лежит с
    # глобальным mid, и updateMessage не находил строку — вставлялся дубль.
    iget v8, p1, Lcom/perm/kate/api/Message;->cmid:I

    if-lez v8, :f89_dedupe_done

    iget-object v3, p1, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;

    iget-wide v1, p1, Lcom/perm/kate/api/Message;->uid:J

    move-object v0, p0

    move-wide v4, p2

    move-wide v6, p5

    invoke-virtual/range {v0 .. v8}, Lcom/perm/kate/db/DataHelper;->fetchMessageByCmid(JLjava/lang/Long;JJI)Lcom/perm/kate/api/Message;

    move-result-object v0

    if-eqz v0, :f89_dedupe_done

    iget-wide v8, v0, Lcom/perm/kate/api/Message;->mid:J

    iput-wide v8, p1, Lcom/perm/kate/api/Message;->mid:J

    # f89_dedupe_cleanup: убрать ранее записанные дубли этого cmid,
    # оставив строку, которую сейчас обновляем (keep_mid = v8/v9).
    move-object v0, p0

    move-object v1, p1

    move-wide v2, p2

    move-wide v4, p5

    move-wide v6, v8

    invoke-virtual/range {v0 .. v7}, Lcom/perm/kate/db/DataHelper;->dedupeMessageRows(Lcom/perm/kate/api/Message;JJJ)V

    :f89_dedupe_done
"""

assert s.count(old) == 1, "f89: блок f64_dedupe_cmid не найден однозначно"
s = s.replace(old, new, 1)

helper = """.method public dedupeMessageRows(Lcom/perm/kate/api/Message;JJJ)V
    # f89_dedupe_cleanup: удалить другие строки того же cmid в треде,
    # кроме строки keep_mid (её обновит updateMessage).
    .locals 8

    iget-object v0, p1, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;

    iget-wide v1, p1, Lcom/perm/kate/api/Message;->uid:J

    invoke-static {v1, v2}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v1

    invoke-static {v0, v1}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide v0

    invoke-static {v0, v1}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v0

    invoke-static {p2, p3}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v1

    invoke-static {p4, p5}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v2

    iget v3, p1, Lcom/perm/kate/api/Message;->cmid:I

    invoke-static {v3}, Ljava/lang/Integer;->toString(I)Ljava/lang/String;

    move-result-object v3

    invoke-static {p6, p7}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v4

    const/4 v5, 0x5

    new-array v5, v5, [Ljava/lang/String;

    const/4 v6, 0x0

    aput-object v1, v5, v6

    const/4 v6, 0x1

    aput-object v2, v5, v6

    const/4 v6, 0x2

    aput-object v0, v5, v6

    const/4 v6, 0x3

    aput-object v3, v5, v6

    const/4 v6, 0x4

    aput-object v4, v5, v6

    iget-object v6, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v6}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v6

    const-string v7, "messages"

    const-string v0, "account_id=? AND group_id=? AND chat_id=? AND cmid=? AND message_id<>?"

    invoke-virtual {v6, v7, v0, v5}, Landroid/database/sqlite/SQLiteDatabase;->delete(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;)I

    return-void
.end method

.method public createOrUpdateMessages(Ljava/util/ArrayList;JJ)V"""

anchor = ".method public createOrUpdateMessages(Ljava/util/ArrayList;JJ)V"
assert s.count(anchor) == 1, "f89: якорь для dedupeMessageRows не найден однозначно"
s = s.replace(anchor, helper, 1)

open(F, "w", encoding="utf-8").write(s)
print("f89: дедупликация по cmid + очистка накопленных дублей")
EOF
