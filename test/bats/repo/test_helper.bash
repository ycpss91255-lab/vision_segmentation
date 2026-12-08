# Shared helpers for the repo specs (pool layout, module declarations).
# They run in the spec image (test/docker/Dockerfile.spec: test-tools +
# PyYAML + jsonschema) with the repo bind-mounted read-only at VS_SRC.

VS_SRC="${VS_SRC:-$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)}"
export VS_SRC

# The one module of the first version.
MOD="${VS_SRC}/modules/confidence_gate"
export MOD

SHARED_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"

# Paths that are not repo content (vendored base subtree, VCS, build output).
vs_prune_find() {
  find "${VS_SRC}" \( -path "${VS_SRC}/.git" -o -path "${VS_SRC}/.base" \
    -o -path "${VS_SRC}/.tdd" -o -path "${VS_SRC}/.cargo-home" \
    -o -name target \) -prune -o "$@"
}

# Print a value read from a TOML file: vs_toml <file> <python expr on `d`>.
vs_toml() {
  python3 -I - "$1" "$2" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    d = tomllib.load(f)
print(eval(sys.argv[2], {"d": d}))
PY
}

# Fail with a message: vs_fail <msg...>
vs_fail() {
  echo "$*"
  false
}
