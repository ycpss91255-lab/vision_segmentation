#!/usr/bin/env bats

setup() {
  load test_helper
}

ml_clippy_runs() {
  python3 -I - "$1" <<'PY'
import re
import sys

text = sys.argv[1].replace("\\\n", " ")
parts = re.split(r"(&&|\|\||;|\||\n|'|\")", text)
found = 0
for i in range(0, len(parts), 2):
    seg = parts[i].strip()
    if not re.match(r"cargo\s+clippy(\s|$)", seg):
        continue
    found += 1
    nxt = parts[i + 1] if i + 1 < len(parts) else ""
    words = seg.split()
    deny = False
    if "--" in words:
        rest = words[words.index("--") + 1:]
        for k, w in enumerate(rest):
            if w in ("-Dwarnings", "--deny=warnings"):
                deny = True
            if w in ("-D", "--deny") and k + 1 < len(rest) and rest[k + 1] == "warnings":
                deny = True
    if not deny:
        print(f"no_deny: {seg}")
    elif nxt == "||":
        print(f"masked: {seg}")
    else:
        print(f"ok: {seg}")
if not found:
    print("missing: no cargo clippy")
PY
}

ml_check_lint() {
  local jf="$1" dry runs
  shift
  dry="$(just --justfile "${jf}" --working-directory "$(dirname "${jf}")" --dry-run "$@" lint 2>&1)" \
    || vs_fail "${jf}: just --dry-run lint 失敗：${dry}" || return 1
  runs="$(ml_clippy_runs "${dry}")"
  echo "${runs}"
  grep -q '^ok: ' <<<"${runs}" || vs_fail "${jf}: lint recipe 沒有跑帶 -D warnings 且不被遮蔽的 cargo clippy" || return 1
  if grep -v '^ok: ' <<<"${runs}"; then
    vs_fail "${jf}: lint recipe 有不合格的 cargo clippy"
    return 1
  fi
}

ml_justfile() {
  local d="${BATS_TEST_TMPDIR}/$1"
  mkdir -p "${d}"
  printf '%s\n' "lint:" >"${d}/justfile"
  shift
  printf '    %s\n' "$@" >>"${d}/justfile"
  echo "${d}/justfile"
}

@test "每個 modules/*/justfile 的 lint recipe 都跑 cargo clippy 並帶 -D warnings（just --dry-run lint）" {
  local n=0 jf
  for jf in "${VS_SRC}"/modules/*/justfile; do
    [ -f "${jf}" ] || continue
    ml_check_lint "${jf}" git_tag=dry-run
    n=$((n + 1))
  done
  [ "${n}" -gt 0 ] || vs_fail "沒有 modules/*/justfile"
}

@test "根 justfile 的 lint recipe 對每個 modules/*/justfile 執行 just lint" {
  run just --justfile "${VS_SRC}/justfile" --working-directory "${VS_SRC}" --dry-run lint
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -Fq 'for j in modules/*/justfile; do' <<<"${output}"
  grep -Eq 'just --justfile "\$j" --working-directory "\$\(dirname "\$j"\)" lint( |$)' <<<"${output}"
}

@test "clippy 檢查接受帶 -D warnings 的 cargo clippy" {
  local jf
  jf="$(ml_justfile ok_bash_c \
    "docker run --rm img bash -c 'source /x && cargo fmt --all --check && cargo clippy --workspace --all-targets --locked -- -D warnings'")"
  run ml_check_lint "${jf}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  jf="$(ml_justfile ok_joined 'cargo clippy --workspace -- -Dwarnings')"
  run ml_check_lint "${jf}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "clippy 檢查拒絕不合格的 lint recipe" {
  local name jf
  declare -A cases=(
    [no_clippy]="docker run --rm img bash -c 'cargo fmt --all --check'"
    [no_deny]="docker run --rm img bash -c 'cargo fmt --all --check && cargo clippy --workspace --all-targets --locked'"
    [deny_before_dashdash]='cargo clippy -D warnings --workspace'
    [deny_on_other_cmd]='cargo clippy --workspace && cargo build -- -D warnings'
    [masked]="docker run --rm img bash -c 'cargo clippy --workspace -- -D warnings || true'"
    [echo_only]='echo cargo clippy -- -D warnings'
  )
  for name in "${!cases[@]}"; do
    jf="$(ml_justfile "${name}" "${cases[${name}]}")"
    run ml_check_lint "${jf}"
    echo "${name}: ${output}"
    [ "${status}" -ne 0 ] || vs_fail "${name}: 被接受"
  done
}

@test "clippy 檢查拒絕一個合格、一個不合格的 cargo clippy" {
  local jf
  jf="$(ml_justfile mixed \
    'cargo clippy --workspace -- -D warnings' \
    'cargo clippy --all-targets')"
  run ml_check_lint "${jf}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -q '^no_deny: ' <<<"${output}"
}
