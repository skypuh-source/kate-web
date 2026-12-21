#!/bin/sh
# патч f66 (2026-12-02): два пространства id в web-канале.
#
# Найдено при проверке f65 (11-diagnostics-message-ids.md, раздел 7):
#   * `messages.getHistory` в web-канале отдаёт id сообщения как
#     conversation_message_id (небольшой номер внутри диалога);
#   * long-poll присылает глобальный id (506xxx) и не присылает cmid;
#   * `messages.send` тоже возвращает глобальный id.
# Поэтому в колонке `messages.message_id` лежат оба вида id:
#   - mid == cmid  -> строка из getHistory, удаляется через `cmids` + peer_id;
#   - mid != cmid  -> строка из long-poll/отправки, удаляется через
#     `message_ids` (глобальный id).
# `messages.delete` не принимает оба параметра сразу, а на чужой id молча
# ничего не удаляет, поэтому перед локальным удалением запоминаем cmid строки
# и кодируем глобальные id отрицательными. Api.deleteMessage разбирает знак и
# шлёт до двух запросов: `cmids` для канонических строк и `message_ids` для
# глобальных.
#
# Второй дефект: в «Избранном» своё сообщение приходит из web long-poll с
# flags=1 (is_out=0) и без cmid. LongPoll писал его в БД вторым рядом, пока
# `messages.send` писал свой. Теперь для сообщений, где uid == account_id,
# is_out принудительно ставится в true — LongPoll их не дублирует, как и в
# обычных диалогах. Плюс createOrUpdateMessage синхронизирован, чтобы гонка
# «проверили — вставили» не давала двух строк.
#
# Что НЕ меняется: формат БД, схема, подпись, тексты, диалоги удаления.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
import sys

def read(path):
    return open(path).read()

def write(path, s):
    open(path, "w").write(s)

def replace_method(path, sig, new_method):
    s = read(path)
    if sig not in s:
        print("f66: %s: сигнатура не найдена: %s" % (path, sig))
        sys.exit(1)
    i = s.index(sig)
    j = s.index("\n.end method", i) + len("\n.end method")
    old_method = s[i:j]
    marker = None
    for line in new_method.splitlines():
        line = line.strip()
        if line.startswith("# f66"):
            marker = line
            break
    if marker and marker in old_method:
        print("f66: %s: уже пропатчен" % path)
        return
    s = s[:i] + new_method + s[j:]
    write(path, s)
    print("f66: %s: %s" % (path, sig.strip()))

def replace_once(path, old, new):
    s = read(path)
    got = s.count(old)
    if got != 1:
        print("f66: %s: ожидалось 1 вхождение, найдено %d\n%s" % (path, got, old[:200]))
        sys.exit(1)
    write(path, s.replace(old, new, 1))
    print("f66: %s: точечная правка" % path)

# --------------------------------------------------------------- DataHelper
# Новый метод: cmid строки по глобальному message_id + треду.
# Возвращает 0, если строки нет.
DH = "decode/smali/com/perm/kate/db/DataHelper.smali"
s = read(DH)
anchor = ".method public createOrUpdateMessage(Lcom/perm/kate/api/Message;JZJ)Z"
new_method = """.method public fetchMessageCmid(JJJJ)J
    # f66_id_space: cmid строки до локального удаления
    .locals 6

    invoke-static {p1, p2}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v0

    invoke-static {p3, p4}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v1

    invoke-static {p5, p6}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v2

    invoke-static {p7, p8}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object v3

    const/4 v4, 0x4

    new-array v4, v4, [Ljava/lang/String;

    const/4 v5, 0x0

    aput-object v0, v4, v5

    const/4 v0, 0x1

    aput-object v1, v4, v0

    const/4 v0, 0x2

    aput-object v2, v4, v0

    const/4 v0, 0x3

    aput-object v3, v4, v0

    iget-object v0, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v0}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v0

    const-string v1, "SELECT COALESCE(MAX(cmid),0) FROM messages WHERE message_id=? AND account_id=? AND group_id=? AND chat_id=?"

    invoke-static {v0, v1, v4}, Landroid/database/DatabaseUtils;->longForQuery(Landroid/database/sqlite/SQLiteDatabase;Ljava/lang/String;[Ljava/lang/String;)J

    move-result-wide v0

    return-wide v0
.end method

"""
if "fetchMessageCmid" not in s:
    s = s.replace(anchor, new_method + anchor, 1)
    write(DH, s)
    print("f66: DataHelper.fetchMessageCmid добавлен")
