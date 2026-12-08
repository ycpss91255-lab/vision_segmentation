# Shared helpers for the confidence_gate node specs. They run in the module
# image's test stage (shared Rust ROS 2 image + vision_interfaces v0.1.0 +
# bats) with the repo mounted read-only; everything that writes goes to the
# scratch dir CG_WS inside the container (adapted from the ros_node-rs
# template's test/bats/unit/node_helper.bash).
#
# The module is colcon-built once per container run from a writable copy;
# each node test runs on its own ROS_DOMAIN_ID (localhost only), under a
# timeout, and node_teardown stops the node.

CG_SRC="${CG_SRC:-$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)}"
CG_WS="${CG_WS:-/tmp/cg_ws}"
export CG_SRC CG_WS
export ROS_LOG_DIR="${CG_WS}/ros_log"

# shellcheck disable=SC1091
source /opt/ros/humble/setup.bash
# shellcheck disable=SC1090
source "${VISION_INTERFACES_SETUP:-/opt/vision_interfaces/install/setup.bash}"

PKG=confidence_gate_ros
EXE=confidence_gate
NODE=/t/confidence_gate
IN_TOPIC=/t/confidence_gate/input/segmentation
OUT_TOPIC=/t/confidence_gate/output/gated
NODE_WS="${CG_WS}/node_ws"
NODE_SRC="${CG_WS}/node_src"

# colcon build a writable copy of the module once per container run;
# records exit status and log.
cg_build_once() {
  local ws="${NODE_WS}"
  if [[ ! -f "${ws}/build.status" ]]; then
    local rc=0
    rm -rf "${NODE_SRC}"
    mkdir -p "${NODE_SRC}" "${ws}"
    cp -a "${CG_SRC}/." "${NODE_SRC}/"
    rm -rf "${NODE_SRC}/target"
    (
      cd "${ws}" &&
        COLCON_LOG_PATH="${ws}/log" colcon build \
          --base-paths "${NODE_SRC}" \
          --packages-up-to "${PKG}" \
          --build-base "${ws}/build" \
          --install-base "${ws}/install" \
          --event-handlers console_direct+
    ) >"${ws}/build.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}/build.status"
  fi
}

# Call from setup(): sources the install, sets the per-test node state.
# <domain base>: ROS_DOMAIN_ID = base + test number (one base per file).
node_setup() {
  if [[ -f "${NODE_WS}/install/setup.bash" ]]; then
    # shellcheck disable=SC1091
    source "${NODE_WS}/install/setup.bash"
  fi
  NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
  NODE_PID=""
  export ROS_DOMAIN_ID=$(($1 + BATS_TEST_NUMBER))
  export ROS_LOCALHOST_ONLY=1
}

# Call from teardown().
node_teardown() {
  local pid="${NODE_PID}"
  if [[ -n "${pid}" ]]; then
    kill -INT -- "-${pid}" 2>/dev/null || kill -INT "${pid}" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "${pid}" 2>/dev/null || break
      sleep 0.5
    done
    kill -KILL -- "-${pid}" 2>/dev/null || kill -KILL "${pid}" 2>/dev/null || true
  fi
  wait 2>/dev/null || true
}

# Fail the test (with the build log) unless colcon built the package.
require_build() {
  if [[ "$(cat "${NODE_WS}/build.status" 2>/dev/null)" != "0" ]]; then
    echo "colcon build of ${PKG} failed:"
    tail -n 60 "${NODE_WS}/build.log"
    return 1
  fi
  [[ -f "${NODE_WS}/install/setup.bash" ]] || { echo "no install/setup.bash"; return 1; }
}

# Installed repo param file (share/confidence_gate_ros/config/).
repo_params() {
  local f
  f="$(ros2 pkg prefix --share "${PKG}" 2>/dev/null)/config/confidence_gate.param.yaml"
  [[ -f "${f}" ]] || { echo "not installed: ${f}" >&2; return 1; }
  echo "${f}"
}

# start_node <ros args...>: `ros2 run confidence_gate_ros confidence_gate`
# in namespace /t with the installed repo param file, then the given args,
# in the background under a timeout (own process group).
start_node() {
  require_build || return 1
  local params
  params="$(repo_params)" || return 1
  timeout --signal=INT --kill-after=5 120 \
    ros2 run "${PKG}" "${EXE}" --ros-args -r __ns:=/t --params-file "${params}" "$@" \
    >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

# run_node_to_exit <ros args...>: run the node in the foreground (30 s
# timeout) the same way; sets status/output (bats `run`).
run_node_to_exit() {
  require_build || return 1
  local params
  params="$(repo_params)" || return 1
  run timeout --signal=INT --kill-after=5 30 \
    ros2 run "${PKG}" "${EXE}" --ros-args -r __ns:=/t --params-file "${params}" "$@"
  echo "exit=${status}"
  echo "${output}"
}

# exited_by_itself: last `run` ended on its own, not by the timeout.
exited_by_itself() {
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] ||
    { echo "node did not exit by itself (timeout: exit ${status})"; return 1; }
}

dump_node_log() {
  echo "node log:"
  cat "${NODE_LOG}"
}

# deploy_params <yaml body under ros__parameters>: a deployment param file
# in the test's tmp dir; prints its path.
deploy_params() {
  local f="${BATS_TEST_TMPDIR}/deploy.param.yaml"
  {
    echo '/**:'
    echo '  ros__parameters:'
    sed 's/^/    /' <<<"$1"
  } >"${f}"
  echo "${f}"
}

