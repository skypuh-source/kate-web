#!/bin/sh
# патч f75 (2026-12-06): проверка целостности и подписи APK при обновлении
# (T12, находка S-03).
#
# Проблема: обновление скачивалось с GitHub и сразу предлагалось к установке.
# Ни хэш, ни подпись не проверялись: компрометация аккаунта/релиза или
# подмена файла в кэше DownloadManager давала установку произвольного APK.
#
# Что делает патч (идемпотентно):
#   * новый класс KateUpdateVerifier:
#       - remember(Context, JSONObject) — сохраняет sha256/size из version.json
#         в SharedPreferences (или стирает их, если хэша нет);
#       - verify(Context, uri) — размер, SHA-256, имя пакета, versionCode и
#         подпись APK; при несовпадении удаляет файл, при любой ошибке
#         возвращает false и не роняет приложение;
#       - reject(Context) — сообщение пользователю;
#   * UpdateChecker.check запоминает хэш сразу после разбора version.json;
#   * DownloadManagerUpdateHelper.startInstallation перед ACTION_VIEW
#     вызывает verify и при отказе установку не запускает;
#   * .github/workflows/release.yml кладёт sha256 и size в version.json.
#
# Штатный сценарий не меняется: проверенный APK устанавливается как раньше.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

BASE = "decode/smali/com/perm/utils/"
MARK = "f75_update_integrity"

