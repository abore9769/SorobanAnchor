#!/bin/bash
# Repository sanity check script for SorobanAnchor.
# Verifies the core Rust contract and library layout are intact.

set -e

echo "SorobanAnchor CI preflight check"
echo ""

ENV_FAILURES=0
SRC_FAILURES=0

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

check_pass() { echo -e "${GREEN}✓${NC} $1"; }
check_env_fail() { echo -e "${RED}✗ [ENV]${NC} $1"; ENV_FAILURES=$((ENV_FAILURES + 1)); }
check_src_fail() { echo -e "${RED}✗ [SOURCE]${NC} $1"; SRC_FAILURES=$((SRC_FAILURES + 1)); }
check_warn() { echo -e "${YELLOW}⚠${NC} $1"; }

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "1. ENVIRONMENT SETUP CHECKS"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

for tool in bash rustc cargo; do
    if command -v "$tool" >/dev/null 2>&1; then
        check_pass "$tool available"
    else
        check_env_fail "$tool not found in PATH"
    fi
done

if [ -f Cargo.toml ]; then
    check_pass "Cargo.toml present for build configuration"
else
    check_env_fail "Cargo.toml missing (build configuration unavailable)"
fi

if [ -f rust-toolchain.toml ] || [ -f rust-toolchain ]; then
    check_pass "Rust toolchain pinned"
else
    check_warn "No rust-toolchain file found; using default toolchain"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "2. SOURCE VALIDATION: FILE STRUCTURE CHECKS"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

for f in Cargo.toml src/lib.rs src/contract.rs src/errors.rs README.md Makefile; do
    if [ -f "$f" ]; then
        check_pass "$f exists"
    else
        check_src_fail "$f missing"
    fi
done

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "3. SOURCE VALIDATION: FEATURE FLAG CONSISTENCY"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

if grep -q '#\[cfg\(feature = "std"\)\]' src/main.rs; then
    check_pass "main.rs gated behind std feature"
else
    check_src_fail "main.rs NOT gated behind std feature"
fi

if grep -q '#\[cfg\(feature = "std"\)\]' src/config.rs; then
    check_pass "config.rs gated behind std feature"
else
    check_src_fail "config.rs NOT gated behind std feature"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "4. SOURCE VALIDATION: MODULE EXPORTS"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

for m in contract errors sep10_jwt rate_limiter retry replay_detection transaction_state_tracker domain_validator deterministic_hash anchor_health service_management admin_audit_log; do
    if grep -q "mod $m;" src/lib.rs || grep -q "pub mod $m;" src/lib.rs; then
        check_pass "Module $m declared in lib.rs"
    else
        check_src_fail "Module $m NOT declared in lib.rs"
    fi
done

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "5. SOURCE VALIDATION: NO_UNWRAP IN PRODUCTION CODE"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

NON_TEST_UNWRAPS=$(grep -rn "\.unwrap()" src/ --include="*.rs" | grep -v "fn test_" | grep -v "#\[cfg(test)\]" | wc -l || echo "0")
if [ "$NON_TEST_UNWRAPS" -eq 0 ]; then
    check_pass "No unwrap() in production source code"
else
    check_warn "Found $NON_TEST_UNWRAPS unwrap() calls in production source code"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "6. SOURCE VALIDATION: REPRODUCIBLE BUILD VERIFICATION"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if bash "$SCRIPT_DIR/verify_reproducible_build.sh"; then
    check_pass "Reproducible WASM build verified"
else
    check_src_fail "Reproducible WASM build check failed"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "7. SUMMARY"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

if [ $ENV_FAILURES -eq 0 ] && [ $SRC_FAILURES -eq 0 ]; then
    echo -e "${GREEN}✓ ALL CHECKS PASSED${NC}"
    exit 0
else
    if [ $ENV_FAILURES -gt 0 ]; then
        echo -e "${RED}✗ ENVIRONMENT/SETUP FAILURES: $ENV_FAILURES${NC}"
    fi
    if [ $SRC_FAILURES -gt 0 ]; then
        echo -e "${RED}✗ SOURCE VALIDATION FAILURES: $SRC_FAILURES${NC}"
    fi
    exit 1
fi
