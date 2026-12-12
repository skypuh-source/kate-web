#!/bin/sh
# патч f81 (2026-12-07): лимиты кэшей (T21, находки M-02, D-04).
#
# Проблемы:
#   * таблица messages не чистится, растёт без предела;
#   * видео-кэш не ограничен по размеру (у аудио лимит есть);
#   * DataHelper.cleanTable удаляет произвольные 2000 строк без порядка.
#
# Что делает патч (идемпотентно):
#   * DataHelper.cleanTable — подзапрос получает order by _id asc (порядок
#     вставки = порядок появления записи; колонки date нет у всех таблиц);
#   * DataHelper.cleanMessages — удаляет messages старше 180 дней и, если
#     строк больше 300000, самые старые 20000 (order by date asc); возвращает
#     число удалённых строк;
#   * DataHelper.vacuum — VACUUM после массового удаления;
#   * CleanupService.cleanMessagesTable — вызывает cleanMessages и vacuum
#     только если что-то удалено; добавлен в onHandleIntent;
#   * VideoCache.limitBytes/usedBytes/enforceLimit — лимит по байтам,
#     по умолчанию 1024 МБ (key_video_cache_limit_mb), LRU по lastModified,
#     .part-файлы не трогаются;
#   * enforceLimit вызывается перед сверкой кэша при старте (VideoCache$1)
#     и после завершения очереди загрузок (VideoCacheService).
#
# Отклонения:
#   * «лимит на чат» заменён глобальным пределом строк + retention по дате:
#     оконные функции недоступны на minSdk 16, коррелированный count(*)
#     на большой таблице слишком дорог;
#   * отдельной настройки лимита видео в UI нет — действует значение по
#     умолчанию (ключ можно задать в prefs вручную);
#   * удалённые файлы могут оставить строки video_cache до перезагрузки
#     списка; tryFromCache проверяет наличие файла и не отдаёт битый кэш.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/"

