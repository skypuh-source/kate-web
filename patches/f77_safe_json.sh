#!/bin/sh
# патч f77 (2026-12-07): безопасный разбор JSON и различение
# «пусто»/«ошибка» (T15, находки B-04, B-09, B-10).
#
# Проблема: парсеры VK используют строгие getString/getLong/getJSONObject.
# Пропавшее необязательное поле приводит к JSONException; в Newsfeed.parse
# битый профиль/группа обрывает разбор всей страницы, а если все элементы
# страницы не разобрались — items остаётся пустым и лента принимает это за
# «конец страниц» (B-10).
#
# Что делает патч (идемпотентно):
#   * Newsfeed: поле parse_failed; ловим падение элемента и в конце
#     помечаем страницу как ошибочную, только если были попытки разбора,
#     но не добавилось ни одного поста;
#   * NewsFragment$5: ошибочную страницу не считаем концом ленты и не
#     трогаем from/count — просто прячем прогресс;
#   * NewsItem: optString("type"), optLong("user_id"), защита от null
#     для ads/friends/comments/likes/reposts/statistics; битый элемент
#     пропускается;
#   * Message: optLong для from_id/local_id/chat_members, безопасный
#     parseKeyboard (нет action/payload — кнопка пропускается), защита
#     поиска диалогов от null peer;
#   * LongPoll: optJSONArray("updates") — конверт без updates больше не
#     роняет весь пакет;
#   * User/Group: optLong("id") при разборе профилей/сообществ ленты.
#
# Строгие обязательные поля Message.parse(JSONArray) (mid/uid/date/body)
# оставлены как есть: их отсутствие означает невалидное сообщение, и
# per-update catch в LongPoll корректно пропускает его, не создавая строку
# с mid=0.
#
# Курсорная часть B-09 (getColumnIndex >= 0) в этот патч не входит:
# курсоры строятся собственным DataHelper с фиксированным набором колонок,
# массовая правка 300+ мест без воспроизведённого сбоя слишком рискованна.
# Вынесено в отдельный патч.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/"
MARK = "f77_safe_json"


def load(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def save(p, s):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


def sub1(s, old, new, where):
    assert s.count(old) == 1, "f77: %s — шаблон не найден или не уникален" % where
    return s.replace(old, new, 1)


# --- Newsfeed: поле parse_failed и его выставление ---------------------------
p = BASE + "api/Newsfeed.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        ".field public new_from:Ljava/lang/String;\n",
        ".field public new_from:Ljava/lang/String;\n\n.field public parse_failed:Z\n",
        "Newsfeed поле")

    # catchall_0: элемент не разобрался — запоминаем
    s = sub1(s,
        '''    invoke-static {v8, v7, v4}, Lcom/perm/utils/ErrorReporter;->report(Ljava/lang/Throwable;Ljava/lang/String;Z)V

    :cond_b
''',
        '''    invoke-static {v8, v7, v4}, Lcom/perm/utils/ErrorReporter;->report(Ljava/lang/Throwable;Ljava/lang/String;Z)V

    # f77_safe_json: был битый элемент
    const/4 v8, 0x1

    iput-boolean v8, v3, Lcom/perm/kate/api/Newsfeed;->parse_failed:Z

    :cond_b
''',
        "Newsfeed catchall")

    # :cond_c: если что-то добавилось — страница валидна
    s = sub1(s,
        '''    :cond_c
    if-eqz v1, :cond_d
''',
        '''    :cond_c
    # f77_safe_json: ошибка только если ни один пост не добавлен
    iget-object v7, v3, Lcom/perm/kate/api/Newsfeed;->items:Ljava/util/ArrayList;

    invoke-virtual {v7}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v7

    # пусто -> оставляем parse_failed как есть; непусто -> снимаем ошибку
    if-nez v7, :f77_nf_keep

    const/4 v7, 0x0

    iput-boolean v7, v3, Lcom/perm/kate/api/Newsfeed;->parse_failed:Z

    :f77_nf_keep
    if-eqz v1, :cond_d
''',
        "Newsfeed cond_c")

    save(p, s)
    print("f77: Newsfeed — parse_failed")
else:
    print("f77: Newsfeed — уже применён")


# --- NewsFragment$5: ошибочную страницу не считаем концом ленты --------------
p = BASE + "NewsFragment$5.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''    .line 479
    check-cast p1, Lcom/perm/kate/api/Newsfeed;

    .line 480
