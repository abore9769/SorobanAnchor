#!/usr/bin/env bash
# Validates the current git branch name against the project naming convention.
# See docs/branch-pr-hygiene.md for the full convention.

set -euo pipefail

PATTERN='^(feat|fix|docs|chore|refactor|test|release)/[a-z0-9][a-z0-9-]{0,39}$'
EXEMPT='^(main|master|HEAD)$'

# Validate a single branch name against the convention.
# Returns 0 if valid (or exempt), 1 otherwise.
validate_branch_name() {
    local branch="$1"

    if [[ "$branch" =~ $EXEMPT ]]; then
        return 0
    fi

    if [[ "$branch" =~ $PATTERN ]]; then
        return 0
    fi

    return 1
}

# Self-test mode: exercises the pattern/exemption logic against synthetic
# branch names. Invoked with `--self-test`.
run_self_test() {
    local failures=0

    local valid_names=(
        "main"
        "master"
        "HEAD"
        "feat/add-roadmap-696"
        "fix/jwt-expiry-parsing"
        "docs/triage-workflow-697"
        "chore/update-deps"
        "refactor/cleanup-helpers"
        "test/add-fixture-coverage"
        "release/v1-2-3"
    )

    local invalid_names=(
        "Feature/Bad_Name"
        "feat/Uppercase"
        "feat/under_score"
        "feat/"
        "feat/-leading-hyphen"
        "unknown/some-change"
        "feat/this-description-is-way-too-long-to-be-accepted-by-the-pattern"
        "just-a-branch"
    )

    local name
    for name in "${valid_names[@]}"; do
        if validate_branch_name "$name"; then
            echo "PASS (valid):   ${name}"
        else
            echo "FAIL (valid):   ${name} was rejected"
            failures=$((failures + 1))
        fi
    done

    for name in "${invalid_names[@]}"; do
        if validate_branch_name "$name"; then
            echo "FAIL (invalid): ${name} was accepted"
            failures=$((failures + 1))
        else
            echo "PASS (invalid): ${name}"
        fi
    done

    if [[ "$failures" -gt 0 ]]; then
        echo ""
        echo "Self-test failed: ${failures} case(s) did not match expectations."
        return 1
    fi

    echo ""
    echo "Self-test passed: all synthetic branch names matched expectations."
    return 0
}

if [[ "${1:-}" == "--self-test" ]]; then
    run_self_test
    exit $?
fi

BRANCH=$(git rev-parse --abbrev-ref HEAD)

if validate_branch_name "$BRANCH"; then
    if [[ "$BRANCH" =~ $EXEMPT ]]; then
        exit 0
    fi
    echo "Branch name OK: ${BRANCH}"
    exit 0
else
    echo "ERROR: Branch name '${BRANCH}' does not follow the convention."
    echo ""
    echo "Required format: <type>/<short-description>"
    echo "Allowed types:   feat, fix, docs, chore, refactor, test, release"
    echo "Rules:           lowercase, hyphens only, description ≤ 40 chars"
    echo ""
    echo "Valid examples:"
    echo "  feat/add-roadmap-696"
    echo "  fix/jwt-expiry-parsing"
    echo "  docs/triage-workflow-697"
    echo ""
    echo "See docs/branch-pr-hygiene.md for details."
    exit 1
fi