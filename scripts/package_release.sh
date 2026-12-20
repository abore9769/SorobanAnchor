#!/usr/bin/env bash
# package_release.sh — Build and bundle all SorobanAnchor release artifacts.
#
# Usage:
#   ./scripts/package_release.sh [OPTIONS] [VERSION]
#
# Arguments:
#   VERSION   Optional semver string (e.g. "0.2.0"). Defaults to the value in
#             Cargo.toml if not supplied.
#
# Options:
#   -h, --help          Show this help text and exit.
#   --max-size <SIZE>   Fail if the total artifact size exceeds SIZE.
#                       Accepts bytes or a K/M/G suffix (e.g. 512K, 10M).
#                       Defaults to $ANCHORKIT_MAX_ARTIFACT_SIZE, or 50M.
#
# Outputs:
#   dist/anchorkit-<VERSION>.tar.gz   — release tarball
#   dist/anchorkit-<VERSION>/         — unpacked artifact directory
#   dist/anchorkit-<VERSION>.sha256   — tarball checksum (when available)
#
# Required tools:
#   cargo, rustup (with wasm32-unknown-unknown target), tar
#
# Optional tools:
#   wasm-opt (binaryen) — optimizes the WASM artifact if available
#   sha256sum / shasum  — generates a checksum file
#
# Exit codes:
#   0  Packaging succeeded and artifact size is within the limit.
#   1  Packaging failed (missing tool, build error, etc.).
#   2  Invalid usage (unknown option, bad --max-size value).
#   3  Total artifact size exceeded the configured limit.

set -euo pipefail

# ── Help ─────────────────────────────────────────────────────────────────────
usage() {
    cat <<'EOF'
Usage: ./scripts/package_release.sh [OPTIONS] [VERSION]

Build and bundle all SorobanAnchor release artifacts.

Arguments:
  VERSION              Optional semver string (e.g. "0.2.0"). Defaults to the
                       value in Cargo.toml if not supplied.

Options:
  -h, --help           Show this help text and exit.
  --max-size <SIZE>    Fail if the total artifact size exceeds SIZE.
                       Accepts bytes or a K/M/G suffix (e.g. 512K, 10M).
                       Defaults to $ANCHORKIT_MAX_ARTIFACT_SIZE, or 50M.

Outputs:
  dist/anchorkit-<VERSION>.tar.gz   Release tarball
  dist/anchorkit-<VERSION>/         Unpacked artifact directory
  dist/anchorkit-<VERSION>.sha256   Tarball checksum (when available)

Required tools:
  cargo, rustup (with wasm32-unknown-unknown target), tar

Optional tools:
  wasm-opt (binaryen)  Optimizes the WASM artifact if available
  sha256sum / shasum   Generates a checksum file

Exit codes:
  0  Packaging succeeded and artifact size is within the limit.
  1  Packaging failed (missing tool, build error, etc.).
  2  Invalid usage (unknown option, bad --max-size value).
  3  Total artifact size exceeded the configured limit.
EOF
}

# Parse a size string (bytes or K/M/G suffix) into bytes.
parse_size() {
    local raw="$1"
    local num unit mult
    if [[ ! "${raw}" =~ ^([0-9]+)([KkMmGg]?)$ ]]; then
        return 1
    fi
    num="${BASH_REMATCH[1]}"
    unit="${BASH_REMATCH[2]}"
    case "${unit}" in
        K|k) mult=1024 ;;
        M|m) mult=$((1024 * 1024)) ;;
        G|g) mult=$((1024 * 1024 * 1024)) ;;
        *)   mult=1 ;;
    esac
    echo $((num * mult))
}

# Human-readable byte count.
human_size() {
    local bytes="$1"
    if [[ "${bytes}" -ge $((1024 * 1024 * 1024)) ]]; then
        awk -v b="${bytes}" 'BEGIN { printf "%.2fG", b / 1073741824 }'
    elif [[ "${bytes}" -ge $((1024 * 1024)) ]]; then
        awk -v b="${bytes}" 'BEGIN { printf "%.2fM", b / 1048576 }'
    elif [[ "${bytes}" -ge 1024 ]]; then
        awk -v b="${bytes}" 'BEGIN { printf "%.2fK", b / 1024 }'
    else
        echo "${bytes}B"
    fi
}

# Portable file size in bytes.
file_size_bytes() {
    wc -c < "$1" | tr -d '[:space:]'
}

