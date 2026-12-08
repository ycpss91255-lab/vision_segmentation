#!/usr/bin/env bats
# #21 the temporary CI of #19 is gone once the root CI (main.yaml + gate)
# takes over: its workflow, its shell tests (ported to test/bats/repo) and
# its dev image, plus the root justfile recipes that drove them.

setup() {
  load test_helper
}

@test ".github/workflows/gate.yaml is removed" {
  [ ! -e "${VS_SRC}/.github/workflows/gate.yaml" ] || vs_fail "still there"
}

@test "tests/ci_gate_test.sh is removed" {
  [ ! -e "${VS_SRC}/tests/ci_gate_test.sh" ] || vs_fail "still there"
}

@test "tests/repo_layout_test.sh is removed" {
  [ ! -e "${VS_SRC}/tests/repo_layout_test.sh" ] || vs_fail "still there"
}

@test "docker/Dockerfile.dev is removed" {
  [ ! -e "${VS_SRC}/docker/Dockerfile.dev" ] || vs_fail "still there"
}

@test "root justfile has no image / test-ci / test-repo recipe" {
  run just --justfile "${VS_SRC}/justfile" --working-directory "${VS_SRC}" --summary
  echo "${output}"
  [ "${status}" -eq 0 ]
  local r bad=""
  for r in image test-ci test-repo; do
    tr ' ' '\n' <<<"${output}" | grep -qx "${r}" && bad+="${r} "
  done
  [ -z "${bad}" ] || vs_fail "still has: ${bad}"
}

@test "root justfile keeps test and lint" {
  run just --justfile "${VS_SRC}/justfile" --working-directory "${VS_SRC}" --summary
  echo "${output}"
  tr ' ' '\n' <<<"${output}" | grep -qx test
  tr ' ' '\n' <<<"${output}" | grep -qx lint
}
