#!/bin/bash
# Pre-commit hook for AnchorKit
# Install with: cp scripts/pre-commit-hook.sh .git/hooks/pre-commit && chmod +x .git/hooks/pre-commit

set -e

usage() {
    cat <<'EOF'
Usage: scripts/pre-commit-hook.sh [OPTIONS]

Run AnchorKit pre-commit checks: formatting, clippy lints, tests, and
documentation lint (when markdown files are staged).

Options:
  -h, --help    Show this help message and exit

Exit codes:
  0  All pre-commit checks passed (or help was requested)
  1  One or more checks failed

Install as a git hook with:
  cp scripts/pre-commit-hook.sh .git/hooks/pre-commit && chmod +x .git/hooks/pre-commit
EOF
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
esac

echo "🔍 Running pre-commit checks..."

# Check formatting
echo "  → Checking code formatting..."
if ! cargo fmt --all -- --check > /dev/null 2>&1; then
    echo "  ✗ Formatting issues found. Run 'cargo fmt --all' to fix."
    exit 1
fi
echo "  ✓ Formatting OK"

# Run clippy
echo "  → Running clippy lints..."
if ! cargo clippy --all-targets --all-features -- -D warnings > /dev/null 2>&1; then
    echo "  ✗ Clippy warnings found. Run 'cargo clippy --all-targets --all-features' to see details."
    exit 1
fi
echo "  ✓ Clippy OK"

# Run tests
echo "  → Running tests..."
if ! cargo test --all-features > /dev/null 2>&1; then
    echo "  ✗ Tests failed. Run 'cargo test' to see details."
    exit 1
fi
echo "  ✓ Tests OK"

# Documentation lint (only when markdown files are staged)
STAGED_MD=$(git diff --cached --name-only --diff-filter=ACM | grep -E '\.md$' || true)
if [[ -n "$STAGED_MD" ]]; then
    echo "  → Linting staged documentation..."
    if ! bash scripts/validate-docs.sh 2>&1 | grep -q "✓ Documentation lint passed"; then
        echo "  ✗ Documentation lint failed. Run 'bash scripts/validate-docs.sh' for details."
        echo "     Use 'bash scripts/validate-docs.sh --fix' to auto-fix formatting issues."
        exit 1
    fi
    echo "  ✓ Documentation lint OK"
fi

echo "✓ All pre-commit checks passed!"
exit 0