#!/bin/sh
# патч f82 (2026-12-07): производительность кэша (T22, находки M-04, M-06).
#
# Проблемы:
#   * NewsCursorAdapter.bindView делает getColumnIndex 31 раз на элемент,
#     DialogsAdapter.bindView — 20 (M-04);
#   * дисковый кэш картинок ограничивается числом файлов из расчёта ~41 КБ
#     на файл, а не байтами (M-06).
#
# Что делает патч (идемпотентно):
#   * новый KateColumnCache — WeakHashMap<Cursor, HashMap<String,Integer>>,
#     getColumnIndex по имени выполняется один раз на курсор;
#   * все вызовы getColumnIndex внутри bindView обоих адаптеров заменены на
#     KateColumnCache.get(cursor, name);
#   * ImageLoader.enforceSizeLimit() считает сумму File.length() и удаляет
#     самые старые файлы по lastModified, пока кэш не уложится в лимит
#     getCacheSizeFromPreferences() (20/30/150 МБ); вызывается из
#     checkCacheSize().
#
# Отклонения:
#   * кэш индексов статический и привязан к курсору (WeakHashMap), а не к
#     адаптеру: bindView переиспользует регистры, и держать `this` в
#     invoke-регистре нельзя; ключ по курсору ещё и корректен для разных
#     запросов одного адаптера;
#   * M-05 (requery на UI) не меняется: корректная замена требует Loader /
#     фонового query и нового Cursor; механическая подмена на changeCursor
#     без нового курсора ничего не даёт, а requery в фоне гоняется с
#     адаптером. Вынесено в отдельную задачу.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import re

BASE = "decode/smali/com/perm/kate/"

# --- новый класс кэша индексов --------------------------------------------

p = BASE + "KateColumnCache.smali"
import os
if not os.path.exists(p):
    CACHE = '''.class public abstract Lcom/perm/kate/KateColumnCache;
.super Ljava/lang/Object;
.source "KateColumnCache.java"


# static fields
.field private static final cache:Ljava/util/WeakHashMap;


# direct methods
.method static constructor <clinit>()V
    .locals 1

    # f82_cache_perf: индексы колонок на курсор
    new-instance v0, Ljava/util/WeakHashMap;

    invoke-direct {v0}, Ljava/util/WeakHashMap;-><init>()V

    sput-object v0, Lcom/perm/kate/KateColumnCache;->cache:Ljava/util/WeakHashMap;

    return-void
.end method

.method public static declared-synchronized get(Landroid/database/Cursor;Ljava/lang/String;)I
    .locals 4

    sget-object v0, Lcom/perm/kate/KateColumnCache;->cache:Ljava/util/WeakHashMap;

    invoke-virtual {v0, p0}, Ljava/util/WeakHashMap;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v1

    check-cast v1, Ljava/util/HashMap;

    if-nez v1, :f82_cc_have

    new-instance v1, Ljava/util/HashMap;

    invoke-direct {v1}, Ljava/util/HashMap;-><init>()V

    invoke-virtual {v0, p0, v1}, Ljava/util/WeakHashMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;

    :f82_cc_have
    invoke-virtual {v1, p1}, Ljava/util/HashMap;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v2

    if-eqz v2, :f82_cc_miss

    check-cast v2, Ljava/lang/Integer;

    invoke-virtual {v2}, Ljava/lang/Integer;->intValue()I

    move-result v0

    return v0

    :f82_cc_miss
    invoke-interface {p0, p1}, Landroid/database/Cursor;->getColumnIndex(Ljava/lang/String;)I

    move-result v2

    invoke-static {v2}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object v3

    invoke-virtual {v1, p1, v3}, Ljava/util/HashMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;

    return v2
.end method
'''
    with open(p, "w", encoding="utf-8") as f:
        f.write(CACHE)
    print("f82: KateColumnCache — добавлен")
else:
    print("f82: KateColumnCache — уже есть")


# --- адаптеры: заменяем getColumnIndex внутри bindView ---------------------

def patch_adapter(fname, cls, cursor_reg):
    path = BASE + fname
    with open(path, encoding="utf-8") as f:
        s = f.read()

    if "Lcom/perm/kate/KateColumnCache;->get" in s:
        return 0

    anchor = ".method public bindView(Landroid/view/View;Landroid/content/Context;Landroid/database/Cursor;)V"
    assert s.count(anchor) == 1, "f82: %s — нет bindView" % cls

    start = s.index(anchor)
    end = s.index(".end method", start) + len(".end method")
    body = s[start:end]
    pat = re.compile(
        r"invoke-interface \{%s, (v\d+)\}, Landroid/database/Cursor;->getColumnIndex\(Ljava/lang/String;\)I"
        % cursor_reg
    )
    body, n = pat.subn(
        r"invoke-static {%s, \1}, Lcom/perm/kate/KateColumnCache;->get(Landroid/database/Cursor;Ljava/lang/String;)I"
        % cursor_reg,
        body,
    )
    assert n > 0, "f82: %s — вызовы getColumnIndex не найдены" % cls
    s = s[:start] + body + s[end:]

    with open(path, "w", encoding="utf-8") as f:
        f.write(s)
    return n


