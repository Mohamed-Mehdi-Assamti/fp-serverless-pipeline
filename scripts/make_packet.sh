#!/usr/bin/env bash
# Build an Author -> Critic packet with NO commentary (handoff contract rule).
# Usage: scripts/make_packet.sh R1 "3 5"   # round id, SPEC section numbers to quote verbatim
# Inputs it picks up if present:
#   out/plan.txt            raw `terraform show -no-color` output (from `make plan`)
#   handoff/questions.txt   bare list of open questions, one per line
set -euo pipefail

ROUND="${1:?round id, e.g. R1}"
SECTIONS="${2:?SPEC section numbers, e.g. \"3 5\"}"
BASE="${BASE:-main}"
OUT_DIR="handoff/${ROUND}"
OUT="${OUT_DIR}/packet-${ROUND}.txt"
mkdir -p "$OUT_DIR"

spec_section() {  # print "## N." heading and its body, up to the next "## "
  awk -v n="$1" '
    /^## / { inside = ($2 == n".") }
    inside { print }
  ' SPEC.md
}

{
  cat handoff/templates/critic-prompt.txt | sed "s/{{ROUND}}/${ROUND}/g"
  echo
  echo "=== SPEC EXCERPT (verbatim) ==="
  for s in $SECTIONS; do spec_section "$s"; done
  echo
  echo "=== GIT DIFF (raw: git diff ${BASE}...HEAD) ==="
  git diff "${BASE}...HEAD"
  echo
  echo "=== TERRAFORM PLAN (raw) ==="
  if [[ -s out/plan.txt ]]; then cat out/plan.txt; else echo "Not available for ${ROUND}."; fi
  echo
  echo "=== SCANNER OUTPUT (raw: checkov --config-file .checkov.yaml) ==="
  checkov --config-file .checkov.yaml --skip-download 2>/dev/null || true
  echo
  echo "=== OPEN QUESTIONS ==="
  if [[ -s handoff/questions.txt ]]; then nl -w1 -s'. ' handoff/questions.txt; else echo "None."; fi
} > "$OUT"

echo "wrote $OUT ($(wc -c < "$OUT") bytes)"
