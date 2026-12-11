#!/usr/bin/env bats

setup() {
  load test_helper
  FIX="${VS_SRC}/test/fixtures/required_checks/good"
}

rc_decl_errors() {
  local decl="$1/.github/required-checks"
  [ -f "${decl}" ] || { echo "missing .github/required-checks"; return; }
  grep -q . "${decl}" || { echo ".github/required-checks has no line"; return; }
  awk '
    /^$/ { printf "required-checks:%d: empty line\n", NR; next }
    /[[:space:]]/ { printf "required-checks:%d: name contains whitespace: [%s]\n", NR, $0; next }
    seen[$0]++ { printf "required-checks:%d: duplicate name: %s\n", NR, $0 }
  ' "${decl}"
}

rc_names() {
  grep -v '^$' "$1/.github/required-checks" 2>/dev/null | sort -u
}

rc_workflow_files() {
  find "$1/.github/workflows" -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) 2>/dev/null | sort
}

rc_job_hits() {
  local f
  while IFS= read -r f; do
    N="$2" yq '.jobs // {} | to_entries | map(select(.value.uses == null and .value.strategy.matrix == null and (.value.name // .key) == strenv(N))) | .[].key' "${f}" |
      sed "s|^|${f}:|"
  done < <(rc_workflow_files "$1")
}

rc_job_errors() {
  local name hits
  while IFS= read -r name; do
    hits="$(rc_job_hits "$1" "${name}")"
    if [ -z "${hits}" ]; then
      echo "${name}: no job reports this check"
    elif [ "$(wc -l <<<"${hits}")" -ne 1 ]; then
      echo "${name}: reported by more than one job: ${hits//$'\n'/ }"
    fi
  done < <(rc_names "$1")
}

rc_trigger_errors() {
  local name hits wf ev
  while IFS= read -r name; do
    hits="$(rc_job_hits "$1" "${name}")"
    [ -n "${hits}" ] && [ "$(wc -l <<<"${hits}")" -eq 1 ] || continue
    wf="${hits%:*}"
    for ev in pull_request merge_group; do
      vs_workflow_events "${wf}" | grep -qx "${ev}" || echo "${name}: workflow ${wf##*/} has no '${ev}' trigger"
    done
  done < <(rc_names "$1")
}

rc_readme_mention_errors() {
  local readme="$1/README.md" name
  [ -f "${readme}" ] || { echo "missing README.md"; return; }
  grep -qF '.github/required-checks' "${readme}" || echo "README.md does not mention .github/required-checks"
  while IFS= read -r name; do
    grep -qF "\`${name}\`" "${readme}" || echo "README.md does not mention required check \`${name}\`"
  done < <(rc_names "$1")
}

rc_number() {
  case "$1" in
    one) echo 1 ;; two) echo 2 ;; three) echo 3 ;; four) echo 4 ;; five) echo 5 ;;
    six) echo 6 ;; seven) echo 7 ;; eight) echo 8 ;; nine) echo 9 ;; ten) echo 10 ;;
    *) [[ "$1" =~ ^[0-9]+$ ]] && echo "$1" || echo "?" ;;
  esac
}

