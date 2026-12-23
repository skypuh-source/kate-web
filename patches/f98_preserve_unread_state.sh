#!/bin/sh
# патч f98 (2026-12-23): не терять непрочитанные сообщения при refresh истории.
#
# Проблема: f63 обновляет тред через messages.getHistory при каждом открытии.
# В web-канале ответ getHistory не содержит conversations (in_read/out_read),
# а Message.parse(JSONObject, Z) безусловно выставляет read_state=true.
# DataHelper.updateMessage записывал это значение в БД, поэтому входящие
# непрочитанные сообщения становились read_state=1. В результате:
#   * markAllAsRead не находил непрочитанных и не вызывал messages.markAsRead;
#   * chat.unread_count оставался >0 — «висящий» бейдж непрочитанного;
#   * превью диалога/виджет теряли признак непрочитанного.
#
# Что делает патч (идемпотентно):
#   1. В Message добавляется поле read_state_known: достоверность read_state.
#      Его выставляют источники с авторитетным значением — long-poll
#      (Message.parse(JSONArray)), conversations (parseConversation и
#      Api.parseMessages при наличии in_read/out_read).
#   2. DataHelper.updateMessage не перезаписывает read_state входящего
#      сообщения значением по умолчанию, если достоверность неизвестна
#      (история без conversations). Явный read_state=0 (long-poll,
#      conversations) по-прежнему записывается; исходящие не меняются.
#   3. В markAllAsRead добавлен запасной путь: если непрочитанных в
#      локальной истории нет, но chat.unread_count > 0 (например, состояние
#      уже было испорчено прежней версией), берётся последнее входящее из
#      messages, чтобы отправить messages.markAsRead и сбросить счётчик.
#
# Откат: пересобрать из orig/ (патч только добавляет проверки и метод).
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
MARK = "f98_unread_state"

