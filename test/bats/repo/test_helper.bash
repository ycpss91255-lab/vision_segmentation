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

# --- CI workflow helpers (ci.bats, build_matrix.bats) --------------------------

WF_DIR="${VS_SRC}/.github/workflows"
MAIN_WF="${WF_DIR}/main.yaml"

# Workflow files under .github/workflows, one path per line.
vs_workflow_files() {
  find "${WF_DIR}" -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) 2>/dev/null | sort
}

# yq selector: jobs that call base's reusable build-worker.
BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'

# Job ids (one per line) of <file> that call base's build-worker.
vs_build_worker_jobs() {
  yq "${BUILD_WORKER_SEL} | .[].key" "$1"
}

# Events (one per line) of a workflow's `on:` (string, list or map).
vs_workflow_events() {
  yq '.on | ((select(tag == "!!str") | .), (select(tag == "!!seq") | .[]), (select(tag == "!!map") | keys | .[]))' "$1"
}

# Collapse whitespace inside ${{ ... }} so `${{x}}` == `${{ x }}`.
vs_norm_expr() {
  sed -E 's/\$\{\{[[:space:]]*/${{ /g; s/[[:space:]]*\}\}/ }}/g; s/^[[:space:]]+//; s/[[:space:]]+$//'
}

# Module names: directories under modules/ that hold a module.toml, sorted.
vs_modules() {
  local f
  for f in "${VS_SRC}"/modules/*/module.toml; do
    [ -f "${f}" ] || continue
    basename "$(dirname "${f}")"
  done | sort
}
