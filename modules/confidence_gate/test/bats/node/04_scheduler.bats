#!/usr/bin/env bats
# #21 scheduler integration (pipeline_scheduler v0.1.1, doc/contract.md
# chapter 5): the node uses the integration package pipeline_scheduler_step.
# A fake scheduler (sched_drive in node_helper.bash, rclpy, node
# /vision/pipeline_scheduler) sends StepCommand / Wiring and reads
# StepStatus; the node gets the four scheduler.* parameters from a
# deployment param file written by sched_params (same values as the repo
# defaults: step confidence_gate, wiring on, input_buffer 8).
#
# - ONCE: input `segmentation` is paired by header.request_id (command first
#   or data first); the node publishes one gated result for that request and
#   reports DONE (STARTED comes from the package). An instance whose mask is
#   not valid mono8 is skipped, the rest published, and DONE's detail names
#   the skipped instance_id and the reason (StepRequest::done_with, v0.1.1).
# - CONTINUOUS: every input is processed after start (invalid instances
#   skipped, no FAILED); nothing after STOP.
# - Under the scheduler the node publishes only for a ONCE or a running
#   CONTINUOUS (no output for an input without a command).
# - Wiring (scheduler.wiring.enabled true) moves the ports; entries of other
#   steps are ignored; with enabled false announcements are ignored.
# - No standalone mode (coordinator 12-09): the node always follows the
#   scheduler; 01-03 drive it with CONTINUOUS.

setup_file() {
  load node_helper
  cg_build_once
}

setup() {
  load node_helper
  node_setup 110
  SCHED_OUT=""
}

teardown() {
  node_teardown
}

KNOWN='{"id": 1, "conf": 0.6, "w": 3, "h": 2, "rows": [[0, 255, 255], [0, 255, 0]]}'
FULL='{"id": 3, "conf": 0.9, "w": 3, "h": 2, "rows": [[255, 255, 255], [255, 255, 255]]}'
BAD='{"id": 9, "conf": 0.9, "w": 1, "h": 1, "encoding": "rgb8", "data": [0, 0, 0], "step": 3}'

# data <request_id> [<instance json>...]: a data action for sched_drive.
data() {
  local rid="$1" insts
  shift
  insts="$(IFS=,; echo "$*")"
  echo "{\"data\": {\"request_id\": \"${rid}\", \"instances\": [${insts}]}}"
}

# cmd <request_id> <mode> [<timeout_ms>] [<step>]
cmd() {
  echo "{\"cmd\": {\"rid\": \"$1\", \"mode\": \"$2\", \"timeout_ms\": ${3:-5000}, \"step\": \"${4:-${SCHED_STEP}}\"}}"
}

ready='{"ready": []}'

# states <rid>: StepStatus states reported for one request, in order.
states() { sched_get "[s['state'] for s in m['status'] if s['rid'] == '$1']"; }
# outs [<topic>]: request_ids published on a topic (default OUT_TOPIC).
outs() { sched_get "[o['rid'] for o in m['out']['${1:-${OUT_TOPIC}}']]"; }

start_sched_node() {
  start_node --params-file "$(sched_params "${1:-}")"
}

# --- ONCE -------------------------------------------------------------------------

@test "ONCE, command first: STARTED, one gated result for the request, DONE" {
  start_sched_node
  sched "[${ready}, $(cmd r1 ONCE), {\"sleep\": 1}, $(data r1 "${KNOWN}" "${FULL}")]"
  [ "$(states r1)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['r1']" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['ids']")" = "[1, 3]" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['rles']")" = "['231', '06']" ]
}

@test "ONCE, data first: paired when the command arrives, one result, DONE" {
  start_sched_node
  sched "[${ready}, $(data r2 "${KNOWN}"), {\"sleep\": 1}, $(cmd r2 ONCE)]"
  [ "$(states r2)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['r2']" ]
}

@test "ONCE pairs by request_id: two requests, data in reverse order" {
  start_sched_node
  sched "[${ready}, $(cmd a ONCE), $(cmd b ONCE), $(data b "${FULL}"), $(data a "${KNOWN}")]"
  [ "$(states a)" = "['STARTED', 'DONE']" ]
  [ "$(states b)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['b', 'a']" ]
  [ "$(sched_get "[o['ids'] for o in m['out']['${OUT_TOPIC}']]")" = "[[3], [1]]" ]
}

