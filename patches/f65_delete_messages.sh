#!/bin/sh
# патч f65 (2026-12-02): удаление сообщений в web-канале + peer для cmids.
#
# Найдено при проверке f64 (11-diagnostics-message-ids.md, раздел 6):
# Api.deleteMessage собирал запрос только с `message_ids`. С web-токеном id
# сообщения живёт в пространстве диалога (id == conversation_message_id),
# поэтому VK отвечал
#   One of the parameters specified was missing or invalid:
#   message_ids or cmids is undefined
# и локальная строка оставалась на месте — удаление не работало вообще.
#
# Что делает патч:
#   1. Api.deleteMessage: сигнатура `deleteMessage(Collection, Integer, Z, J)` —
#      ids уходят как `cmids`, в параметры добавляется `peer_id`.
#   2. Session.deleteMessage: принимает peer_id и передаёт его в команду.
#   3. MessageThreadFragment$29 и DialogAttachmentsFragment$13 (единственные
#      вызовы удаления) считают peer так же, как штатный `getPeerId()`:
#      `message_uid`, а для беседы — `2000000000 + chat_id`.
#
# peer_id передаётся не новым аргументом конструктора `Session$18`, а через
# `setPeerId(J)` сразу после создания: у конструктора уже 6 параметров, и
# седьмой упирается в лимит регистров метода `Session.deleteMessage`.
# Старый вид `Api.deleteMessage(Collection, Integer, Z)` нигде не вызывался,
# поэтому он заменён, а не продублирован.
#
# Что НЕ меняется: формат БД, схема, подпись, тексты, диалоги удаления.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
def patch(path, pairs, marker):
    s = open(path).read()
    if marker in s or (marker == "f65_cmids" and "f66_id_space" in s):
        print("f65: %s уже пропатчен" % path)
        return
    for old, new, cnt in pairs:
        got = s.count(old)
        assert got == cnt, "%s: ожидалось %d вхождений, найдено %d\n%s" % (path, cnt, got, old[:200])
        s = s.replace(old, new, cnt)
    open(path, "w").write(s)
    print("f65: %s пропатчен" % path)

# ------------------------------------------------------------------- Api
patch("decode/smali/com/perm/kate/api/Api.smali", [
    (
""".method public deleteMessage(Ljava/util/Collection;Ljava/lang/Integer;Z)Ljava/lang/String;
    .locals 2
""",
""".method public deleteMessage(Ljava/util/Collection;Ljava/lang/Integer;ZJ)Ljava/lang/String;
    # f65_cmids: ids в пространстве диалога -> cmids + peer_id
    .locals 3
""",
        1,
    ),
    (
"""    .line 1204
    const-string v1, "message_ids"

    invoke-virtual {p0, p1}, Lcom/perm/kate/api/Api;->arrayToString(Ljava/util/Collection;)Ljava/lang/String;

    move-result-object p1

    invoke-virtual {v0, v1, p1}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/String;)V
""",
"""    .line 1204
    const-string v1, "cmids"

    invoke-virtual {p0, p1}, Lcom/perm/kate/api/Api;->arrayToString(Ljava/util/Collection;)Ljava/lang/String;

    move-result-object v2

    invoke-virtual {v0, v1, v2}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/String;)V

    const-string v1, "peer_id"

    invoke-static {p4, p5}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v2

    invoke-virtual {v0, v1, v2}, Lcom/perm/kate/api/Params;->put(Ljava/lang/String;Ljava/lang/Long;)V
""",
        1,
    ),
], "f65_cmids")

# --------------------------------------------------------------- Session
patch("decode/smali/com/perm/kate/session/Session.smali", [
    (
""".method public deleteMessage(Ljava/util/ArrayList;Ljava/lang/Integer;ZLcom/perm/kate/session/Callback;Landroid/app/Activity;)V
    .locals 7

    .line 440
    new-instance v0, Lcom/perm/kate/session/Session$18;

    move-object v1, p0

    move-object v4, p1

    move-object v5, p2

    move v6, p3

    move-object v2, p4

    move-object v3, p5

    invoke-direct/range {v0 .. v6}, Lcom/perm/kate/session/Session$18;-><init>(Lcom/perm/kate/session/Session;Lcom/perm/kate/session/Callback;Landroid/app/Activity;Ljava/util/ArrayList;Ljava/lang/Integer;Z)V
""",
""".method public deleteMessage(Ljava/util/ArrayList;Ljava/lang/Integer;ZJLcom/perm/kate/session/Callback;Landroid/app/Activity;)V
    .locals 7

    .line 440
    new-instance v0, Lcom/perm/kate/session/Session$18;

    move-object v1, p0

    move-object v4, p1

    move-object v5, p2

    move v6, p3

    move-object v2, p6

    move-object v3, p7

    invoke-direct/range {v0 .. v6}, Lcom/perm/kate/session/Session$18;-><init>(Lcom/perm/kate/session/Session;Lcom/perm/kate/session/Callback;Landroid/app/Activity;Ljava/util/ArrayList;Ljava/lang/Integer;Z)V

    # f65_cmids: peer_id для cmids
    invoke-virtual {v0, p4, p5}, Lcom/perm/kate/session/Session$18;->setPeerId(J)V
""",
        1,
    ),
], "f65_cmids")

