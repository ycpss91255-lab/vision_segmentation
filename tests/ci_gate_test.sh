#!/usr/bin/env bash
# Checks the CI workflow that provides the required `gate` check (#21).
# Runs inside the dev image (bash + coreutils + awk only; no YAML tools):
#   just test-ci            # = docker_run bash tests/ci_gate_test.sh /ws
#   bash tests/ci_gate_test.sh <repo-root>
#
# Assertions on .github/workflows/gate.yaml:
#   1. exists; has a job with id `gate` whose name is `gate`
#   2. `on:` has pull_request, merge_group and push, push.branches includes main
#   3. the gate job's steps run `just test`, `just lint` and `just test-ci`
#   4. the gate job does not use a ros:humble container (Docker is up to just)
#   5. every workflow in .github/workflows listens to merge_group (merge queue)
#
# The YAML reader is deliberately small: block-style mappings with space
# indentation, as written in this repo. Output is TAP-like; exit 1 on failure.

set -uo pipefail

if [[ $# -ne 1 || ! -d "$1" ]]; then
    echo "usage: $0 <repo-root>" >&2
    exit 2
fi

WF="$1/.github/workflows/gate.yaml"
n=0
failed=0

ok() { n=$((n + 1)); echo "ok $n - $1"; }
not_ok() { n=$((n + 1)); failed=$((failed + 1)); echo "not ok $n - $1${2:+ ($2)}"; }
check() { # check <description> <command...>
    local desc=$1
    shift
    if "$@"; then ok "$desc"; else not_ok "$desc"; fi
}

# child_block KEY < yaml
# Finds KEY among the shallowest keys of the input and prints its value:
# first line = inline value after `KEY:` (may be empty), then the nested lines.
# Exit status 1 if KEY is not found. Comment-only and blank lines are skipped.
child_block() {
    awk -v key="$1" '
        function indent(s) { match(s, /^ */); return RLENGTH }
        /^[[:space:]]*(#.*)?$/ { next }
        {
            i = indent($0)
            if (base == "") base = i
            if (inb) { if (i > kind) { print; next } else exit }
            if (i == base) {
                line = substr($0, i + 1)
                if (match(line, "^[\"\047]?" key "[\"\047]?:([[:space:]]|$)")) {
                    inb = 1; found = 1; kind = i
                    rest = substr(line, RLENGTH + 1)
                    sub(/[[:space:]]#.*$/, "", rest)
                    print rest
                }
            }
        }
        END { exit !found }'
}

# body: drop the inline-value line printed by child_block
body() { tail -n +2; }

# strip trailing/whole-line comments (a # preceded by whitespace or at start)
nocomment() { sed -E 's/(^|[[:space:]])#.*$//'; }

# tokens of a flow or block sequence: [a, "b"] / - a / - "b"  -> one per line
tokens() { tr -s '[],"\047 \t' '\n' | sed -E 's/^-+//' | sed '/^$/d'; }

trim_quotes() { sed -E 's/^[[:space:]]*["\047]?//; s/["\047]?[[:space:]]*$//'; }

if [[ ! -f "$WF" ]]; then
    not_ok ".github/workflows/gate.yaml exists" "file not found"
    for d in "job id gate with name gate" \
        "on: pull_request" "on: merge_group" "on: push" "on.push.branches includes main" \
        "gate steps run just test" "gate steps run just lint" "gate steps run just test-ci" \
        "gate job does not use a ros:humble container" \
        "every workflow listens to merge_group"; do
        not_ok "$d" "skipped: gate.yaml missing"
    done
    echo "# $failed of $n failed"
    exit 1
fi
ok ".github/workflows/gate.yaml exists"

wf=$(nocomment <"$WF")
jobs=$(child_block jobs <<<"$wf" | body)
gate=$(child_block gate <<<"$jobs" | body)
gate_name=$(child_block name <<<"$gate" | head -n 1 | trim_quotes)
check "job id gate with name gate" test -n "$gate" -a "$gate_name" = gate

on=$(child_block on <<<"$wf")
on_inline=$(head -n 1 <<<"$on")
on_body=$(body <<<"$on")
has_event() {
    child_block "$1" <<<"$on_body" >/dev/null || tokens <<<"$on_inline" | grep -qx "$1"
}
check "on: pull_request" has_event pull_request
check "on: merge_group" has_event merge_group
check "on: push" has_event push
push_branches=$(child_block push <<<"$on_body" | body | child_block branches)
check "on.push.branches includes main" grep -qx main < <(tokens <<<"$push_branches")

steps=$(child_block steps <<<"$gate" | body)
# Commands only: the value of each `run:` (inline, or a | / > block below it),
# so a step *name* mentioning `just lint` does not count.
run_cmds=$(awk '
    function indent(s) { match(s, /^ */); return RLENGTH }
    inrun { if (indent($0) > rind || $0 ~ /^[[:space:]]*$/) { print; next } inrun = 0 }
    match($0, /^[[:space:]]*(-[[:space:]]+)?run:/) {
        rind = indent($0); print substr($0, RLENGTH + 1); inrun = 1
    }' <<<"$steps")
runs_just() { grep -Eq "(^|[[:space:];&|(])just $1([[:space:]\"\047;&|)]|$)" <<<"$run_cmds"; }
check "gate steps run just test" runs_just test
check "gate steps run just lint" runs_just lint
check "gate steps run just test-ci" runs_just test-ci

no_ros_container() { test -n "$gate" && ! grep -q 'ros:humble' <<<"$gate"; }
check "gate job does not use a ros:humble container" no_ros_container

# A required check from any workflow blocks the merge queue unless that
# workflow also runs on merge_group, so every workflow must listen to it.
missing_mg=()
for f in "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml; do
    [[ -f "$f" ]] || continue
    f_on=$(nocomment <"$f" | child_block on)
    if ! child_block merge_group < <(body <<<"$f_on") >/dev/null \
        && ! tokens < <(head -n 1 <<<"$f_on") | grep -qx merge_group; then
        missing_mg+=("${f##*/}")
    fi
done
if [[ ${#missing_mg[@]} -eq 0 ]]; then
    ok "every workflow listens to merge_group"
else
    not_ok "every workflow listens to merge_group" "missing in: ${missing_mg[*]}"
fi

echo "# $failed of $n failed"
[[ $failed -eq 0 ]]
