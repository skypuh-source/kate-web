#!/bin/sh
# патч f96 (T10): диагностика сбоев web-канала VK
#
# Проблема: при сетевом сбое Api.processNetworkException печатает полный
# стектрейс (в сообщении исключения может быть URL), а пользователь получает
# штатный network_error или сразу несколько тостов. Фолбэк на официальный API
# или другой mint-хост намеренно не добавляется.
#
# Решение: helper com.perm.kate.api.WebDiag:
#   * пишет в logcat только "api network failure attempt=N class=..." —
#     без URL, access_token, cookie, uid и без стектрейса/сообщения исключения;
#   * показывает нейтральный тост
#     «Не удалось связаться с VK. Проверьте подключение или повторите позже.»
#     на главном потоке, только когда приложение на экране (KateFg.count > 0);
#   * не чаще одного тоста за 60 секунд на процесс (общий throttling для
#     processNetworkException и Callback$1);
#   * в Callback$1 ветка IOException показывает этот тост вместо штатного
#     network_error, поэтому дубля нет.
# Ошибки самой диагностики ловятся и не влияют на исход запроса.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/"
HELPER = BASE + "api/WebDiag.smali"
API = BASE + "api/Api.smali"
CALLBACK = BASE + "session/Callback$1.smali"
MARK = "f96_web_diag"

HELPER_SOURCE = '''.class public final Lcom/perm/kate/api/WebDiag;
.super Ljava/lang/Object;
.source "WebDiag.java"

# interfaces
.implements Ljava/lang/Runnable;


# static fields
.field private static lastToastMs:J


# direct methods
.method public constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method

.method public static onNetworkFailure(ILjava/io/IOException;)V
    .locals 4

    # f96_web_diag: локальный лог без URL, токена, cookie и uid;
    # сообщение исключения/стектрейс не печатаем (в них может быть URL)
    :try_start_0
    new-instance v0, Ljava/lang/StringBuilder;

    invoke-direct {v0}, Ljava/lang/StringBuilder;-><init>()V

    const-string v1, "api network failure attempt="

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0, p0}, Ljava/lang/StringBuilder;->append(I)Ljava/lang/StringBuilder;

    const-string v1, " class="

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    if-eqz p1, :null_exc

    invoke-virtual {p1}, Ljava/lang/Object;->getClass()Ljava/lang/Class;

    move-result-object v1

    invoke-virtual {v1}, Ljava/lang/Class;->getSimpleName()Ljava/lang/String;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    goto :exc_done

    :null_exc
    const-string v1, "null"

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    :exc_done
    invoke-virtual {v0}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v1

    const-string v0, "Kate.WebDiag"

    invoke-static {v0, v1}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;)I
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    goto :after_log

    :catch_0
    move-exception v0

    :after_log
    # тост только на окончательном сбое запроса
    const/4 v0, 0x3

    if-eq p0, v0, :diag_done

    invoke-static {}, Lcom/perm/kate/api/WebDiag;->showToast()V

    :diag_done
    return-void
.end method

.method public static showToast()V
    .locals 8

    # f96_web_diag: нейтральный тост только на экране и не чаще раза в 60 с
    :try_start_1
    sget v0, Lcom/perm/kate/KateFg;->count:I

    if-gtz v0, :toast_done

    invoke-static {}, Landroid/os/SystemClock;->elapsedRealtime()J

    move-result-wide v0

    sget-wide v2, Lcom/perm/kate/api/WebDiag;->lastToastMs:J

    const-wide/16 v4, 0x0

    cmp-long v6, v2, v4

    if-eqz v6, :post_toast

    sub-long v6, v0, v2

    const-wide/16 v2, 0xea60

    cmp-long v4, v6, v2

    if-gez v4, :toast_done

    :post_toast
    sput-wide v0, Lcom/perm/kate/api/WebDiag;->lastToastMs:J

    new-instance v0, Lcom/perm/kate/api/WebDiag;

    invoke-direct {v0}, Lcom/perm/kate/api/WebDiag;-><init>()V

    new-instance v1, Landroid/os/Handler;

    invoke-static {}, Landroid/os/Looper;->getMainLooper()Landroid/os/Looper;

    move-result-object v2

    invoke-direct {v1, v2}, Landroid/os/Handler;-><init>(Landroid/os/Looper;)V

    invoke-virtual {v1, v0}, Landroid/os/Handler;->post(Ljava/lang/Runnable;)Z
    :try_end_1
    .catch Ljava/lang/Throwable; {:try_start_1 .. :try_end_1} :catch_1

    :toast_done
    return-void

    :catch_1
    move-exception v0

    return-void
.end method


# virtual methods
.method public run()V
    .locals 3

    # f96_web_diag: нейтральный тост на главном потоке, без деталей сбоя
    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    if-nez v0, :toast_ret

    const-string v1, "Не удалось связаться с VK. Проверьте подключение или повторите позже."

    const/4 v2, 0x1

    invoke-static {v0, v1, v2}, Landroid/widget/Toast;->makeText(Landroid/content/Context;Ljava/lang/CharSequence;I)Landroid/widget/Toast;

    move-result-object v0

    invoke-virtual {v0}, Landroid/widget/Toast;->show()V

    :toast_ret
    return-void
.end method
'''