# --- DataHelper ------------------------------------------------------------
p = BASE + "db/DataHelper.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f81_cache_limits" not in s:
    old = '    const-string p1, " limit 2000)"\n'
    new = '    const-string p1, " order by _id asc limit 2000)"\n'
    assert s.count(old) == 1, "f81: cleanTable — шаблон не найден"
    s = s.replace(old, new, 1)

    anchor = ".method public cleanTable(Ljava/lang/String;)V"
    assert s.count(anchor) == 1, "f81: cleanTable — якорь не найден"

    methods = '''.method public cleanMessages()I
    .locals 8

    # f81_cache_limits: 180 дней + жёсткий предел 300000 строк
    const/4 v0, 0x0

    :try_start_cm
    iget-object v1, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v1}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v1

    const/4 v2, 0x0

    const-string v3, "messages"

    const-string v4, "date < (CAST(strftime('%s','now') AS INTEGER) - 15552000)"

    invoke-virtual {v1, v3, v4, v2}, Landroid/database/sqlite/SQLiteDatabase;->delete(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;)I

    move-result v2

    add-int/2addr v0, v2

    invoke-virtual {p0, v3}, Lcom/perm/kate/db/DataHelper;->getRowCount(Ljava/lang/String;)J

    move-result-wide v4

    const-wide/32 v6, 0x493e0

    cmp-long v2, v4, v6

    if-lez v2, :cm_done

    const/4 v2, 0x0

    const-string v4, "_id in (select _id from messages order by date asc limit 20000)"

    invoke-virtual {v1, v3, v4, v2}, Landroid/database/sqlite/SQLiteDatabase;->delete(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;)I

    move-result v2

    add-int/2addr v0, v2
    :try_end_cm
    .catchall {:try_start_cm .. :try_end_cm} :catch_cm

    :cm_done
    return v0

    :catch_cm
    move-exception v1

    invoke-virtual {v1}, Ljava/lang/Throwable;->printStackTrace()V

    invoke-static {v1}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return v0
.end method

.method public vacuum()V
    .locals 2

    # f81_cache_limits: уплотнение БД после массового удаления
    :try_start_vc
    iget-object v0, p0, Lcom/perm/kate/db/DataHelper;->mDbHelper:Lcom/perm/kate/db/DataHelper$OpenHelper;

    invoke-virtual {v0}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;

    move-result-object v0

    const-string v1, "VACUUM"

    invoke-virtual {v0, v1}, Landroid/database/sqlite/SQLiteDatabase;->execSQL(Ljava/lang/String;)V
    :try_end_vc
    .catchall {:try_start_vc .. :try_end_vc} :catch_vc

    return-void

    :catch_vc
    move-exception v0

    invoke-virtual {v0}, Ljava/lang/Throwable;->printStackTrace()V

    return-void
.end method

'''
    s = s.replace(anchor, methods + anchor, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f81: DataHelper — cleanTable, cleanMessages, vacuum")
else:
    print("f81: DataHelper — уже применён")

# --- CleanupService --------------------------------------------------------
p = BASE + "CleanupService.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f81_cache_limits" not in s:
    anchor = ".method public onHandleIntent(Landroid/content/Intent;)V"
    assert s.count(anchor) == 1, "f81: CleanupService — якорь не найден"

    method = '''.method public final cleanMessagesTable()V
    .locals 2

    # f81_cache_limits: retention + предел строк, VACUUM только при удалении
    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    invoke-virtual {v0}, Lcom/perm/kate/db/DataHelper;->cleanMessages()I

    move-result v0

    if-lez v0, :f81_clean_done

    sget-object v0, Lcom/perm/kate/KApplication;->db:Lcom/perm/kate/db/DataHelper;

    invoke-virtual {v0}, Lcom/perm/kate/db/DataHelper;->vacuum()V

    :f81_clean_done
    return-void
.end method

'''
    s = s.replace(anchor, method + anchor, 1)

    old = '''    .line 28
    invoke-virtual {p0}, Lcom/perm/kate/CleanupService;->cleanUsersTable()V
'''
    new = '''    .line 28
    invoke-virtual {p0}, Lcom/perm/kate/CleanupService;->cleanUsersTable()V

    # f81_cache_limits: чистка старых сообщений
    invoke-virtual {p0}, Lcom/perm/kate/CleanupService;->cleanMessagesTable()V
'''
    assert s.count(old) == 1, "f81: CleanupService.onHandleIntent — шаблон не найден"
    s = s.replace(old, new, 1)

    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f81: CleanupService — cleanMessagesTable")
else:
    print("f81: CleanupService — уже применён")

# --- VideoCache ------------------------------------------------------------
p = BASE + "video_cache/VideoCache.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f81_cache_limits" not in s:
    anchor = ".method public static getCacheDir()Ljava/io/File;"
    assert s.count(anchor) == 1, "f81: VideoCache — якорь не найден"

    methods = '''.method public static limitBytes()J
    .locals 4

    # f81_cache_limits: лимит видео-кэша, по умолчанию 1024 МБ
    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    invoke-static {v0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v0

    const-string v1, "key_video_cache_limit_mb"

    const/16 v2, 0x400

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences;->getInt(Ljava/lang/String;I)I

    move-result v0

    if-nez v0, :f81_lb_ok

    const/16 v0, 0x400

    :f81_lb_ok
    int-to-long v0, v0

    const-wide/32 v2, 0x100000

    mul-long/2addr v0, v2

    return-wide v0
.end method

.method public static usedBytes()J
    .locals 2

    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->getCacheDir()Ljava/io/File;

    move-result-object v0

    invoke-static {v0}, Lcom/perm/kate/video_cache/VideoCache;->sizeOf(Ljava/io/File;)J

    move-result-wide v0

    return-wide v0
.end method

.method private static sizeOf(Ljava/io/File;)J
    .locals 8

    const-wide/16 v0, 0x0

    if-eqz p0, :f81_sz_ret

    invoke-virtual {p0}, Ljava/io/File;->isFile()Z

    move-result v2

    if-eqz v2, :f81_sz_dir

    invoke-virtual {p0}, Ljava/io/File;->length()J

    move-result-wide v0

    return-wide v0

    :f81_sz_dir
    invoke-virtual {p0}, Ljava/io/File;->listFiles()[Ljava/io/File;

    move-result-object v2

    if-eqz v2, :f81_sz_ret

    array-length v3, v2

    const/4 v4, 0x0

    :f81_sz_loop
    if-ge v4, v3, :f81_sz_ret

    aget-object v5, v2, v4

    invoke-static {v5}, Lcom/perm/kate/video_cache/VideoCache;->sizeOf(Ljava/io/File;)J

    move-result-wide v6

    add-long/2addr v0, v6

    add-int/lit8 v4, v4, 0x1

    goto :f81_sz_loop

    :f81_sz_ret
    return-wide v0
.end method

.method public static declared-synchronized enforceLimit()V
    .locals 16

    # f81_cache_limits: удаляем самый старый файл, пока кэш больше лимита
    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->limitBytes()J

    move-result-wide v0

    const-wide/16 v2, 0x0

    cmp-long v3, v0, v2

    if-lez v3, :f81_el_done

    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->usedBytes()J

    move-result-wide v4

    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->getCacheDir()Ljava/io/File;

    move-result-object v6

    if-eqz v6, :f81_el_done

    :f81_el_loop
    cmp-long v3, v4, v0

    if-lez v3, :f81_el_done

    invoke-virtual {v6}, Ljava/io/File;->listFiles()[Ljava/io/File;

    move-result-object v7

    if-eqz v7, :f81_el_done

    const/4 v8, 0x0

    const-wide/16 v14, 0x0

    const/4 v9, 0x0

    array-length v10, v7

    :f81_el_scan
    if-ge v9, v10, :f81_el_scan_done

    aget-object v11, v7, v9

    invoke-virtual {v11}, Ljava/io/File;->isFile()Z

    move-result v3

    if-eqz v3, :f81_el_next

    invoke-virtual {v11}, Ljava/io/File;->getName()Ljava/lang/String;

    move-result-object v2

    const-string v3, ".part"

    invoke-virtual {v2, v3}, Ljava/lang/String;->endsWith(Ljava/lang/String;)Z

    move-result v2

    if-nez v2, :f81_el_next

    invoke-virtual {v11}, Ljava/io/File;->lastModified()J

    move-result-wide v12

    if-eqz v8, :f81_el_take

    cmp-long v3, v12, v14

    # f81: текущий не старше кандидата -> следующий; иначе проваливаемся
    # в :f81_el_take (выбираем файл с минимальным lastModified)
    if-gez v3, :f81_el_next

    :f81_el_take
    move-object v8, v11

    move-wide v14, v12

    :f81_el_next
    add-int/lit8 v9, v9, 0x1

    goto :f81_el_scan

    :f81_el_scan_done
    if-eqz v8, :f81_el_done

    invoke-virtual {v8}, Ljava/io/File;->length()J

    move-result-wide v12

    invoke-virtual {v8}, Ljava/io/File;->delete()Z

    move-result v3

    if-eqz v3, :f81_el_done

    sub-long/2addr v4, v12

    goto :f81_el_loop

    :f81_el_done
    return-void
.end method

'''
    s = s.replace(anchor, methods + anchor, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f81: VideoCache — limitBytes/usedBytes/enforceLimit")
else:
    print("f81: VideoCache — уже применён")

# --- вызовы enforceLimit ---------------------------------------------------
p = BASE + "video_cache/VideoCache$1.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f81_cache_limits" not in s:
    old = '''    .line 120
    :try_start_0
    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->getCacheDir()Ljava/io/File;
'''
    new = '''    .line 120
    :try_start_0
    # f81_cache_limits: сначала подрезаем кэш по лимиту, затем сверяем файлы
    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->enforceLimit()V

    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->getCacheDir()Ljava/io/File;
'''
    assert s.count(old) == 1, "f81: VideoCache$1 — шаблон не найден"
    s = s.replace(old, new, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f81: VideoCache$1 — enforceLimit перед сверкой")
else:
    print("f81: VideoCache$1 — уже применён")

p = BASE + "video_cache/VideoCacheService.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f81_cache_limits" not in s:
    old = '''    if-nez v0, :cond_1

    return-void

    .line 233
'''
    new = '''    if-nez v0, :cond_1

    # f81_cache_limits: очередь пуста — подрезаем кэш по лимиту
    invoke-static {}, Lcom/perm/kate/video_cache/VideoCache;->enforceLimit()V

    return-void

    .line 233
'''
    assert s.count(old) == 1, "f81: VideoCacheService — шаблон не найден"
    s = s.replace(old, new, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f81: VideoCacheService — enforceLimit после очереди")
else:
    print("f81: VideoCacheService — уже применён")

print("f81: готово")
PYEOF
