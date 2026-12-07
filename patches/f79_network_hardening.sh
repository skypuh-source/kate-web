#!/bin/sh
# патч f79 (2026-12-07): сетевое ужесточение (T13, находки S-04, S-05,
# S-06, S-17).
#
# Проблемы:
#   * ErrorAgent отправляет crash-отчёты по HTTP на сторонний
#     errors.katemobile.ru — утечка стектрейсов и окружения (S-04);
#   * в манифесте android:usesCleartextTraffic="true", network security
#     config отсутствует — любой http-переход/редирект разрешён (S-05);
#   * WebActivity пишет полный URL в logcat без очистки; Api при is_dev
#     печатает access_token (S-06, S-17);
#   * ссылки на katemobile.ru и часть кодовых URL используют http.
#
# Что делает патч (идемпотентно):
#   * Sender.sendInThread() становится no-op: локальные crash-файлы
#     остаются на устройстве, но никуда не отправляются; URL отчёта
#     дополнительно переведён на https;
#   * в манифесте usesCleartextTraffic="false" + networkSecurityConfig;
#     res/xml/network_security_config.xml запрещает cleartext везде, кроме
#     127.0.0.1/localhost (локальный медиа-прокси Player/PlayerExo);
#   * WebActivity больше не логирует URL; Api логирует только
#     "access_token = ...";
#   * katemobile.ru, oauth/api.vk.com, rutube/vimeo embed и ссылки
#     Helper переведены на https.
#
# Локальный медиа-прокси слушает http://127.0.0.1:port, поэтому cleartext
# для loopback разрешён явно. На API < 24 network security config не
# действует; манифестный флаг затрагивает только API 23.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

BASE = "decode/smali/com/perm/kate/"
ERR = "decode/smali/com/perm/errors/"
MARK = "f79_network_hardening"


def load(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def save(p, s):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


def sub1(s, old, new, where):
    assert s.count(old) == 1, "f79: %s — шаблон не найден или не уникален" % where
    return s.replace(old, new, 1)


# --- 1) S-04: crash-отчёты не отправляются ---------------------------------

p = ERR + "Sender.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''.method public static sendInThread()V
    .locals 1

    .line 15
    new-instance v0, Lcom/perm/errors/Sender$1;

    invoke-direct {v0}, Lcom/perm/errors/Sender$1;-><init>()V

    .line 20
    invoke-virtual {v0}, Ljava/lang/Thread;->start()V

    return-void
.end method
''',
        '''.method public static sendInThread()V
    .locals 0

    # f79_network_hardening: отчёты остаются локально, наружу не уходят
    return-void
.end method
''',
        "Sender.sendInThread")
    print("f79: Sender.sendInThread — no-op")
else:
    print("f79: Sender.sendInThread — уже применён")

if "https://errors.katemobile.ru/report.php" not in s:
    s = sub1(s,
        'const-string v8, "http://errors.katemobile.ru/report.php"',
        'const-string v8, "https://errors.katemobile.ru/report.php"',
        "Sender url")
    print("f79: Sender URL — https")
else:
    print("f79: Sender URL — уже https")
save(p, s)


# --- 2) S-05: cleartext и network security config ---------------------------

MANIFEST = "decode/AndroidManifest.xml"
NSC = "decode/res/xml/network_security_config.xml"
NSC_BODY = '''<?xml version="1.0" encoding="utf-8"?>
<!-- f79_network_hardening: cleartext запрещён, кроме localhost-прокси -->
<network-security-config>
    <base-config cleartextTrafficPermitted="false">
        <trust-anchors>
            <certificates src="system" />
        </trust-anchors>
    </base-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">127.0.0.1</domain>
        <domain includeSubdomains="false">localhost</domain>
    </domain-config>
</network-security-config>
'''

if not os.path.exists(NSC):
    with open(NSC, "w", encoding="utf-8") as f:
        f.write(NSC_BODY)
    print("f79: network_security_config.xml — добавлен")
else:
    print("f79: network_security_config.xml — уже есть")

s = load(MANIFEST)
if "android:usesCleartextTraffic=\"false\"" not in s:
    s = sub1(s,
        'android:usesCleartextTraffic="true"',
        'android:usesCleartextTraffic="false" android:networkSecurityConfig="@xml/network_security_config"',
        "manifest cleartext")
    print("f79: AndroidManifest — cleartext=false + NSC")
else:
    print("f79: AndroidManifest — уже применён")
save(MANIFEST, s)


# --- 3) S-06: URL больше не попадает в logcat ------------------------------

p = BASE + "WebActivity.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''    const-string p1, "Kate.WebActivity"

    new-instance v1, Ljava/lang/StringBuilder;

    invoke-direct {v1, v0}, Ljava/lang/StringBuilder;-><init>(Ljava/lang/String;)V

    iget-object v0, p0, Lcom/perm/kate/WebActivity;->url:Ljava/lang/String;

    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    invoke-static {p1, v0}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I

    return-void
''',
        '''    # f79_network_hardening: URL не пишем в logcat
    return-void
''',
        "WebActivity url log")
    print("f79: WebActivity — лог URL убран")
else:
    print("f79: WebActivity — уже применён")
save(p, s)


# --- 4) S-17: токен в отладочном логе не печатается ------------------------

p = BASE + "api/Api.smali"
s = load(p)
if MARK not in s:
    s = sub1(s,
        '''    iget-object v1, p0, Lcom/perm/kate/api/Api;->access_token:Ljava/lang/String;

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    const-string v1, "Kate.Api"

    invoke-static {v1, v0}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I

    .line 328
''',
        '''    # f79_network_hardening: токен не печатаем даже при is_dev
    const-string v1, "..."

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    const-string v1, "Kate.Api"

    invoke-static {v1, v0}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I

    .line 328
''',
        "Api token log")
    print("f79: Api — токен скрыт")
else:
    print("f79: Api — уже применён")
save(p, s)


# --- 5) http -> https в пользовательских ссылках ---------------------------

SIMPLE = [
    ("Settings.smali",
     '<a href=\\"http://katemobile.ru/privacy.html\\">',
     '<a href=\\"https://katemobile.ru/privacy.html\\">'),
    ("Settings$9.smali",
     '"http://katemobile.ru/deletion.html"',
     '"https://katemobile.ru/deletion.html"'),
    ("LoginActivity.smali",
     '"http://api.vk.com/blank.html"',
     '"https://api.vk.com/blank.html"'),
    ("LoginActivity2$13.smali",
     '"http://ya.ru"',
     '"https://ya.ru"'),
    ("LoginActivity2$13.smali",
     '"http://vk.com"',
     '"https://vk.com"'),
    ("LoginActivity2$13.smali",
     '"http://api.vk.com"',
     '"https://api.vk.com"'),
    ("Helper.smali",
     '"http://vk.com/"',
     '"https://vk.com/"'),
    ("VideoLogic.smali",
     '"http://rutube.ru/video/embed/"',
     '"https://rutube.ru/video/embed/"'),
    ("VideoLogic.smali",
     '"http://player.vimeo.com/video/"',
     '"https://player.vimeo.com/video/"'),
]

for name, old, new in SIMPLE:
    p = BASE + name
    s = load(p)
    if old not in s:
        print("f79: %s — уже https" % name)
        continue
    assert s.count(old) == 1, "f79: %s — шаблон не найден: %s" % (name, old)
    save(p, s.replace(old, new, 1))
    print("f79: %s — http -> https" % name)

print("f79: готово")
PYEOF
