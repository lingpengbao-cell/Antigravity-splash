#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_DIR="$ROOT_DIR/ui/manager"
OUT_HTML="${1:-$ROOT_DIR/ui/dist/manager.html}"

mkdir -p "$(dirname "$OUT_HTML")"

if command -v python3 >/dev/null 2>&1; then
  python3 - "$SRC_DIR" "$OUT_HTML" <<'PY'
import sys, os
src, out = sys.argv[1], sys.argv[2]
read = lambda p: open(os.path.join(src, p), 'r', encoding='utf-8').read()
html = read('index.html')
css = read('styles.css')
sdk = read('vendor/ext-apps.bundle.js').replace('</script', '<\\/script')
app = read('app.js').replace('</script', '<\\/script')
res = (html
  .replace('<!-- INLINE_STYLES -->', f'<style>\n{css}\n</style>')
  .replace('<!-- INLINE_SDK -->', f'<script>\n{sdk}\n</script>')
  .replace('<!-- INLINE_APP -->', f'<script>\n{app}\n</script>'))
with open(out, 'w', encoding='utf-8', newline='\n') as f:
  f.write(res)
PY
else
  # Pure bash fallback when python3 is absent
  INDEX="$SRC_DIR/index.html"
  CSS="$SRC_DIR/styles.css"
  SDK="$SRC_DIR/vendor/ext-apps.bundle.js"
  APP="$SRC_DIR/app.js"
  {
    while IFS= read -r line; do
      case "$line" in
        *"<!-- INLINE_STYLES -->"*) printf '<style>\n'; cat "$CSS"; printf '\n</style>\n' ;;
        *"<!-- INLINE_SDK -->"*)    printf '<script>\n'; sed 's|</script|<\\/script|g' "$SDK"; printf '\n</script>\n' ;;
        *"<!-- INLINE_APP -->"*)    printf '<script>\n'; sed 's|</script|<\\/script|g' "$APP"; printf '\n</script>\n' ;;
        *) printf '%s\n' "$line" ;;
      esac
    done < "$INDEX"
  } > "$OUT_HTML"
fi

SIZE=$(wc -c < "$OUT_HTML" | tr -d ' ')
if [[ "$SIZE" -gt 1048576 ]]; then
  echo "manager.html exceeds 1MB limit ($SIZE bytes)" >&2
  exit 1
fi
echo "Built manager.html: $OUT_HTML ($SIZE bytes)"
