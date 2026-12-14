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

rt_elf_sections() {
  python3 -I - "$1" <<'PY'
import struct
import sys

d = open(sys.argv[1], "rb").read()
if d[:4] != b"\x7fELF" or d[4] != 2 or d[5] != 1:
    sys.exit(1)
shoff = struct.unpack_from("<Q", d, 0x28)[0]
shentsize, shnum, shstrndx = struct.unpack_from("<HHH", d, 0x3A)
stroff = struct.unpack_from("<Q", d, shoff + shstrndx * shentsize + 0x18)[0]
for i in range(shnum):
    n = stroff + struct.unpack_from("<I", d, shoff + i * shentsize)[0]
    print(d[n:d.index(b"\0", n)].decode())
PY
}
