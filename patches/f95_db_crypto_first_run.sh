#!/bin/sh
# патч f95: одноразовый выбор шифрования БД при первом запуске
#
# Проблема: f54 добавляет шифрование БД, но по умолчанию оно выключено, и
# пользователь может не найти переключатель в настройках. При этом молча
# включать шифрование без согласия нельзя: потеря ключа Keystore делает
# историю нечитаемой.
#
# Решение: при запуске MainActivity.onCreate вызывается
# DbCryptoFirstRun.maybePrompt(this). На API 23+, пока в default
# SharedPreferences (их же читает f54 и настройки) нет ни key_encrypt_db,
# ни key_encrypt_db_asked, один раз показывается неотменяемый диалог:
#   «Включить» -> key_encrypt_db=true, key_encrypt_db_asked=true,
#                 фоновая миграция существующей БД через DbCryptoMigrator (f54);
#   «Нет»      -> key_encrypt_db=false, key_encrypt_db_asked=true.
# Повторно в процессе и после выбора диалог не показывается. Дефолт f54 до
# ответа остаётся false — без согласия данные не шифруются. Сбой показа
# ловится в try/catch Throwable и не роняет приложение.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

BASE = "decode/smali/com/perm/kate/"
HELPER = BASE + "DbCryptoFirstRun.smali"
MAIN = BASE + "MainActivity.smali"
MARK = "f95_db_crypto_first_run"

