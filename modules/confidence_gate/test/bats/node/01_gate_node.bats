#!/usr/bin/env bats
# #21 node confidence_gate, end to end: a vision_interfaces/SegmentationResult
# on ~/input/segmentation comes out filtered on ~/output/gated. The node is
# always driven by the scheduler: these specs put it into CONTINUOUS first
# (exchange -> continuous_on, fake scheduler on the repo param file's
# scheduler.node / scheduler.step).
#
# - header and prompt_name are passed on unchanged; each kept instance keeps
#   instance_id, confidence and mask, and gets a fresh rle (COCO compressed
#   counts, core/README.md) and bbox (RegionOfInterest, do_rectify false).
# - processing.confidence_threshold / selection / top_n take effect.
# - an empty instances array is published as an empty array.
# - An instance whose mask is not valid mono8 (wrong encoding, data length
#   != step * height) is skipped; the other instances are gated and
#   published as usual, a warning is logged, the node keeps running (no
#   FAILED in CONTINUOUS, contract 5.2)
#   (coordinator 12-08: skip the failed items, report them; replaces the
#   round-2 provisional "drop the whole message"). Under the scheduler the
#   skipped ones go into the DONE detail (04_scheduler.bats).
#
# Known answer: mask 3x2, rows [0 255 255] [0 255 0] -> column-major counts
# [2, 3, 1] -> rle "231", bbox (1, 0, 2, 2). All-zero 3x2 -> "6", (0,0,0,0);
# all-255 3x2 -> "06", (0, 0, 3, 2).

setup_file() {
  load node_helper
  cg_build_once
}

setup() {
  load node_helper
  node_setup 10
}

teardown() {
  node_teardown
}

KNOWN='{"id": 1, "conf": 0.6, "w": 3, "h": 2, "rows": [[0, 255, 255], [0, 255, 0]]}'
EMPTY='{"id": 2, "conf": 0.3, "w": 3, "h": 2, "rows": [[0, 0, 0], [0, 0, 0]]}'
FULL='{"id": 3, "conf": 0.9, "w": 3, "h": 2, "rows": [[255, 255, 255], [255, 255, 255]]}'

# msg <request_id> <instances json...>: input JSON with a fixed header.
msg() {
  local id="$1" insts
  shift
  insts="$(IFS=,; echo "$*")"
  echo "{\"request_id\": \"${id}\", \"frame_id\": \"cam_optical\", \"stamp\": [1700000000, 123456789], \"prompt_name\": \"cup\", \"instances\": [${insts}]}"
}

ids() { json_get "${GOT}" '[i["id"] for i in m["instances"]]'; }

@test "colcon builds confidence_gate_ros with executable confidence_gate" {
  require_build
  run ros2 pkg executables "${PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx "${PKG} ${EXE}" <<<"${output}"
}

@test "default params: every instance is published, in input order" {
  start_node
  exchange "$(msg r1 "${KNOWN}" "${EMPTY}" "${FULL}")"
  [ "$(ids)" = "[1, 2, 3]" ]
}

@test "header (request_id, stamp, frame_id) and prompt_name are passed on unchanged" {
  start_node
  exchange "$(msg r2 "${KNOWN}")"
  [ "$(json_get "${GOT}" 'm["request_id"]')" = "r2" ]
  [ "$(json_get "${GOT}" 'm["frame_id"]')" = "cam_optical" ]
  [ "$(json_get "${GOT}" 'm["stamp"]')" = "[1700000000, 123456789]" ]
  [ "$(json_get "${GOT}" 'm["prompt_name"]')" = "cup" ]
}

@test "known 3x2 mask: rle 231, bbox (1, 0, 2, 2), do_rectify false" {
  start_node
  exchange "$(msg r3 "${KNOWN}")"
  [ "$(json_get "${GOT}" 'm["instances"][0]["rle"]')" = "231" ]
  [ "$(json_get "${GOT}" 'm["instances"][0]["bbox"]')" = "[1, 0, 2, 2, False]" ]
}

@test "input rle is overwritten with the computed one" {
  start_node
  exchange "$(msg r4 '{"id": 1, "conf": 0.6, "w": 3, "h": 2, "rows": [[0, 255, 255], [0, 255, 0]], "rle": "stale"}')"
  [ "$(json_get "${GOT}" 'm["instances"][0]["rle"]')" = "231" ]
}

@test "all-zero and all-255 masks: rle and bbox" {
  start_node
  exchange "$(msg r5 "${EMPTY}" "${FULL}")"
  [ "$(json_get "${GOT}" '[i["rle"] for i in m["instances"]]')" = "['6', '06']" ]
  [ "$(json_get "${GOT}" '[i["bbox"] for i in m["instances"]]')" = "[[0, 0, 0, 0, False], [0, 0, 3, 2, False]]" ]
}

