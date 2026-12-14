#!/bin/sh
# патч f78 (2026-12-07): потоки и разделяемое состояние (T16, находки
# B-05, B-06, B-07, B-11).
#
# Проблемы:
#   * горячие экраны создают «голые» Thread на каждое сетевое действие
#     (MessageThreadFragment, NewsFragment, EditProfileActivity) — число
#     потоков не ограничено, при быстром листании/массовых действиях растёт
#     конкуренция и потребление памяти (B-05);
#   * колбэки, пришедшие из фонового потока после onDetach, дёргают UI без
#     проверки getActivity() — NPE при быстром закрытии экрана (B-06);
#   * KApplication.sessions/group_sessions — обычные ArrayList/HashMap,
#     изменяются при логине/логауте и читаются из других потоков; логаут во
#     время обновления даёт ConcurrentModificationException (B-07);
#   * MessageSendQueueManager.map — статическая карта очередей, не
#     очищается при выходе и смене аккаунта (B-11).
#
# Что делает патч (идемпотентно):
#   * новый класс KateThreads — bounded ThreadPoolExecutor (4..6 потоков,
#     очередь 64); при переполнении задача уходит в отдельный поток, чтобы
#     не потерять сетевой вызов и не выполнить его на UI-потоке;
#   * в hot-классах MessageThreadFragment*, NewsFragment*,
#     EditProfileActivity* вызов Thread.start() заменяется на
#     KateThreads.start(thread) — поток исполняется в пуле;
#   * MessageThreadFragment.refresh(), MessageThreadFragment$11.error/
#     ready(), NewsFragment$5$1.run() проверяют getActivity() и молча
#     выходят, если фрагмент уже откреплён.
#     Исправление 2026-12-13: ветка была записана как `if-eqz v0, :ok`,
#     что в smali означает переход при НУЛЕ, поэтому guard выходил при
#     НЕнулевой активности. На практике refresh() завершался сразу, история
#     переписки не запрашивалась (в диалоге видно только превью). Заменено
#     на `if-nez v0, :ok`: ненулевая активность продолжает работу, нулевая
#     уходит в return;
#   * KApplication создаёт KateSessionList/KateSessionMap — подклассы
#     ArrayList/HashMap с synchronized-методами и снимком iterator/keySet/
#     entrySet; типы полей не меняются, поэтому остальной код не правится;
#   * removeGroupSessions удаляет ключ, а не пишет null;
#   * MessageSendQueueManager.map — тот же synchronized-подкласс, добавлены
#     clear() и clearForMid(); вызываются в logoutAllAccounts() и
#     AccountsActivity.removeAccount().
#
# Session.execute намеренно оставлен синхронным: его вызывают и из UI, и из
# уже фоновых потоков, а часть кода читает Command.res сразу после execute.
# Перенос внутрь пула изменил бы порядок команд и семантику res; вместо
# этого ограничены явные «голые» Thread в горячих путях.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os
import re

BASE = "decode/smali/com/perm/kate/"


