#!/bin/sh
# патч f83 (2026-12-08): статическое состояние (T23, находки M-07, M-08, M-09).
#
# Проблемы:
#   * статические HashMap'ы MessageThreadFragment/MessagesFragment/
#     ProfileFragment растут всю сессию и не очищаются (M-07);
#   * GroupMessagesNotification.displayed_ids растёт с каждой групповой
#     нотификацией (M-07);
#   * статические черновики вложений NewMessageActivity/WallPostActivity
#     живут после закрытия экрана и могут «протечь» в следующий пост (M-08);
#   * PlaybackService держит списки аудио и подписки экранов после остановки
#     (M-09).
#
# Что делает патч (идемпотентно):
#   * MessageThreadFragment.onDestroy / MessagesFragment.onDestroy — чистят
#     свои статические карты;
#   * ProfileFragment.onDestroy (новый) — чистит refresh_time с null-guard;
#   * GroupMessagesNotification.display — держит displayed_ids не больше 100
#     (при превышении список очищается; повторный cancel безвреден);
#   * NewMessageActivity/WallPostActivity.onDestroy (новые) — чистят
#     attachments/attachments_objects/forward_messages;
#   * PlaybackService.onDestroy — чистит audios/primary_audios/callbacks.
#
# Отклонения:
#   * NewCommentActivity.onDestroy уже чистит свои списки — не трогается;
#   * callbacks не переведены на WeakReference: список читается в 11 местах,
#     а пропавшая посреди итерации ссылка ломает цикл; очистки при
#     onDestroy достаточно, чтобы экраны не удерживались после остановки;
#   * MessageText/UserID в NewMessageActivity не чистятся: это черновик
#     текста, а не вложения, и карточка M-08 про них не говорит.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/"


