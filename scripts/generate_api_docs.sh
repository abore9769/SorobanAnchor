#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/generate_api_docs.sh [OUTPUT_DIR]

Generate API documentation for the library crate.

Arguments:
  OUTPUT_DIR    Directory used as the cargo target directory.
                Defaults to target/api-docs.

Options:
  -h, --help    Show this help message and exit.

Exit codes:
  0  Success (or help requested).
  1  Failure while generating documentation.
EOF
}

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
esac

OUTPUT_DIR="${1:-target/api-docs}"

cargo doc --lib --no-deps --target-dir "$OUTPUT_DIR"

echo "API docs generated at $OUTPUT_DIR/doc/anchorkit/index.html"