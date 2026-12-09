#!/usr/bin/env bats
# #21 root CI builds every module (pool plan A): main.yaml calls base's
# build-worker once per module through a matrix -- image_name = module name,
# context_path = modules/<module>, amd64 + arm64 -- pinned to the same base
# version as the .base subtree. The matrix may be written out, but every
# directory under modules/ holding a module.toml must be in it.
#
# Merge queue: base's build-worker skips its build on a merge_group run
# unless the caller passes merge_group_same_repo 'true'; as in the template,
# one job `merge-group-trust` is the only source of that value.
#
# base's build-worker builds the Dockerfile targets `devel-test` and
# `devel` (no setup.toml: build args come only from with.build_args).

setup() {
  load test_helper
}

SHARED_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"
TRUST_JOB='merge-group-trust'
WANT_TRUST="\${{ needs.${TRUST_JOB}.outputs.same_repo }}"

# The single build-worker job of main.yaml (fails unless exactly one).
build_job() {
  local jobs
  jobs="$(vs_build_worker_jobs "${MAIN_WF}")"
  [ "$(grep -c . <<<"${jobs}")" -eq 1 ] || { echo "build-worker jobs: [${jobs}]" >&2; return 1; }
  echo "${jobs}"
}

with_of() { yq ".jobs.\"$1\".with.$2 // \"\"" "${MAIN_WF}" | vs_norm_expr; }

# Matrix key used by image_name (`${{ matrix.<key> }}`).
matrix_key() {
  local v
  v="$(with_of "$1" image_name)"
  [[ "${v}" =~ ^\$\{\{\ matrix\.([A-Za-z_][A-Za-z0-9_-]*)\ \}\}$ ]] ||
    { echo "image_name is not \${{ matrix.<key> }}: [${v}]" >&2; return 1; }
  echo "${BASH_REMATCH[1]}"
}

@test "main.yaml has exactly one build-worker job" {
  run build_job
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "build-worker is pinned to the .base version" {
  local job uses want
  job="$(build_job)"
  uses="$(yq ".jobs.\"${job}\".uses" "${MAIN_WF}")"
  want="ycpss91255-lab/base/.github/workflows/build-worker.yaml@$(tr -d '[:space:]' <"${VS_SRC}/.base/.version")"
  echo "uses=${uses} want=${want}"
  [ "${uses}" = "${want}" ]
}

@test "image_name is the matrix module" {
  local job
  job="$(build_job)"
  run matrix_key "${job}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "context_path is modules/<matrix module>" {
  local job key v
  job="$(build_job)"
  key="$(matrix_key "${job}")"
  v="$(with_of "${job}" context_path)"
  echo "context_path=[${v}]"
  [ "${v}" = "modules/\${{ matrix.${key} }}" ]
}

@test "matrix lists exactly the modules/ directories that hold a module.toml" {
  local job key got want
  job="$(build_job)"
  key="$(matrix_key "${job}")"
  got="$(yq ".jobs.\"${job}\".strategy.matrix.\"${key}\" // [] | .[]" "${MAIN_WF}" | sort)"
  want="$(vs_modules)"
  echo "matrix: [${got//$'\n'/ }]  modules: [${want//$'\n'/ }]"
  [ -n "${want}" ]
  [ "${got}" = "${want}" ]
}

@test "one module failing does not cancel the others (fail-fast false)" {
  local job
  job="$(build_job)"
  [ "$(yq ".jobs.\"${job}\".strategy.\"fail-fast\"" "${MAIN_WF}")" = "false" ]
}

