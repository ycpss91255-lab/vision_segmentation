#!/usr/bin/env bats

setup() {
  load test_helper
}

SP_WANT="v0.2.0-rc2"
SP_REPO="https://github.com/ycpss91255-lab/pipeline_scheduler"

sp_tags() {
  python3 -I - "$1" "$2" "$3" "${SP_REPO}" <<'PY'
import re
import sys
import tomllib

cargo_toml, cargo_lock, dockerfile, repo = sys.argv[1:5]

with open(cargo_toml, "rb") as f:
    dep = tomllib.load(f).get("workspace", {}).get("dependencies", {}).get("pipeline_scheduler_step", {})
print("cargo", dep.get("tag", "") if isinstance(dep, dict) and dep.get("git") == repo else "")

with open(cargo_lock, "rb") as f:
    pkgs = [p for p in tomllib.load(f).get("package", []) if p.get("name") == "pipeline_scheduler_step"]
lock = ""
if len(pkgs) == 1:
    m = re.fullmatch(r"git\+" + re.escape(repo) + r"\?tag=([^#]+)#[0-9a-f]{40}", pkgs[0].get("source", ""))
    lock = m.group(1) if m else ""
print("lock", lock)

with open(dockerfile, encoding="utf-8") as f:
    text = f.read().replace("\\\n", " ")
args = {}
clone = []
for line in text.splitlines():
    m = re.match(r"\s*ARG\s+([A-Za-z_][A-Za-z0-9_]*)=\"?([^\"\s]*)\"?\s*$", line)
    if m:
        args[m.group(1)] = m.group(2)
    if "git clone" in line and re.search(re.escape(repo) + r"(\.git)?(\s|$)", line):
        m = re.search(r"--branch\s+\"?([^\"\s]+)\"?", line)
        ref = m.group(1) if m else ""
        ref = re.sub(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", lambda v: args.get(v.group(1), ""), ref)
        clone.append(ref)
print("docker", clone[0] if len(clone) == 1 else "")
PY
}

sp_check() {
  local t cargo lock docker
  t="$(sp_tags "$1" "$2" "$3")" || return 1
  echo "${t}"
  cargo="$(awk '$1 == "cargo" {print $2}' <<<"${t}")"
  lock="$(awk '$1 == "lock" {print $2}' <<<"${t}")"
  docker="$(awk '$1 == "docker" {print $2}' <<<"${t}")"
  [ -n "${cargo}" ] || vs_fail "Cargo.toml 找不到 pipeline_scheduler_step 的 tag" || return 1
  [ -n "${docker}" ] || vs_fail "Dockerfile 找不到建置 pipeline_scheduler_msgs 的 clone tag" || return 1
  [ "${cargo}" = "${docker}" ] || vs_fail "Cargo.toml (${cargo}) 與 Dockerfile (${docker}) 釘的版本不同" || return 1
  [ "${lock}" = "${cargo}" ] || vs_fail "Cargo.lock (${lock:-無}) 與 Cargo.toml (${cargo}) 不同" || return 1
}

sp_copy() {
  local d="${BATS_TEST_TMPDIR}/$1"
  mkdir -p "${d}"
  cp "${MOD}/Cargo.toml" "${MOD}/Cargo.lock" "${MOD}/Dockerfile" "${d}/"
  echo "${d}"
}

sp_set_cargo() { sed -i -E "s|(pipeline_scheduler_step = \{[^}]*tag = \")[^\"]*|\1$2|" "$1/Cargo.toml"; }
sp_set_lock() { sed -i -E "s|(pipeline_scheduler\?tag=)[^#]*|\1$2|" "$1/Cargo.lock"; }
sp_set_docker() { sed -i -E "s|^(ARG PIPELINE_SCHEDULER_TAG=\")[^\"]*|\1$2|" "$1/Dockerfile"; }

sp_run() { run sp_check "$1/Cargo.toml" "$1/Cargo.lock" "$1/Dockerfile"; echo "${output}"; }

@test "confidence_gate: Cargo 依賴、Cargo.lock 與 Dockerfile 建置 msgs 釘的 pipeline_scheduler 版本一致" {
  sp_check "${MOD}/Cargo.toml" "${MOD}/Cargo.lock" "${MOD}/Dockerfile"
}

@test "confidence_gate: pipeline_scheduler 釘在 ${SP_WANT}（Cargo、Cargo.lock、Dockerfile 三處）" {
  run sp_tags "${MOD}/Cargo.toml" "${MOD}/Cargo.lock" "${MOD}/Dockerfile"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'cargo %s\nlock %s\ndocker %s' "${SP_WANT}" "${SP_WANT}" "${SP_WANT}")" ]
}

