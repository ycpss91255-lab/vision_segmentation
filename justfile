# All builds and tests run inside Docker (workspace rules). CARGO_HOME and
# target/ stay inside the repo (both gitignored).
dev_image := "vision_segmentation-dev"
docker_run := "docker run --rm -u $(id -u):$(id -g) -v \"" + justfile_directory() + "\":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home " + dev_image

# Build the dev image (rust + clippy + rustfmt)
image:
    docker build -q -t {{dev_image}} -f docker/Dockerfile.dev docker

# Spec image for test/bats/repo: test-tools of the .base version + PyYAML/jsonschema.
spec_image := "vision_segmentation-spec"
test_tools_image := "ghcr.io/ycpss91255-lab/test-tools:" + trim(read(justfile_directory() / ".base/.version"))

# Build the spec image
spec-image:
    docker build -q -t {{spec_image}} --build-arg TEST_TOOLS_IMAGE={{test_tools_image}} -f test/docker/Dockerfile.spec test/docker

# Repo specs (test/bats/repo, in the spec image with the repo mounted
# read-only), then each module's own `just test`. Extra args go to bats,
# e.g. `just test --filter schema`.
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

# Each module's own `just lint` (fmt --check + clippy -D warnings, in Docker)
lint:
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    for j in modules/*/justfile; do
        [ -f "$j" ] || continue
        echo "== $(dirname "$j"): just lint"
        just --justfile "$j" --working-directory "$(dirname "$j")" lint || rc=$?
    done
    exit "$rc"

# Old repo structure test, ported to test/bats/repo; kept until the CI round
# because gate.yaml still runs it
test-repo: image
    {{docker_run}} bash tests/repo_layout_test.sh /ws

# CI workflow checks (gate.yaml) in the container
test-ci: image
    {{docker_run}} bash tests/ci_gate_test.sh /ws