@test "build-worker builds linux/amd64 and linux/arm64" {
  local job
  job="$(build_job)"
  yq -e ".jobs.\"${job}\".with.platforms // \"\" | split(\",\") | map(trim)
         | (any_c(. == \"linux/amd64\") and any_c(. == \"linux/arm64\"))" "${MAIN_WF}"
}

@test "build-worker call stays read-only (permissions contents: read only)" {
  local job
  job="$(build_job)"
  [ "$(yq -o=json -I=0 ".jobs.\"${job}\".permissions" "${MAIN_WF}")" = '{"contents":"read"}' ]
}

# --- build args: the module Dockerfile's own defaults ---------------------------------

@test "every module Dockerfile defaults BASE_IMAGE to the shared image" {
  local m v bad=""
  for m in $(vs_modules); do
    v="$(sed -nE 's/^[[:space:]]*ARG[[:space:]]+BASE_IMAGE="?([^"[:space:]]+)"?.*/\1/p' \
      "${VS_SRC}/modules/${m}/Dockerfile" | head -1)"
    [ "${v}" = "${SHARED_IMAGE}" ] || bad+="${m}: [${v}] "
  done
  [ -z "${bad}" ] || vs_fail "${bad}"
}

@test "build-worker gets no BASE_IMAGE other than the shared image" {
  local job got
  job="$(build_job)"
  got="$(yq ".jobs.\"${job}\".with.build_args // \"\" | split(\"\\n\") | map(trim)
         | map(select(test(\"^BASE_IMAGE=\"))) | map(sub(\"^BASE_IMAGE=\"; \"\")) | .[]" "${MAIN_WF}")"
  echo "BASE_IMAGE in build_args: [${got:-<none>}]"
  [ -z "${got}" ] || [ "${got}" = "${SHARED_IMAGE}" ]
}

@test "root setup.toml sets no BASE_IMAGE other than the shared image" {
  local got
  got="$(yq -p toml -o yaml '[.build.args[] | select(.key == "BASE_IMAGE") | .value] | .[0] // ""' \
    "${VS_SRC}/setup.toml")"
  echo "setup.toml BASE_IMAGE: [${got:-<none>}]"
  [ -z "${got}" ] || [ "${got}" = "${SHARED_IMAGE}" ]
}

@test "every module Dockerfile has the stages base's build-worker builds (devel, devel-test)" {
  local m stages bad=""
  for m in $(vs_modules); do
    stages="$(awk 'toupper($1)=="FROM" && toupper($(NF-1))=="AS" {print $NF}' \
      "${VS_SRC}/modules/${m}/Dockerfile")"
    grep -qx devel <<<"${stages}" || bad+="${m}: no devel stage; "
    grep -qx devel-test <<<"${stages}" || bad+="${m}: no devel-test stage; "
  done
  [ -z "${bad}" ] || vs_fail "${bad}"
}

# --- merge queue trust (as the template's merge_group_same_repo.bats) -----------------

@test "main.yaml has a '${TRUST_JOB}' job with outputs.same_repo" {
  run yq ".jobs.\"${TRUST_JOB}\".outputs.same_repo // \"\"" "${MAIN_WF}"
  echo "outputs.same_repo=[${output:-<missing>}]"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "the build-worker job needs '${TRUST_JOB}'" {
  local job needs
  job="$(build_job)"
  needs="$(yq ".jobs.\"${job}\".needs // [] | ((select(tag == \"!!str\") | [.]), select(tag == \"!!seq\")) | .[]" "${MAIN_WF}")"
  echo "needs=[${needs//$'\n'/ }]"
  grep -qx "${TRUST_JOB}" <<<"${needs}"
}

@test "every merge_group_same_repo in the workflows comes from '${TRUST_JOB}'" {
  local f vals v n=0
  while IFS= read -r f; do
    vals="$(yq '.. | select(tag == "!!map" and has("merge_group_same_repo")) | .merge_group_same_repo' "${f}")"
    while IFS= read -r v; do
      [ -n "${v}" ] || continue
      n=$((n + 1))
      v="$(vs_norm_expr <<<"${v}")"
      echo "${f##*/}: merge_group_same_repo=[${v}]"
      [ "${v}" = "${WANT_TRUST}" ]
    done <<<"${vals}"
  done < <(vs_workflow_files)
  [ "${n}" -gt 0 ]
}

@test "'${TRUST_JOB}' trusts merge-queue groups (literal 'true' or base's merge_group_trust.sh)" {
  local v
  v="$(yq ".jobs.\"${TRUST_JOB}\".outputs.same_repo // \"\"" "${MAIN_WF}" | vs_norm_expr)"
  echo "outputs.same_repo=[${v}]"
  if [[ "${v}" == "true" || "${v}" == "\${{ 'true' }}" ]]; then
    return 0
  fi
  # Otherwise a step output computed by base's trust script.
  [[ "${v}" =~ ^\$\{\{\ steps\.([A-Za-z0-9_-]+)\.outputs\.same_repo\ \}\}$ ]] || vs_fail "unexpected value"
  yq ".jobs.\"${TRUST_JOB}\".steps[] | select(.id == \"${BASH_REMATCH[1]}\") | .run // \"\"" "${MAIN_WF}" |
    grep -qF 'merge_group_trust.sh' || vs_fail "step ${BASH_REMATCH[1]} does not run merge_group_trust.sh"
}

@test "'${TRUST_JOB}' may read pull requests (permissions pull-requests: read, for merge_group_trust.sh)" {
  run yq ".jobs.\"${TRUST_JOB}\".permissions.\"pull-requests\" // \"\"" "${MAIN_WF}"
  echo "permissions.pull-requests=[${output:-<missing>}]"
  [ "${status}" -eq 0 ]
  [ "${output}" = "read" ]
}
