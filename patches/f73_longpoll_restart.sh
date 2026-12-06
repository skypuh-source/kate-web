#!/bin/sh
# патч f73 (2026-12-06): перезапуск long-poll после неожиданного сбоя
# (T10, находки B-01, E-04).
#
# Было: в LongPoll$PollThread при неожиданном исключении (:catchall) поток
# печатал стек, отправлял отчёт и навсегда оставлял PollState.Stopped.
# Новые сообщения не приходили, пока пользователь не переключит экран.
#
# Стало:
#   * новый Runnable KateLongPollRestart вызывает LongPoll.start() и не
#     роняет приложение, если start() сам бросит исключение;
#   * в LongPoll — поле restartAttempt и методы nextRestartDelay()
#     (5 -> 15 -> 60 с, cap 300 с) и resetRestartAttempt();
#   * catchall планирует перезапуск через handler.postDelayed; поток
#     завершается, start() создаёт ровно один новый (state==Started guard);
#   * успешный ответ (в т.ч. без обновлений) сбрасывает паузу;
#   * LongPoll.stop() снимает отложенный перезапуск, чтобы соединение не
#     поднималось после явной остановки/ухода в фон.
#
# Штатные паузы IOException (30 с) и JSONException (90 с) не меняются.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
BASE = "decode/smali/com/perm/kate/"
MARK = "f73_longpoll_restart"

# --- 1) новый Runnable -------------------------------------------------------
restart = '''.class public final Lcom/perm/kate/KateLongPollRestart;
.super Ljava/lang/Object;
.source "KateLongPollRestart.java"

# interfaces
.implements Ljava/lang/Runnable;


# instance fields
.field private final poll:Lcom/perm/kate/LongPoll;


# direct methods
.method public constructor <init>(Lcom/perm/kate/LongPoll;)V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    iput-object p1, p0, Lcom/perm/kate/KateLongPollRestart;->poll:Lcom/perm/kate/LongPoll;

    return-void
.end method


# virtual methods
.method public run()V
    .locals 1

    # f73_longpoll_restart: перезапуск long-poll после сбоя
    :try_start_0
    iget-object v0, p0, Lcom/perm/kate/KateLongPollRestart;->poll:Lcom/perm/kate/LongPoll;

    invoke-virtual {v0}, Lcom/perm/kate/LongPoll;->start()V
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    return-void

    :catchall_0
    move-exception v0

    invoke-static {v0}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method
'''
open(BASE + "KateLongPollRestart.smali", "w", encoding="utf-8").write(restart)

# --- 2) LongPoll: поле, backoff-методы, отмена в stop() ----------------------
p = BASE + "LongPoll.smali"
s = open(p, encoding="utf-8").read()

if MARK not in s:
    old_field = ".field public ts:Ljava/lang/Long;\n"
    new_field = ".field public ts:Ljava/lang/Long;\n\n.field public restartAttempt:I\n"
    assert s.count(old_field) == 1, "f73: поле ts не найдено"
    s = s.replace(old_field, new_field, 1)

    methods = '''.method public final nextRestartDelay()J
    .locals 3

    # f73_longpoll_restart: 5 -> 15 -> 60 с, далее 5 минут
    iget v0, p0, Lcom/perm/kate/LongPoll;->restartAttempt:I

    add-int/lit8 v0, v0, 0x1

    iput v0, p0, Lcom/perm/kate/LongPoll;->restartAttempt:I

    const/4 v1, 0x1

    if-ne v0, v1, :cond_1

    const-wide/16 v0, 0x1388

    return-wide v0

    :cond_1
    const/4 v1, 0x2

    if-ne v0, v1, :cond_2

    const-wide/16 v0, 0x3a98

    return-wide v0

    :cond_2
    const/4 v1, 0x3

    if-ne v0, v1, :cond_3

    const-wide/16 v0, 0xea60

    return-wide v0

    :cond_3
    const-wide/32 v0, 0x493e0

    return-wide v0
.end method

.method public final resetRestartAttempt()V
    .locals 1

    # f73_longpoll_restart: успешный ответ — сбросить паузу
    const/4 v0, 0x0

    iput v0, p0, Lcom/perm/kate/LongPoll;->restartAttempt:I

    return-void
.end method

.method public final needCallGetLongPollServer()Z
'''
    anchor = ".method public final needCallGetLongPollServer()Z\n"
    assert s.count(anchor) == 1, "f73: needCallGetLongPollServer не найден"
    s = s.replace(anchor, methods, 1)

    old_stop = '''    invoke-static {v0, v1}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I

    .line 141
    invoke-virtual {p0}, Lcom/perm/kate/LongPoll;->stopPollThread()V
'''
    new_stop = '''    invoke-static {v0, v1}, Landroid/util/Log;->i(Ljava/lang/String;Ljava/lang/String;)I

    # f73_longpoll_restart: снять отложенный перезапуск
    iget-object v0, p0, Lcom/perm/kate/LongPoll;->handler:Landroid/os/Handler;

    const/4 v1, 0x0

    invoke-virtual {v0, v1}, Landroid/os/Handler;->removeCallbacksAndMessages(Ljava/lang/Object;)V

    .line 141
    invoke-virtual {p0}, Lcom/perm/kate/LongPoll;->stopPollThread()V
'''
    assert s.count(old_stop) == 1, "f73: LongPoll.stop не найден"
    s = s.replace(old_stop, new_stop, 1)

    open(p, "w", encoding="utf-8").write(s)
    print("f73: LongPoll — backoff и отмена перезапуска")