verifier = r'''.class public final Lcom/perm/utils/KateUpdateVerifier;
.super Ljava/lang/Object;
.source "KateUpdateVerifier.java"


# direct methods
.method public constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method

.method private static copy(Ljava/io/InputStream;Ljava/io/File;)Z
    .locals 4

    # f75_update_integrity: content:// -> приватный кэш
    :try_start_0
    new-instance v0, Ljava/io/FileOutputStream;

    invoke-direct {v0, p1}, Ljava/io/FileOutputStream;-><init>(Ljava/io/File;)V

    const/16 v1, 0x2000

    new-array v1, v1, [B

    :goto_0
    invoke-virtual {p0, v1}, Ljava/io/InputStream;->read([B)I

    move-result v2

    const/4 v3, -0x1

    if-ne v2, v3, :cond_0

    invoke-virtual {v0}, Ljava/io/OutputStream;->close()V

    invoke-virtual {p0}, Ljava/io/InputStream;->close()V

    const/4 v0, 0x1

    return v0

    :cond_0
    const/4 v3, 0x0

    invoke-virtual {v0, v1, v3, v2}, Ljava/io/OutputStream;->write([BII)V

    goto :goto_0
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    :catchall_0
    move-exception v0

    const/4 v0, 0x0

    return v0
.end method

.method private static failDelete(Ljava/lang/String;Ljava/lang/String;)Z
    .locals 2

    # f75_update_integrity: несовпадение — удалить скачанный файл
    invoke-static {p1}, Lcom/perm/utils/KateUpdateVerifier;->log(Ljava/lang/String;)V

    :try_start_0
    new-instance v0, Ljava/io/File;

    invoke-direct {v0, p0}, Ljava/io/File;-><init>(Ljava/lang/String;)V

    invoke-virtual {v0}, Ljava/io/File;->delete()Z
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    :catchall_0
    const/4 v0, 0x0

    return v0
.end method

.method private static failKeep(Ljava/lang/String;)Z
    .locals 1

    invoke-static {p0}, Lcom/perm/utils/KateUpdateVerifier;->log(Ljava/lang/String;)V

    const/4 v0, 0x0

    return v0
.end method

.method private static firstSigner(Landroid/content/pm/PackageInfo;)Ljava/lang/String;
    .locals 3

    const/16 v0, 0x1c

    sget v1, Landroid/os/Build$VERSION;->SDK_INT:I

    if-lt v1, v0, :cond_0

    iget-object v0, p0, Landroid/content/pm/PackageInfo;->signingInfo:Landroid/content/pm/SigningInfo;

    if-eqz v0, :cond_fail

    invoke-virtual {v0}, Landroid/content/pm/SigningInfo;->getApkContentsSigners()[Landroid/content/pm/Signature;

    move-result-object v0

    goto :goto_0

    :cond_0
    iget-object v0, p0, Landroid/content/pm/PackageInfo;->signatures:[Landroid/content/pm/Signature;

    :goto_0
    if-eqz v0, :cond_fail

    array-length v1, v0

    # f75: пустой массив подписей -> отказ
    if-eqz v1, :cond_fail

    const/4 v1, 0x0

    aget-object v0, v0, v1

    invoke-virtual {v0}, Landroid/content/pm/Signature;->toCharsString()Ljava/lang/String;

    move-result-object v0

    return-object v0

    :cond_fail
    const/4 v0, 0x0

    return-object v0
.end method

.method private static log(Ljava/lang/String;)V
    .locals 1

    const-string v0, "Kate.UpdateVerify"

    invoke-static {v0, p0}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;)I

    return-void
.end method

.method public static reject(Landroid/content/Context;)V
    .locals 2

    # f75_update_integrity: сообщение об отказе
    const-string v0, "Обновление не прошло проверку целостности"

    const/4 v1, 0x1

    invoke-static {p0, v0, v1}, Landroid/widget/Toast;->makeText(Landroid/content/Context;Ljava/lang/CharSequence;I)Landroid/widget/Toast;

    move-result-object v0

    invoke-virtual {v0}, Landroid/widget/Toast;->show()V

    return-void
.end method

.method public static remember(Landroid/content/Context;Lorg/json/JSONObject;)V
    .locals 6

    # f75_update_integrity: запомнить sha256/size из version.json
    const-string v0, "sha256"

    invoke-virtual {p1, v0}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v0

    const-string v1, "size"

    const-wide/16 v2, 0x0

    invoke-virtual {p1, v1, v2, v3}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;J)J

    move-result-wide v1

    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v3

    invoke-interface {v3}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;

    move-result-object v3

    if-eqz v0, :cond_empty

    invoke-virtual {v0}, Ljava/lang/String;->isEmpty()Z

    move-result v4

    # f75: пустой sha -> ветка удаления (cond_empty), непустой -> сохранение
    if-eqz v4, :cond_save

    :cond_empty
    const-string v4, "update_sha256"

    invoke-interface {v3, v4}, Landroid/content/SharedPreferences$Editor;->remove(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    move-result-object v3

    const-string v4, "update_size"

    invoke-interface {v3, v4}, Landroid/content/SharedPreferences$Editor;->remove(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    move-result-object v3

    invoke-interface {v3}, Landroid/content/SharedPreferences$Editor;->apply()V

    return-void

    :cond_save
    const-string v4, "update_sha256"

    invoke-interface {v3, v4, v0}, Landroid/content/SharedPreferences$Editor;->putString(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    move-result-object v3

    const-string v4, "update_size"

    invoke-interface {v3, v4, v1, v2}, Landroid/content/SharedPreferences$Editor;->putLong(Ljava/lang/String;J)Landroid/content/SharedPreferences$Editor;

    move-result-object v3

    invoke-interface {v3}, Landroid/content/SharedPreferences$Editor;->apply()V

    return-void
.end method

.method private static sha256(Ljava/io/File;)Ljava/lang/String;
    .locals 8

    # f75_update_integrity: SHA-256 файла в hex
    :try_start_0
    const-string v0, "SHA-256"

    invoke-static {v0}, Ljava/security/MessageDigest;->getInstance(Ljava/lang/String;)Ljava/security/MessageDigest;

    move-result-object v0

    new-instance v1, Ljava/io/FileInputStream;

    invoke-direct {v1, p0}, Ljava/io/FileInputStream;-><init>(Ljava/io/File;)V

    const/16 v2, 0x2000

    new-array v2, v2, [B

    :goto_0
    invoke-virtual {v1, v2}, Ljava/io/InputStream;->read([B)I

    move-result v3

    const/4 v4, -0x1

    if-ne v3, v4, :cond_0

    invoke-virtual {v1}, Ljava/io/InputStream;->close()V

    invoke-virtual {v0}, Ljava/security/MessageDigest;->digest()[B

    move-result-object v0

    new-instance v1, Ljava/lang/StringBuilder;

    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V

    array-length v3, v0

    const/4 v4, 0x0

    :goto_1
    if-ge v4, v3, :cond_1

    aget-byte v5, v0, v4

    and-int/lit16 v5, v5, 0xff

    const/16 v6, 0x10

    # f75: ведущий "0" нужен для байтов < 0x10 (иначе хэш не совпадёт
    # с каноническим sha256 из version.json)
    if-ge v5, v6, :cond_2

    const-string v6, "0"

    invoke-virtual {v1, v6}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    :cond_2
    invoke-static {v5}, Ljava/lang/Integer;->toHexString(I)Ljava/lang/String;

    move-result-object v6

    invoke-virtual {v1, v6}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    add-int/lit8 v4, v4, 0x1

    goto :goto_1

    :cond_1
    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    return-object v0

    :cond_0
    const/4 v4, 0x0

    invoke-virtual {v0, v2, v4, v3}, Ljava/security/MessageDigest;->update([BII)V

    goto :goto_0
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    :catchall_0
    move-exception v0

    const/4 v0, 0x0

    return-object v0
.end method

.method private static signatureOk(Landroid/content/Context;Ljava/lang/String;)Z
    .locals 7

    # f75_update_integrity: подпись и versionCode против установленного APK
    :try_start_0
    invoke-virtual {p0}, Landroid/content/Context;->getPackageManager()Landroid/content/pm/PackageManager;

    move-result-object v0

    invoke-virtual {p0}, Landroid/content/Context;->getPackageName()Ljava/lang/String;

    move-result-object v1

    const/16 v2, 0x1c

    sget v3, Landroid/os/Build$VERSION;->SDK_INT:I

    if-lt v3, v2, :cond_0

    const v2, 0x8000000

    goto :goto_0

    :cond_0
    const/16 v2, 0x40

    :goto_0
    invoke-virtual {v0, p1, v2}, Landroid/content/pm/PackageManager;->getPackageArchiveInfo(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;

    move-result-object v3

    if-eqz v3, :cond_fail

    iget-object v4, v3, Landroid/content/pm/PackageInfo;->packageName:Ljava/lang/String;

    invoke-virtual {v1, v4}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v4

    if-eqz v4, :cond_fail

    invoke-virtual {v0, v1, v2}, Landroid/content/pm/PackageManager;->getPackageInfo(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;

    move-result-object v4

    if-eqz v4, :cond_fail

    iget v5, v3, Landroid/content/pm/PackageInfo;->versionCode:I

    iget v6, v4, Landroid/content/pm/PackageInfo;->versionCode:I

    if-lt v5, v6, :cond_fail

    invoke-static {v3}, Lcom/perm/utils/KateUpdateVerifier;->firstSigner(Landroid/content/pm/PackageInfo;)Ljava/lang/String;

    move-result-object v3

    invoke-static {v4}, Lcom/perm/utils/KateUpdateVerifier;->firstSigner(Landroid/content/pm/PackageInfo;)Ljava/lang/String;

    move-result-object v4

    if-eqz v3, :cond_fail

    if-eqz v4, :cond_fail

    invoke-virtual {v3, v4}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v3

    if-eqz v3, :cond_fail

    const/4 v0, 0x1

    return v0

    :cond_fail
    const/4 v0, 0x0

    return v0
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    :catchall_0
    move-exception v0

    const/4 v0, 0x0

    return v0
.end method

.method public static verify(Landroid/content/Context;Ljava/lang/String;)Z
    .locals 9

    # f75_update_integrity: размер, SHA-256, пакет, versionCode, подпись
    :try_start_0
    if-eqz p1, :cond_no_uri

    invoke-static {p1}, Landroid/net/Uri;->parse(Ljava/lang/String;)Landroid/net/Uri;

    move-result-object v0

    invoke-virtual {v0}, Landroid/net/Uri;->getScheme()Ljava/lang/String;

    move-result-object v1

    const-string v2, "file"

    invoke-virtual {v2, v1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-nez v1, :cond_content

    invoke-virtual {v0}, Landroid/net/Uri;->getPath()Ljava/lang/String;

    move-result-object v0

    goto :goto_path

    :cond_content
    invoke-virtual {p0}, Landroid/content/Context;->getContentResolver()Landroid/content/ContentResolver;

    move-result-object v1

    invoke-virtual {v1, v0}, Landroid/content/ContentResolver;->openInputStream(Landroid/net/Uri;)Ljava/io/InputStream;

    move-result-object v1

    if-eqz v1, :cond_no_stream

    new-instance v2, Ljava/io/File;

    invoke-virtual {p0}, Landroid/content/Context;->getCacheDir()Ljava/io/File;

    move-result-object v3

    const-string v4, "update-verify.apk"

    invoke-direct {v2, v3, v4}, Ljava/io/File;-><init>(Ljava/io/File;Ljava/lang/String;)V

    invoke-static {v1, v2}, Lcom/perm/utils/KateUpdateVerifier;->copy(Ljava/io/InputStream;Ljava/io/File;)Z

    move-result v3

    if-eqz v3, :cond_no_stream

    invoke-virtual {v2}, Ljava/io/File;->getAbsolutePath()Ljava/lang/String;

    move-result-object v0

    :goto_path
    if-eqz v0, :cond_no_uri

    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v1

    const-string v2, "update_sha256"

    const/4 v3, 0x0

    invoke-interface {v1, v2, v3}, Landroid/content/SharedPreferences;->getString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    if-eqz v2, :cond_no_hash

    invoke-virtual {v2}, Ljava/lang/String;->isEmpty()Z

    move-result v3

    # f75: пустой sha -> проверять нечего
    if-nez v3, :cond_no_hash

    new-instance v3, Ljava/io/File;

    invoke-direct {v3, v0}, Ljava/io/File;-><init>(Ljava/lang/String;)V

    invoke-virtual {v3}, Ljava/io/File;->exists()Z

    move-result v4

    if-eqz v4, :cond_no_file

    const-string v4, "update_size"

    const-wide/16 v5, 0x0

    invoke-interface {v1, v4, v5, v6}, Landroid/content/SharedPreferences;->getLong(Ljava/lang/String;J)J

    move-result-wide v4

    const-wide/16 v6, 0x0

    cmp-long v8, v4, v6

    if-lez v8, :cond_size_ok

    invoke-virtual {v3}, Ljava/io/File;->length()J

    move-result-wide v6

    cmp-long v8, v6, v4

    # f75: размеры не совпали -> отказ
    if-nez v8, :cond_bad_size

    :cond_size_ok
    invoke-static {v3}, Lcom/perm/utils/KateUpdateVerifier;->sha256(Ljava/io/File;)Ljava/lang/String;

    move-result-object v4

    invoke-virtual {v2, v4}, Ljava/lang/String;->equalsIgnoreCase(Ljava/lang/String;)Z

    move-result v5

    if-eqz v5, :cond_bad_hash

    invoke-static {p0, v0}, Lcom/perm/utils/KateUpdateVerifier;->signatureOk(Landroid/content/Context;Ljava/lang/String;)Z

    move-result v4

    if-eqz v4, :cond_bad_sign

    const/4 v0, 0x1

    return v0

    :cond_bad_size
    const-string v8, "size mismatch"

    invoke-static {v0, v8}, Lcom/perm/utils/KateUpdateVerifier;->failDelete(Ljava/lang/String;Ljava/lang/String;)Z

    move-result v8

    return v8

    :cond_bad_hash
    const-string v6, "sha256 mismatch"

    invoke-static {v0, v6}, Lcom/perm/utils/KateUpdateVerifier;->failDelete(Ljava/lang/String;Ljava/lang/String;)Z

    move-result v6

    return v6

    :cond_bad_sign
    const-string v5, "signature mismatch"

    invoke-static {v0, v5}, Lcom/perm/utils/KateUpdateVerifier;->failDelete(Ljava/lang/String;Ljava/lang/String;)Z

    move-result v5

    return v5

    :cond_no_file
    const-string v4, "file not found"

    invoke-static {v4}, Lcom/perm/utils/KateUpdateVerifier;->failKeep(Ljava/lang/String;)Z

    move-result v4

    return v4

    :cond_no_hash
    const-string v3, "no expected sha256"

    invoke-static {v3}, Lcom/perm/utils/KateUpdateVerifier;->failKeep(Ljava/lang/String;)Z

    move-result v3

    return v3

    :cond_no_stream
    const-string v1, "cannot read download"

    invoke-static {v1}, Lcom/perm/utils/KateUpdateVerifier;->failKeep(Ljava/lang/String;)Z

    move-result v1

    return v1

    :cond_no_uri
    const-string v0, "empty download uri"

    invoke-static {v0}, Lcom/perm/utils/KateUpdateVerifier;->failKeep(Ljava/lang/String;)Z

    move-result v0

    return v0
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    :catchall_0
    move-exception v0

    const-string v0, "verification error"

    invoke-static {v0}, Lcom/perm/utils/KateUpdateVerifier;->log(Ljava/lang/String;)V

    const/4 v0, 0x0

    return v0
.end method
'''