# 1. Message: поле и отметки достоверности read_state.
msg_path = "decode/smali/com/perm/kate/api/Message.smali"
with open(msg_path, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f98 Message: уже применён")
else:
    old = """.field public read_state:Z
"""
    new = """.field public read_state:Z

# f98_unread_state: true, если read_state получен из флагов long-poll или
# conversations (in_read/out_read); у истории без conversations — false.
.field public read_state_known:Z
"""
    assert s.count(old) == 1, "f98: поле read_state в Message не найдено однозначно"
    s = s.replace(old, new, 1)

    # long-poll: флаги содержат достоверный read_state.
    old = """    .line 293
    :goto_0
    iput-boolean v5, v0, Lcom/perm/kate/api/Message;->read_state:Z

    and-int/2addr v3, v4
"""
    new = """    .line 293
    :goto_0
    iput-boolean v5, v0, Lcom/perm/kate/api/Message;->read_state:Z

    # f98_unread_state: флаги long-poll содержат достоверный read_state
    const/4 v5, 0x1

    iput-boolean v5, v0, Lcom/perm/kate/api/Message;->read_state_known:Z

    and-int/2addr v3, v4
"""
    assert s.count(old) == 1, "f98: parse(JSONArray) в Message не найден однозначно"
    s = s.replace(old, new, 1)

    # conversations: read_state рассчитан по in_read/out_read.
    old = """    .line 207
    :goto_0
    iget-object v0, p0, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;
"""
    new = """    .line 207
    :goto_0
    # f98_unread_state: read_state рассчитан по in_read/out_read
    const/4 v6, 0x1

    iput-boolean v6, p0, Lcom/perm/kate/api/Message;->read_state_known:Z

    iget-object v0, p0, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;
"""
    assert s.count(old) == 1, "f98: parseConversation в Message не найден однозначно"
    s = s.replace(old, new, 1)

    with open(msg_path, "w", encoding="utf-8") as f:
        f.write(s)
    print("f98 Message: добавлено поле read_state_known")

# 2. Api.parseMessages: при наличии conversations read_state достоверен.
api_path = "decode/smali/com/perm/kate/api/Api.smali"
with open(api_path, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f98 Api: уже применён")
else:
    old = """    .line 1066
    :goto_6
    invoke-static {v8, v9}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;
"""
    new = """    .line 1066
    :goto_6
    # f98_unread_state: read_state из conversations (in_read/out_read) достоверен
    const/4 v11, 0x1

    iput-boolean v11, v7, Lcom/perm/kate/api/Message;->read_state_known:Z

    invoke-static {v8, v9}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;
"""
    assert s.count(old) == 1, "f98: ветка parseMessages в Api не найдена однозначно"
    s = s.replace(old, new, 1)
    with open(api_path, "w", encoding="utf-8") as f:
        f.write(s)
    print("f98 Api: parseMessages отмечает достоверный read_state")

# 3. DataHelper: не затирать read_state входящего значением истории,
#    плюс метод чтения unread_count чата.
db_path = "decode/smali/com/perm/kate/db/DataHelper.smali"
with open(db_path, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f98 DataHelper: уже применён")
else:
    old = """    .line 3532
    iget-boolean v1, p1, Lcom/perm/kate/api/Message;->read_state:Z

    invoke-static {v1}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object v1

    const-string v2, "read_state"

    invoke-virtual {v0, v2, v1}, Landroid/content/ContentValues;->put(Ljava/lang/String;Ljava/lang/Integer;)V
"""
    new = """    # f98_unread_state: не затирать локальный read_state входящего значением
    # по умолчанию из истории (messages.getHistory не содержит read_state).
    # Пишем read_state для исходящих, для достоверных источников и для
    # явного read_state=false; неизвестный read_state=true у входящего
    # оставляем без изменений (значение уже есть в БД).
    iget-boolean v1, p1, Lcom/perm/kate/api/Message;->is_out:Z

    if-eqz v1, :f98_rs_in

    goto :f98_rs_put

    :f98_rs_in
    iget-boolean v1, p1, Lcom/perm/kate/api/Message;->read_state_known:Z

    if-eqz v1, :f98_rs_unknown

    goto :f98_rs_put

    :f98_rs_unknown
    iget-boolean v1, p1, Lcom/perm/kate/api/Message;->read_state:Z

    if-nez v1, :f98_rs_done

    :f98_rs_put
    .line 3532
    iget-boolean v1, p1, Lcom/perm/kate/api/Message;->read_state:Z

    invoke-static {v1}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object v1

    const-string v2, "read_state"

    invoke-virtual {v0, v2, v1}, Landroid/content/ContentValues;->put(Ljava/lang/String;Ljava/lang/Integer;)V

    :f98_rs_done
"""
    assert s.count(old) == 1, "f98: блок read_state в updateMessage не найден однозначно"
    s = s.replace(old, new, 1)

    old = """.method public setUnreadCountInChat(JJIJ)V
"""
    new = """.method public getChatUnreadCount(JJJ)I
    .locals 5

    # f98_unread_state: текущий счётчик непрочитанных в чате (thread_id,
    # account_id, group_id) для запасного сброса в markAllAsRead.
    const/4 v2, 0x0

    iget-object v0, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v0}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v0

    const/4 v1, 0x3

    new-array v1, v1, [Ljava/lang/String;

    const/4 v2, 0x0

    invoke-static {p1, p2}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1

    aput-object p1, v1, v2

    const/4 v2, 0x1

    invoke-static {p3, p4}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1

    aput-object p1, v1, v2

    const/4 v2, 0x2

    invoke-static {p5, p6}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1

    aput-object p1, v1, v2

    const/4 v2, 0x0

    const-string v3, "SELECT unread_count FROM chat WHERE chat_id=? AND account_id=? AND group_id=?"

    invoke-virtual {v0, v3, v1}, Landroid/database/sqlite/SQLiteDatabase;->rawQuery(Ljava/lang/String;[Ljava/lang/String;)Landroid/database/Cursor;

    move-result-object v0

    if-eqz v0, :f98_uc_ret

    invoke-interface {v0}, Landroid/database/Cursor;->moveToFirst()Z

    move-result v1

    if-eqz v1, :f98_uc_close

    const/4 v1, 0x0

    invoke-interface {v0, v1}, Landroid/database/Cursor;->getInt(I)I

    move-result v2

    :f98_uc_close
    invoke-interface {v0}, Landroid/database/Cursor;->close()V

    :f98_uc_ret
    return v2
.end method

.method public setUnreadCountInChat(JJIJ)V
"""
    assert s.count(old) == 1, "f98: setUnreadCountInChat в DataHelper не найден однозначно"
    s = s.replace(old, new, 1)

    with open(db_path, "w", encoding="utf-8") as f:
        f.write(s)
    print("f98 DataHelper: read_state сохраняется, добавлен getChatUnreadCount")

# 4. MessageThreadFragment.markAllAsRead: запасной путь по chat.unread_count.
mtf_path = "decode/smali/com/perm/kate/MessageThreadFragment.smali"
with open(mtf_path, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f98 MessageThreadFragment: уже применён")
else:
    old = """.method public markAllAsRead()V
    .locals 2

    .line 2290
    iget-boolean v0, p0, Lcom/perm/kate/MessageThreadFragment;->read:Z

    if-nez v0, :cond_0

    goto :goto_0

    :cond_0
    const-wide v0, 0x7fffffffffffffffL

    .line 2294
    invoke-virtual {p0, v0, v1}, Lcom/perm/kate/MessageThreadFragment;->getUnreadIncomingMessages(J)Ljava/util/ArrayList;

    move-result-object v0

    .line 2295
    invoke-virtual {v0}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v1

    if-eqz v1, :cond_1

    :goto_0
    return-void

    .line 2297
    :cond_1
    invoke-virtual {p0, v0}, Lcom/perm/kate/MessageThreadFragment;->setAsRead(Ljava/util/ArrayList;)V

    .line 2298
    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    invoke-static {v0}, Lcom/perm/kate/KateWidgetMessages;->displayNewData(Landroid/content/Context;)V

    return-void
.end method
"""
    new = """.method public markAllAsRead()V
    .locals 12

    .line 2290
    iget-boolean v0, p0, Lcom/perm/kate/MessageThreadFragment;->read:Z

    if-nez v0, :cond_0

    goto :goto_0

    :cond_0
    const-wide v0, 0x7fffffffffffffffL

    .line 2294
    invoke-virtual {p0, v0, v1}, Lcom/perm/kate/MessageThreadFragment;->getUnreadIncomingMessages(J)Ljava/util/ArrayList;

    move-result-object v0

    .line 2295
    invoke-virtual {v0}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v1

    if-eqz v1, :f98_unread_ready

    # f98_unread_state: если непрочитанных в истории нет, но сервер всё ещё
    # считает чат непрочитанным (chat.unread_count > 0), берём последнее
    # входящее из messages — этого достаточно для messages.markAsRead и
    # сброса счётчика (лечит состояние, испорченное прежней версией).
    sget-object v1, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v2, p0, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    iget-wide v4, p0, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v6, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    invoke-virtual/range {v1 .. v7}, Lcom/perm/kate/db/DataHelper;->getChatUnreadCount(JJJ)I

    move-result v1

    if-gtz v1, :f98_unread_fallback

    goto :goto_0

    :f98_unread_fallback
    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    iget-object v1, p0, Lcom/perm/kate/MessageThreadFragment;->messages:Ljava/util/ArrayList;

    invoke-virtual {v1}, Ljava/util/ArrayList;->size()I

    move-result v2

    const/4 v3, 0x0

    const-wide/16 v4, 0x0

    :f98_unread_scan
    if-ge v3, v2, :f98_unread_scan_done

    invoke-virtual {v1, v3}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v6

    check-cast v6, Lcom/perm/kate/api/Message;

    iget-boolean v7, v6, Lcom/perm/kate/api/Message;->is_out:Z

    if-nez v7, :f98_unread_next

    iget-wide v8, v6, Lcom/perm/kate/api/Message;->mid:J

    cmp-long v7, v8, v4

    if-lez v7, :f98_unread_next

    move-wide v4, v8

    :f98_unread_next
    add-int/lit8 v3, v3, 0x1

    goto :f98_unread_scan

    :f98_unread_scan_done
    const-wide/16 v8, 0x0

    cmp-long v1, v4, v8

    if-gtz v1, :f98_unread_found

    goto :goto_0

    :f98_unread_found
    invoke-static {v4, v5}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    :f98_unread_ready
    invoke-virtual {p0, v0}, Lcom/perm/kate/MessageThreadFragment;->setAsRead(Ljava/util/ArrayList;)V

    .line 2298
    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    invoke-static {v0}, Lcom/perm/kate/KateWidgetMessages;->displayNewData(Landroid/content/Context;)V

    return-void

    :goto_0
    return-void
.end method
"""
    assert s.count(old) == 1, "f98: markAllAsRead не найден однозначно"
    s = s.replace(old, new, 1)
    with open(mtf_path, "w", encoding="utf-8") as f:
        f.write(s)
    print("f98 MessageThreadFragment: добавлен запасной путь markAllAsRead")
PYEOF