# --- 3) PollThread: планирование перезапуска и сброс паузы -------------------
p = BASE + "LongPoll$PollThread.smali"
s = open(p, encoding="utf-8").read()

if MARK not in s:
    old_catch = '''    invoke-static {v6, v7}, Lcom/perm/kate/LongPoll;->-$$Nest$fputstate(Lcom/perm/kate/LongPoll;Lcom/perm/kate/LongPoll$PollState;)V

    goto :goto_5
'''
    new_catch = '''    invoke-static {v6, v7}, Lcom/perm/kate/LongPoll;->-$$Nest$fputstate(Lcom/perm/kate/LongPoll;Lcom/perm/kate/LongPoll$PollState;)V

    # f73_longpoll_restart: не оставляем поток мёртвым — перезапуск с backoff
    invoke-virtual {v6}, Lcom/perm/kate/LongPoll;->nextRestartDelay()J

    move-result-wide v7

    new-instance v9, Lcom/perm/kate/KateLongPollRestart;

    invoke-direct {v9, v6}, Lcom/perm/kate/KateLongPollRestart;-><init>(Lcom/perm/kate/LongPoll;)V

    iget-object v6, v6, Lcom/perm/kate/LongPoll;->handler:Landroid/os/Handler;

    invoke-virtual {v6, v9, v7, v8}, Landroid/os/Handler;->postDelayed(Ljava/lang/Runnable;J)Z

    goto :goto_5
'''
    assert s.count(old_catch) == 1, "f73: catchall не найден"
    s = s.replace(old_catch, new_catch, 1)

    old_ok1 = '''    .catchall {:try_start_4 .. :try_end_4} :catchall_0

    const/4 v5, 0x0
'''
    new_ok1 = '''    .catchall {:try_start_4 .. :try_end_4} :catchall_0

    # f73_longpoll_restart: успешный poll — сбросить паузу
    iget-object v11, p0, Lcom/perm/kate/LongPoll$PollThread;->this$0:Lcom/perm/kate/LongPoll;

    invoke-virtual {v11}, Lcom/perm/kate/LongPoll;->resetRestartAttempt()V

    const/4 v5, 0x0
'''
    assert s.count(old_ok1) == 1, "f73: успешный poll (updates) не найден"
    s = s.replace(old_ok1, new_ok1, 1)

    old_ok2 = '''    .line 330
    invoke-static {}, Lcom/perm/utils/MessageRefreshDates;->reset()V

    goto/16 :goto_0
'''
    new_ok2 = '''    .line 330
    invoke-static {}, Lcom/perm/utils/MessageRefreshDates;->reset()V

    # f73_longpoll_restart: успешный poll без обновлений — сбросить паузу
    iget-object v10, p0, Lcom/perm/kate/LongPoll$PollThread;->this$0:Lcom/perm/kate/LongPoll;

    invoke-virtual {v10}, Lcom/perm/kate/LongPoll;->resetRestartAttempt()V

    goto/16 :goto_0
'''
    assert s.count(old_ok2) == 1, "f73: успешный poll (без updates) не найден"
    s = s.replace(old_ok2, new_ok2, 1)

    open(p, "w", encoding="utf-8").write(s)
    print("f73: PollThread — перезапуск после catchall")

print("f73: готово")
PYEOF
