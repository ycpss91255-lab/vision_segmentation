#!/usr/bin/env bash
# Structural test for #19: the sam_manager Python code and the old ROS/colcon
# CI are gone; CI is the Rust `gate` job; docs describe the confidence gate.
# Runs inside Docker via `just test-repo`. Reports every failed assertion,
# exits non-zero if any failed.
set -u

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT" || { echo "cannot cd to $ROOT"; exit 2; }

pass=0
fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/       /'; }
check() { # check "<desc>" <cmd...>  (passes when cmd succeeds)
    local desc="$1"; shift
    if "$@"; then ok "$desc"; else bad "$desc"; fi
}
check_absent() { # check_absent "<desc>" <pattern> <file>  (passes when pattern is absent)
    local desc="$1" pattern="$2" file="$3"
    if grep -q -- "$pattern" "$file"; then bad "$desc"; else ok "$desc"; fi
}

# Directories that are not repo content.
prune=( -path ./.git -o -path ./.tdd -o -path ./target -o -path ./.cargo-home )

# ---------------------------------------------------------------- 1. layout
check "src/sam_manager does not exist"      test ! -e src/sam_manager
check "src/sam_manager_msgs does not exist" test ! -e src/sam_manager_msgs

leftover=$(find . \( "${prune[@]}" \) -prune -o -type f \
    \( -name package.xml -o -name setup.py -o -name setup.cfg -o -name '*.py' \) -print | sort)
if [ -z "$leftover" ]; then
    ok "no package.xml / setup.py / setup.cfg / *.py in repo"
else
    bad "no package.xml / setup.py / setup.cfg / *.py in repo ($(printf '%s\n' "$leftover" | wc -l) found)" \
        "$(printf '%s\n' "$leftover" | head -20)"
fi

# -------------------------------------------------------------- 2. workflow
wf_dir=.github/workflows
gate_wf=""
for f in "$wf_dir"/*.yml "$wf_dir"/*.yaml; do
    [ -f "$f" ] || continue
    # job id `gate`: two-space-indented key directly under top-level `jobs:`
    if awk '/^jobs:/{j=1;next} /^[^ #]/{j=0} j && /^  gate:[[:space:]]*(#.*)?$/{found=1} END{exit !found}' "$f"; then
        gate_wf="$f"; break
    fi
done

if [ -n "$gate_wf" ]; then
    ok "a workflow has job id 'gate' ($gate_wf)"
    # body of the gate job: from `  gate:` to the next two-space key / top-level key
    gate_body=$(awk '/^  gate:/{g=1;next} g && (/^  [A-Za-z0-9_-]+:/ || /^[^ #]/){g=0} g' "$gate_wf")
    # `on:` block (also accepts the quoted "on" form)
    on_body=$(awk '/^("?on"?|true):/{o=1;print;next} o && /^[^ #]/{o=0} o' "$gate_wf")

    check "gate job runs 'just test'" grep -Eq 'just[[:space:]]+test([[:space:]]|$)' <<<"$gate_body"
    check "gate job runs 'just lint'" grep -Eq 'just[[:space:]]+lint([[:space:]]|$)' <<<"$gate_body"
    check "workflow triggers on pull_request" grep -Eq '(^|[^a-z_])pull_request([^a-z_]|$)' <<<"$on_body"
    check "workflow triggers on merge_group"  grep -Eq '(^|[^a-z_])merge_group([^a-z_]|$)'  <<<"$on_body"
else
    bad "a workflow has job id 'gate'"
    for d in "gate job runs 'just test'" "gate job runs 'just lint'" \
             "workflow triggers on pull_request" "workflow triggers on merge_group"; do
        bad "$d (no gate workflow)"
    done
fi

for word in colcon rosdep pytest 'ros:humble-ros-base'; do
    hits=$(grep -rnF -- "$word" "$wf_dir" 2>/dev/null)
    if [ -z "$hits" ]; then ok "workflows do not mention '$word'"
    else bad "workflows do not mention '$word'" "$(head -5 <<<"$hits")"; fi
done

# ------------------------------------------------------------ 3. ADR / TEST
for n in 0001 0002 0003 0004; do
    for f in docs/adr/"$n"-*.md; do
        [ -e "$f" ] || { ok "ADR $n removed"; continue; }
        if grep -q sam_manager "$f"; then bad "ADR $f no longer mentions sam_manager"
        else ok "ADR $f rewritten without sam_manager"; fi
    done
done

if [ ! -e doc/test/TEST.md ]; then
    ok "doc/test/TEST.md removed"
else
    hits=$(grep -nE 'sam_manager|pytest|colcon|def test_' doc/test/TEST.md)
    if [ -z "$hits" ]; then ok "doc/test/TEST.md has no Python test inventory"
    else bad "doc/test/TEST.md has no Python test inventory (sam_manager/pytest/colcon/def test_)" \
             "$(head -5 <<<"$hits")"; fi
fi

# ---------------------------------------------------------------- 4. READMEs
for f in README.md doc/README.zh-TW.md doc/README.zh-CN.md doc/README.ja.md; do
    if [ ! -f "$f" ]; then bad "$f exists"; continue; fi
    check_absent "$f does not mention sam_manager" sam_manager "$f"
    check "$f mentions confidence gate"       grep -Eiq 'confidence[ _-]?gate' "$f"
    check "$f links core/README.md"           grep -q 'core/README\.md' "$f"
done

# --------------------------------------------------------------- 5. CHANGELOG
changelog=""
for c in CHANGELOG.md doc/changelog/CHANGELOG.md; do
    [ -f "$c" ] && { changelog="$c"; break; }
done
if [ -z "$changelog" ]; then
    bad "CHANGELOG exists"
else
    # [Unreleased] section, then its `### Removed...` subsection(s)
    removed=$(awk '/^## \[Unreleased\]/{u=1;next} u && /^## /{u=0}
                   u && /^### /{r=($0 ~ /^### Removed/);next} u && r' "$changelog")
    if grep -q sam_manager <<<"$removed"; then
        ok "$changelog [Unreleased] has a Removed entry for sam_manager"
    else
        bad "$changelog [Unreleased] has a Removed entry for sam_manager"
    fi
fi

echo
echo "repo layout: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
