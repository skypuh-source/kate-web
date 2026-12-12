#!/bin/sh
# патч f86 (2026-12-07): приватность уведомлений (T20, находка U-01).
#
# Проблема:
#   текст личных сообщений показывается в шторке и на экране блокировки;
#   приложение не задаёт visibility/public version и не проверяет
#   KeyguardManager, поэтому на lockscreen виден полный текст.
#
# Что делает патч (идемпотентно):
#   * новый метод MessagesNotification.applyPrivacy(ctx, builder):
#       - при включённой настройке key_notif_hide_lock (по умолчанию true)
#         ставит VISIBILITY_PRIVATE и public version с обезличенным текстом;
#       - если KeyguardManager.isKeyguardLocked(), заменяет title/ticker/
#         MessagingStyle на «Сообщения» / «Новое сообщение»;
#   * вызов applyPrivacy() перед build() в MessagesNotification.display();
#   * в preferences.xml — чекбокс «Скрывать текст на экране блокировки».
#
# Отклонения:
#   * строка настройки задана литералом в XML (как уже сделано для
#     notif_dialog1), чтобы не добавлять новые string-ресурсы;
#   * содержимое группы (GroupMessagesNotification) — только счётчик
#     сообщений, персонального текста там нет, патч его не трогает.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

BASE = "decode/smali/com/perm/kate/notifications/"
MARK = "f86_notification_privacy"

with open(BASE + "MessagesNotification.smali", encoding="utf-8") as f:
    s = f.read()

