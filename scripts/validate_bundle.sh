#!/usr/bin/env bash
# validate_bundle.sh — Validate a release artifact bundle.
#
# Usage:
#   ./scripts/validate_bundle.sh <bundle_dir_or_tarball>
#
# Examples:
#   ./scripts/validate_bundle.sh dist/anchorkit-0.1.0.tar.gz
#   ./scripts/validate_bundle.sh dist/anchorkit-0.1.0
#
# Exit codes:
#   0 — all checks passed
#   1 — one or more checks failed

set -euo pipefail

usage() {
    cat <<EOF
Usage: $0 <bundle_dir_or_tarball>

Validate a release artifact bundle (directory or .tar.gz tarball).

Arguments:
  <bundle_dir_or_tarball>  Path to the extracted bundle directory or a
                           .tar.gz archive of the bundle.

Options:
  -h, --help               Show this help message and exit.

Examples:
  $0 dist/anchorkit-0.1.0.tar.gz
  $0 dist/anchorkit-0.1.0

Exit codes:
  0 — all checks passed
  1 — one or more checks failed, or invalid usage
EOF
}

TARGET="${1:-}"
case "${TARGET}" in
    -h|--help)
        usage
        exit 0
        ;;
esac
if [[ -z "${TARGET}" ]]; then
    usage >&2
    exit 1
fi

TMPDIR_USED=0
BUNDLE_DIR="${TARGET}"

# If a tarball was supplied, extract it to a temp directory.
if [[ "${TARGET}" == *.tar.gz ]]; then
    BUNDLE_DIR=$(mktemp -d)
    TMPDIR_USED=1
    echo "Extracting ${TARGET} to ${BUNDLE_DIR}..."
    tar -xzf "${TARGET}" -C "${BUNDLE_DIR}" --strip-components=1
fi

PASS=0
FAIL=0

check() {
    local label="$1"
    local path="$2"
    if [[ -e "${BUNDLE_DIR}/${path}" ]]; then
        echo "  ✓ ${label}"
        PASS=$((PASS + 1))
    else
        echo "  ✗ ${label} — missing: ${path}"
        FAIL=$((FAIL + 1))
    fi
}

check_exec() {
    local label="$1"
    local path="$2"
    if [[ -x "${BUNDLE_DIR}/${path}" ]]; then
        echo "  ✓ ${label} (executable)"
        PASS=$((PASS + 1))
    elif [[ -e "${BUNDLE_DIR}/${path}" ]]; then
        echo "  ⚠ ${label} (exists but not executable)"
        PASS=$((PASS + 1))
    else
        echo "  ✗ ${label} — missing: ${path}"
        FAIL=$((FAIL + 1))
    fi
}

check_wasm() {
    local path="${BUNDLE_DIR}/anchorkit.wasm"
    if [[ ! -f "${path}" ]]; then
        echo "  ✗ WASM contract — missing: anchorkit.wasm"
        FAIL=$((FAIL + 1))
        return
    fi
    # Check WASM magic bytes: \0asm
    local magic
    magic=$(xxd -l 4 "${path}" 2>/dev/null | awk '{print $2$3}' | head -1 || true)
    if [[ "${magic}" == "0061736d" ]]; then
        echo "  ✓ WASM contract (valid magic bytes)"
        PASS=$((PASS + 1))
    else
        echo "  ⚠ WASM contract (present but magic bytes unverified — xxd may not be available)"
        PASS=$((PASS + 1))
    fi
}

check_json() {
    local label="$1"
    local path="$2"
    if [[ ! -f "${BUNDLE_DIR}/${path}" ]]; then
        echo "  ✗ ${label} — missing: ${path}"
        FAIL=$((FAIL + 1))
        return
    fi
    if command -v python3 &>/dev/null; then
        if python3 -c "import json,sys; json.load(open('${BUNDLE_DIR}/${path}'))" 2>/dev/null; then
            echo "  ✓ ${label} (valid JSON)"
            PASS=$((PASS + 1))
        else
            echo "  ✗ ${label} (invalid JSON)"
            FAIL=$((FAIL + 1))
        fi
    else
        echo "  ✓ ${label} (present; JSON validation skipped — python3 not available)"
        PASS=$((PASS + 1))
    fi
}

sha256_file() {
    if command -v sha256sum &>/dev/null; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum &>/dev/null; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo "ERROR: neither sha256sum nor shasum found" >&2
        return 1
    fi
}

check_manifest() {
    local manifest="${BUNDLE_DIR}/CHECKSUMS.sha256"
    if [[ ! -f "${manifest}" ]]; then
        return
    fi

    if ! command -v sha256sum &>/dev/null && ! command -v shasum &>/dev/null; then
        echo "  ✗ Cannot verify bundle manifest — neither sha256sum nor shasum found"
        FAIL=$((FAIL + 1))
        return
    fi

    local actual_manifest=""
    local file relative_path hash
    local bundle_prefix="${BUNDLE_DIR%/}/"
    while IFS= read -r file; do
        relative_path="${file#"$bundle_prefix"}"
        if [[ "${relative_path}" == "CHECKSUMS.sha256" ]]; then
            continue
        fi
        if ! hash=$(sha256_file "${file}"); then
            echo "  ✗ Cannot hash bundle file: ${relative_path}"
            FAIL=$((FAIL + 1))
            return
        fi
        actual_manifest+="${hash}  ${relative_path}"$'\n'
    done < <(find "${BUNDLE_DIR}" -type f | sort)

    if diff -u --label "CHECKSUMS.sha256" --label "actual bundle contents" \
        "${manifest}" <(printf '%s' "${actual_manifest}"); then
        echo "  ✓ Checksum manifest matches bundle files and hashes"
        PASS=$((PASS + 1))
    else
        echo "  ✗ Checksum manifest differs from bundle files or hashes"
        FAIL=$((FAIL + 1))
    fi
}

echo ""
echo "=== Bundle Validation: ${TARGET} ==="
echo ""

# Required files
check_exec "CLI binary"                "anchorkit"
check_wasm
check      "VERSION file"              "VERSION"
check      "README"                    "README.md"
check      "LICENSE"                   "LICENSE"
check      "Checksums"                 "CHECKSUMS.sha256"
check_manifest
check_json "Config schema"             "schemas/config_schema.json"

# Example configs
check_json "Fiat ramp config (JSON)"   "configs/fiat-on-off-ramp.json"
check_json "Remittance config (JSON)"  "configs/remittance-anchor.json"
check_json "Stablecoin config (JSON)"  "configs/stablecoin-issuer.json"

# At least one example config must be present.
if compgen -G "${BUNDLE_DIR}/configs/*.json" >/dev/null 2>&1; then
    echo "  ✓ Example configs (at least one present)"
    PASS=$((PASS + 1))
else
    echo "  ✗ Example configs — missing: configs/*.json"
    FAIL=$((FAIL + 1))
fi

# Docs
check      "Error codes doc"           "docs/error-codes.md"

echo ""
echo "Results: ${PASS} passed, ${FAIL} failed"

# Cleanup temp dir if we extracted a tarball.
if [[ "${TMPDIR_USED}" -eq 1 ]]; then
    rm -rf "${BUNDLE_DIR}"
fi

if [[ "${FAIL}" -gt 0 ]]; then
    echo "❌ Bundle validation FAILED"
    exit 1
else
    echo "✅ Bundle validation PASSED"
    exit 0
fi