rc_readme_count_errors() {
  local readme="$1/README.md" found word listed n
  [ -f "${readme}" ] || { echo "missing README.md"; return; }
  found="$(awk '
    /^[[:space:]]*```/ { if (inb) { inb = 0; last = cnt } else { inb = 1; cnt = 0 }; next }
    inb && /^[[:space:]]*just[[:space:]]/ { cnt++ }
    !inb && match($0, /CI runs the same [^[:space:]]+ commands/) {
      s = substr($0, RSTART, RLENGTH); split(s, w, " "); print w[5], last + 0; exit
    }
  ' "${readme}")"
  [ -n "${found}" ] || { echo "README.md has no 'CI runs the same N commands' sentence"; return; }
  word="${found% *}"
  listed="${found#* }"
  n="$(rc_number "${word}")"
  [ "${n}" = "${listed}" ] || echo "README.md says '${word}' commands, the code block above lists ${listed}"
}

rc_all_errors() {
  rc_decl_errors "$1"
  rc_job_errors "$1"
  rc_trigger_errors "$1"
  rc_readme_mention_errors "$1"
  rc_readme_count_errors "$1"
}

rc_sample() {
  R="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${R}/.github/workflows"
  cp "${FIX}/required-checks.fixture" "${R}/.github/required-checks"
  cp "${FIX}/README.md.fixture" "${R}/README.md"
  cp "${FIX}/workflows/ci.yaml.fixture" "${R}/.github/workflows/ci.yaml"
  cp "${FIX}/workflows/nightly.yml.fixture" "${R}/.github/workflows/nightly.yml"
}

rc_expect() {
  run rc_all_errors "${R}"
  echo "${output}"
  [ -n "${output}" ] || vs_fail "expected an error matching: $1"
  grep -qF -- "$1" <<<"${output}" || vs_fail "no error matching: $1"
}

@test ".github/required-checks: at least one line, one whitespace-free name per line, no blank lines, no duplicates" {
  run rc_decl_errors "${VS_SRC}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "every required check is reported by exactly one job across all workflows (job name, else job id)" {
  [ -f "${VS_SRC}/.github/required-checks" ] || vs_fail "missing .github/required-checks"
  run rc_job_errors "${VS_SRC}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "the workflow of every required check triggers on pull_request and merge_group" {
  [ -f "${VS_SRC}/.github/required-checks" ] || vs_fail "missing .github/required-checks"
  run rc_trigger_errors "${VS_SRC}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "README names .github/required-checks and every required check" {
  [ -f "${VS_SRC}/.github/required-checks" ] || vs_fail "missing .github/required-checks"
  run rc_readme_mention_errors "${VS_SRC}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "README 'CI runs the same N commands' matches the just commands listed above it" {
  run rc_readme_count_errors "${VS_SRC}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "sample: the passing fixture reports nothing" {
  rc_sample
  run rc_all_errors "${R}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "sample: missing declaration fails" {
  rc_sample
  rm "${R}/.github/required-checks"
  rc_expect "missing .github/required-checks"
}

@test "sample: empty declaration fails" {
  rc_sample
  : >"${R}/.github/required-checks"
  rc_expect "has no line"
}

@test "sample: blank line in declaration fails" {
  rc_sample
  printf 'gate\n\nlint-all\n' >"${R}/.github/required-checks"
  rc_expect "required-checks:2: empty line"
}

@test "sample: name with whitespace fails" {
  rc_sample
  printf 'gate\nlint all\n' >"${R}/.github/required-checks"
  rc_expect "required-checks:2: name contains whitespace"
}

@test "sample: duplicate name fails" {
  rc_sample
  printf 'gate\nlint-all\ngate\n' >"${R}/.github/required-checks"
  rc_expect "required-checks:3: duplicate name: gate"
}

@test "sample: declared name with no matching job fails" {
  rc_sample
  sed -i 's/^    name: gate$/    name: gates/' "${R}/.github/workflows/ci.yaml"
  rc_expect "gate: no job reports this check"
}

@test "sample: job id does not count when the job has a different name" {
  rc_sample
  printf 'unit\nlint-all\ngate\n' >"${R}/.github/required-checks"
  sed -i 's/^    name: gate$/    name: build/' "${R}/.github/workflows/ci.yaml"
  rc_expect "gate: no job reports this check"
}

@test "sample: declared name absent from every workflow fails" {
  rc_sample
  printf 'gate\nlint-all\nextra\n' >"${R}/.github/required-checks"
  rc_expect "extra: no job reports this check"
}

@test "sample: two jobs reporting the same name fails" {
  rc_sample
  cat >>"${R}/.github/workflows/nightly.yml" <<'EOF'
  again:
    name: gate
    runs-on: ubuntu-latest
    steps:
      - run: just test
EOF
  rc_expect "gate: reported by more than one job"
}

@test "sample: matrix job does not count (its check name carries the matrix values)" {
  rc_sample
  sed -i '/^  build:$/,/^$/ s/^    runs-on: ubuntu-latest$/    runs-on: ubuntu-latest\n    strategy:\n      matrix:\n        os: [a, b]/' "${R}/.github/workflows/ci.yaml"
  rc_expect "gate: no job reports this check"
}

@test "sample: reusable workflow call does not count (its check name is prefixed by the caller)" {
  rc_sample
  sed -i '/^  build:$/,/^$/ { /^    runs-on:/d; /^    steps:/d; /^      - run:/d; s/^    name: gate$/    name: gate\n    uses: org\/repo\/.github\/workflows\/x.yaml@main/ }' "${R}/.github/workflows/ci.yaml"
  rc_expect "gate: no job reports this check"
}

@test "sample: workflow without jobs is skipped" {
  rc_sample
  printf 'name: Empty\non: [workflow_dispatch]\n' >"${R}/.github/workflows/empty.yaml"
  run rc_all_errors "${R}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "sample: workflow without merge_group fails" {
  rc_sample
  sed -i '/^  merge_group:$/d' "${R}/.github/workflows/ci.yaml"
  rc_expect "gate: workflow ci.yaml has no 'merge_group' trigger"
}

@test "sample: workflow without pull_request fails" {
  rc_sample
  sed -i '/^  pull_request:$/d' "${R}/.github/workflows/ci.yaml"
  rc_expect "lint-all: workflow ci.yaml has no 'pull_request' trigger"
}

@test "sample: README without .github/required-checks fails" {
  rc_sample
  sed -i 's|, declared in `.github/required-checks`||' "${R}/README.md"
  rc_expect "README.md does not mention .github/required-checks"
}

@test "sample: README without a declared name fails" {
  rc_sample
  sed -i 's/ and `lint-all`//' "${R}/README.md"
  rc_expect 'README.md does not mention required check `lint-all`'
}

@test "sample: README command count differing from the code block fails" {
  rc_sample
  sed -i 's/same two commands/same three commands/' "${R}/README.md"
  rc_expect "README.md says 'three' commands, the code block above lists 2"
}

@test "sample: README without the command count sentence fails" {
  rc_sample
  sed -i '/CI runs the same/d' "${R}/README.md"
  rc_expect "no 'CI runs the same N commands' sentence"
}
