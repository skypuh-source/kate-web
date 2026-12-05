#!/bin/sh
# патч f68 (2026-12-05): chat_id (thread_id) в трёх методах работы с сообщениями.
#
# Найдено аудитом (12-audit-checklist.md, B-12/D-02): в `messages` колонка
# `chat_id` хранит thread_id (см. ThreadIdHelper.makeThreadId):
#   * беседа:  chat_id > 0        -> chat_id;
#   * личный:  chat_id = 0, uid>0 -> -uid;
#   * группа:  chat_id = 0, uid<0 -> uid - 2000000000.
# `message_id` — это либо глобальный mid (long-poll/отправка), либо cmid
# (история), а cmid небольшой и повторяется в разных диалогах. Поэтому
# `updateMessageText`, `setMessageImportant` и `setMessageReadState` без
# `chat_id` могли изменить строку в чужом треде.
#
# Что делаем:
#   1. DataHelper.setMessageImportant(JZJJ)   -> setMessageImportant(JZJJJ):
#      + chat_id=? в WHERE, четвёртый аргумент.
#   2. DataHelper.updateMessageText(JJJString)-> updateMessageText(JJJJString):
#      + chat_id=? в WHERE, thread_id перед body.
#   3. DataHelper.setMessageReadState(ArrayList;ZJJ) ->
#      setMessageReadState(ArrayList;ZJJJ): + chat_id=? в WHERE. Если thread_id
#      равен 0 (long-poll события 2/3 не несут peer), фильтр не добавляется —
#      глобальный mid там уникален, поведение прежнее.
#   4. Вызовы: фрагменты передают `thread_id`; LongPoll type 5 считает
#      makeThreadId(chat_id, uid); MessagesFragment.markAsRead — makeThreadId
#      из p3/p5; DialogAttachmentsFragment — из chat_id/message_uid.
#   5. MessageThreadFragment.displayThread пересчитывает thread_id при смене
#      треда (раньше обновлялись только chat_id/message_uid).
#
# Что НЕ меняется: схема БД, формат id, тексты, подпись, сетевые запросы.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
import sys

def read(path):
    return open(path).read()

def write(path, s):
    open(path, "w").write(s)

def replace_method(path, sig, new_method, marker="f68_chat_scope"):
    s = read(path)
    new_sig = new_method.split("\n", 1)[0]
    if sig not in s:
        if new_sig in s and marker in s:
            print("f68: %s: уже пропатчен (%s)" % (path, new_sig.strip()))
            return
        print("f68: %s: сигнатура не найдена: %s" % (path, sig))
        sys.exit(1)
    i = s.index(sig)
    j = s.index("\n.end method", i) + len("\n.end method")
    old = s[i:j]
    if marker in old:
        print("f68: %s: уже пропатчен (%s)" % (path, sig.strip()))
        return
    s = s[:i] + new_method + s[j:]
    write(path, s)
    print("f68: %s: %s" % (path, sig.strip()))

def replace_once(path, old, new, what):
    s = read(path)
    if s.count(new) == 1:
        print("f68: %s: %s: уже пропатчено" % (path, what))
        return
    got = s.count(old)
    if got != 1:
        print("f68: %s: %s: ожидалось 1 вхождение, найдено %d\n%s"
              % (path, what, got, old[:240]))
        sys.exit(1)
    write(path, s.replace(old, new, 1))
    print("f68: %s: %s" % (path, what))

DH = "decode/smali/com/perm/kate/db/DataHelper.smali"

# --------------------------------------------------------- setMessageImportant
replace_method(DH, ".method public setMessageImportant(JZJJ)V", """.method public setMessageImportant(JZJJJ)V
    .locals 2

    .line 3887
    new-instance v0, Landroid/content/ContentValues;

    invoke-direct {v0}, Landroid/content/ContentValues;-><init>()V

    .line 3888
    const-string v1, "important"

    invoke-static {p3}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object p3

    invoke-virtual {v0, v1, p3}, Landroid/content/ContentValues;->put(Ljava/lang/String;Ljava/lang/Integer;)V

    .line 3889
    iget-object p3, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {p3}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object p3

    .line 3891
    invoke-static {p1, p2}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1

    invoke-static {p4, p5}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p2

    invoke-static {p6, p7}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p4

    # f68_chat_scope: thread_id (колонка messages.chat_id)
    invoke-static {p8, p9}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p6

    const/4 p5, 0x4

    new-array p5, p5, [Ljava/lang/String;

    const/4 p7, 0x0

    aput-object p1, p5, p7

    const/4 p1, 0x1

    aput-object p2, p5, p1

    const/4 p1, 0x2

    aput-object p4, p5, p1

    const/4 p1, 0x3

    aput-object p6, p5, p1

    .line 3890
    const-string p1, "messages"

    const-string p2, "message_id=? AND account_id=? AND group_id=? AND chat_id=?"

    invoke-virtual {p3, p1, v0, p2, p5}, Landroid/database/sqlite/SQLiteDatabase;->update(Ljava/lang/String;Landroid/content/ContentValues;Ljava/lang/String;[Ljava/lang/String;)I

    return-void
.end method""")

