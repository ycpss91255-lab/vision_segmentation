# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Rust confidence gate core (`modules/confidence_gate/core/`, crate `confidence_gate_core`, no ROS dependency): confidence threshold, selection mode (all / best / top N), COCO RLE and bbox per kept instance, typed `MaskError` / `ConfigError` (#21). See `modules/confidence_gate/core/README.md`.
- Pool layout: one complete node per `modules/<name>/` (#21). Module `confidence_gate`: ROS 2 node `confidence_gate` (crate `confidence_gate_ros`, rclrs) subscribing `~/input/segmentation` and publishing `~/output/gated` (`vision_interfaces/msg/SegmentationResult`, v0.1.0); parameter file `config/confidence_gate.param.yaml` (`processing.confidence_threshold` 0.0, `processing.selection` `all`, `processing.top_n` 1) with JSON Schema, launch file, `module.toml`, Dockerfile FROM `ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base`.
- Scheduler integration of `confidence_gate` through `pipeline_scheduler_step` v0.1.1 (#21): always directed by the scheduler (no standalone mode); ONCE pairs the input by `header.request_id` and reports DONE, CONTINUOUS gates every input between start and stop, Wiring announcements move the ports; parameters `scheduler.node`, `scheduler.step`, `scheduler.wiring.enabled`, `scheduler.input_buffer` in the parameter file and schema. An instance whose mask is not valid `mono8` is skipped (warning logged, listed in the DONE detail as `skipped: instance <id>: <reason>`); the other instances are gated as usual.
- `.base` subtree (v0.43.0-rc9) and root `setup.toml`.
- CI `.github/workflows/main.yaml`: base build-worker per module (amd64 + arm64) and the single required check `gate` (`just test`, `just lint`) on push to `main`, `v*` tags, pull requests, merge queue and manual dispatch (#21).
- `justfile` (`just test`: repo specs `test/bats/repo`, then each module's cargo test and node specs; `just lint`: `script/lint/param_no_default.sh`, then each module's fmt + clippy) and lints `script/lint/param_schema.sh`, `script/lint/param_no_default.sh`; everything runs in Docker (#21).

### Changed

- Repo renamed from `vision_manager` to `vision_segmentation`; scope narrowed to the segmentation-domain pool, first version confidence gate only (ycpss91255-lab/vision_system#1 D19, D36) (#19).
- README and translations (zh-TW / zh-CN / ja) rewritten for the new scope.
- `pipeline_scheduler_step` and the `pipeline_scheduler_msgs` built in the Dockerfile pinned to v0.2.0-rc1 (was v0.1.1) (#39). Behaviour of `confidence_gate` unchanged: when the scheduler marks `segmentation` as skipped in a ONCE command, the input is not waited for and the step reports FAILED with no output, as when the input does not arrive.

### Removed

- `sam_manager` Python package (`src/sam_manager`: request validator, prompt store, backend interface and mock backend, error handler, Python confidence gate, FastAPI and Python API adapters, and their pytest suite) — replaced by the Rust confidence gate core. Scheduling, backend selection and calls, and request validation moved out of this repo (`pipeline_scheduler`, the backend repos, per-module validation) (#19, #21).
- `sam_manager_msgs` ROS 2 interface package (`SegmentFromReference.srv`, `MaskRLE.msg`) — interfaces now live in `vision_interfaces` (D23) (#19).
- Old colcon / pytest CI `build` job (`ros:humble-ros-base` container) — replaced by the `gate` check of `main.yaml` (#19, #21).
- ADRs 0001–0004 (`docs/adr/`) and `doc/test/TEST.md`, which described the Python implementation (#19).
