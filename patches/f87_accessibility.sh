#!/bin/sh
# патч f87 (2026-12-08): доступность (T24, находки U-02, U-03, U-04).
#
# Проблемы:
#   * в layout'ах остались жёстко зашитые строки, включая русский текст в
#     английской базе (U-02);
#   * иконочные кнопки без contentDescription: play/pause, кнопки виджета
#     плеера, стикеры, backspace (U-04);
#   * часть иконочных кнопок 42dip — меньше рекомендованных 48dp (U-03).
#
# Что делает патч (идемпотентно):
#   * в res/values/strings.xml добавляются строки label_services,
#     label_articles, hint_set_location, no_data, hint_2fa_backup и подписи
#     a11y_*;
#   * жёсткие строки в group.xml, photo_edit_layout.xml, audio_cache.xml,
#     add_link.xml заменяются на @string/...;
#   * mini_player.xml/player.xml (btn_play_pause) и widget_audio_provider.xml
#     (repeat/previous/play/next/shuffle) получают contentDescription;
#   * ImageButton с размерами ровно 42x42dip меняются на 48x48dip.
#
# Отклонения:
#   * подписи в notification_media_action.xml/notification_media_cancel_action
#     не трогаются: это шаблоны androidx, action0 заполняется кодом;
#   * «0» и «∞» в layout'ах остаются: это плейсхолдеры, которые заменяются
#     значениями в рантайме, а не текст для чтения;
#   * hide_pinned (36dip) и кнопки стикеров (48x38dip) не увеличиваются:
#     их контейнеры рассчитаны на текущую высоту, проверка — на устройстве;
#   * smiles.xml уже содержал подписи (title_my_stickers/delete) — не менялся.
K="$(dirname "$0")/../"
cd "$K" || exit 1

python3 - <<'PYEOF'
import re
import glob

STRINGS = "decode/res/values/strings.xml"

NEW_STRINGS = [
    ("label_services", "Services"),
    ("label_articles", "Articles"),
    ("hint_set_location", "Set location"),
    ("no_data", "No data"),
    ("hint_2fa_backup",
     "If the code does not arrive, open vk.com, go to "
     "&quot;Two-factor authentication&quot; and use the backup codes. With "
     "them you can sign in without SMS"),
    ("a11y_play_pause", "Play or pause"),
    ("a11y_previous", "Previous track"),
    ("a11y_next", "Next track"),
    ("a11y_shuffle", "Shuffle"),
    ("a11y_repeat", "Repeat"),
    ("a11y_stickers", "Stickers"),
    ("a11y_backspace", "Backspace"),
]

with open(STRINGS, encoding="utf-8") as f:
    s = f.read()

if "a11y_play_pause" not in s:
    add = "".join(
        '    <string name="%s">%s</string>\n' % (n, v) for n, v in NEW_STRINGS
    )
    assert s.count("</resources>") == 1, "f87: strings.xml — нет </resources>"
    s = s.replace("</resources>", add + "</resources>", 1)
    with open(STRINGS, "w", encoding="utf-8") as f:
        f.write(s)
    print("f87: strings.xml — добавлено %d строк" % len(NEW_STRINGS))
else:
    print("f87: strings.xml — уже применён")


def add_attr(tag, attr):
    if tag.endswith("/>"):
        return tag[:-2] + attr + "/>"
    return tag[:-1] + attr + ">"


def replace_in(path, pairs, tag):
    with open(path, encoding="utf-8") as f:
        s = f.read()
    changed = 0
    for old, new in pairs:
        if old in s:
            s = s.replace(old, new)
            changed += 1
    if changed:
        with open(path, "w", encoding="utf-8") as f:
            f.write(s)
    return changed


# --- U-02: жёсткие строки -> ресурсы --------------------------------------
n = replace_in(
    "decode/res/layout/group.xml",
    [
        ('android:text="Услуги"', 'android:text="@string/label_services"'),
        ('android:text="Статьи"', 'android:text="@string/label_articles"'),
    ],
    "group.xml",
)
print("f87: group.xml — %s" % ("строки вынесены" if n else "уже применён"))

