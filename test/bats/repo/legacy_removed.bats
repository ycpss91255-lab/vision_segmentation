#!/usr/bin/env bats
# Ported from tests/repo_layout_test.sh (#19): the sam_manager Python code is
# gone and the docs describe the confidence gate. The workflow assertions of
# that script (gate job, triggers, no colcon/rosdep) belong to the CI round
# and are not ported here.
#
# Changed for the #21 pool layout: the module ships a ROS package
# (modules/<name>/ros/package.xml) and the template param lint
# (script/lint/param_schema.py) is Python; both are allowed, nothing else.

setup() {
  load test_helper
}

@test "src/sam_manager and src/sam_manager_msgs do not exist" {
  [ ! -e "${VS_SRC}/src/sam_manager" ] || vs_fail "src/sam_manager exists"
  [ ! -e "${VS_SRC}/src/sam_manager_msgs" ] || vs_fail "src/sam_manager_msgs exists"
}

@test "no setup.py / setup.cfg in the repo" {
  local hits
  hits=$(vs_prune_find -type f \( -name setup.py -o -name setup.cfg \) -print)
  [ -z "${hits}" ] || vs_fail "found:" $'\n'"${hits}"
}

@test "no *.py except the template param lint" {
  local hits
  hits=$(vs_prune_find -type f -name '*.py' -print |
    grep -vx "${VS_SRC}/script/lint/param_schema.py" || true)
  [ -z "${hits}" ] || vs_fail "found:" $'\n'"${hits}"
}

@test "package.xml only as modules/<name>/ros/package.xml" {
  local hits
  hits=$(vs_prune_find -type f -name package.xml -print |
    grep -vxE "${VS_SRC}/modules/[^/]+/ros/package\.xml" || true)
  [ -z "${hits}" ] || vs_fail "found:" $'\n'"${hits}"
}

@test "ADRs 0001-0004 removed or rewritten without sam_manager" {
  local f bad=""
  for f in "${VS_SRC}"/docs/adr/000[1-4]-*.md; do
    [ -e "${f}" ] || continue
    grep -q sam_manager "${f}" && bad+="${f}"$'\n'
  done
  [ -z "${bad}" ] || vs_fail "still mention sam_manager:" $'\n'"${bad}"
}

@test "doc/test/TEST.md is gone or has no Python test inventory" {
  local f="${VS_SRC}/doc/test/TEST.md" hits
  [ -e "${f}" ] || return 0
  hits=$(grep -nE 'sam_manager|pytest|colcon|def test_' "${f}" || true)
  [ -z "${hits}" ] || vs_fail "${hits}"
}

# READMEs: no sam_manager, describe the confidence gate, link the moved core.
readme_ok() {
  local f="${VS_SRC}/$1"
  [ -f "${f}" ] || vs_fail "missing $1"
  ! grep -q sam_manager "${f}" || vs_fail "$1 mentions sam_manager"
  grep -Eiq 'confidence[ _-]?gate' "${f}" || vs_fail "$1 does not mention the confidence gate"
  grep -q 'modules/confidence_gate/core/README\.md' "${f}" ||
    vs_fail "$1 does not link modules/confidence_gate/core/README.md"
}

@test "README.md" { readme_ok README.md; }
@test "doc/README.zh-TW.md" { readme_ok doc/README.zh-TW.md; }
@test "doc/README.zh-CN.md" { readme_ok doc/README.zh-CN.md; }
@test "doc/README.ja.md" { readme_ok doc/README.ja.md; }

@test "CHANGELOG [Unreleased] has a Removed entry for sam_manager" {
  local c="" f removed
  for f in CHANGELOG.md doc/changelog/CHANGELOG.md; do
    [ -f "${VS_SRC}/${f}" ] && { c="${VS_SRC}/${f}"; break; }
  done
  [ -n "${c}" ] || vs_fail "no CHANGELOG"
  removed=$(awk '/^## \[Unreleased\]/{u=1;next} u && /^## /{u=0}
                 u && /^### /{r=($0 ~ /^### Removed/);next} u && r' "${c}")
  grep -q sam_manager <<<"${removed}" || vs_fail "no sam_manager under [Unreleased] ### Removed"
}