''',
        '''    .line 479
    check-cast p1, Lcom/perm/kate/api/Newsfeed;

    # f77_safe_json: битая страница — не конец ленты, from/count не трогаем
    iget-boolean v0, p1, Lcom/perm/kate/api/Newsfeed;->parse_failed:Z

    if-eqz v0, :f77_nf_ok

    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    const/4 v1, 0x0

    invoke-virtual {v0, v1}, Lcom/perm/kate/BaseFragment;->showProgressBar(Z)V

    const-string v1, "NewsFragment"

    const-string v2, "news page parse failed; ignored"

    invoke-static {v1, v2}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I

    return-void

    :f77_nf_ok
    .line 480
''',
        "NewsFragment$5 ready")
    save(p, s)
    print("f77: NewsFragment$5 — ошибка != пусто")
else:
    print("f77: NewsFragment$5 — уже применён")


# --- NewsItem: необязательные поля и защита от null -------------------------
p = BASE + "api/NewsItem.smali"
s = load(p)
if MARK not in s:
    # type
    s = sub1(s,
        '''    .line 71
    const-string v0, "type"

    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;
''',
        '''    .line 71
    const-string v0, "type"

    # f77_safe_json: без type элемент пропускается, но не роняет страницу
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;
''',
        "NewsItem type")

    # ads: массив и объект post
    s = sub1(s,
        '''    .line 80
    invoke-virtual {p0, v3}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object p0

    invoke-virtual {p0, v6}, Lorg/json/JSONArray;->getJSONObject(I)Lorg/json/JSONObject;

    move-result-object p0

    .line 82
''',
        '''    .line 80
    invoke-virtual {p0, v3}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object p0

    # f77_safe_json: битый рекламный блок -> элемент пропускается (v7 == null)
    if-eqz p0, :f77_ni_ads_null

    goto/16 :f77_ni_ads_arr

    :f77_ni_ads_null
    return-object v7

    :f77_ni_ads_arr
    invoke-virtual {p0, v6}, Lorg/json/JSONArray;->optJSONObject(I)Lorg/json/JSONObject;

    move-result-object p0

    if-eqz p0, :f77_ni_ads_null2

    goto/16 :f77_ni_ads_obj

    :f77_ni_ads_null2
    return-object v7

    :f77_ni_ads_obj
    .line 82
''',
        "NewsItem ads")

    # post/track_code: post может отсутствовать
    s = sub1(s,
        '''    .line 89
    invoke-virtual {p0, v2}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object p0

    .line 91
    const-string v0, "track_code"

    invoke-virtual {p0, v0, v7}, Lorg/json/JSONObject;->optString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;

    move-result-object v0

    iput-object v0, v1, Lcom/perm/kate/api/NewsItem;->track_code:Ljava/lang/String;

    const/4 v0, 0x1
''',
        '''    .line 89
    invoke-virtual {p0, v2}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object p0

    # f77_safe_json: нет post — track_code не нужен
    if-eqz p0, :f77_ni_post_done

    :f77_ni_post
    .line 91
    const-string v0, "track_code"

    invoke-virtual {p0, v0, v7}, Lorg/json/JSONObject;->optString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;

    move-result-object v0

    iput-object v0, v1, Lcom/perm/kate/api/NewsItem;->track_code:Ljava/lang/String;

    :f77_ni_post_done
    const/4 v0, 0x1
''',
        "NewsItem post")

    # comments/likes/reposts: has() + optJSONObject + null guard
    s = sub1(s,
        '''    if-eqz v2, :cond_7

    .line 127
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->getJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v0

    .line 128
''',
        '''    if-eqz v2, :cond_7

    .line 127
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v0

    # f77_safe_json: comments не объект
    if-eqz v0, :cond_7

    .line 128
''',
        "NewsItem comments")

    s = sub1(s,
        '''    if-eqz v2, :cond_9

    .line 137
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->getJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v0

    .line 138
''',
        '''    if-eqz v2, :cond_9

    .line 137
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v0

    # f77_safe_json: likes не объект
    if-eqz v0, :cond_9

    .line 138
''',
        "NewsItem likes")

    s = sub1(s,
        '''    if-eqz v2, :cond_b

    .line 142
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->getJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v0

    .line 143
''',
        '''    if-eqz v2, :cond_b

    .line 142
    invoke-virtual {p0, v0}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v0

    # f77_safe_json: reposts не объект
    if-eqz v0, :cond_b

    .line 143
''',
        "NewsItem reposts")

    # friends: объект и массив
    s = sub1(s,
        '''    .line 228
    invoke-virtual {p0, p1}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object p1

    .line 230
    invoke-virtual {p1, v7}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object p1
''',
        '''    .line 228
    invoke-virtual {p0, p1}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object p1

    # f77_safe_json: нет friends
    if-eqz p1, :cond_13

    :f77_ni_fr_obj
    .line 230
    invoke-virtual {p1, v7}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object p1

    # f77_safe_json: нет массива friends
    if-eqz p1, :cond_13

    :f77_ni_fr_arr