n = replace_in(
    "decode/res/layout/photo_edit_layout.xml",
    [('android:text="Указать место"', 'android:text="@string/hint_set_location"')],
    "photo_edit_layout.xml",
)
print("f87: photo_edit_layout.xml — %s" % ("строка вынесена" if n else "уже применён"))

n = replace_in(
    "decode/res/layout/audio_cache.xml",
    [('android:text="No Data"', 'android:text="@string/no_data"')],
    "audio_cache.xml",
)
print("f87: audio_cache.xml — %s" % ("строка вынесена" if n else "уже применён"))

n = replace_in(
    "decode/res/layout/add_link.xml",
    [('android:text="Если код почему-то не приходит, то можно зайти на сайт vk.com и в разделе &quot;Двухфакторная авторизация&quot; взять резервные коды. С ними можно входить без СМС"',
      'android:text="@string/hint_2fa_backup"')],
    "add_link.xml",
)
print("f87: add_link.xml — %s" % ("строка вынесена" if n else "уже применён"))

# --- U-04: contentDescription ---------------------------------------------
# mini_player/player: кнопка play-pause (по одной в каждом файле)
for lay in ("mini_player.xml", "player.xml"):
    p = "decode/res/layout/" + lay
    with open(p, encoding="utf-8") as f:
        s = f.read()
    if "a11y_play_pause" not in s:
        m = re.search(r'<ImageButton\b[^>]*android:id="@\+?id/btn_play_pause"[^>]*>', s)
        assert m, "f87: %s — btn_play_pause не найдена" % lay
        tag = m.group(0)
        new = add_attr(tag, ' android:contentDescription="@string/a11y_play_pause"')
        s = s.replace(tag, new, 1)
        with open(p, "w", encoding="utf-8") as f:
            f.write(s)
        print("f87: %s — подпись play/pause" % lay)
    else:
        print("f87: %s — уже применён" % lay)

WIDGET_LABELS = {
    "wg_audio_repeat_button": "a11y_repeat",
    "wg_audio_previous_button": "a11y_previous",
    "wg_audio_play_button": "a11y_play_pause",
    "wg_audio_next_button": "a11y_next",
    "wg_audio_shuffle_button": "a11y_shuffle",
}
p = "decode/res/layout/widget_audio_provider.xml"
with open(p, encoding="utf-8") as f:
    s = f.read()
if "a11y_repeat" not in s:
    for wid, label in WIDGET_LABELS.items():
        m = re.search(
            r'<ImageButton\b[^>]*android:id="@\+?id/%s"[^>]*>' % wid, s
        )
        assert m, "f87: widget_audio_provider — нет %s" % wid
        tag = m.group(0)
        new = add_attr(tag, ' android:contentDescription="@string/%s"' % label)
        s = s.replace(tag, new, 1)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("f87: widget_audio_provider.xml — 5 подписей")
else:
    print("f87: widget_audio_provider.xml — уже применён")

# --- U-03: 42dip -> 48dip у иконочных кнопок ------------------------------
count = 0
for p in sorted(glob.glob("decode/res/layout*/*.xml")):
    if p.startswith("decode/res/layout-v17/notification"):
        continue
    with open(p, encoding="utf-8") as f:
        s = f.read()
    out = []
    pos = 0
    for m in re.finditer(r"<ImageButton\b[^>]*>", s):
        tag = m.group(0)
        if (
            'android:layout_width="42.0dip"' in tag
            and 'android:layout_height="42.0dip"' in tag
        ):
            new = tag.replace(
                'android:layout_width="42.0dip"',
                'android:layout_width="48.0dip"',
            ).replace(
                'android:layout_height="42.0dip"',
                'android:layout_height="48.0dip"',
            )
            out.append(s[pos:m.start()])
            out.append(new)
            pos = m.end()
            count += 1
    if out:
        out.append(s[pos:])
        with open(p, "w", encoding="utf-8") as f:
            f.write("".join(out))

print("f87: touch-target 42->48 — %d кнопок" % count)
print("f87: готово")
PYEOF
