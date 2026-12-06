#!/bin/sh
# патч f72 (2026-12-06): снижение энергопотребления (T09, находки E-01…E-06).
#
# Что меняется:
#   1) OnlineService.schedule больше не ставит точный alarm каждые ~6 минут
#      (0x595b0 = 366000 мс). Метод только отменяет ранее запланированный
#      alarm, чтобы при обновлении с прежней версии он снялся. Отметка
#      «онлайн» в этой сборке ничего не отправляет (Online.setOnline — пустой),
#      так что поведение не меняется, а фоновые пробуждения исчезают.
#   2) UpdateService.schedule и BirthdayService.schedule переходят с точного
#      setRepeating на setInexactRepeating: система может сдвинуть запуск.
#   3) PushService.scheduleRetry использует setAndAllowWhileIdle (API 23+),
#      чтобы повтор срабатывал в Doze; на старых версиях — прежний set.
#      Верхний предел интервала (cap 3 ч) остаётся в Push.getRetryInterval.
#   4) NewsFragment.onDestroy снимает отложенное автообновление ленты
#      (NewsAutoRefresh.cancel), чтобы не держать статический pending.
#
# Не затрагивается:
#   * KeepAliveService — осознанный foreground-якорь доставки уведомлений,
#     канал уже скрыт (IMPORTANCE_NONE, f56); останавливать нельзя;
#   * wake lock'и — уже берутся с таймаутом и освобождаются во всех путях.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import sys

MARK = "f72_energy"


def read(p):
    return open(p, encoding="utf-8").read()


def write(p, s):
    open(p, "w", encoding="utf-8").write(s)


# --- 1) OnlineService: без периодического alarm ------------------------------
p = "decode/smali/com/perm/kate/OnlineService.smali"
s = read(p)

if MARK not in s:
    old = """    .line 86
    invoke-static {}, Landroid/os/SystemClock;->elapsedRealtime()J

    move-result-wide v1

    const-wide/32 v4, 0x595b0

    add-long/2addr v1, v4

    move-wide v2, v1

    const/4 v1, 0x3

    invoke-virtual/range {v0 .. v6}, Landroid/app/AlarmManager;->setRepeating(IJJLandroid/app/PendingIntent;)V
"""
    new = """    # f72_energy: периодический alarm каждые ~6 минут убран; при старте
    # снимаем ранее запланированный, дальше онлайн обновляется long-poll/пушем
    .line 86
"""
    assert s.count(old) == 1, "f72: OnlineService.setRepeating не найден однозначно"
    s = s.replace(old, new, 1)
    write(p, s)
    print("f72: OnlineService — периодический alarm убран")


# --- 2) ежедневные задачи: неточное повторение -------------------------------
for p, label in (
    ("decode/smali/com/perm/kate/UpdateService.smali", "UpdateService"),
    ("decode/smali/com/perm/kate/BirthdayService.smali", "BirthdayService"),
):
    s = read(p)
    if "setInexactRepeating" in s:
        continue
    old = "Landroid/app/AlarmManager;->setRepeating(IJJLandroid/app/PendingIntent;)V"
    new = "Landroid/app/AlarmManager;->setInexactRepeating(IJJLandroid/app/PendingIntent;)V"
    assert s.count(old) == 1, "f72: %s.setRepeating не найден однозначно" % label
    s = s.replace(old, new, 1)
    write(p, s)
    print("f72: %s — setInexactRepeating" % label)


# --- 3) повтор push: срабатывание в Doze -------------------------------------
p = "decode/smali/com/perm/kate/push/PushService.smali"
s = read(p)

if MARK not in s:
    old_locals = """.method public static scheduleRetry(Landroid/content/Context;)V
    .locals 5
"""
    new_locals = """.method public static scheduleRetry(Landroid/content/Context;)V
    .locals 7
"""
    assert s.count(old_locals) == 1, "f72: scheduleRetry не найден"
    s = s.replace(old_locals, new_locals, 1)

    old = """    const/4 v1, 0x3

    invoke-virtual {p0, v1, v3, v4, v0}, Landroid/app/AlarmManager;->set(IJLandroid/app/PendingIntent;)V
"""
    new = """    # f72_energy: в Doze используем setAndAllowWhileIdle (API 23+)
    sget v5, Landroid/os/Build$VERSION;->SDK_INT:I

    const/16 v6, 0x17

    if-lt v5, v6, :cond_push_set_legacy

    const/4 v1, 0x3

    invoke-virtual {p0, v1, v3, v4, v0}, Landroid/app/AlarmManager;->setAndAllowWhileIdle(IJLandroid/app/PendingIntent;)V

    goto :cond_push_set_done

    :cond_push_set_legacy
    const/4 v1, 0x3

    invoke-virtual {p0, v1, v3, v4, v0}, Landroid/app/AlarmManager;->set(IJLandroid/app/PendingIntent;)V

    :cond_push_set_done
"""
    assert s.count(old) == 1, "f72: PushService.set не найден однозначно"
    s = s.replace(old, new, 1)
    write(p, s)
    print("f72: PushService — setAndAllowWhileIdle")


# --- 4) автообновление ленты снимается при уничтожении -----------------------
p = "decode/smali/com/perm/kate/NewsFragment.smali"
s = read(p)

if MARK not in s:
    old = """.method public onDestroy()V
    .locals 2

    .line 462
"""
    new = """.method public onDestroy()V
    .locals 2

    # f72_energy: снять отложенное автообновление ленты
    invoke-static {p0}, Lcom/perm/kate/NewsAutoRefresh;->cancel(Lcom/perm/kate/NewsFragment;)V

    .line 462
"""
    assert s.count(old) == 1, "f72: NewsFragment.onDestroy не найден"
    s = s.replace(old, new, 1)
    write(p, s)
    print("f72: NewsFragment.onDestroy — cancel автообновления")

print("f72: готово")
PYEOF
