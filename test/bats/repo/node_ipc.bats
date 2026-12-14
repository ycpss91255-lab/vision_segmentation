#!/usr/bin/env bats

setup() {
  load test_helper
}

ni_docker_runs() {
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
    except ValueError as e:
        print(f"PARSE_ERROR {e}: {line}")
        sys.exit(2)
    i = 0
    while i < len(tokens):
        if tokens[i] == "docker" and i + 1 < len(tokens) and tokens[i + 1] == "run":
            j = i + 2
            seg = []
            while j < len(tokens) and not set(tokens[j]) <= set(";&|"):
                seg.append(tokens[j])
                j += 1
            node = any("test/bats/node" in t for t in seg)
            ipcs = []
            k = 0
            while k < len(seg):
                t = seg[k]
                if t == "--ipc" and k + 1 < len(seg):
                    ipcs.append(seg[k + 1])
                    k += 2
                    continue
                if t.startswith("--ipc="):
                    ipcs.append(t[len("--ipc="):])
                k += 1
            print(f"{'node' if node else 'other'} ipc={','.join(ipcs) or '-'}")
            i = j
        else:
            i += 1
PY
}

ni_check_node_runs() {
  local jf="$1" dry runs
  shift
  dry="$(just --justfile "${jf}" --working-directory "$(dirname "${jf}")" --dry-run "$@" test 2>&1)" \
    || vs_fail "${jf}: just --dry-run test 失敗：${dry}" || return 1
  runs="$(ni_docker_runs "${dry}")" || vs_fail "${jf}: ${runs}" || return 1
  echo "${runs}"
  grep -q '^node ' <<<"${runs}" || vs_fail "${jf}: 沒有執行 test/bats/node 的 docker run" || return 1
  if grep -v '^node ipc=private$' <<<"${runs}" | grep '^node '; then
    vs_fail "${jf}: 執行 test/bats/node 的 docker run 沒有恰好一個 --ipc private"
    return 1
  fi
}

ni_justfile() {
  local d="${BATS_TEST_TMPDIR}/$1"
  mkdir -p "${d}"
  printf '%s\n' "test:" "    #!/usr/bin/env bash" >"${d}/justfile"
  shift
  printf '    %s\n' "$@" >>"${d}/justfile"
  echo "${d}/justfile"
}

@test "每個模組 justfile 的 node bats docker run 使用 --ipc private（just --dry-run test）" {
  local n=0 m
  for m in $(vs_modules); do
    [ -d "${VS_SRC}/modules/${m}/test/bats/node" ] || continue
    [ -f "${VS_SRC}/modules/${m}/justfile" ] || vs_fail "modules/${m}: 有 test/bats/node 但沒有 justfile"
    ni_check_node_runs "${VS_SRC}/modules/${m}/justfile" git_tag=dry-run
    n=$((n + 1))
  done
  [ "${n}" -gt 0 ] || vs_fail "沒有模組有 test/bats/node"
}

@test "ipc 檢查接受 node bats run 上的 --ipc private 與 --ipc=private" {
  local jf
  jf="$(ni_justfile ok_space \
    'docker run --rm -v "/r:/ws" img bash -c "cargo test" || rc=$?' \
    'docker run --rm -u "$(id -u):$(id -g)" --network none --ipc private \' \
    '    img bats --print-output-on-failure "$@" /ws/test/bats/node || rc=$?')"
  run ni_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  jf="$(ni_justfile ok_equals \
    'docker run --rm --ipc=private img bats /ws/m/test/bats/node')"
  run ni_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "ipc 檢查拒絕不合格的 node bats run" {
  local name jf
  declare -A cases=(
    [no_ipc]='docker run --rm -u "$(id -u):$(id -g)" img bats "$@" /ws/test/bats/node || rc=$?'
    [host_space]='docker run --rm --ipc host img bats /ws/test/bats/node'
    [host_equals]='docker run --rm --ipc=host img bats /ws/test/bats/node'
    [shareable]='docker run --rm --ipc shareable img bats /ws/test/bats/node'
    [private_then_host]='docker run --rm --ipc private --ipc host img bats /ws/test/bats/node'
    [private_after_pipe]='docker run --rm img bats /ws/test/bats/node | tee log --ipc private'
  )
  for name in "${!cases[@]}"; do
    jf="$(ni_justfile "${name}" "${cases[${name}]}")"
    run ni_check_node_runs "${jf}"
    echo "${name}: ${output}"
    [ "${status}" -ne 0 ] || vs_fail "${name}: 被接受"
  done
}

@test "ipc 檢查拒絕 --ipc private 放在另一個 docker run 上" {
  local jf
  jf="$(ni_justfile other_run \
    'docker run --rm --ipc private img bash -c "cargo test" || rc=$?' \
    'docker run --rm -u "$(id -u):$(id -g)" \' \
    '    img bats "$@" /ws/test/bats/node || rc=$?')"
  run ni_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -qF 'node ipc=-' <<<"${output}"
}
