#!/bin/sh
# патч f64 (2026-12-01): идентификаторы сообщений не «переезжают» между
# диалогами, одно сообщение не пишется дважды, лишний NPE при обновлении.
#
# Найдено в 11-diagnostics-message-ids.md: web-токен WebChannel заставляет
# messages.getHistory возвращать id в пространстве диалога (id ==
# conversation_message_id), а long-poll отдаёт глобальные id. Отсюда:
#   * `messages.message_id` уникален только внутри треда (у каждого нумерация
#     1..N), а DataHelper искал строку по `message_id + account_id + group_id`
#     без `chat_id` — строка одного чата перезаписывалась и уезжала в другой;
#   * DataHelper.fetchDialogs джойнил последнее сообщение
#     (`m2.message_id=max_message_id`) без `AND m2.chat_id=x_chat_id` — в
#     строку диалога мог попасть текст другого диалога;
#   * одно и то же сообщение писалось дважды: строка из history (id=cmid) и
#     строка из long-poll (глобальный id);
#   * Api.parseMessages безусловно читал peer из `response.conversations`,
#     которого у messages.getHistory нет → NPE на каждом обновлении.
#
# Что делает патч:
#   1. Api.parseMessages: null-guard после HashMap.get — NPE убран, обход
#      сообщений продолжается (как и раньше в catch), но без стектрейса в
#      лог и ErrorReporter на каждое открытие переписки.
#   2. DataHelper.updateMessage: в WHERE добавлен `AND chat_id=?`
#      (thread id из самого сообщения) — правка не уезжает в другой чат.
#   3. DataHelper.deleteMessage: перегрузка с thread id; удаление выделенных
#      сообщений в переписке чистит только свой тред.
#   4. DataHelper.fetchDialogs: `AND m2.chat_id=x_chat_id` в LEFT JOIN —
#      превью диалога не может взять сообщение другого чата.
#   5. DataHelper.createOrUpdateMessage: если id и cmid расходятся (глобальный
#      id из long-poll против cmid из history) и в треде уже есть строка с этим
#      cmid, сообщение обновляет существующую строку вместо второй вставки —
#      дублей «одно сообщение, две строки» больше не появляется.
#
# Что НЕ меняется: формат и схема БД, подпись, MessageRefreshDates,
# onStart-requery, updateMessageText/setMessageImportant/setMessageReadState
# (в них нет треда — отдельная задача f65).
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
def patch(path, pairs, marker):
    s = open(path).read()
    if marker in s or (marker == "f64_dedupe_cmid" and "f89_dedupe_cmid" in s):
        print("f64: %s уже пропатчен" % path)
        return
    for old, new, cnt in pairs:
        got = s.count(old)
        assert got == cnt, "%s: ожидалось %d вхождений, найдено %d\n%s" % (path, cnt, got, old[:200])
        s = s.replace(old, new, cnt)
    open(path, "w").write(s)
    print("f64: %s пропатчен" % path)

# ---------------------------------------------------------------- 1: Api
patch("decode/smali/com/perm/kate/api/Api.smali", [
    (
"""    check-cast v11, Ljava/lang/Integer;

    invoke-virtual {v11}, Ljava/lang/Integer;->intValue()I""",
"""    check-cast v11, Ljava/lang/Integer;

    # f64_parse_messages_npe: у messages.getHistory нет conversations
    if-eqz v11, :goto_3

    invoke-virtual {v11}, Ljava/lang/Integer;->intValue()I""",
        1,
    ),
    (
"""    check-cast v12, Ljava/lang/Integer;

    invoke-virtual {v12}, Ljava/lang/Integer;->intValue()I""",
"""    check-cast v12, Ljava/lang/Integer;

    if-eqz v12, :goto_3

    invoke-virtual {v12}, Ljava/lang/Integer;->intValue()I""",
        1,
    ),
], "f64_parse_messages_npe")