HELPER_SOURCE = '''.class public final Lcom/perm/kate/DbCryptoFirstRun;
.super Ljava/lang/Object;
.source "DbCryptoFirstRun.java"

# interfaces
.implements Landroid/content/DialogInterface$OnClickListener;


# static fields
.field private static shown:Z


# instance fields
.field private final activity:Landroid/app/Activity;


# direct methods
.method static constructor <clinit>()V
    .locals 0

    return-void
.end method

.method private constructor <init>(Landroid/app/Activity;)V
    .locals 0

    invoke-direct {p0}, Ljava/lang/Object;-><init>()V

    iput-object p1, p0, Lcom/perm/kate/DbCryptoFirstRun;->activity:Landroid/app/Activity;

    return-void
.end method

.method public static maybePrompt(Landroid/app/Activity;)V
    .locals 3

    if-eqz p0, :mp_ret

    sget v0, Landroid/os/Build$VERSION;->SDK_INT:I

    const/16 v1, 0x17

    if-lt v0, v1, :mp_ret

    sget-boolean v0, Lcom/perm/kate/DbCryptoFirstRun;->shown:Z

    if-nez v0, :mp_ret

    const/4 v0, 0x1

    sput-boolean v0, Lcom/perm/kate/DbCryptoFirstRun;->shown:Z

    :try_start_mp
    invoke-static {p0}, Lcom/perm/kate/DbCryptoFirstRun;->showPrompt(Landroid/app/Activity;)V
    :try_end_mp
    .catch Ljava/lang/Throwable; {:try_start_mp .. :try_end_mp} :mp_err

    return-void

    :mp_err
    move-exception v0

    const/4 v1, 0x0

    sput-boolean v1, Lcom/perm/kate/DbCryptoFirstRun;->shown:Z

    const-string v1, "Kate.DbCrypto"

    const-string v2, "prompt failed"

    invoke-static {v1, v2, v0}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I

    :mp_ret
    return-void
.end method

.method private static showPrompt(Landroid/app/Activity;)V
    .locals 3

    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v0

    const-string v1, "key_encrypt_db"

    invoke-interface {v0, v1}, Landroid/content/SharedPreferences;->contains(Ljava/lang/String;)Z

    move-result v2

    if-eqz v2, :sp_check_asked

    return-void

    :sp_check_asked
    const-string v1, "key_encrypt_db_asked"

    invoke-interface {v0, v1}, Landroid/content/SharedPreferences;->contains(Ljava/lang/String;)Z

    move-result v2

    if-eqz v2, :sp_build

    return-void

    :sp_build
    new-instance v1, Lcom/perm/kate/DbCryptoFirstRun;

    invoke-direct {v1, p0}, Lcom/perm/kate/DbCryptoFirstRun;-><init>(Landroid/app/Activity;)V

    new-instance v0, Landroid/app/AlertDialog$Builder;

    invoke-direct {v0, p0}, Landroid/app/AlertDialog$Builder;-><init>(Landroid/content/Context;)V

    const-string v2, "Шифрование сообщений"

    invoke-virtual {v0, v2}, Landroid/app/AlertDialog$Builder;->setTitle(Ljava/lang/CharSequence;)Landroid/app/AlertDialog$Builder;

    const-string v2, "Шифровать текст сообщений в локальной базе? Ключ хранится в Android Keystore; при его потере история будет нечитаема."

    invoke-virtual {v0, v2}, Landroid/app/AlertDialog$Builder;->setMessage(Ljava/lang/CharSequence;)Landroid/app/AlertDialog$Builder;

    const-string v2, "Включить"

    invoke-virtual {v0, v2, v1}, Landroid/app/AlertDialog$Builder;->setPositiveButton(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;

    const-string v2, "Нет"

    invoke-virtual {v0, v2, v1}, Landroid/app/AlertDialog$Builder;->setNegativeButton(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;

    invoke-virtual {v0}, Landroid/app/AlertDialog$Builder;->create()Landroid/app/AlertDialog;

    move-result-object v0

    const/4 v2, 0x0

    invoke-virtual {v0, v2}, Landroid/app/AlertDialog;->setCanceledOnTouchOutside(Z)V

    invoke-virtual {v0, v2}, Landroid/app/AlertDialog;->setCancelable(Z)V

    invoke-virtual {v0}, Landroid/app/AlertDialog;->show()V

    return-void
.end method


# virtual methods
.method public onClick(Landroid/content/DialogInterface;I)V
    .locals 4

    iget-object v0, p0, Lcom/perm/kate/DbCryptoFirstRun;->activity:Landroid/app/Activity;

    if-eqz v0, :oc_ret

    invoke-static {v0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v0

    invoke-interface {v0}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;

    move-result-object v0

    const-string v1, "key_encrypt_db_asked"

    const/4 v2, 0x1

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences$Editor;->putBoolean(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;

    move-result-object v0

    const/4 v1, -0x1

    if-ne p2, v1, :oc_disable

    const-string v1, "key_encrypt_db"

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences$Editor;->putBoolean(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;

    move-result-object v0

    invoke-interface {v0}, Landroid/content/SharedPreferences$Editor;->commit()Z

    move-result v0

    iget-object v0, p0, Lcom/perm/kate/DbCryptoFirstRun;->activity:Landroid/app/Activity;

    invoke-static {v0, v2}, Lcom/perm/kate/db/DbCryptoMigrator;->start(Landroid/content/Context;Z)V

    return-void

    :oc_disable
    const-string v1, "key_encrypt_db"

    const/4 v3, 0x0

    invoke-interface {v0, v1, v3}, Landroid/content/SharedPreferences$Editor;->putBoolean(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;

    move-result-object v0

    invoke-interface {v0}, Landroid/content/SharedPreferences$Editor;->commit()Z

    move-result v0

    :oc_ret
    return-void
.end method
'''

with open(HELPER, "w", encoding="utf-8") as f:
    f.write(HELPER_SOURCE)
print("f95 DbCryptoFirstRun: создан/обновлён")

with open(MAIN, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f95 MainActivity: уже применён")
else:
    old = '''    .line 227
    :cond_e
    invoke-static {}, Lcom/perm/utils/OnlineFriends;->start()V

    return-void
.end method'''
    new = '''    .line 227
    :cond_e
    invoke-static {}, Lcom/perm/utils/OnlineFriends;->start()V

    # f95_db_crypto_first_run: одноразовый выбор шифрования БД
    invoke-static {p0}, Lcom/perm/kate/DbCryptoFirstRun;->maybePrompt(Landroid/app/Activity;)V

    return-void
.end method'''
    assert s.count(old) == 1, "f95: якорь конца MainActivity.onCreate не найден/не уникален"
    s = s.replace(old, new, 1)
    with open(MAIN, "w", encoding="utf-8") as f:
        f.write(s)
    print("f95 MainActivity: вызов добавлен")
PYEOF
