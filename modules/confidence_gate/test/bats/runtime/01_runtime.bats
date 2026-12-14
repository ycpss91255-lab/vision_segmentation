#!/usr/bin/env bats

setup() {
  load runtime_helper
  export ROS_LOG_DIR="${BATS_TEST_TMPDIR}/ros_log"
  export ROS_DOMAIN_ID=$((60 + BATS_TEST_NUMBER))
}

teardown() {
  if [[ -n "${LAUNCH_PID:-}" ]]; then
    kill -INT -- "-${LAUNCH_PID}" 2>/dev/null || kill -INT "${LAUNCH_PID}" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "${LAUNCH_PID}" 2>/dev/null || break
      sleep 0.5
    done
    kill -KILL -- "-${LAUNCH_PID}" 2>/dev/null || kill -KILL "${LAUNCH_PID}" 2>/dev/null || true
  fi
  wait 2>/dev/null || true
}

@test "cargo and rustc are not on PATH" {
  rt_env
  run command -v cargo
  echo "cargo: ${output}"
  [ "${status}" -ne 0 ]
  run command -v rustc
  echo "rustc: ${output}"
  [ "${status}" -ne 0 ]
}

@test "no cargo, rustc or rustup executable anywhere in the image" {
  local hits
  hits="$(rt_find -type f \( -name cargo -o -name rustc -o -name rustup \))"
  echo "${hits}"
  [ -z "${hits}" ]
}

@test "no C or C++ compiler, make or colcon on PATH" {
  rt_env
  local c hits=""
  for c in gcc cc g++ c++ make colcon; do
    command -v "${c}" >/dev/null && hits+="${c} "
  done
  echo "${hits}"
  [ -z "${hits}" ]
}

@test "no Rust source or Cargo file under the confidence_gate_ros prefix" {
  rt_env
  local prefix hits
  prefix="$(timeout --kill-after=5 60 ros2 pkg prefix "${PKG}")"
  hits="$(find "${prefix}" \( -name '*.rs' -o -name 'Cargo.*' \) -print)"
  echo "${hits}"
  [ -z "${hits}" ]
}

@test "no confidence_gate crate manifest anywhere in the image" {
  local hits
  hits="$(rt_find -type f -name Cargo.toml | xargs -r grep -lE '^name = "confidence_gate' || true)"
  echo "${hits}"
  [ -z "${hits}" ]
}

@test "CONFIDENCE_GATE_SETUP points at a setup.bash" {
  rt_env
}

@test "ros2 pkg prefix finds confidence_gate_ros, vision_interfaces and pipeline_scheduler_msgs" {
  rt_env
  local p
  for p in "${PKG}" vision_interfaces pipeline_scheduler_msgs; do
    run timeout --kill-after=5 60 ros2 pkg prefix "${p}"
    echo "${p}: ${output}"
    [ "${status}" -eq 0 ]
  done
}

@test "confidence_gate_ros has the executable confidence_gate" {
  rt_env
  run timeout --kill-after=5 60 ros2 pkg executables "${PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx "${PKG} ${EXE}" <<<"${output}"
}

@test "the launch file and the param file are installed in the package share" {
  rt_env
  local share
  share="$(timeout --kill-after=5 60 ros2 pkg prefix --share "${PKG}")"
  echo "share: ${share}"
  [ -f "${share}/launch/confidence_gate.launch.xml" ]
  [ -f "${share}/config/confidence_gate.param.yaml" ]
}

@test "the confidence_gate executable resolves every shared library" {
  rt_env
  local exe
  exe="$(timeout --kill-after=5 60 ros2 pkg prefix "${PKG}")/lib/${PKG}/${EXE}"
  [ -x "${exe}" ] || { echo "not executable: ${exe}"; false; }
  run ldd "${exe}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  ! grep -q 'not found' <<<"${output}"
}

@test "the executables are release builds without debug info" {
  rt_env
  local dir exe secs
  dir="$(timeout --kill-after=5 60 ros2 pkg prefix "${PKG}")/lib/${PKG}"
  for exe in "${dir}"/*; do
    secs="$(rt_elf_sections "${exe}")" || { echo "not ELF: ${exe}"; return 1; }
    if grep -x '\.debug_info' <<<"${secs}"; then
      echo "debug info in ${exe}"
      return 1
    fi
  done
}

@test "ros2 launch confidence_gate.launch.xml starts the node /confidence_gate" {
  rt_env
  local log="${BATS_TEST_TMPDIR}/launch.log" up=""
  setsid timeout --signal=INT --kill-after=5 60 \
    ros2 launch "${PKG}" confidence_gate.launch.xml >"${log}" 2>&1 3>&- &
  LAUNCH_PID=$!
  for _ in $(seq 1 30); do
    kill -0 "${LAUNCH_PID}" 2>/dev/null || break
    if timeout --kill-after=2 10 ros2 node list --no-daemon 2>/dev/null | grep -qx /confidence_gate; then
      up=1
      break
    fi
    sleep 1
  done
  cat "${log}"
  [ -n "${up}" ] || { echo "node /confidence_gate never appeared"; false; }
  sleep 2
  kill -0 "${LAUNCH_PID}" 2>/dev/null || { echo "launch exited"; false; }
}
