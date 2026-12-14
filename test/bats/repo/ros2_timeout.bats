#!/usr/bin/env bats

setup() {
  load test_helper
}

unbounded_ros2_calls() {
  cd "$1" || return 1
  find test modules/*/test -type f \( -name '*.bats' -o -name '*.bash' \) ! -path test/bats/repo/ros2_timeout.bats 2>/dev/null | sort |
    xargs -r awk '
      FNR == 1 { cmd = ""; cont = 0 }
      {
        if (!cont) { cmd = ""; start = FNR }
        cmd = cmd " " $0
        if ($0 ~ /\\$/) { cont = 1; next }
        cont = 0
        c = cmd
        sub(/^[[:space:]]+/, "", c)
        if (c ~ /^(#|@test[[:space:]]|echo[[:space:]])/) next
        if (match(c, /(^|[^[:alnum:]_\/.-])ros2[[:space:]]+(node|topic|pkg|daemon|interface|run|launch|param|service|action|bag|lifecycle|component|doctor|multicast|wtf)([[:space:]]|$)/) == 0) next
        before = substr(c, 1, RSTART)
        if (before ~ /(^|[[:space:]])start_node[[:space:]]+$/) next
        if (before ~ /(^|[[:space:]'\''"(])timeout[[:space:]]/ && before ~ /--kill-after/) next
        print FILENAME ":" start ": " c
      }
    '
}

@test "modules/*/test 與 test 下每個前景 ros2 呼叫都在 timeout --kill-after 之下" {
  run unbounded_ros2_calls "${VS_SRC}"
  echo "exit=${status}"
  echo "沒有時限的 ros2 呼叫："
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "掃描器列出沒有時限的 ros2 呼叫，接受有時限與交給 teardown 管理的呼叫" {
  local root="${BATS_TEST_TMPDIR}/scan"
  mkdir -p "${root}/test" "${root}/modules/m/test/bats/node"
  cat >"${root}/test/sample.bash" <<'SH'
a() {
  info="$(ros2 node info --no-daemon "${NODE}")" || true
  b="$(timeout --kill-after=2 10 ros2 node info "${NODE}")"
  run timeout --signal=INT --kill-after=5 60 bash -c \
    'ros2 interface show x/msg/Y'
  start_node ros2 run pkg exe
  ros2 pkg prefix --share pkg
}
SH
  cat >"${root}/modules/m/test/bats/node/01_x.bats" <<'SH'
@test "ros2 launch 啟動節點" {
  run ros2 pkg executables pkg
  run timeout 10 ros2 node list
  timeout --signal=INT --kill-after=5 120 \
    ros2 run pkg exe >log 2>&1 &
}
SH
  run unbounded_ros2_calls "${root}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ "$(wc -l <<<"${output}")" -eq 4 ]
  grep -q '^test/sample.bash:2: ' <<<"${output}"
  grep -q '^test/sample.bash:7: ' <<<"${output}"
  grep -q '^modules/m/test/bats/node/01_x.bats:2: ' <<<"${output}"
  grep -q '^modules/m/test/bats/node/01_x.bats:3: ' <<<"${output}"
}
