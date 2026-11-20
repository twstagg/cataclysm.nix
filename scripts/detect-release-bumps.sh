#!/usr/bin/env bash
# Detect newer release tags for the tagged flake inputs (CDDA stable,
# CTLG dated tag) and bump the ref in flake.nix when one is found.
# Prints what changed; exits 0 either way.
#
# This script does not decide whether a tag is good enough to pin, because
# there is no cheap signal that would answer that. Upstream's own CI state
# does not track whether this repository builds: measured 2026-11-07 and
# again 2026-11-20, the TLG tag whose build broke here (...-2026-11-05-0524)
# had 6 failed / 2 cancelled / 7 successful jobs, while the tag that fixed it
# (...-2026-11-05-2023) had 9 failed / 2 cancelled / 3 successful. A gate on
# that mix would have blocked the good tag and admitted the bad one, so the
# state is reported for context and nothing more.
#
# The escalation path is therefore explicit rather than automatic: the newest
# tag is pinned, this repository's publish run is the thing that decides
# whether it builds, and a failure is handled by opening or linking an
# upstream issue and saying so, not by hand-maintaining a list of forbidden
# tags here. See AGENTS.md ("Pins and nightly bumps").
#
# After editing, the changed refs are locked and the flake must evaluate;
# if either step fails the tree is restored and the script exits non-zero,
# so a nightly cannot commit a pin that does not even resolve.
#
# Usage: detect-release-bumps.sh [--dry-run]
#          [--cdda-tags=FILE] [--ctlg-tags=FILE]
#   --dry-run         print decisions, write nothing
#   --cdda-tags=FILE  read CDDA tags from FILE instead of ls-remote
#   --ctlg-tags=FILE  read CTLG tags from FILE instead of ls-remote
#                     (both used by the tests; one tag per line)
set -uo pipefail

cd "$(dirname "$0")/.."

dry_run=0
cdda_tags_file=""
ctlg_tags_file=""

for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --cdda-tags=*) cdda_tags_file="${arg#*=}" ;;
    --ctlg-tags=*) ctlg_tags_file="${arg#*=}" ;;
    -h | --help)
      sed -n '/^# Usage:/,/^set -/p' "$0" | sed 's/^# \{0,1\}//; /^set -/d'
      exit 0
      ;;
    *)
      echo "detect-release-bumps: unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

