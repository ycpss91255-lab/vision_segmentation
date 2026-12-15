# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `just e2e` checks confidence_gate ONCE requests with synthetic data in the runtime image, including skipped input (#49).
- `script/lint/param_schema.py` (run through `param_schema.sh`) supports `"format": "finite"`: a field marked with it fails on NaN, `.inf` and `-.inf` (ros_node-rs template v0.1.0-rc2) (#45).
- Repo specs check that every foreground `ros2` call in the bats / bash tests runs under `timeout --kill-after`, that the node specs' `docker run` uses `--ipc private`, and that each module's `lint` recipe runs `cargo clippy -- -D warnings` (#45).
- Node specs: a second SIGINT during shutdown and a `ros2 launch` Ctrl-C end the node cleanly; `wait_for_endpoints` returns within its overall limit when `ros2` hangs (#45).

### Changed

- Updated to ros_node-rs v0.1.0-rc3. The runtime entrypoint loads all three install trees on `ros:humble-ros-core`. The runtime tests check C typesupport for every ros-env package and shared libraries and symbol versions for every node ELF executable (#51).
- Node specs run their container with `--ipc private`, so they do not share the host's `/dev/shm` (#45).
- Every foreground `ros2` call in the node and runtime specs has a time limit (`timeout --kill-after`); `wait_for_endpoints` retries within a 30 s overall limit, each `ros2 node info` call bounded (#45).
- README records the ros_node-rs template version (v0.1.0-rc2) (#45).
- `pipeline_scheduler_step` and the `pipeline_scheduler_msgs` built in the Dockerfile pinned to v0.2.0-rc2 (was v0.2.0-rc1) (#46). Interface unchanged; behaviour of `confidence_gate` unchanged.

### Fixed

- `confidence_gate` now handles SIGINT and SIGTERM received before spinning starts and during subsequent spins (#51).
- Root `just test` in a git worktree: the spec container now gets the git common directory (read-only, same absolute path), so `git ls-files` works and the repo specs no longer fail with git exit code 128 (#52).
- `confidence_gate` no longer installs its signal handlers with `SA_RESETHAND`: a second SIGINT during shutdown (e.g. `ros2 launch` Ctrl-C) no longer kills the node before it cleans up; it exits 0 (#45).
- When the scheduler skips `segmentation`, the FAILED detail of `confidence_gate` reads `input 'segmentation' unavailable: skipped by scheduler or missing` instead of the misleading `missing although paired` (#42).

## [v0.1.0-rc1] - 2026-12-14

### Added

- Rust confidence gate core (`modules/confidence_gate/core/`, crate `confidence_gate_core`, no ROS dependency): confidence threshold, selection mode (all / best / top N), COCO RLE and bbox per kept instance, typed `MaskError` / `ConfigError` (#21). See `modules/confidence_gate/core/README.md`.
- Pool layout: one complete node per `modules/<name>/` (#21). Module `confidence_gate`: ROS 2 node `confidence_gate` (crate `confidence_gate_ros`, rclrs) subscribing `~/input/segmentation` and publishing `~/output/gated` (`vision_interfaces/msg/SegmentationResult`, v0.1.0); parameter file `config/confidence_gate.param.yaml` (`processing.confidence_threshold` 0.0, `processing.selection` `all`, `processing.top_n` 1) with JSON Schema, launch file, `module.toml`, Dockerfile FROM `ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base`.
- Scheduler integration of `confidence_gate` through `pipeline_scheduler_step` v0.1.1 (#21): always directed by the scheduler (no standalone mode); ONCE pairs the input by `header.request_id` and reports DONE, CONTINUOUS gates every input between start and stop, Wiring announcements move the ports; parameters `scheduler.node`, `scheduler.step`, `scheduler.wiring.enabled`, `scheduler.input_buffer` in the parameter file and schema. An instance whose mask is not valid `mono8` is skipped (warning logged, listed in the DONE detail as `skipped: instance <id>: <reason>`); the other instances are gated as usual.
- `.base` subtree (v0.43.0-rc9) and root `setup.toml`.
- CI `.github/workflows/main.yaml`: base build-worker per module (amd64 + arm64) and the single required check `gate` (`just test`, `just lint`) on push to `main`, `v*` tags, pull requests, merge queue and manual dispatch (#21).
- `justfile` (`just test`: repo specs `test/bats/repo`, then each module's cargo test and node specs; `just lint`: `script/lint/param_no_default.sh`, then each module's fmt + clippy) and lints `script/lint/param_schema.sh`, `script/lint/param_no_default.sh`; everything runs in Docker (#21).
- Runtime image for `confidence_gate` (#33): `runtime` stage on `ros:humble-ros-core` with only the release build and its install trees (no Rust toolchain, no C/C++ compilers, no module sources); `ENV CONFIDENCE_GATE_SETUP` points at the `setup.bash` that brings in every dependency; `runtime-test` stage runs `test/bats/runtime` at build time, and `just test` builds it. Module `.dockerignore`.
- Image publishing (#34): on a pushed `v*` tag (pre-releases included) CI publishes the runtime image to `ghcr.io/ycpss91255-lab/<module>` (amd64 + arm64) with base's publish-worker; no `latest` tag. Pull requests and the merge queue never publish.
- `.github/required-checks` declares `gate` as the only required check; a repo spec compares it with the workflows and the README (#20).
- Repo spec `no_comments.bats`: code outside `.base/` carries no comments (tool directives excepted) (#25).

### Changed

- Comments removed from all code outside `.base/`; explanations live in commit messages and READMEs (#25).
- Node specs run their container with `--network none`, so DDS traffic of parallel test runs on the same machine cannot cross (#28).
- Local image tags (`spec_image`, `image`, `test_image`, `runtime_test_image`) carry the sanitised branch name (short hash when detached), computed by `script/image_tag.sh`; overrides still apply; CI and release tags are unchanged (#30).
- Root `setup.toml` image rules start with `@basename` (no fixed `string:` rule), so each worktree gets its own image and compose project (#37).
- Repo renamed from `vision_manager` to `vision_segmentation`; scope narrowed to the segmentation-domain pool, first version confidence gate only (ycpss91255-lab/vision_system#1 D19, D36) (#19).
- README and translations (zh-TW / zh-CN / ja) rewritten for the new scope.
- `pipeline_scheduler_step` and the `pipeline_scheduler_msgs` built in the Dockerfile pinned to v0.2.0-rc1 (was v0.1.1) (#39). Behaviour of `confidence_gate` unchanged: when the scheduler marks `segmentation` as skipped in a ONCE command, the input is not waited for and the step reports FAILED with no output, as when the input does not arrive.

### Removed

- `sam_manager` Python package (`src/sam_manager`: request validator, prompt store, backend interface and mock backend, error handler, Python confidence gate, FastAPI and Python API adapters, and their pytest suite) — replaced by the Rust confidence gate core. Scheduling, backend selection and calls, and request validation moved out of this repo (`pipeline_scheduler`, the backend repos, per-module validation) (#19, #21).
- `sam_manager_msgs` ROS 2 interface package (`SegmentFromReference.srv`, `MaskRLE.msg`) — interfaces now live in `vision_interfaces` (D23) (#19).
- Old colcon / pytest CI `build` job (`ros:humble-ros-base` container) — replaced by the `gate` check of `main.yaml` (#19, #21).
- ADRs 0001–0004 (`docs/adr/`) and `doc/test/TEST.md`, which described the Python implementation (#19).

[Unreleased]: https://github.com/ycpss91255-lab/vision_segmentation/compare/v0.1.0-rc1...HEAD
[v0.1.0-rc1]: https://github.com/ycpss91255-lab/vision_segmentation/releases/tag/v0.1.0-rc1