else:
    print("f66: DataHelper.fetchMessageCmid уже есть")

# createOrUpdateMessage под monitor: закрываем гонку двух вставок.
new_cou = """.method public createOrUpdateMessage(Lcom/perm/kate/api/Message;JZJ)Z
    .locals 10

    # f66_sync: long-poll и messages.send не должны вставить две строки
    monitor-enter p0

    :try_start_f66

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

    .line 3629
    iget-object v0, p1, Lcom/perm/kate/api/Message;->attachments:Ljava/util/ArrayList;

    invoke-virtual {p0, v0, p2, p3}, Lcom/perm/kate/db/DataHelper;->createAttachedObjects(Ljava/util/ArrayList;J)V

    move-object v1, p0

    move-object v2, p1

    move-wide v3, p2

    move-wide v5, p5

    .line 3631
    invoke-virtual/range {v1 .. v6}, Lcom/perm/kate/db/DataHelper;->updateMessage(Lcom/perm/kate/api/Message;JJ)Z

    move-result p1

    if-nez p1, :cond_1

    move-object v1, p0

    .line 3632
    invoke-virtual/range {v1 .. v6}, Lcom/perm/kate/db/DataHelper;->createMessage(Lcom/perm/kate/api/Message;JJ)V

    .line 3633
    iget-object p1, v2, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;

    iget-wide p2, v2, Lcom/perm/kate/api/Message;->uid:J

    invoke-static {p2, p3}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object p2

    invoke-static {p1, p2}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide p1

    if-eqz p4, :cond_0

    move-object v1, p0

    move-wide v6, v5

    move-wide v4, v3

    move-wide v2, p1

    .line 3635
    invoke-virtual/range {v1 .. v7}, Lcom/perm/kate/db/DataHelper;->ensureChatExists(JJJ)V

    :cond_0
    const/4 p1, 0x1

    monitor-exit p0

    return p1

    :cond_1
    const/4 p1, 0x0

    :try_end_f66
    monitor-exit p0

    return p1
    :catchall_f66
    move-exception v0

    monitor-exit p0

    throw v0

    .catchall {:try_start_f66 .. :try_end_f66} :catchall_f66
.end method"""
replace_method(DH, ".method public createOrUpdateMessage(Lcom/perm/kate/api/Message;JZJ)Z", new_cou)

# ------------------------------------------------- MessageThreadFragment
# Кодируем глобальные id отрицательными до локального удаления.
MTF = "decode/smali/com/perm/kate/MessageThreadFragment.smali"
new_del = """.method public final deleteSelectedMessages(ZZ)V
    # f64_delete_thread: удаление только в своём треде
    # f66_id_space: до удаления запоминаем cmid; глобальные id идут со знаком -
    .locals 14

    .line 2134
    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment;->selectedMessages:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->size()I

    move-result v1

    const/4 v2, 0x0

    new-instance v13, Ljava/util/ArrayList;

    invoke-direct {v13}, Ljava/util/ArrayList;-><init>()V

    :goto_0
    if-ge v2, v1, :cond_0

    invoke-virtual {v0, v2}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v3

    add-int/lit8 v2, v2, 0x1

    check-cast v3, Ljava/lang/Long;

    # f66_id_space: cmid строки, пока она ещё в БД
    sget-object v4, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    invoke-virtual {v3}, Ljava/lang/Long;->longValue()J

    move-result-wide v5

    iget-wide v7, p0, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v9, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    iget-wide v11, p0, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    invoke-virtual/range {v4 .. v12}, Lcom/perm/kate/db/DataHelper;->fetchMessageCmid(JJJJ)J

    move-result-wide v4

    invoke-virtual {v3}, Ljava/lang/Long;->longValue()J

    move-result-wide v6

    cmp-long v8, v4, v6

    if-nez v8, :f66_global_id

    invoke-virtual {v13, v3}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    goto :f66_id_done

    :f66_global_id
    neg-long v6, v6

    invoke-static {v6, v7}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v6

    invoke-virtual {v13, v6}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    :f66_id_done
    .line 2135
    sget-object v4, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    invoke-virtual {v3}, Ljava/lang/Long;->longValue()J

    move-result-wide v5

    iget-wide v7, p0, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v9, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    iget-wide v11, p0, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    invoke-virtual/range {v4 .. v12}, Lcom/perm/kate/db/DataHelper;->deleteMessage(JJJJ)V

    goto :goto_0

    .line 2136
    :cond_0
    invoke-direct {p0}, Lcom/perm/kate/MessageThreadFragment;->requeryOnUiThread()V

    .line 2137
    move-object v0, v13

    .line 2138
    new-instance v1, Lcom/perm/kate/MessageThreadFragment$29;

    move/from16 v2, p2

    invoke-direct {v1, p0, v0, p1, v2}, Lcom/perm/kate/MessageThreadFragment$29;-><init>(Lcom/perm/kate/MessageThreadFragment;Ljava/util/ArrayList;ZZ)V

    .line 2151
    invoke-virtual {v1}, Ljava/lang/Thread;->start()V

    .line 2152
    invoke-virtual {p0}, Lcom/perm/kate/MessageThreadFragment;->clearSelectedMessages()V

    return-void
.end method"""
replace_method(MTF, ".method public final deleteSelectedMessages(ZZ)V", new_del)

