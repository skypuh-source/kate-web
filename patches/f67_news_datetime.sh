#!/bin/sh
# патч f67 (2026-12-03): дата и время в каждом посте ленты новостей.
#
# Было: NewsCursorAdapter.bindView звал Helper.getAgo(context, date, true) —
# для сегодняшних постов это только время («14:32»), для прошлых дней дата и
# время («03 дек. 14:32»), для прошлых лет — с годом. То есть у сегодняшних
# записей даты не видно, и ленту нельзя прочитать как хронологию по дням.
#
# Стало: всегда дата + время, без относительных подписей:
#   * текущий год  — «03 дек. 14:32»  (Helper.sdf_date_time_no_year);
#   * прошлые годы — «03 дек. 2025 14:32» (Helper.sdf_date_time).
# Формат взят из самого приложения, чтобы не плодить новые строки/локали.
#
# Порядок ленты не меняется: fetchPostNews уже отдаёт
#   ORDER BY n.date DESC, n._id DESC
# то есть новые сверху, внутри дня — по убыванию времени. Патч только текст.
#
# Реализация: в bindView вместо вызова getAgo подставляется вызов нового
# статического метода formatNewsDate(J), который добавлен в конец класса.
# Так не трогаем перегруженный регистрами bindView (.locals 55) и не тащим
# Context — DateFormat-ы в Helper уже статические.
K="$(dirname "$0")/../"
cd "$K" || exit 1

F=decode/smali/com/perm/kate/NewsCursorAdapter.smali

python3 - "$F" <<'EOF'
import sys

f = sys.argv[1]
s = open(f).read()

if "f67_news_datetime" in s:
    print("f67: уже применён")
    sys.exit(0)

anchor = """    .line 290
    iget-object v11, v1, Lcom/perm/kate/NewsCursorAdapter;->activity:Lcom/perm/kate/BaseActivity;

    invoke-static {v11, v7, v8}, Lcom/perm/kate/Helper;->getAgo(Landroid/content/Context;J)Ljava/lang/String;

    move-result-object v11

    .line 291
    iget-object v12, v14, Lcom/perm/kate/ViewHolder;->tv_posts_news_ago:Landroid/widget/TextView;

    invoke-virtual {v12, v11}, Landroid/widget/TextView;->setText(Ljava/lang/CharSequence;)V
"""

repl = """    # f67_news_datetime: всегда дата и время, в том числе для сегодняшних постов
    invoke-static {v7, v8}, Lcom/perm/kate/NewsCursorAdapter;->formatNewsDate(J)Ljava/lang/String;

    move-result-object v11

    .line 291
    iget-object v12, v14, Lcom/perm/kate/ViewHolder;->tv_posts_news_ago:Landroid/widget/TextView;

    invoke-virtual {v12, v11}, Landroid/widget/TextView;->setText(Ljava/lang/CharSequence;)V
"""

assert s.count(anchor) == 1, "f67: блок getAgo не найден однозначно"
s = s.replace(anchor, repl, 1)

method = """
.method public static formatNewsDate(J)Ljava/lang/String;
    .locals 4

    # f67_news_datetime: секунды VK -> Date, затем дата+время
    invoke-static {p0, p1}, Lcom/perm/utils/TimeFix;->fix(J)J
    move-result-wide v0

    const-wide/16 v2, 0x3e8
    mul-long/2addr v0, v2

    new-instance v2, Ljava/util/Date;
    invoke-direct {v2, v0, v1}, Ljava/util/Date;-><init>(J)V

    invoke-static {p0, p1}, Lcom/perm/kate/Helper;->thisYear(J)Z
    move-result v0

    if-eqz v0, :cond_f67_old
    sget-object v0, Lcom/perm/kate/Helper;->sdf_date_time_no_year:Ljava/text/DateFormat;
    goto :goto_f67_fmt

    :cond_f67_old
    sget-object v0, Lcom/perm/kate/Helper;->sdf_date_time:Ljava/text/DateFormat;

    :goto_f67_fmt
    invoke-virtual {v0, v2}, Ljava/text/DateFormat;->format(Ljava/util/Date;)Ljava/lang/String;
    move-result-object v0

    return-object v0
.end method
"""

s = s.rstrip() + "\n" + method
open(f, "w").write(s)
print("f67 NewsCursorAdapter: в каждом посте дата и время")
EOF
