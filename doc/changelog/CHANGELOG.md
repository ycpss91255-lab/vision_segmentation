# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Rust confidence gate core (`core/`, crate `confidence_gate_core`, no ROS dependency): confidence threshold, selection mode (all / best / top N), COCO RLE and bbox per kept instance, typed `MaskError` / `ConfigError` (#21). See `core/README.md`.
- Docker dev image `docker/Dockerfile.dev` (rust + clippy + rustfmt) and `justfile` (`just test`, `just lint`, `just test-repo`); all builds and tests run in Docker.
- CI `gate` job (`.github/workflows/main.yaml`): runs `just test`, `just lint` and `just test-repo` on push to `main`, `v*` tags, pull requests, merge queue and manual dispatch.
- Repo layout test `tests/repo_layout_test.sh` (#19).

### Changed

- Repo renamed from `vision_manager` to `vision_segmentation`; scope narrowed to the segmentation-domain pool, first version confidence gate only (ycpss91255-lab/vision_system#1 D19, D36) (#19).
- README and translations (zh-TW / zh-CN / ja) rewritten for the new scope.

### Removed

- `sam_manager` Python package (`src/sam_manager`: request validator, prompt store, backend interface and mock backend, error handler, Python confidence gate, FastAPI and Python API adapters, and their pytest suite) — replaced by the Rust confidence gate core. Scheduling, backend selection and calls, and request validation moved out of this repo (`pipeline_scheduler`, the backend repos, per-module validation) (#19, #21).
- `sam_manager_msgs` ROS 2 interface package (`SegmentFromReference.srv`, `MaskRLE.msg`) — interfaces now live in `vision_interfaces` (D23) (#19).
- Old colcon / pytest CI `build` job (`ros:humble-ros-base` container) — replaced by the Rust `gate` job (#19).
- ADRs 0001–0004 (`docs/adr/`) and `doc/test/TEST.md`, which described the Python implementation (#19).
