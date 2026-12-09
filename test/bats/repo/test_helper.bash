VS_SRC="${VS_SRC:-$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)}"
export VS_SRC

MOD="${VS_SRC}/modules/confidence_gate"
export MOD

SHARED_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"

vs_prune_find() {
  find "${VS_SRC}" \( -path "${VS_SRC}/.git" -o -path "${VS_SRC}/.base" \
    -o -path "${VS_SRC}/.tdd" -o -path "${VS_SRC}/.cargo-home" \
    -o -name target \) -prune -o "$@"
}

vs_toml() {
  python3 -I - "$1" "$2" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    d = tomllib.load(f)
print(eval(sys.argv[2], {"d": d}))
PY
}

vs_fail() {
  echo "$*"
  false
}

WF_DIR="${VS_SRC}/.github/workflows"
MAIN_WF="${WF_DIR}/main.yaml"

vs_workflow_files() {
  find "${WF_DIR}" -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) 2>/dev/null | sort
}

BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'

vs_build_worker_jobs() {
  yq "${BUILD_WORKER_SEL} | .[].key" "$1"
}

vs_workflow_events() {
  yq '.on | ((select(tag == "!!str") | .), (select(tag == "!!seq") | .[]), (select(tag == "!!map") | keys | .[]))' "$1"
}

vs_norm_expr() {
  sed -E 's/\$\{\{[[:space:]]*/${{ /g; s/[[:space:]]*\}\}/ }}/g; s/^[[:space:]]+//; s/[[:space:]]+$//'
}

vs_modules() {
  local f
  for f in "${VS_SRC}"/modules/*/module.toml; do
    [ -f "${f}" ] || continue
    basename "$(dirname "${f}")"
  done | sort
}