# ------------------------------------------------- 2, 4, 5: DataHelper
patch("decode/smali/com/perm/kate/db/DataHelper.smali", [
    # 5. дедупликация по cmid на входе createOrUpdateMessage
    (
""".method public createOrUpdateMessage(Lcom/perm/kate/api/Message;JZJ)Z
    .locals 8
""",
""".method public createOrUpdateMessage(Lcom/perm/kate/api/Message;JZJ)Z
    .locals 10

    # f64_dedupe_cmid: long-poll приносит глобальный id, history — cmid.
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
""",
        1,
    ),
    # 2. updateMessage: +chat_id в WHERE
    (
""".method public updateMessage(Lcom/perm/kate/api/Message;JJ)Z
    .locals 6""",
""".method public updateMessage(Lcom/perm/kate/api/Message;JJ)Z
    .locals 8""",
        1,
    ),
    (
"""    .line 3543
    iget-wide v3, p1, Lcom/perm/kate/api/Message;->mid:J

    .line 3544
    invoke-static {v3, v4}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1""",
"""    # f64_update_thread: thread id сообщения — правим только свою строку
    # (v1 — SQLiteDatabase, v2 — 1, поэтому берём v3/v4/v6)
    iget-object v3, p1, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;

    iget-wide v4, p1, Lcom/perm/kate/api/Message;->uid:J

    invoke-static {v4, v5}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v4

    invoke-static {v3, v4}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide v6

    invoke-static {v6, v7}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v6

    .line 3543
    iget-wide v3, p1, Lcom/perm/kate/api/Message;->mid:J

    .line 3544
    invoke-static {v3, v4}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1""",
        1,
    ),
    (
"""    const/4 p4, 0x3

    new-array p4, p4, [Ljava/lang/String;

    const/4 p5, 0x0

    aput-object p1, p4, p5

    aput-object p2, p4, v2

    const/4 p1, 0x2

    aput-object p3, p4, p1

    .line 3543
    const-string p1, "messages"

    const-string p2, "message_id=? AND account_id=? AND group_id=?"\n""",
"""    const/4 p4, 0x4

    new-array p4, p4, [Ljava/lang/String;

    const/4 p5, 0x0

    aput-object p1, p4, p5

    aput-object p2, p4, v2

    const/4 p1, 0x2

    aput-object p3, p4, p1

    const/4 p1, 0x3

    aput-object v6, p4, p1

    .line 3543
    const-string p1, "messages"

    const-string p2, "message_id=? AND account_id=? AND group_id=? AND chat_id=?"\n""",
        1,
    ),
    # 4. fetchDialogs: LEFT JOIN по (message_id, chat_id)
    (
"""AND m2.account_id=? AND m2.group_id=?LEFT JOIN users as u on m2.uid=u._id""",
"""AND m2.account_id=? AND m2.group_id=? AND m2.chat_id=x_chat_id LEFT JOIN users as u on m2.uid=u._id""",
        1,
    ),
], "f64_dedupe_cmid")

# 3. deleteMessage с тредом: перегрузка сразу после старой
s = open("decode/smali/com/perm/kate/db/DataHelper.smali").read()
if "f64_delete_thread" not in s:
    anchor = ".method public deleteMessageThread(JJJJ)V"
    assert s.count(anchor) == 1
    add = """.method public deleteMessage(JJJJ)V
    # f64_delete_thread: удаление только в своём треде
    .locals 1

    iget-object v0, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v0}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v0

    invoke-static {p1, p2}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1

    invoke-static {p3, p4}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p2

    invoke-static {p5, p6}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p3

    invoke-static {p7, p8}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p4

    const/4 p5, 0x4

    new-array p5, p5, [Ljava/lang/String;

    const/4 p6, 0x0

    aput-object p1, p5, p6

    const/4 p1, 0x1

    aput-object p2, p5, p1

    const/4 p1, 0x2

    aput-object p3, p5, p1

    const/4 p1, 0x3

    aput-object p4, p5, p1

    const-string p1, "messages"

    const-string p2, "message_id=? AND account_id=? AND group_id=? AND chat_id=?"

    invoke-virtual {v0, p1, p2, p5}, Landroid/database/sqlite/SQLiteDatabase;->delete(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;)I

    return-void
.end method

"""
    s = s.replace(anchor, add + anchor, 1)
    open("decode/smali/com/perm/kate/db/DataHelper.smali", "w").write(s)
    print("f64: DataHelper.deleteMessage(JJJJ) добавлен")

# --------------------------------------------- 3: вызов из окна переписки
patch("decode/smali/com/perm/kate/MessageThreadFragment.smali", [
    (
""".method public final deleteSelectedMessages(ZZ)V
    .locals 11""",
""".method public final deleteSelectedMessages(ZZ)V
    # f64_delete_thread: удаление только в своём треде
    .locals 13""",
        1,
    ),
    (
"""    iget-wide v9, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    invoke-virtual/range {v4 .. v10}, Lcom/perm/kate/db/DataHelper;->deleteMessage(JJJ)V""",
"""    iget-wide v9, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    iget-wide v11, p0, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    invoke-virtual/range {v4 .. v12}, Lcom/perm/kate/db/DataHelper;->deleteMessage(JJJJ)V""",
        1,
    ),
], "f64_delete_thread")
EOF
echo "f64 применён"
