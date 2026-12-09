# All builds and tests run inside Docker (workspace rules). CARGO_HOME and
# target/ stay inside the repo (both gitignored).
dev_image := "vision_segmentation-dev"
docker_run := "docker run --rm -u $(id -u):$(id -g) -v \"" + justfile_directory() + "\":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home " + dev_image

# Build the dev image (rust + clippy + rustfmt)
image:
    docker build -q -t {{dev_image}} -f docker/Dockerfile.dev docker

# Run every crate's tests in the container
test *args: image
    {{docker_run}} cargo test --workspace {{args}}

# Formatting and clippy (warnings are errors) in the container
lint: image
    {{docker_run}} cargo fmt --all -- --check
    {{docker_run}} cargo clippy --workspace --all-targets -- -D warnings

# Repo structure test (#19: no sam_manager/Python, Rust `gate` CI) in the container
test-repo: image
    {{docker_run}} bash tests/repo_layout_test.sh /ws

# CI workflow checks (gate.yaml) in the container
test-ci: image
    {{docker_run}} bash tests/ci_gate_test.sh /ws
