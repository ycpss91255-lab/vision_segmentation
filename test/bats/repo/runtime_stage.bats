#!/usr/bin/env bats

setup() {
  load test_helper
}

rs_graph() {
  python3 -I - "$1" <<'PY'
import re
import shlex
import sys

lines = []
buf = ""
for raw in open(sys.argv[1], encoding="utf-8"):
    line = raw.rstrip("\n")
    if not buf and re.match(r"\s*#", line):
        continue
    if line.endswith("\\"):
        buf += line[:-1] + " "
        continue
    lines.append(buf + line)
    buf = ""
if buf:
    lines.append(buf)

args = {}
stages = []
for line in lines:
    words = shlex.split(line, comments=False, posix=True) if line.strip() else []
    if not words:
        continue
    ins = words[0].upper()
    if ins == "ARG" and not stages:
        for w in words[1:]:
            k, _, v = w.partition("=")
            args[k] = v
    elif ins == "FROM":
        rest = [w for w in words[1:] if not w.startswith("--")]
        base = re.sub(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", lambda m: args.get(m.group(1), m.group(0)), rest[0])
        name = rest[2] if len(rest) >= 3 and rest[1].upper() == "AS" else f"#{len(stages)}"
        stages.append({"name": name, "base": base, "body": []})
    elif stages:
        stages[-1]["body"].append(line)

by_name = {s["name"]: s for s in stages}
for s in stages:
    chain = [s["name"]]
    base = s["base"]
    seen = {s["name"]}
    while base in by_name and base not in seen:
        chain.append(base)
        seen.add(base)
        base = by_name[base]["base"]
    print("STAGE", s["name"], "FROM", s["base"], "CHAIN", ",".join(chain), "ROOT", base)
    for b in s["body"]:
        print("BODY", s["name"], b)
PY
}

rs_stage_line() { grep -E "^STAGE $2 " <<<"$1"; }

rs_field() {
  local line="$1" key="$2"
  awk -v k="${key}" '{ for (i = 1; i < NF; i++) if ($i == k) { print $(i + 1); exit } }' <<<"${line}"
}

rs_body() { sed -n "s/^BODY $2 //p" <<<"$1"; }

rs_check_dockerfile() {
  local df="$1" g rt rtt chain root body
  g="$(rs_graph "${df}")" || vs_fail "${df}: parse failed: ${g}" || return 1
  echo "${g}" | grep '^STAGE'
  rt="$(rs_stage_line "${g}" runtime)" || vs_fail "${df}: no runtime stage" || return 1
  rtt="$(rs_stage_line "${g}" runtime-test)" || vs_fail "${df}: no runtime-test stage" || return 1
  chain="$(rs_field "${rt}" CHAIN)"
  root="$(rs_field "${rt}" ROOT)"
  tr ',' '\n' <<<"${chain}" | grep -qxE 'devel|devel-test' &&
    { vs_fail "${df}: runtime is built on devel (chain ${chain})"; return 1; }
  [ "${root}" != "${SHARED_IMAGE}" ] ||
    { vs_fail "${df}: runtime starts from the Rust toolchain image ${root}"; return 1; }
  [ "$(rs_field "${rtt}" FROM)" = runtime ] ||
    { vs_fail "${df}: runtime-test is not FROM runtime"; return 1; }
  body="$(rs_body "${g}" runtime-test)"
  grep -qE '^COPY .*test/bats/runtime' <<<"${body}" ||
    { vs_fail "${df}: runtime-test does not COPY test/bats/runtime"; return 1; }
  grep -qE '^RUN .*bats' <<<"${body}" ||
    { vs_fail "${df}: runtime-test does not RUN bats"; return 1; }
}

rs_docker_builds() {
  python3 -I - "$1" <<'PY'
import shlex
import sys

text = sys.argv[1].replace("\\\n", " ")
for line in text.splitlines():
    lex = shlex.shlex(line, posix=True, punctuation_chars=";&|")
    lex.commenters = ""
    lex.whitespace_split = True
    try:
        tokens = list(lex)
    except ValueError:
        continue
    for i in range(len(tokens) - 1):
        starts = i == 0 or set(tokens[i - 1]) <= set(";&|")
        if starts and tokens[i] == "docker" and tokens[i + 1] == "build":
            seg = []
            for t in tokens[i + 2:]:
                if set(t) <= set(";&|"):
                    break
                seg.append(t)
            target, tt = "-", "no"
            for k, t in enumerate(seg):
                if t == "--target" and k + 1 < len(seg):
                    target = seg[k + 1]
                elif t.startswith("--target="):
                    target = t[len("--target="):]
                if t.startswith("TEST_TOOLS_IMAGE=") or (t == "--build-arg" and k + 1 < len(seg) and seg[k + 1].startswith("TEST_TOOLS_IMAGE=")):
                    tt = "yes"
            print(f"build target={target} test_tools={tt}")
PY
}

rs_check_justfile() {
  local jf="$1" dry builds
  dry="$(just --justfile "${jf}" --working-directory "$(dirname "${jf}")" --dry-run test 2>&1)" ||
    { vs_fail "${jf}: just --dry-run test failed: ${dry}"; return 1; }
  builds="$(rs_docker_builds "${dry}")"
  echo "${builds}"
  grep -qx 'build target=runtime-test test_tools=yes' <<<"${builds}" ||
    { vs_fail "${jf}: just test does not docker build --target runtime-test with TEST_TOOLS_IMAGE"; return 1; }
}

rs_fixture() {
  local d="${BATS_TEST_TMPDIR}/$1"
  mkdir -p "${d}"
  shift
  printf '%s\n' \
    'ARG BASE_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"' \
    'ARG RUNTIME_IMAGE="ros:humble-ros-core"' \
    'FROM ${BASE_IMAGE} AS devel' \
    'RUN true' \
    'FROM devel AS builder' \
    'RUN colcon build' \
    "$@" >"${d}/Dockerfile"
  echo "${d}/Dockerfile"
}

RS_GOOD_TEST=(
  'FROM runtime AS runtime-test'
  'COPY test/bats/runtime/ /runtime_test/'
  'RUN bats /runtime_test'
)

@test "every module Dockerfile has runtime and runtime-test stages laid out like the template" {
  local n=0 m
  for m in $(vs_modules); do
    rs_check_dockerfile "${MOD%/*}/${m}/Dockerfile"
    n=$((n + 1))
  done
  [ "${n}" -gt 0 ] || vs_fail "no modules"
}

@test "every module justfile test builds the runtime-test target with TEST_TOOLS_IMAGE" {
  local m
  for m in $(vs_modules); do
    rs_check_justfile "${MOD%/*}/${m}/justfile"
  done
}

@test "every module has a runtime bats suite" {
  local m
  for m in $(vs_modules); do
    compgen -G "${MOD%/*}/${m}/test/bats/runtime/*.bats" >/dev/null ||
      vs_fail "modules/${m}: no test/bats/runtime/*.bats"
  done
}

@test "runtime stage check accepts a runtime on a ROS image with a runtime-test on top" {
  local df
  df="$(rs_fixture good \
    'FROM ${RUNTIME_IMAGE} AS runtime-base' \
    'FROM runtime-base AS runtime' \
    'COPY --from=builder /build/install /opt/app/install' \
    "${RS_GOOD_TEST[@]}")"
  run rs_check_dockerfile "${df}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "runtime stage check rejects bad layouts" {
  local name df
  declare -A cases=(
    [no_runtime]='FROM devel AS runtime-test|COPY test/bats/runtime/ /t/|RUN bats /t'
    [no_runtime_test]='FROM ${RUNTIME_IMAGE} AS runtime'
    [runtime_from_devel]='FROM devel AS runtime|FROM runtime AS runtime-test|COPY test/bats/runtime/ /t/|RUN bats /t'
    [runtime_via_builder]='FROM builder AS runtime|FROM runtime AS runtime-test|COPY test/bats/runtime/ /t/|RUN bats /t'
    [runtime_on_rust_base]='FROM ${BASE_IMAGE} AS runtime|FROM runtime AS runtime-test|COPY test/bats/runtime/ /t/|RUN bats /t'
    [runtime_on_rust_base_literal]='FROM ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base AS runtime|FROM runtime AS runtime-test|COPY test/bats/runtime/ /t/|RUN bats /t'
    [test_not_from_runtime]='FROM ${RUNTIME_IMAGE} AS runtime|FROM ${RUNTIME_IMAGE} AS runtime-test|COPY test/bats/runtime/ /t/|RUN bats /t'
    [test_without_suite]='FROM ${RUNTIME_IMAGE} AS runtime|FROM runtime AS runtime-test|RUN bats /t'
    [test_without_bats]='FROM ${RUNTIME_IMAGE} AS runtime|FROM runtime AS runtime-test|COPY test/bats/runtime/ /t/|RUN true'
    [only_commented]='# FROM ${RUNTIME_IMAGE} AS runtime|# FROM runtime AS runtime-test'
  )
  for name in "${!cases[@]}"; do
    IFS='|' read -r -a lines <<<"${cases[${name}]}"
    df="$(rs_fixture "${name}" "${lines[@]}")"
    run rs_check_dockerfile "${df}"
    echo "${name}: ${output}"
    [ "${status}" -ne 0 ] || vs_fail "${name}: accepted"
  done
}

@test "justfile check rejects a test recipe without a runtime-test build" {
  local d name
  declare -A cases=(
    [devel_only]='docker build -q --target devel-test --build-arg TEST_TOOLS_IMAGE=x -t i .'
    [no_test_tools]='docker build -q --target runtime-test -t i .'
    [echo_only]='echo docker build --target=runtime-test --build-arg TEST_TOOLS_IMAGE=x .'
  )
  for name in "${!cases[@]}"; do
    d="${BATS_TEST_TMPDIR}/jf_${name}"
    mkdir -p "${d}"
    printf '%s\n' 'test:' "    ${cases[${name}]}" >"${d}/justfile"
    run rs_check_justfile "${d}/justfile"
    echo "${name}: ${output}"
    [ "${status}" -ne 0 ] || vs_fail "${name}: accepted"
  done
  d="${BATS_TEST_TMPDIR}/jf_ok"
  mkdir -p "${d}"
  printf '%s\n' 'test:' '    docker build -q --target=runtime-test --build-arg TEST_TOOLS_IMAGE=x -t i .' >"${d}/justfile"
  run rs_check_justfile "${d}/justfile"
  echo "ok: ${output}"
  [ "${status}" -eq 0 ]
}
