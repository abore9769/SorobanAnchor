#!/bin/bash
# Coverage metrics script for critical modules
# Generates test coverage reports for contract, rate_limiter, retry, and transaction_state_tracker

set -e

usage() {
    cat <<'EOF'
Usage: scripts/coverage.sh [OPTIONS]

Generate test coverage reports for critical modules
(contract, rate_limiter, retry, transaction_state_tracker).

Options:
  -h, --help    Show this help message and exit

Exit codes:
  0  Coverage report generated successfully (or help displayed)
  1  Coverage generation failed

Output:
  HTML report written to coverage/index.html
EOF
}

for arg in "$@"; do
    case "$arg" in
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            usage >&2
            exit 1
            ;;
    esac
done

COVERAGE_DIR="coverage"
MODULES=("contract" "rate_limiter" "retry" "transaction_state_tracker")

echo "=== SorobanAnchor Test Coverage Report ==="
echo "Generating coverage metrics for critical modules..."
echo ""

# Create coverage directory
mkdir -p "$COVERAGE_DIR"

# Install tarpaulin if not present
if ! command -v cargo-tarpaulin &> /dev/null; then
    echo "Installing cargo-tarpaulin..."
    cargo install cargo-tarpaulin
fi

# Generate coverage report
echo "Running coverage analysis..."
cargo tarpaulin \
    --out Html \
    --output-dir "$COVERAGE_DIR" \
    --exclude-files tests/* \
    --timeout 300 \
    --verbose

# Generate module-specific coverage summary
echo ""
echo "=== Module Coverage Summary ==="
for module in "${MODULES[@]}"; do
    echo ""
    echo "Module: $module"
    echo "File: src/${module}.rs"
    
    # Count lines and estimate coverage from test files
    if [ -f "src/${module}.rs" ]; then
        lines=$(wc -l < "src/${module}.rs")
        echo "  Total lines: $lines"
    fi
done

echo ""
echo "=== Coverage Report Generated ==="
echo "HTML report: $COVERAGE_DIR/index.html"
echo ""
echo "Recommended coverage targets:"
echo "  - contract.rs: >= 85%"
echo "  - rate_limiter.rs: >= 90%"
echo "  - retry.rs: >= 90%"
echo "  - transaction_state_tracker.rs: >= 85%"