def load(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def save(p, s):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


def sub1(s, old, new, where):
    assert s.count(old) == 1, "f78: %s — шаблон не найден или не уникален" % where
    return s.replace(old, new, 1)


# --- 1) Новые классы --------------------------------------------------------

THREADS = '''.class public final Lcom/perm/kate/KateThreads;
.super Ljava/lang/Object;
.source "KateThreads.java"


# static fields
.field static final counter:Ljava/util/concurrent/atomic/AtomicInteger;

.field private static final pool:Ljava/util/concurrent/ThreadPoolExecutor;


# direct methods
.method static constructor <clinit>()V
    .locals 9

    new-instance v0, Ljava/util/concurrent/atomic/AtomicInteger;

    const/4 v1, 0x1

    invoke-direct {v0, v1}, Ljava/util/concurrent/atomic/AtomicInteger;-><init>(I)V

    sput-object v0, Lcom/perm/kate/KateThreads;->counter:Ljava/util/concurrent/atomic/AtomicInteger;

    new-instance v0, Ljava/util/concurrent/ThreadPoolExecutor;

    const/4 v1, 0x4

    const/4 v2, 0x6

    const-wide/16 v3, 0x1e

    sget-object v5, Ljava/util/concurrent/TimeUnit;->SECONDS:Ljava/util/concurrent/TimeUnit;

    new-instance v6, Ljava/util/concurrent/LinkedBlockingQueue;

    const/16 v7, 0x40

    invoke-direct {v6, v7}, Ljava/util/concurrent/LinkedBlockingQueue;-><init>(I)V

    new-instance v7, Lcom/perm/kate/KateThreads$1;

    invoke-direct {v7}, Lcom/perm/kate/KateThreads$1;-><init>()V

    new-instance v8, Lcom/perm/kate/KateThreads$2;

    invoke-direct {v8}, Lcom/perm/kate/KateThreads$2;-><init>()V

    invoke-direct/range {v0 .. v8}, Ljava/util/concurrent/ThreadPoolExecutor;-><init>(IIJLjava/util/concurrent/TimeUnit;Ljava/util/concurrent/BlockingQueue;Ljava/util/concurrent/ThreadFactory;Ljava/util/concurrent/RejectedExecutionHandler;)V

    sput-object v0, Lcom/perm/kate/KateThreads;->pool:Ljava/util/concurrent/ThreadPoolExecutor;

    return-void
.end method


# virtual methods
.method public static start(Ljava/lang/Thread;)V
    .locals 1

    if-nez p0, :cond_0

    return-void

    :cond_0
    sget-object v0, Lcom/perm/kate/KateThreads;->pool:Ljava/util/concurrent/ThreadPoolExecutor;

    invoke-virtual {v0, p0}, Ljava/util/concurrent/ThreadPoolExecutor;->execute(Ljava/lang/Runnable;)V

    return-void
.end method
'''

THREADS_1 = '''.class final Lcom/perm/kate/KateThreads$1;
.super Ljava/lang/Object;
.source "KateThreads.java"


# interfaces
.implements Ljava/util/concurrent/ThreadFactory;


# direct methods
.method constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method


# virtual methods
.method public newThread(Ljava/lang/Runnable;)Ljava/lang/Thread;
    .locals 3

    new-instance v0, Ljava/lang/Thread;

    invoke-direct {v0, p1}, Ljava/lang/Thread;-><init>(Ljava/lang/Runnable;)V

    new-instance v1, Ljava/lang/StringBuilder;

    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V

    const-string v2, "kate-net-"

    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    sget-object v2, Lcom/perm/kate/KateThreads;->counter:Ljava/util/concurrent/atomic/AtomicInteger;

    invoke-virtual {v2}, Ljava/util/concurrent/atomic/AtomicInteger;->incrementAndGet()I

    move-result v2

    invoke-virtual {v1, v2}, Ljava/lang/StringBuilder;->append(I)Ljava/lang/StringBuilder;

    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/lang/Thread;->setName(Ljava/lang/String;)V

    const/4 v1, 0x1

    invoke-virtual {v0, v1}, Ljava/lang/Thread;->setDaemon(Z)V

    return-object v0
.end method
'''

THREADS_2 = '''.class final Lcom/perm/kate/KateThreads$2;
.super Ljava/lang/Object;
.source "KateThreads.java"


# interfaces
.implements Ljava/util/concurrent/RejectedExecutionHandler;


# direct methods
.method constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    return-void
.end method


# virtual methods
.method public rejectedExecution(Ljava/lang/Runnable;Ljava/util/concurrent/ThreadPoolExecutor;)V
    .locals 3

    const-string v0, "KateThreads"

    const-string v1, "pool saturated; run in dedicated thread"

    invoke-static {v0, v1}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;)I

    new-instance v0, Ljava/lang/Thread;

    invoke-direct {v0, p1}, Ljava/lang/Thread;-><init>(Ljava/lang/Runnable;)V

    const/4 v1, 0x1

    invoke-virtual {v0, v1}, Ljava/lang/Thread;->setDaemon(Z)V

    invoke-virtual {v0}, Ljava/lang/Thread;->start()V

    return-void
.end method
'''

SESSION_LIST = '''.class public final Lcom/perm/kate/KateSessionList;
.super Ljava/util/ArrayList;
.source "KateSessionList.java"


# direct methods
.method public constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/util/ArrayList;-><init>()V

    return-void
.end method


# virtual methods
.method public declared-synchronized add(Ljava/lang/Object;)Z
    .locals 1

    invoke-super {p0, p1}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z

    move-result v0

    return v0
.end method

.method public declared-synchronized add(ILjava/lang/Object;)V
    .locals 0

    invoke-super {p0, p1, p2}, Ljava/util/ArrayList;->add(ILjava/lang/Object;)V

    return-void
.end method

.method public declared-synchronized clear()V
    .locals 0

    invoke-super {p0}, Ljava/util/ArrayList;->clear()V

    return-void
.end method

.method public declared-synchronized get(I)Ljava/lang/Object;
    .locals 1

    invoke-super {p0, p1}, Ljava/util/ArrayList;->get(I)Ljava/lang/Object;

    move-result-object v0

    return-object v0
.end method

.method public declared-synchronized isEmpty()Z
    .locals 1

    invoke-super {p0}, Ljava/util/ArrayList;->isEmpty()Z

    move-result v0

    return v0
.end method

.method public declared-synchronized iterator()Ljava/util/Iterator;
    .locals 1

    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0, p0}, Ljava/util/ArrayList;-><init>(Ljava/util/Collection;)V

    invoke-virtual {v0}, Ljava/util/ArrayList;->iterator()Ljava/util/Iterator;

    move-result-object v0

    return-object v0
.end method

.method public declared-synchronized remove(I)Ljava/lang/Object;
    .locals 1

    invoke-super {p0, p1}, Ljava/util/ArrayList;->remove(I)Ljava/lang/Object;

    move-result-object v0

    return-object v0
.end method

.method public declared-synchronized remove(Ljava/lang/Object;)Z
    .locals 1

    invoke-super {p0, p1}, Ljava/util/ArrayList;->remove(Ljava/lang/Object;)Z

    move-result v0

    return v0
.end method

.method public declared-synchronized size()I
    .locals 1

    invoke-super {p0}, Ljava/util/ArrayList;->size()I

    move-result v0

    return v0
.end method

.method public declared-synchronized toArray()[Ljava/lang/Object;
    .locals 1

    invoke-super {p0}, Ljava/util/ArrayList;->toArray()[Ljava/lang/Object;

    move-result-object v0

    return-object v0
.end method
'''

SESSION_MAP = '''.class public final Lcom/perm/kate/KateSessionMap;
.super Ljava/util/HashMap;
.source "KateSessionMap.java"


# direct methods
.method public constructor <init>()V
    .locals 0

    invoke-direct {p0}, Ljava/util/HashMap;-><init>()V

    return-void
.end method


# virtual methods
.method public declared-synchronized clear()V
    .locals 0

    invoke-super {p0}, Ljava/util/HashMap;->clear()V

    return-void
.end method

.method public declared-synchronized containsKey(Ljava/lang/Object;)Z
    .locals 1

    invoke-super {p0, p1}, Ljava/util/HashMap;->containsKey(Ljava/lang/Object;)Z

    move-result v0

    return v0
.end method

.method public declared-synchronized entrySet()Ljava/util/Set;
    .locals 2

    new-instance v0, Ljava/util/HashSet;

    invoke-direct {v0}, Ljava/util/HashSet;-><init>()V

    invoke-super {p0}, Ljava/util/HashMap;->entrySet()Ljava/util/Set;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/util/HashSet;->addAll(Ljava/util/Collection;)Z

    return-object v0
.end method

.method public declared-synchronized get(Ljava/lang/Object;)Ljava/lang/Object;
    .locals 1

    invoke-super {p0, p1}, Ljava/util/HashMap;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    return-object v0
.end method

.method public declared-synchronized isEmpty()Z
    .locals 1

    invoke-super {p0}, Ljava/util/HashMap;->isEmpty()Z

    move-result v0

    return v0
.end method

.method public declared-synchronized keySet()Ljava/util/Set;
    .locals 2

    new-instance v0, Ljava/util/HashSet;

    invoke-direct {v0}, Ljava/util/HashSet;-><init>()V

    invoke-super {p0}, Ljava/util/HashMap;->keySet()Ljava/util/Set;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/util/HashSet;->addAll(Ljava/util/Collection;)Z

    return-object v0
.end method

.method public declared-synchronized put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;
    .locals 1

    invoke-super {p0, p1, p2}, Ljava/util/HashMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    return-object v0
.end method

.method public declared-synchronized remove(Ljava/lang/Object;)Ljava/lang/Object;
    .locals 1

    invoke-super {p0, p1}, Ljava/util/HashMap;->remove(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    return-object v0
.end method

.method public declared-synchronized size()I
    .locals 1

    invoke-super {p0}, Ljava/util/HashMap;->size()I

    move-result v0

    return v0
.end method

.method public declared-synchronized values()Ljava/util/Collection;
    .locals 2

    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    invoke-super {p0}, Ljava/util/HashMap;->values()Ljava/util/Collection;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/util/ArrayList;->addAll(Ljava/util/Collection;)Z

    return-object v0
.end method
'''

for name, body in [
    ("KateThreads.smali", THREADS),
    ("KateThreads$1.smali", THREADS_1),
    ("KateThreads$2.smali", THREADS_2),
    ("KateSessionList.smali", SESSION_LIST),
    ("KateSessionMap.smali", SESSION_MAP),
]:
    path = BASE + name
    if os.path.exists(path):
        print("f78: %s — уже есть" % name)
    else:
        with open(path, "w", encoding="utf-8") as f:
            f.write(body)
        print("f78: %s — добавлен" % name)


# --- 2) KApplication: синхронизированные коллекции --------------------------

p = BASE + "KApplication.smali"
s = load(p)
if "Lcom/perm/kate/KateSessionList;" not in s:
    s = sub1(s,
        '''    .line 70
    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    sput-object v0, Lcom/perm/kate/KApplication;->sessions:Ljava/util/ArrayList;
''',
        '''    .line 70
    # f78_threads_state: список сессий с синхронизацией
    new-instance v0, Lcom/perm/kate/KateSessionList;

    invoke-direct {v0}, Lcom/perm/kate/KateSessionList;-><init>()V

    sput-object v0, Lcom/perm/kate/KApplication;->sessions:Ljava/util/ArrayList;
''',
        "KApplication sessions init")
    print("f78: KApplication.sessions — KateSessionList")
else:
    print("f78: KApplication.sessions — уже применён")

if "Lcom/perm/kate/KateSessionMap;" not in s:
    s = sub1(s,
        '''    .line 137
    new-instance v0, Ljava/util/HashMap;

    invoke-direct {v0}, Ljava/util/HashMap;-><init>()V

    sput-object v0, Lcom/perm/kate/KApplication;->group_sessions:Ljava/util/HashMap;
''',
        '''    .line 137
    # f78_threads_state: карта групповых сессий с синхронизацией
    new-instance v0, Lcom/perm/kate/KateSessionMap;

    invoke-direct {v0}, Lcom/perm/kate/KateSessionMap;-><init>()V

    sput-object v0, Lcom/perm/kate/KApplication;->group_sessions:Ljava/util/HashMap;
''',
        "KApplication group_sessions init")
    print("f78: KApplication.group_sessions — KateSessionMap")
else:
    print("f78: KApplication.group_sessions — уже применён")

if "не копим null-записи" not in s:
    s = sub1(s,
        '''    .line 170
    sget-object v2, Lcom/perm/kate/KApplication;->group_sessions:Ljava/util/HashMap;

    const/4 v3, 0x0

    invoke-virtual {v2, v1, v3}, Ljava/util/HashMap;->put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;
''',
        '''    .line 170
    sget-object v2, Lcom/perm/kate/KApplication;->group_sessions:Ljava/util/HashMap;

    # f78_threads_state: не копим null-записи
    invoke-virtual {v2, v1}, Ljava/util/HashMap;->remove(Ljava/lang/Object;)Ljava/lang/Object;
''',
        "KApplication removeGroupSessions")
    print("f78: removeGroupSessions — remove()")
else:
    print("f78: removeGroupSessions — уже применён")
save(p, s)


# --- 3) MessageSendQueueManager: очистка и синхронизированная карта ---------

p = BASE + "MessageSendQueueManager.smali"
s = load(p)
if "Lcom/perm/kate/KateSessionMap;" not in s:
    s = sub1(s,
        '''    .line 7
    new-instance v0, Ljava/util/HashMap;

    invoke-direct {v0}, Ljava/util/HashMap;-><init>()V

    sput-object v0, Lcom/perm/kate/MessageSendQueueManager;->map:Ljava/util/HashMap;
''',
        '''    .line 7
    # f78_threads_state: очередь под синхронизированной картой
    new-instance v0, Lcom/perm/kate/KateSessionMap;

    invoke-direct {v0}, Lcom/perm/kate/KateSessionMap;-><init>()V

    sput-object v0, Lcom/perm/kate/MessageSendQueueManager;->map:Ljava/util/HashMap;
''',
        "MessageSendQueueManager map init")
    print("f78: MessageSendQueueManager.map — KateSessionMap")
else:
    print("f78: MessageSendQueueManager.map — уже применён")

if "method public static clearForMid" not in s:
    s += '''
.method public static clear()V
    .locals 1

    sget-object v0, Lcom/perm/kate/MessageSendQueueManager;->map:Ljava/util/HashMap;

    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V

    return-void
.end method

.method public static clearForMid(Ljava/lang/String;)V
    .locals 5

    if-nez p0, :cond_0

    return-void

    :cond_0
    new-instance v0, Ljava/lang/StringBuilder;

    invoke-direct {v0}, Ljava/lang/StringBuilder;-><init>()V

    const-string v1, "_"

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0, p0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    sget-object v1, Lcom/perm/kate/MessageSendQueueManager;->map:Ljava/util/HashMap;

    invoke-virtual {v1}, Ljava/util/HashMap;->keySet()Ljava/util/Set;

    move-result-object v1

    invoke-interface {v1}, Ljava/util/Set;->iterator()Ljava/util/Iterator;

    move-result-object v1

    :cond_1
    :goto_0
    invoke-interface {v1}, Ljava/util/Iterator;->hasNext()Z

    move-result v2

    if-eqz v2, :cond_2

    invoke-interface {v1}, Ljava/util/Iterator;->next()Ljava/lang/Object;

    move-result-object v2

    check-cast v2, Ljava/lang/String;

    invoke-virtual {v2, v0}, Ljava/lang/String;->contains(Ljava/lang/CharSequence;)Z

    move-result v3

    if-eqz v3, :cond_1

    sget-object v3, Lcom/perm/kate/MessageSendQueueManager;->map:Ljava/util/HashMap;

    invoke-virtual {v3, v2}, Ljava/util/HashMap;->remove(Ljava/lang/Object;)Ljava/lang/Object;

    goto :goto_0

    :cond_2
    return-void
.end method
'''
    print("f78: MessageSendQueueManager — clear/clearForMid")
else:
    print("f78: MessageSendQueueManager — уже применён")
save(p, s)


# --- 4) Очистка очередей при выходе -----------------------------------------

p = BASE + "MainActivity.smali"
s = load(p)
if "MessageSendQueueManager;->clear()V" not in s:
    s = sub1(s,
        '''    .line 1075
    sget-object v0, Lcom/perm/kate/KApplication;->group_sessions:Ljava/util/HashMap;

    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V

    return-void
''',
        '''    .line 1075
    sget-object v0, Lcom/perm/kate/KApplication;->group_sessions:Ljava/util/HashMap;

    invoke-virtual {v0}, Ljava/util/HashMap;->clear()V

    # f78_threads_state: очереди отправки не переживают логаут
    invoke-static {}, Lcom/perm/kate/MessageSendQueueManager;->clear()V

    return-void
''',
        "MainActivity logoutAllAccounts")
    print("f78: MainActivity.logoutAllAccounts — clear()")
else:
    print("f78: MainActivity.logoutAllAccounts — уже применён")
save(p, s)

p = BASE + "AccountsActivity.smali"
s = load(p)
if "MessageSendQueueManager;->clearForMid" not in s:
    s = sub1(s,
        '''    .line 186
    iget-object p1, v1, Lcom/perm/kate/account/Account;->mid:Ljava/lang/String;

    invoke-static {p1}, Lcom/perm/kate/KApplication;->removeGroupSessions(Ljava/lang/String;)V

    .line 187
''',
        '''    .line 186
    iget-object p1, v1, Lcom/perm/kate/account/Account;->mid:Ljava/lang/String;

    invoke-static {p1}, Lcom/perm/kate/KApplication;->removeGroupSessions(Ljava/lang/String;)V

    # f78_threads_state: очередь удалённого аккаунта не течёт
    invoke-static {p1}, Lcom/perm/kate/MessageSendQueueManager;->clearForMid(Ljava/lang/String;)V

    .line 187
''',
        "AccountsActivity removeAccount")
    print("f78: AccountsActivity.removeAccount — clearForMid()")
else:
    print("f78: AccountsActivity.removeAccount — уже применён")
save(p, s)


# --- 5) Guard'ы getActivity() в фоновых путях -------------------------------

p = BASE + "MessageThreadFragment.smali"
s = load(p)
if "f78_mtf_refresh_ok" not in s:
    s = sub1(s,
        '''.method public final refresh(I)V
    .locals 13

    const/4 v0, 0x1
''',
        '''.method public final refresh(I)V
    .locals 13

    # f78_threads_state: refresh из фонового потока после onDetach
    invoke-virtual {p0}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v0

    if-nez v0, :f78_mtf_refresh_ok

    return-void

    :f78_mtf_refresh_ok
    const/4 v0, 0x1
''',
        "MessageThreadFragment.refresh guard")
    print("f78: MessageThreadFragment.refresh — guard")
else:
    print("f78: MessageThreadFragment.refresh — уже применён")
save(p, s)

p = BASE + "MessageThreadFragment$11.smali"
s = load(p)
if "f78_mtf_ready_ok" not in s:
    s = sub1(s,
        '''.method public ready(Ljava/lang/Object;)V
    .locals 13

    .line 865
    move-object v1, p1
''',
        '''.method public ready(Ljava/lang/Object;)V
    .locals 13

    # f78_threads_state: колбэк пришёл после onDetach
    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$11;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {v0}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v0

    if-nez v0, :f78_mtf_ready_ok

    return-void

    :f78_mtf_ready_ok
    .line 865
    move-object v1, p1
''',
        "MessageThreadFragment$11.ready guard")
    print("f78: MessageThreadFragment$11.ready — guard")
else:
    print("f78: MessageThreadFragment$11.ready — уже применён")

if "f78_mtf_error_ok" not in s:
    s = sub1(s,
        '''    .line 900
    invoke-super {p0, p1}, Lcom/perm/kate/session/Callback;->error(Ljava/lang/Throwable;)V

    .line 901
''',
        '''    .line 900
    invoke-super {p0, p1}, Lcom/perm/kate/session/Callback;->error(Ljava/lang/Throwable;)V

    # f78_threads_state: фрагмент уже откреплён
    iget-object v0, p0, Lcom/perm/kate/MessageThreadFragment$11;->this$0:Lcom/perm/kate/MessageThreadFragment;

    invoke-virtual {v0}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v0

    if-nez v0, :f78_mtf_error_ok

    return-void

    :f78_mtf_error_ok
    .line 901
''',
        "MessageThreadFragment$11.error guard")
    print("f78: MessageThreadFragment$11.error — guard")
else:
    print("f78: MessageThreadFragment$11.error — уже применён")
save(p, s)

p = BASE + "NewsFragment$5$1.smali"
s = load(p)
if "f78_nf_cursor_ok" not in s:
    s = sub1(s,
        '''.method public run()V
    .locals 2

    .line 512
    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5$1;->val$ns:Lcom/perm/kate/api/Newsfeed;
''',
        '''.method public run()V
    .locals 2

    # f78_threads_state: лента уже откреплена
    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5$1;->this$1:Lcom/perm/kate/NewsFragment$5;

    iget-object v0, v0, Lcom/perm/kate/NewsFragment$5;->this$0:Lcom/perm/kate/NewsFragment;

    invoke-virtual {v0}, Landroidx/fragment/app/Fragment;->getActivity()Landroidx/fragment/app/FragmentActivity;

    move-result-object v0

    if-nez v0, :f78_nf_cursor_ok

    return-void

    :f78_nf_cursor_ok
    .line 512
    iget-object v0, p0, Lcom/perm/kate/NewsFragment$5$1;->val$ns:Lcom/perm/kate/api/Newsfeed;
''',
        "NewsFragment$5$1.run guard")
    print("f78: NewsFragment$5$1.run — guard")
else:
    print("f78: NewsFragment$5$1.run — уже применён")
save(p, s)


# --- 6) Горячие Thread.start() -> пул ---------------------------------------

HOT_PREFIXES = (
    "MessageThreadFragment",
    "NewsFragment",
    "EditProfileActivity",
)
START_RE = re.compile(
    r"invoke-virtual \{([vp]\d+)\}, Ljava/lang/Thread;->start\(\)V"
)
POOL_CALL = "invoke-static {\\1}, Lcom/perm/kate/KateThreads;->start(Ljava/lang/Thread;)V"

replaced_total = 0
for name in sorted(os.listdir(BASE)):
    if not name.endswith(".smali"):
        continue
    if not name.startswith(HOT_PREFIXES):
        continue
    p = BASE + name
    s = load(p)
    if "Lcom/perm/kate/KateThreads;->start" in s:
        continue
    new_s, n = START_RE.subn(POOL_CALL, s)
    if n:
        save(p, new_s)
        replaced_total += n
        print("f78: %s — %d Thread.start → пул" % (name, n))
if not replaced_total:
    print("f78: Thread.start — уже применён")

print("f78: готово")
PYEOF
