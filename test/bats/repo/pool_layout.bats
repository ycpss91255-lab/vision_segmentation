#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "root has .base subtree with a version" {
  [ -s "${VS_SRC}/.base/.version" ] || vs_fail "missing .base/.version"
}

@test "root has setup.toml" {
  [ -f "${VS_SRC}/setup.toml" ] || vs_fail "missing setup.toml"
}

@test "root has a justfile" {
  [ -f "${VS_SRC}/justfile" ] || vs_fail "missing justfile"
}

@test "root justfile has a lint recipe" {
  run just --justfile "${VS_SRC}/justfile" --working-directory "${VS_SRC}" --summary
  echo "${output}"
  [ "${status}" -eq 0 ]
  tr ' ' '\n' <<<"${output}" | grep -qx lint
}

@test "root no longer has core/ (moved into the module)" {
  [ ! -e "${VS_SRC}/core" ] || vs_fail "core/ still at the repo root"
}

@test "root has no Cargo.toml / Cargo.lock (Rust workspace lives in the module)" {
  [ ! -e "${VS_SRC}/Cargo.toml" ] || vs_fail "Cargo.toml still at the repo root"
  [ ! -e "${VS_SRC}/Cargo.lock" ] || vs_fail "Cargo.lock still at the repo root"
}

@test "modules/confidence_gate/ exists" {
  [ -d "${MOD}" ] || vs_fail "missing modules/confidence_gate/"
}

@test "module has core/ crate (moved core: sources, tests, README)" {
  for f in core/Cargo.toml core/src/lib.rs core/README.md; do
    [ -f "${MOD}/${f}" ] || vs_fail "missing modules/confidence_gate/${f}"
  done
  [ -n "$(find "${MOD}/core/tests" -name '*.rs' 2>/dev/null)" ] ||
    vs_fail "modules/confidence_gate/core/tests/ has no *.rs"
}

@test "module has ros/ crate" {
  [ -f "${MOD}/ros/Cargo.toml" ] || vs_fail "missing modules/confidence_gate/ros/Cargo.toml"
}

@test "module has config/confidence_gate.param.yaml" {
  [ -f "${MOD}/config/confidence_gate.param.yaml" ] || vs_fail "missing param file"
}

@test "module has schema/confidence_gate.schema.json" {
  [ -f "${MOD}/schema/confidence_gate.schema.json" ] || vs_fail "missing schema"
}

@test "module has launch/confidence_gate.launch.xml (well-formed XML)" {
  local f="${MOD}/launch/confidence_gate.launch.xml"
  [ -f "${f}" ] || vs_fail "missing launch file"
  run python3 -I -c 'import sys, xml.etree.ElementTree as E; E.parse(sys.argv[1])' "${f}"
  [ "${status}" -eq 0 ] || vs_fail "launch file is not well-formed XML: ${output}"
}

@test "module has module.toml, Dockerfile and justfile" {
  for f in module.toml Dockerfile justfile; do
    [ -f "${MOD}/${f}" ] || vs_fail "missing modules/confidence_gate/${f}"
  done
}

@test "module has its own Cargo workspace with core and ros as members" {
  local ws="${MOD}/Cargo.toml"
  [ -f "${ws}" ] || vs_fail "missing modules/confidence_gate/Cargo.toml"
  run vs_toml "${ws}" 'sorted(d["workspace"]["members"])'
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "['core', 'ros']" ]
}

@test "core crate is named confidence_gate_core" {
  run vs_toml "${MOD}/core/Cargo.toml" 'd["package"]["name"]'
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "confidence_gate_core" ]
}

@test "ros crate is named confidence_gate_ros" {
  run vs_toml "${MOD}/ros/Cargo.toml" 'd["package"]["name"]'
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "confidence_gate_ros" ]
}

@test "no template crate names node_{core,ros} in the repo (outside .base)" {
  local template_prefix=node hits names
  hits=$(vs_prune_find -type f -print0 |
    xargs -0 grep -nE "${template_prefix}_core|${template_prefix}_ros" 2>/dev/null | head -20)
  names=$(vs_prune_find \( -name "*${template_prefix}_core*" -o -name "*${template_prefix}_ros*" \) -print | head -20)
  [ -z "${hits}${names}" ] || vs_fail "found:" $'\n'"${hits}"$'\n'"${names}"
}

@test "module Dockerfile FROM is the shared image ros_node-rs:main-rust-base" {
  local df="${MOD}/Dockerfile"
  [ -f "${df}" ] || vs_fail "missing modules/confidence_gate/Dockerfile"
  local base var
  base=$(awk 'toupper($1)=="FROM"{for(i=2;i<=NF;i++) if($i !~ /^--/){print $i; exit}}' "${df}")
  if [[ "${base}" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]]; then
    var="${BASH_REMATCH[1]}"
    base=$(sed -nE "s/^[[:space:]]*ARG[[:space:]]+${var}=\"?([^\"[:space:]]+)\"?.*/\1/p" "${df}" | head -1)
  fi
  echo "first FROM resolves to: ${base}"
  [ "${base}" = "${SHARED_IMAGE}" ]
}

pl_image_rules() {
  python3 -I - "$1" "$2" <<'PY'
import sys, tomllib
def rules(p):
    with open(p, "rb") as f:
        return [r.get("rule") for r in tomllib.load(f).get("image", {}).get("rules", [])]
got, dist = rules(sys.argv[1]), rules(sys.argv[2])
want = ["@basename"] + [r for r in dist if r != "@basename"]
errs = []
if not got or got[0] != "@basename":
    errs.append(f"first [[image.rules]] is {got[:1]}, want @basename")
strs = [r for r in got if str(r).startswith("string:")]
if strs:
    errs.append(f"string: rules present: {strs}")
if got != want:
    errs.append(f"rule order {got}, want {want}")
print("\n".join(errs))
sys.exit(1 if errs else 0)
PY
}

pl_rules_fixture() {
  local f="${BATS_TEST_TMPDIR}/setup.toml" r
  : >"${f}"
  for r in "$@"; do
    printf '[[image.rules]]\nrule = "%s"\n\n' "${r}" >>"${f}"
  done
  echo "${f}"
}

@test "root setup.toml image rules: @basename first, no string:, rest in .base/dist order" {
  run pl_image_rules "${VS_SRC}/setup.toml" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "image rules check accepts @basename then the .base/dist order" {
  run pl_image_rules "$(pl_rules_fixture @basename prefix:docker_ suffix:_ws)" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "image rules check rejects a string: rule first" {
  run pl_image_rules "$(pl_rules_fixture string:vision_segmentation prefix:docker_ suffix:_ws @basename)" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"want @basename"* ]]
  [[ "${output}" == *"string: rules present"* ]]
}

@test "image rules check rejects a string: rule after @basename" {
  run pl_image_rules "$(pl_rules_fixture @basename prefix:docker_ suffix:_ws string:vision_segmentation)" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"string: rules present"* ]]
}

@test "image rules check rejects the .base/dist order with @basename last" {
  run pl_image_rules "$(pl_rules_fixture prefix:docker_ suffix:_ws @basename)" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"want @basename"* ]]
}

@test "image rules check rejects rules out of .base/dist order" {
  run pl_image_rules "$(pl_rules_fixture @basename suffix:_ws prefix:docker_)" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"rule order"* ]]
}

@test "image rules check rejects a missing .base/dist rule" {
  run pl_image_rules "$(pl_rules_fixture @basename prefix:docker_)" "${VS_SRC}/.base/dist/setup.toml"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"rule order"* ]]
}
