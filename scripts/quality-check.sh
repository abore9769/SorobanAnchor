#!/bin/bash
# Quality check script for AnchorKit
# Runs formatting and linting checks locally
# Usage: bash scripts/quality-check.sh [target]
# Targets: all (default), native, wasm

set -e

usage() {
    cat <<'EOF'
Usage: bash scripts/quality-check.sh [target]

Run formatting, linting, and test checks for AnchorKit.

Targets:
  all      Run formatting, clippy (all targets/features), and tests (default)
  native   Run formatting, clippy (native targets), and tests
  wasm     Run formatting, clippy, and release build for wasm32-unknown-unknown

Options:
  -h, --help   Show this help message and exit

Exit codes:
  0  All requested checks passed
  1  A check failed or an unknown target was provided
EOF
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
esac

TARGET="${1:-all}"

# Run a test command while streaming its output, and on failure print a concise
# snapshot summary (referenced fixture paths + review/update command).
run_tests_with_snapshot_summary() {
    local output_file
    output_file="$(mktemp)"
    local status=0

    "$@" 2>&1 | tee "$output_file" || status=$?

    if [ "$status" -ne 0 ]; then
        local fixtures
        fixtures="$(grep -oE 'test_snapshots/[^"[:space:]]+\.json' "$output_file" | sort -u || true)"
        if [ -n "$fixtures" ]; then
            echo ""
            echo "📸 Snapshot test failures detected. Review the following fixtures:"
            while IFS= read -r fixture; do
                echo "   - $fixture"
            done <<< "$fixtures"
            echo ""
            echo "   Review/update snapshots with:"
            echo "     cargo insta review"
            echo "     cargo insta accept"
            echo "   See docs/snapshot-testing.md for details."
        fi
    fi

    rm -f "$output_file"
    return "$status"
}

echo "🔍 Running quality checks for target: $TARGET"
echo ""
=======

case "$TARGET" in
    all)
        echo "📋 Checking formatting..."
        cargo fmt --all -- --check
        echo "✓ Formatting OK"
        echo ""
        
        echo "🔗 Running clippy on all targets..."
        cargo clippy --all-targets --all-features -- -D warnings
        echo "✓ Clippy OK"
        echo ""
        
        echo "🧪 Running tests..."
        run_tests_with_snapshot_summary cargo test
        echo "✓ Tests OK"
        ;;
    
    native)
        echo "📋 Checking formatting..."
        cargo fmt --all -- --check
        echo "✓ Formatting OK"
        echo ""
        
        echo "🔗 Running clippy on native targets..."
        cargo clippy --lib --bins --tests --examples -- -D warnings
        echo "✓ Clippy OK"
        echo ""
        
        echo "🧪 Running tests..."
        run_tests_with_snapshot_summary cargo test
        echo "✓ Tests OK"
        ;;
    
    wasm)
        echo "📋 Checking formatting..."
        cargo fmt --all -- --check
        echo "✓ Formatting OK"
        echo ""
        
        echo "🔗 Running clippy on WASM target..."
        cargo clippy --target wasm32-unknown-unknown --no-default-features --features wasm -- -D warnings
        echo "✓ Clippy OK"
        echo ""
        
        echo "🏗️  Building WASM..."
        cargo build --release --target wasm32-unknown-unknown --no-default-features --features wasm
        echo "✓ WASM build OK"
        ;;
    
    *)
        echo "Error: Unknown target '$TARGET'"
        echo "Valid targets: all, native, wasm"
        echo "Run 'bash scripts/quality-check.sh --help' for usage."
        exit 1
        ;;
esac

echo ""
echo "✓ All quality checks passed!"