# ── Parse arguments ──────────────────────────────────────────────────────────
MAX_SIZE_RAW="${ANCHORKIT_MAX_ARTIFACT_SIZE:-50M}"
VERSION_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --max-size)
            if [[ $# -lt 2 ]]; then
                echo "Error: --max-size requires a value" >&2
                exit 2
            fi
            MAX_SIZE_RAW="$2"
            shift 2
            ;;
        --max-size=*)
            MAX_SIZE_RAW="${1#--max-size=}"
            shift
            ;;
        -*)
            echo "Error: unknown option: $1" >&2
            echo "Run with --help for usage." >&2
            exit 2
            ;;
        *)
            if [[ -n "${VERSION_ARG}" ]]; then
                echo "Error: unexpected argument: $1" >&2
                exit 2
            fi
            VERSION_ARG="$1"
            shift
            ;;
    esac
done

if ! MAX_SIZE_BYTES=$(parse_size "${MAX_SIZE_RAW}"); then
    echo "Error: invalid --max-size value: ${MAX_SIZE_RAW}" >&2
    exit 2
fi

# ── Resolve version ──────────────────────────────────────────────────────────
CARGO_VERSION=$(grep '^version' Cargo.toml | head -1 | sed 's/.*= *"\(.*\)"/\1/')
VERSION="${VERSION_ARG:-$CARGO_VERSION}"
DIST_DIR="dist"
BUNDLE_DIR="${DIST_DIR}/anchorkit-${VERSION}"
TARBALL="${DIST_DIR}/anchorkit-${VERSION}.tar.gz"
WASM_TARGET="wasm32-unknown-unknown"
WASM_OUT="target/${WASM_TARGET}/release/anchorkit.wasm"
WASM_OPT_OUT="${BUNDLE_DIR}/anchorkit.opt.wasm"

echo "=== SorobanAnchor Release Packaging ==="
echo "    Version : ${VERSION}"
echo "    Bundle  : ${BUNDLE_DIR}"
echo "    Tarball : ${TARBALL}"
echo ""

# ── Step 1: Ensure WASM target is installed ──────────────────────────────────
echo "[1/7] Checking wasm32-unknown-unknown target..."
if ! rustup target list --installed | grep -q "${WASM_TARGET}"; then
    echo "      Installing ${WASM_TARGET}..."
    rustup target add "${WASM_TARGET}"
fi
echo "      OK"

# ── Step 2: Build native CLI binary ─────────────────────────────────────────
echo "[2/7] Building native CLI binary (release)..."
cargo build --release
echo "      OK: target/release/anchorkit"

# ── Step 3: Build WASM contract ──────────────────────────────────────────────
echo "[3/7] Building WASM contract..."
cargo build --release \
    --target "${WASM_TARGET}" \
    --no-default-features \
    --features wasm
echo "      OK: ${WASM_OUT}"
echo "      Raw size: $(du -sh "${WASM_OUT}" | cut -f1)"

# ── Step 4: Optimize WASM (optional) ────────────────────────────────────────
echo "[4/7] Optimizing WASM (wasm-opt)..."
if command -v wasm-opt &>/dev/null; then
    wasm-opt -Oz --strip-debug "${WASM_OUT}" -o "${WASM_OUT}.opt"
    echo "      Optimized size: $(du -sh "${WASM_OUT}.opt" | cut -f1)"
    WASM_FINAL="${WASM_OUT}.opt"
else
    echo "      wasm-opt not found — skipping optimization (install binaryen for smaller output)"
    WASM_FINAL="${WASM_OUT}"
fi

# ── Step 5: Assemble bundle directory ────────────────────────────────────────
echo "[5/7] Assembling bundle at ${BUNDLE_DIR}..."
rm -rf "${BUNDLE_DIR}"
mkdir -p "${BUNDLE_DIR}/configs"
mkdir -p "${BUNDLE_DIR}/docs"
mkdir -p "${BUNDLE_DIR}/schemas"

# CLI binary
cp "target/release/anchorkit" "${BUNDLE_DIR}/anchorkit"

# WASM contract
cp "${WASM_FINAL}" "${BUNDLE_DIR}/anchorkit.wasm"

# Schema files
cp "config_schema.json" "${BUNDLE_DIR}/schemas/config_schema.json"

