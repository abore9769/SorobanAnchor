#!/usr/bin/env bash
# validate_all.sh — Validate all AnchorKit config files against config_schema.json.
# Supports JSON natively; converts TOML to JSON via yq/dasel (falls back to Python).
# Validates with ajv-cli if available, otherwise falls back to validate_config_strict.py.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
SCHEMA="$PROJECT_ROOT/config_schema.json"
CONFIGS_DIR="$PROJECT_ROOT/configs"
VALIDATOR_PY="$SCRIPT_DIR/validate_config_strict.py"
FAILED=0
OFFLINE="${OFFLINE:-0}"

# ── helpers ────────────────────────────────────────────────────────────────────

usage() {
  cat <<'EOF'
Usage: validate_all.sh [OPTIONS]

Validate all AnchorKit config files against config_schema.json.

Options:
  -h, --help     Show this help message and exit
      --offline  Offline-only mode: validate local files/artifacts only and
                 skip any network-dependent steps (also enabled via OFFLINE=1)

Exit codes:
  0  All configs valid (or help displayed)
  1  One or more configs failed validation, or a required tool/schema is missing
EOF
}

die() { echo "❌ $*" >&2; exit 1; }

# ── argument parsing ───────────────────────────────────────────────────────────

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --offline)
      OFFLINE=1
      ;;
    *)
      echo "❌ Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

require_schema() {
  [ -f "$SCHEMA" ] || die "Schema not found: $SCHEMA"
}

# Convert a TOML file to a temp JSON file; print the temp path.
toml_to_json() {
  local toml_file="$1"
  local tmp
  tmp="$(mktemp /tmp/anchorkit_XXXXXX.json)"

  if command -v yq &>/dev/null; then
    yq -o=json '.' "$toml_file" > "$tmp"
  elif command -v dasel &>/dev/null; then
    dasel -f "$toml_file" -r toml -w json '.' > "$tmp"
elif command -v python3 &>/dev/null; then
    python3 - "$toml_file" "$tmp" <<'PYEOF'
import sys, json, pathlib
p = pathlib.Path(sys.argv[1])
try:
    import tomllib
except ImportError:
    try:
        import tomli as tomllib
    except ImportError:
        import toml as tomllib
data = tomllib.loads(p.read_text())
json.dump(data, open(sys.argv[2], "w"), indent=2)
PYEOF
  else
     die "No TOML converter found. Install yq, dasel, or python3+toml."
  fi

  echo "$tmp"
}

# Validate a single JSON file against the schema.
validate_json() {
  local json_file="$1"
  local label="$2"

  if command -v ajv &>/dev/null; then
    ajv validate -s "$SCHEMA" -d "$json_file" --spec=draft7 --errors=text 2>&1 \
      || { echo "  ❌ $label"; return 1; }
  elif [ -f "$VALIDATOR_PY" ] && command -v python3 &>/dev/null; then
    python3 "$VALIDATOR_PY" "$json_file" "$SCHEMA" \
      || { echo "  ❌ $label"; return 1; }
  else
    die "No validator found. Install ajv-cli (npm i -g ajv-cli) or python3+jsonschema."
  fi

  echo "  ✅ $label"
}

# ── main ───────────────────────────────────────────────────────────────────────

require_schema

echo "🔍 AnchorKit Config Validation"
echo "Schema: $SCHEMA"
if [ "$OFFLINE" = "1" ]; then
  echo "Mode: offline (network-dependent checks skipped)"
fi
echo ""

if [ "$OFFLINE" = "1" ]; then
  echo "⏭️  Skipped (offline mode): network-dependent checks"
  echo ""
fi

TMPFILES=()
cleanup() { rm -f "${TMPFILES[@]}"; }
trap cleanup EXIT

for file in "$CONFIGS_DIR"/*.json "$CONFIGS_DIR"/*.toml; do
  [ -f "$file" ] || continue
  label="$(basename "$file")"

  if [[ "$file" == *.toml ]]; then
    tmp="$(toml_to_json "$file")"
    TMPFILES+=("$tmp")
    validate_json "$tmp" "$label (converted from TOML)" || FAILED=1
  else
    validate_json "$file" "$label" || FAILED=1
  fi
done

# ── strict validator self-check (positive + negative) ──────────────────────────

if [ -f "$VALIDATOR_PY" ] && command -v python3 &>/dev/null; then
  echo ""
  echo "🧪 Strict validator self-check"

  VALID_SAMPLE="$CONFIGS_DIR/fiat-on-off-ramp.toml"
  INVALID_SAMPLE="$PROJECT_ROOT/examples/invalid-config-sample.toml"

  if [ -f "$VALID_SAMPLE" ]; then
    valid_json="$(toml_to_json "$VALID_SAMPLE")"
    TMPFILES+=("$valid_json")
    if python3 "$VALIDATOR_PY" "$valid_json" "$SCHEMA" >/dev/null 2>&1; then
      echo "  ✅ valid sample accepted"
    else
      echo "  ❌ valid sample was rejected"
      FAILED=1
    fi
  else
    echo "  ⚠️  valid sample not found: $VALID_SAMPLE"
  fi

  if [ -f "$INVALID_SAMPLE" ]; then
    invalid_json="$(toml_to_json "$INVALID_SAMPLE")"
    TMPFILES+=("$invalid_json")
    if python3 "$VALIDATOR_PY" "$invalid_json" "$SCHEMA" >/dev/null 2>&1; then
      echo "  ❌ invalid sample was accepted"
      FAILED=1
    else
      diag="$(python3 "$VALIDATOR_PY" "$invalid_json" "$SCHEMA" 2>&1 || true)"
      if [ -n "$diag" ]; then
        echo "  ✅ invalid sample rejected with diagnostic"
      else
        echo "  ❌ invalid sample rejected without diagnostic"
        FAILED=1
      fi
    fi
  else
    echo "  ⚠️  invalid sample not found: $INVALID_SAMPLE"
  fi
fi

echo ""
if [ "$FAILED" -ne 0 ]; then
  echo "❌ One or more configs failed validation."
  exit 1
fi
echo "✅ All configs valid."
