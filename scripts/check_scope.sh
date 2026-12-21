#!/bin/sh
set -eu

cd "$(git rev-parse --show-toplevel)"

allowed='^(\.gitignore|README\.md|LICENSE|CONTRIBUTING\.md|SECURITY\.md|CHANGELOG\.md|RELEASES\.md|TESTING\.md|THIRD_PARTY_NOTICES\.md|assets/mascot/[^/]+|\.github/workflows/(privacy|release|smoke)\.yml|keys/debug\.keystore|orig/Kate_133_11\.apk|patches/(f|h).+|scripts/(apply|build|check_patches|check_privacy|check_scope|decode|release_notes)\.sh|tools/apktool_2\.12\.1\.jar)$'

bad=$(git ls-files | grep -Ev "$allowed" || true)

if [ -n "$bad" ]; then
  printf '%s\n' 'Repository scope check failed: non-core files tracked:' >&2
  printf '%s\n' "$bad" | sed 's/^/  /' >&2
  printf '%s\n' 'Keep only build/release/security/README inputs, or update the allowlist explicitly.' >&2
  exit 1
fi

printf '%s\n' 'Repository scope check passed.'
