#!/bin/sh
# патч f68b (2026-12-05): audio-лента при догрузке «Все» (часть T01).
#
# f60 подмешивает audio-элементы только при refresh: у audio-ленты свой
# курсор `start_from`, и подставлять в него курсор постов нельзя. Поэтому при
# loadMore в «Все» треки из следующей страницы не появлялись.
#
# Что делаем:
#   1. NewsFragment.audio_from — курсор следующей страницы audio-ленты.
#      При refresh он сбрасывается и выставляется из `new_from` ответа
#      audio-запроса (f60); если audio-запрос не удался, остаётся null.
#   2. NewsFragment$5.ready (loadMore) перед записью страницы в БД:
#      если вкладка «Все» и курсор есть, синхронно запрашиваем следующую
#      страницу audio (`filters=audio,ads_post`,
#      `source_ids=friends,following`, `start_from=audio_from`), подмешиваем
#      items в страницу и обновляем курсор.
#   3. NewsAudioMerge — слияние по дате (новые сверху) и дедуп по
#      (Audio.owner_id, Audio.aid): один и тот же трек не попадёт в ленту
#      дважды, даже если VK повторит элемент на границе страниц.
#   4. profiles/groups из audio-ответа добавляются в страницу, чтобы имена
#      владельцев треков были доступны.
#
# Ошибка audio-запроса не ломает ленту: helper возвращает старый курсор,
# items не меняются, страница постов пишется как обычно.
#
# Зависимость: применяется после f60 (якоря — код f60 в NewsFragment$2).
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
import os
import sys

NF = "decode/smali/com/perm/kate/NewsFragment.smali"
N2 = "decode/smali/com/perm/kate/NewsFragment$2.smali"
N5 = "decode/smali/com/perm/kate/NewsFragment$5.smali"
MERGE = "decode/smali/com/perm/kate/NewsAudioMerge.smali"

MARK = "f68b_audio"


def read(path):
    return open(path, encoding="utf-8").read()


def write(path, s):
    open(path, "w", encoding="utf-8").write(s)


def insert_once(path, anchor, inject, what):
    s = read(path)
    if inject in s:
        print("f68b: %s: уже пропатчен" % what)
        return
    n = s.count(anchor)
    if n != 1:
        print("f68b: %s: якорь найден %d раз(а)\n%s" % (what, n, anchor[:240]))
        sys.exit(1)
    write(path, s.replace(anchor, anchor + inject, 1))
    print("f68b: %s" % what)


# 1. Поле-курсор.
insert_once(NF,
""".field public account_id:J
""",
"""
.field public audio_from:Ljava/lang/String;
""",
"NewsFragment: поле audio_from")

# 2a. При refresh сбрасываем курсор: если audio-запрос не удался, loadMore
#     не должен тянуть старую страницу.
insert_once(N2,
"""    # f60_news_audio_merge: подмешиваем ленту треков в «Все»
    :try_start_f60
""",
"""    # f68b_audio_cursor: до успешного audio-запроса курсора нет
    iget-object v1, p0, Lcom/perm/kate/NewsFragment$2;->this$0:Lcom/perm/kate/NewsFragment;

    const/4 v2, 0x0

    iput-object v2, v1, Lcom/perm/kate/NewsFragment;->audio_from:Ljava/lang/String;

""",
"NewsFragment$2: сброс audio_from")

# 2b. Успешный audio-ответ refresh: запоминаем new_from.
insert_once(N2,
"""    :cond_f60_items
""",
"""    # f68b_audio_cursor: курсор следующей страницы audio-ленты
    iget-object v2, p0, Lcom/perm/kate/NewsFragment$2;->this$0:Lcom/perm/kate/NewsFragment;

    iget-object v3, v1, Lcom/perm/kate/api/Newsfeed;->new_from:Ljava/lang/String;

    iput-object v3, v2, Lcom/perm/kate/NewsFragment;->audio_from:Ljava/lang/String;

""",
"NewsFragment$2: audio_from = new_from")

# 3. Helper: слияние страницы audio с дедупом по (owner_id, aid).
if os.path.exists(MERGE) and MARK in read(MERGE):
    print("f68b: NewsAudioMerge уже создан")