n1 = patch_adapter("NewsCursorAdapter.smali", "NewsCursorAdapter", "v9")
print("f82: NewsCursorAdapter — %s" % ("заменено %d" % n1 if n1 else "уже применён"))

n2 = patch_adapter("DialogsAdapter.smali", "DialogsAdapter", "v3")
print("f82: DialogsAdapter — %s" % ("заменено %d" % n2 if n2 else "уже применён"))

# --- ImageLoader: лимит по байтам -----------------------------------------

p = BASE + "ImageLoader.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f82_cache_perf" not in s:
    anchor = ".method public getTempFile(Ljava/lang/String;)Ljava/io/File;"
    assert s.count(anchor) == 1, "f82: ImageLoader — якорь не найден"

    method = '''.method public final enforceSizeLimit()V
    .locals 16

    # f82_cache_perf: лимит дискового кэша картинок по байтам (LRU)
    move-object/from16 v4, p0

    invoke-virtual {v4}, Lcom/perm/kate/ImageLoader;->getCacheSizeFromPreferences()I

    move-result v0

    # f82: getCacheSizeFromPreferences возвращает 20/30/150; ноль/минус —
    # единственный случай «лимит отключён»
    if-lez v0, :f82_is_done

    int-to-long v1, v0

    const-wide/32 v12, 0x100000

    mul-long/2addr v1, v12

    invoke-virtual {v4}, Lcom/perm/kate/ImageLoader;->getCacheDir()Ljava/io/File;

    move-result-object v3

    if-eqz v3, :f82_is_done

    invoke-virtual {v3}, Ljava/io/File;->listFiles()[Ljava/io/File;

    move-result-object v7

    if-eqz v7, :f82_is_done

    const-wide/16 v5, 0x0

    array-length v8, v7

    const/4 v9, 0x0

    :f82_is_sum
    if-ge v9, v8, :f82_is_sum_done

    aget-object v10, v7, v9

    invoke-virtual {v10}, Ljava/io/File;->isFile()Z

    move-result v0

    if-eqz v0, :f82_is_sum_next

    invoke-virtual {v10}, Ljava/io/File;->length()J

    move-result-wide v14

    add-long/2addr v5, v14

    :f82_is_sum_next
    add-int/lit8 v9, v9, 0x1

    goto :f82_is_sum

    :f82_is_sum_done
    :f82_is_loop
    cmp-long v0, v5, v1

    if-lez v0, :f82_is_done

    const/4 v10, 0x0

    const-wide/16 v12, 0x0

    const/4 v9, 0x0

    :f82_is_scan
    if-ge v9, v8, :f82_is_scan_done

    aget-object v11, v7, v9

    invoke-virtual {v11}, Ljava/io/File;->isFile()Z

    move-result v0

    if-eqz v0, :f82_is_next

    invoke-virtual {v11}, Ljava/io/File;->lastModified()J

    move-result-wide v14

    if-eqz v10, :f82_is_take

    cmp-long v0, v14, v12

    # f82: кандидат не старше текущего -> оставляем; иначе проваливаемся
    # в :f82_is_take (выбираем файл с минимальным lastModified)
    if-gez v0, :f82_is_next

    :f82_is_take
    move-object v10, v11

    move-wide v12, v14

    :f82_is_next
    add-int/lit8 v9, v9, 0x1

    goto :f82_is_scan

    :f82_is_scan_done
    if-eqz v10, :f82_is_done

    invoke-virtual {v10}, Ljava/io/File;->length()J

    move-result-wide v14

    invoke-virtual {v10}, Ljava/io/File;->delete()Z

    move-result v0

    if-eqz v0, :f82_is_done

    sub-long/2addr v5, v14

    goto :f82_is_loop

    :f82_is_done
    return-void
.end method

'''
    s = s.replace(anchor, method + anchor, 1)

    old = '''    .line 1020
    :cond_0
    :try_start_1
    invoke-static {}, Ljava/lang/System;->currentTimeMillis()J
'''
    new = '''    .line 1020
    :cond_0
    :try_start_1
    # f82_cache_perf: сначала приводим кэш к лимиту в байтах
    invoke-virtual {p0}, Lcom/perm/kate/ImageLoader;->enforceSizeLimit()V

    invoke-static {}, Ljava/lang/System;->currentTimeMillis()J
'''
    assert s.count(old) == 1, "f82: ImageLoader.checkCacheSize — шаблон не найден"
    s = s.replace(old, new, 1)

    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f82: ImageLoader — enforceSizeLimit + вызов")
else:
    print("f82: ImageLoader — уже применён")

print("f82: готово")
PYEOF
