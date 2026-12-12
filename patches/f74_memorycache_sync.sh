#!/bin/sh
# патч f74 (2026-12-06): синхронизация MemoryCache (T11, находка M-01).
#
# Проблема: в com/perm/utils/MemoryCache поле size менялось вне монитора.
# 6 потоков PhotosLoader (ImageLoader) могли одновременно делать
# "size -= old; put; size += new", теряя обновления. remove() вообще не
# уменьшал size, а clear() обнулял его вне монитора.
#
# Итог: учтённый размер расходился с реальным — кэш либо переполнялся
# (OOM/лишние bitmap), либо чистился слишком агрессивно (постоянные
# перезагрузки картинок, трафик/батарея).
#
# Что делает патч (идемпотентно):
#   * put() целиком под монитором cache: size и map.put сериализованы;
#     checkSize() входит в тот же монитор повторно (Java-монитор
#     реентерабелен) и по-прежнему чистит кэш до лимита;
#   * remove() под монитором и вычитает размер удалённой картинки из size;
#     удаление отсутствующего ключа size не меняет;
#   * clear() под монитором очищает map и обнуляет size;
#   * get() не меняется: synchronizedMap уже синхронизирует доступ.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
p = "decode/smali/com/perm/utils/MemoryCache.smali"
s = open(p, encoding="utf-8").read()

if "f74_memorycache_sync" in s:
    print("f74: уже применён")
    raise SystemExit(0)

# --- put: весь блок под монитором cache --------------------------------------
old_head = """.method public put(Ljava/lang/String;Landroid/graphics/Bitmap;)V
    .locals 4

    .line 44
    :try_start_0
"""
new_head = """.method public put(Ljava/lang/String;Landroid/graphics/Bitmap;)V
    .locals 5

    # f74_memorycache_sync: size и map под общим монитором
    iget-object v4, p0, Lcom/perm/utils/MemoryCache;->cache:Ljava/util/Map;

    monitor-enter v4

    .line 44
    :try_start_0
"""
assert s.count(old_head) == 1, "f74: put() не найден"
s = s.replace(old_head, new_head, 1)

old_tail = """    .line 48
    invoke-virtual {p0}, Lcom/perm/utils/MemoryCache;->checkSize()V
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    return-void

    .line 50
    :goto_1
    invoke-virtual {p1}, Ljava/lang/Throwable;->printStackTrace()V
"""
new_tail = """    .line 48
    invoke-virtual {p0}, Lcom/perm/utils/MemoryCache;->checkSize()V

    monitor-exit v4
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    return-void

    .line 50
    :goto_1
    monitor-exit v4

    invoke-virtual {p1}, Ljava/lang/Throwable;->printStackTrace()V
"""
assert s.count(old_tail) == 1, "f74: хвост put() не найден"
s = s.replace(old_tail, new_tail, 1)

# --- remove: под монитором и с учётом size -----------------------------------
old_remove = """.method public remove(Ljava/lang/String;)V
    .locals 1

    .line 105
    iget-object v0, p0, Lcom/perm/utils/MemoryCache;->cache:Ljava/util/Map;

    invoke-interface {v0, p1}, Ljava/util/Map;->remove(Ljava/lang/Object;)Ljava/lang/Object;

    return-void
.end method
"""
new_remove = """.method public remove(Ljava/lang/String;)V
    .locals 7

    # f74_memorycache_sync: удаление под монитором и с учётом size
    iget-object v0, p0, Lcom/perm/utils/MemoryCache;->cache:Ljava/util/Map;

    monitor-enter v0

    .line 105
    :try_start_0
    invoke-interface {v0, p1}, Ljava/util/Map;->remove(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v1

    check-cast v1, Landroid/graphics/Bitmap;

    # f74: записи нет — вычитать нечего
    if-eqz v1, :cond_f74_done

    iget-wide v2, p0, Lcom/perm/utils/MemoryCache;->size:J

    invoke-virtual {p0, v1}, Lcom/perm/utils/MemoryCache;->getSizeInBytes(Landroid/graphics/Bitmap;)J

    move-result-wide v4

    sub-long/2addr v2, v4

    iput-wide v2, p0, Lcom/perm/utils/MemoryCache;->size:J

    :cond_f74_done
    monitor-exit v0
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    return-void

    :catchall_0
    move-exception v1

    monitor-exit v0

    throw v1
.end method
"""
assert s.count(old_remove) == 1, "f74: remove() не найден"
s = s.replace(old_remove, new_remove, 1)

# --- clear: под монитором, size = 0 ------------------------------------------
old_clear = """.method public clear()V
    .locals 2

    .line 87
    :try_start_0
    iget-object v0, p0, Lcom/perm/utils/MemoryCache;->cache:Ljava/util/Map;

    invoke-interface {v0}, Ljava/util/Map;->clear()V

    const-wide/16 v0, 0x0

    .line 88
    iput-wide v0, p0, Lcom/perm/utils/MemoryCache;->size:J
    :try_end_0
    .catch Ljava/lang/NullPointerException; {:try_start_0 .. :try_end_0} :catch_0

    return-void

    :catch_0
    move-exception v0

    .line 91
    invoke-virtual {v0}, Ljava/lang/Throwable;->printStackTrace()V

    return-void
.end method
"""
new_clear = """.method public clear()V
    .locals 3

    # f74_memorycache_sync: map и size под общим монитором
    iget-object v0, p0, Lcom/perm/utils/MemoryCache;->cache:Ljava/util/Map;

    monitor-enter v0

    .line 87
    :try_start_0
    invoke-interface {v0}, Ljava/util/Map;->clear()V

    const-wide/16 v1, 0x0

    .line 88
    iput-wide v1, p0, Lcom/perm/utils/MemoryCache;->size:J

    monitor-exit v0
    :try_end_0
    .catchall {:try_start_0 .. :try_end_0} :catchall_0

    return-void

    :catchall_0
    move-exception v2

    monitor-exit v0

    .line 91
    invoke-virtual {v2}, Ljava/lang/Throwable;->printStackTrace()V

    return-void
.end method
"""
assert s.count(old_clear) == 1, "f74: clear() не найден"
s = s.replace(old_clear, new_clear, 1)

open(p, "w", encoding="utf-8").write(s)
print("f74: put/remove/clear под монитором cache")
PYEOF