# ----------------------------------------------------------- updateMessageText
replace_method(DH, ".method public updateMessageText(JJJLjava/lang/String;)V", """.method public updateMessageText(JJJJLjava/lang/String;)V
    .locals 5

    .line 3548
    new-instance v0, Landroid/content/ContentValues;

    invoke-direct {v0}, Landroid/content/ContentValues;-><init>()V

    .line 3549
    const-string v1, "body"

    invoke-static {p9}, Lcom/perm/kate/db/DbCrypto;->encrypt(Ljava/lang/String;)Ljava/lang/String;

    move-result-object p9

    invoke-virtual {v0, v1, p9}, Landroid/content/ContentValues;->put(Ljava/lang/String;Ljava/lang/String;)V

    .line 3550
    invoke-static {}, Ljava/lang/System;->currentTimeMillis()J

    move-result-wide v1

    const-wide/16 v3, 0x3e8

    div-long/2addr v1, v3

    invoke-static {v1, v2}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v1

    const-string v2, "update_time"

    invoke-virtual {v0, v2, v1}, Landroid/content/ContentValues;->put(Ljava/lang/String;Ljava/lang/Long;)V

    .line 3551
    iget-object v1, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v1}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v1

    .line 3553
    invoke-static {p1, p2}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p1

    invoke-static {p3, p4}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p2

    invoke-static {p5, p6}, Ljava/lang/Long;->toString(J)Ljava/lang/String;

    move-result-object p3

    # f68_chat_scope: thread_id (колонка messages.chat_id)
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

    .line 3552
    const-string p1, "messages"

    const-string p2, "message_id=? AND account_id=? AND group_id=? AND chat_id=?"

    invoke-virtual {v1, p1, v0, p2, p5}, Landroid/database/sqlite/SQLiteDatabase;->update(Ljava/lang/String;Landroid/content/ContentValues;Ljava/lang/String;[Ljava/lang/String;)I

    return-void
.end method""")

# ---------------------------------------------------------- setMessageReadState
replace_method(DH, ".method public setMessageReadState(Ljava/util/ArrayList;ZJJ)V", """.method public setMessageReadState(Ljava/util/ArrayList;ZJJJ)V
    .locals 5

    .line 3847
    invoke-virtual {p1}, Ljava/util/ArrayList;->size()I

    move-result v0

    const-string v1, ""

    const/4 v2, 0x0

    :goto_0
    if-ge v2, v0, :cond_1

    invoke-virtual {p1, v2}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v3

    add-int/lit8 v2, v2, 0x1

    check-cast v3, Ljava/lang/Long;

    .line 3848
    invoke-virtual {v1}, Ljava/lang/String;->isEmpty()Z

    move-result v4

    if-nez v4, :cond_0

    .line 3850
    const-string v4, ","

    invoke-virtual {v1, v4}, Ljava/lang/String;->concat(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    .line 3852
    :cond_0
    new-instance v4, Ljava/lang/StringBuilder;

    invoke-direct {v4, v1}, Ljava/lang/StringBuilder;-><init>(Ljava/lang/String;)V

    invoke-virtual {v4, v3}, Ljava/lang/StringBuilder;->append(Ljava/lang/Object;)Ljava/lang/StringBuilder;

    invoke-virtual {v4}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v1

    goto :goto_0

    .line 3854
    :cond_1
    new-instance p1, Ljava/lang/StringBuilder;

    const-string v0, "("

    invoke-direct {p1, v0}, Ljava/lang/StringBuilder;-><init>(Ljava/lang/String;)V

    invoke-virtual {p1, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    const-string v0, ")"

    invoke-virtual {p1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {p1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object p1

    .line 3856
    new-instance v0, Landroid/content/ContentValues;

    invoke-direct {v0}, Landroid/content/ContentValues;-><init>()V

    .line 3857
    const-string v1, "read_state"

    invoke-static {p2}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object p2

    invoke-virtual {v0, v1, p2}, Landroid/content/ContentValues;->put(Ljava/lang/String;Ljava/lang/Integer;)V

    .line 3858
    iget-object p2, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {p2}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object p2

    .line 3859
    new-instance v1, Ljava/lang/StringBuilder;

    const-string v2, "message_id in "

    invoke-direct {v1, v2}, Ljava/lang/StringBuilder;-><init>(Ljava/lang/String;)V

    invoke-virtual {v1, p1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    const-string p1, " AND account_id="

    invoke-virtual {v1, p1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v1, p3, p4}, Ljava/lang/StringBuilder;->append(J)Ljava/lang/StringBuilder;

    const-string p1, " AND group_id="

    invoke-virtual {v1, p1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v1, p5, p6}, Ljava/lang/StringBuilder;->append(J)Ljava/lang/StringBuilder;

    # f68_chat_scope: 0 = тред неизвестен (long-poll 2/3), фильтр не добавляем
    const-wide/16 v2, 0x0

    cmp-long v4, p7, v2

    if-eqz v4, :f68_read_no_thread

    const-string v2, " AND chat_id="

    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v1, p7, p8}, Ljava/lang/StringBuilder;->append(J)Ljava/lang/StringBuilder;

    :f68_read_no_thread
    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object p1

    const/4 p3, 0x0

    const-string p4, "messages"

    invoke-virtual {p2, p4, v0, p1, p3}, Landroid/database/sqlite/SQLiteDatabase;->update(Ljava/lang/String;Landroid/content/ContentValues;Ljava/lang/String;[Ljava/lang/String;)I

    return-void
.end method""")

