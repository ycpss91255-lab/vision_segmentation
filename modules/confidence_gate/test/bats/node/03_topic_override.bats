#!/usr/bin/env bats
# #21 topic names of the node's ports (node-spec "topic 名稱覆蓋", as the
# ros_node-rs template's 05_topic_override): repo param file < deployment
# param file < -p; -r ~/input/segmentation only applies while the parameter
# keeps its default (-p wins over -r). The scheduler's own endpoints
# (step_command, step_status, wiring) are left out of the comparison; no
# Wiring is announced here, so layer 4 does not apply.

setup_file() {
  load node_helper
  cg_build_once
}

setup() {
  load node_helper
  node_setup 70
  DEPLOY="$(deploy_params $'topics:\n  input:\n    segmentation: /deploy/in\n  output:\n    gated: /deploy/out')"
}

teardown() {
  node_teardown
}

@test "repo param file only -> ~/input/segmentation, ~/output/gated under /t" {
  start_node
  expect_topics "${IN_TOPIC}" "${OUT_TOPIC}"
}

@test "deployment param file overrides the repo param file" {
  start_node --params-file "${DEPLOY}"
  expect_topics /deploy/in /deploy/out
}

@test "-p topics.input.segmentation:=/a overrides the param file" {
  start_node -p topics.input.segmentation:=/a
  expect_topics /a "${OUT_TOPIC}"
}

@test "-p topics.output.gated:=/z overrides the deployment param file" {
  start_node --params-file "${DEPLOY}" -p topics.output.gated:=/z
  expect_topics /deploy/in /z
}

@test "-r ~/input/segmentation:=/b applies while the param keeps its default" {
  start_node -r '~/input/segmentation:=/b'
  expect_topics /b "${OUT_TOPIC}"
}

@test "-r ~/output/gated:=/c applies while the param keeps its default" {
  start_node -r '~/output/gated:=/c'
  expect_topics "${IN_TOPIC}" /c
}

@test "-p and -r together: -p wins" {
  start_node -p topics.input.segmentation:=/a -r '~/input/segmentation:=/b'
  expect_topics /a "${OUT_TOPIC}"
}

@test "deployment param file + -r: remap does not match a non-default name" {
  start_node --params-file "${DEPLOY}" -r '~/input/segmentation:=/b'
  expect_topics /deploy/in /deploy/out
}

@test "overridden topics carry data end to end" {
  start_node -p topics.input.segmentation:=/a -p topics.output.gated:=/z
  exchange '{"request_id": "ov", "instances": []}' 20 /a /z
  [ "$(json_get "${GOT}" 'm["request_id"]')" = "ov" ]
}
