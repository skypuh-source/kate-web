#!/bin/sh
# патч f80 (2026-12-07): компоненты и WebView (T17, находки S-07…S-10,
# S-13, S-14, S-16).
#
# Проблемы:
#   * 13 activity / 2 service / 5 receiver объявлены exported без реальной
#     необходимости — любое приложение открывает внутренние экраны
#     с произвольными extras (S-07);
#   * LoginActivity$FacebookWebViewClient при ошибке сертификата вызывает
#     SslErrorHandler.proceed() на API <= 28 — MITM логина (S-08);
#   * captcha-WebView с JS-мостом не ограничивает навигацию и разрешает
#     file/content-доступ (S-09);
#   * FileProvider отдаёт весь external storage (S-10);
#   * бэкап настроек включает историю поиска и подписки (S-13);
#   * лишние разрешения (S-14);
#   * PendingIntent без FLAG_IMMUTABLE (S-16).
#
# Что делает патч (идемпотентно):
#   * exported=false для FriendsActivity2, MessageThreadActivity,
#     AudioActivity2, GroupsActivity2, GroupActivity, DialogsActivity
#     (у них нет внешних intent-filter; share/VIEW-цели и launcher
#     остаются exported);
#   * VoiceAssistantReceiver защищён signature-permission
#     com.perm.kate.permission.VOICE_ASSISTANT;
#   * SslErrorHandler.cancel() вместо proceed();
#   * новый KateWebPolicy: captcha-WebView пускает только https на
#     vk.com/vk.ru и их поддомены; file/content-доступ выключен;
#   * из бэкапа убраны search_history_pref, wall_subscriptions,
#     recommendations_pref;
#   * удалено READ_PHONE_STATE (maxSdk 20, в коде не используется).
#
# Отклонения:
#   * provider_paths.xml не сужается: FileProvider отдаёт выбранные
#     пользователем файлы и APK обновления из произвольных каталогов
#     (PhotoChooser/PhotoUploadOptions/DownloadManagerUpdateHelper);
#     сужение сломало бы камеру и отправку вложений. Нужен отдельный
#     патч с копированием во внутренний cache.
#   * GET_ACCOUNTS оставлен: SyncLogic читает аккаунты через
#     AccountManager.getAccountsByType().
#   * S-16 разобран, но не меняется механически: из 55 PendingIntent
#     21 уже immutable, 14 явно mutable (в т.ч. шаблоны виджетов с
#     fill-in), остальные вычисляются. Слепая замена ломает виджеты —
#     вынесено в отдельную задачу.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

MANIFEST = "decode/AndroidManifest.xml"
CAPTCHA = "decode/smali/com/vk/id/captcha/web/"
BASE = "decode/smali/com/perm/kate/"
MARK = "f80_components"