# ------------------------------------------------ MessageThreadFragment$6$1
replace_method("decode/smali/com/perm/kate/MessageThreadFragment$6$1.smali",
".method public ready(Ljava/lang/Object;)V", """.method public ready(Ljava/lang/Object;)V
    .locals 10

    .line 415
    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v1, p0, Lcom/perm/kate/MessageThreadFragment$6$1;->val$id1:J

    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$6$1;->this$1:Lcom/perm/kate/MessageThreadFragment$6;

    iget-object p1, p1, Lcom/perm/kate/MessageThreadFragment$6;->this$0:Lcom/perm/kate/MessageThreadFragment;

    iget-wide v3, p1, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v5, p1, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    # f68_chat_scope: правим строку только своего треда
    iget-wide v7, p1, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    iget-object v9, p0, Lcom/perm/kate/MessageThreadFragment$6$1;->val$text:Ljava/lang/String;

    invoke-virtual/range {v0 .. v9}, Lcom/perm/kate/db/DataHelper;->updateMessageText(JJJJLjava/lang/String;)V

    .line 416
    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$6$1;->this$1:Lcom/perm/kate/MessageThreadFragment$6;

    iget-object p1, p1, Lcom/perm/kate/MessageThreadFragment$6;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-static {p1}, Lcom/perm/kate/MessageThreadFragment;->-$$Nest$mrequeryOnUiThread(Lcom/perm/kate/MessageThreadFragment;)V

    return-void
.end method""")

# -------------------------------------------------- MessageThreadFragment$22
replace_method("decode/smali/com/perm/kate/MessageThreadFragment$22.smali",
".method public onClick(Landroid/content/DialogInterface;I)V", """.method public onClick(Landroid/content/DialogInterface;I)V
    .locals 10

    .line 1700
    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$22;->val$et_message:Landroid/widget/EditText;

    invoke-virtual {p1}, Landroid/widget/EditText;->getText()Landroid/text/Editable;

    move-result-object p1

    invoke-virtual {p1}, Ljava/lang/Object;->toString()Ljava/lang/String;

    move-result-object v9

    .line 1701
    invoke-static {v9}, Landroid/text/TextUtils;->isEmpty(Ljava/lang/CharSequence;)Z

    move-result p1

    if-eqz p1, :cond_0

    return-void

    .line 1705
    :cond_0
    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v1, p0, Lcom/perm/kate/MessageThreadFragment$22;->val$message_id:J

    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$22;->this$0:Lcom/perm/kate/MessageThreadFragment;

    iget-wide v3, p1, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v5, p1, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    # f68_chat_scope: thread_id, чтобы cmid не попал в другой диалог
    iget-wide v7, p1, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    invoke-virtual/range {v0 .. v9}, Lcom/perm/kate/db/DataHelper;->updateMessageText(JJJJLjava/lang/String;)V

    move-object v5, v9

    .line 1706
    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$22;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-static {p1}, Lcom/perm/kate/MessageThreadFragment;->-$$Nest$mrequeryOnUiThread(Lcom/perm/kate/MessageThreadFragment;)V

    .line 1708
    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$22;->this$0:Lcom/perm/kate/MessageThreadFragment;

    const/4 p2, 0x1

    invoke-virtual {p1, p2}, Lcom/perm/kate/BaseFragment;->showProgressBar(Z)V

    .line 1709
    new-instance v0, Lcom/perm/kate/MessageThreadFragment$22$1;

    iget-object v2, p0, Lcom/perm/kate/MessageThreadFragment$22;->val$message:Lcom/perm/kate/api/Message;

    iget-wide v3, p0, Lcom/perm/kate/MessageThreadFragment$22;->val$message_id:J

    move-object v1, p0

    invoke-direct/range {v0 .. v5}, Lcom/perm/kate/MessageThreadFragment$22$1;-><init>(Lcom/perm/kate/MessageThreadFragment$22;Lcom/perm/kate/api/Message;JLjava/lang/String;)V

    .line 1720
    invoke-virtual {v0}, Ljava/lang/Thread;->start()V

    return-void
.end method""")

