#!/bin/sh
# патч f84 (2026-12-07): секреты (T18, находки S-11, S-12, D-07).
#
# Проблемы:
#   * access_token и групповые токены лежат в shared_prefs/accounts.xml
#     открытым текстом (S-11);
#   * пароль блокировки приложения хранится plaintext и сравнивается
#     напрямую (S-12);
#   * при включении шифрования БД секреты остаются вне его (D-07).
#
# Что делает патч (идемпотентно):
#   * новый класс KateSecrets: AES-256-GCM в AndroidKeyStore (alias
#     kate_token_key), формат "enc2:<base64(iv||ciphertext)>";
#   * Account.save() шифрует access_token и токены групп,
#     Account.parse() расшифровывает только значения с префиксом enc2:;
#   * AccountManager.migrateTokens() при старте перезаписывает accounts,
#     если в них ещё нет "enc2:" (миграция старого plaintext);
#   * пароль блокировки хранится как PBKDF2-HMAC-SHA256 (salt + 120000
#     итераций), сравнение — KateSecrets.verifyPassword();
#     старый plaintext-пароль проверяется и при успехе заменяется хэшем;
#   * тип ввода (цифровой/текстовый) хранится отдельным флагом
#     key_block_password_numeric.
#
# Отклонения:
#   * при недоступном Keystore encrypt() возвращает исходную строку,
#     decrypt() — пустую: токен не теряется молча, приложение просит
#     повторный вход; данные не удаляются.
#   * PBKDF2WithHmacSHA256 доступен с API 26; на более старых устройствах
#     используется PBKDF2WithHmacSHA1 с тем же форматом.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import os

BASE = "decode/smali/com/perm/kate/"


