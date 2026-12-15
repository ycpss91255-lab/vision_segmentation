#!/usr/bin/env bats

READY_NAME=t.confidence_gate

setup_file() {
  load node_helper
  cg_build_once
}

setup() {
  load node_helper
  node_setup 140
  NODE_BIN="${NODE_WS}/install/${PKG}/lib/${PKG}/${EXE}"
  export ROS_NODE_READY_DIR="${BATS_TEST_TMPDIR}/ready"
  mkdir -p "${ROS_NODE_READY_DIR}"
  READY_FILE="${ROS_NODE_READY_DIR}/${READY_NAME}"
}

teardown() {
  node_teardown
}

start_bin() {
  require_build || return 1
  local params
  params="$(repo_params)" || return 1
  timeout --signal=INT --kill-after=5 120 \
    "$@" "${NODE_BIN}" --ros-args -r __ns:=/t --params-file "${params}" \
    >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

start_launch() {
  require_build || return 1
  local wrapper="${BATS_TEST_TMPDIR}/wrap.launch.xml"
  cat >"${wrapper}" <<XML
<launch>
  <group>
    <push-ros-namespace namespace="t"/>
    <include file="\$(find-pkg-share ${PKG})/launch/confidence_gate.launch.xml"/>
  </group>
</launch>
XML
  timeout --signal=INT --kill-after=5 120 \
    ros2 launch "${wrapper}" >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

node_proc_pid() {
  pgrep -f -- "^${NODE_BIN}( |\$)" | head -n 1
}

alive() {
  local st
  st="$(ps -o stat= -p "$1" 2>/dev/null)"
  [[ -n "${st}" && "${st}" != Z* ]]
}

group_alive() {
  ps -e -o pgid=,stat= | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { found = 1 } END { exit !found }'
}

wait_ready_file() {
  for _ in $(seq 1 60); do
    if ! alive "${NODE_PID}"; then
      echo "節點提早結束"
      dump_node_log
      return 1
    fi
    [[ -s "${READY_FILE}" ]] && return 0
    sleep 0.5
  done
  echo "30 秒內沒有 ready 檔 ${READY_FILE}"
  dump_node_log
  return 1
}

wait_group_gone() {
  local pgid="$1" limit="$2" t0
  t0="$(date +%s.%N)"
  for _ in $(seq 1 $((limit * 10))); do
    group_alive "${pgid}" || {
      echo "群組 ${pgid} 在 $(awk -v a="${t0}" -v b="$(date +%s.%N)" 'BEGIN { printf "%.1f", b - a }') 秒後結束"
      return 0
    }
    sleep 0.1
  done
  echo "SIG${3:-INT} 後 ${limit} 秒群組 ${pgid} 仍在執行："
  ps -e -o pid=,pgid=,stat=,args= | awk -v g="${pgid}" '$2 == g'
  return 1
}

@test "連續兩個 SIGINT：節點以 0 結束並刪除 ready 檔" {
  start_bin
  wait_ready_file
  local pid rc=0
  pid="$(node_proc_pid)"
  [ -n "${pid}" ]
  [ "$(ps -o comm= -p "${pid}")" = "${EXE}" ] || { echo "pid ${pid} 是 $(ps -o args= -p "${pid}")"; false; }
  kill -INT "${pid}"
  sleep 0.05
  alive "${pid}" || { echo "第一個 SIGINT 後 0.05 秒節點已結束"; dump_node_log; false; }
  kill -INT "${pid}"
  wait_group_gone "${NODE_PID}" 10 || { dump_node_log; false; }
  wait "${NODE_PID}" || rc=$?
  NODE_PID=""
  echo "節點結束碼：${rc}"
  dump_node_log
  [ "${rc}" -eq 0 ]
  [ ! -e "${READY_FILE}" ] || { echo "ready 檔殘留：$(cat "${READY_FILE}")"; false; }
}

@test "ros2 launch 按 Ctrl-C（SIGINT 同時送給 ros2 launch 與節點）：launch log 記錄節點正常結束，群組 5 秒內結束" {
  export ROS_LOG_DIR="${BATS_TEST_TMPDIR}/roslog"
  start_launch
  wait_ready_file
  local pgid="${NODE_PID}" gone=0 launch_log launch_pid node_pid
  launch_pid="$(pgrep -P "${pgid}" | head -n 1)"
  node_pid="$(node_proc_pid)"
  [ -n "${launch_pid}" ] && [ -n "${node_pid}" ]
  [ "$(ps -o args= -p "${launch_pid}" | grep -c 'ros2 launch')" -eq 1 ] || { echo "pid ${launch_pid} 是 $(ps -o args= -p "${launch_pid}")"; false; }
  [ "$(ps -o comm= -p "${node_pid}")" = "${EXE}" ] || { echo "pid ${node_pid} 是 $(ps -o args= -p "${node_pid}")"; false; }
  kill -INT "${launch_pid}" "${node_pid}"
  wait_group_gone "${pgid}" 5 || gone=$?
  [ "${gone}" -eq 0 ] || kill -KILL -- "-${pgid}" 2>/dev/null || true
  wait "${pgid}" 2>/dev/null || true
  NODE_PID=""
  dump_node_log
  launch_log="$(find "${ROS_LOG_DIR}" -name launch.log | head -n 1)"
  [ -n "${launch_log}" ] || { echo "${ROS_LOG_DIR} 下沒有 launch.log"; false; }
  echo "launch.log："
  cat "${launch_log}"
  [ "${gone}" -eq 0 ]
  ! grep -E "\[${EXE}-[0-9]+\]: process has died" "${launch_log}" || false
  grep -E "\[${EXE}-[0-9]+\]: process has finished cleanly" "${launch_log}"
}

@test "ros2 run 對群組送 SIGINT：群組 5 秒內結束，連續 10 次" {
  local i pgid gone
  for i in $(seq 1 10); do
    rm -f "${READY_FILE}"
    start_node
    wait_ready_file
    pgid="${NODE_PID}"
    gone=0
    kill -INT -- "-${pgid}"
    echo "第 ${i} 次："
    wait_group_gone "${pgid}" 5 || gone=$?
    [ "${gone}" -eq 0 ] || kill -KILL -- "-${pgid}" 2>/dev/null || true
    wait "${pgid}" 2>/dev/null || true
    NODE_PID=""
    [ "${gone}" -eq 0 ] || { dump_node_log; false; }
  done
}

check_pre_spin_shutdown() {
  require_build
  local sig="$1" hook="${BATS_TEST_TMPDIR}/pre_spin_signal.so" gate="${BATS_TEST_TMPDIR}/spin"
  local rc=0
  cc -shared -fPIC -o "${hook}" "${CG_SRC}/../../test/fixtures/pre_spin_signal.c" -ldl
  start_bin env LD_PRELOAD="${hook}" TEST_READY_FILE="${READY_FILE}" TEST_SIGNAL="${sig}" TEST_ALLOW_SPIN="${gate}"
  wait_ready_file
  for _ in $(seq 1 50); do
    grep -q "spin 前已送出 SIG${sig}" "${NODE_LOG}" && break
    sleep 0.1
  done
  grep -q "spin 前已送出 SIG${sig}" "${NODE_LOG}" || { dump_node_log; false; }
  sleep 1
  touch "${gate}"
  wait_group_gone "${NODE_PID}" 10 "${sig}" || { dump_node_log; false; }
  wait "${NODE_PID}" || rc=$?
  NODE_PID=""
  echo "節點結束碼：${rc}"
  [ "${rc}" -eq 0 ]
  [ ! -e "${READY_FILE}" ]
}

@test "spin 前收到 SIGINT：節點以 0 結束並刪除 ready 檔" {
  check_pre_spin_shutdown INT
}

@test "spin 前收到 SIGTERM：節點以 0 結束並刪除 ready 檔" {
  check_pre_spin_shutdown TERM
}
