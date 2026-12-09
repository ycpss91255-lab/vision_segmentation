#!/usr/bin/env bats
# #21 parameters of the confidence gate (provisional spec from the #21
# decision), grouped the template way under processing.:
# processing.confidence_threshold 0.0 (0..1), processing.selection all
# (all | best | top_n), processing.top_n 1 (integer >= 1). Per node-spec (no
# exceptions) the param file also holds topics.input.segmentation,
# topics.output.gated and their qos (template defaults: reliable, volatile,
# keep_last, 10). Defaults live in the param file, written the template way
# (/** -> ros__parameters); the schema is Autoware style
# (draft-07, "/**" -> ros__parameters -> $ref #/definitions/confidence_gate)
# and is checked with the template lint script/lint/param_schema.sh
# (copied from ros_node-rs; exit 0 valid, 1 violation naming the field).
#
# Broken fixtures are made per test from the real param file with yq, one
# change each, so every other parameter stays valid.

setup() {
  load test_helper
  PS="${VS_SRC}/script/lint/param_schema.sh"
  PARAM="${MOD}/config/confidence_gate.param.yaml"
  SCHEMA="${MOD}/schema/confidence_gate.schema.json"
  RP='."/**".ros__parameters'
}

# Print a value of the param file (dotted path under ros__parameters) as
# "<python type>:<value>".
param() {
  run python3 -I - "${PARAM}" "$1" <<'PY'
import sys, yaml
with open(sys.argv[1]) as f:
    d = yaml.safe_load(f)
v = d["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print("%s:%s" % (type(v).__name__, v))
PY
  echo "${output}"
}

# lint <yq expression applied to the real param file>: runs the lint on the
# result against the real schema.
lint() {
  local fx="${BATS_TEST_TMPDIR}/fixture.param.yaml"
  yq "$1" "${PARAM}" >"${fx}" || vs_fail "yq failed on: $1"
  run "${PS}" "${fx}" "${SCHEMA}"
  echo "fixture: $1"
  echo "exit=${status}"
  echo "${output}"
}

# rejected <field>: last lint exited 1 and named the field.
rejected() {
  [ "${status}" -eq 1 ] || vs_fail "expected exit 1, got ${status}"
  grep -q -- "$1" <<<"${output}" || vs_fail "output does not name $1"
}

# --- tool ---------------------------------------------------------------------

@test "template lint script/lint/param_schema.sh exists and is executable" {
  [ -x "${PS}" ] || vs_fail "missing or not executable: script/lint/param_schema.sh"
}

# --- param file defaults ---------------------------------------------------

@test "param file: processing.confidence_threshold defaults to 0.0 (a float)" {
  param processing.confidence_threshold
  [ "${output}" = "float:0.0" ]
}

@test "param file: processing.selection defaults to all" {
  param processing.selection
  [ "${output}" = "str:all" ]
}

@test "param file: processing.top_n defaults to 1 (an integer)" {
  param processing.top_n
  [ "${output}" = "int:1" ]
}

@test "param file: topics.input.segmentation defaults to ~/input/segmentation" {
  param topics.input.segmentation
  [ "${output}" = "str:~/input/segmentation" ]
}

@test "param file: topics.output.gated defaults to ~/output/gated" {
  param topics.output.gated
  [ "${output}" = "str:~/output/gated" ]
}

@test "param file: qos.input.segmentation is reliable/volatile/keep_last/10" {
  param qos.input.segmentation
  [ "${output}" = "dict:{'reliability': 'reliable', 'durability': 'volatile', 'history': 'keep_last', 'depth': 10}" ]
}

@test "param file: qos.output.gated is reliable/volatile/keep_last/10" {
  param qos.output.gated
  [ "${output}" = "dict:{'reliability': 'reliable', 'durability': 'volatile', 'history': 'keep_last', 'depth': 10}" ]
}

# --- scheduler.* (pipeline_scheduler v0.1.1 contract.md chapter 5) ------------
# All four must be in the param file (no default in code). Repo defaults
# (coordinator 12-09): the system scheduler /vision/pipeline_scheduler, step
# confidence_gate, wiring layer on, 8 buffered request_ids.

@test "param file: scheduler.node defaults to /vision/pipeline_scheduler" {
  param scheduler.node
  [ "${output}" = "str:/vision/pipeline_scheduler" ]
}

@test "param file: scheduler.step defaults to confidence_gate" {
  param scheduler.step
  [ "${output}" = "str:confidence_gate" ]
}

@test "param file: scheduler.wiring.enabled defaults to true" {
  param scheduler.wiring.enabled
  [ "${output}" = "bool:True" ]
}

@test "param file: scheduler.input_buffer defaults to 8" {
  param scheduler.input_buffer
  [ "${output}" = "int:8" ]
}

# --- schema shape --------------------------------------------------------------

@test "schema is draft-07, Autoware style, ref #/definitions/confidence_gate" {
  run python3 -I - "${SCHEMA}" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["$schema"] == "http://json-schema.org/draft-07/schema#", s.get("$schema")
rp = s["properties"]["/**"]["properties"]["ros__parameters"]
assert rp == {"$ref": "#/definitions/confidence_gate"}, rp
assert s.get("additionalProperties") is False
PY
  echo "${output}"
  [ "${status}" -eq 0 ]
}

# --- the real param file passes ------------------------------------------------

@test "param file passes the schema (single-file mode)" {
  run "${PS}" "${PARAM}" "${SCHEMA}"
  echo "exit=${status}"; echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "module passes the lint in --repo mode (config/ <-> schema/)" {
  run "${PS}" --repo "${MOD}"
  echo "exit=${status}"; echo "${output}"
  [ "${status}" -eq 0 ]
}

# --- valid edges stay valid ------------------------------------------------------

@test "valid: processing.confidence_threshold 1.0" {
  lint "${RP}.processing.confidence_threshold = 1.0"
  [ "${status}" -eq 0 ]
}

@test "valid: processing.confidence_threshold 0.5" {
  lint "${RP}.processing.confidence_threshold = 0.5"
  [ "${status}" -eq 0 ]
}

@test "valid: processing.selection best" {
  lint "${RP}.processing.selection = \"best\""
  [ "${status}" -eq 0 ]
}

@test "valid: processing.selection top_n with top_n 3" {
  lint "${RP}.processing.selection = \"top_n\" | ${RP}.processing.top_n = 3"
  [ "${status}" -eq 0 ]
}

# --- broken fixtures are rejected -------------------------------------------------

@test "reject: processing.confidence_threshold below 0 (-0.1)" {
  lint "${RP}.processing.confidence_threshold = -0.1"
  rejected confidence_threshold
}

@test "reject: processing.confidence_threshold above 1 (1.01)" {
  lint "${RP}.processing.confidence_threshold = 1.01"
  rejected confidence_threshold
}

@test "reject: processing.confidence_threshold as a string" {
  lint "${RP}.processing.confidence_threshold = \"0.5\""
  rejected confidence_threshold
}

@test "reject: processing.selection not in all/best/top_n (first)" {
  lint "${RP}.processing.selection = \"first\""
  rejected selection
}

@test "reject: processing.selection empty string" {
  lint "${RP}.processing.selection = \"\""
  rejected selection
}

@test "reject: processing.top_n 0" {
  lint "${RP}.processing.top_n = 0"
  rejected top_n
}

@test "reject: processing.top_n negative (-1)" {
  lint "${RP}.processing.top_n = -1"
  rejected top_n
}

@test "reject: processing.top_n not an integer (1.5)" {
  lint "${RP}.processing.top_n = 1.5"
  rejected top_n
}

@test "reject: processing.top_n as a string" {
  lint "${RP}.processing.top_n = \"1\""
  rejected top_n
}

@test "reject: missing processing.confidence_threshold" {
  lint "del(${RP}.processing.confidence_threshold)"
  rejected confidence_threshold
}

@test "reject: missing processing.selection" {
  lint "del(${RP}.processing.selection)"
  rejected selection
}

@test "reject: missing processing.top_n" {
  lint "del(${RP}.processing.top_n)"
  rejected top_n
}

@test "reject: unknown parameter under processing" {
  lint "${RP}.processing.no_such_param = 1"
  rejected no_such_param
}

@test "reject: unknown parameter group" {
  lint "${RP}.no_such_group = 1"
  rejected no_such_group
}

# --- topics / qos are covered by the schema ------------------------------------------

@test "valid: qos.output.gated best_effort / transient_local / keep_all" {
  lint "${RP}.qos.output.gated.reliability = \"best_effort\" | ${RP}.qos.output.gated.durability = \"transient_local\" | ${RP}.qos.output.gated.history = \"keep_all\""
  [ "${status}" -eq 0 ]
}

@test "valid: topics.input.segmentation overridden to an absolute name" {
  lint "${RP}.topics.input.segmentation = \"/cam1/segmentation\""
  [ "${status}" -eq 0 ]
}

@test "reject: empty topics.input.segmentation" {
  lint "${RP}.topics.input.segmentation = \"\""
  rejected segmentation
}

@test "reject: missing topics.output.gated" {
  lint "del(${RP}.topics.output.gated)"
  rejected gated
}

@test "reject: unknown input port under topics.input" {
  lint "${RP}.topics.input.frame = \"~/input/frame\""
  rejected frame
}

@test "reject: missing qos.input.segmentation" {
  lint "del(${RP}.qos.input.segmentation)"
  rejected segmentation
}

@test "reject: qos reliability not reliable/best_effort" {
  lint "${RP}.qos.input.segmentation.reliability = \"sometimes\""
  rejected reliability
}

@test "reject: qos durability not volatile/transient_local" {
  lint "${RP}.qos.output.gated.durability = \"forever\""
  rejected durability
}

@test "reject: qos history not keep_last/keep_all" {
  lint "${RP}.qos.output.gated.history = \"keep_some\""
  rejected history
}

@test "reject: qos depth 0" {
  lint "${RP}.qos.input.segmentation.depth = 0"
  rejected depth
}

@test "reject: missing qos depth" {
  lint "del(${RP}.qos.output.gated.depth)"
  rejected depth
}

# --- scheduler.* in the schema -------------------------------------------------------

@test "valid: scheduler.node in a namespace, wiring on, input_buffer 32" {
  lint "${RP}.scheduler.node = \"/vision/pipeline_scheduler\" | ${RP}.scheduler.wiring.enabled = true | ${RP}.scheduler.input_buffer = 32"
  [ "${status}" -eq 0 ]
}

@test "valid: scheduler.step seg_a" {
  lint "${RP}.scheduler.step = \"seg_a\""
  [ "${status}" -eq 0 ]
}

@test "reject: scheduler.node relative" {
  lint "${RP}.scheduler.node = \"pipeline_scheduler\""
  rejected scheduler.node
}

@test "reject: scheduler.node with a trailing slash" {
  lint "${RP}.scheduler.node = \"/vision/pipeline_scheduler/\""
  rejected scheduler.node
}

@test "reject: scheduler.node empty segment (//)" {
  lint "${RP}.scheduler.node = \"/vision//pipeline_scheduler\""
  rejected scheduler.node
}

@test "reject: scheduler.node /" {
  lint "${RP}.scheduler.node = \"/\""
  rejected scheduler.node
}

@test "reject: scheduler.wiring.enabled as a string" {
  lint "${RP}.scheduler.wiring.enabled = \"maybe\""
  rejected scheduler.wiring.enabled
}

@test "reject: scheduler.input_buffer 0" {
  lint "${RP}.scheduler.input_buffer = 0"
  rejected scheduler.input_buffer
}

@test "reject: scheduler.input_buffer not an integer (1.5)" {
  lint "${RP}.scheduler.input_buffer = 1.5"
  rejected scheduler.input_buffer
}

@test "reject: scheduler.step not a string" {
  lint "${RP}.scheduler.step = 3"
  rejected scheduler.step
}

@test "reject: missing scheduler.step" {
  lint "del(${RP}.scheduler.step)"
  rejected step
}

@test "reject: missing scheduler.node" {
  lint "del(${RP}.scheduler.node)"
  rejected node
}

@test "reject: missing scheduler.wiring.enabled" {
  lint "del(${RP}.scheduler.wiring.enabled)"
  rejected enabled
}

@test "reject: missing scheduler.input_buffer" {
  lint "del(${RP}.scheduler.input_buffer)"
  rejected input_buffer
}

@test "reject: unknown key under scheduler" {
  lint "${RP}.scheduler.no_such_key = 1"
  rejected no_such_key
}
