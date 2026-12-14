#!/usr/bin/env bats

setup() {
  load test_helper
  PS="${VS_SRC}/script/lint/param_schema.sh"
  PF="${VS_SRC}/test/fixtures/param_schema"
}

check() {
  run "${PS}" "${PF}/$1" "${PF}/${2:-finite_node.schema.json}"
  echo "exit=${status}"
  echo "${output}"
}

@test "finite：標記 finite 的欄位為 .nan 時失敗（exit 1）並指出欄位" {
  check finite_nan.param.yaml
  [ "${status}" -eq 1 ]
  grep -q 'max_range' <<<"${output}"
}

@test "finite：標記 finite 的欄位為 .inf 時失敗（exit 1）並指出欄位" {
  check finite_inf.param.yaml
  [ "${status}" -eq 1 ]
  grep -q 'max_range' <<<"${output}"
}

@test "finite：標記 finite 的欄位為 -.inf 時失敗（exit 1）並指出欄位" {
  check finite_neg_inf.param.yaml
  [ "${status}" -eq 1 ]
  grep -q 'max_range' <<<"${output}"
}

@test "finite：標記 finite 的欄位為有限值時通過（exit 0）" {
  check finite_ok.param.yaml
  [ "${status}" -eq 0 ]
}

@test "finite：未標記的 number 欄位為 .inf 時仍通過（exit 0）" {
  check unmarked_inf.param.yaml
  [ "${status}" -eq 0 ]
}

@test "finite：標記欄位失敗時不回報未標記的欄位" {
  check finite_nan.param.yaml
  [ "${status}" -eq 1 ]
  ! grep -q 'timeout_sec' <<<"${output}"
}

@test "finite：標記 finite 的 integer 欄位為超大整數時通過且不崩潰" {
  check finite_big_int.param.yaml finite_int_node.schema.json
  [ "${status}" -eq 0 ]
  ! grep -q 'Traceback' <<<"${output}"
}

@test "--repo：標記 finite 的欄位為 .inf 時失敗（exit 1），指出檔案與欄位" {
  run "${PS}" --repo "${PF}/repo_nonfinite"
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 1 ]
  grep -q 'finite_node' <<<"${output}"
  grep -q 'max_range' <<<"${output}"
}
