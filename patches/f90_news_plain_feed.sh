#!/bin/sh
# патч f90 (2026-12-14): «Все» — обычная лента постов.
#
# Найдено на устройстве после v133.32: в конце ленты «Все» появлялся блок
# «новостей друзей с музыкой», а новые страницы постов вставали не в конец.
#
# Причины:
#   1. f60/f68b подмешивают в «Все» отдельную audio-ленту друзей вторым
#      запросом newsfeed.get (filters=audio,ads_post, source_ids=friends,
#      following). У постов и треков разные курсоры и разная плотность:
#      постов ~80 за двое суток, треков ~13 за девять дней. Все треки старше
#      последнего загруженного поста, поэтому они уезжают сплошным блоком
#      в конец ленты.
#   2. f60 заменил сортировку ленты на `order by n.date desc`. VK отдаёт
#      ленту ранжированной: вторая страница приходит с датами внутри
#      диапазона первой (проверено по БД: 81 пост, дублей нет, диапазоны
#      перекрываются). При сортировке по дате новые страницы вставляются
#      в середину уже показанного, а не продолжают ленту.
#
# Что делает патч:
#   1. NewsFragment$2.ready и NewsFragment$5.ready: проверка вкладки перед
#      подмешиванием audio получает filterId=1, то есть блок audio всегда
#      пропускается. Сама лента постов не меняется; audio остаётся во
#      вкладках «Друзья» и «Аудио», где его отдаёт сам VK.
#   2. DataHelper.fetchNews: сортировка снова `order by n._id` — порядок
#      выдачи VK и вставки, страницы добавляются в конец.
#
# Что НЕ меняется: схема БД, фильтр f59 (`audio` в filters), формат id,
# подпись, сетевые запросы основной ленты.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
import sys

MARK = "f90_plain_feed"

# 1. Пропуск audio-слияния при refresh (f60).
p = "decode/smali/com/perm/kate/NewsFragment$2.smali"
s = open(p, encoding="utf-8").read()
if MARK + "_refresh" in s:
    print("f90: NewsFragment$2: уже пропатчен")
else:
    old = """    move-result v1

    if-nez v1, :cond_f60_skip
"""
    new = """    # f90_plain_feed_refresh: audio-лента в «Все» не подмешивается
    goto :cond_f60_skip
"""
    if s.count(old) != 1:
        print("f90: NewsFragment$2: якорь не найден однозначно (%d)" % s.count(old))
        sys.exit(1)
    open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
    print("f90: NewsFragment$2: audio при refresh отключён")

# 2. Пропуск audio-слияния при loadMore (f68b).
p = "decode/smali/com/perm/kate/NewsFragment$5.smali"
s = open(p, encoding="utf-8").read()
if MARK + "_loadmore" in s:
    print("f90: NewsFragment$5: уже пропатчен")
else:
    old = """    move-result v6

    if-nez v6, :f68b_load_skip
"""
    new = """    # f90_plain_feed_loadmore: audio-лента в «Все» не подмешивается
    goto :f68b_load_skip
"""
    if s.count(old) != 1:
        print("f90: NewsFragment$5: якорь не найден однозначно (%d)" % s.count(old))
        sys.exit(1)
    open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
    print("f90: NewsFragment$5: audio при loadMore отключён")

# 3. Порядок ленты — как отдал VK (порядок вставки), а не по дате.
p = "decode/smali/com/perm/kate/db/DataHelper.smali"
s = open(p, encoding="utf-8").read()
old = "AND (n.type IS NULL OR n.type <> 'ads') order by n.date desc, n._id desc\""
new = "AND (n.type IS NULL OR n.type <> 'ads') order by n._id\""
if new in s:
    print("f90: DataHelper: сортировка уже исправлена")
else:
    if s.count(old) != 1:
        print("f90: DataHelper: запрос ленты не найден однозначно (%d)" % s.count(old))
        sys.exit(1)
    open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
    print("f90: DataHelper: порядок выдачи VK (order by n._id)")

# 4. Фильтр «Все» без audio: VK отдаёт треки в основной ленте, если
#    в filters есть audio (f59). Оставляем audio только для «Друзей» (-1).
p = "decode/smali/com/perm/kate/NewsFragment.smali"
s = open(p, encoding="utf-8").read()
if MARK + "_filter" in s:
    print("f90: NewsFragment: фильтр уже исправлен")
else:
    head = "    # f59_news_audio: audio в основной ленте\n"
    tail = "    const/4 v0, -0x6\n"
    i = s.find(head)
    j = s.find(tail, i)
    if i < 0 or j < 0:
        print("f90: NewsFragment: блок f59 не найден")
        sys.exit(1)
    block = s[i + len(head):j]
    inject = (head +
              "    # f90_plain_feed_filter: audio только во вкладке «Друзья»\n"
              "    # p1 == 0 — «Все»; VK иначе подмешивает треки друзей в посты.\n"
              "    if-eqz p1, :f90_filter_no_audio\n\n" +
              block +
              "    :f90_filter_no_audio\n\n")
    s = s[:i] + inject + s[j:]
    open(p, "w", encoding="utf-8").write(s)
    print("f90: NewsFragment: audio исключён из фильтра «Все»")
EOF