open(BASE + "KateUpdateVerifier.smali", "w", encoding="utf-8").write(verifier)

# --- UpdateChecker: запомнить sha256/size ------------------------------------
p = BASE + "UpdateChecker.smali"
s = open(p, encoding="utf-8").read()

if MARK not in s:
    old = '''    .line 71
    new-instance v8, Lorg/json/JSONObject;

    invoke-direct {v8, v4}, Lorg/json/JSONObject;-><init>(Ljava/lang/String;)V
'''
    new = '''    .line 71
    new-instance v8, Lorg/json/JSONObject;

    invoke-direct {v8, v4}, Lorg/json/JSONObject;-><init>(Ljava/lang/String;)V

    # f75_update_integrity: запомнить sha256/size для проверки скачанного APK
    invoke-static {p0, v8}, Lcom/perm/utils/KateUpdateVerifier;->remember(Landroid/content/Context;Lorg/json/JSONObject;)V
'''
    assert s.count(old) == 1, "f75: JSONObject в UpdateChecker не найден"
    s = s.replace(old, new, 1)
    open(p, "w", encoding="utf-8").write(s)
    print("f75: UpdateChecker запоминает sha256/size")

# --- DownloadManagerUpdateHelper: проверка перед установкой -------------------
p = BASE + "DownloadManagerUpdateHelper.smali"
s = open(p, encoding="utf-8").read()

