git_tag := shell('b=$(git symbolic-ref -q --short HEAD 2>/dev/null || git rev-parse -q --short HEAD 2>/dev/null) && printf %s "$b" | tr -c "A-Za-z0-9_.-" "-" | sed "s/^[.-]*//" | cut -c1-100 || true')
spec_image := "vision_segmentation-spec" + if git_tag == "" { "" } else { ":" + git_tag }
test_tools_image := "ghcr.io/ycpss91255-lab/test-tools:" + trim(read(justfile_directory() / ".base/.version"))

spec-image:
    docker build -q -t {{spec_image}} --build-arg TEST_TOOLS_IMAGE={{test_tools_image}} -f test/docker/Dockerfile.spec test/docker

[positional-arguments]
test *args: spec-image
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    docker run --rm -u "$(id -u):$(id -g)" -v "{{justfile_directory()}}:/src:ro" -e VS_SRC=/src \
        {{spec_image}} bats --print-output-on-failure "$@" /src/test/bats/repo || rc=$?
    for j in modules/*/justfile; do
        [ -f "$j" ] || continue
        echo "== $(dirname "$j"): just test"
        just --justfile "$j" --working-directory "$(dirname "$j")" test || rc=$?
    done
    exit "$rc"

lint: spec-image
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    dirs=()
    for m in modules/*/module.toml; do
        [ -f "$m" ] || continue
        dirs+=("/src/$(dirname "$m")/core" "/src/$(dirname "$m")/ros")
    done
    echo "== param_no_default: ${dirs[*]}"
    docker run --rm -u "$(id -u):$(id -g)" -v "{{justfile_directory()}}:/src:ro" \
        {{spec_image}} sh /src/script/lint/param_no_default.sh "${dirs[@]}" || rc=$?
    for j in modules/*/justfile; do
        [ -f "$j" ] || continue
        echo "== $(dirname "$j"): just lint"
        just --justfile "$j" --working-directory "$(dirname "$j")" lint || rc=$?
    done
    exit "$rc"
