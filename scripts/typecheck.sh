#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/session-sidebar-types-XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

tern plugin types "$TMP_DIR" >/dev/null

# Collect all .luau files under tern/ (excluding any generated tern.d.luau)
LUAU_FILES=()
while IFS= read -r file; do
  LUAU_FILES+=("$file")
done < <(find "$ROOT_DIR/tern" -type f -name '*.luau' ! -name 'tern.d.luau' | sort)

if [ "${#LUAU_FILES[@]}" -eq 0 ]; then
  echo "No Luau files found under tern/" >&2
  exit 1
fi

luau-lsp analyze \
  --platform=standard \
  --definitions="@tern=$TMP_DIR/tern.d.luau" \
  "${LUAU_FILES[@]}"

echo "Typecheck passed (${#LUAU_FILES[@]} files under --!strict)."
