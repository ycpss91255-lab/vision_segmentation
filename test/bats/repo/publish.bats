#!/usr/bin/env bats

setup() {
  load test_helper
}

PUBLISH_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/publish-worker\\.ya?ml@")))'

pub_jobs() {
  yq "${PUBLISH_WORKER_SEL} | .[].key" "$1"
}

pub_job() {
  local jobs
  jobs="$(pub_jobs "$1")"
  [ -n "${jobs}" ] || { echo "no job calls base's publish-worker"; return 1; }
  [ "$(wc -l <<<"${jobs}")" -eq 1 ] || { echo "more than one job calls publish-worker: ${jobs//$'\n'/ }"; return 1; }
  echo "${jobs}"
}

pub_needs_of() {
  J="$2" yq '.jobs[strenv(J)].needs // [] | ((select(tag == "!!str") | [.]), select(tag == "!!seq")) | .[]' "$1"
}

pub_if_eval() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import re, sys
expr, event, ref = sys.argv[1], sys.argv[2], sys.argv[3]
expr = expr.strip()
m = re.fullmatch(r"\$\{\{(.*)\}\}", expr, re.S)
if m:
    expr = m.group(1)
if not expr.strip():
    expr = "true"
ctx = {
    "github.event_name": event,
    "github.ref": ref,
    "github.ref_type": "tag" if ref.startswith("refs/tags/") else "branch",
    "github.ref_name": ref.split("/", 2)[2] if ref.count("/") >= 2 else ref,
}
tok = re.compile(r"\s*(?:(?P<s>'(?:[^']|'')*')|(?P<op>==|!=|&&|\|\||!|\(|\)|,)|(?P<id>[A-Za-z_][A-Za-z0-9_.\-]*))")
out, pos = [], 0
while pos < len(expr):
    t = tok.match(expr, pos)
    if not t or t.end() == pos:
        if expr[pos:].strip() == "":
            break
        sys.exit("unparsable: " + expr[pos:])
    pos = t.end()
    if t.group("s") is not None:
        out.append(repr(t.group("s")[1:-1].replace("''", "'")))
    elif t.group("op") is not None:
        out.append({"&&": " and ", "||": " or ", "!": " not "}.get(t.group("op"), t.group("op")))
    else:
        i = t.group("id")
        low = i.lower()
        if i in ctx:
            out.append(repr(ctx[i]))
        elif low in ("true", "false"):
            out.append(low.capitalize())
        elif low in ("startswith", "endswith", "contains", "success", "always", "failure", "cancelled"):
            out.append("f_" + low)
        else:
            sys.exit("unknown context: " + i)
env = {
    "f_startswith": lambda a, b: str(a).lower().startswith(str(b).lower()),
    "f_endswith": lambda a, b: str(a).lower().endswith(str(b).lower()),
    "f_contains": lambda a, b: str(b).lower() in str(a).lower(),
    "f_success": lambda: True,
    "f_always": lambda: True,
    "f_failure": lambda: False,
    "f_cancelled": lambda: False,
}
print("true" if eval("".join(out), {"__builtins__": {}}, env) else "false")
PY
}

pub_trigger_errors() {
  local j cond got want ev ref
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  cond="$(J="${j}" yq '.jobs[strenv(J)].if // ""' "$1")"
  while read -r want ev ref; do
    got="$(pub_if_eval "${cond}" "${ev}" "${ref}" 2>&1)"
    [ "${got}" = "${want}" ] || echo "if [${cond}] on ${ev} ${ref}: runs=${got}, want ${want}"
  done <<'EOF'
true push refs/tags/v0.1.0
true push refs/tags/v0.1.0-rc1
false push refs/heads/main
false push refs/heads/v1
false push refs/tags/release-1
false pull_request refs/pull/1/merge
false merge_group refs/heads/gh-readonly-queue/main/pr-1-abc
false workflow_dispatch refs/heads/main
EOF
}