with open(HELPER, "w", encoding="utf-8") as f:
    f.write(HELPER_SOURCE)
print("f96 WebDiag: создан/обновлён")

with open(API, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f96 Api.processNetworkException: уже применён")
else:
    old = '''.method public final processNetworkException(ILjava/io/IOException;)V
    .locals 1

    .line 236
    invoke-virtual {p2}, Ljava/lang/Throwable;->printStackTrace()V

    const/4 v0, 0x3

    if-eq p1, v0, :cond_0

    return-void

    .line 238
    :cond_0
    throw p2
.end method'''
    new = '''.method public final processNetworkException(ILjava/io/IOException;)V
    .locals 1

    # f96_web_diag: безопасный лог и нейтральный тост только для видимого
    # окончательного сбоя; исходный IOException пробрасывается как раньше
    invoke-static {p1, p2}, Lcom/perm/kate/api/WebDiag;->onNetworkFailure(ILjava/io/IOException;)V

    const/4 v0, 0x3

    if-eq p1, v0, :cond_0

    return-void

    .line 238
    :cond_0
    throw p2
.end method'''
    assert s.count(old) == 1, "f96: якорь processNetworkException не найден/не уникален"
    s = s.replace(old, new, 1)
    with open(API, "w", encoding="utf-8") as f:
        f.write(s)
    print("f96 Api.processNetworkException: применён")

with open(CALLBACK, encoding="utf-8") as f:
    s = f.read()

if "WebDiag;->showToast" in s:
    print("f96 Callback$1 IOException: уже применён")
else:
    old = '''    if-eqz v1, :cond_1

    .line 32
    iget-object v0, p0, Lcom/perm/kate/session/Callback$1;->this$0:Lcom/perm/kate/session/Callback;

    iget-object v0, v0, Lcom/perm/kate/session/Callback;->activity:Ljava/lang/ref/WeakReference;

    invoke-virtual {v0}, Ljava/lang/ref/Reference;->get()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Landroid/app/Activity;

    invoke-virtual {v0}, Landroid/content/Context;->getApplicationContext()Landroid/content/Context;

    move-result-object v0

    sget v1, Lcom/perm/kate/R$string;->network_error:I

    invoke-static {v0, v1, v2}, Landroid/widget/Toast;->makeText(Landroid/content/Context;II)Landroid/widget/Toast;

    move-result-object v0

    invoke-virtual {v0}, Landroid/widget/Toast;->show()V

    return-void'''
    new = '''    if-eqz v1, :cond_1

    # f96_web_diag: нейтральный тост с throttling вместо network_error
    invoke-static {}, Lcom/perm/kate/api/WebDiag;->showToast()V

    return-void'''
    assert s.count(old) == 1, "f96: якорь Callback$1 IOException не найден/не уникален"
    s = s.replace(old, new, 1)
    with open(CALLBACK, "w", encoding="utf-8") as f:
        f.write(s)
    print("f96 Callback$1 IOException: применён")
PYEOF
