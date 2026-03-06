#!/usr/bin/env bash
set -euo pipefail

PUBSPEC="${PUBSPEC:-pubspec.yaml}"

current=$(grep -E "^version:" "$PUBSPEC" | awk '{print $2}')
if [[ -z "${current}" ]]; then
  echo "ERROR: version not found in $PUBSPEC" >&2
  exit 1
fi

python3 - <<'PY'
import re
from pathlib import Path

path = Path("pubspec.yaml")
text = path.read_text()
match = re.search(r"^version:\s*([0-9]+)\.([0-9]+)\.([0-9]+)\+([0-9]+)\s*$", text, re.M)
if not match:
    raise SystemExit("ERROR: version format not found")
major, minor, patch, build = map(int, match.groups())
patch += 1
build += 1
new_version = f"{major}.{minor}.{patch}+{build}"
text = re.sub(r"^version:.*$", f"version: {new_version}", text, flags=re.M)
path.write_text(text)
print(new_version)
PY
