#!/usr/bin/env bash
set -euo pipefail

ID=""
BUILT_IN=0
NAME_ZH=""
NAME_EN=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --built-in|-b) BUILT_IN=1; shift ;;
    --name-zh) NAME_ZH="$2"; shift 2 ;;
    --name-en) NAME_EN="$2"; shift 2 ;;
    -*) echo "Unknown option: $1" >&2; exit 1 ;;
    *) ID="$1"; shift ;;
  esac
done

if [[ ! "$ID" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]]; then
  echo "Invalid animation id '$ID': must match ^[a-z0-9][a-z0-9-]{1,40}$" >&2
  exit 1
fi

if [[ -z "$NAME_EN" ]]; then
  NAME_EN="$ID"
fi
if [[ -z "$NAME_ZH" ]]; then
  NAME_ZH="$NAME_EN"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEMPLATE_DIR="$ROOT_DIR/assets/animations/_template"

if [[ "$BUILT_IN" -eq 1 ]]; then
  TARGET_ROOT="$ROOT_DIR/assets/animations"
else
  TARGET_ROOT="$HOME/Library/Application Support/AntigravitySplash/animations"
fi

TARGET_DIR="$TARGET_ROOT/$ID"
if [[ -e "$TARGET_DIR" ]]; then
  echo "Target directory already exists: $TARGET_DIR" >&2
  exit 1
fi

mkdir -p "$TARGET_DIR"
cp -R "$TEMPLATE_DIR/." "$TARGET_DIR/"

for f in manifest.json animation.js; do
  if [[ -f "$TARGET_DIR/$f" ]]; then
    sed -i.bak "s/{{ID}}/$ID/g; s/{{NAME_ZH}}/$NAME_ZH/g; s/{{NAME_EN}}/$NAME_EN/g" "$TARGET_DIR/$f"
    rm -f "$TARGET_DIR/$f.bak"
  fi
done

echo "Created animation pack: $TARGET_DIR"
echo "Dev preview: /Applications/AntigravitySplash.app/Contents/MacOS/AntigravitySplash --dev --animation $ID"
