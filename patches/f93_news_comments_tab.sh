#!/bin/sh
# патч f93: вкладка «Комментарии» в «Ответах» — реальный список вместо заглушки
#
# Проблема: в оригинале Kate 133.11 NewsCommentsFragment пуст — onResume
# показывает диалог «ВК зачем-то отключил всем доступ к этому разделу»
# (disabledHint). Вкладка «Комментарии» в NewsCommentsActivity (вкладки
# «Ответы»/«Комментарии») не показывает ничего.
#
# Решение: NewsCommentsFragment наследует рабочий NotificationsFragment
# (список, адаптер, обновление, догрузка, переходы и контекстное меню уже
# есть) и включает флаг only_comments. Флаг фильтрует уведомления
# notifications.getRedesign (f92) до типов комментариев/ответов
# (comment_post, reply_comment, mention_comments и их фото/видео-варианты).
# Общий кэш «Ответов» (RepliesLogic) вкладка «Комментарии» не перезаписывает,
# а прочитанный кэш фильтрует так же. disabledHint оставлен пустым — его
# вызывает Settings$23 при включении уведомлений об ответах.
#
# Ограничение: отдельного API ленты комментариев (newsfeed.getComments)
# в Kate 133.11 нет и VK его отключил, поэтому вкладка показывает доступные
# в уведомлениях комментарии/ответы к записям.
K="$(dirname "$0")/../"
cd "$K" || exit 1
python3 - <<'EOF'
import os

base = "decode/smali/com/perm/kate"
nf = os.path.join(base, "NotificationsFragment.smali")
s = open(nf).read()
if "filterComments" in s:
    print("f93: уже применён")
    raise SystemExit(0)

old_field = ".field public notifications:Lcom/perm/kate/api/Notifications;\n"
assert old_field in s
s = s.replace(old_field, old_field + "\n.field public only_comments:Z\n", 1)

helpers = """# f93: фильтр уведомлений для вкладки «Комментарии»
.method public static filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;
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

    invoke-static {v3}, Lcom/perm/kate/NotificationsFragment;->isCommentType(Ljava/lang/String;)Z

    move-result v3

    if-eqz v3, :goto_loop

    invoke-virtual {v1, v2}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    goto :goto_loop

    :cond_done
    iput-object v1, p0, Lcom/perm/kate/api/Notifications;->notifications:Ljava/util/ArrayList;

    :cond_end
    return-object p0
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
    const-string v0, "reply_comment"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_4

    const/4 v0, 0x1

    return v0

    :cond_4
    const-string v0, "reply_comment_photo"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_5

    const/4 v0, 0x1

    return v0

    :cond_5
    const-string v0, "reply_comment_video"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_6

    const/4 v0, 0x1

    return v0

    :cond_6
    const-string v0, "reply_comment_market"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_7

    const/4 v0, 0x1

    return v0

    :cond_7
    const-string v0, "reply_topic"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_8

    const/4 v0, 0x1

    return v0

    :cond_8
    const-string v0, "mention_comments"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_9

    const/4 v0, 0x1

    return v0

    :cond_9
    const-string v0, "mention_comment_photo"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_a

    const/4 v0, 0x1

    return v0

    :cond_a
    const-string v0, "mention_comment_video"

    invoke-virtual {p0, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_b

    const/4 v0, 0x1

    return v0

    :cond_b
    const/4 v0, 0x0

    return v0
.end method

"""
anchor = ".method public constructor <init>()V"
assert anchor in s
s = s.replace(anchor, helpers + anchor, 1)
open(nf, "w").write(s)