# Example configs
cp configs/*.json "${BUNDLE_DIR}/configs/" 2>/dev/null || true
cp configs/*.toml "${BUNDLE_DIR}/configs/" 2>/dev/null || true

# Documentation
cp README.md "${BUNDLE_DIR}/README.md"
cp LICENSE   "${BUNDLE_DIR}/LICENSE"
cp -r docs/* "${BUNDLE_DIR}/docs/" 2>/dev/null || true

# Write a VERSION file
echo "${VERSION}" > "${BUNDLE_DIR}/VERSION"

echo "      Bundle contents:"
find "${BUNDLE_DIR}" -type f | sort | sed 's/^/        /'

# ── Step 6: Create preliminary tarball (will be rebuilt with CHECKSUMS) ──────
echo "[6/7] Assembling tarball ${TARBALL}..."
mkdir -p "${DIST_DIR}"

# ── Step 6b: Generate per-artifact checksum manifest inside the bundle ───────
echo "[6b] Generating per-artifact checksum manifest (CHECKSUMS.sha256)..."
sha256_artifact() {
    if command -v sha256sum &>/dev/null; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum &>/dev/null; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo "UNAVAILABLE"
    fi
}

CHECKSUMS_FILE="${BUNDLE_DIR}/CHECKSUMS.sha256"
{
    find "${BUNDLE_DIR}" -type f | sort | while read -r f; do
        hash=$(sha256_artifact "$f")
        rel="${f#${BUNDLE_DIR}/}"
        echo "${hash}  ${rel}"
    done
} > "${CHECKSUMS_FILE}"
echo "      Written: ${CHECKSUMS_FILE}"

# ── Step 7: Generate tarball checksum ────────────────────────────────────────
echo "[7/7] Generating tarball checksum..."
# Rebuild the tarball now that CHECKSUMS.sha256 is inside the bundle.
tar -czf "${TARBALL}" -C "${DIST_DIR}" "anchorkit-${VERSION}"

CHECKSUM_FILE="${DIST_DIR}/anchorkit-${VERSION}.sha256"
if command -v sha256sum &>/dev/null; then
    sha256sum "${TARBALL}" > "${CHECKSUM_FILE}"
elif command -v shasum &>/dev/null; then
    shasum -a 256 "${TARBALL}" > "${CHECKSUM_FILE}"
else
    echo "      sha256sum/shasum not found — skipping checksum"
    CHECKSUM_FILE=""
fi
if [[ -n "${CHECKSUM_FILE}" ]]; then
    echo "      Checksum: $(cat "${CHECKSUM_FILE}")"
fi

# ── Step 8: Report artifact sizes and enforce limit ──────────────────────────
echo "[8/8] Reporting artifact sizes..."
TOTAL_SIZE_BYTES=0
echo "      Per-artifact sizes:"
while read -r f; do
    size=$(file_size_bytes "$f")
    TOTAL_SIZE_BYTES=$((TOTAL_SIZE_BYTES + size))
    rel="${f#${BUNDLE_DIR}/}"
    printf "        %-40s %10s (%s bytes)\n" "${rel}" "$(human_size "${size}")" "${size}"
done < <(find "${BUNDLE_DIR}" -type f | sort)

TARBALL_SIZE_BYTES=$(file_size_bytes "${TARBALL}")
TOTAL_SIZE_BYTES=$((TOTAL_SIZE_BYTES + TARBALL_SIZE_BYTES))
printf "        %-40s %10s (%s bytes)\n" "anchorkit-${VERSION}.tar.gz" "$(human_size "${TARBALL_SIZE_BYTES}")" "${TARBALL_SIZE_BYTES}"
echo "      Total size: $(human_size "${TOTAL_SIZE_BYTES}") (${TOTAL_SIZE_BYTES} bytes)"
echo "      Size limit: $(human_size "${MAX_SIZE_BYTES}") (${MAX_SIZE_BYTES} bytes)"

if [[ "${TOTAL_SIZE_BYTES}" -gt "${MAX_SIZE_BYTES}" ]]; then
    echo "Error: total artifact size $(human_size "${TOTAL_SIZE_BYTES}") (${TOTAL_SIZE_BYTES} bytes) exceeds limit $(human_size "${MAX_SIZE_BYTES}") (${MAX_SIZE_BYTES} bytes)." >&2
    echo "       Raise the limit with --max-size <SIZE> or ANCHORKIT_MAX_ARTIFACT_SIZE." >&2
    exit 3
fi
echo "      OK: within size limit"

echo ""
echo "=== Release packaging complete ==="
echo "    Tarball  : ${TARBALL}"
[[ -n "${CHECKSUM_FILE:-}" ]] && echo "    Checksum : ${CHECKSUM_FILE}"
echo ""
echo "Artifact manifest:"
echo "  anchorkit              — CLI binary"
echo "  anchorkit.wasm         — Soroban WASM contract"
echo "  schemas/config_schema.json — JSON schema for anchor configs"
echo "  configs/               — Example anchor configurations"
echo "  docs/                  — Documentation"
echo "  README.md              — Project documentation"
echo "  LICENSE                — MIT license"
echo "  VERSION                — Release version string"
echo "  CHECKSUMS.sha256       — Per-artifact SHA-256 checksums"