def insert_after(path, anchor, text, tag):
    with open(path, encoding="utf-8") as f:
        s = f.read()
    if "f83_static_state" in s:
        return False
    assert s.count(anchor) == 1, "f83: %s — якорь не найден" % tag
    s = s.replace(anchor, anchor + text, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(s)
    return True


def append_method(path, method, tag):
    with open(path, encoding="utf-8") as f:
        s = f.read()
    if "f83_static_state" in s:
        return False
    s = s.rstrip("\n") + "\n\n" + method
    with open(path, "w", encoding="utf-8") as f:
        f.write(s)
    return True


# --- фрагменты: существующий onDestroy ------------------------------------
mtf = BASE + "MessageThreadFragment.smali"
ok = insert_after(
    mtf,
    ".method public onDestroy()V\n    .locals 2\n",
    "\n    # f83_static_state: не держим карты чатов после закрытия экрана\n"
    "    sget-object v0, Lcom/perm/kate/MessageThreadFragment;->inline_bot_buttons:Ljava/util/HashMap;\n"
    "    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V\n\n"
    "    sget-object v0, Lcom/perm/kate/MessageThreadFragment;->reactions:Ljava/util/HashMap;\n"
    "    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V\n\n"
    "    sget-object v0, Lcom/perm/kate/MessageThreadFragment;->refresh_time:Ljava/util/HashMap;\n"
    "    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V\n",
    "MessageThreadFragment",
)
print("f83: MessageThreadFragment — %s" % ("карты чистятся" if ok else "уже применён"))

msgs = BASE + "MessagesFragment.smali"
ok = insert_after(
    msgs,
    ".method public onDestroy()V\n    .locals 2\n",
    "\n    # f83_static_state: карта троттлинга не живёт дольше экрана\n"
    "    sget-object v0, Lcom/perm/kate/MessagesFragment;->refresh_time:Ljava/util/HashMap;\n"
    "    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V\n",
    "MessagesFragment",
)
print("f83: MessagesFragment — %s" % ("карта чистится" if ok else "уже применён"))

prof = BASE + "ProfileFragment.smali"
ok = append_method(
    prof,
    """.method public onDestroy()V
    .locals 1

    # f83_static_state: refresh_time может быть ещё null
    sget-object v0, Lcom/perm/kate/ProfileFragment;->refresh_time:Ljava/util/HashMap;

    if-eqz v0, :f83_pf_done

    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V

    :f83_pf_done
    invoke-super {p0}, Lcom/perm/kate/BaseFragment;->onDestroy()V

    return-void
.end method
""",
    "ProfileFragment",
)
print("f83: ProfileFragment — %s" % ("onDestroy добавлен" if ok else "уже применён"))

# --- GroupMessagesNotification: предел displayed_ids ----------------------
p = BASE + "notifications/GroupMessagesNotification.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f83_static_state" not in s:
    old = """    .line 81
    sget-object p0, Lcom/perm/kate/notifications/GroupMessagesNotification;->displayed_ids:Ljava/util/ArrayList;

    invoke-static {p3}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object p1

    invoke-virtual {p0, p1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    return-void
"""
    new = """    .line 81
    sget-object p0, Lcom/perm/kate/notifications/GroupMessagesNotification;->displayed_ids:Ljava/util/ArrayList;

    invoke-static {p3}, Ljava/lang/Integer;->valueOf(I)Ljava/lang/Integer;

    move-result-object p1

    invoke-virtual {p0, p1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    # f83_static_state: не даём списку расти без предела;
    # переполнение снимаем по одному (самые старые), как общая чистка
    invoke-virtual {p0}, Ljava/util/ArrayList;->size()I

    move-result v0

    const/16 v4, 0x64

    if-le v0, v4, :f83_gmn_ok

    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    const-string v1, "notification"

    invoke-virtual {v0, v1}, Landroid/app/Application;->getSystemService(Ljava/lang/String;)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Landroid/app/NotificationManager;

    :f83_gmn_loop
    invoke-virtual {p0}, Ljava/util/ArrayList;->size()I

    move-result v1

    if-le v1, v4, :f83_gmn_done

    const/4 v1, 0x0

    invoke-virtual {p0, v1}, Ljava/util/ArrayList;->remove(I)Ljava/lang/Object;

    move-result-object v1

    check-cast v1, Ljava/lang/Integer;

    invoke-virtual {v1}, Ljava/lang/Integer;->intValue()I

    move-result v1

    invoke-virtual {v0, v1}, Landroid/app/NotificationManager;->cancel(I)V

    goto :f83_gmn_loop

    :f83_gmn_done
    :f83_gmn_ok
    return-void
"""
    assert s.count(old) == 1, "f83: GroupMessagesNotification — шаблон не найден"
    s = s.replace(old, new, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f83: GroupMessagesNotification — предел 100")
else:
    print("f83: GroupMessagesNotification — уже применён")

# --- черновики вложений ---------------------------------------------------
nma = BASE + "NewMessageActivity.smali"
ok = append_method(
    nma,
    """.method public onDestroy()V
    .locals 1

    # f83_static_state: черновик не переезжает в следующее сообщение
    sget-object v0, Lcom/perm/kate/NewMessageActivity;->attachments:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    sget-object v0, Lcom/perm/kate/NewMessageActivity;->attachments_objects:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    sget-object v0, Lcom/perm/kate/NewMessageActivity;->forward_messages:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    invoke-super {p0}, Lcom/perm/kate/BaseActivity;->onDestroy()V

    return-void
.end method
""",
    "NewMessageActivity",
)
print("f83: NewMessageActivity — %s" % ("onDestroy добавлен" if ok else "уже применён"))

wpa = BASE + "WallPostActivity.smali"
ok = append_method(
    wpa,
    """.method public onDestroy()V
    .locals 1

    # f83_static_state: черновик не переезжает в следующий пост
    sget-object v0, Lcom/perm/kate/WallPostActivity;->attachments:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    sget-object v0, Lcom/perm/kate/WallPostActivity;->attachments_objects:Ljava/util/ArrayList;

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    invoke-super {p0}, Lcom/perm/kate/BaseActivity;->onDestroy()V

    return-void
.end method
""",
    "WallPostActivity",
)
print("f83: WallPostActivity — %s" % ("onDestroy добавлен" if ok else "уже применён"))

# --- PlaybackService: списки после остановки ------------------------------
p = BASE + "PlaybackService.smali"
with open(p, encoding="utf-8") as f:
    s = f.read()

if "f83_static_state" not in s:
    anchor = """    .line 1058
    sput-object v1, Lcom/perm/kate/PlaybackService;->service:Ljava/lang/ref/WeakReference;
"""
    add = """    # f83_static_state: после остановки сервис не держит списки и подписки
    sget-object v0, Lcom/perm/kate/PlaybackService;->audios:Ljava/util/ArrayList;

    if-eqz v0, :f83_ps_audios

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    :f83_ps_audios
    sget-object v0, Lcom/perm/kate/PlaybackService;->primary_audios:Ljava/util/ArrayList;

    if-eqz v0, :f83_ps_primary

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    :f83_ps_primary
    sget-object v0, Lcom/perm/kate/PlaybackService;->callbacks:Ljava/util/ArrayList;

    if-eqz v0, :f83_ps_callbacks

    invoke-virtual {v0}, Ljava/util/ArrayList;->clear()V

    :f83_ps_callbacks
"""
    assert s.count(anchor) == 1, "f83: PlaybackService — якорь не найден"
    s = s.replace(anchor, add + "\n" + anchor, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f83: PlaybackService — списки чистятся")
else:
    print("f83: PlaybackService — уже применён")

print("f83: готово")
PYEOF
