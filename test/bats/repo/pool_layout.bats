#!/usr/bin/env bats
# #21 pool repo layout (coordinator decision, plan A): one .base at the root,
# every module under modules/<name>/ is a complete node with its own Cargo
# workspace. Crate and ROS package names are unique system-wide, so the
# template's generic crate names must not appear.

setup() {
  load test_helper
}

# --- root ---------------------------------------------------------------------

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

# --- modules/confidence_gate ------------------------------------------------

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

# --- crate names ----------------------------------------------------------------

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
  # Built from parts so this spec file does not match itself.
  local n=node hits names
  hits=$(vs_prune_find -type f -print0 |
    xargs -0 grep -nE "${n}_core|${n}_ros" 2>/dev/null | head -20)
  names=$(vs_prune_find \( -name "*${n}_core*" -o -name "*${n}_ros*" \) -print | head -20)
  [ -z "${hits}${names}" ] || vs_fail "found:" $'\n'"${hits}"$'\n'"${names}"
}

# --- module Dockerfile ----------------------------------------------------------

@test "module Dockerfile FROM is the shared image ros_node-rs:main-rust-base" {
  local df="${MOD}/Dockerfile"
  [ -f "${df}" ] || vs_fail "missing modules/confidence_gate/Dockerfile"
  # First FROM; a ${VAR} / $VAR base resolves through its ARG default.
  local base var
  base=$(awk 'toupper($1)=="FROM"{for(i=2;i<=NF;i++) if($i !~ /^--/){print $i; exit}}' "${df}")
  if [[ "${base}" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]]; then
    var="${BASH_REMATCH[1]}"
    base=$(sed -nE "s/^[[:space:]]*ARG[[:space:]]+${var}=\"?([^\"[:space:]]+)\"?.*/\1/p" "${df}" | head -1)
  fi
  echo "first FROM resolves to: ${base}"
  [ "${base}" = "${SHARED_IMAGE}" ]
}
