# All builds and tests run inside Docker (workspace rules). CARGO_HOME and
# target/ stay inside the repo (both gitignored).
rust_image := "rust:1-bookworm"

# Run every crate's tests in the container
test *args:
    docker run --rm -u $(id -u):$(id -g) -v "{{justfile_directory()}}":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home {{rust_image}} cargo test --workspace {{args}}
