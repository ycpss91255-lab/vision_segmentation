#!/usr/bin/env bats
# #21 module.toml of the confidence gate (format: pipeline_scheduler
# doc/contract.md section 2). Provisional ports from the #21 decision:
# input `segmentation`, output `gated`, both
# vision_interfaces/msg/SegmentationResult (v0.1.0).

setup() {
  load test_helper
  MT="${MOD}/module.toml"
}

# Run a python check on the parsed module.toml (`d`); prints its output.
mt() {
  run python3 -I - "${MT}" "$1" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    d = tomllib.load(f)
exec(sys.argv[2], {"d": d})
PY
  echo "exit=${status}"
  echo "${output}"
}

SR="vision_interfaces/msg/SegmentationResult"

@test "module.toml exists and parses as TOML" {
  [ -f "${MT}" ] || vs_fail "missing modules/confidence_gate/module.toml"
  mt 'pass'
  [ "${status}" -eq 0 ]
}

@test "[module].name is confidence_gate" {
  mt 'print(d["module"]["name"])'
  [ "${status}" -eq 0 ]
  [ "${output}" = "confidence_gate" ]
}

@test "exactly one input: port segmentation, type ${SR}" {
  mt 'print([(p["port"], p["type"]) for p in d["inputs"]])'
  [ "${status}" -eq 0 ]
  [ "${output}" = "[('segmentation', '${SR}')]" ]
}

@test "exactly one output: port gated, type ${SR}" {
  mt 'print([(p["port"], p["type"]) for p in d["outputs"]])'
  [ "${status}" -eq 0 ]
  [ "${output}" = "[('gated', '${SR}')]" ]
}

@test "no unknown keys (contract: unknown fields fail to parse)" {
  mt '
bad = []
allowed = {"module": {"name"}, "inputs": {"port", "type"},
           "outputs": {"port", "type"}, "request_params": {"keys"}}
for k, v in d.items():
    if k not in allowed:
        bad.append(k)
        continue
    for t in (v if isinstance(v, list) else [v]):
        bad += ["%s.%s" % (k, x) for x in t if x not in allowed[k]]
print("unknown keys:", bad)
assert not bad
'
  [ "${status}" -eq 0 ]
}

@test "input and output port names differ" {
  mt '
ins = {p["port"] for p in d.get("inputs", [])}
outs = {p["port"] for p in d.get("outputs", [])}
assert not (ins & outs), ins & outs
'
  [ "${status}" -eq 0 ]
}

@test "no [request_params]: the confidence gate reads no Run.params key" {
  mt 'assert "request_params" not in d, d.get("request_params")'
  [ "${status}" -eq 0 ]
}
