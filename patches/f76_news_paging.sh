#!/bin/sh
# патч f76 (2026-12-07): пагинация ленты без рекурсии (T14, находки B-02, B-03).
#
# Проблема: если сервер вернул пустую страницу ленты, NewsFragment$5 сам
# вызывал loadMore() до 4 раз подряд (count < 80), а from безусловно
# затирался new_from — у пустого ответа он может быть пустым, после чего
# loadMore отменялся и лента «залипала» до полного обновления.
#
# Что делает патч (идемпотентно):
#   * новое поле экземпляра no_more_pages — «конец страниц»;
#   * пустая страница: флаг ставится, размер страницы сбрасывается к 20,
#     рекурсивного loadMore нет; непустая страница снимает флаг;
#   * from обновляется только непустым new_from;
#   * loadMore() при флаге не создаёт запрос;
#   * refreshInThread() и onCreate() (привязка аккаунта) сбрасывают флаг и
#     размер страницы к 20 — после смены аккаунта пагинация снова с 20.
#
# Размер страницы count оставлен статическим: его читают UpdateService,
# NewsFragment$2 и $6, а redisplay_data пишет Settings$22 без экземпляра
# фрагмента. Вместо перевода в поля — детерминированные сбросы.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/"
MARK = "f76_news_paging"

# --- NewsFragment: поле, guard в loadMore, сбросы ----------------------------
p = BASE + "NewsFragment.smali"
s = open(p, encoding="utf-8").read()

if MARK not in s:
    old_field = ".field public from:Ljava/lang/String;\n"
    new_field = ".field public from:Ljava/lang/String;\n\n.field public no_more_pages:Z\n"
    assert s.count(old_field) == 1, "f76: поле from не найдено"
    s = s.replace(old_field, new_field, 1)

    # onCreate: привязка аккаунта — пагинация с 20
    old_create = '''    move-result-wide v0

    iput-wide v0, p0, Lcom/perm/kate/NewsFragment;->account_id:J

    .line 86
'''
    new_create = '''    move-result-wide v0

    iput-wide v0, p0, Lcom/perm/kate/NewsFragment;->account_id:J

    # f76_news_paging: новый аккаунт — страница с 20, конец страниц снят
    const/16 v0, 0x14

    sput v0, Lcom/perm/kate/NewsFragment;->count:I

    const/4 v0, 0x0

    iput-boolean v0, p0, Lcom/perm/kate/NewsFragment;->no_more_pages:Z

    .line 86
'''
    assert s.count(old_create) == 1, "f76: onCreate/account_id не найден"
    s = s.replace(old_create, new_create, 1)

    # refreshInThread: обновление ленты снимает «конец страниц»
    old_refresh = '''    const/4 v0, 0x1

    .line 178
    iput v0, p0, Lcom/perm/kate/NewsFragment;->state:I

    const/16 v0, 0x14

    .line 179
    sput v0, Lcom/perm/kate/NewsFragment;->count:I
'''
    new_refresh = '''    const/4 v0, 0x1

    .line 178
    iput v0, p0, Lcom/perm/kate/NewsFragment;->state:I

    const/16 v0, 0x14

    .line 179
    sput v0, Lcom/perm/kate/NewsFragment;->count:I

    # f76_news_paging: обновление ленты снимает «конец страниц»
    const/4 v0, 0x0

    iput-boolean v0, p0, Lcom/perm/kate/NewsFragment;->no_more_pages:Z
'''
    assert s.count(old_refresh) == 1, "f76: refreshInThread не найден"
    s = s.replace(old_refresh, new_refresh, 1)

    # loadMore: guard по «конец страниц»
    old_load = '''.method private loadMore()V
    .locals 2

    .line 563
'''
    new_load = '''.method private loadMore()V
    .locals 2

    # f76_news_paging: после пустого хвоста сервер не дёргаем
    iget-boolean v0, p0, Lcom/perm/kate/NewsFragment;->no_more_pages:Z

    if-eqz v0, :f76_load_ok

    const/4 v0, 0x3

    iput v0, p0, Lcom/perm/kate/NewsFragment;->state:I

    const/4 v0, 0x0

    invoke-virtual {p0, v0}, Lcom/perm/kate/BaseFragment;->showProgressBar(Z)V

    return-void

    :f76_load_ok
    .line 563
'''
    assert s.count(old_load) == 1, "f76: loadMore не найден"
    s = s.replace(old_load, new_load, 1)

    open(p, "w", encoding="utf-8").write(s)
    print("f76: NewsFragment — поле no_more_pages и guard")

# --- NewsFragment$5: from и обработка пустой страницы ------------------------
p = BASE + "NewsFragment$5.smali"
s = open(p, encoding="utf-8").read()

if MARK not in s:
    old_from = '''    .line 484
    :cond_0
    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    iget-object v2, p1, Lcom/perm/kate/api/Newsfeed;->new_from:Ljava/lang/String;

    iput-object v2, v0, Lcom/perm/kate/NewsFragment;->from:Ljava/lang/String;
'''
    new_from = '''    .line 484
    :cond_0
    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    iget-object v2, p1, Lcom/perm/kate/api/Newsfeed;->new_from:Ljava/lang/String;

    # f76_news_paging: from не затираем пустым значением
    invoke-static {v2}, Landroid/text/TextUtils;->isEmpty(Ljava/lang/CharSequence;)Z

    move-result v3

    # пусто -> оставляем прежний from; непусто -> обновляем
    if-nez v3, :f76_from_ok

    iput-object v2, v0, Lcom/perm/kate/NewsFragment;->from:Ljava/lang/String;

    :f76_from_ok
'''
    assert s.count(old_from) == 1, "f76: обновление from не найдено"
    s = s.replace(old_from, new_from, 1)

    old_page = '''    .line 490
    iget-object v0, p1, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v0

    if-eqz v0, :cond_1

    .line 491
    sget v0, Lcom/perm/kate/NewsFragment;->count:I

    const/16 v2, 0x50

    if-ge v0, v2, :cond_2

    add-int/2addr v0, v1

    .line 493
    sput v0, Lcom/perm/kate/NewsFragment;->count:I

    .line 494
    iget-object p1, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    invoke-static {p1}, Lcom/perm/kate/NewsFragment;->-$$Nest$mloadMore(Lcom/perm/kate/NewsFragment;)V

    return-void

    .line 499
    :cond_1
    sput v1, Lcom/perm/kate/NewsFragment;->count:I

    .line 501
    :cond_2
'''
    new_page = '''    .line 490
    iget-object v0, p1, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v0

    # пусто -> ветка конца ленты; непусто -> обычная страница
    if-eqz v0, :f76_items_present

    # f76_news_paging: пустой хвост — конец ленты, без рекурсии
    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    const/4 v2, 0x1

    iput-boolean v2, v0, Lcom/perm/kate/NewsFragment;->no_more_pages:Z

    const/16 v2, 0x14

    sput v2, Lcom/perm/kate/NewsFragment;->count:I

    goto :f76_after_paging

    .line 499
    :f76_items_present
    sput v1, Lcom/perm/kate/NewsFragment;->count:I

    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    const/4 v2, 0x0

    iput-boolean v2, v0, Lcom/perm/kate/NewsFragment;->no_more_pages:Z

    .line 501
    :f76_after_paging
'''
    assert s.count(old_page) == 1, "f76: блок страницы не найден"
    s = s.replace(old_page, new_page, 1)

    open(p, "w", encoding="utf-8").write(s)
    print("f76: NewsFragment$5 — конец страниц и защита from")

print("f76: готово")
PYEOF