def load(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def save(p, s):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


def sub1(s, old, new, where):
    assert s.count(old) == 1, "f80: %s — шаблон не найден или не уникален" % where
    return s.replace(old, new, 1)


# --- 1) S-07: exported=false для activity без внешних фильтров -------------

s = load(MANIFEST)
ACTIVITIES = [
    "com.perm.kate.FriendsActivity2",
    "com.perm.kate.MessageThreadActivity",
    "com.perm.kate.AudioActivity2",
    "com.perm.kate.GroupsActivity2",
    "com.perm.kate.GroupActivity",
    "com.perm.kate.DialogsActivity",
]
for name in ACTIVITIES:
    old = 'android:exported="true" android:name="%s"' % name
    new = 'android:exported="false" android:name="%s"' % name
    if old in s:
        s = sub1(s, old, new, name)
        print("f80: %s — exported=false" % name)
    else:
        print("f80: %s — уже exported=false" % name)

# --- 2) S-07: VoiceAssistantReceiver за signature-permission --------------

PERM = '    <permission android:name="com.perm.kate.permission.VOICE_ASSISTANT" android:protectionLevel="signature"/>\n'
if "com.perm.kate.permission.VOICE_ASSISTANT" not in s:
    anchor = '    <permission android:name="com.perm.kate.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION" android:protectionLevel="signature"/>\n'
    s = sub1(s, anchor, anchor + PERM, "voice permission")
    print("f80: permission VOICE_ASSISTANT — добавлено")
else:
    print("f80: permission VOICE_ASSISTANT — уже есть")

old = '<receiver android:exported="true" android:name="com.perm.kate.VoiceAssistantReceiver">'
new = '<receiver android:exported="true" android:name="com.perm.kate.VoiceAssistantReceiver" android:permission="com.perm.kate.permission.VOICE_ASSISTANT">'
if old in s:
    s = sub1(s, old, new, "voice receiver")
    print("f80: VoiceAssistantReceiver — permission")
else:
    print("f80: VoiceAssistantReceiver — уже с permission")

# --- 3) S-14: лишнее разрешение -------------------------------------------

line = '    <uses-permission android:maxSdkVersion="20" android:name="android.permission.READ_PHONE_STATE"/>\n'
if line in s:
    s = s.replace(line, "", 1)
    print("f80: READ_PHONE_STATE — удалено")
else:
    print("f80: READ_PHONE_STATE — уже удалено")

save(MANIFEST, s)


# --- 4) S-08: SslError -> cancel ------------------------------------------

p = BASE + "LoginActivity$FacebookWebViewClient.smali"
s = load(p)
if "f80_components" not in s:
    old = '''    .line 169
    invoke-virtual {p2}, Landroid/webkit/SslErrorHandler;->proceed()V

    return-void
'''
    new = '''    .line 169
    # f80_components: сертификат не принимаем, логин отменяется
    invoke-virtual {p2}, Landroid/webkit/SslErrorHandler;->cancel()V

    return-void
'''
    s = sub1(s, old, new, "ssl proceed")
    print("f80: FacebookWebViewClient — cancel()")
else:
    print("f80: FacebookWebViewClient — уже cancel()")
save(p, s)


# --- 5) S-09: allowlist для captcha-WebView ------------------------------

POLICY = '''.class public abstract Lcom/perm/kate/KateWebPolicy;
.super Ljava/lang/Object;
.source "KateWebPolicy.java"


# direct methods
.method public static isAllowedHost(Landroid/net/Uri;)Z
    .locals 3

    # f80_components: только https://*.vk.com и https://*.vk.ru
    if-eqz p0, :f80_no

    invoke-virtual {p0}, Landroid/net/Uri;->getScheme()Ljava/lang/String;

    move-result-object v0

    if-eqz v0, :f80_no

    const-string v1, "https"

    invoke-virtual {v0, v1}, Ljava/lang/String;->equalsIgnoreCase(Ljava/lang/String;)Z

    move-result v1

    if-eqz v1, :f80_no

    invoke-virtual {p0}, Landroid/net/Uri;->getHost()Ljava/lang/String;

    move-result-object v0

    if-eqz v0, :f80_no

    sget-object v1, Ljava/util/Locale;->US:Ljava/util/Locale;

    invoke-virtual {v0, v1}, Ljava/lang/String;->toLowerCase(Ljava/util/Locale;)Ljava/lang/String;

    move-result-object v0

    const-string v1, "vk.com"

    invoke-virtual {v0, v1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v2

    if-nez v2, :f80_allow

    const-string v1, "vk.ru"

    invoke-virtual {v0, v1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v2

    if-nez v2, :f80_allow

    const-string v1, ".vk.com"

    invoke-virtual {v0, v1}, Ljava/lang/String;->endsWith(Ljava/lang/String;)Z

    move-result v2

    if-nez v2, :f80_allow

    const-string v1, ".vk.ru"

    invoke-virtual {v0, v1}, Ljava/lang/String;->endsWith(Ljava/lang/String;)Z

    move-result v2

    if-nez v2, :f80_allow

    :f80_no
    const/4 v0, 0x0

    return v0

    :f80_allow
    const/4 v0, 0x1

    return v0
.end method
'''

pol = BASE + "KateWebPolicy.smali"
if not os.path.exists(pol):
    with open(pol, "w", encoding="utf-8") as f:
        f.write(POLICY)
    print("f80: KateWebPolicy — добавлен")
else:
    print("f80: KateWebPolicy — уже есть")

p = CAPTCHA + "g.smali"
s = load(p)
if "f80_components" not in s:
    old = '''.method public final shouldOverrideUrlLoading(Landroid/webkit/WebView;Ljava/lang/String;)Z
    .locals 2

    .line 1030
    iget-object v0, p0, Lcom/vk/id/captcha/web/g;->k:Lkotlin/Lazy;

    invoke-interface {v0}, Lkotlin/Lazy;->getValue()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/vk/id/captcha/web/d;

    .line 89
    invoke-static {p2}, Landroid/net/Uri;->parse(Ljava/lang/String;)Landroid/net/Uri;

    move-result-object v1
'''
    new = '''.method public final shouldOverrideUrlLoading(Landroid/webkit/WebView;Ljava/lang/String;)Z
    .locals 3

    .line 1030
    iget-object v0, p0, Lcom/vk/id/captcha/web/g;->k:Lkotlin/Lazy;

    invoke-interface {v0}, Lkotlin/Lazy;->getValue()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/vk/id/captcha/web/d;

    .line 89
    invoke-static {p2}, Landroid/net/Uri;->parse(Ljava/lang/String;)Landroid/net/Uri;

    move-result-object v1

    # f80_components: за пределы *.vk.com/*.vk.ru не пускаем
    invoke-static {v1}, Lcom/perm/kate/KateWebPolicy;->isAllowedHost(Landroid/net/Uri;)Z

    move-result v2

    # f80_components: разрешённый хост -> обычная обработка; иначе блок
    if-nez v2, :f80_captcha_ok

    const/4 p1, 0x1

    return p1

    :f80_captcha_ok
'''
    s = sub1(s, old, new, "captcha shouldOverride")
    print("f80: captcha g.smali — allowlist")
else:
    print("f80: captcha g.smali — уже allowlist")
save(p, s)

p = CAPTCHA + "VKCaptchaWebViewActivity.smali"
s = load(p)
if "f80_components" not in s:
    old = '''    const/4 v4, 0x1

    invoke-virtual {v3, v4}, Landroid/webkit/WebSettings;->setJavaScriptEnabled(Z)V
'''
    new = '''    const/4 v4, 0x1

    invoke-virtual {v3, v4}, Landroid/webkit/WebSettings;->setJavaScriptEnabled(Z)V

    # f80_components: file/content-доступ и универсальный доступ выключены
    const/4 v4, 0x0

    invoke-virtual {v3, v4}, Landroid/webkit/WebSettings;->setAllowFileAccess(Z)V

    invoke-virtual {v3, v4}, Landroid/webkit/WebSettings;->setAllowContentAccess(Z)V

    invoke-virtual {v3, v4}, Landroid/webkit/WebSettings;->setAllowFileAccessFromFileURLs(Z)V

    invoke-virtual {v3, v4}, Landroid/webkit/WebSettings;->setAllowUniversalAccessFromFileURLs(Z)V
'''
    s = sub1(s, old, new, "captcha webview settings")
    print("f80: captcha WebView — file/content off")
else:
    print("f80: captcha WebView — уже file/content off")
save(p, s)


# --- 6) S-13: приватные prefs не попадают в бэкап ------------------------

p = "decode/smali/com/perm/utils/SettingsBackup.smali"
s = load(p)
if "f80_components" not in s:
    old = '''    const-string v0, "application/octet-stream"

    const-string v2, "search_history_pref"

    invoke-virtual {p0, v0, v2}, Landroidx/documentfile/provider/DocumentFile;->createFile(Ljava/lang/String;Ljava/lang/String;)Landroidx/documentfile/provider/DocumentFile;

    move-result-object v5

    invoke-static {v5, v2}, Lcom/perm/utils/SettingsBackup;->saveSharedPreferencesToFile(Landroidx/documentfile/provider/DocumentFile;Ljava/lang/String;)Z

    .line 45
    const-string v2, "wall_subscriptions"

    invoke-virtual {p0, v0, v2}, Landroidx/documentfile/provider/DocumentFile;->createFile(Ljava/lang/String;Ljava/lang/String;)Landroidx/documentfile/provider/DocumentFile;

    move-result-object v5

    invoke-static {v5, v2}, Lcom/perm/utils/SettingsBackup;->saveSharedPreferencesToFile(Landroidx/documentfile/provider/DocumentFile;Ljava/lang/String;)Z

    .line 47
    const-string v2, "recommendations_pref"

    invoke-virtual {p0, v0, v2}, Landroidx/documentfile/provider/DocumentFile;->createFile(Ljava/lang/String;Ljava/lang/String;)Landroidx/documentfile/provider/DocumentFile;

    move-result-object v5

    invoke-static {v5, v2}, Lcom/perm/utils/SettingsBackup;->saveSharedPreferencesToFile(Landroidx/documentfile/provider/DocumentFile;Ljava/lang/String;)Z
'''
    new = '''    # f80_components: search_history_pref, wall_subscriptions и
    # recommendations_pref в бэкап не включаются
'''
    s = sub1(s, old, new, "settings backup")
    print("f80: SettingsBackup — приватные prefs исключены")
else:
    print("f80: SettingsBackup — уже исключены")
save(p, s)

print("f80: готово")
PYEOF