pub_image_errors() {
  local j build name mods_pub mods_build want got
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  name="$(J="${j}" yq '.jobs[strenv(J)].with.image_name // ""' "$1" | vs_norm_expr)"
  [ "${name}" = '${{ matrix.module }}' ] || echo "image_name is [${name}], want \${{ matrix.module }}"
  got="$(J="${j}" yq '.jobs[strenv(J)].with.registry // "ghcr.io"' "$1")"
  [ "${got}" = "ghcr.io" ] || echo "registry is [${got}], want ghcr.io"
  build="$(vs_build_worker_jobs "$1" | head -n1)"
  mods_pub="$(J="${j}" yq '.jobs[strenv(J)].strategy.matrix.module // [] | .[]' "$1" | sort)"
  mods_build="$(J="${build}" yq '.jobs[strenv(J)].strategy.matrix.module // [] | .[]' "$1" | sort)"
  [ -n "${mods_pub}" ] || echo "publish job has no strategy.matrix.module"
  [ "${mods_pub}" = "${mods_build}" ] || echo "matrix.module [${mods_pub//$'\n'/ }] differs from build job [${mods_build//$'\n'/ }]"
  want="$(J="${build}" yq '.jobs[strenv(J)].with.context_path // ""' "$1" | vs_norm_expr)"
  got="$(J="${j}" yq '.jobs[strenv(J)].with.context_path // ""' "$1" | vs_norm_expr)"
  [ "${got}" = "${want}" ] || echo "context_path is [${got}], build job uses [${want}]"
}

pub_target_errors() {
  local j target plats
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  target="$(J="${j}" yq '.jobs[strenv(J)].with.target // ""' "$1")"
  [ "${target}" = "runtime" ] || echo "target is [${target}], want runtime"
  plats="$(J="${j}" yq '.jobs[strenv(J)].with.platforms // ""' "$1" | tr ',' '\n' | sed 's/[[:space:]]//g; /^$/d' | sort | paste -sd, -)"
  [ "${plats}" = "linux/amd64,linux/arm64" ] || echo "platforms are [${plats}], want linux/amd64,linux/arm64"
}

pub_pin_errors() {
  local j build got want
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  build="$(vs_build_worker_jobs "$1" | head -n1)"
  got="$(J="${j}" yq '.jobs[strenv(J)].uses' "$1")"
  want="$(J="${build}" yq '.jobs[strenv(J)].uses // ""' "$1")"
  [ "${got##*@}" = "${want##*@}" ] || echo "publish-worker pinned at [${got##*@}], build-worker at [${want##*@}]"
}

pub_permission_errors() {
  local j perms
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  perms="$(J="${j}" yq -o=json -I=0 '.jobs[strenv(J)].permissions // "<none>"' "$1")"
  [ "${perms}" = '{"contents":"read","packages":"write"}' ] ||
    [ "${perms}" = '{"packages":"write","contents":"read"}' ] ||
    echo "permissions are ${perms}, want exactly contents: read, packages: write"
}

pub_needs_errors() {
  local j b needs builds
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  needs="$(pub_needs_of "$1" "${j}")"
  builds="$(vs_build_worker_jobs "$1")"
  [ -n "${builds}" ] || { echo "no build-worker job"; return; }
  for b in ${builds}; do
    grep -qx "${b}" <<<"${needs}" || echo "${j} does not need ${b}"
  done
}

pub_gate_errors() {
  local j needs
  j="$(pub_job "$1")" || { echo "${j}"; return; }
  needs="$(pub_needs_of "$1" gate)"
  ! grep -qx "${j}" <<<"${needs}" || echo "gate needs ${j}: PR and merge_group runs would never see it succeed"
}

pub_good_wf() {
  local f="${BATS_TEST_TMPDIR}/good.yaml"
  cat >"${f}" <<'EOF'
on:
  push:
    tags: ['v*']
  pull_request:
  merge_group:
jobs:
  build:
    strategy:
      matrix:
        module: [confidence_gate]
    permissions:
      contents: read
    uses: ycpss91255-lab/base/.github/workflows/build-worker.yaml@v1
    with:
      image_name: ${{ matrix.module }}
      context_path: modules/${{ matrix.module }}
  publish:
    needs: build
    if: github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')
    strategy:
      matrix:
        module: [confidence_gate]
    permissions:
      contents: read
      packages: write
    uses: ycpss91255-lab/base/.github/workflows/publish-worker.yaml@v1
    with:
      image_name: ${{ matrix.module }}
      context_path: modules/${{ matrix.module }}
      target: runtime
      platforms: linux/amd64,linux/arm64
  gate:
    if: always()
    needs: [build]
    runs-on: ubuntu-latest
    steps:
      - run: true
EOF
  echo "${f}"
}

pub_bad_wf() {
  local f="${BATS_TEST_TMPDIR}/bad.yaml"
  yq "$1" "$(pub_good_wf)" >"${f}"
  echo "${f}"
}

pub_expect_caught() {
  local fn="$1" f="$2" errs
  errs="$("${fn}" "${f}")"
  echo "${fn}: ${errs:-<nothing caught>}"
  [ -n "${errs}" ]
}

