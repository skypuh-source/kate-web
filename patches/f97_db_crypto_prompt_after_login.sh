#!/bin/sh
# патч f97: выбор шифрования БД (f95) — только при наличии сессии
#
# Проблема f95: MainActivity.onCreate без аккаунта запускает AccountsActivity ->
# LoginActivity, а затем всё равно вызывает DbCryptoFirstRun.maybePrompt(this).
# Диалог создаётся на уходящем MainActivity и теряется (WindowLeaked); если
# пользователь входит в том же процессе, статический shown=true не даёт
# показать диалог повторно до перезапуска.
#
# Решение: maybePrompt сразу выходит, пока KApplication.session == null (не
# выставляя shown); после успешного входа MainActivity.onActivityResult
# вызывает maybePrompt — диалог показывается уже на активном экране.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
HELPER = "decode/smali/com/perm/kate/DbCryptoFirstRun.smali"
MAIN = "decode/smali/com/perm/kate/MainActivity.smali"
MARK = "f97_db_crypto_prompt_after_login"

with open(HELPER, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f97 DbCryptoFirstRun: уже применён")
else:
    old = """.method public static maybePrompt(Landroid/app/Activity;)V
    .locals 3

    if-eqz p0, :mp_ret

    sget v0, Landroid/os/Build$VERSION;->SDK_INT:I"""
    new = """.method public static maybePrompt(Landroid/app/Activity;)V
    .locals 3

    # f97_db_crypto_prompt_after_login: не показывать диалог без сессии
    if-eqz p0, :mp_ret

    sget-object v0, Lcom/perm/kate/KApplication;->session:Lcom/perm/kate/session/Session;

    if-eqz v0, :mp_ret

    sget v0, Landroid/os/Build$VERSION;->SDK_INT:I"""
    if old not in s:
        raise SystemExit("f97: не найден якорь maybePrompt в DbCryptoFirstRun")
    s = s.replace(old, new, 1)
    with open(HELPER, "w", encoding="utf-8") as f:
        f.write(s)
    print("f97 DbCryptoFirstRun: добавлена проверка сессии")

with open(MAIN, encoding="utf-8") as f:
    s = f.read()

if MARK in s:
    print("f97 MainActivity: уже применён")
else:
    old = """    :cond_5
    :goto_3
    invoke-super {p0, p1, p2, p3}, Landroidx/fragment/app/FragmentActivity;->onActivityResult(IILandroid/content/Intent;)V

    return-void
.end method

.method public onBackPressed()V"""
    new = """    :cond_5
    :goto_3
    invoke-super {p0, p1, p2, p3}, Landroidx/fragment/app/FragmentActivity;->onActivityResult(IILandroid/content/Intent;)V

    # f97_db_crypto_prompt_after_login: показать выбор шифрования после входа
    invoke-static {p0}, Lcom/perm/kate/DbCryptoFirstRun;->maybePrompt(Landroid/app/Activity;)V

    return-void
.end method

.method public onBackPressed()V"""
    if old not in s:
        raise SystemExit("f97: не найден якорь onActivityResult в MainActivity")
    s = s.replace(old, new, 1)
    with open(MAIN, "w", encoding="utf-8") as f:
        f.write(s)
    print("f97 MainActivity: добавлен вызов maybePrompt в onActivityResult")
PYEOF