# ------------------------------------------------ MessageThreadFragment$24$1
replace_method("decode/smali/com/perm/kate/MessageThreadFragment$24$1.smali",
".method public ready(Ljava/lang/Object;)V", """.method public ready(Ljava/lang/Object;)V
    .locals 13

    .line 1764
    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->this$1:Lcom/perm/kate/MessageThreadFragment$24;

    iget-object p1, p1, Lcom/perm/kate/MessageThreadFragment$24;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {p1}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object p1

    if-eqz p1, :cond_1

    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->this$1:Lcom/perm/kate/MessageThreadFragment$24;

    iget-object p1, p1, Lcom/perm/kate/MessageThreadFragment$24;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {p1}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object p1

    invoke-virtual {p1}, Landroid/app/Activity;->isFinishing()Z

    move-result p1

    if-eqz p1, :cond_0

    goto :goto_0

    .line 1767
    :cond_0
    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->this$1:Lcom/perm/kate/MessageThreadFragment$24;

    iget-object p1, p1, Lcom/perm/kate/MessageThreadFragment$24;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {p1}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object p1

    new-instance v0, Lcom/perm/kate/MessageThreadFragment$24$1$1;

    iget v1, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->val$position:I

    iget-boolean v2, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->val$new_important:Z

    invoke-direct {v0, p0, v1, v2}, Lcom/perm/kate/MessageThreadFragment$24$1$1;-><init>(Lcom/perm/kate/MessageThreadFragment$24$1;IZ)V

    invoke-virtual {p1, v0}, Landroid/app/Activity;->runOnUiThread(Ljava/lang/Runnable;)V

    .line 1777
    sget-object v3, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v4, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->val$long_mid:J

    iget-boolean v6, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->val$new_important:Z

    iget-object p1, p0, Lcom/perm/kate/MessageThreadFragment$24$1;->this$1:Lcom/perm/kate/MessageThreadFragment$24;

    iget-object p1, p1, Lcom/perm/kate/MessageThreadFragment$24;->this$0:Lcom/perm/kate/MessageThreadFragment;

    iget-wide v7, p1, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v9, p1, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    # f68_chat_scope
    iget-wide v11, p1, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    invoke-virtual/range {v3 .. v12}, Lcom/perm/kate/db/DataHelper;->setMessageImportant(JZJJJ)V

    :cond_1
    :goto_0
    return-void
.end method""")