else:
    write(MERGE, """.class public final Lcom/perm/kate/NewsAudioMerge;
.super Ljava/lang/Object;
.source "NewsAudioMerge.java"

# f68b_audio: слияние страницы audio-ленты в «Все».


.method public constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method


# Первое вложение audio у элемента (или null).
.method private static findAudio(Lcom/perm/kate/api/NewsItem;)Lcom/perm/kate/api/Audio;
    .locals 4

    if-eqz p0, :f68b_fa_null

    iget-object v0, p0, Lcom/perm/kate/api/NewsItem;->attachments:Ljava/util/ArrayList;

    if-eqz v0, :f68b_fa_null

    invoke-virtual {v0}, Ljava/util/ArrayList;->size()I

    move-result v1

    const/4 v2, 0x0

    :f68b_fa_loop
    if-ge v2, v1, :f68b_fa_null

    invoke-virtual {v0, v2}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v3

    check-cast v3, Lcom/perm/kate/api/Attachment;

    iget-object v3, v3, Lcom/perm/kate/api/Attachment;->audio:Lcom/perm/kate/api/Audio;

    if-eqz v3, :f68b_fa_next

    return-object v3

    :f68b_fa_next
    add-int/lit8 v2, v2, 0x1

    goto :f68b_fa_loop

    :f68b_fa_null
    const/4 v0, 0x0

    return-object v0
.end method


# Есть ли уже такой трек в списке.
.method private static contains(Ljava/util/ArrayList;Lcom/perm/kate/api/NewsItem;)Z
    .locals 11

    invoke-static {p1}, Lcom/perm/kate/NewsAudioMerge;->findAudio(Lcom/perm/kate/api/NewsItem;)Lcom/perm/kate/api/Audio;

    move-result-object v0

    if-nez v0, :f68b_c_no

    iget-wide v1, v0, Lcom/perm/kate/api/Audio;->aid:J

    iget-wide v3, v0, Lcom/perm/kate/api/Audio;->owner_id:J

    invoke-virtual {p0}, Ljava/util/ArrayList;->size()I

    move-result v5

    const/4 v6, 0x0

    :f68b_c_loop
    if-ge v6, v5, :f68b_c_no

    invoke-virtual {p0, v6}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v7

    check-cast v7, Lcom/perm/kate/api/NewsItem;

    invoke-static {v7}, Lcom/perm/kate/NewsAudioMerge;->findAudio(Lcom/perm/kate/api/NewsItem;)Lcom/perm/kate/api/Audio;

    move-result-object v7

    if-eqz v7, :f68b_c_next

    iget-wide v8, v7, Lcom/perm/kate/api/Audio;->aid:J

    cmp-long v10, v8, v1

    if-nez v10, :f68b_c_next

    iget-wide v8, v7, Lcom/perm/kate/api/Audio;->owner_id:J

    cmp-long v10, v8, v3

    # f68b: совпали и aid, и owner_id — трек уже есть
    if-eqz v10, :f68b_c_yes

    goto :f68b_c_next

    :f68b_c_next
    add-int/lit8 v6, v6, 0x1

    goto :f68b_c_loop

    :f68b_c_no
    const/4 v0, 0x0

    return v0

    :f68b_c_yes
    const/4 v0, 0x1

    return v0
.end method


# Вставить items из p1 в p0 по date desc, пропуская уже имеющиеся треки.
.method public static merge(Ljava/util/ArrayList;Ljava/util/ArrayList;)V
    .locals 10

    if-eqz p0, :f68b_m_ret

    if-eqz p1, :f68b_m_ret

    invoke-virtual {p1}, Ljava/util/ArrayList;->size()I

    move-result v0

    const/4 v1, 0x0

    :f68b_m_outer
    if-ge v1, v0, :f68b_m_ret

    invoke-virtual {p1, v1}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v2

    check-cast v2, Lcom/perm/kate/api/NewsItem;

    invoke-static {p0, v2}, Lcom/perm/kate/NewsAudioMerge;->contains(Ljava/util/ArrayList;Lcom/perm/kate/api/NewsItem;)Z

    move-result v3

    if-eqz v3, :f68b_m_next

    iget-wide v3, v2, Lcom/perm/kate/api/NewsItem;->date:J

    invoke-virtual {p0}, Ljava/util/ArrayList;->size()I

    move-result v5

    const/4 v6, 0x0

    :f68b_m_inner
    if-ge v6, v5, :f68b_m_insert

    invoke-virtual {p0, v6}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v7

    check-cast v7, Lcom/perm/kate/api/NewsItem;

    iget-wide v8, v7, Lcom/perm/kate/api/NewsItem;->date:J

    cmp-long v7, v8, v3

    # f68b_audio: лента по убыванию даты — вставляем перед первым более
    # старым элементом (existing.date < new.date), новые/равные пропускаем
    if-ltz v7, :f68b_m_insert

    add-int/lit8 v6, v6, 0x1

    goto :f68b_m_inner

    :f68b_m_insert
    invoke-virtual {p0, v6, v2}, Ljava/util/ArrayList;->add(ILjava/lang/Object;)Z

    :f68b_m_next
    add-int/lit8 v1, v1, 0x1

    goto :f68b_m_outer

    :f68b_m_ret
    return-void
.end method


# Загрузить следующую страницу audio и влить её в p0.
# Возвращает новый курсор; при ошибке — старый (повторим при следующем loadMore).
.method public static loadMore(Lcom/perm/kate/api/Newsfeed;Ljava/lang/String;I)Ljava/lang/String;
    .locals 13

    :try_start_f68b
    if-eqz p0, :f68b_lm_old

    invoke-static {p1}, Landroid/text/TextUtils;->isEmpty(Ljava/lang/CharSequence;)Z

    move-result v0

    if-nez v0, :f68b_lm_old

    sget-object v0, Lcom/perm/kate/KApplication;->session:Lcom/perm/kate/session/Session;

    if-nez v0, :f68b_lm_old

    iget-object v1, v0, Lcom/perm/kate/session/Session;->api:Lcom/perm/kate/api/Api;

    if-nez v1, :f68b_lm_old

    sget-object v12, Lcom/perm/kate/session/Session;->device_info:Ljava/lang/String;

    if-nez v12, :f68b_lm_call

    invoke-static {}, Lcom/perm/kate/Helper;->getDeviceInfo()Ljava/lang/String;

    move-result-object v12

    sput-object v12, Lcom/perm/kate/session/Session;->device_info:Ljava/lang/String;

    :f68b_lm_call
    const/4 v2, 0x0

    int-to-long v3, p2

    const/4 v5, 0x0

    move-object v6, p1

    const-string v7, "friends,following"

    const-string v8, "audio,ads_post"

    const/4 v9, 0x0

    const/4 v10, 0x0

    const/4 v11, 0x0

    invoke-virtual/range {v1 .. v12}, Lcom/perm/kate/api/Api;->getNews(Ljava/lang/Long;JLjava/lang/Long;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/Integer;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Lcom/perm/kate/api/Newsfeed;

    move-result-object v0

    if-nez v0, :f68b_lm_old

    iget-object v1, p0, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    iget-object v2, v0, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    invoke-static {v1, v2}, Lcom/perm/kate/NewsAudioMerge;->merge(Ljava/util/ArrayList;Ljava/util/ArrayList;)V

    iget-object v1, v0, Lcom/perm/kate/api/Newsfeed;->profiles:Ljava/util/ArrayList;

    if-eqz v1, :f68b_lm_groups

    iget-object v2, p0, Lcom/perm/kate/api/Newsfeed;->profiles:Ljava/util/ArrayList;

    if-eqz v2, :f68b_lm_groups

    invoke-virtual {v2, v1}, Ljava/util/ArrayList;->addAll(Ljava/util/Collection;)Z

    :f68b_lm_groups
    iget-object v1, v0, Lcom/perm/kate/api/Newsfeed;->groups:Ljava/util/ArrayList;

    if-eqz v1, :f68b_lm_new_from

    iget-object v2, p0, Lcom/perm/kate/api/Newsfeed;->groups:Ljava/util/ArrayList;

    if-eqz v2, :f68b_lm_new_from

    invoke-virtual {v2, v1}, Ljava/util/ArrayList;->addAll(Ljava/util/Collection;)Z

    :f68b_lm_new_from
    iget-object v0, v0, Lcom/perm/kate/api/Newsfeed;->new_from:Ljava/lang/String;

    return-object v0
    :try_end_f68b
    .catch Ljava/lang/Throwable; {:try_start_f68b .. :try_end_f68b} :f68b_lm_catch

    :f68b_lm_old
    return-object p1

    :f68b_lm_catch
    return-object p1
.end method
""")
    print("f68b: NewsAudioMerge создан")

