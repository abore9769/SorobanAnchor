#!/bin/bash
# Setup script to install pre-commit hooks for AnchorKit
# Run with: bash scripts/setup-hooks.sh

set -e

usage() {
    cat <<'EOF'
Usage: bash scripts/setup-hooks.sh [OPTIONS]

Install the AnchorKit pre-commit hook into .git/hooks/pre-commit.
The hook type is selected automatically based on the current OS
(Windows batch hook on msys/cygwin/win32, Unix shell hook otherwise).

Options:
  -h, --help    Show this help message and exit

Exit codes:
  0    Success (or help displayed)
  1    .git/hooks directory not found (run from the project root)

Examples:
  bash scripts/setup-hooks.sh
  bash scripts/setup-hooks.sh --help
EOF
}

for arg in "$@"; do
    case "$arg" in
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown option '$arg'" >&2
            echo "" >&2
            usage >&2
            exit 2
            ;;
    esac
done

HOOKS_DIR=".git/hooks"
HOOK_FILE="pre-commit"

if [ ! -d "$HOOKS_DIR" ]; then
    echo "Error: .git/hooks directory not found. Are you in the project root?"
    exit 1
fi

echo "📦 Setting up pre-commit hooks..."

# Detect OS
if [[ "$OSTYPE" == "msys" || "$OSTYPE" == "cygwin" || "$OSTYPE" == "win32" ]]; then
    # Windows
    echo "  → Installing Windows pre-commit hook..."
    cp scripts/pre-commit-hook.bat "$HOOKS_DIR/$HOOK_FILE"
    echo "  ✓ Pre-commit hook installed"
else
    # Unix-like (Linux, macOS)
    echo "  → Installing Unix pre-commit hook..."
    cp scripts/pre-commit-hook.sh "$HOOKS_DIR/$HOOK_FILE"
    chmod +x "$HOOKS_DIR/$HOOK_FILE"
    echo "  ✓ Pre-commit hook installed"
fi

echo ""
echo "✓ Setup complete!"
echo ""
echo "Pre-commit hook will now run automatically before each commit."
echo "To run checks manually, use: make check"
echo ""