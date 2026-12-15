git_tag := shell('sh "$1" "$2"', justfile_directory() / "script/image_tag.sh", justfile_directory())
spec_image := "vision_segmentation-spec" + if git_tag == "" { "" } else { ":" + git_tag }
test_tools_image := "ghcr.io/ycpss91255-lab/test-tools:" + trim(read(justfile_directory() / ".base/.version"))

spec-image:
    docker build -q -t {{spec_image}} --build-arg TEST_TOOLS_IMAGE={{test_tools_image}} -f test/docker/Dockerfile.spec test/docker

[positional-arguments]
test *args: spec-image
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    git_args=()
    if gd=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
        git_args=(-v "$gd:$gd:ro" -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/src)
    fi
    docker run --rm -u "$(id -u):$(id -g)" -v "{{justfile_directory()}}:/src:ro" -e VS_SRC=/src \
        "${git_args[@]}" {{spec_image}} bats --print-output-on-failure "$@" /src/test/bats/repo || rc=$?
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

e2e:
    #!/usr/bin/env bash
    set -euo pipefail
    ok=0
    trap 'if (( ok )); then echo "E2E PASS"; else echo "E2E FAIL"; fi' EXIT
    expected="${E2E_EXPECTED:-example/expected.json}"
    if [[ -n "${E2E_ACTUAL:-}" && -f /.dockerenv ]]; then
        sh script/e2e/compare.sh "$expected" "$E2E_ACTUAL"
        ok=1
        exit
    fi
    args=(--rm --network none --ipc private -u "$(id -u):$(id -g)" -e HOME=/tmp
          -v "$PWD/script/e2e:/e2e:ro" -v "$PWD/example:/example:ro" -w /
          --mount "type=bind,src=$(realpath "$expected"),dst=/expected.json,readonly")
    if [[ -n "${E2E_ACTUAL:-}" ]]; then
        just spec-image >/dev/null
        docker run "${args[@]}" --mount "type=bind,src=$(realpath "$E2E_ACTUAL"),dst=/actual.json,readonly" \
            {{spec_image}} sh /e2e/compare.sh /expected.json /actual.json
    else
        image="vision_segmentation-confidence_gate:runtime{{if git_tag == "" { "" } else { "-" + git_tag }}}"
        docker build -q --target runtime --build-arg TEST_TOOLS_IMAGE={{test_tools_image}} -t "$image" modules/confidence_gate >/dev/null
        docker run "${args[@]}" -e ROS_DOMAIN_ID=201 -e ROS_LOCALHOST_ONLY=1 "$image" bash /e2e/run.sh
    fi
    ok=1
