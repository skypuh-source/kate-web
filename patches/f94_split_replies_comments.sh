#!/bin/sh
# патч f94: «Ответы» — ответы на комментарии, «Комментарии» — новые комментарии
#
# Проблема: в f92 конвертер notifications.getRedesign ставил reply_comment
# всем уведомлениям с comment_id (а comment_id есть и у нового комментария
# к записи), поэтому обе вкладки «Ответов» показывали один и тот же список.
#
# Решение: в конвертере различать тип по thread_id:
#   thread_id > 0 и thread_id != comment_id -> reply_comment (ответ на комментарий)
#   иначе                                  -> comment_post  (комментарий к записи)
# parent для reply_comment — Comment{post=WallMessage,cid=thread_id} (как в f92),
# для comment_post — сам WallMessage (его ожидает displayCommentPost,
# commentPostClick и openNotification). У WallMessage из уведомления нет
# текста поста, поэтому makePost ставит text="" (иначе displayCommentPost
# падает в cropLongText(null)). Общий кэш хранит полный список, а
# NotificationsFragment показывает: «Ответы» — filterReplies (reply_comment*,
# упоминания), «Комментарии» (only_comments) — filterComments (comment_post/
# comment_photo/comment_video).
K="$(dirname "$0")/../"
cd "$K" || exit 1
python3 - <<'EOF'
import os

# --- RedesignNotifications: тип и форма parent по thread_id ---
f = "decode/smali/com/perm/kate/api/RedesignNotifications.smali"
s = open(f).read()
if "f94: thread_id" in s:
    print("f94: уже применён")
    raise SystemExit(0)

start = ".method private static convertOne(Lorg/json/JSONObject;)Lcom/perm/kate/api/Notification;"
i = s.index(start)
j = s.index("\n.end method\n", i) + len("\n.end method\n")

new = """.method private static convertOne(Lorg/json/JSONObject;)Lcom/perm/kate/api/Notification;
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

    # f94: thread_id отличает ответ на комментарий от нового комментария к записи
    const-string v6, "thread_id"

    invoke-virtual {v3, v6}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J

    move-result-wide v14

    invoke-static {v0, v3, v1}, Lcom/perm/kate/api/RedesignNotifications;->makeFeedback(Lorg/json/JSONObject;Lorg/json/JSONObject;Lorg/json/JSONObject;)Lcom/perm/kate/api/Comment;

    move-result-object v10

    # parent по умолчанию — сама запись (comment_post)
    move-object v11, v9

    # ответ, если thread_id > 0 и thread_id != comment_id
    const-wide/16 v18, 0x0

    cmp-long v7, v14, v18

    if-lez v7, :cond_parent_done

    cmp-long v7, v14, v16

    if-eqz v7, :cond_parent_done

    invoke-static {v3, v9}, Lcom/perm/kate/api/RedesignNotifications;->makeParent(Lorg/json/JSONObject;Lcom/perm/kate/api/WallMessage;)Lcom/perm/kate/api/Comment;

    move-result-object v11

    :cond_parent_done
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

    cmp-long v7, v14, v18

    if-lez v7, :cond_type_set

    cmp-long v7, v14, v16

    if-eqz v7, :cond_type_set

    const-string v6, "reply_comment"

    :cond_type_set
    iput-object v6, v8, Lcom/perm/kate/api/Notification;->type:Ljava/lang/String;

    iput-object v10, v8, Lcom/perm/kate/api/Notification;->feedback:Ljava/lang/Object;

    iput-object v11, v8, Lcom/perm/kate/api/Notification;->parent:Ljava/lang/Object;

    return-object v8
.end method
"""
s = s[:i] + new + s[j:]

# makePost: у записи из уведомления нет текста поста; пустая строка
# не даёт NPE в displayCommentPost (cropLongText(null)), а displayOriginalText
# просто скрывает поле исходного текста.
old_post = """    iput-wide v4, v1, Lcom/perm/kate/api/WallMessage;->to_id:J

    return-object v1
.end method

.method private static makeParent"""

