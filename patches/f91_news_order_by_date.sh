#!/bin/sh
# патч f91 (2026-12-15): лента снова по дате, музыка — только во вкладке «Аудио».
#
# f90 убрал из «Все» audio-ленту и вернул порядок выдачи VK (`order by n._id`).
# На устройстве выяснилось:
#   1. порядок `n._id` — это порядок вставки страниц, а не хронология:
#      VK отдаёт ленту ранжированной, вторая страница приходит с датами
#      внутри диапазона первой, поэтому «свежие» посты оказываются ниже
#      старых. Пользователю нужен порядок по дате.
#   2. вкладка «Аудио» (filterId=9) отдаёт `filters=audio,ads_post` сама,
#      без всякого слияния; ей нужна прежняя сортировка по дате, иначе
#      посты из выдачи (4 шт.) встают выше треков.
#
# Что делает патч:
#   * DataHelper.fetchNews снова сортирует `order by n.date desc, n._id desc`;
#   * в «Все» audio-фильтра по-прежнему нет (f90), поэтому блока музыки
#     в конце ленты не будет — он появлялся из-за подмешивания audio-ленты,
#     а не из-за сортировки;
#   * f90-отключение `f68b` для loadMore остаётся: оно касается только
#     подмешивания audio в «Все».
#
# Что НЕ меняется: схема БД, фильтр «Все» (без audio), audio во вкладках
# «Друзья»/«Аудио», подпись, сетевые запросы.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'EOF'
import sys

p = "decode/smali/com/perm/kate/db/DataHelper.smali"
s = open(p, encoding="utf-8").read()

old = "AND (n.type IS NULL OR n.type <> 'ads') order by n._id\""
new = "AND (n.type IS NULL OR n.type <> 'ads') order by n.date desc, n._id desc\""

if new in s:
    print("f91: DataHelper: сортировка по дате уже стоит")
else:
    if s.count(old) != 1:
        print("f91: DataHelper: запрос ленты не найден однозначно (%d)" % s.count(old))
        sys.exit(1)
    open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
    print("f91: DataHelper: порядок по дате (date desc, _id desc)")
EOF
