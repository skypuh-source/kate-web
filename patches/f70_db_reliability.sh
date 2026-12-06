#!/bin/sh
# патч f70 (2026-12-06): надёжность локальной БД (T06, находки D-01/B-08).
#
# Проблемы:
#   * DataHelper.setPragmaSync ставит PRAGMA synchronous=OFF при включённом
#     WAL — при сбое питания/процесса теряются последние транзакции;
#   * DatabaseErrorHandler нет: повреждённый kate.db роняет приложение;
#   * onUpgrade при ошибке и при oldVersion < 154 вызывает recreateAll()
#     (DROP всех таблиц) без резервной копии;
#   * PRAGMA integrity_check не вызывается.
#
# Что делает патч (идемпотентно):
#   1) synchronous=OFF -> NORMAL;
#   2) новые классы db/KateDbErrorHandler и db/KateDbMaintenance:
#      копия файла БД, удаление повреждённой БД вместе с -wal/-shm,
#      бэкап перед recreateAll, суточный integrity_check;
#   3) OpenHelper получает 5-аргументный конструктор SQLiteOpenHelper
#      с обработчиком; перед recreateAll вызывается backupBeforeRecreate;
#   4) DataHelper.open() после включения WAL запускает checkIntegrity.
#
# Копии: kate.db.backup (перед разрушительной миграцией) и
# kate.db.corrupt (диагностика повреждения), по одной, перезаписываются.
# Ничего не публикуется и не покидает устройство.
K="$(dirname "$0")/../"
cd "$K" || exit 1

D=decode/smali/com/perm/kate/db
mkdir -p "$D"

# --- 1) KateDbMaintenance -----------------------------------------------------
cat > "$D/KateDbMaintenance.smali" <<'SMALI'
.class public final Lcom/perm/kate/db/KateDbMaintenance;
.super Ljava/lang/Object;
.source "KateDbMaintenance.java"


# static fields
.field private static final DAY:J = 0x5265c00L

.field private static final KEY_TS:Ljava/lang/String; = "integrity_ts"

.field private static final PREFS:Ljava/lang/String; = "kate_db_maintenance"


# direct methods
.method private constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method

