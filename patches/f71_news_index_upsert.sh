#!/bin/sh
# патч f71 (2026-12-06): индекс ленты и upsert постов (T08, находки M-03/D-05).
#
# Проблемы:
#   * у news нет индекса (account_id, is_comments, date) — каждый refresh и
#     скролл сканирует всю таблицу и сортирует её;
#   * deleteAndCreateNews удаляет все посты аккаунта и вставляет страницу
#     заново: flicker, история ограничена страницей, повторные вставки дают
#     дубли (createNewsItem всегда insertOrThrow).
#
# Что делает патч (идемпотентно):
#   1) createNewsTable создаёт index_news_1
#      on news(account_id, is_comments, date desc, _id desc);
#   2) версия схемы 184 -> 185, update(184) создаёт тот же индекс для
#      существующих БД;
#   3) createNewsItem: сначала update по
#      (account_id, source_id, post_id, is_comments), при отсутствии — insert;
#      это убирает дубли при loadMore/audio (createNews без предварительного
#      удаления).
#
# deleteAndCreateNews оставлен с deleteAllNews: таблица news не хранит фильтр
# ленты, поэтому без очистки при переключении вкладок в кэше смешались бы
# посты разных фильтров. Очистка идёт в одной транзакции с вставкой, читатели
# видят старый снимок до commit.
#
# Исправление 2026-12-13: проверка «пустой ответ» использовала if-nez, что в
# smali означает «перейти, если НЕ ноль». Из-за этого непустая страница
# уходила в skip, и лента никогда не записывалась (на чистой установке
# «Новости» оставались пустыми). Заменено на if-eqz.
#
# Ограничение: посты, удалённые на сервере, остаются локально до очистки
# (retention/LRU — отдельная задача T21).
K="$(dirname "$0")/../"
cd "$K" || exit 1

O=decode/smali/com/perm/kate/db/DataHelper\$OpenHelper.smali
D=decode/smali/com/perm/kate/db/DataHelper.smali

python3 - "$O" "$D" <<'EOF'
import re
import sys

o_path, d_path = sys.argv[1], sys.argv[2]
o = open(o_path, encoding="utf-8").read()
d = open(d_path, encoding="utf-8").read()

if "f71_news_index_upsert" in o and "f71_news_index_upsert" in d:
    print("f71: уже применён")
    sys.exit(0)

# --- 1) индекс при создании таблицы -----------------------------------------
anchor_create = """    invoke-virtual {p1, v0}, Landroid/database/sqlite/SQLiteDatabase;->execSQL(Ljava/lang/String;)V

    return-void
.end method

.method public final createPhotoIndex1"""

repl_create = """    invoke-virtual {p1, v0}, Landroid/database/sqlite/SQLiteDatabase;->execSQL(Ljava/lang/String;)V

    # f71_news_index_upsert: индекс выборки и сортировки ленты
    const-string v0, "create index if not exists index_news_1 on news(account_id, is_comments, date desc, _id desc)"
    invoke-virtual {p1, v0}, Landroid/database/sqlite/SQLiteDatabase;->execSQL(Ljava/lang/String;)V

    return-void
.end method

.method public final createPhotoIndex1"""

if "f71_news_index_upsert: индекс" not in o:
    assert o.count(anchor_create) == 1, "f71: createNewsTable не найден однозначно"
    o = o.replace(anchor_create, repl_create, 1)

# --- 2) версия схемы 184 -> 185 ---------------------------------------------
m = re.search(r"const/16 (v\d+), 0xb8", o)
if m and "0xb9" not in o:
    o = o[:m.start()] + f"const/16 {m.group(1)}, 0xb9" + o[m.end():]

# --- 3) миграция индекса для существующих БД --------------------------------
anchor_update = """.method public final update(Landroid/database/sqlite/SQLiteDatabase;I)V
    .locals 1
"""

repl_update = """.method public final update(Landroid/database/sqlite/SQLiteDatabase;I)V
    .locals 1

    # f71_news_index_upsert: миграция 184 -> 185, индекс ленты
    const/16 v0, 0xb8
    if-ne p2, v0, :f71_news_index_end

    :f71_news_index
    const-string v0, "create index if not exists index_news_1 on news(account_id, is_comments, date desc, _id desc)"
    invoke-virtual {p1, v0}, Landroid/database/sqlite/SQLiteDatabase;->execSQL(Ljava/lang/String;)V

    :f71_news_index_end
"""

if "f71_news_index_upsert: миграция" not in o:
    assert o.count(anchor_update) == 1, "f71: update() не найден однозначно"
    o = o.replace(anchor_update, repl_update, 1)

open(o_path, "w", encoding="utf-8").write(o)

# --- 4) upsert в createNewsItem ---------------------------------------------
old_insert = """    :cond_b
    iget-object p1, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {p1}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object p1

    .line 2982
    const-string p2, "news"

    const/4 p3, 0x0

    invoke-virtual {p1, p2, p3, v0}, Landroid/database/sqlite/SQLiteDatabase;->insertOrThrow(Ljava/lang/String;Ljava/lang/String;Landroid/content/ContentValues;)J

    return-void
.end method"""

