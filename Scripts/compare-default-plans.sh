#!/usr/bin/env bash
# N14: compare both tools on the same working tree, including local source edits.
set -euo pipefail
cd "$(dirname "$0")/.."
base=0728b93b287f2a0e6ad48fa9a747defc6850fed7
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

mkdir "$scratch/base"
git archive "$base" | tar -x -C "$scratch/base"
swift build --disable-automatic-resolution -c release --package-path "$scratch/base" --scratch-path "$scratch/base-build"
swift build --disable-automatic-resolution -c release --scratch-path "$scratch/current-build"

for version in base current; do
    "$scratch/$version-build/release/mutaswift" --dry-run > "$scratch/$version.json"
done

cd "$scratch"
sha256sum base.json current.json
cmp base.json current.json
python3 - <<'PY'
import json
from pathlib import Path

plan = json.loads(Path('current.json').read_bytes())
if not isinstance(plan, list) or not plan:
    raise SystemExit('Expected a nonempty mutation plan')
print(f'Identical default plans for {len(plan)} mutants')
PY
