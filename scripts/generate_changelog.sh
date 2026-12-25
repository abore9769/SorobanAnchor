#!/usr/bin/env bash
# generate_changelog.sh — Generate or preview CHANGELOG.md from conventional commits.
# Usage: ./scripts/generate_changelog.sh [<tag>] [--dry-run] [--prepend]
#
# Requires: git-cliff  (install: cargo install git-cliff)
# Output:   CHANGELOG.md (repo root) unless --dry-run is passed

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

DRY_RUN=false
PREPEND=false
TAG=""

usage() {
  cat <<'EOF'
Usage: ./scripts/generate_changelog.sh [<tag>] [--dry-run] [--prepend]

Generate or preview CHANGELOG.md from conventional commits.

Options:
  <tag>        Release tag to generate for (e.g. v1.2.3 or 1.2.3).
               Defaults to the version in Cargo.toml.
  --dry-run    Print the generated changelog to stdout without writing files.
  --prepend    Prepend the generated section to CHANGELOG.md instead of
               overwriting it.
  -h, --help   Show this help message and exit.

Exit codes:
  0  Success (including --help).
  1  git-cliff is not installed or generation failed.
EOF
}

for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    --dry-run) DRY_RUN=true ;;
    --prepend) PREPEND=true ;;
    v*)        TAG="$arg" ;;
    [0-9]*)    TAG="v$arg" ;;
  esac
done

# Default tag from Cargo.toml version
if [[ -z "$TAG" ]]; then
  VERSION=$(grep '^version' "$ROOT/Cargo.toml" | head -1 | sed 's/.*= *"\(.*\)"/\1/')
  TAG="v${VERSION}"
fi

if ! git -C "$ROOT" describe --tags --match 'v[0-9]*' --abbrev=0 >/dev/null 2>&1; then
  echo "No version tags found; using available local history with fallback tag $TAG." >&2
fi

if ! command -v git-cliff &>/dev/null; then
  echo "ERROR: git-cliff is not installed." >&2
  echo "  Install with: cargo install git-cliff" >&2
  exit 1
fi

echo "Generating changelog for $TAG..."

# Validate generated changelog content for duplicate section headings or commit entries.
# Usage: check_changelog_duplicates <file>
check_changelog_duplicates() {
  local file="$1"
  local dup_headings dup_commits status=0

  dup_headings=$(grep -E '^#{2,3} ' "$file" | sort | uniq -d || true)
  dup_commits=$(grep -E '^[-*] ([0-9a-f]{7,40} )?[^ ]' "$file" | sort | uniq -d || true)

  if [[ -n "$dup_headings" ]]; then
    echo "ERROR: Duplicate section headings found in generated changelog:" >&2
    echo "$dup_headings" | sed 's/^/  /' >&2
    status=1
  fi

  if [[ -n "$dup_commits" ]]; then
    echo "ERROR: Duplicate commit entries found in generated changelog:" >&2
    echo "$dup_commits" | sed 's/^/  /' >&2
    status=1
  fi

  return $status
}

TMP_OUT="$(mktemp)"
trap 'rm -f "$TMP_OUT"' EXIT

git -C "$ROOT" cliff --unreleased --tag "$TAG" >"$TMP_OUT"

if ! check_changelog_duplicates "$TMP_OUT"; then
  echo "ERROR: Changelog validation failed; aborting." >&2
  exit 1
fi

if $DRY_RUN; then
  cat "$TMP_OUT"
  exit 0
fi

if $PREPEND; then
  git -C "$ROOT" cliff --unreleased --tag "$TAG" --prepend "$ROOT/CHANGELOG.md"
  echo "Changelog prepended to CHANGELOG.md"
else
  cp "$TMP_OUT" "$ROOT/CHANGELOG.md"
  echo "CHANGELOG.md written."
fi