''',
        "NewsItem friends")

    # user_id в friends: необязателен
    s = sub1(s,
        '''    .line 238
    const-string v7, "user_id"

    invoke-virtual {v0, v7}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J
''',
        '''    .line 238
    const-string v7, "user_id"

    # f77_safe_json: без user_id не роняем весь пост
    invoke-virtual {v0, v7}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J
''',
        "NewsItem user_id")

    # parseStats: не-объект пропускаем
    s = sub1(s,
        '''    .line 324
    invoke-virtual {p0, v2}, Lorg/json/JSONArray;->getJSONObject(I)Lorg/json/JSONObject;

    move-result-object v3

    .line 325
''',
        '''    .line 324
    invoke-virtual {p0, v2}, Lorg/json/JSONArray;->optJSONObject(I)Lorg/json/JSONObject;

    move-result-object v3

    # f77_safe_json: битая статистика
    if-eqz v3, :f77_ni_stats_next

    :f77_ni_stats
    .line 325
''',
        "NewsItem parseStats")

    s = sub1(s,
        '''    invoke-virtual {v0, v5}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    add-int/lit8 v2, v2, 0x1

    goto :goto_0

    :cond_1
''',
        '''    invoke-virtual {v0, v5}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    :f77_ni_stats_next
    add-int/lit8 v2, v2, 0x1

    goto :goto_0

    :cond_1
''',
        "NewsItem parseStats tail")

    # parseFromSearch: post_type
    s = sub1(s,
        '''    .line 262
    const-string v1, "post_type"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;
''',
        '''    .line 262
    const-string v1, "post_type"

    # f77_safe_json: post_type необязателен
    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;
''',
        "NewsItem post_type")

    save(p, s)
    print("f77: NewsItem — безопасные поля")
else:
    print("f77: NewsItem — уже применён")


# --- Message: from_id, keyboard, chat_members, поиск -------------------------
p = BASE + "api/Message.smali"
s = load(p)
if MARK not in s:
    # from_id в parse(JSONObject)
    n = s.count("invoke-virtual {p0, v5}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J")
    assert n == 2, "f77: Message from_id — ожидалось 2 вызова, найдено %d" % n
    s = s.replace(
        "invoke-virtual {p0, v5}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J",
        "invoke-virtual {p0, v5}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J",
    )

    # chat_members
    s = sub1(s,
        '''    .line 225
    iget-object v4, p1, Lcom/perm/kate/api/Message;->chat_members:Ljava/util/ArrayList;

    invoke-virtual {v1, v3}, Lorg/json/JSONArray;->getLong(I)J
''',
        '''    .line 225
    iget-object v4, p1, Lcom/perm/kate/api/Message;->chat_members:Ljava/util/ArrayList;

    # f77_safe_json: битый id участника не роняет беседу
    invoke-virtual {v1, v3}, Lorg/json/JSONArray;->optLong(I)J
''',
        "Message chat_members")

    # keyboard: нет строки кнопок
    s = sub1(s,
        '''    .line 167
    invoke-virtual {v1, v3}, Lorg/json/JSONArray;->getJSONArray(I)Lorg/json/JSONArray;

    move-result-object v4

    .line 168
''',
        '''    .line 167
    invoke-virtual {v1, v3}, Lorg/json/JSONArray;->optJSONArray(I)Lorg/json/JSONArray;

    move-result-object v4

    # f77_safe_json: нет ряда кнопок
    if-eqz v4, :f77_kb_next_row

    :f77_kb_row
    .line 168
''',
        "Message keyboard row")

    # keyboard: нет кнопки
    s = sub1(s,
        '''    .line 170
    invoke-virtual {v4, v6}, Lorg/json/JSONArray;->getJSONObject(I)Lorg/json/JSONObject;

    move-result-object v7

    .line 171
''',
        '''    .line 170
    invoke-virtual {v4, v6}, Lorg/json/JSONArray;->optJSONObject(I)Lorg/json/JSONObject;

    move-result-object v7

    # f77_safe_json: нет кнопки
    if-eqz v7, :f77_kb_next_btn

    :f77_kb_btn
    .line 171
''',
        "Message keyboard button")

    # keyboard: нет action
    s = sub1(s,
        '''    .line 172
    const-string v9, "action"

    invoke-virtual {v7, v9}, Lorg/json/JSONObject;->getJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v9

    .line 174
''',
        '''    .line 172
    const-string v9, "action"

    invoke-virtual {v7, v9}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v9

    # f77_safe_json: битая кнопка без action
    if-eqz v9, :f77_kb_next_btn

    :f77_kb_action
    .line 174
''',
        "Message keyboard action")

    # keyboard: payload
    s = sub1(s,
        '''    .line 175
    const-string v10, "payload"

    invoke-virtual {v9, v10}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;