# True when $1 sorts strictly after $2 under version ordering. sort -V, not a
# bash [[ > ]] compare: 0.I-10 is newer than 0.I-9 but sorts before it as a
# plain string.
is_newer() {
  [ "$1" != "$2" ] &&
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

# Newest tag newer than $1, from the newest-first list on stdin. Falls back to
# $1 when nothing qualifies.
pick_candidate() {
  local current=$1 tag
  while IFS= read -r tag; do
    [ -n "$tag" ] || continue
    is_newer "$tag" "$current" || continue
    printf '%s\n' "$tag"
    return 0
  done
  printf '%s\n' "$current"
}

# Print a tag's upstream CI state as context. One API call, no build, never
# fatal: a missing curl, token or network just says so and moves on. This is
# informational on purpose - see the header for why it is not a gate.
report_upstream_ci() {
  local repo=$1 ref=$2
  if ! command -v curl >/dev/null 2>&1; then
    echo "  upstream CI: not queried (no curl)"
    return 0
  fi
  if [ -z "${GH_TOKEN:-}" ]; then
    echo "  upstream CI: not queried (GH_TOKEN unset)"
    return 0
  fi
  local body
  body=$(curl -sS --max-time 30 -H "Authorization: Bearer $GH_TOKEN" \
    "https://api.github.com/repos/$repo/commits/$ref/check-runs?per_page=100" 2>/dev/null) || {
    echo "  upstream CI: query failed"
    return 0
  }
  printf '%s' "$body" | python3 -c '
import collections, json, sys
try:
    runs = json.load(sys.stdin).get("check_runs", [])
except Exception:
    print("  upstream CI: unreadable response")
    raise SystemExit(0)
if not runs:
    print("  upstream CI: no check runs on this commit")
    raise SystemExit(0)
counts = collections.Counter(r["conclusion"] for r in runs)
summary = ", ".join(f"{n} {c}" for c, n in sorted(counts.items())) or "none"
print(f"  upstream CI: {len(runs)} jobs ({summary}) - context only, not a gate")
failed = [r["name"] for r in runs if r["conclusion"] in ("failure", "timed_out")]
for name in failed[:5]:
    print(f"    failed: {name}")
if len(failed) > 5:
    print(f"    ... and {len(failed) - 5} more failing jobs")
' 2>/dev/null || echo "  upstream CI: could not summarise response"
}

edited=0

bump() {
  local label=$1 current=$2 candidate=$3 url_prefix=$4 repo=$5
  if [ "$candidate" = "$current" ]; then
    return 0
  fi
  echo "Bumping $label: $current -> $candidate"
  edited=1
  report_upstream_ci "$repo" "$candidate"
  if [ "$dry_run" -eq 0 ]; then
    sed -i "s#$url_prefix/$current#$url_prefix/$candidate#" flake.nix
  fi
}

# --- CDDA stable tag (e.g. 0.I-1) ---
current_cdda=$(grep -o 'github:CleverRaven/Cataclysm-DDA/[^"]*' flake.nix | head -1 | sed 's#.*/##')
echo "CDDA current tag: $current_cdda"
if [ -n "$cdda_tags_file" ]; then
  cdda_tags=$(cat "$cdda_tags_file")
else
  cdda_tags=$(git ls-remote --tags https://github.com/CleverRaven/Cataclysm-DDA 2>/dev/null \
    | awk '{print $2}' | sed 's#refs/tags/##')
fi
cdda_tags=$(printf '%s\n' "$cdda_tags" | grep -E '^0\.[A-Z]-[0-9]+$' | sort -Vr)
echo "CDDA latest tag:  $(printf '%s\n' "$cdda_tags" | head -1)"
bump "CDDA stable tag" "$current_cdda" \
  "$(pick_candidate "$current_cdda" <<<"$cdda_tags")" \
  "github:CleverRaven/Cataclysm-DDA" \
  "CleverRaven/Cataclysm-DDA"

# --- CTLG dated tag (e.g. cataclysm-tlg-1.0-2026-10-16-0752) ---
current_ctlg=$(grep -o 'github:Cataclysm-TLG/Cataclysm-TLG/[^"]*' flake.nix | head -1 | sed 's#.*/##')
echo "CTLG current tag: $current_ctlg"
if [ -n "$ctlg_tags_file" ]; then
  ctlg_tags=$(cat "$ctlg_tags_file")
else
  ctlg_tags=$(git ls-remote --tags https://github.com/Cataclysm-TLG/Cataclysm-TLG 2>/dev/null \
    | awk '{print $2}' | sed 's#refs/tags/##')
fi
ctlg_tags=$(printf '%s\n' "$ctlg_tags" | grep -E '^cataclysm-tlg-' | sort -Vr)
echo "CTLG latest tag:  $(printf '%s\n' "$ctlg_tags" | head -1)"
bump "CTLG tag" "$current_ctlg" \
  "$(pick_candidate "$current_ctlg" <<<"$ctlg_tags")" \
  "github:Cataclysm-TLG/Cataclysm-TLG" \
  "Cataclysm-TLG/Cataclysm-TLG"

if [ "$dry_run" -eq 1 ]; then
  echo "dry run: nothing written (would edit: $edited)"
  exit 0
fi
if [ "$edited" -eq 0 ]; then
  echo "No pin change; nothing to verify"
  exit 0
fi

# The refs changed, so the lock entries no longer match: lock them (only the
# changed inputs move) and assert the result evaluates. Anything less than a
# clean evaluation is restored rather than committed.
echo "Locking the changed inputs"
if ! nix flake lock; then
  echo "detect-release-bumps: nix flake lock failed; restoring" >&2
  git checkout -- flake.nix flake.lock
  exit 1
fi
echo "Verifying the flake still evaluates"
if ! nix eval --raw .#packages.x86_64-linux.ctlg-tiles.drvPath >/dev/null; then
  echo "detect-release-bumps: flake does not evaluate; restoring" >&2
  git checkout -- flake.nix flake.lock
  exit 1
fi
echo "Pin bumped, locked and evaluated (this repository's publish run decides whether it builds)"
exit 0
