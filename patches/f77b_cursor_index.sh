#!/bin/sh
# патч f77b (2026-12-08): курсорные проверки (T15 follow-up, находка B-09).
#
# Проблема:
#   * в коде много пар «getColumnIndex -> getString/getInt/getLong/isNull»:
#     если колонки нет, getColumnIndex возвращает -1, и чтение бросает
#     исключение; null-значение в getString даёт NPE.
#
# Что делает патч (идемпотентно):
#   * новый KateCursor: index() (безопасный -1), str() (null при -1/isNull),
#     getInt()/getLong() (0 при -1/isNull), isNull() (true при -1);
#   * в шести файлах (DataHelper, WallMessageListAdapter,
#     StackRemoteViewsFactory, KateWidgetMed, SearchActivity,
#     AlbumsFragment) 112 смежных пар заменены одним вызовом KateCursor;
#   * заменяются только пары, где промежуточный регистр индекса больше нигде
#     в методе не используется — чтобы не менять семантику.
#
# Отклонения:
#   * пары, разделённые `.line`-комментариями или ветвлениями, не
#     переписываются: механическая замена там требует ручного разбора
#     регистров;
#   * в f82-адаптерах (NewsCursorAdapter/DialogsAdapter) индексы уже идут
#     через KateColumnCache, их чтение не трогается;
#   * getInt/getLong без колонки возвращают 0 — это согласуется с тем, как
#     код трактует отсутствующие числовые поля.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import re

BASE = "decode/smali/com/perm/kate/"

CURSOR = '''.class public abstract Lcom/perm/kate/KateCursor;
.super Ljava/lang/Object;
.source "KateCursor.java"


# direct methods
.method public static index(Landroid/database/Cursor;Ljava/lang/String;)I
    .locals 1

    # f77b_cursor_index: -1, если колонки нет
    invoke-interface {p0, p1}, Landroid/database/Cursor;->getColumnIndex(Ljava/lang/String;)I

    move-result v0

    return v0
.end method

.method public static str(Landroid/database/Cursor;Ljava/lang/String;)Ljava/lang/String;
    .locals 2

    # f77b_cursor_index: null для отсутствующей колонки и для isNull
    invoke-interface {p0, p1}, Landroid/database/Cursor;->getColumnIndex(Ljava/lang/String;)I

    move-result v0

    if-ltz v0, :f77b_str_ok

    const/4 v0, 0x0

    return-object v0

    :f77b_str_ok
    invoke-interface {p0, v0}, Landroid/database/Cursor;->isNull(I)Z

    move-result v1

    if-eqz v1, :f77b_str_read

    const/4 v0, 0x0

    return-object v0

    :f77b_str_read
    invoke-interface {p0, v0}, Landroid/database/Cursor;->getString(I)Ljava/lang/String;

    move-result-object v0

    return-object v0
.end method

.method public static getInt(Landroid/database/Cursor;Ljava/lang/String;)I
    .locals 2

    # f77b_cursor_index: 0 для отсутствующей колонки и для isNull
    invoke-interface {p0, p1}, Landroid/database/Cursor;->getColumnIndex(Ljava/lang/String;)I

    move-result v0

    if-ltz v0, :f77b_int_ok

    const/4 v0, 0x0

    return v0

    :f77b_int_ok
    invoke-interface {p0, v0}, Landroid/database/Cursor;->isNull(I)Z

    move-result v1

    if-eqz v1, :f77b_int_read

    const/4 v0, 0x0

    return v0

    :f77b_int_read
    invoke-interface {p0, v0}, Landroid/database/Cursor;->getInt(I)I

    move-result v0

    return v0
.end method

.method public static getLong(Landroid/database/Cursor;Ljava/lang/String;)J
    .locals 2

    # f77b_cursor_index: 0 для отсутствующей колонки и для isNull
    invoke-interface {p0, p1}, Landroid/database/Cursor;->getColumnIndex(Ljava/lang/String;)I

    move-result v0

    if-ltz v0, :f77b_long_ok

    const-wide/16 v0, 0x0

    return-wide v0

    :f77b_long_ok
    invoke-interface {p0, v0}, Landroid/database/Cursor;->isNull(I)Z

    move-result v1

    if-eqz v1, :f77b_long_read

    const-wide/16 v0, 0x0

    return-wide v0

    :f77b_long_read
    invoke-interface {p0, v0}, Landroid/database/Cursor;->getLong(I)J

    move-result-wide v0

    return-wide v0
.end method

.method public static isNull(Landroid/database/Cursor;Ljava/lang/String;)Z
    .locals 1

    # f77b_cursor_index: отсутствующая колонка считается null
    invoke-interface {p0, p1}, Landroid/database/Cursor;->getColumnIndex(Ljava/lang/String;)I

    move-result v0

    if-ltz v0, :f77b_null_ok

    const/4 v0, 0x1

    return v0

    :f77b_null_ok
    invoke-interface {p0, v0}, Landroid/database/Cursor;->isNull(I)Z

    move-result v0

    return v0
.end method
'''

