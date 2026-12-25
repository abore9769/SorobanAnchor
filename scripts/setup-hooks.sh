#!/bin/bash
# Setup script to install pre-commit hooks for AnchorKit
# Run with: bash scripts/setup-hooks.sh
#
# Verify an existing installation with: bash scripts/setup-hooks.sh --verify
# (exits 0 when the installed hook matches the repository script, 1 otherwise)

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

# Detect OS and pick the repository hook script to install
if [[ "$OSTYPE" == "msys" || "$OSTYPE" == "cygwin" || "$OSTYPE" == "win32" ]]; then
    PLATFORM="Windows"
    SOURCE_HOOK="scripts/pre-commit-hook.bat"
else
    PLATFORM="Unix"
    SOURCE_HOOK="scripts/pre-commit-hook.sh"
fi

verify_hooks() {
    local installed="$HOOKS_DIR/$HOOK_FILE"

    echo "🔍 Verifying pre-commit hook..."

    if [ ! -f "$installed" ]; then
        echo "  ✗ $installed is not installed"
        echo "    Run: bash scripts/setup-hooks.sh"
        return 1
    fi

    if [ ! -f "$SOURCE_HOOK" ]; then
        echo "  ✗ Repository hook script $SOURCE_HOOK not found"
        return 1
    fi

    if [ "$PLATFORM" == "Unix" ] && [ ! -x "$installed" ]; then
        echo "  ✗ $installed is not executable"
        echo "    Run: chmod +x $installed"
        return 1
    fi

    if ! cmp -s "$installed" "$SOURCE_HOOK"; then
        echo "  ✗ $installed differs from $SOURCE_HOOK (outdated or modified)"
        echo "    Run: bash scripts/setup-hooks.sh"
        return 1
    fi

    echo "  ✓ $installed matches $SOURCE_HOOK"
    return 0
}

if [ "$1" == "--verify" ]; then
    if verify_hooks; then
        echo ""
        echo "✓ Hooks are installed and up to date."
        exit 0
    else
        echo ""
        echo "✗ Hook verification failed."
        exit 1
    fi
fi

echo "📦 Setting up pre-commit hooks..."

echo "  → Installing $PLATFORM pre-commit hook..."
cp "$SOURCE_HOOK" "$HOOKS_DIR/$HOOK_FILE"
if [ "$PLATFORM" == "Unix" ]; then
    chmod +x "$HOOKS_DIR/$HOOK_FILE"
fi
echo "  ✓ Pre-commit hook installed"

echo ""
echo "✓ Setup complete!"
echo ""
echo "Pre-commit hook will now run automatically before each commit."
echo "To run checks manually, use: make check"
echo "To verify the installed hook, use: bash scripts/setup-hooks.sh --verify"
echo ""