new_post = """    iput-wide v4, v1, Lcom/perm/kate/api/WallMessage;->to_id:J

    const-string v6, ""

    iput-object v6, v1, Lcom/perm/kate/api/WallMessage;->text:Ljava/lang/String;

    return-object v1
.end method

.method private static makeParent"""

assert old_post in s, "makePost не найден"
s = s.replace(old_post, new_post, 1)
open(f, "w").write(s)

# --- NotificationsFragment: раздельные фильтры для «Ответов» и «Комментариев» ---
nf = "decode/smali/com/perm/kate/NotificationsFragment.smali"
s = open(nf).read()
if "filterReplies" in s:
    print("f94: NotificationsFragment уже применён")
    raise SystemExit(0)

start = ".method private static isCommentType(Ljava/lang/String;)Z"
i = s.index(start)
j = s.index("\n.end method\n", i) + len("\n.end method\n")

helpers = """.method public static filterReplies(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;
    .locals 4

    if-eqz p0, :cond_end

    iget-object v0, p0, Lcom/perm/kate/api/Notifications;->notifications:Ljava/util/ArrayList;

    if-nez v0, :cond_ok

    goto :cond_end

    :cond_ok
    new-instance v1, Ljava/util/ArrayList;

    invoke-direct {v1}, Ljava/util/ArrayList;-><init>()V

    invoke-virtual {v0}, Ljava/util/ArrayList;->iterator()Ljava/util/Iterator;

    move-result-object v0

    :goto_loop
    invoke-interface {v0}, Ljava/util/Iterator;->hasNext()Z

    move-result v2

    if-eqz v2, :cond_done

    invoke-interface {v0}, Ljava/util/Iterator;->next()Ljava/lang/Object;

    move-result-object v2

    check-cast v2, Lcom/perm/kate/api/Notification;

    iget-object v3, v2, Lcom/perm/kate/api/Notification;->type:Ljava/lang/String;

    invoke-static {v3}, Lcom/perm/kate/NotificationsFragment;->isReplyType(Ljava/lang/String;)Z

    move-result v3

    if-eqz v3, :goto_loop

    invoke-virtual {v1, v2}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    goto :goto_loop

    :cond_done
    iput-object v1, p0, Lcom/perm/kate/api/Notifications;->notifications:Ljava/util/ArrayList;

    :cond_end
    return-object p0
.end method

.method private static isReplyType(Ljava/lang/String;)Z
    .locals 2

    if-nez p0, :cond_0

    const/4 v0, 0x0

    return v0

    :cond_0
    const-string v0, "reply_comment"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_1

    const/4 v0, 0x1

    return v0

    :cond_1
    const-string v0, "reply_comment_photo"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_2

    const/4 v0, 0x1

    return v0

    :cond_2
    const-string v0, "reply_comment_video"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_3

    const/4 v0, 0x1

    return v0

    :cond_3
    const-string v0, "reply_comment_market"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_4

    const/4 v0, 0x1

    return v0

    :cond_4
    const-string v0, "reply_topic"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_5

    const/4 v0, 0x1

    return v0

    :cond_5
    const-string v0, "mention_comments"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_6

    const/4 v0, 0x1

    return v0

    :cond_6
    const-string v0, "mention_comment_photo"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_7

    const/4 v0, 0x1

    return v0

    :cond_7
    const-string v0, "mention_comment_video"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_8

    const/4 v0, 0x1

    return v0

    :cond_8
    const/4 v0, 0x0

    return v0
.end method

.method private static isCommentType(Ljava/lang/String;)Z
    .locals 2

    if-nez p0, :cond_0

    const/4 v0, 0x0

    return v0

    :cond_0
    const-string v0, "comment_post"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_1

    const/4 v0, 0x1

    return v0

    :cond_1
    const-string v0, "comment_photo"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_2

    const/4 v0, 0x1

    return v0

    :cond_2
    const-string v0, "comment_video"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_3

    const/4 v0, 0x1

    return v0

    :cond_3
    const/4 v0, 0x0

    return v0
.end method
"""
s = s[:i] + helpers + s[j:]
open(nf, "w").write(s)