new_insert = """    :cond_b
    iget-object p1, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {p1}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object p1

    # f71_news_index_upsert: update-or-insert по ключу поста
    const/4 v1, 0x4
    new-array v1, v1, [Ljava/lang/String;

    const/4 v2, 0x0
    const-string v3, "account_id"
    invoke-virtual {v0, v3}, Landroid/content/ContentValues;->getAsLong(Ljava/lang/String;)Ljava/lang/Long;
    move-result-object v3
    invoke-static {v3}, Ljava/lang/String;->valueOf(Ljava/lang/Object;)Ljava/lang/String;
    move-result-object v3
    aput-object v3, v1, v2

    const/4 v2, 0x1
    const-string v3, "source_id"
    invoke-virtual {v0, v3}, Landroid/content/ContentValues;->getAsLong(Ljava/lang/String;)Ljava/lang/Long;
    move-result-object v3
    invoke-static {v3}, Ljava/lang/String;->valueOf(Ljava/lang/Object;)Ljava/lang/String;
    move-result-object v3
    aput-object v3, v1, v2

    const/4 v2, 0x2
    const-string v3, "post_id"
    invoke-virtual {v0, v3}, Landroid/content/ContentValues;->getAsLong(Ljava/lang/String;)Ljava/lang/Long;
    move-result-object v3
    invoke-static {v3}, Ljava/lang/String;->valueOf(Ljava/lang/Object;)Ljava/lang/String;
    move-result-object v3
    aput-object v3, v1, v2

    const/4 v2, 0x3
    const-string v3, "is_comments"
    invoke-virtual {v0, v3}, Landroid/content/ContentValues;->getAsInteger(Ljava/lang/String;)Ljava/lang/Integer;
    move-result-object v3
    invoke-static {v3}, Ljava/lang/String;->valueOf(Ljava/lang/Object;)Ljava/lang/String;
    move-result-object v3
    aput-object v3, v1, v2

    const-string v2, "news"
    const-string v3, "account_id=? AND source_id=? AND post_id=? AND is_comments=?"
    const/4 v4, 0x0
    invoke-virtual {p1, v2, v0, v3, v1}, Landroid/database/sqlite/SQLiteDatabase;->update(Ljava/lang/String;Landroid/content/ContentValues;Ljava/lang/String;[Ljava/lang/String;)I
    move-result v2

    if-lez v2, :f71_news_insert

    return-void

    :f71_news_insert
    const-string v2, "news"

    const/4 v3, 0x0

    invoke-virtual {p1, v2, v3, v0}, Landroid/database/sqlite/SQLiteDatabase;->insertOrThrow(Ljava/lang/String;Ljava/lang/String;Landroid/content/ContentValues;)J

    return-void
.end method"""

if "f71_news_index_upsert: update-or-insert" not in d:
    assert d.count(old_insert) == 1, "f71: конец createNewsItem не найден однозначно"
    d = d.replace(old_insert, new_insert, 1)
    # метод использует больше локальных регистров
    old_locals = """.method public createNewsItem(Lcom/perm/kate/api/NewsItem;JI)V
    .locals 2
"""
    new_locals = """.method public createNewsItem(Lcom/perm/kate/api/NewsItem;JI)V
    .locals 8
"""
    assert d.count(old_locals) == 1, "f71: заголовок createNewsItem не найден"
    d = d.replace(old_locals, new_locals, 1)

# --- 5) пустой ответ не очищает ленту ---------------------------------------
old_delete = """    :try_start_0
    invoke-virtual {p0, p2, p3, p4}, Lcom/perm/kate/db/DataHelper;->deleteAllNews(JI)V

    .line 2861
    invoke-virtual {p0, p1, p2, p3, p4}, Lcom/perm/kate/db/DataHelper;->createNewsInternal(Lcom/perm/kate/api/Newsfeed;JI)V"""

new_delete = """    :try_start_0
    # f71_news_index_upsert: пустой ответ не очищает ленту
    iget-object v3, p1, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;
    if-eqz v3, :f71_news_skip
    invoke-virtual {v3}, Ljava/util/ArrayList;->size()I
    move-result v3
    if-eqz v3, :f71_news_skip

    :f71_news_do
    invoke-virtual {p0, p2, p3, p4}, Lcom/perm/kate/db/DataHelper;->deleteAllNews(JI)V

    .line 2861
    invoke-virtual {p0, p1, p2, p3, p4}, Lcom/perm/kate/db/DataHelper;->createNewsInternal(Lcom/perm/kate/api/Newsfeed;JI)V

    :f71_news_skip"""

if "f71_news_index_upsert: пустой ответ" not in d:
    assert d.count(old_delete) == 1, "f71: deleteAndCreateNews не найден однозначно"
    d = d.replace(old_delete, new_delete, 1)
    old_locals = """.method public deleteAndCreateNews(Lcom/perm/kate/api/Newsfeed;JI)V
    .locals 3
"""
    new_locals = """.method public deleteAndCreateNews(Lcom/perm/kate/api/Newsfeed;JI)V
    .locals 4
"""
    assert d.count(old_locals) == 1, "f71: заголовок deleteAndCreateNews не найден"
    d = d.replace(old_locals, new_locals, 1)

open(d_path, "w", encoding="utf-8").write(d)
print("f71: индекс, миграция, upsert и защита от пустого ответа применены")
EOF
