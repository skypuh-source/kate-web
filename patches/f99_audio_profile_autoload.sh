#!/bin/sh
# патч f99 (2027-01-01): автозагрузка треков профиля в «Профиль → Аудио».
#
# Проблема: у AudioFragment первичная загрузка есть только для плейлиста:
# onCreate вызывает getPlaylistById(), но при album_id == -1 (профиль/своя
# музыка, а также -2 рекомендации и -3 популярное) метод сразу выходит.
# Список рисуется из кэша БД (fetchAudioInList), а сетевой запрос
# audio.get уходит только после ручного нажатия «Обновить» (refresh ->
# downloadAudios) или пункта «Проверить лицензию». Поэтому после чистой
# установки/пустого кэша «Профиль → Аудио» открывается пустым, хотя
# audio.get?owner_id=<uid>&count=200 по web-каналу отдаёт треки (проверено
# 2027-01-01 на CPH2205, release 133.37: ручной refresh -> code=200,
# список заполняется).
#
# Фикс: в конце onCreate после showLimitsHint(), если album_id < 0
# (не реальный плейлист), вызываем refresh(). Для положительного album_id
# загрузку по-прежнему запускает f62 в колбэке getPlaylistById — дубля нет.
#
# Откат: пересобрать из orig/ (патч только добавляет вызов в onCreate).
K="$(dirname "$0")/../"
cd "$K" || exit 1

F=decode/smali/com/perm/kate/AudioFragment.smali

python3 - "$F" <<'PYEOF'
import sys

f = sys.argv[1]
with open(f, encoding="utf-8") as fh:
    s = fh.read()

if "f99_profile_audio_autoload" in s:
    print("f99: AudioFragment уже пропатчен")
    sys.exit(0)

# anchor only the tail of onCreate (onCreateView follows)
old = """    .line 188
    invoke-virtual {p0}, Lcom/perm/kate/AudioFragment;->showLimitsHint()V

    return-void
.end method

.method public onCreateView("""

new = """    .line 188
    invoke-virtual {p0}, Lcom/perm/kate/AudioFragment;->showLimitsHint()V

    # f99_profile_audio_autoload: для профиля/рекомендаций/популярного
    # (album_id < 0) getPlaylistById не грузит треки — запускаем refresh()
    # сразу при открытии, не дожидаясь ручной кнопки «Обновить».
    iget-wide v0, p0, Lcom/perm/kate/AudioFragment;->album_id:J

    const-wide/16 v2, 0x0

    cmp-long v4, v0, v2

    if-gez v4, :f99_skip_autoload

    invoke-direct {p0}, Lcom/perm/kate/AudioFragment;->refresh()V

    :f99_skip_autoload
    return-void
.end method

.method public onCreateView("""

assert s.count(old) == 1, "f99: хвост onCreate в AudioFragment не найден однозначно"
s = s.replace(old, new, 1)
with open(f, "w", encoding="utf-8") as fh:
    fh.write(s)
print("f99 AudioFragment: автозагрузка треков профиля при открытии")
PYEOF