# ------------------------------------------------------------- Session$18
patch("decode/smali/com/perm/kate/session/Session$18.smali", [
    (
""".field public final synthetic val$report_spam:Z
""",
"""# f65_cmids: peer_id нужен для cmids
.field public synthetic val$peer_id:J

.field public final synthetic val$report_spam:Z
""",
        1,
    ),
    (
""".method public constructor <init>(Lcom/perm/kate/session/Session;Lcom/perm/kate/session/Callback;Landroid/app/Activity;Ljava/util/ArrayList;Ljava/lang/Integer;Z)V
    .locals 0

    .line 440
    iput-object p4, p0, Lcom/perm/kate/session/Session$18;->val$message_ids:Ljava/util/ArrayList;

    iput-object p5, p0, Lcom/perm/kate/session/Session$18;->val$delete_for_all:Ljava/lang/Integer;

    iput-boolean p6, p0, Lcom/perm/kate/session/Session$18;->val$report_spam:Z

    iput-object p1, p0, Lcom/perm/kate/session/Session$18;->this$0:Lcom/perm/kate/session/Session;

    invoke-direct {p0, p2, p3}, Lcom/perm/kate/session/Command;-><init>(Lcom/perm/kate/session/Callback;Landroid/app/Activity;)V
""",
""".method public setPeerId(J)V
    # f65_cmids: peer_id приходит из Session.deleteMessage
    .locals 0

    iput-wide p1, p0, Lcom/perm/kate/session/Session$18;->val$peer_id:J

    return-void
.end method

.method public constructor <init>(Lcom/perm/kate/session/Session;Lcom/perm/kate/session/Callback;Landroid/app/Activity;Ljava/util/ArrayList;Ljava/lang/Integer;Z)V
    .locals 0

    .line 440
    iput-object p4, p0, Lcom/perm/kate/session/Session$18;->val$message_ids:Ljava/util/ArrayList;

    iput-object p5, p0, Lcom/perm/kate/session/Session$18;->val$delete_for_all:Ljava/lang/Integer;

    iput-boolean p6, p0, Lcom/perm/kate/session/Session$18;->val$report_spam:Z

    iput-object p1, p0, Lcom/perm/kate/session/Session$18;->this$0:Lcom/perm/kate/session/Session;

    invoke-direct {p0, p2, p3}, Lcom/perm/kate/session/Command;-><init>(Lcom/perm/kate/session/Callback;Landroid/app/Activity;)V
""",
        1,
    ),
    (
""".method public run()V
    .locals 4
""",
""".method public run()V
    .locals 6
""",
        1,
    ),
    (
"""    iget-boolean v3, p0, Lcom/perm/kate/session/Session$18;->val$report_spam:Z

    invoke-virtual {v0, v1, v2, v3}, Lcom/perm/kate/api/Api;->deleteMessage(Ljava/util/Collection;Ljava/lang/Integer;Z)Ljava/lang/String;
""",
"""    iget-boolean v3, p0, Lcom/perm/kate/session/Session$18;->val$report_spam:Z

    iget-wide v4, p0, Lcom/perm/kate/session/Session$18;->val$peer_id:J

    invoke-virtual/range {v0 .. v5}, Lcom/perm/kate/api/Api;->deleteMessage(Ljava/util/Collection;Ljava/lang/Integer;ZJ)Ljava/lang/String;
""",
        1,
    ),
], "f65_cmids")