# 4. loadMore: расширяем кадр и вставляем запрос audio до записи страницы.
s = read(N5)
if MARK in s:
    print("f68b: NewsFragment$5: уже пропатчен")
else:
    old = """.method public ready(Ljava/lang/Object;)V
    .locals 6
"""
    new = """.method public ready(Ljava/lang/Object;)V
    .locals 9
"""
    if s.count(old) != 1:
        print("f68b: NewsFragment$5: заголовок ready не найден/не уникален")
        sys.exit(1)
    s = s.replace(old, new, 1)

    anchor = """    iput-object v0, p1, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    .line 503
    invoke-static {}, Ljava/lang/System;->nanoTime()J
"""
    inject = """    iput-object v0, p1, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    # f68b_audio: догружаем следующую страницу audio-ленты в «Все»
    iget-object v6, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    invoke-virtual {v6}, Lcom/perm/kate/NewsFragment;->getSelectedFilterId()I

    move-result v6

    if-nez v6, :f68b_load_skip

    iget-object v6, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    iget-object v6, v6, Lcom/perm/kate/NewsFragment;->audio_from:Ljava/lang/String;

    invoke-static {v6}, Landroid/text/TextUtils;->isEmpty(Ljava/lang/CharSequence;)Z

    move-result v7

    if-nez v7, :f68b_load_skip

    sget v8, Lcom/perm/kate/NewsFragment;->count:I

    invoke-static {p1, v6, v8}, Lcom/perm/kate/NewsAudioMerge;->loadMore(Lcom/perm/kate/api/Newsfeed;Ljava/lang/String;I)Ljava/lang/String;

    move-result-object v6

    iget-object v7, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    iput-object v6, v7, Lcom/perm/kate/NewsFragment;->audio_from:Ljava/lang/String;

    :f68b_load_skip
    .line 503
    invoke-static {}, Ljava/lang/System;->nanoTime()J
"""
    if s.count(anchor) != 1:
        print("f68b: NewsFragment$5: якорь createNews не найден/не уникален")
        sys.exit(1)
    write(N5, s.replace(anchor, inject, 1))
    print("f68b: NewsFragment$5: audio при loadMore")

print("f68b: готово")
EOF