@test "kept instance keeps instance_id, confidence and mask" {
  start_node
  exchange "$(msg r6 "${KNOWN}")"
  [ "$(json_get "${GOT}" 'm["instances"][0]["id"]')" = "1" ]
  [ "$(json_get "${GOT}" 'm["instances"][0]["conf"]')" = "0.6" ]
  [ "$(json_get "${GOT}" '[m["instances"][0]["mask"][k] for k in ("w", "h", "encoding", "data")]')" = "[3, 2, 'mono8', [0, 255, 255, 0, 255, 0]]" ]
}

@test "padded input mask (step > width): rle and bbox from the pixels only" {
  start_node
  exchange "$(msg r7 '{"id": 1, "conf": 0.6, "w": 3, "h": 2, "step": 5, "pad": 255, "rows": [[0, 255, 255], [0, 255, 0]]}')"
  [ "$(json_get "${GOT}" 'm["instances"][0]["rle"]')" = "231" ]
  [ "$(json_get "${GOT}" 'm["instances"][0]["bbox"]')" = "[1, 0, 2, 2, False]" ]
}

@test "empty instances array -> empty instances array, header kept" {
  start_node
  exchange "$(msg r8)"
  [ "$(json_get "${GOT}" 'm["instances"]')" = "[]" ]
  [ "$(json_get "${GOT}" 'm["request_id"]')" = "r8" ]
}

# --- parameters take effect --------------------------------------------------------

@test "confidence_threshold 0.5: instances below it are removed, order kept" {
  start_node -p processing.confidence_threshold:=0.5
  exchange "$(msg r9 "${KNOWN}" "${EMPTY}" "${FULL}")"
  [ "$(ids)" = "[1, 3]" ]
}

@test "confidence equal to the threshold is kept" {
  start_node -p processing.confidence_threshold:=0.6
  exchange "$(msg r10 "${KNOWN}" "${EMPTY}")"
  [ "$(ids)" = "[1]" ]
}

@test "selection best: only the most confident instance" {
  start_node -p processing.selection:=best
  exchange "$(msg r11 "${KNOWN}" "${EMPTY}" "${FULL}")"
  [ "$(ids)" = "[3]" ]
}

@test "selection top_n, top_n 2: the two most confident, highest first" {
  start_node -p processing.selection:=top_n -p processing.top_n:=2
  exchange "$(msg r12 "${KNOWN}" "${EMPTY}" "${FULL}")"
  [ "$(ids)" = "[3, 1]" ]
}

@test "threshold and best together: nothing passes -> empty array" {
  start_node -p processing.confidence_threshold:=0.95 -p processing.selection:=best
  exchange "$(msg r13 "${KNOWN}" "${FULL}")"
  [ "$(json_get "${GOT}" 'm["instances"]')" = "[]" ]
}

@test "params from a deployment param file take effect" {
  local f
  f="$(deploy_params $'processing:\n  selection: best')"
  start_node --params-file "${f}"
  exchange "$(msg r14 "${KNOWN}" "${FULL}")"
  [ "$(ids)" = "[3]" ]
}

# --- invalid mask: skip the instance, keep the rest -----------------------------

RGB8='{"id": 9, "conf": 0.9, "w": 1, "h": 1, "encoding": "rgb8", "data": [0, 0, 0], "step": 3}'
SHORT='{"id": 8, "conf": 0.95, "w": 3, "h": 2, "step": 3, "data": [0, 255, 0, 255]}'

# bad_mask_skipped <bad instance json> <bad id>: the message is published
# without the bad instance, the others gated as usual; a warning naming the
# instance is logged; the node still serves the next message.
bad_mask_skipped() {
  start_node
  exchange "$(msg bad "${KNOWN}" "$1" "${FULL}")"
  [ "$(json_get "${GOT}" 'm["request_id"]')" = "bad" ] || return 1
  [ "$(ids)" = "[1, 3]" ] || { echo "expected [1, 3], got $(ids)"; return 1; }
  [ "$(json_get "${GOT}" '[i["rle"] for i in m["instances"]]')" = "['231', '06']" ] || return 1
  kill -0 "${NODE_PID}" 2>/dev/null || { echo "node exited"; dump_node_log; return 1; }
  grep -iE 'warn' "${NODE_LOG}" | grep -q "$2" || { echo "no warning naming instance $2"; dump_node_log; return 1; }
  exchange "$(msg good "${KNOWN}")"
  [ "$(json_get "${GOT}" 'm["request_id"]')" = "good" ]
}

@test "mask encoding rgb8: that instance skipped, the rest published, warning logged" {
  bad_mask_skipped "${RGB8}" 9
}

@test "mask data length != step * height: that instance skipped, the rest published, warning logged" {
  bad_mask_skipped "${SHORT}" 8
}

@test "every mask invalid: empty instances array published, header kept" {
  start_node
  exchange "$(msg allbad "${RGB8}" "${SHORT}")"
  [ "$(json_get "${GOT}" 'm["request_id"]')" = "allbad" ]
  [ "$(json_get "${GOT}" 'm["instances"]')" = "[]" ]
}

@test "selection best: a skipped (invalid) instance never wins" {
  start_node -p processing.selection:=best
  exchange "$(msg bestbad "${KNOWN}" "${SHORT}")"
  [ "$(ids)" = "[1]" ]
}