@test "main.yaml: exactly one job calls base's publish-worker" {
  run pub_job "${MAIN_WF}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "main.yaml: publish job runs only on push of refs/tags/v* (rc included), never on PR, merge_group, main or dispatch" {
  run pub_trigger_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "main.yaml: publish job names the image matrix.module over the build job's modules and context" {
  run pub_image_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "main.yaml: publish job pushes the runtime target for linux/amd64 and linux/arm64" {
  run pub_target_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "main.yaml: publish-worker is pinned to the same base version as build-worker" {
  run pub_pin_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "main.yaml: publish job permissions are exactly contents: read and packages: write" {
  run pub_permission_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "main.yaml: publish job needs every build-worker job" {
  run pub_needs_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "main.yaml: gate does not need the publish job" {
  run pub_gate_errors "${MAIN_WF}"
  echo "${output}"
  [ -z "${output}" ]
}

@test "checker: a correct temporary workflow passes every publish check" {
  local f fn errs all=""
  f="$(pub_good_wf)"
  for fn in pub_trigger_errors pub_image_errors pub_target_errors pub_pin_errors pub_permission_errors pub_needs_errors pub_gate_errors; do
    errs="$("${fn}" "${f}")"
    [ -z "${errs}" ] || all+="${fn}: ${errs}"$'\n'
  done
  [ -z "${all}" ] || vs_fail "${all}"
}

@test "checker catches: no publish-worker job" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf 'del(.jobs.publish)')"
}

@test "checker catches: two publish-worker jobs" {
  run pub_job "$(pub_bad_wf '.jobs.publish2 = .jobs.publish')"
  echo "${output}"
  [ "${status}" -ne 0 ]
}

@test "checker catches: publish job without if" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf 'del(.jobs.publish.if)')"
}

@test "checker catches: publish on any tag (not only v*)" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf ".jobs.publish.if = \"startsWith(github.ref, 'refs/tags/')\"")"
}

@test "checker catches: publish also on push to main" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf ".jobs.publish.if = \"github.event_name == 'push'\"")"
}

@test "checker catches: publish on any ref named v* (branches too)" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf ".jobs.publish.if = \"github.event_name == 'push' && startsWith(github.ref_name, 'v')\"")"
}

@test "checker catches: publish on non-rc tags only" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf ".jobs.publish.if = \"startsWith(github.ref, 'refs/tags/v') && !contains(github.ref, '-rc')\"")"
}

@test "checker catches: publish when the event is not a PR (merge_group leaks)" {
  pub_expect_caught pub_trigger_errors "$(pub_bad_wf ".jobs.publish.if = \"github.event_name != 'pull_request'\"")"
}

@test "checker catches: image_name fixed instead of matrix.module" {
  pub_expect_caught pub_image_errors "$(pub_bad_wf '.jobs.publish.with.image_name = "vision_segmentation"')"
}

@test "checker catches: registry other than ghcr.io" {
  pub_expect_caught pub_image_errors "$(pub_bad_wf '.jobs.publish.with.registry = "docker.io"')"
}

@test "checker catches: publish matrix.module differs from the build job" {
  pub_expect_caught pub_image_errors "$(pub_bad_wf '.jobs.publish.strategy.matrix.module = ["other"]')"
}

@test "checker catches: publish context_path differs from the build job" {
  pub_expect_caught pub_image_errors "$(pub_bad_wf 'del(.jobs.publish.with.context_path)')"
}

@test "checker catches: target left at the worker default (devel)" {
  pub_expect_caught pub_target_errors "$(pub_bad_wf 'del(.jobs.publish.with.target)')"
}

@test "checker catches: amd64 only" {
  pub_expect_caught pub_target_errors "$(pub_bad_wf '.jobs.publish.with.platforms = "linux/amd64"')"
}

@test "checker catches: publish-worker pinned at another base version" {
  pub_expect_caught pub_pin_errors "$(pub_bad_wf '.jobs.publish.uses = "ycpss91255-lab/base/.github/workflows/publish-worker.yaml@v0"')"
}

@test "checker catches: permissions missing packages: write" {
  pub_expect_caught pub_permission_errors "$(pub_bad_wf 'del(.jobs.publish.permissions.packages)')"
}

@test "checker catches: permissions with an extra write" {
  pub_expect_caught pub_permission_errors "$(pub_bad_wf '.jobs.publish.permissions.contents = "write"')"
}

@test "checker catches: permissions with an extra scope" {
  pub_expect_caught pub_permission_errors "$(pub_bad_wf '.jobs.publish.permissions."id-token" = "write"')"
}

@test "checker catches: publish without needs on the build job" {
  pub_expect_caught pub_needs_errors "$(pub_bad_wf 'del(.jobs.publish.needs)')"
}

@test "checker catches: gate needs the publish job" {
  pub_expect_caught pub_gate_errors "$(pub_bad_wf '.jobs.gate.needs = ["build", "publish"]')"
}