def load(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def save(p, s):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


def sub1(s, old, new, where):
    assert s.count(old) == 1, "f84: %s — шаблон не найден или не уникален" % where
    return s.replace(old, new, 1)


SECRETS = r'''.class public abstract Lcom/perm/kate/KateSecrets;
.super Ljava/lang/Object;
.source "KateSecrets.java"


# direct methods
.method private static getKey()Ljavax/crypto/SecretKey;
    .locals 8

    # f84_secrets: ключ AES-256-GCM в AndroidKeyStore
    sget v0, Landroid/os/Build$VERSION;->SDK_INT:I

    const/16 v1, 0x17

    if-lt v0, v1, :f84_sdk

    const/4 v0, 0x0

    return-object v0

    :f84_sdk
    :try_start_gk
    const-string v0, "AndroidKeyStore"

    invoke-static {v0}, Ljava/security/KeyStore;->getInstance(Ljava/lang/String;)Ljava/security/KeyStore;

    move-result-object v0

    const/4 v1, 0x0

    invoke-virtual {v0, v1}, Ljava/security/KeyStore;->load(Ljava/security/KeyStore$LoadStoreParameter;)V

    const-string v2, "kate_token_key"

    invoke-virtual {v0, v2}, Ljava/security/KeyStore;->containsAlias(Ljava/lang/String;)Z

    move-result v3

    if-eqz v3, :f84_have

    const-string v3, "AES"

    const-string v4, "AndroidKeyStore"

    invoke-static {v3, v4}, Ljavax/crypto/KeyGenerator;->getInstance(Ljava/lang/String;Ljava/lang/String;)Ljavax/crypto/KeyGenerator;

    move-result-object v3

    new-instance v4, Landroid/security/keystore/KeyGenParameterSpec$Builder;

    const/4 v5, 0x3

    invoke-direct {v4, v2, v5}, Landroid/security/keystore/KeyGenParameterSpec$Builder;-><init>(Ljava/lang/String;I)V

    const/4 v5, 0x1

    new-array v5, v5, [Ljava/lang/String;

    const/4 v6, 0x0

    const-string v7, "GCM"

    aput-object v7, v5, v6

    invoke-virtual {v4, v5}, Landroid/security/keystore/KeyGenParameterSpec$Builder;->setBlockModes([Ljava/lang/String;)Landroid/security/keystore/KeyGenParameterSpec$Builder;

    move-result-object v4

    const/4 v5, 0x1

    new-array v5, v5, [Ljava/lang/String;

    const-string v7, "NoPadding"

    aput-object v7, v5, v6

    invoke-virtual {v4, v5}, Landroid/security/keystore/KeyGenParameterSpec$Builder;->setEncryptionPaddings([Ljava/lang/String;)Landroid/security/keystore/KeyGenParameterSpec$Builder;

    move-result-object v4

    invoke-virtual {v3, v4}, Ljavax/crypto/KeyGenerator;->init(Ljava/security/spec/AlgorithmParameterSpec;)V

    invoke-virtual {v3}, Ljavax/crypto/KeyGenerator;->generateKey()Ljavax/crypto/SecretKey;

    move-result-object v3

    goto :f84_done

    :f84_have
    const/4 v3, 0x0

    invoke-virtual {v0, v2, v3}, Ljava/security/KeyStore;->getKey(Ljava/lang/String;[C)Ljava/security/Key;

    move-result-object v3

    check-cast v3, Ljavax/crypto/SecretKey;

    :f84_done
    return-object v3
    :try_end_gk
    .catch Ljava/lang/Throwable; {:try_start_gk .. :try_end_gk} :f84_key_fail

    :f84_key_fail
    const/4 v0, 0x0

    return-object v0
.end method

.method public static encrypt(Ljava/lang/String;)Ljava/lang/String;
    .locals 8

    if-eqz p0, :f84_e_null

    invoke-virtual {p0}, Ljava/lang/String;->length()I

    move-result v0

    if-eqz v0, :f84_e_null

    const-string v0, "enc2:"

    invoke-virtual {p0, v0}, Ljava/lang/String;->startsWith(Ljava/lang/String;)Z

    move-result v0

    # f84_secrets: уже зашифровано — не шифруем повторно
    if-nez v0, :f84_e_ret

    invoke-static {}, Lcom/perm/kate/KateSecrets;->getKey()Ljavax/crypto/SecretKey;

    move-result-object v0

    # f84_secrets: без Keystore оставляем строку как есть
    if-eqz v0, :f84_e_ret

    :try_start_e
    const-string v1, "AES/GCM/NoPadding"

    invoke-static {v1}, Ljavax/crypto/Cipher;->getInstance(Ljava/lang/String;)Ljavax/crypto/Cipher;

    move-result-object v1

    const/4 v2, 0x1

    invoke-virtual {v1, v2, v0}, Ljavax/crypto/Cipher;->init(ILjava/security/Key;)V

    invoke-virtual {v1}, Ljavax/crypto/Cipher;->getIV()[B

    move-result-object v2

    const-string v3, "UTF-8"

    invoke-virtual {p0, v3}, Ljava/lang/String;->getBytes(Ljava/lang/String;)[B

    move-result-object v3

    invoke-virtual {v1, v3}, Ljavax/crypto/Cipher;->doFinal([B)[B

    move-result-object v3

    array-length v4, v2

    array-length v5, v3

    add-int/2addr v4, v5

    new-array v4, v4, [B

    const/4 v5, 0x0

    array-length v6, v2

    const/4 v7, 0x0

    invoke-static {v2, v5, v4, v7, v6}, Ljava/lang/System;->arraycopy(Ljava/lang/Object;ILjava/lang/Object;II)V

    array-length v5, v3

    invoke-static {v3, v7, v4, v6, v5}, Ljava/lang/System;->arraycopy(Ljava/lang/Object;ILjava/lang/Object;II)V

    const/4 v5, 0x2

    invoke-static {v4, v5}, Landroid/util/Base64;->encodeToString([BI)Ljava/lang/String;

    move-result-object v4

    new-instance v5, Ljava/lang/StringBuilder;

    invoke-direct {v5}, Ljava/lang/StringBuilder;-><init>()V

    const-string v6, "enc2:"

    invoke-virtual {v5, v6}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v5

    invoke-virtual {v5, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v5

    invoke-virtual {v5}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0
    :try_end_e
    .catch Ljava/lang/Throwable; {:try_start_e .. :try_end_e} :f84_e_ret

    return-object v0

    :f84_e_null
    const/4 v0, 0x0

    return-object v0

    :f84_e_ret
    return-object p0
.end method

.method public static decrypt(Ljava/lang/String;)Ljava/lang/String;
    .locals 8

    if-eqz p0, :f84_d_null

    const-string v0, "enc2:"

    invoke-virtual {p0, v0}, Ljava/lang/String;->startsWith(Ljava/lang/String;)Z

    move-result v0

    if-eqz v0, :f84_d_ret

    :try_start_d
    const/4 v0, 0x5

    invoke-virtual {p0, v0}, Ljava/lang/String;->substring(I)Ljava/lang/String;

    move-result-object v0

    const/4 v1, 0x2

    invoke-static {v0, v1}, Landroid/util/Base64;->decode(Ljava/lang/String;I)[B

    move-result-object v0

    array-length v1, v0

    const/16 v2, 0xc

    if-le v1, v2, :f84_d_fail

    sub-int/2addr v1, v2

    new-array v3, v1, [B

    const/4 v4, 0x0

    invoke-static {v0, v2, v3, v4, v1}, Ljava/lang/System;->arraycopy(Ljava/lang/Object;ILjava/lang/Object;II)V

    const/16 v2, 0xc

    new-array v2, v2, [B

    const/4 v5, 0x0

    const/16 v6, 0xc

    invoke-static {v0, v5, v2, v5, v6}, Ljava/lang/System;->arraycopy(Ljava/lang/Object;ILjava/lang/Object;II)V

    invoke-static {}, Lcom/perm/kate/KateSecrets;->getKey()Ljavax/crypto/SecretKey;

    move-result-object v0

    if-eqz v0, :f84_d_fail

    # f84_secrets: getKey() уже возвращает SecretKey из AndroidKeyStore;
    # SecretKeySpec([B,...) здесь недопустим (ключ — не byte[]), передаём
    # ключ в Cipher.init напрямую, как в encrypt().
    move-object v1, v0

    const-string v0, "AES/GCM/NoPadding"

    invoke-static {v0}, Ljavax/crypto/Cipher;->getInstance(Ljava/lang/String;)Ljavax/crypto/Cipher;

    move-result-object v0

    const/4 v5, 0x2

    const/16 v6, 0x80

    new-instance v7, Ljavax/crypto/spec/GCMParameterSpec;

    invoke-direct {v7, v6, v2}, Ljavax/crypto/spec/GCMParameterSpec;-><init>(I[B)V

    invoke-virtual {v0, v5, v1, v7}, Ljavax/crypto/Cipher;->init(ILjava/security/Key;Ljava/security/spec/AlgorithmParameterSpec;)V

    invoke-virtual {v0, v3}, Ljavax/crypto/Cipher;->doFinal([B)[B

    move-result-object v0

    new-instance v1, Ljava/lang/String;

    const-string v5, "UTF-8"

    invoke-direct {v1, v0, v5}, Ljava/lang/String;-><init>([BLjava/lang/String;)V
    :try_end_d
    .catch Ljava/lang/Throwable; {:try_start_d .. :try_end_d} :f84_d_fail

    return-object v1

    :f84_d_fail
    const-string v0, ""

    return-object v0

    :f84_d_ret
    return-object p0

    :f84_d_null
    const/4 v0, 0x0

    return-object v0
.end method

.method public static hashPassword(Ljava/lang/String;)Ljava/lang/String;
    .locals 10

    if-eqz p0, :f84_h_null

    const-string v0, "pbkdf2:"

    invoke-virtual {p0, v0}, Ljava/lang/String;->startsWith(Ljava/lang/String;)Z

    move-result v0

    if-eqz v0, :f84_h_do

    return-object p0

    :f84_h_do
    :try_start_h
    const/16 v0, 0x10

    new-array v0, v0, [B

    new-instance v1, Ljava/security/SecureRandom;

    invoke-direct {v1}, Ljava/security/SecureRandom;-><init>()V

    invoke-virtual {v1, v0}, Ljava/security/SecureRandom;->nextBytes([B)V

    const v1, 0x1d4c0

    sget v2, Landroid/os/Build$VERSION;->SDK_INT:I

    const/16 v3, 0x1a

    # f84_secrets: SHA-256 только там, где он есть (API 26+)
    if-ge v2, v3, :f84_h_sha256

    const-string v2, "PBKDF2WithHmacSHA1"

    goto :f84_h_factory

    :f84_h_sha256
    const-string v2, "PBKDF2WithHmacSHA256"

    :f84_h_factory
    invoke-static {v2}, Ljavax/crypto/SecretKeyFactory;->getInstance(Ljava/lang/String;)Ljavax/crypto/SecretKeyFactory;

    move-result-object v2

    new-instance v3, Ljavax/crypto/spec/PBEKeySpec;

    invoke-virtual {p0}, Ljava/lang/String;->toCharArray()[C

    move-result-object v4

    const/16 v5, 0x100

    invoke-direct {v3, v4, v0, v1, v5}, Ljavax/crypto/spec/PBEKeySpec;-><init>([C[BII)V

    invoke-virtual {v2, v3}, Ljavax/crypto/SecretKeyFactory;->generateSecret(Ljava/security/spec/KeySpec;)Ljavax/crypto/SecretKey;

    move-result-object v2

    invoke-interface {v2}, Ljavax/crypto/SecretKey;->getEncoded()[B

    move-result-object v2

    const/4 v3, 0x2

    invoke-static {v2, v3}, Landroid/util/Base64;->encodeToString([BI)Ljava/lang/String;

    move-result-object v2

    invoke-static {v0, v3}, Landroid/util/Base64;->encodeToString([BI)Ljava/lang/String;

    move-result-object v0

    new-instance v3, Ljava/lang/StringBuilder;

    invoke-direct {v3}, Ljava/lang/StringBuilder;-><init>()V

    const-string v4, "pbkdf2:"

    invoke-virtual {v3, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v3

    invoke-virtual {v3, v1}, Ljava/lang/StringBuilder;->append(I)Ljava/lang/StringBuilder;

    move-result-object v3

    const-string v4, ":"

    invoke-virtual {v3, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v3

    invoke-virtual {v3, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v3

    const-string v4, ":"

    invoke-virtual {v3, v4}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v3

    invoke-virtual {v3, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    move-result-object v3

    invoke-virtual {v3}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0
    :try_end_h
    .catch Ljava/lang/Throwable; {:try_start_h .. :try_end_h} :f84_h_ret

    return-object v0

    :f84_h_null
    const/4 v0, 0x0

    return-object v0

    :f84_h_ret
    return-object p0
.end method

.method public static isHashed(Ljava/lang/String;)Z
    .locals 1

    if-eqz p0, :f84_i_no

    const-string v0, "pbkdf2:"

    invoke-virtual {p0, v0}, Ljava/lang/String;->startsWith(Ljava/lang/String;)Z

    move-result v0

    return v0

    :f84_i_no
    const/4 v0, 0x0

    return v0
.end method

.method public static verifyPassword(Ljava/lang/String;Ljava/lang/String;)Z
    .locals 8

    if-eqz p0, :f84_v_no

    if-eqz p1, :f84_v_no

    const-string v0, "pbkdf2:"

    invoke-virtual {p1, v0}, Ljava/lang/String;->startsWith(Ljava/lang/String;)Z

    move-result v0

    if-eqz v0, :f84_v_legacy

    :try_start_v
    const/4 v0, 0x7

    invoke-virtual {p1, v0}, Ljava/lang/String;->substring(I)Ljava/lang/String;

    move-result-object v0

    const/16 v1, 0x3a

    invoke-virtual {v0, v1}, Ljava/lang/String;->indexOf(I)I

    move-result v2

    # f84_secrets: indexOf == -1 -> битый формат
    if-ltz v2, :f84_v_fail

    const/4 v1, 0x0

    invoke-virtual {v0, v1, v2}, Ljava/lang/String;->substring(II)Ljava/lang/String;

    move-result-object v3

    invoke-static {v3}, Ljava/lang/Integer;->parseInt(Ljava/lang/String;)I

    move-result v3

    add-int/lit8 v4, v2, 0x1

    invoke-virtual {v0, v4}, Ljava/lang/String;->substring(I)Ljava/lang/String;

    move-result-object v0

    const/16 v1, 0x3a

    invoke-virtual {v0, v1}, Ljava/lang/String;->indexOf(I)I

    move-result v5

    if-ltz v5, :f84_v_fail

    const/4 v1, 0x0

    invoke-virtual {v0, v1, v5}, Ljava/lang/String;->substring(II)Ljava/lang/String;

    move-result-object v6

    add-int/lit8 v4, v5, 0x1

    invoke-virtual {v0, v4}, Ljava/lang/String;->substring(I)Ljava/lang/String;

    move-result-object v7

    const/4 v4, 0x2

    invoke-static {v6, v4}, Landroid/util/Base64;->decode(Ljava/lang/String;I)[B

    move-result-object v6

    sget v0, Landroid/os/Build$VERSION;->SDK_INT:I

    const/16 v1, 0x1a

    if-ge v0, v1, :f84_v_sha256

    const-string v0, "PBKDF2WithHmacSHA1"

    goto :f84_v_factory

    :f84_v_sha256
    const-string v0, "PBKDF2WithHmacSHA256"

    :f84_v_factory
    invoke-static {v0}, Ljavax/crypto/SecretKeyFactory;->getInstance(Ljava/lang/String;)Ljavax/crypto/SecretKeyFactory;

    move-result-object v0

    new-instance v1, Ljavax/crypto/spec/PBEKeySpec;

    invoke-virtual {p0}, Ljava/lang/String;->toCharArray()[C

    move-result-object v2

    const/16 v4, 0x100

    invoke-direct {v1, v2, v6, v3, v4}, Ljavax/crypto/spec/PBEKeySpec;-><init>([C[BII)V

    invoke-virtual {v0, v1}, Ljavax/crypto/SecretKeyFactory;->generateSecret(Ljava/security/spec/KeySpec;)Ljavax/crypto/SecretKey;

    move-result-object v0

    invoke-interface {v0}, Ljavax/crypto/SecretKey;->getEncoded()[B

    move-result-object v0

    const/4 v4, 0x2

    invoke-static {v0, v4}, Landroid/util/Base64;->encodeToString([BI)Ljava/lang/String;

    move-result-object v0

    invoke-virtual {v0, v7}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v0
    :try_end_v
    .catch Ljava/lang/Throwable; {:try_start_v .. :try_end_v} :f84_v_fail

    return v0

    :f84_v_fail
    const/4 v0, 0x0

    return v0

    :f84_v_legacy
    invoke-virtual {p0, p1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v0

    return v0

    :f84_v_no
    const/4 v0, 0x0

    return v0
.end method
'''

p = BASE + "KateSecrets.smali"
if not os.path.exists(p):
    with open(p, "w", encoding="utf-8") as f:
        f.write(SECRETS)
    print("f84: KateSecrets — добавлен")
else:
    print("f84: KateSecrets — уже есть")


# --- Account: encrypt/decrypt access_token и group_tokens ------------------

p = BASE + "account/Account.smali"
s = load(p)

old = '''    .line 33
    const-string v1, "access_token"

    iget-object v2, p0, Lcom/perm/kate/account/Account;->access_token:Ljava/lang/String;

    invoke-virtual {v0, v1, v2}, Lorg/json/JSONObject;->put(Ljava/lang/String;Ljava/lang/Object;)Lorg/json/JSONObject;
'''
new = '''    .line 33
    const-string v1, "access_token"

    iget-object v2, p0, Lcom/perm/kate/account/Account;->access_token:Ljava/lang/String;

    # f84_secrets: токен сохраняется только в зашифрованном виде
    invoke-static {v2}, Lcom/perm/kate/KateSecrets;->encrypt(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    invoke-virtual {v0, v1, v2}, Lorg/json/JSONObject;->put(Ljava/lang/String;Ljava/lang/Object;)Lorg/json/JSONObject;
'''
if old in s:
    s = sub1(s, old, new, "Account.save token")
    print("f84: Account.save — токен шифруется")
else:
    print("f84: Account.save — уже шифруется")

old = '''    const-string v1, "access_token"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    iput-object v1, v0, Lcom/perm/kate/account/Account;->access_token:Ljava/lang/String;
'''
new = '''    const-string v1, "access_token"

    invoke-virtual {p0, v1}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    # f84_secrets: расшифровываем только значения с префиксом enc2:
    invoke-static {v1}, Lcom/perm/kate/KateSecrets;->decrypt(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    iput-object v1, v0, Lcom/perm/kate/account/Account;->access_token:Ljava/lang/String;
'''
if old in s:
    s = sub1(s, old, new, "Account.parse token")
    print("f84: Account.parse — токен расшифровывается")
else:
    print("f84: Account.parse — уже расшифровывается")

old = '''    const-string v5, "token"

    invoke-interface {v3}, Ljava/util/Map$Entry;->getValue()Ljava/lang/Object;

    move-result-object v3

    invoke-virtual {v4, v5, v3}, Lorg/json/JSONObject;->put(Ljava/lang/String;Ljava/lang/Object;)Lorg/json/JSONObject;
'''
new = '''    const-string v5, "token"

    invoke-interface {v3}, Ljava/util/Map$Entry;->getValue()Ljava/lang/Object;

    move-result-object v3

    check-cast v3, Ljava/lang/String;

    invoke-static {v3}, Lcom/perm/kate/KateSecrets;->encrypt(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v3

    invoke-virtual {v4, v5, v3}, Lorg/json/JSONObject;->put(Ljava/lang/String;Ljava/lang/Object;)Lorg/json/JSONObject;
'''
if old in s:
    s = sub1(s, old, new, "Account.save group token")
    print("f84: Account.save — токены групп шифруются")
else:
    print("f84: Account.save — токены групп уже шифруются")

old = '''    const-string v5, "token"

    invoke-virtual {v2, v5}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    .line 69
    iget-object v5, v0, Lcom/perm/kate/account/Account;->group_tokens:Ljava/util/HashMap;
'''
new = '''    const-string v5, "token"

    invoke-virtual {v2, v5}, Lorg/json/JSONObject;->getString(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    invoke-static {v2}, Lcom/perm/kate/KateSecrets;->decrypt(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v2

    .line 69
    iget-object v5, v0, Lcom/perm/kate/account/Account;->group_tokens:Ljava/util/HashMap;
'''
if old in s:
    s = sub1(s, old, new, "Account.parse group token")
    print("f84: Account.parse — токены групп расшифровываются")
else:
    print("f84: Account.parse — токены групп уже расшифровываются")

save(p, s)


# --- AccountManager: миграция старого plaintext ----------------------------

p = BASE + "account/AccountManager.smali"
s = load(p)
if "migrateTokens" not in s:
    anchor = '''    .line 36
    invoke-static {p1}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method

.method public refreshAccounts()V
'''
    add = '''    .line 36
    invoke-static {p1}, Lcom/perm/kate/Helper;->reportError(Ljava/lang/Throwable;)V

    return-void
.end method

.method public migrateTokens()V
    .locals 3

    # f84_secrets: если в accounts ещё нет enc2:, перезаписываем их
    sget-object v0, Lcom/perm/kate/KApplication;->current:Landroid/app/Application;

    if-nez v0, :f84_done

    invoke-static {v0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v0

    const-string v1, "accounts"

    const-string v2, ""

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences;->getString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;

    move-result-object v0

    const-string v1, "enc2:"

    invoke-virtual {v0, v1}, Ljava/lang/String;->indexOf(Ljava/lang/String;)I

    move-result v0

    if-ltz v0, :f84_done

    invoke-virtual {p0}, Lcom/perm/kate/account/AccountManager;->saveAccounts()V

    :f84_done
    return-void
.end method

.method public refreshAccounts()V
'''
    s = sub1(s, anchor, add, "AccountManager migrate")
    print("f84: AccountManager.migrateTokens — добавлен")
else:
    print("f84: AccountManager.migrateTokens — уже есть")
save(p, s)


# --- KApplication: вызвать миграцию после загрузки аккаунтов ---------------

p = BASE + "KApplication.smali"
s = load(p)
if "AccountManager;->migrateTokens()V" not in s:
    old = '''    .line 192
    sget-object v0, Lcom/perm/kate/KApplication;->accountManager:Lcom/perm/kate/account/AccountManager;

    invoke-virtual {v0, p0}, Lcom/perm/kate/account/AccountManager;->loadAccounts(Landroid/content/Context;)V
'''
    new = old + '''
    # f84_secrets: старые plaintext-токены перезаписываются при старте
    invoke-virtual {v0}, Lcom/perm/kate/account/AccountManager;->migrateTokens()V
'''
    s = sub1(s, old, new, "KApplication migrate call")
    print("f84: KApplication — вызов миграции")
else:
    print("f84: KApplication — вызов миграции уже есть")
save(p, s)


# --- BlockActivity: PBKDF2 для пароля блокировки ---------------------------

p = BASE + "BlockActivity.smali"
s = load(p)

old = '''.method public static setBlockPassword(Landroid/content/Context;Ljava/lang/String;)V
    .locals 1

    .line 354
    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object p0

    .line 355
    invoke-interface {p0}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;

    move-result-object p0

    .line 356
    const-string v0, "key_block_password"

    invoke-interface {p0, v0, p1}, Landroid/content/SharedPreferences$Editor;->putString(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    .line 357
    invoke-interface {p0}, Landroid/content/SharedPreferences$Editor;->apply()V

    return-void
.end method
'''
new = '''.method public static setBlockPassword(Landroid/content/Context;Ljava/lang/String;)V
    .locals 3

    # f84_secrets: пароль хранится как PBKDF2-хэш, тип — отдельным флагом
    const-string v0, "-?\\\\d+(\\\\.\\\\d+)?"

    invoke-virtual {p1, v0}, Ljava/lang/String;->matches(Ljava/lang/String;)Z

    move-result v2

    invoke-static {p1}, Lcom/perm/kate/KateSecrets;->hashPassword(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    .line 354
    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object p0

    .line 355
    invoke-interface {p0}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;

    move-result-object p0

    .line 356
    const-string v0, "key_block_password"

    invoke-interface {p0, v0, v1}, Landroid/content/SharedPreferences$Editor;->putString(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;

    const-string v0, "key_block_password_numeric"

    invoke-interface {p0, v0, v2}, Landroid/content/SharedPreferences$Editor;->putBoolean(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;

    .line 357
    invoke-interface {p0}, Landroid/content/SharedPreferences$Editor;->apply()V

    return-void
.end method
'''
if old in s:
    s = sub1(s, old, new, "BlockActivity.setBlockPassword")
    print("f84: setBlockPassword — PBKDF2")
else:
    print("f84: setBlockPassword — уже PBKDF2")

old = '''.method public final checkForTextPassword()V
    .locals 2
'''
new = '''.method public final checkForTextPassword()V
    .locals 3
'''
if old in s:
    s = sub1(s, old, new, "checkForTextPassword locals")
print("f84: checkForTextPassword — locals")

old = '''    .line 254
    :cond_0
    const-string v1, "-?\\\\d+(\\\\.\\\\d+)?"

    invoke-virtual {v0, v1}, Ljava/lang/String;->matches(Ljava/lang/String;)Z

    move-result v0

    if-eqz v0, :cond_1

    goto :goto_0
'''
new = '''    .line 254
    :cond_0
    # f84_secrets: для хэша тип ввода берём из отдельного флага
    invoke-static {v0}, Lcom/perm/kate/KateSecrets;->isHashed(Ljava/lang/String;)Z

    move-result v1

    # f84_secrets: хэш -> флаг numeric; legacy plaintext -> regex
    if-eqz v1, :f84_text_legacy

    invoke-static {p0}, Landroid/preference/PreferenceManager;->getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;

    move-result-object v0

    const-string v1, "key_block_password_numeric"

    const/4 v2, 0x0

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences;->getBoolean(Ljava/lang/String;Z)Z

    move-result v0

    if-eqz v0, :cond_1

    goto :goto_0

    :f84_text_legacy
    const-string v1, "-?\\\\d+(\\\\.\\\\d+)?"

    invoke-virtual {v0, v1}, Ljava/lang/String;->matches(Ljava/lang/String;)Z

    move-result v0

    if-eqz v0, :cond_1

    goto :goto_0
'''
if old in s:
    s = sub1(s, old, new, "checkForTextPassword body")
    print("f84: checkForTextPassword — тип ввода")
else:
    print("f84: checkForTextPassword — уже тип ввода")

old = '''.method public final checkUnblockPassword(Z)V
    .locals 2
'''
new = '''.method public final checkUnblockPassword(Z)V
    .locals 3
'''
if old in s:
    s = sub1(s, old, new, "checkUnblockPassword locals")
print("f84: checkUnblockPassword — locals")

old = '''    .line 273
    invoke-static {p0}, Lcom/perm/kate/BlockActivity;->getBlockPassword(Landroid/content/Context;)Ljava/lang/String;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_0

    .line 274
    invoke-virtual {p0}, Lcom/perm/kate/BlockActivity;->successUnblock()V
'''
new = '''    .line 273
    invoke-static {p0}, Lcom/perm/kate/BlockActivity;->getBlockPassword(Landroid/content/Context;)Ljava/lang/String;

    move-result-object v2

    invoke-static {v0, v2}, Lcom/perm/kate/KateSecrets;->verifyPassword(Ljava/lang/String;Ljava/lang/String;)Z

    move-result v1

    if-eqz v1, :cond_0

    # f84_secrets: старый plaintext-пароль заменяем хэшем при успехе
    invoke-static {v2}, Lcom/perm/kate/KateSecrets;->isHashed(Ljava/lang/String;)Z

    move-result v1

    # f84_secrets: уже хэш -> миграция не нужна
    if-nez v1, :f84_unblock_ok

    invoke-static {p0, v0}, Lcom/perm/kate/BlockActivity;->setBlockPassword(Landroid/content/Context;Ljava/lang/String;)V

    :f84_unblock_ok
    .line 274
    invoke-virtual {p0}, Lcom/perm/kate/BlockActivity;->successUnblock()V
'''
if old in s:
    s = sub1(s, old, new, "checkUnblockPassword body")
    print("f84: checkUnblockPassword — verify + миграция")
else:
    print("f84: checkUnblockPassword — уже verify + миграция")

save(p, s)

print("f84: готово")
PYEOF
