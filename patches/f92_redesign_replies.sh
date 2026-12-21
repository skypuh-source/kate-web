#!/bin/sh
# патч f92: «Ответы» — рабочие переходы и ответы по уведомлениям getRedesign
#
# Проблема (аудит 2026-12-16): исходный конвертер f14 складывал в
# Notification.parent пустой Comment без post, а в список попадали любые
# уведомления (дни рождения и т.п.) с типом reply_comment. В результате
# NotificationsFragment.commentsNotification/replyCommentClick падали с
# NullPointerException на parent.post, т.е. пункты «Комментарии» и «Ответить»
# в «Ответах» не работали.
#
# Решение: конвертер разбирает action/attachment.entity вида
#   {"type":"comment","entity":{"type":"post","owner_id":..,"post_id":..},
#    "comment_id":..,"thread_id":..}
# и заполняет:
#   parent   = Comment{post=WallMessage{id=post_id,to_id=owner_id}, cid=thread_id}
#   feedback = Comment{cid=comment_id, from_id=<автор>, message=<текст>}
#   type     = reply_comment (если есть comment_id) / comment_post
# Уведомления без сущности-записи (дни рождения, подарки) отбрасываются.
#
# Ограничение dalvik: invoke 35c и iput 22c работают только с v0..v15,
# поэтому сборка объектов вынесена в отдельные static-хелперы с коротким
# списком регистров (makePost/makeParent/makeFeedback).
K="$(dirname "$0")/../"
cd "$K" || exit 1
F=decode/smali/com/perm/kate/api/RedesignNotifications.smali
python3 - "$F" <<'EOF'
import sys
f = sys.argv[1]
s = open(f).read()
if "convertOne" in s:
    print("f92: уже применён")
    sys.exit(0)

start = ".method public static convert(Lorg/json/JSONObject;)Lcom/perm/kate/api/Notifications;"
i = s.index(start)
j = s.index("\n.end method\n", i) + len("\n.end method\n")

