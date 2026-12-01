#!/bin/sh
# патч f63 (2026-12-01): обновление переписки при каждом открытии окна.
#
# Симптом: при входе в переписку в ленте видны сообщения, которых там быть не
# должно; кнопка «Обновить» в шапке (MessageThreadFragment.onRefreshButton →
# refreshInThread(0)) приводит ленту в порядок.
#
# Штатный refresh (session.getMessagesThread → messages.getHistory) после ответа
# делает recreateMessages(uid, chat_id, ...): DELETE всего треда + INSERT заново
# с сервера, дальше requeryOnUiThread. То есть ручное обновление не «дополняет»
# кэш, а полностью перезаписывает тред — поэтому любой мусор в кэше исчезает.
#
# В onCreate у этого обновления стоит троттлинг:
#   if (MessageRefreshDates.shouldRefresh(thread_id)) refreshInThread(unread);
# shouldRefresh возвращает false, если тред обновляли меньше 37 минут назад
# (0x21dfe0 мс). Пока троттлинг активен, окно открывается строго из кэша, и
# исправить его можно только вручную.
#
# Патч снимает троттлинг: refreshInThread(unread_count) вызывается при каждом
# создании фрагмента переписки, до первого requery в onStart. Сетевой запрос
# стартует первым, кэш показывается параллельно и заменяется ответом сервера.
#
# Что НЕ меняется:
#   * onStart по-прежнему делает requeryOnUiThread (офлайн-режим работает);
#   * восстановление активности после смерти процесса (savedInstanceState != null)
#     не трогаем — фрагмент восстанавливается со своими аргументами;
#   * MessageRefreshDates и LongPoll не меняются; при возврате в приложение
#     LongPoll по-прежнему сбрасывает карту времён.
#
# Цена: один messages.getHistory на каждое открытие переписки вместо одного
# раза в 37 минут. При быстром листании диалогов это несколько запросов подряд;
# штатный f57_flood_backoff продолжает работать.
K="$(dirname "$0")/../"
cd "$K" || exit 1

F=decode/smali/com/perm/kate/MessageThreadFragment.smali

python3 - "$F" <<'EOF'
import sys

f = sys.argv[1]
s = open(f).read()

if "f63_force_refresh" in s:
    print("f63: MessageThreadFragment уже пропатчен")
    sys.exit(0)

# onCreate, ветка savedInstanceState == null:
#   if (MessageRefreshDates.shouldRefresh(thread_id)) refreshInThread(unread_count)
# move-result p1 потребляется только этим if-eqz; p1 дальше перезаписывается.
# Меняем ровно одну инструкцию (тот же размер кода), вызов shouldRefresh
# оставляем — он безвреден.
anchor = """    invoke-static {v4, v5}, Lcom/perm/utils/MessageRefreshDates;->shouldRefresh(J)Z

    move-result p1

    if-eqz p1, :cond_1
"""

inject = """    invoke-static {v4, v5}, Lcom/perm/utils/MessageRefreshDates;->shouldRefresh(J)Z

    # f63_force_refresh: всегда обновляем тред при открытии переписки
    const/4 p1, 0x1

    if-eqz p1, :cond_1
"""

assert s.count(anchor) == 1, "f63: ветка shouldRefresh не найдена однозначно"
s = s.replace(anchor, inject, 1)

open(f, "w").write(s)
print("f63 MessageThreadFragment: refreshInThread при каждом открытии переписки")
EOF
