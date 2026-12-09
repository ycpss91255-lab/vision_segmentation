#!/usr/bin/env bats

setup() {
  load test_helper
  LINT="${VS_SRC}/script/lint/param_no_default.sh"
  FIX="${VS_SRC}/test/fixtures/param_lint"
}

lint() {
  run sh "${LINT}" "$@"
  echo "exit=${status}"
  echo "${output}"
}

@test "script/lint/param_no_default.sh exists and is executable" {
  [ -x "${LINT}" ] || vs_fail "missing or not executable: script/lint/param_no_default.sh"
}

@test "clean fixtures pass (exit 0, no report)" {
  lint "${FIX}/clean"
  [ "${status}" -eq 0 ]
  ! grep -qE '\.rs:[0-9]+:' <<<"${output}"
}

@test "each violation fixture alone: exit 1, exactly its line" {
  local spec name line d n=0
  for spec in single_line.rs:4 multi_line_chain.rs:7 default_from_iter.rs:6 \
    default_string_array.rs:7 after_slashes_in_string.rs:6 after_block_comment.rs:5 \
    after_escaped_char_literal.rs:6; do
    name="${spec%%:*}" line="${spec##*:}"
    d="${BATS_TEST_TMPDIR}/${name%.rs}"
    mkdir -p "${d}"
    cp "${FIX}/violation/${name}" "${d}/"
    lint "${d}"
    [ "${status}" -eq 1 ] || vs_fail "${name}: exit ${status}"
    [ "$(grep -cE '\.rs:[0-9]+:' <<<"${output}")" -eq 1 ] || vs_fail "${name}: not exactly one report"
    grep -qE "/${name}:${line}: " <<<"${output}" || vs_fail "${name}: line ${line} not reported"
    n=$((n + 1))
  done
  [ "${n}" -eq "$(find "${FIX}/violation" -name '*.rs' | wc -l)" ] || vs_fail "a violation fixture has no expected line"
}

@test "nonexistent path exits 2" {
  [ -f "${LINT}" ] || vs_fail "missing script/lint/param_no_default.sh"
  lint "${FIX}/does-not-exist"
  [ "${status}" -eq 2 ]
}

@test "every module's Rust code is clean (core and ros)" {
  local m dirs=()
  for m in $(vs_modules); do
    dirs+=("${VS_SRC}/modules/${m}/core" "${VS_SRC}/modules/${m}/ros")
  done
  [ "${#dirs[@]}" -gt 0 ]
  lint "${dirs[@]}"
  [ "${status}" -eq 0 ]
}

@test "root 'just lint' runs param_no_default.sh (just --dry-run)" {
  run just --justfile "${VS_SRC}/justfile" --working-directory "${VS_SRC}" --dry-run lint
  echo "${output}"
  grep -qF 'script/lint/param_no_default.sh' <<<"${output}"
}

@test "param_no_default.sh runs script/lint/param_no_default.awk with awk -f, no inline awk program" {
  local awk_file="${VS_SRC}/script/lint/param_no_default.awk"
  [ -f "${awk_file}" ] || vs_fail "missing script/lint/param_no_default.awk"
  grep -qE 'awk +-f +.*param_no_default\.awk' "${LINT}" || vs_fail "param_no_default.sh does not run awk -f param_no_default.awk"
  if grep -nE "awk +(\"\\\$|'|\\\$)" "${LINT}"; then
    vs_fail "param_no_default.sh passes an inline awk program"
  fi
}