new = """.method public static convert(Lorg/json/JSONObject;)Lcom/perm/kate/api/Notifications;
    .locals 8

    new-instance v0, Lcom/perm/kate/api/Notifications;

    invoke-direct {v0}, Lcom/perm/kate/api/Notifications;-><init>()V

    const-string v1, "users"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object v1

    if-eqz v1, :cond_users

    const/4 v2, 0x1

    invoke-static {v1, v2}, Lcom/perm/kate/api/User;->parseUsers(Lorg/json/JSONArray;Z)Ljava/util/ArrayList;

    move-result-object v1

    iput-object v1, v0, Lcom/perm/kate/api/Notifications;->profiles:Ljava/util/ArrayList;

    :cond_users
    const-string v1, "groups"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object v1

    if-eqz v1, :cond_groups

    invoke-static {v1}, Lcom/perm/kate/api/Group;->parseGroups(Lorg/json/JSONArray;)Ljava/util/ArrayList;

    move-result-object v1

    iput-object v1, v0, Lcom/perm/kate/api/Notifications;->groups:Ljava/util/ArrayList;

    :cond_groups
    const-string v1, "notifications"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object v2

    if-eqz v2, :cond_null

    const/4 v3, 0x0

    :goto_loop
    invoke-virtual {v2}, Lorg/json/JSONArray;->length()I

    move-result v1

    if-ge v3, v1, :cond_done

    invoke-virtual {v2, v3}, Lorg/json/JSONArray;->optJSONObject(I)Lorg/json/JSONObject;

    move-result-object v4

    if-eqz v4, :cond_next

    invoke-static {v4}, Lcom/perm/kate/api/RedesignNotifications;->convertOne(Lorg/json/JSONObject;)Lcom/perm/kate/api/Notification;

    move-result-object v5

    if-eqz v5, :cond_next

    iget-object v1, v0, Lcom/perm/kate/api/Notifications;->notifications:Ljava/util/ArrayList;

    invoke-virtual {v1, v5}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    :cond_next
    add-int/lit8 v3, v3, 0x1

    goto :goto_loop

    :cond_done
    :cond_null
    return-object v0
.end method

.method private static convertOne(Lorg/json/JSONObject;)Lcom/perm/kate/api/Notification;
    .locals 20

    move-object/from16 v0, p0

    const-string v6, "attachment"

    invoke-virtual {v0, v6}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v1

    const-string v6, "action"

    invoke-virtual {v0, v6}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v2

    const/4 v3, 0x0

    if-eqz v1, :cond_ent_fallback

    const-string v6, "entity"

    invoke-virtual {v1, v6}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v3

    :cond_ent_fallback
    if-nez v3, :cond_ent_ready

    if-eqz v2, :cond_ent_ready

    const-string v6, "entity"

    invoke-virtual {v2, v6}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v3

    :cond_ent_ready
    if-nez v3, :cond_ent_ok

    const/4 v6, 0x0

    return-object v6

    :cond_ent_ok
    const-string v6, "entity"

    invoke-virtual {v3, v6}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v4

    if-nez v4, :cond_inner_ok

    const/4 v6, 0x0

    return-object v6

    :cond_inner_ok
    const-string v6, "type"

    invoke-virtual {v4, v6}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v5

    const-string v6, "post"

    invoke-virtual {v5, v6}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v7

    if-nez v7, :cond_post_ok

    const/4 v6, 0x0

    return-object v6

    :cond_post_ok
    invoke-static {v4}, Lcom/perm/kate/api/RedesignNotifications;->makePost(Lorg/json/JSONObject;)Lcom/perm/kate/api/WallMessage;

    move-result-object v9

    if-nez v9, :cond_post_ready

    const/4 v6, 0x0

    return-object v6

    :cond_post_ready
    const-string v6, "comment_id"

    invoke-virtual {v3, v6}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v16

    invoke-static {v0, v3, v1}, Lcom/perm/kate/api/RedesignNotifications;->makeFeedback(Lorg/json/JSONObject;Lorg/json/JSONObject;Lorg/json/JSONObject;)Lcom/perm/kate/api/Comment;

    move-result-object v10

    invoke-static {v3, v9}, Lcom/perm/kate/api/RedesignNotifications;->makeParent(Lorg/json/JSONObject;Lcom/perm/kate/api/WallMessage;)Lcom/perm/kate/api/Comment;

    move-result-object v11

    new-instance v8, Lcom/perm/kate/api/Notification;

    invoke-direct {v8}, Lcom/perm/kate/api/Notification;-><init>()V

    const-string v6, "date"

    invoke-virtual {v0, v6}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v12

    invoke-static/range {v12 .. v13}, Ljava/lang/Long;->valueOf(J)Ljava/lang/Long;

    move-result-object v6

    iput-object v6, v8, Lcom/perm/kate/api/Notification;->date:Ljava/lang/Long;

    const-string v6, "comment_post"

    const-wide/16 v18, 0x0

    cmp-long v7, v16, v18

    if-lez v7, :cond_type_set

    const-string v6, "reply_comment"

    :cond_type_set
    iput-object v6, v8, Lcom/perm/kate/api/Notification;->type:Ljava/lang/String;

    iput-object v10, v8, Lcom/perm/kate/api/Notification;->feedback:Ljava/lang/Object;

    iput-object v11, v8, Lcom/perm/kate/api/Notification;->parent:Ljava/lang/Object;

    return-object v8
.end method

.method private static makePost(Lorg/json/JSONObject;)Lcom/perm/kate/api/WallMessage;
    .locals 8

    move-object/from16 v0, p0

    const-string v1, "post_id"

    invoke-virtual {v0, v1}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v2

    const-string v1, "owner_id"

    invoke-virtual {v0, v1}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v4

    const-wide/16 v6, 0x0

    cmp-long v1, v2, v6

    if-nez v1, :cond_ok

    const/4 v1, 0x0

    return-object v1

    :cond_ok
    new-instance v1, Lcom/perm/kate/api/WallMessage;

    invoke-direct {v1}, Lcom/perm/kate/api/WallMessage;-><init>()V

    iput-wide v2, v1, Lcom/perm/kate/api/WallMessage;->id:J

    iput-wide v4, v1, Lcom/perm/kate/api/WallMessage;->to_id:J

    return-object v1
.end method

.method private static makeParent(Lorg/json/JSONObject;Lcom/perm/kate/api/WallMessage;)Lcom/perm/kate/api/Comment;
    .locals 6

    move-object/from16 v0, p0

    const-string v1, "thread_id"

    invoke-virtual {v0, v1}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v2

    new-instance v1, Lcom/perm/kate/api/Comment;

    invoke-direct {v1}, Lcom/perm/kate/api/Comment;-><init>()V

    iput-wide v2, v1, Lcom/perm/kate/api/Comment;->cid:J

    iput-object p1, v1, Lcom/perm/kate/api/Comment;->post:Lcom/perm/kate/api/WallMessage;

    return-object v1
.end method

.method private static makeFeedback(Lorg/json/JSONObject;Lorg/json/JSONObject;Lorg/json/JSONObject;)Lcom/perm/kate/api/Comment;
    .locals 16

    move-object/from16 v0, p0

    move-object/from16 v1, p1

    move-object/from16 v2, p2

    new-instance v3, Lcom/perm/kate/api/Comment;

    invoke-direct {v3}, Lcom/perm/kate/api/Comment;-><init>()V

    const-string v10, "comment_id"

    invoke-virtual {v1, v10}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v4

    iput-wide v4, v3, Lcom/perm/kate/api/Comment;->cid:J

    const-string v10, "date"

    invoke-virtual {v0, v10}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v6

    iput-wide v6, v3, Lcom/perm/kate/api/Comment;->date:J

    const-string v10, "text"

    invoke-virtual {v0, v10}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v14

    if-eqz v2, :cond_text_done

    const-string v10, "main_text"

    invoke-virtual {v2, v10}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v10

    invoke-virtual {v10}, Ljava/lang/String;->length()I

    move-result v15

    if-eqz v15, :cond_text_take

    goto :cond_text_done

    :cond_text_take
    move-object v14, v10

    :cond_text_done
    iput-object v14, v3, Lcom/perm/kate/api/Comment;->message:Ljava/lang/String;

    const-string v10, "image"

    invoke-virtual {v0, v10}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v11

    if-eqz v11, :cond_no_image

    const-string v10, "owner"

    invoke-virtual {v11, v10}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v12

    if-eqz v12, :cond_no_image

    const-string v10, "id"

    invoke-virtual {v12, v10}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v8

    const-string v10, "type"

    invoke-virtual {v12, v10}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v13

    const-string v10, "group"

    invoke-virtual {v13, v10}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v15

    if-eqz v15, :cond_sign

    neg-long v8, v8

    :cond_sign
    iput-wide v8, v3, Lcom/perm/kate/api/Comment;->from_id:J

    :cond_no_image
    return-object v3
.end method
"""

s = s[:i] + new + s[j:]
open(f, "w").write(s)
print("f92 RedesignNotifications: parent.post/feedback.cid OK")
EOF