if MARK not in s:
    old = '''    .line 89
    :cond_0
    invoke-static {p1}, Landroid/net/Uri;->parse(Ljava/lang/String;)Landroid/net/Uri;
'''
    new = '''    .line 89
    :cond_0
    # f75_update_integrity: не устанавливать непроверенный APK
    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    invoke-static {v0, p1}, Lcom/perm/utils/KateUpdateVerifier;->verify(Landroid/content/Context;Ljava/lang/String;)Z

    move-result v1

    if-nez v1, :cond_f75_verified

    invoke-static {v0}, Lcom/perm/utils/KateUpdateVerifier;->reject(Landroid/content/Context;)V

    return-void

    :cond_f75_verified
    invoke-static {p1}, Landroid/net/Uri;->parse(Ljava/lang/String;)Landroid/net/Uri;
'''
    assert s.count(old) == 1, "f75: startInstallation не найден"
    s = s.replace(old, new, 1)
    open(p, "w", encoding="utf-8").write(s)
    print("f75: startInstallation проверяет APK")

# --- CI: sha256 и size в version.json ----------------------------------------
p = ".github/workflows/release.yml"
s = open(p, encoding="utf-8").read()

if "sha256" not in s:
    old = '''          python3 - <<'PY'
          import json, os
          vn = os.environ["VN"]
          vc = int(os.environ["VC"])
          data = {
              "code": vc,
              "name": vn,
              "message": f"Обновление kate-web {vn}",
              "market": "https://github.com/skypuh-source/kate-web/releases/latest",
          }
'''
    new = '''          python3 - <<'PY'
          import json, os
          import hashlib
          vn = os.environ["VN"]
          vc = int(os.environ["VC"])
          # f75_update_integrity: хэш и размер для проверки скачанного APK
          h = hashlib.sha256()
          with open("Kate.apk", "rb") as f:
              for chunk in iter(lambda: f.read(1 << 20), b""):
                  h.update(chunk)
          data = {
              "code": vc,
              "name": vn,
              "message": f"Обновление kate-web {vn}",
              "market": "https://github.com/skypuh-source/kate-web/releases/latest",
              "sha256": h.hexdigest(),
              "size": os.path.getsize("Kate.apk"),
          }
'''
    assert s.count(old) == 1, "f75: python-блок release.yml не найден"
    s = s.replace(old, new, 1)
    open(p, "w", encoding="utf-8").write(s)
    print("f75: release.yml публикует sha256/size")

print("f75: готово")
PYEOF