# ------------------------------------------- DialogAttachmentsFragment$14$1
replace_method("decode/smali/com/perm/kate/DialogAttachmentsFragment$14$1.smali",
".method public ready(Ljava/lang/Object;)V", """.method public ready(Ljava/lang/Object;)V
    .locals 14

    .line 713
    iget-object p1, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->this$1:Lcom/perm/kate/DialogAttachmentsFragment$14;

    iget-object p1, p1, Lcom/perm/kate/DialogAttachmentsFragment$14;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    invoke-virtual {p1}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object p1

    if-eqz p1, :cond_1

    iget-object p1, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->this$1:Lcom/perm/kate/DialogAttachmentsFragment$14;

    iget-object p1, p1, Lcom/perm/kate/DialogAttachmentsFragment$14;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    invoke-virtual {p1}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object p1

    invoke-virtual {p1}, Landroid/app/Activity;->isFinishing()Z

    move-result p1

    if-eqz p1, :cond_0

    goto :goto_0

    .line 716
    :cond_0
    iget-object p1, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->this$1:Lcom/perm/kate/DialogAttachmentsFragment$14;

    iget-object p1, p1, Lcom/perm/kate/DialogAttachmentsFragment$14;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    invoke-virtual {p1}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object p1

    new-instance v0, Lcom/perm/kate/DialogAttachmentsFragment$14$1$1;

    iget-wide v1, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->val$long_mid:J

    iget-boolean v3, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->val$new_important:Z

    invoke-direct {v0, p0, v1, v2, v3}, Lcom/perm/kate/DialogAttachmentsFragment$14$1$1;-><init>(Lcom/perm/kate/DialogAttachmentsFragment$14$1;JZ)V

    invoke-virtual {p1, v0}, Landroid/app/Activity;->runOnUiThread(Ljava/lang/Runnable;)V

    .line 732
    sget-object v4, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v5, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->val$long_mid:J

    iget-object p1, p0, Lcom/perm/kate/DialogAttachmentsFragment$14$1;->this$1:Lcom/perm/kate/DialogAttachmentsFragment$14;

    iget-object p1, p1, Lcom/perm/kate/DialogAttachmentsFragment$14;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    iget-wide v8, p1, Lcom/perm/kate/DialogAttachmentsFragment;->account_id:J

    const-wide/16 v10, 0x0

    const/4 v7, 0x0

    # f68_chat_scope: thread_id = chat_id>0 ? chat_id : -uid
    iget-wide v12, p1, Lcom/perm/kate/DialogAttachmentsFragment;->chat_id:J

    invoke-static {v12, v13}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v2

    iget-wide v12, p1, Lcom/perm/kate/DialogAttachmentsFragment;->message_uid:J

    invoke-static {v12, v13}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v12

    invoke-static {v2, v12}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide v12

    invoke-virtual/range {v4 .. v13}, Lcom/perm/kate/db/DataHelper;->setMessageImportant(JZJJJ)V

    :cond_1
    :goto_0
    return-void
.end method""")

# ------------------------------------------------------- MessagesFragment
MF = "decode/smali/com/perm/kate/MessagesFragment.smali"
replace_once(MF, """    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v3, p0, Lcom/perm/kate/MessagesFragment;->account_id:J

    iget-wide v5, p0, Lcom/perm/kate/MessagesFragment;->group_id:J

    const/4 v2, 0x1

    invoke-virtual/range {v0 .. v6}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJ)V""",
"""    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    # f68_chat_scope: p3/p5 — chat_id/uid, thread_id как в колонке messages.chat_id
    invoke-static {p3, p4}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object p1

    invoke-static/range {p5 .. p6}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object p2

    invoke-static {p1, p2}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide v7

    iget-wide v3, p0, Lcom/perm/kate/MessagesFragment;->account_id:J

    iget-wide v5, p0, Lcom/perm/kate/MessagesFragment;->group_id:J

    const/4 v2, 0x1

    invoke-virtual/range {v0 .. v8}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJJ)V""",
"markAsRead -> setMessageReadState")

# ------------------------------------------------ MessageThreadFragment.setAsRead
MTF = "decode/smali/com/perm/kate/MessageThreadFragment.smali"
replace_once(MTF, """    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v3, p0, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v5, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    const/4 v2, 0x1

    move-object v1, p1

    invoke-virtual/range {v0 .. v6}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJ)V""",
"""    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v3, p0, Lcom/perm/kate/MessageThreadFragment;->account_id:J

    iget-wide v5, p0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    # f68_chat_scope
    iget-wide v7, p0, Lcom/perm/kate/MessageThreadFragment;->thread_id:J

    const/4 v2, 0x1

    move-object v1, p1

    invoke-virtual/range {v0 .. v8}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJJ)V""",
"setAsRead -> setMessageReadState")