# ----------------------------------------- DialogAttachmentsFragment$13
DAF = "decode/smali/com/perm/kate/DialogAttachmentsFragment$13.smali"
new_run = """.method public run()V
    .locals 12

    # f65_cmids: peer_id как в штатном getPeerId()
    iget-object v0, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    iget-wide v4, v0, Lcom/perm/kate/DialogAttachmentsFragment;->message_uid:J

    const-wide/16 v1, 0x0

    cmp-long v2, v4, v1

    if-nez v2, :f65_peer_done

    const-wide/32 v4, 0x77359400

    iget-wide v1, v0, Lcom/perm/kate/DialogAttachmentsFragment;->chat_id:J

    add-long/2addr v4, v1

    :f65_peer_done

    # f66_id_space: cmid до удаления, глобальный id -> со знаком минус
    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v1, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->val$long_mid:J

    iget-object v9, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    iget-wide v3, v9, Lcom/perm/kate/DialogAttachmentsFragment;->account_id:J

    iget-wide v5, v9, Lcom/perm/kate/DialogAttachmentsFragment;->group_id:J

    iget-wide v7, v9, Lcom/perm/kate/DialogAttachmentsFragment;->thread_id:J

    invoke-virtual/range {v0 .. v8}, Lcom/perm/kate/db/DataHelper;->fetchMessageCmid(JJJJ)J

    move-result-wide v10

    iget-wide v2, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->val$long_mid:J

    cmp-long v4, v10, v2

    if-nez v4, :f66_global_id

    invoke-static {v2, v3}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v0

    goto :f66_boxed

    :f66_global_id
    neg-long v2, v2

    invoke-static {v2, v3}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v0

    :f66_boxed

    .line 692
    new-instance v1, Ljava/util/ArrayList;

    const/4 v2, 0x1

    invoke-direct {v1, v2}, Ljava/util/ArrayList;-><init>(I)V

    .line 693
    invoke-virtual {v1, v0}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    .line 695
    sget-object v0, Lcom/perm/kate/KApplication;->session:Lcom/perm/kate/session/Session;

    iget-object v2, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    invoke-virtual {v2}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v7

    const/4 v2, 0x0

    const/4 v3, 0x0

    const/4 v6, 0x0

    invoke-virtual/range {v0 .. v7}, Lcom/perm/kate/session/Session;->deleteMessage(Ljava/util/ArrayList;Ljava/lang/Integer;ZJLcom/perm/kate/session/Callback;Landroid/app/Activity;)V

    return-void
.end method"""
replace_method(DAF, ".method public run()V", new_run)

