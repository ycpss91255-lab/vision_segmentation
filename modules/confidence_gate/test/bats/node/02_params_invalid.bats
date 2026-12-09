#!/usr/bin/env bats
# #21 invalid processing parameters: the node does not start; it exits
# non-zero by itself (no timeout) and names the parameter. The schema
# rejects the same values in the param file (test/bats/repo/param_schema.bats);
# these cover values that reach the node anyway (-p, a deployment file).

setup_file() {
  load node_helper
  cg_build_once
}

setup() {
  load node_helper
  node_setup 40
}

teardown() {
  node_teardown
}

# refuses <param> <ros args...>
refuses() {
  local param="$1"
  shift
  run_node_to_exit "$@"
  [ "${status}" -ne 0 ] || { echo "node exited 0"; return 1; }
  exited_by_itself
  grep -qF "${param}" <<<"${output}" || { echo "output does not name ${param}"; return 1; }
}

@test "the node starts with the repo param file (control)" {
  start_node
  sleep 3
  kill -0 "${NODE_PID}" 2>/dev/null || { echo "node exited"; dump_node_log; false; }
}

@test "confidence_threshold 1.5 -> exits non-zero, names it" {
  refuses confidence_threshold -p processing.confidence_threshold:=1.5
}

@test "confidence_threshold -0.1 -> exits non-zero, names it" {
  refuses confidence_threshold -p processing.confidence_threshold:=-0.1
}

@test "confidence_threshold NaN (deployment param file .nan) -> exits non-zero, names it" {
  local f
  f="$(deploy_params $'processing:\n  confidence_threshold: .nan')"
  refuses confidence_threshold --params-file "${f}"
}

@test "selection first (not all/best/top_n) -> exits non-zero, names it" {
  refuses selection -p processing.selection:=first
}

@test "top_n 0 -> exits non-zero, names it" {
  refuses top_n -p processing.selection:=top_n -p processing.top_n:=0
}

@test "top_n 0 is refused even when selection is not top_n" {
  refuses top_n -p processing.top_n:=0
}