# --------------------------------------------- MessageThreadFragment$29.run
patch("decode/smali/com/perm/kate/MessageThreadFragment$29.smali", [
    (
""".method public run()V
    .locals 6

    .line 2144
    new-instance v4, Lcom/perm/kate/MessageThreadFragment$29$1;

    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {v0}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v0

    invoke-direct {v4, p0, v0}, Lcom/perm/kate/MessageThreadFragment$29$1;-><init>(Lcom/perm/kate/MessageThreadFragment$29;Landroid/app/Activity;)V

    .line 2149
    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    iget-wide v0, v0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    invoke-static {v0, v1}, Lcom/perm/kate/KApplication;->getSession(J)Lcom/perm/kate/session/Session;

    move-result-object v0

    iget-object v1, p0, Lcom/perm/kate/MessageThreadFragment$29;->val$message_ids:Ljava/util/ArrayList;

    iget-boolean v2, p0, Lcom/perm/kate/MessageThreadFragment$29;->val$delete_for_all:Z

    invoke-static {v2}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object v2

    iget-boolean v3, p0, Lcom/perm/kate/MessageThreadFragment$29;->val$report_spam:Z

    iget-object v5, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {v5}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v5

    invoke-virtual/range {v0 .. v5}, Lcom/perm/kate/session/Session;->deleteMessage(Ljava/util/ArrayList;Ljava/lang/Integer;ZLcom/perm/kate/session/Callback;Landroid/app/Activity;)V
""",
""".method public run()V
    .locals 8

    # f65_cmids: peer_id как в штатном getPeerId()
    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    iget-wide v4, v0, Lcom/perm/kate/MessageThreadFragment;->message_uid:J

    const-wide/16 v1, 0x0

    cmp-long v2, v4, v1

    if-nez v2, :f65_peer_done

    const-wide/32 v4, 0x77359400

    iget-wide v1, v0, Lcom/perm/kate/MessageThreadFragment;->chat_id:J

    add-long/2addr v4, v1

    :f65_peer_done

    .line 2144
    new-instance v6, Lcom/perm/kate/MessageThreadFragment$29$1;

    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {v0}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v0

    invoke-direct {v6, p0, v0}, Lcom/perm/kate/MessageThreadFragment$29$1;-><init>(Lcom/perm/kate/MessageThreadFragment$29;Landroid/app/Activity;)V

    .line 2149
    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    iget-wide v0, v0, Lcom/perm/kate/MessageThreadFragment;->group_id:J

    invoke-static {v0, v1}, Lcom/perm/kate/KApplication;->getSession(J)Lcom/perm/kate/session/Session;

    move-result-object v0

    iget-object v1, p0, Lcom/perm/kate/MessageThreadFragment$29;->val$message_ids:Ljava/util/ArrayList;

    iget-boolean v2, p0, Lcom/perm/kate/MessageThreadFragment$29;->val$delete_for_all:Z

    invoke-static {v2}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object v2

    iget-boolean v3, p0, Lcom/perm/kate/MessageThreadFragment$29;->val$report_spam:Z

    iget-object v7, p0, Lcom/perm/kate/MessageThreadFragment$29;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {v7}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v7

    invoke-virtual/range {v0 .. v7}, Lcom/perm/kate/session/Session;->deleteMessage(Ljava/util/ArrayList;Ljava/lang/Integer;ZJLcom/perm/kate/session/Callback;Landroid/app/Activity;)V
""",
        1,
    ),
], "f65_cmids")

# -------------------------------------- DialogAttachmentsFragment$13.run
patch("decode/smali/com/perm/kate/DialogAttachmentsFragment$13.smali", [
    (
""".method public run()V
    .locals 6

    .line 692
    new-instance v1, Ljava/util/ArrayList;

    const/4 v0, 0x1

    invoke-direct {v1, v0}, Ljava/util/ArrayList;-><init>(I)V

    .line 693
    iget-wide v2, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->val$long_mid:J

    invoke-static {v2, v3}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v0

    invoke-virtual {v1, v0}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    .line 695
    sget-object v0, Lcom/perm/kate/KApplication;->session:Lcom/perm/kate/session/Session;

    iget-object v2, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->this$0:Lcom/perm/kate/DialogAttachmentsFragment;

    invoke-virtual {v2}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v5

    const/4 v2, 0x0

    const/4 v3, 0x0

    const/4 v4, 0x0

    invoke-virtual/range {v0 .. v5}, Lcom/perm/kate/session/Session;->deleteMessage(Ljava/util/ArrayList;Ljava/lang/Integer;ZLcom/perm/kate/session/Callback;Landroid/app/Activity;)V
""",
""".method public run()V
    .locals 8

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

    .line 692
    new-instance v1, Ljava/util/ArrayList;

    const/4 v0, 0x1

    invoke-direct {v1, v0}, Ljava/util/ArrayList;-><init>(I)V

    .line 693
    iget-wide v2, p0, Lcom/perm/kate/DialogAttachmentsFragment$13;->val$long_mid:J

    invoke-static {v2, v3}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v0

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
""",
        1,
    ),
], "f65_cmids")
EOF
echo "f65 применён"
