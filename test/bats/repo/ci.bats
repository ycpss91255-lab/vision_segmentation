#!/usr/bin/env bats
# #21 root CI (coordinator decision, pool plan A): .github/workflows/main.yaml
# builds every module and ends in one aggregate job `gate`, the required
# check. Ported here too: the assertions of the old temporary
# tests/ci_gate_test.sh and the workflow part of tests/repo_layout_test.sh.
#
# Check name of a job = its `name:` if set, else its job id. A job that calls
# a reusable workflow reports as "<name> / <inner job>" and a matrix job as
# "<name> (<values>)", so neither yields a check named exactly `gate`.

setup() {
  load test_helper
}

GATE='.jobs.gate'

# Commands of the gate job's steps (the `run:` values only, so a step name
# mentioning `just lint` does not count).
gate_runs() {
  yq "${GATE}.steps[] | .run // \"\"" "${MAIN_WF}"
}

has_event() {
  vs_workflow_events "${MAIN_WF}" | grep -qx "$1" || vs_fail "main.yaml: no '$1' trigger"
}

# --- main.yaml and its triggers --------------------------------------------------

@test "main.yaml exists and parses as a workflow" {
  [ -f "${MAIN_WF}" ] || vs_fail "missing .github/workflows/main.yaml"
  yq -e '.jobs' "${MAIN_WF}" >/dev/null
}

@test "main.yaml triggers on push to main" {
  run yq -e '.on.push.branches | any_c(. == "main")' "${MAIN_WF}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "main.yaml triggers on push of v* tags" {
  run yq -e '.on.push.tags | any_c(. == "v*")' "${MAIN_WF}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "main.yaml triggers on pull_request" { has_event pull_request; }
@test "main.yaml triggers on merge_group" { has_event merge_group; }
@test "main.yaml triggers on workflow_dispatch" { has_event workflow_dispatch; }

# --- gate ---------------------------------------------------------------------------

@test "exactly one job in all workflows reports a check named 'gate': main.yaml job id gate" {
  local f hits=""
  while IFS= read -r f; do
    hits+="$(yq '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[].key' "${f}" |
      sed "s|^|${f##*/}:|")"$'\n'
  done < <(vs_workflow_files)
  hits="$(sed '/^$/d' <<<"${hits}")"
  echo "gate jobs: ${hits:-<none>}"
  [ "${hits}" = "main.yaml:gate" ]
}

@test "gate job has name: gate" {
  [ "$(yq "${GATE}.name // \"\"" "${MAIN_WF}")" = "gate" ]
}

@test "gate is a plain job (no reusable call, no matrix)" {
  # Parenthesised as a whole: yq binds `and` looser than `|`.
  yq -e "${GATE} | ((has(\"uses\") | not) and (has(\"strategy\") | not) and has(\"runs-on\"))" "${MAIN_WF}"
}

@test "gate runs if: always()" {
  local v
  v="$(yq "${GATE}.if // \"\"" "${MAIN_WF}" | vs_norm_expr)"
  echo "if=[${v}]"
  [[ "${v}" == "always()" || "${v}" == "\${{ always() }}" ]]
}

@test "gate needs every job that calls the build-worker" {
  local needs jobs j
  needs="$(yq "${GATE}.needs // [] | ((select(tag == \"!!str\") | [.]), select(tag == \"!!seq\")) | .[]" "${MAIN_WF}")"
  jobs="$(vs_build_worker_jobs "${MAIN_WF}")"
  echo "needs=[${needs//$'\n'/ }] build-worker jobs=[${jobs//$'\n'/ }]"
  [ -n "${jobs}" ]
  for j in ${jobs}; do
    grep -qx "${j}" <<<"${needs}" || vs_fail "gate does not need ${j}"
  done
}

@test "gate fails unless every needed job succeeded (reads needs.*.result)" {
  local all
  all="$(yq "${GATE}.steps[] | (((.env // {}) | .[]), (.run // \"\"))" "${MAIN_WF}" | vs_norm_expr)"
  echo "${all}"
  grep -qF 'needs.*.result' <<<"${all}" || vs_fail "no step reads needs.*.result"
  grep -qE '!= *"?success' <<<"${all}" || vs_fail "no step compares a result with success"
  grep -qE 'exit 1' <<<"${all}" || vs_fail "no step exits 1"
}

@test "gate installs base's pinned just (just-version.sh + install-just.sh)" {
  run gate_runs
  echo "${output}"
  grep -qF '.base/dist/script/base/just-version.sh' <<<"${output}"
  grep -qF '.base/script/ci/install-just.sh' <<<"${output}"
}

@test "gate runs 'just test'" {
  run gate_runs
  echo "${output}"
  grep -Eq '(^|[[:space:];&|(])just test([[:space:];&|)]|$)' <<<"${output}"
}

@test "gate runs 'just lint'" {
  run gate_runs
  echo "${output}"
  grep -Eq '(^|[[:space:];&|(])just lint([[:space:];&|)]|$)' <<<"${output}"
}

@test "gate checks out the repo before running just" {
  yq -e "${GATE}.steps | any_c((.uses // \"\") | test(\"^actions/checkout@\"))" "${MAIN_WF}"
}

@test "gate job does not run in a container" {
  run yq "${GATE} | has(\"container\")" "${MAIN_WF}"
  [ "${output}" = "false" ]
}

# --- every workflow ------------------------------------------------------------------

@test "every workflow listens to merge_group (a required check blocks the queue otherwise)" {
  local f missing=""
  while IFS= read -r f; do
    vs_workflow_events "${f}" | grep -qx merge_group || missing+="${f##*/} "
  done < <(vs_workflow_files)
  [ -z "${missing}" ] || vs_fail "missing in: ${missing}"
}

@test "workflows do not mention colcon / rosdep / pytest / ros:humble containers" {
  local word hits all=""
  for word in colcon rosdep pytest 'ros:humble'; do
    hits="$(grep -rnF -- "${word}" "${WF_DIR}" 2>/dev/null || true)"
    [ -z "${hits}" ] || all+="${word}:"$'\n'"${hits}"$'\n'
  done
  [ -z "${all}" ] || vs_fail "${all}"
}

@test "gate has timeout-minutes between 30 and 90" {
  run yq "${GATE}.\"timeout-minutes\" // \"\"" "${MAIN_WF}"
  echo "timeout-minutes=[${output:-<missing>}]"
  [ "${status}" -eq 0 ]
  [[ "${output}" =~ ^[0-9]+$ ]] || vs_fail "not an integer"
  [ "${output}" -ge 30 ] && [ "${output}" -le 90 ]
}
