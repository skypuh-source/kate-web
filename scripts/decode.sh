#!/bin/sh
# Роль 3: декомпиляция оригинала в рабочее дерево
# set -e: если apktool падает, не печатать «decode готов» и не оставлять
# пустое/частичное дерево после rm -rf.
set -e
K="$(dirname "$0")/.."
cd "$K"
rm -rf decode
java -jar tools/apktool_2.12.1.jar d orig/Kate_133_11.apk -f -o decode
echo "decode готов: $K/decode"