# gate_exchange <input json> [<timeout s>] [<in topic>] [<out topic>]:
# publish one vision_interfaces/SegmentationResult built from the JSON
# (re-sent every 0.5 s) until a message arrives on the output; prints the
# received message as JSON, or NONE when nothing arrived in time.
#
# Input JSON: {"request_id", "frame_id", "stamp": [sec, nanosec],
#   "prompt_name", "instances": [{"id", "conf", "w", "h", "rows": [[..]],
#   "step" (default w), "pad" (padding byte, default 0), "encoding"
#   (default mono8), "data" (raw bytes, overrides rows)}]}
gate_exchange() {
  python3 - "$1" "${2:-20}" "${3:-${IN_TOPIC}}" "${4:-${OUT_TOPIC}}" <<'PY'
import json, sys, time
import rclpy
from rclpy.qos import QoSProfile, ReliabilityPolicy, DurabilityPolicy, HistoryPolicy
from vision_interfaces.msg import SegmentationResult, Instance

spec = json.loads(sys.argv[1])
timeout, in_topic, out_topic = float(sys.argv[2]), sys.argv[3], sys.argv[4]

msg = SegmentationResult()
msg.header.request_id = spec.get("request_id", "")
msg.header.frame_id = spec.get("frame_id", "")
sec, nsec = spec.get("stamp", [0, 0])
msg.header.stamp.sec, msg.header.stamp.nanosec = sec, nsec
msg.prompt_name = spec.get("prompt_name", "")
for i in spec.get("instances", []):
    inst = Instance()
    inst.instance_id = i["id"]
    inst.confidence = float(i["conf"])
    w, h = i["w"], i["h"]
    step = i.get("step", w)
    if "data" in i:
        data = i["data"]
    else:
        data = []
        for row in i["rows"]:
            data += list(row) + [i.get("pad", 0)] * (step - w)
    inst.mask.width, inst.mask.height, inst.mask.step = w, h, step
    inst.mask.encoding = i.get("encoding", "mono8")
    inst.mask.data = bytes(data)
    inst.rle = i.get("rle", "")
    msg.instances.append(inst)

rclpy.init()
node = rclpy.create_node("gate_probe")
qos = QoSProfile(history=HistoryPolicy.KEEP_LAST, depth=10,
                 reliability=ReliabilityPolicy.RELIABLE,
                 durability=DurabilityPolicy.VOLATILE)
got = []
node.create_subscription(SegmentationResult, out_topic, got.append, qos)
pub = node.create_publisher(SegmentationResult, in_topic, qos)
deadline = time.time() + timeout
while not got and time.time() < deadline:
    if pub.get_subscription_count() > 0:
        pub.publish(msg)
    rclpy.spin_once(node, timeout_sec=0.5)

def out(m):
    return {
        "request_id": m.header.request_id,
        "frame_id": m.header.frame_id,
        "stamp": [m.header.stamp.sec, m.header.stamp.nanosec],
        "prompt_name": m.prompt_name,
        "instances": [{
            "id": x.instance_id,
            "conf": round(float(x.confidence), 4),
            "mask": {"w": x.mask.width, "h": x.mask.height, "step": x.mask.step,
                     "encoding": x.mask.encoding, "data": list(x.mask.data)},
            "rle": x.rle,
            "bbox": [x.bbox.x_offset, x.bbox.y_offset, x.bbox.width,
                     x.bbox.height, x.bbox.do_rectify],
        } for x in m.instances],
    }

print(json.dumps(out(got[0])) if got else "NONE")
node.destroy_node()
rclpy.shutdown()
PY
}

# json_get <json> <python expr on `m`>: evaluate against parsed JSON.
json_get() {
  python3 -c 'import json, sys; m = json.loads(sys.argv[1]); print(eval(sys.argv[2]))' "$1" "$2"
}

# exchange <input json> [timeout]: gate_exchange; fails (with the node
# log) when nothing arrives. Sets GOT.
exchange() {
  kill -0 "${NODE_PID}" 2>/dev/null || { echo "node not running"; dump_node_log; return 1; }
  GOT="$(gate_exchange "$@")" || { echo "probe failed: ${GOT}"; dump_node_log; return 1; }
  echo "received: ${GOT}"
  if [[ "${GOT}" == NONE ]]; then
    echo "nothing on ${OUT_TOPIC}"
    dump_node_log
    return 1
  fi
}

# Topics listed under "<section>:" of `ros2 node info`, minus the ones
# every node has.
node_topics() {
  local section="$1" info="$2"
  awk -v want="  ${section}:" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// { sub(/^ +/, ""); sub(/:.*/, ""); print }
  ' <<<"${info}" | grep -vxE '/parameter_events|/rosout' | sort
}

# wait_for_endpoints: poll `ros2 node info` until the node shows a
# subscriber and a publisher of its own (~30 s). Sets SUBS / PUBS.
wait_for_endpoints() {
  local info=""
  SUBS="" PUBS=""
  for _ in $(seq 1 15); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early"
      dump_node_log
      return 1
    fi
    info="$(ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)" || true
    SUBS="$(node_topics Subscribers "${info}")"
    PUBS="$(node_topics Publishers "${info}")"
    [[ -n "${SUBS}" && -n "${PUBS}" ]] && return 0
    sleep 1
  done
  echo "timed out waiting for ${NODE} endpoints; last info:"
  echo "${info}"
  dump_node_log
  return 1
}

# expect_topics <input> <output>
expect_topics() {
  wait_for_endpoints || return 1
  echo "subscribers: ${SUBS}"
  echo "publishers:  ${PUBS}"
  [ "${SUBS}" = "$1" ] || { echo "expected input topic $1"; return 1; }
  [ "${PUBS}" = "$2" ] || { echo "expected output topic $2"; return 1; }
}
