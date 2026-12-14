#!/usr/bin/env bats

setup() {
  load test_helper
}

IT_VARS=(spec_image image test_image runtime_test_image)

it_git() {
  local d="$1"
  shift
  git -C "${d}" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"
}

it_repo() {
  local d="${BATS_TEST_TMPDIR}/$1/repo"
  mkdir -p "${d}/.base"
  tar -C "${VS_SRC}" --exclude=./.git --exclude=./.base --exclude=./.cargo-home \
    --exclude=./.tdd --exclude=target -cf - . | tar -C "${d}" -xf -
  cp "${VS_SRC}/.base/.version" "${d}/.base/.version"
  it_git "${d}" init -q -b main
  it_git "${d}" add -A
  it_git "${d}" commit -q -m init
  if [ "$2" = "--detach" ]; then
    it_git "${d}" checkout -q --detach
  elif [ "$2" != "main" ]; then
    it_git "${d}" checkout -q -b "$2"
  fi
  echo "${d}"
}

it_justfile() {
  case "$1" in
    spec_image) echo "justfile" ;;
    image | test_image | runtime_test_image) echo "modules/confidence_gate/justfile" ;;
    *) return 1 ;;
  esac
}

it_eval() {
  local d="$1" var="$2" jf
  shift 2
  jf="${d}/$(it_justfile "${var}")" || vs_fail "unknown tag variable ${var}" || return 1
  just --justfile "${jf}" --working-directory "$(dirname "${jf}")" --evaluate "$@" "${var}"
}