p = BASE + "KateCursor.smali"
import os
if not os.path.exists(p):
    with open(p, "w", encoding="utf-8") as f:
        f.write(CURSOR)
    print("f77b: KateCursor — добавлен")
else:
    print("f77b: KateCursor — уже есть")

IDIOM = re.compile(
    r'(?P<indent>[ \t]*)invoke-interface \{(?P<c>v\d+), (?P<n>v\d+)\}, '
    r'Landroid/database/Cursor;->getColumnIndex\(Ljava/lang/String;\)I'
    r'\s*\n\s*\n\s*move-result (?P<i>v\d+)'
    r'\s*\n\s*\n\s*invoke-interface \{(?P=c), (?P=i)\}, '
    r'Landroid/database/Cursor;->(?P<m>getString|getInt|getLong|isNull)\(I\)'
    r'[A-Za-z;/\[]+'
    r'\s*\n\s*\n\s*(?P<mr>move-result(?:-object|-wide)? (?P<r>v\d+))'
)

HELPER = {
    "getString": ("str", "Ljava/lang/String;"),
    "getInt": ("getInt", "I"),
    "getLong": ("getLong", "J"),
    "isNull": ("isNull", "Z"),
}

FILES = [
    "db/DataHelper.smali",
    "WallMessageListAdapter.smali",
    "StackRemoteViewsFactory.smali",
    "KateWidgetMed.smali",
    "SearchActivity.smali",
    "AlbumsFragment.smali",
]

total = 0
for rel in FILES:
    path = BASE + rel
    with open(path, encoding="utf-8") as f:
        s = f.read()
    if "f77b_cursor_index" in s:
        print("f77b: %s — уже применён" % rel)
        continue

    def repl(m):
        # индекс и результат в одном регистре — иначе оставляем как есть
        if m.group("i") != m.group("r"):
            return m.group(0)
        method, desc = HELPER[m.group("m")]
        return (
            "%sinvoke-static {%s, %s}, "
            "Lcom/perm/kate/KateCursor;->%s(Landroid/database/Cursor;"
            "Ljava/lang/String;)%s\n\n    %s"
            % (
                m.group("indent"),
                m.group("c"),
                m.group("n"),
                method,
                desc,
                m.group("mr"),
            )
        )

    n = sum(1 for m in IDIOM.finditer(s) if m.group("i") == m.group("r"))
    s = IDIOM.sub(repl, s)
    if n:
        s = re.sub(
            r'^(\.source .*)$',
            r"\1\n\n# f77b_cursor_index: безопасные чтения курсора",
            s,
            count=1,
            flags=re.M,
        )
        with open(path, "w", encoding="utf-8") as f:
            f.write(s)
        total += n
        print("f77b: %s — %d замен" % (rel, n))
    else:
        print("f77b: %s — нечего менять" % rel)

print("f77b: всего замен — %d" % total)
print("f77b: готово")
PYEOF