# --- $3.ready: полный кэш, отображение по режиму ---
p3 = "decode/smali/com/perm/kate/NotificationsFragment$3.smali"
s = open(p3).read()
old = """    .line 116
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$3;->this$0:Lcom/perm/kate/NotificationsFragment;

    check-cast p1, Lcom/perm/kate/api/Notifications;

    # f93: вкладка «Комментарии» — только уведомления о комментариях/ответах
    iget-boolean v1, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v1, :cond_f93_filter

    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    :cond_f93_filter
    iput-object p1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
new = """    .line 116
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$3;->this$0:Lcom/perm/kate/NotificationsFragment;

    check-cast p1, Lcom/perm/kate/api/Notifications;

    # f94: кэш хранит полный список (ответы + комментарии)
    invoke-static {p1}, Lcom/perm/kate/RepliesLogic;->saveCache(Lcom/perm/kate/api/Notifications;)V

    # f94: отображаем только свою часть ленты
    iget-boolean v1, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v1, :cond_f94_ready_replies

    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    goto :cond_f94_ready_assign

    :cond_f94_ready_replies
    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterReplies(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    :cond_f94_ready_assign
    iput-object p1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
assert old in s
s = s.replace(old, new, 1)

old_save = """    .line 119
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$3;->this$0:Lcom/perm/kate/NotificationsFragment;

    # f93: общий кэш «Ответов» вкладка «Комментарии» не перезаписывает
    iget-boolean v1, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v1, :cond_f93_save

    iget-object v0, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;

    invoke-static {v0}, Lcom/perm/kate/RepliesLogic;->saveCache(Lcom/perm/kate/api/Notifications;)V

    :cond_f93_save
"""
assert old_save in s
s = s.replace(old_save, "", 1)
open(p3, "w").write(s)

# --- $5.ready: догрузка с фильтром по режиму ---
p5 = "decode/smali/com/perm/kate/NotificationsFragment$5.smali"
s = open(p5).read()
old = """    # f93: фильтр догруженной страницы для вкладки «Комментарии»
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$5;->this$0:Lcom/perm/kate/NotificationsFragment;

    iget-boolean v0, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v0, :cond_f93_more

    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    :cond_f93_more
"""
new = """    # f94: фильтр догруженной страницы по режиму вкладки
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$5;->this$0:Lcom/perm/kate/NotificationsFragment;

    iget-boolean v0, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v0, :cond_f94_more_replies

    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    goto :cond_f94_more_done

    :cond_f94_more_replies
    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterReplies(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    :cond_f94_more_done
"""
assert old in s
s = s.replace(old, new, 1)
open(p5, "w").write(s)

# --- $1.run: чтение кэша с фильтром по режиму ---
p1 = "decode/smali/com/perm/kate/NotificationsFragment$1.smali"
s = open(p1).read()
old = """    # f93: кэш общий — вкладка «Комментарии» показывает только комментарии
    iget-boolean v2, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v2, :cond_f93_cache

    invoke-static {v1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object v1

    :cond_f93_cache
    iput-object v1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
new = """    # f94: кэш общий — показываем часть ленты по режиму вкладки
    iget-boolean v2, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v2, :cond_f94_cache_replies

    invoke-static {v1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object v1

    goto :cond_f94_cache_assign

    :cond_f94_cache_replies
    invoke-static {v1}, Lcom/perm/kate/NotificationsFragment;->filterReplies(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object v1

    :cond_f94_cache_assign
    iput-object v1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
assert old in s
s = s.replace(old, new, 1)
open(p1, "w").write(s)

print("f94: разделение «Ответы»/«Комментарии» по thread_id OK")
EOF
