#!/bin/sh
# патч f85 (2026-12-07): cookie через CookieManager (T19, находка S-15).
#
# Проблема:
#   WebChannel.cookies() читает SQLite-базу Chromium напрямую
#   (dataDir/app_webview/Default/Cookies) и достаёт значения из таблицы
#   cookies. Chromium может держать базу под lock или шифровать значения;
#   чтение чужих cookie по пути НЕ выполняется, но сам способ хрупок.
#
# Что делает патч (идемпотентно):
#   * сначала пробует android.webkit.CookieManager.getCookie() для
#     https://vk.ru и https://login.vk.ru (как в исходном SQL: %.vk.ru и
#     %.login.vk.ru), склеивает непустые значения;
#   * если CookieManager недоступен/пуст/бросил исключение — падает в
#     прежний SQLite-путь без изменений;
#   * старый путь уже ловит Throwable, поэтому SQLiteException и
#     SecurityException не роняют минт.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

p = "decode/smali/com/perm/kate/api/WebChannel.smali"
MARK = "f85_cookie_manager"

with open(p, encoding="utf-8") as f:
    s = f.read()

if MARK not in s:
    old = '''.method private static cookies()Ljava/lang/String;
    .locals 8

    :try_db_0
'''
    new = '''.method private static cookies()Ljava/lang/String;
    .locals 8

    # f85_cookie_manager: сначала штатный CookieManager, без чтения БД
    :try_cm
    invoke-static {}, Landroid/webkit/CookieManager;->getInstance()Landroid/webkit/CookieManager;

    move-result-object v0

    # f85: CookieManager недоступен -> чтение из БД
    if-eqz v0, :try_db_0

    const-string v1, "https://vk.ru"

    invoke-virtual {v0, v1}, Landroid/webkit/CookieManager;->getCookie(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    const-string v2, "https://login.vk.ru"

    invoke-virtual {v0, v2}, Landroid/webkit/CookieManager;->getCookie(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    new-instance v3, Ljava/lang/StringBuilder;

    invoke-direct {v3}, Ljava/lang/StringBuilder;-><init>()V

    if-eqz v1, :f85_after1

    invoke-virtual {v3, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    :f85_after1
    if-eqz v2, :f85_after2

    invoke-virtual {v3}, Ljava/lang/StringBuilder;->length()I

    move-result v4

    if-lez v4, :f85_append2

    const-string v0, "; "

    invoke-virtual {v3, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    :f85_append2
    invoke-virtual {v3, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    :f85_after2
    invoke-virtual {v3}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    invoke-virtual {v0}, Ljava/lang/String;->length()I

    move-result v1

    # f85: пустой результат CookieManager -> fallback на SQLite;
    # if-gtz уводил бы в БД при непустых cookie (инверсия).
    if-lez v1, :try_db_0
    :try_cm_end
    .catch Ljava/lang/Throwable; {:try_cm .. :try_cm_end} :try_db_0

    return-object v0

    :try_db_0
'''
    assert s.count(old) == 1, "f85: cookies() — шаблон не найден"
    s = s.replace(old, new, 1)
    print("f85: cookies() — CookieManager с fallback на SQLite")
else:
    print("f85: cookies() — уже применён")

with open(p, "w", encoding="utf-8") as f:
    f.write(s)

print("f85: готово")
PYEOF