@test "三處改成同一個其他版本時檢查通過" {
  d="$(sp_copy same)"
  sp_set_cargo "${d}" v9.9.9
  sp_set_lock "${d}" v9.9.9
  sp_set_docker "${d}" v9.9.9
  sp_run "${d}"
  [ "${status}" -eq 0 ]
  grep -qx "cargo v9.9.9" <<<"${output}"
  grep -qx "docker v9.9.9" <<<"${output}"
}

@test "反例：只改 Cargo.toml（與 lock）時檢查失敗，指出兩邊版本" {
  d="$(sp_copy cargo_only)"
  sp_set_cargo "${d}" v9.9.9
  sp_set_lock "${d}" v9.9.9
  sp_set_docker "${d}" v8.8.8
  sp_run "${d}"
  [ "${status}" -ne 0 ]
  grep -q "v9.9.9" <<<"${output}"
  grep -q "v8.8.8" <<<"${output}"
}

@test "反例：只改 Dockerfile 時檢查失敗" {
  d="$(sp_copy docker_only)"
  sp_set_cargo "${d}" v9.9.9
  sp_set_lock "${d}" v9.9.9
  sp_set_docker "${d}" v9.9.10
  sp_run "${d}"
  [ "${status}" -ne 0 ]
}

@test "反例：Cargo.lock 沒跟著更新時檢查失敗" {
  d="$(sp_copy stale_lock)"
  sp_set_cargo "${d}" v9.9.9
  sp_set_lock "${d}" v8.8.8
  sp_set_docker "${d}" v9.9.9
  sp_run "${d}"
  [ "${status}" -ne 0 ]
  grep -q "Cargo.lock" <<<"${output}"
}

@test "反例：Dockerfile 的 clone 寫死版本、繞過 ARG 時以實際 clone 的版本比對" {
  d="$(sp_copy hardcoded)"
  sp_set_cargo "${d}" v9.9.9
  sp_set_lock "${d}" v9.9.9
  sp_set_docker "${d}" v9.9.9
  sed -i -E 's|--branch "\$\{PIPELINE_SCHEDULER_TAG\}"|--branch v8.8.8|' "${d}/Dockerfile"
  grep -q -- "--branch v8.8.8" "${d}/Dockerfile"
  sp_run "${d}"
  [ "${status}" -ne 0 ]
  grep -qx "docker v8.8.8" <<<"${output}"
}

@test "反例：Cargo.toml 找不到 pipeline_scheduler_step 時檢查失敗" {
  d="$(sp_copy no_dep)"
  sed -i '/^pipeline_scheduler_step = /d' "${d}/Cargo.toml"
  sp_run "${d}"
  [ "${status}" -ne 0 ]
  grep -q "Cargo.toml" <<<"${output}"
}

@test "反例：Dockerfile 沒有 clone pipeline_scheduler 時檢查失敗" {
  d="$(sp_copy no_clone)"
  sed -i 's|pipeline_scheduler.git|other_repo.git|' "${d}/Dockerfile"
  sp_run "${d}"
  [ "${status}" -ne 0 ]
  grep -q "Dockerfile" <<<"${output}"
}
