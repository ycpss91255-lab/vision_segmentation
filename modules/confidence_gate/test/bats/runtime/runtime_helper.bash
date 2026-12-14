PKG=confidence_gate_ros
EXE=confidence_gate
export ROS_LOCALHOST_ONLY=1

rt_env() {
  [[ -n "${CONFIDENCE_GATE_SETUP:-}" ]] || { echo "CONFIDENCE_GATE_SETUP is not set"; return 1; }
  [[ -f "${CONFIDENCE_GATE_SETUP}" ]] || { echo "missing ${CONFIDENCE_GATE_SETUP}"; return 1; }
  # shellcheck disable=SC1091
  source /opt/ros/humble/setup.bash
  # shellcheck disable=SC1090
  source "${CONFIDENCE_GATE_SETUP}"
}

rt_find() {
  find / -xdev \( -path /proc -o -path /sys -o -path /dev \) -prune -o "$@" -print 2>/dev/null
}