it_valid_ref() {
  local ref="$1" name tag comp
  local name_re='^[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*$'
  local tag_re='^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$'
  [ -n "${ref}" ] || return 1
  name="${ref}"
  tag=""
  if [[ "${ref##*/}" == *:* ]]; then
    name="${ref%:*}"
    tag="${ref##*:}"
    [[ "${tag}" =~ ${tag_re} ]] || return 1
  fi
  [ -n "${name}" ] || return 1
  [ "${#name}" -le 255 ] || return 1
  local IFS=/
  for comp in ${name}; do
    [[ "${comp}" =~ ${name_re} ]] || return 1
  done
  [[ "${name}" != /* && "${name}" != */ && "${name}" != *//* ]]
}

it_check_valid() {
  local d="$1" var v
  for var in "${IT_VARS[@]}"; do
    v="$(it_eval "${d}" "${var}" 2>&1)" || vs_fail "${var}: just --evaluate failed: ${v}" || return 1
    echo "${var}=${v}"
    it_valid_ref "${v}" || vs_fail "${var}: [${v}] is not a valid docker image reference" || return 1
  done
}

@test "tag validator accepts valid docker references" {
  local ref
  for ref in \
    vision_segmentation-spec \
    vision_segmentation-spec:main \
    vision_segmentation-confidence_gate:devel \
    vision_segmentation-confidence_gate:test-feat-foo_bar \
    a.b__c--d/e:V1.0_x \
    "x:$(printf 'a%.0s' $(seq 1 128))"; do
    it_valid_ref "${ref}" || vs_fail "rejected valid reference [${ref}]"
  done
}

@test "tag validator rejects invalid docker references" {
  local ref
  for ref in \
    "" \
    "x:" \
    ":x" \
    "x:feat/Foo_bar" \
    "Vision:x" \
    "x-:main" \
    "-x:main" \
    "x:.main" \
    "x:-main" \
    "x:a b" \
    "x:a@b" \
    "x/:main" \
    "x//y:main" \
    "x:main:extra" \
    "x:$(printf 'a%.0s' $(seq 1 129))"; do
    if it_valid_ref "${ref}"; then
      vs_fail "accepted invalid reference [${ref}]"
    fi
  done
}

@test "each tag differs between two repos on different branches" {
  local a b var va vb
  a="$(it_repo a feat/alpha)"
  b="$(it_repo b feat/beta)"
  for var in "${IT_VARS[@]}"; do
    va="$(it_eval "${a}" "${var}")"
    vb="$(it_eval "${b}" "${var}")"
    echo "${var}: feat/alpha=${va} feat/beta=${vb}"
    [ "${va}" != "${vb}" ] || vs_fail "${var} is the same on both branches: ${va}"
  done
}

@test "each tag on a feature branch differs from the tag on main" {
  local m f var vm vf
  m="$(it_repo m main)"
  f="$(it_repo f fix/30-x)"
  for var in "${IT_VARS[@]}"; do
    vm="$(it_eval "${m}" "${var}")"
    vf="$(it_eval "${f}" "${var}")"
    echo "${var}: main=${vm} fix/30-x=${vf}"
    [ "${vm}" != "${vf}" ] || vs_fail "${var} is the same on main and fix/30-x: ${vm}"
  done
}

@test "the tags stay distinct from each other on one branch" {
  local d var tags=()
  d="$(it_repo d feat/alpha)"
  for var in "${IT_VARS[@]}"; do
    tags+=("$(it_eval "${d}" "${var}")")
  done
  printf '%s\n' "${tags[@]}"
  [ "$(printf '%s\n' "${tags[@]}" | sort -u | wc -l)" -eq "${#IT_VARS[@]}" ]
}

@test "branch names with slashes, capitals and symbols sanitize to valid docker tags" {
  local br n=0 d
  for br in feat/Foo_bar Feature/UPPER/Case fix/30-branch-image-tags a.b-c_d/E release/v1.2.3 \
    "_lead" "x@y" "$(printf 'long%.0s' $(seq 1 40))/tail"; do
    n=$((n + 1))
    d="$(it_repo "s${n}" "${br}")" || vs_fail "cannot create branch [${br}]"
    run it_check_valid "${d}"
    echo "branch [${br}]: ${output}"
    [ "${status}" -eq 0 ] || return 1
  done
}

@test "detached HEAD still yields valid docker tags" {
  local d
  d="$(it_repo det --detach)"
  run it_git "${d}" symbolic-ref -q HEAD
  [ "${status}" -ne 0 ]
  run it_check_valid "${d}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "tags follow the justfile's repo, not the working directory" {
  local d var jf v w w_v
  d="$(it_repo wd feat/alpha)"
  w="${BATS_TEST_TMPDIR}/wd/elsewhere"
  mkdir -p "${w}"
  for var in "${IT_VARS[@]}"; do
    jf="${d}/$(it_justfile "${var}")"
    v="$(it_eval "${d}" "${var}")"
    w_v="$(just --justfile "${jf}" --working-directory "${w}" --evaluate "${var}")"
    echo "${var}: justfile dir=${v} elsewhere=${w_v}"
    [ "${v}" = "${w_v}" ] || vs_fail "${var} changes with the working directory"
    [[ "${v}" == *feat-alpha ]] || vs_fail "${var} lacks the branch: ${v}"
  done
}

@test "manual override wins for every tag (just --evaluate var=x var)" {
  local d var v
  d="$(it_repo o feat/alpha)"
  for var in "${IT_VARS[@]}"; do
    v="$(it_eval "${d}" "${var}" "${var}=override-${var//_/-}:manual")"
    echo "${var}=${v}"
    [ "${v}" = "override-${var//_/-}:manual" ] || vs_fail "${var} override ignored: ${v}"
  done
}

@test "manual override reaches the docker commands (just --dry-run)" {
  local d dry
  d="$(it_repo o feat/alpha)"
  dry="$(just --justfile "${d}/justfile" --working-directory "${d}" \
    --dry-run spec_image=ovr-spec:x spec-image 2>&1)"
  echo "${dry}"
  grep -qE -- '-t ovr-spec:x( |$)' <<<"${dry}" || vs_fail "spec-image does not build ovr-spec:x"
  dry="$(just --justfile "${d}/modules/confidence_gate/justfile" \
    --working-directory "${d}/modules/confidence_gate" \
    --dry-run image=ovr-img:x test_image=ovr-test:x runtime_test_image=ovr-rt:x test 2>&1)"
  echo "${dry}"
  grep -qE -- '-t ovr-img:x( |$)' <<<"${dry}" || vs_fail "image recipe does not build ovr-img:x"
  grep -qE -- '-t ovr-test:x( |$)' <<<"${dry}" || vs_fail "test-image recipe does not build ovr-test:x"
  grep -qE -- '-t ovr-rt:x( |$)' <<<"${dry}" || vs_fail "runtime-test-image recipe does not build ovr-rt:x"
  grep -qE 'ovr-img:x bash -c' <<<"${dry}" || vs_fail "cargo run does not use ovr-img:x"
  grep -qE 'ovr-test:x bats ' <<<"${dry}" || vs_fail "node bats run does not use ovr-test:x"
}

@test "CI workflows do not reference the local image tags" {
  local f
  while IFS= read -r f; do
    if grep -nE 'vision_segmentation-(spec|confidence_gate)|spec_image|test_image' "${f}"; then
      vs_fail "${f} references a local image tag"
    fi
  done < <(vs_workflow_files)
}