''',
        '''    .line 175
    const-string v10, "payload"

    # f77_safe_json: payload необязателен
    invoke-virtual {v9, v10}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;
''',
        "Message keyboard payload")

    # метки для пропуска кнопки/ряда
    s = sub1(s,
        '''    .line 179
    invoke-virtual {v5, v8}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    add-int/lit8 v6, v6, 0x1
''',
        '''    .line 179
    invoke-virtual {v5, v8}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    :f77_kb_next_btn
    add-int/lit8 v6, v6, 0x1
''',
        "Message keyboard btn tail")

    s = sub1(s,
        '''    :cond_0
    iget-object v4, v0, Lcom/perm/kate/api/BotKeyboard;->buttons:Ljava/util/ArrayList;

    invoke-virtual {v4, v5}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    add-int/lit8 v3, v3, 0x1
''',
        '''    :cond_0
    iget-object v4, v0, Lcom/perm/kate/api/BotKeyboard;->buttons:Ljava/util/ArrayList;

    invoke-virtual {v4, v5}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    :f77_kb_next_row
    add-int/lit8 v3, v3, 0x1
''',
        "Message keyboard row tail")

    # поиск диалогов: peer/type/id
    s = sub1(s,
        '''    .line 350
    const-string v7, "peer"

    invoke-virtual {v5, v7}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v7

    .line 352
    const-string v8, "type"

    invoke-virtual {v7, v8}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;
''',
        '''    .line 350
    const-string v7, "peer"

    invoke-virtual {v5, v7}, Lorg/json/JSONObject;->optJSONObject(Ljava/lang/String;)Lorg/json/JSONObject;

    move-result-object v7

    # f77_safe_json: битый элемент поиска
    if-eqz v7, :f77_sd_next

    :f77_sd_peer
    .line 352
    const-string v8, "type"

    invoke-virtual {v7, v8}, Lorg/json/JSONObject;->optString(Ljava/lang/String;)Ljava/lang/String;
''',
        "Message search peer")

    # id / local_id в поиске
    s = s.replace(
        "invoke-virtual {v7, v10}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J",
        "invoke-virtual {v7, v10}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J",
    )
    s = sub1(s,
        '''    .line 362
    const-string v9, "local_id"

    invoke-virtual {v7, v9}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J
''',
        '''    .line 362
    const-string v9, "local_id"

    # f77_safe_json: local_id необязателен
    invoke-virtual {v7, v9}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J
''',
        "Message search local_id")

    s = sub1(s,
        '''    :cond_8
    :goto_5
    add-int/lit8 v3, v3, 0x1
''',
        '''    :cond_8
    :goto_5
    :f77_sd_next
    add-int/lit8 v3, v3, 0x1
''',
        "Message search tail")

    save(p, s)
    print("f77: Message — from_id, keyboard, поиск")
else:
    print("f77: Message — уже применён")


# --- LongPoll: конверт без updates ------------------------------------------
p = BASE + "LongPoll.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''    .line 381
    :try_start_0
    const-string v0, "updates"

    move-object/from16 v2, p1

    invoke-virtual {v2, v0}, Lorg/json/JSONObject;->getJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object v3
''',
        '''    .line 381
    :try_start_0
    const-string v0, "updates"

    move-object/from16 v2, p1

    # f77_safe_json: конверт без updates — просто выходим
    invoke-virtual {v2, v0}, Lorg/json/JSONObject;->optJSONArray(Ljava/lang/String;)Lorg/json/JSONArray;

    move-result-object v3

    if-eqz v3, :f77_lp_skip

    goto/16 :f77_lp_updates

    :f77_lp_skip
    return-void

    :f77_lp_updates
''',
        "LongPoll updates")
    save(p, s)
    print("f77: LongPoll — безопасный конверт")
else:
    print("f77: LongPoll — уже применён")


# --- User/Group: id профиля/сообщества --------------------------------------
p = BASE + "api/User.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''    .line 311
    const-string v1, "id"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J
''',
        '''    .line 311
    const-string v1, "id"

    # f77_safe_json: профиль без id не роняет ленту
    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J
''',
        "User parseFromNews id")
    save(p, s)
    print("f77: User — безопасный id")
else:
    print("f77: User — уже применён")

p = BASE + "api/Group.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''    .line 68
    const-string v1, "id"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->getLong(Ljava/lang/String;)J
''',
        '''    .line 68
    const-string v1, "id"

    # f77_safe_json: сообщество без id не роняет ленту
    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->optLong(Ljava/lang/String;)J
''',
        "Group parse id")
    save(p, s)
    print("f77: Group — безопасный id")
else:
    print("f77: Group — уже применён")

print("f77: готово")
PYEOF
