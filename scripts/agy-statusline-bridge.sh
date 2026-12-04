#!/usr/bin/env bash
# Optional Antigravity CLI statusLine bridge for AI Usage Bar.
# Writes only quota + plan_tier fields atomically to ~/.config/usagebar/gemini-quota.json.
set -euo pipefail

OUT_DIR="${HOME}/.config/usagebar"
OUT_FILE="${OUT_DIR}/gemini-quota.json"
mkdir -p "$OUT_DIR"

/usr/bin/python3 - "$OUT_FILE" <<'PY'
import json, os, sys, tempfile, time

out_file = sys.argv[1]
raw = sys.stdin.read()
if not raw.strip():
    sys.exit(0)

try:
    payload = json.loads(raw)
except Exception:
    sys.exit(0)

quota = payload.get("quota")
if not isinstance(quota, dict) or not quota:
    sys.exit(0)

snapshot = {
    "source": "antigravity-statusline",
    "plan_tier": payload.get("plan_tier"),
    "updated_at_epoch": time.time(),
    "quota": quota,
}

out_dir = os.path.dirname(out_file)
fd, tmp_path = tempfile.mkstemp(prefix="gemini-quota-", suffix=".json", dir=out_dir)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(snapshot, f, ensure_ascii=False, indent=2)
    os.replace(tmp_path, out_file)
except Exception:
    try:
        os.unlink(tmp_path)
    except OSError:
        pass
PY