.method public static backup(Landroid/database/sqlite/SQLiteDatabase;Ljava/lang/String;)V
    .locals 2

    :try_start_0
    invoke-virtual {p0}, Landroid/database/sqlite/SQLiteDatabase;->getPath()Ljava/lang/String;
    move-result-object v0

    new-instance v1, Ljava/lang/StringBuilder;
    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V
    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v1
    invoke-virtual {v1, p1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v1
    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;
    move-result-object v1

    invoke-static {v0, v1}, Lcom/perm/kate/db/KateDbMaintenance;->copyFile(Ljava/lang/String;Ljava/lang/String;)V
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    return-void

    :catch_0
    move-exception v0
    invoke-static {v0}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method

.method public static backupBeforeRecreate(Landroid/database/sqlite/SQLiteDatabase;)V
    .locals 1

    const-string v0, ".backup"

    invoke-static {p0, v0}, Lcom/perm/kate/db/KateDbMaintenance;->backup(Landroid/database/sqlite/SQLiteDatabase;Ljava/lang/String;)V

    return-void
.end method

.method public static checkIntegrity(Landroid/content/Context;Landroid/database/sqlite/SQLiteOpenHelper;)V
    .locals 10

    :try_start_0
    const-string v0, "kate_db_maintenance"
    const/4 v1, 0x0
    invoke-virtual {p0, v0, v1}, Landroid/content/Context;->getSharedPreferences(Ljava/lang/String;I)Landroid/content/SharedPreferences;
    move-result-object v0

    invoke-static {}, Ljava/lang/System;->currentTimeMillis()J
    move-result-wide v2

    const-string v1, "integrity_ts"
    const-wide/16 v4, 0x0
    invoke-interface {v0, v1, v4, v5}, Landroid/content/SharedPreferences;->getLong(Ljava/lang/String;J)J
    move-result-wide v4

    sub-long v6, v2, v4
    const-wide/32 v8, 0x5265c00
    cmp-long v1, v6, v8
    if-gez v1, :cond_0

    invoke-interface {v0}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;
    move-result-object v0
    const-string v1, "integrity_ts"
    invoke-interface {v0, v1, v2, v3}, Landroid/content/SharedPreferences$Editor;->putLong(Ljava/lang/String;J)Landroid/content/SharedPreferences$Editor;
    move-result-object v0
    invoke-interface {v0}, Landroid/content/SharedPreferences$Editor;->apply()V

    invoke-virtual {p1}, Landroid/database/sqlite/SQLiteOpenHelper;->getWritableDatabase()Landroid/database/sqlite/SQLiteDatabase;
    move-result-object v0

    const-string v1, "PRAGMA integrity_check"
    const/4 v4, 0x0
    invoke-virtual {v0, v1, v4}, Landroid/database/sqlite/SQLiteDatabase;->rawQuery(Ljava/lang/String;[Ljava/lang/String;)Landroid/database/Cursor;
    move-result-object v1

    if-eqz v1, :cond_0

    :try_start_1
    invoke-interface {v1}, Landroid/database/Cursor;->moveToFirst()Z
    move-result v4

    if-eqz v4, :cond_1

    const/4 v4, 0x0
    invoke-interface {v1, v4}, Landroid/database/Cursor;->getString(I)Ljava/lang/String;
    move-result-object v4

    const-string v5, "ok"
    invoke-virtual {v5, v4}, Ljava/lang/String;->equalsIgnoreCase(Ljava/lang/String;)Z
    move-result v5

    if-nez v5, :cond_1

    const-string v5, "Kate.DataHelper"
    new-instance v6, Ljava/lang/StringBuilder;
    invoke-direct {v6}, Ljava/lang/StringBuilder;-><init>()V
    const-string v7, "integrity_check: "
    invoke-virtual {v6, v7}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v6
    invoke-virtual {v6, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v6
    invoke-virtual {v6}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;
    move-result-object v6
    invoke-static {v5, v6}, Landroid/util/Log;->e(Ljava/lang/String;Ljava/lang/String;)I

    const-string v5, ".corrupt"
    invoke-static {v0, v5}, Lcom/perm/kate/db/KateDbMaintenance;->backup(Landroid/database/sqlite/SQLiteDatabase;Ljava/lang/String;)V

    new-instance v5, Ljava/lang/Throwable;
    new-instance v6, Ljava/lang/StringBuilder;
    invoke-direct {v6}, Ljava/lang/StringBuilder;-><init>()V
    const-string v7, "integrity_check: "
    invoke-virtual {v6, v7}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v6
    invoke-virtual {v6, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v6
    invoke-virtual {v6}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;
    move-result-object v6
    invoke-direct {v5, v6}, Ljava/lang/Throwable;-><init>(Ljava/lang/String;)V
    invoke-static {v5}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    :cond_1
    invoke-interface {v1}, Landroid/database/Cursor;->close()V
    :try_end_1
    .catch Ljava/lang/Throwable; {:try_start_1 .. :try_end_1} :catch_1

    :cond_0
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    return-void

    :catch_0
    move-exception v0
    invoke-static {v0}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void

    :catch_1
    move-exception v0
    invoke-static {v0}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method

.method private static closeQuietly(Ljava/io/Closeable;)V
    .locals 1

    if-eqz p0, :cond_0

    :try_start_0
    invoke-interface {p0}, Ljava/io/Closeable;->close()V
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    :cond_0
    return-void

    :catch_0
    move-exception v0
    return-void
.end method

.method public static copyFile(Ljava/lang/String;Ljava/lang/String;)V
    .locals 6

    const/4 v0, 0x0

    const/4 v1, 0x0

    :try_start_0
    new-instance v2, Ljava/io/FileInputStream;
    invoke-direct {v2, p0}, Ljava/io/FileInputStream;-><init>(Ljava/lang/String;)V
    move-object v0, v2

    new-instance v2, Ljava/io/FileOutputStream;
    invoke-direct {v2, p1}, Ljava/io/FileOutputStream;-><init>(Ljava/lang/String;)V
    move-object v1, v2

    const/16 v2, 0x2000
    new-array v2, v2, [B

    :goto_0
    invoke-virtual {v0, v2}, Ljava/io/FileInputStream;->read([B)I
    move-result v3

    if-lez v3, :cond_0

    const/4 v4, 0x0
    invoke-virtual {v1, v2, v4, v3}, Ljava/io/FileOutputStream;->write([BII)V

    goto :goto_0

    :cond_0
    invoke-virtual {v1}, Ljava/io/FileOutputStream;->flush()V
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    invoke-static {v0}, Lcom/perm/kate/db/KateDbMaintenance;->closeQuietly(Ljava/io/Closeable;)V
    invoke-static {v1}, Lcom/perm/kate/db/KateDbMaintenance;->closeQuietly(Ljava/io/Closeable;)V

    return-void

    :catch_0
    move-exception v5
    invoke-static {v0}, Lcom/perm/kate/db/KateDbMaintenance;->closeQuietly(Ljava/io/Closeable;)V
    invoke-static {v1}, Lcom/perm/kate/db/KateDbMaintenance;->closeQuietly(Ljava/io/Closeable;)V
    invoke-static {v5}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method

.method private static deleteFile(Ljava/lang/String;)V
    .locals 1

    :try_start_0
    new-instance v0, Ljava/io/File;
    invoke-direct {v0, p0}, Ljava/io/File;-><init>(Ljava/lang/String;)V
    invoke-virtual {v0}, Ljava/io/File;->delete()Z
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    return-void

    :catch_0
    move-exception v0
    invoke-static {v0}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method

.method public static onCorrupt(Landroid/database/sqlite/SQLiteDatabase;)V
    .locals 3

    const/4 v0, 0x0

    :try_start_0
    invoke-virtual {p0}, Landroid/database/sqlite/SQLiteDatabase;->getPath()Ljava/lang/String;
    move-result-object v0

    const-string v1, ".corrupt"
    invoke-static {p0, v1}, Lcom/perm/kate/db/KateDbMaintenance;->backup(Landroid/database/sqlite/SQLiteDatabase;Ljava/lang/String;)V
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    :goto_0
    if-eqz v0, :cond_0

    invoke-static {v0}, Lcom/perm/kate/db/KateDbMaintenance;->deleteFile(Ljava/lang/String;)V

    new-instance v1, Ljava/lang/StringBuilder;
    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V
    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v1
    const-string v2, "-wal"
    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v1
    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;
    move-result-object v1
    invoke-static {v1}, Lcom/perm/kate/db/KateDbMaintenance;->deleteFile(Ljava/lang/String;)V

    new-instance v1, Ljava/lang/StringBuilder;
    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V
    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v1
    const-string v2, "-shm"
    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    move-result-object v1
    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;
    move-result-object v1
    invoke-static {v1}, Lcom/perm/kate/db/KateDbMaintenance;->deleteFile(Ljava/lang/String;)V

    :cond_0
    return-void

    :catch_0
    move-exception v1
    invoke-static {v1}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    goto :goto_0
.end method
SMALI

# --- 2) KateDbErrorHandler ----------------------------------------------------
cat > "$D/KateDbErrorHandler.smali" <<'SMALI'
.class public final Lcom/perm/kate/db/KateDbErrorHandler;
.super Ljava/lang/Object;
.source "KateDbErrorHandler.java"

# interfaces
.implements Landroid/database/sqlite/DatabaseErrorHandler;


# direct methods
.method public constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method


# virtual methods
.method public onCorruption(Landroid/database/sqlite/SQLiteDatabase;)V
    .locals 0

    invoke-static {p1}, Lcom/perm/kate/db/KateDbMaintenance;->onCorrupt(Landroid/database/sqlite/SQLiteDatabase;)V

    return-void
.end method
SMALI

# --- 3) DataHelper: synchronous=NORMAL + checkIntegrity в open() -------------
python3 - "$D/DataHelper.smali" <<'EOF'
import sys

f = sys.argv[1]
s = open(f, encoding="utf-8").read()

changed = False

if 'const-string v0, "PRAGMA synchronous=OFF"' in s:
    s = s.replace('const-string v0, "PRAGMA synchronous=OFF"',
                  'const-string v0, "PRAGMA synchronous=NORMAL"', 1)
    changed = True

anchor = """    .line 1704
    invoke-virtual {v0, v1}, Lcom/perm/kate/db/DataHelper$OpenHelper;->setWriteAheadLoggingEnabledWithReflection(Z)V

    return-void
.end method"""

repl = """    .line 1704
    invoke-virtual {v0, v1}, Lcom/perm/kate/db/DataHelper$OpenHelper;->setWriteAheadLoggingEnabledWithReflection(Z)V

    # f70_db_reliability: integrity_check не чаще раза в сутки
    iget-object v1, p0, Lcom/perm/kate/db/DataHelper;->mCtx:Landroid/content/Context;
    invoke-static {v1, v0}, Lcom/perm/kate/db/KateDbMaintenance;->checkIntegrity(Landroid/content/Context;Landroid/database/sqlite/SQLiteOpenHelper;)V

    return-void
.end method"""

if "f70_db_reliability: integrity_check" not in s:
    assert s.count(anchor) == 1, "f70: open() не найден однозначно"
    s = s.replace(anchor, repl, 1)
    changed = True

open(f, "w", encoding="utf-8").write(s)
print("f70: DataHelper обновлён" if changed else "f70: DataHelper уже обновлён")
EOF

# --- 4) OpenHelper: обработчик, бэкап перед recreateAll -----------------------
python3 - "$D/DataHelper\$OpenHelper.smali" <<'EOF'
import sys

f = sys.argv[1]
s = open(f, encoding="utf-8").read()

old_ctor = """    const/4 v0, 0x0

    const/16 v1, 0xb8

    .line 663
    const-string v2, "kate.db"

    invoke-direct {p0, p1, v2, v0, v1}, Landroid/database/sqlite/SQLiteOpenHelper;-><init>(Landroid/content/Context;Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;I)V"""

new_ctor = """    # f70_db_reliability: свой обработчик повреждения БД
    move-object v0, p0
    move-object v1, p1

    new-instance v5, Lcom/perm/kate/db/KateDbErrorHandler;
    invoke-direct {v5}, Lcom/perm/kate/db/KateDbErrorHandler;-><init>()V

    const/4 v3, 0x0

    const/16 v4, 0xb8

    const-string v2, "kate.db"

    invoke-direct/range {v0 .. v5}, Landroid/database/sqlite/SQLiteOpenHelper;-><init>(Landroid/content/Context;Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;ILandroid/database/sqlite/DatabaseErrorHandler;)V"""

if "KateDbErrorHandler" not in s:
    assert s.count(old_ctor) == 1, "f70: конструктор OpenHelper не найден однозначно"
    s = s.replace(old_ctor, new_ctor, 1)
    s = s.replace(""".method public constructor <init>(Landroid/content/Context;)V
    .locals 3""", """.method public constructor <init>(Landroid/content/Context;)V
    .locals 6""", 1)

old_recreate = """    invoke-virtual {p0, p1}, Lcom/perm/kate/db/DataHelper$OpenHelper;->recreateAll(Landroid/database/sqlite/SQLiteDatabase;)V"""

new_recreate = """    # f70_db_reliability: копия БД перед разрушительной миграцией
    invoke-static {p1}, Lcom/perm/kate/db/KateDbMaintenance;->backupBeforeRecreate(Landroid/database/sqlite/SQLiteDatabase;)V

    invoke-virtual {p0, p1}, Lcom/perm/kate/db/DataHelper$OpenHelper;->recreateAll(Landroid/database/sqlite/SQLiteDatabase;)V"""

if "backupBeforeRecreate" not in s:
    assert s.count(old_recreate) == 2, "f70: вызовы recreateAll не найдены (ожидалось 2)"
    s = s.replace(old_recreate, new_recreate)

open(f, "w", encoding="utf-8").write(s)
print("f70: OpenHelper обновлён")
EOF

echo "f70: готово"
