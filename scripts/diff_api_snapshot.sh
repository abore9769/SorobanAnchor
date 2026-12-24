#!/usr/bin/env bash
# diff_api_snapshot.sh — Compare two API contract snapshots.
# Usage: ./scripts/diff_api_snapshot.sh <old.json> <new.json>
#
# Output sections (only non-empty sections are printed):
#   Removed items  (BREAKING)      — "- name"
#   Changed items                  — "~ name: field old → new"
#                                    a changed `kind` is BREAKING; doc-only changes are not
#   Added items    (non-breaking)  — "+ name"
#
# Exit code 0 = no breaking changes detected
# Exit code 1 = breaking changes detected (removed or changed items)

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <old-snapshot.json> <new-snapshot.json>" >&2
  exit 2
fi

OLD=$1
NEW=$2

if ! command -v jq &>/dev/null; then
  echo "ERROR: jq is required but not found in PATH." >&2
  exit 2
fi

OLD_NAMES=$(jq -r '.[].name' "$OLD" | sort)
NEW_NAMES=$(jq -r '.[].name' "$NEW" | sort)

REMOVED=$(comm -23 <(printf '%s\n' "$OLD_NAMES") <(printf '%s\n' "$NEW_NAMES"))
ADDED=$(comm -13 <(printf '%s\n' "$OLD_NAMES") <(printf '%s\n' "$NEW_NAMES"))

# Field-level changes for items present in both snapshots, one per line:
#   <name>\t<field>\t<old>\t<new>
# `id` is excluded: rustdoc ids are not stable between builds. Doc text is
# reported as changed without dumping its (possibly multi-line) contents.
CHANGED=$(jq -rn --slurpfile o "$OLD" --slurpfile n "$NEW" '
  def by_name: map(select(.name != null) | {key: .name, value: .}) | from_entries;
  ($o[0] | by_name) as $om
  | ($n[0] | by_name) as $nm
  | $om | keys[] as $k
  | select($nm | has($k))
  | $om[$k] as $a | $nm[$k] as $b
  | ($a + $b | keys[]) as $f
  | select($f != "id" and $f != "name" and $a[$f] != $b[$f])
  | if $f == "docs" then "\($k)\t\($f)\t(updated)\t"
    else "\($k)\t\($f)\t\($a[$f] | tojson)\t\($b[$f] | tojson)" end
')

BREAKING=false

echo "=== API diff: $(basename "$OLD") → $(basename "$NEW") ==="
echo ""

if [[ -n "$REMOVED" ]]; then
  echo "### Removed items (BREAKING)"
  while IFS= read -r name; do
    echo "  - $name"
  done <<< "$REMOVED"
  BREAKING=true
  echo ""
fi

CHANGED_COUNT=0
if [[ -n "$CHANGED" ]]; then
  echo "### Changed items"
  while IFS=$'\t' read -r name field old new; do
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    if [[ "$field" == "docs" ]]; then
      echo "  ~ $name: docs updated (non-breaking)"
    else
      echo "  ~ $name: $field $old → $new (BREAKING)"
      BREAKING=true
    fi
  done <<< "$CHANGED"
  echo ""
fi

if [[ -n "$ADDED" ]]; then
  echo "### Added items (non-breaking)"
  while IFS= read -r name; do
    echo "  + $name"
  done <<< "$ADDED"
  echo ""
fi

if [[ "$REMOVED" == "" && "$ADDED" == "" && "$CHANGED" == "" ]]; then
  echo "No public API surface changes detected."
fi

count() { [[ -n "$1" ]] && printf '%s\n' "$1" | wc -l | tr -d ' ' || echo 0; }
echo "Summary: $(count "$REMOVED") removed, ${CHANGED_COUNT} changed, $(count "$ADDED") added"

if $BREAKING; then
  echo ""
  echo "RESULT: Breaking changes detected. Two maintainer approvals required." >&2
  exit 1
else
  echo "RESULT: No breaking changes."
  exit 0
fi
