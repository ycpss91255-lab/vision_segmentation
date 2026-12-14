#!/usr/bin/env bats

OUTER_LIMIT=60

setup() {
  load node_helper
  node_setup 150
  FAKE_BIN="${BATS_TEST_TMPDIR}/fake_bin"
  FAKE_COUNT="${BATS_TEST_TMPDIR}/ros2.count"
  mkdir -p "${FAKE_BIN}"
  cat >"${FAKE_BIN}/ros2" <<'SH'
#!/usr/bin/env bash
trap '' TERM INT HUP
n=$(($(cat "${FAKE_COUNT}" 2>/dev/null || echo 0) + 1))
echo "${n}" >"${FAKE_COUNT}"
if [[ "${FAKE_MODE}" == hang || "${n}" -le 1 ]]; then
  while :; do sleep 1; done
fi
case "$1" in
  node)
    printf '%s\n' "${FAKE_NODE}" '  Subscribers:' "    ${FAKE_NODE}/input/segmentation: vision_interfaces/msg/SegmentationResult" \
      '  Publishers:' "    ${FAKE_NODE}/output/gated: vision_interfaces/msg/SegmentationResult"
    ;;
esac
SH
  chmod +x "${FAKE_BIN}/ros2"
  export FAKE_BIN FAKE_COUNT BATS_TEST_TMPDIR
}

run_bounded() {
  local mode="$1" call="$2"
  local script="${BATS_TEST_TMPDIR}/driver.bash"
  {
    echo "source '${BATS_TEST_DIRNAME}/node_helper.bash'"
    cat <<'SH'
NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
: >"${NODE_LOG}"
sleep 600 3>&- &
NODE_PID=$!
trap 'kill "${NODE_PID}" 2>/dev/null' EXIT
export PATH="${FAKE_BIN}:${PATH}"
SH
    echo "${call}"
  } >"${script}"
  local start=${SECONDS}
  run env FAKE_MODE="${mode}" FAKE_NODE="${NODE}" \
    timeout --kill-after=5 "${OUTER_LIMIT}" bash "${script}" 3>&-
  ELAPSED=$((SECONDS - start))
  echo "mode=${mode} exit=${status} elapsed=${ELAPSED}s ros2_calls=$(cat "${FAKE_COUNT}" 2>/dev/null || echo 0)"
  echo "${output}"
}

assert_not_stuck() {
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || {
    echo "helper 沒有在 ${OUTER_LIMIT} 秒內返回（被外層 timeout 終止）"
    return 1
  }
}

@test "node_helper wait_for_endpoints：ros2 永不結束時在總時限內以失敗返回" {
  run_bounded hang 'wait_for_endpoints'
  assert_not_stuck
  [ "${status}" -ne 0 ]
}

@test "node_helper wait_for_endpoints：ros2 卡住一次後重試成功" {
  run_bounded once 'wait_for_endpoints && echo "SUBS=${SUBS}" && echo "PUBS=${PUBS}"'
  assert_not_stuck
  [ "${status}" -eq 0 ]
  grep -qx "SUBS=${IN_TOPIC}" <<<"${output}"
  grep -qx "PUBS=${OUT_TOPIC}" <<<"${output}"
  [ "$(cat "${FAKE_COUNT}")" -ge 2 ]
}