# ------------------------------------------------ displayThread: thread_id
replace_once(MTF, """    .line 3029
    iput-wide p1, p0, Lcom/perm/kate/MessageThreadFragment;->message_uid:J

    .line 3030
    iput-wide p3, p0, Lcom/perm/kate/MessageThreadFragment;->chat_id:J
""",
"""    .line 3029
    iput-wide p1, p0, Lcom/perm/kate/MessageThreadFragment;->message_uid:J

    .line 3030
    iput-wide p3, p0, Lcom/perm/kate/MessageThreadFragment;->chat_id:J

    # f68_chat_scope: thread_id пересчитываем при смене треда
    iget-wide p1, p0, Lcom/perm/kate/MessageThreadFragment;->message_uid:J

    invoke-static {p1, p2}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object p1

    iget-wide p3, p0, Lcom/perm/kate/MessageThreadFragment;->chat_id:J

    invoke-static {p3, p4}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object p3

    invoke-static {p3, p1}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide p1

    iput-wide p1, p0, Lcom/perm/kate/MessageThreadFragment;->thread_id:J
""",
"displayThread -> thread_id")

# ------------------------------------------------------------------- LongPoll
LP = "decode/smali/com/perm/kate/LongPoll.smali"

# type 5 (edit): + thread_id = makeThreadId(chat_id, uid)
replace_once(LP, """    sget-object v16, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    iget-wide v4, v0, Lcom/perm/kate/api/Message;->mid:J

    iget-wide v12, v1, Lcom/perm/kate/LongPoll;->account_id:J

    iget-wide v14, v1, Lcom/perm/kate/LongPoll;->group_id:J

    iget-object v2, v0, Lcom/perm/kate/api/Message;->body:Ljava/lang/String;

    move-object/from16 v23, v2

    move-wide/from16 v17, v4

    move-wide/from16 v19, v12

    move-wide/from16 v21, v14

    invoke-virtual/range {v16 .. v23}, Lcom/perm/kate/db/DataHelper;->updateMessageText(JJJLjava/lang/String;)V""",
"""    sget-object v16, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    # f68_chat_scope: правим тред сообщения (chat_id из события или -uid)
    # iget/iget-wide держат только v0..v15, поэтому грузим в младшие и
    # переносим в диапазон invoke/range через /from16.
    iget-wide v4, v0, Lcom/perm/kate/api/Message;->mid:J

    move-wide/from16 v17, v4

    iget-wide v12, v1, Lcom/perm/kate/LongPoll;->account_id:J

    move-wide/from16 v19, v12

    iget-wide v14, v1, Lcom/perm/kate/LongPoll;->group_id:J

    move-wide/from16 v21, v14

    iget-object v2, v0, Lcom/perm/kate/api/Message;->chat_id:Ljava/lang/Long;

    iget-wide v4, v0, Lcom/perm/kate/api/Message;->uid:J

    invoke-static {v4, v5}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v4

    invoke-static {v2, v4}, Lcom/perm/kate/ThreadIdHelper;->makeThreadId(Ljava/lang/Long;Ljava/lang/Long;)J

    move-result-wide v4

    move-wide/from16 v23, v4

    iget-object v2, v0, Lcom/perm/kate/api/Message;->body:Ljava/lang/String;

    move-object/from16 v25, v2

    invoke-virtual/range {v16 .. v25}, Lcom/perm/kate/db/DataHelper;->updateMessageText(JJJJLjava/lang/String;)V""",
"type 5 updateMessageText")

# type 2 (flags reset): thread неизвестен -> 0
replace_once(LP, """    const/16 v18, 0x1

    move-object/from16 v17, v2

    move-wide/from16 v19, v4

    move-wide/from16 v21, v12

    invoke-virtual/range {v16 .. v22}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJ)V""",
"""    const/16 v18, 0x1

    # f68_chat_scope: peer в событии 2 нет, фильтр по треду не добавляем
    const-wide/16 v23, 0x0

    move-object/from16 v17, v2

    move-wide/from16 v19, v4

    move-wide/from16 v21, v12

    invoke-virtual/range {v16 .. v24}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJJ)V""",
"type 2 setMessageReadState")

# type 3 (flags changed): thread неизвестен -> 0
replace_once(LP, """    const/16 v18, 0x0

    move-object/from16 v17, v4

    move-wide/from16 v19, v12

    move-wide/from16 v21, v14

    invoke-virtual/range {v16 .. v22}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJ)V""",
"""    const/16 v18, 0x0

    # f68_chat_scope: peer в событии 3 нет, фильтр по треду не добавляем
    const-wide/16 v23, 0x0

    move-object/from16 v17, v4

    move-wide/from16 v19, v12

    move-wide/from16 v21, v14

    invoke-virtual/range {v16 .. v24}, Lcom/perm/kate/db/DataHelper;->setMessageReadState(Ljava/util/ArrayList;ZJJJ)V""",
"type 3 setMessageReadState")

print("f68: готово")
EOF
