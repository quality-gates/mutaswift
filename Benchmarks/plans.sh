#!/bin/sh
set -eu
base=$(pwd)
work=$(mktemp -d "$base/plan.XXXXXXXX")
trap 'find "$work" -depth -delete' EXIT
cp -R Fixture "$work/"
tools/mutaswift --dry-run Fixture > "$work/edits.json"
tools/mutaswift --dry-run --exhaustive Fixture > "$work/wide.json"
tools/swift-mutation-testing plan Fixture --testing-framework xctest --operator-tier experimental --output "$work/smt-plan.json"
(
    cd "$work/Fixture"
    "$base/tools/muter" init
    "$base/tools/muter" mutate-without-running --skip-coverage --skip-update-check
)
for plan in "$work/edits.json" "$work/wide.json" "$work/smt-plan.json" "$work/Fixture/muter-mappings.json"; do
    echo "$(basename "$plan")"
    python3 compare.py "$plan"
done