if MARK not in s:
    anchor = ".method public static display(Landroid/content/Context;Ljava/lang/String;Ljava/lang/Long;Ljava/lang/Long;)V"
    assert s.count(anchor) == 1, "f86: display — шаблон не найден"

    method = '''.method public static applyPrivacy(Landroid/content/Context;Landroidx/core/app/NotificationCompat$Builder;)V
    .locals 4

    # f86_notification_privacy: скрываем текст на экране блокировки
    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v0

    const-string v1, "key_notif_hide_lock"

    const/4 v2, 0x1

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences;->getBoolean(Ljava/lang/String;Z)Z

    move-result v0

    # f86: настройка выключена -> ничего не меняем
    if-eqz v0, :f86_done

    # private: система покажет lockscreen-версию ниже
    const/4 v0, 0x0

    invoke-virtual {p1, v0}, Landroidx/core/app/NotificationCompat$Builder;->setVisibility(I)Landroidx/core/app/NotificationCompat$Builder;

    const-string v1, "keyguard"

    invoke-virtual {p0, v1}, Landroid/content/Context;->getSystemService(Ljava/lang/String;)Ljava/lang/Object;

    move-result-object v1

    check-cast v1, Landroid/app/KeyguardManager;

    if-eqz v1, :f86_public

    invoke-virtual {v1}, Landroid/app/KeyguardManager;->isKeyguardLocked()Z

    move-result v1

    # f86: не заблокировано -> обезличивание не нужно; заблокировано ->
    # проваливаемся в блок ниже
    if-eqz v1, :f86_public

    # устройство заблокировано — обезличиваем и основное содержимое
    sget v1, Lcom/perm/kate/R$string;->label_menu_messages:I

    invoke-virtual {p0, v1}, Landroid/content/Context;->getString(I)Ljava/lang/String;

    move-result-object v1

    invoke-virtual {p1, v1}, Landroidx/core/app/NotificationCompat$Builder;->setContentTitle(Ljava/lang/CharSequence;)Landroidx/core/app/NotificationCompat$Builder;

    invoke-virtual {p1, v1}, Landroidx/core/app/NotificationCompat$Builder;->setTicker(Ljava/lang/CharSequence;)Landroidx/core/app/NotificationCompat$Builder;

    new-instance v2, Landroidx/core/app/NotificationCompat$BigTextStyle;

    invoke-direct {v2}, Landroidx/core/app/NotificationCompat$BigTextStyle;-><init>()V

    const-string v3, "\\u041d\\u043e\\u0432\\u043e\\u0435 \\u0441\\u043e\\u043e\\u0431\\u0449\\u0435\\u043d\\u0438\\u0435"

    invoke-virtual {v2, v3}, Landroidx/core/app/NotificationCompat$BigTextStyle;->bigText(Ljava/lang/CharSequence;)Landroidx/core/app/NotificationCompat$BigTextStyle;

    move-result-object v2

    invoke-virtual {p1, v2}, Landroidx/core/app/NotificationCompat$Builder;->setStyle(Landroidx/core/app/NotificationCompat$Style;)Landroidx/core/app/NotificationCompat$Builder;

    :f86_public
    # public version для secure lockscreen
    new-instance v2, Landroidx/core/app/NotificationCompat$Builder;

    invoke-direct {v2, p0}, Landroidx/core/app/NotificationCompat$Builder;-><init>(Landroid/content/Context;)V

    invoke-static {p0}, Lcom/perm/kate/notifications/Utils;->getMessagesIconId(Landroid/content/Context;)I

    move-result v3

    invoke-virtual {v2, v3}, Landroidx/core/app/NotificationCompat$Builder;->setSmallIcon(I)Landroidx/core/app/NotificationCompat$Builder;

    sget v3, Lcom/perm/kate/R$string;->label_menu_messages:I

    invoke-virtual {p0, v3}, Landroid/content/Context;->getString(I)Ljava/lang/String;

    move-result-object v3

    invoke-virtual {v2, v3}, Landroidx/core/app/NotificationCompat$Builder;->setContentTitle(Ljava/lang/CharSequence;)Landroidx/core/app/NotificationCompat$Builder;

    const-string v3, "\\u041d\\u043e\\u0432\\u043e\\u0435 \\u0441\\u043e\\u043e\\u0431\\u0449\\u0435\\u043d\\u0438\\u0435"

    invoke-virtual {v2, v3}, Landroidx/core/app/NotificationCompat$Builder;->setContentText(Ljava/lang/CharSequence;)Landroidx/core/app/NotificationCompat$Builder;

    invoke-virtual {v2}, Landroidx/core/app/NotificationCompat$Builder;->build()Landroid/app/Notification;

    move-result-object v2

    invoke-virtual {p1, v2}, Landroidx/core/app/NotificationCompat$Builder;->setPublicVersion(Landroid/app/Notification;)Landroidx/core/app/NotificationCompat$Builder;

    :f86_done
    return-void
.end method

'''
    s = s.replace(anchor, method + anchor, 1)

    old = '''    .line 245
    invoke-virtual {v5}, Landroidx/core/app/NotificationCompat$Builder;->build()Landroid/app/Notification;
'''
    new = '''    .line 245
    # f86_notification_privacy: visibility/public version перед сборкой
    invoke-static {v0, v5}, Lcom/perm/kate/notifications/MessagesNotification;->applyPrivacy(Landroid/content/Context;Landroidx/core/app/NotificationCompat$Builder;)V

    invoke-virtual {v5}, Landroidx/core/app/NotificationCompat$Builder;->build()Landroid/app/Notification;
'''
    assert s.count(old) == 1, "f86: build — шаблон не найден"
    s = s.replace(old, new, 1)

    with open(BASE + "MessagesNotification.smali", "w", encoding="utf-8") as f:
        f.write(s)
    print("f86: MessagesNotification — applyPrivacy + вызов")
else:
    print("f86: MessagesNotification — уже применён")

# --- preferences.xml: чекбокс настройки -----------------------------------

old = '            <CheckBoxPreference android:title="@string/message_in_notification" android:key="@string/key_message_in_notification" android:summary="@string/message_in_notification_summary" android:defaultValue="true" />\n'
new = old + '            <CheckBoxPreference android:title="Скрывать текст на экране блокировки" android:key="key_notif_hide_lock" android:summary="Показывать «Новое сообщение» вместо текста, пока устройство заблокировано" android:defaultValue="true" />\n'
# На API 22+ PreferenceActivity читает res/xml-v22/preferences.xml,
# поэтому настройку нужно добавлять в оба варианта.
for p in ("decode/res/xml/preferences.xml", "decode/res/xml-v22/preferences.xml"):
    with open(p, encoding="utf-8") as f:
        x = f.read()
    if "key_notif_hide_lock" not in x:
        assert x.count(old) == 1, "f86: %s — шаблон не найден" % p
        x = x.replace(old, new, 1)
        with open(p, "w", encoding="utf-8") as f:
            f.write(x)
        print("f86: %s — чекбокс добавлен" % p)
    else:
        print("f86: %s — уже есть" % p)

print("f86: готово")
PYEOF