@test "ONCE: data of another request does not satisfy it -> FAILED (input did not arrive), no output" {
  start_sched_node
  sched "[${ready}, $(data other "${KNOWN}"), $(cmd r3 ONCE 1500)]" 4
  [ "$(states r3)" = "['STARTED', 'FAILED']" ]
  sched_get "[s['detail'] for s in m['status'] if s['rid'] == 'r3'][-1]" | grep -q "segmentation"
  [ "$(outs)" = "[]" ]
}

@test "ONCE processing params apply (confidence_threshold 0.7 from the param file)" {
  start_sched_node $'processing:\n  confidence_threshold: 0.7'
  sched "[${ready}, $(cmd r4 ONCE), $(data r4 "${KNOWN}" "${FULL}")]"
  [ "$(states r4)" = "['STARTED', 'DONE']" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['ids']")" = "[3]" ]
}

@test "ONCE with an empty instances array: empty result, DONE" {
  start_sched_node
  sched "[${ready}, $(cmd r5 ONCE), $(data r5)]"
  [ "$(states r5)" = "['STARTED', 'DONE']" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['ids']")" = "[]" ]
}

SHORT='{"id": 8, "conf": 0.95, "w": 3, "h": 2, "step": 3, "data": [0, 255, 0, 255]}'

# done_detail <rid>: detail of the request's last status.
done_detail() { sched_get "[s['detail'] for s in m['status'] if s['rid'] == '$1'][-1]"; }

@test "ONCE, one mask not mono8: DONE, the rest published, detail names instance 9 and rgb8" {
  start_sched_node
  sched "[${ready}, $(cmd bad ONCE), $(data bad "${KNOWN}" "${BAD}" "${FULL}")]"
  [ "$(states bad)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['bad']" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['ids']")" = "[1, 3]" ]
  done_detail bad | tee /dev/stderr | grep -q '9'
  done_detail bad | grep -q 'rgb8'
}

@test "ONCE, mask data length wrong: DONE, detail names instance 8" {
  start_sched_node
  sched "[${ready}, $(cmd short ONCE), $(data short "${KNOWN}" "${SHORT}")]"
  [ "$(states short)" = "['STARTED', 'DONE']" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['ids']")" = "[1]" ]
  done_detail short | grep -q '8'
}

@test "ONCE, two masks invalid: detail names both" {
  start_sched_node
  sched "[${ready}, $(cmd two ONCE), $(data two "${BAD}" "${SHORT}" "${KNOWN}")]"
  [ "$(states two)" = "['STARTED', 'DONE']" ]
  [ "$(sched_get "m['out']['${OUT_TOPIC}'][0]['ids']")" = "[1]" ]
  done_detail two | grep -q '9'
  done_detail two | grep -q '8'
}

@test "ONCE, every mask valid: DONE with an empty detail" {
  start_sched_node
  sched "[${ready}, $(cmd clean ONCE), $(data clean "${KNOWN}" "${FULL}")]"
  [ "$(states clean)" = "['STARTED', 'DONE']" ]
  [ -z "$(done_detail clean)" ]
}

@test "ONCE after one with skipped instances still works (node keeps running)" {
  start_sched_node
  sched "[${ready}, $(cmd bad ONCE), $(data bad "${BAD}"), {\"sleep\": 1}, $(cmd ok ONCE), $(data ok "${KNOWN}")]"
  [ "$(states bad)" = "['STARTED', 'DONE']" ]
  [ "$(states ok)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['bad', 'ok']" ]
  [ "$(sched_get "[o['ids'] for o in m['out']['${OUT_TOPIC}']]")" = "[[], [1]]" ]
}

@test "ONCE for another step is ignored (no status, no output)" {
  start_sched_node
  sched "[${ready}, $(cmd x ONCE 5000 other_step), $(data x "${KNOWN}")]"
  [ "$(states x)" = "[]" ]
  [ "$(outs)" = "[]" ]
}