# ---------------------------------------------------------------------- Api
API = "decode/smali/com/perm/kate/api/Api.smali"
new_api = """.method public deleteMessage(Ljava/util/Collection;Ljava/lang/Integer;ZJ)Ljava/lang/String;
    # f66_id_space: положительные id -> cmids, отрицательные (глобальные)
    # -> message_ids. VK не принимает оба параметра одновременно.
    .locals 10

    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    new-instance v1, Ljava/util/ArrayList;

    invoke-direct {v1}, Ljava/util/ArrayList;-><init>()V

    invoke-interface {p1}, Ljava/util/Collection;->iterator()Ljava/util/Iterator;

    move-result-object v2

    :goto_f66
    invoke-interface {v2}, Ljava/util/Iterator;->hasNext()Z

    move-result v3

    if-eqz v3, :cond_f66

    invoke-interface {v2}, Ljava/util/Iterator;->next()Ljava/lang/Object;

    move-result-object v3

    check-cast v3, Ljava/lang/Long;

    invoke-virtual {v3}, Ljava/lang/Long;->longValue()J

    move-result-wide v4

    const-wide/16 v6, 0x0

    cmp-long v6, v4, v6

    if-lez v6, :f66_global

    invoke-virtual {v0, v3}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    goto :goto_f66

    :f66_global
    neg-long v4, v4

    invoke-static {v4, v5}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v3

    invoke-virtual {v1, v3}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    goto :goto_f66

    :cond_f66
    invoke-virtual {v0}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v2

    if-nez v2, :f66_skip_cmids

    move-object v2, p0

    move-object v3, v0

    const-string v4, "cmids"

    move-object v5, p2

    move v6, p3

    move-wide v7, p4

    invoke-direct/range {v2 .. v8}, Lcom/perm/kate/api/Api;->deleteMessagesParam(Ljava/util/Collection;Ljava/lang/String;Ljava/lang/Integer;ZJ)Ljava/lang/String;

    :f66_skip_cmids
    invoke-virtual {v1}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v2

    if-nez v2, :f66_done

    move-object v2, p0

    move-object v3, v1

    const-string v4, "message_ids"

    move-object v5, p2

    move v6, p3

    move-wide v7, p4

    invoke-direct/range {v2 .. v8}, Lcom/perm/kate/api/Api;->deleteMessagesParam(Ljava/util/Collection;Ljava/lang/String;Ljava/lang/Integer;ZJ)Ljava/lang/String;

    :f66_done
    const/4 v0, 0x0

    return-object v0
.end method

.method private deleteMessagesParam(Ljava/util/Collection;Ljava/lang/String;Ljava/lang/Integer;ZJ)Ljava/lang/String;
    .locals 3

    new-instance v0, Lcom/perm/kate/api/Params;

    const-string v1, "messages.delete"

    invoke-direct {v0, v1}, Lcom/perm/kate/api/Params;-><init>(Ljava/lang/String;)V

    invoke-virtual {p0, p1}, Lcom/perm/kate/api/Api;->arrayToString(Ljava/util/Collection;)Ljava/lang/String;

    move-result-object v1

    invoke-virtual {v0, p2, v1}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/String;)V

    const-string v1, "peer_id"

    invoke-static {p5, p6}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v2

    invoke-virtual {v0, v1, v2}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/Long;)V

    const-string v1, "delete_for_all"

    invoke-virtual {v0, v1, p3}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/Integer;)V

    const-string v1, "spam"

    invoke-static {p4}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object v2

    invoke-virtual {v0, v1, v2}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/Integer;)V

    invoke-virtual {p0, v0}, Lcom/perm/kate/api/Api;->sendRequest(Lcom/perm/kate/api/Params;)Lorg/json/JSONObject;

    const/4 v0, 0x0

    return-object v0
.end method"""
replace_method(API, ".method public deleteMessage(Ljava/util/Collection;Ljava/lang/Integer;ZJ)Ljava/lang/String;", new_api)

# ---------------------------------------------------------------- LongPoll
LP = "decode/smali/com/perm/kate/LongPoll.smali"
old = """    .line 443
    :cond_12
    invoke-static {v0}, Lcom/perm/kate/api/Message;->parse(Lorg/json/JSONArray;)Lcom/perm/kate/api/Message;

    move-result-object v2
"""
new = """    .line 443
    :cond_12
    invoke-static {v0}, Lcom/perm/kate/api/Message;->parse(Lorg/json/JSONArray;)Lcom/perm/kate/api/Message;

    move-result-object v2

    # f66_self_out: web long-poll отдаёт своё сообщение в «Избранном»
    # с flags=1 (is_out=0) и без cmid — не пишем его вторым рядом.
    iget-wide v4, v2, Lcom/perm/kate/api/Message;->uid:J

    iget-wide v12, v1, Lcom/perm/kate/LongPoll;->account_id:J

    cmp-long v4, v4, v12

    if-nez v4, :f66_self_done

    const/4 v4, 0x1

    iput-boolean v4, v2, Lcom/perm/kate/api/Message;->is_out:Z

    :f66_self_done
"""
if "f66_self_out" in read(LP):
    print("f66: LongPoll уже пропатчен")
else:
    replace_once(LP, old, new)

print("f66: готово")
EOF
