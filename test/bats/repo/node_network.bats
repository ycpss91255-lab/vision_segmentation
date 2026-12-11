#!/usr/bin/env bats

setup() {
  load test_helper
}

nn_docker_runs() {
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
            nets = []
            k = 0
            while k < len(seg):
                t = seg[k]
                if t in ("--network", "--net") and k + 1 < len(seg):
                    nets.append(seg[k + 1])
                    k += 2
                    continue
                for p in ("--network=", "--net="):
                    if t.startswith(p):
                        nets.append(t[len(p):])
                k += 1
            print(f"{'node' if node else 'other'} network={','.join(nets) or '-'}")
            i = j
        else:
            i += 1
PY
}

nn_check_node_runs() {
  local jf="$1" dry runs
  dry="$(just --justfile "${jf}" --working-directory "$(dirname "${jf}")" --dry-run test 2>&1)" \
    || vs_fail "${jf}: just --dry-run test failed: ${dry}" || return 1
  runs="$(nn_docker_runs "${dry}")" || vs_fail "${jf}: ${runs}" || return 1
  echo "${runs}"
  grep -q '^node ' <<<"${runs}" || vs_fail "${jf}: no docker run executes test/bats/node" || return 1
  if grep -v '^node network=none$' <<<"${runs}" | grep '^node '; then
    vs_fail "${jf}: a docker run executing test/bats/node lacks exactly --network none"
    return 1
  fi
}

nn_host_hits() {
  grep -nE -- '--net(work)?(=|[[:space:]]+)host([^[:alnum:]_-]|$)' "$@"
}

nn_justfile() {
  local d="${BATS_TEST_TMPDIR}/$1"
  mkdir -p "${d}"
  printf '%s\n' "test:" "    #!/usr/bin/env bash" >"${d}/justfile"
  shift
  printf '    %s\n' "$@" >>"${d}/justfile"
  echo "${d}/justfile"
}

@test "every module justfile runs node bats in docker with --network none (just --dry-run test)" {
  local n=0 m
  for m in $(vs_modules); do
    [ -d "${VS_SRC}/modules/${m}/test/bats/node" ] || continue
    [ -f "${VS_SRC}/modules/${m}/justfile" ] || vs_fail "modules/${m}: test/bats/node exists but no justfile"
    nn_check_node_runs "${VS_SRC}/modules/${m}/justfile"
    n=$((n + 1))
  done
  [ "${n}" -gt 0 ] || vs_fail "no module has test/bats/node"
}

@test "no justfile uses --network host or --net=host" {
  local files=()
  mapfile -t files < <(vs_prune_find -type f -name justfile -print | sort)
  [ "${#files[@]}" -gt 0 ]
  if nn_host_hits "${files[@]}"; then
    vs_fail "host network found in a justfile"
  fi
}

@test "node network check accepts --network none and --network=none on the node bats run" {
  local jf
  jf="$(nn_justfile ok_space \
    'docker run --rm -v "/r:/ws" img bash -c "cargo test" || rc=$?' \
    'docker run --rm -u "$(id -u):$(id -g)" --network none \' \
    '    img bats --print-output-on-failure "$@" /ws/test/bats/node || rc=$?')"
  run nn_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  jf="$(nn_justfile ok_equals \
    'docker run --rm --network=none img bats /ws/m/test/bats/node')"
  run nn_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "node network check rejects bad node bats runs" {
  local name jf
  declare -A cases=(
    [no_network]='docker run --rm -u "$(id -u):$(id -g)" img bats "$@" /ws/test/bats/node || rc=$?'
    [host_space]='docker run --rm --network host img bats /ws/test/bats/node'
    [host_equals]='docker run --rm --net=host img bats /ws/test/bats/node'
    [bridge]='docker run --rm --network bridge img bats /ws/test/bats/node'
    [none_then_host]='docker run --rm --network none --network host img bats /ws/test/bats/node'
    [none_after_pipe]='docker run --rm img bats /ws/test/bats/node | tee log --network none'
  )
  for name in "${!cases[@]}"; do
    jf="$(nn_justfile "${name}" "${cases[${name}]}")"
    run nn_check_node_runs "${jf}"
    echo "${name}: ${output}"
    [ "${status}" -ne 0 ] || vs_fail "${name}: accepted"
  done
}

@test "node network check rejects --network none placed on another docker run" {
  local jf
  jf="$(nn_justfile other_run \
    'docker run --rm --network none img bash -c "cargo test" || rc=$?' \
    'docker run --rm -u "$(id -u):$(id -g)" \' \
    '    img bats "$@" /ws/test/bats/node || rc=$?')"
  run nn_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  grep -qF 'node network=-' <<<"${output}"
}

@test "node network check rejects a justfile with no node bats docker run" {
  local jf
  jf="$(nn_justfile no_node_run \
    'docker run --rm --network none img bash -c "cargo test"' \
    'bats /ws/test/bats/node')"
  run nn_check_node_runs "${jf}"
  echo "${output}"
  [ "${status}" -ne 0 ]
}

@test "host network scan catches --network host and --net=host and ignores none" {
  local d="${BATS_TEST_TMPDIR}/host"
  mkdir -p "${d}"
  printf '%s\n' 'x:' '    docker run --network host img true' >"${d}/a"
  printf '%s\n' 'x:' '    docker run --net=host img true' >"${d}/b"
  printf '%s\n' 'opts := "--network  host"' >"${d}/c"
  printf '%s\n' 'x:' '    docker run --network none img true' '    docker run --network hostname img true' >"${d}/ok"
  local f
  for f in a b c; do
    run nn_host_hits "${d}/${f}"
    [ "${status}" -eq 0 ] || vs_fail "${f}: not caught"
  done
  run nn_host_hits "${d}/ok"
  [ "${status}" -ne 0 ] || vs_fail "ok: false positive: ${output}"
}