@test "under the scheduler, an input without a command is not published" {
  start_sched_node
  sched "[${ready}, $(data lone "${KNOWN}")]"
  [ "$(outs)" = "[]" ]
}

# --- CONTINUOUS ----------------------------------------------------------------------

@test "CONTINUOUS: every input after start is processed; STOP -> DONE, nothing after" {
  start_sched_node
  sched "[${ready}, $(cmd run CONTINUOUS), {\"sleep\": 1}, $(data c1 "${KNOWN}"), $(data c2 "${FULL}"), $(data c3), {\"sleep\": 1}, $(cmd run STOP), {\"sleep\": 1}, $(data c4 "${KNOWN}"), $(data c5 "${FULL}")]"
  [ "$(states run)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['c1', 'c2', 'c3']" ]
  [ "$(sched_get "[o['rles'] for o in m['out']['${OUT_TOPIC}']]")" = "[['231'], ['06'], []]" ]
}

@test "CONTINUOUS: an invalid instance is skipped, the rest published, no FAILED" {
  start_sched_node
  sched "[${ready}, $(cmd run CONTINUOUS), {\"sleep\": 1}, $(data c1 "${BAD}" "${KNOWN}"), $(data c2 "${FULL}"), {\"sleep\": 1}, $(cmd run STOP)]"
  [ "$(states run)" = "['STARTED', 'DONE']" ]
  [ "$(outs)" = "['c1', 'c2']" ]
  [ "$(sched_get "[o['ids'] for o in m['out']['${OUT_TOPIC}']]")" = "[[1], [3]]" ]
}

# --- wiring ----------------------------------------------------------------------------

@test "wiring: announcement moves both ports; entries of other steps ignored" {
  SCHED_OUT="/w/out"
  start_sched_node
  sched "[${ready}, {\"wiring\": [[\"${SCHED_STEP}\", \"segmentation\", \"/w/in\"], [\"${SCHED_STEP}\", \"gated\", \"/w/out\"], [\"other_step\", \"segmentation\", \"/x/in\"]]}, {\"ready\": [\"/w/in\"]}, $(cmd run CONTINUOUS), {\"sleep\": 1}, {\"data\": {\"request_id\": \"w1\", \"instances\": [${KNOWN}]}, \"topic\": \"/w/in\"}, {\"sleep\": 1}, $(cmd run STOP)]"
  [ "$(outs /w/out)" = "['w1']" ]
  [ "$(outs)" = "[]" ]
  wait_for_endpoints
  echo "subscribers: ${SUBS}"; echo "publishers: ${PUBS}"
  grep -qx /w/in <<<"${SUBS}"
  grep -qx /w/out <<<"${PUBS}"
  ! grep -qx "${IN_TOPIC}" <<<"${SUBS}"
  ! grep -qx /x/in <<<"${SUBS}"
}

@test "wiring disabled (scheduler.wiring.enabled false): announcement ignored" {
  SCHED_WIRING=false
  start_sched_node
  sched "[${ready}, {\"wiring\": [[\"${SCHED_STEP}\", \"segmentation\", \"/w/in\"], [\"${SCHED_STEP}\", \"gated\", \"/w/out\"]]}, {\"sleep\": 2}]" 1
  wait_for_endpoints
  echo "subscribers: ${SUBS}"; echo "publishers: ${PUBS}"
  grep -qx "${IN_TOPIC}" <<<"${SUBS}"
  grep -qx "${OUT_TOPIC}" <<<"${PUBS}"
  ! grep -qx /w/in <<<"${SUBS}"
}

# --- scheduler parameters -------------------------------------------------

@test "scheduler.input_buffer 0 -> exits non-zero, names it" {
  run_node_to_exit --params-file "$(sched_params)" -p scheduler.input_buffer:=0
  [ "${status}" -ne 0 ]
  exited_by_itself
  grep -qF scheduler.input_buffer <<<"${output}"
}

@test "scheduler.node not absolute -> exits non-zero, names it" {
  run_node_to_exit --params-file "$(sched_params)" -p scheduler.node:=pipeline_scheduler
  [ "${status}" -ne 0 ]
  exited_by_itself
  grep -qF scheduler.node <<<"${output}"
}