# $3.ready: фильтруем ответ refresh и не перезаписываем общий кэш
p3 = os.path.join(base, "NotificationsFragment$3.smali")
s = open(p3).read()
old = """    .line 116
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$3;->this$0:Lcom/perm/kate/NotificationsFragment;

    check-cast p1, Lcom/perm/kate/api/Notifications;

    iput-object p1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
new = """    .line 116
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
assert old in s
s = s.replace(old, new, 1)
old_save = """    .line 119
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$3;->this$0:Lcom/perm/kate/NotificationsFragment;

    iget-object v0, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;

    invoke-static {v0}, Lcom/perm/kate/RepliesLogic;->saveCache(Lcom/perm/kate/api/Notifications;)V
"""
new_save = """    .line 119
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$3;->this$0:Lcom/perm/kate/NotificationsFragment;

    # f93: общий кэш «Ответов» вкладка «Комментарии» не перезаписывает
    iget-boolean v1, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v1, :cond_f93_save

    iget-object v0, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;

    invoke-static {v0}, Lcom/perm/kate/RepliesLogic;->saveCache(Lcom/perm/kate/api/Notifications;)V

    :cond_f93_save
"""
assert old_save in s
s = s.replace(old_save, new_save, 1)
open(p3, "w").write(s)

# $5.ready: фильтруем догруженную страницу
p5 = os.path.join(base, "NotificationsFragment$5.smali")
s = open(p5).read()
old = """    .line 157
    check-cast p1, Lcom/perm/kate/api/Notifications;

    .line 158
"""
new = """    .line 157
    check-cast p1, Lcom/perm/kate/api/Notifications;

    # f93: фильтр догруженной страницы для вкладки «Комментарии»
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$5;->this$0:Lcom/perm/kate/NotificationsFragment;

    iget-boolean v0, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v0, :cond_f93_more

    invoke-static {p1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object p1

    :cond_f93_more
    .line 158
"""
assert old in s
s = s.replace(old, new, 1)
open(p5, "w").write(s)

# $1.run: фильтруем кэш при старте вкладки
p1 = os.path.join(base, "NotificationsFragment$1.smali")
s = open(p1).read()
old_head = """.method public run()V
    .locals 2
"""
new_head = """.method public run()V
    .locals 3
"""
assert old_head in s
s = s.replace(old_head, new_head, 1)
old = """    .line 88
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$1;->this$0:Lcom/perm/kate/NotificationsFragment;

    invoke-static {}, Lcom/perm/kate/RepliesLogic;->readCache()Lcom/perm/kate/api/Notifications;

    move-result-object v1

    iput-object v1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
new = """    .line 88
    iget-object v0, p0, Lcom/perm/kate/NotificationsFragment$1;->this$0:Lcom/perm/kate/NotificationsFragment;

    invoke-static {}, Lcom/perm/kate/RepliesLogic;->readCache()Lcom/perm/kate/api/Notifications;

    move-result-object v1

    # f93: кэш общий — вкладка «Комментарии» показывает только комментарии
    iget-boolean v2, v0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    if-eqz v2, :cond_f93_cache

    invoke-static {v1}, Lcom/perm/kate/NotificationsFragment;->filterComments(Lcom/perm/kate/api/Notifications;)Lcom/perm/kate/api/Notifications;

    move-result-object v1

    :cond_f93_cache
    iput-object v1, v0, Lcom/perm/kate/NotificationsFragment;->notifications:Lcom/perm/kate/api/Notifications;
"""
assert old in s
s = s.replace(old, new, 1)
open(p1, "w").write(s)

# NewsCommentsFragment: наследник NotificationsFragment с фильтром комментариев
ncf = os.path.join(base, "NewsCommentsFragment.smali")
open(ncf, "w").write(""".class public Lcom/perm/kate/NewsCommentsFragment;
.super Lcom/perm/kate/NotificationsFragment;
.source "NewsCommentsFragment.java"


# direct methods
.method public constructor <init>()V
    .locals 1

    .line 10
    invoke-direct {p0}, Lcom/perm/kate/NotificationsFragment;-><init>()V

    const/4 v0, 0x1

    # f93: показывать только уведомления о комментариях и ответах
    iput-boolean v0, p0, Lcom/perm/kate/NotificationsFragment;->only_comments:Z

    return-void
.end method

.method public static disabledHint(Landroid/app/Activity;)V
    .locals 0

    .line 442
    return-void
.end method
""")

print("f93 NewsCommentsFragment: список комментариев вместо заглушки OK")
EOF
