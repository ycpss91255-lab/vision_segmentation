# vision_segmentation

**[English](README.md)** | **[繁體中文](doc/README.zh-TW.md)** | **[简体中文](doc/README.zh-CN.md)** | **[日本語](doc/README.ja.md)**

The segmentation-domain pool of the vision system: small, segmentation-specific modules that sit around the model backends. Model backends (e.g. `seggpt-rs`) live in their own repos and containers; wiring between modules and backends is done by `pipeline_scheduler`.

The first version contains a single module: the **confidence gate** (ycpss91255-lab/vision_system#1 D36). There is no prompt store in the first version — requests carry the example image and mask straight to the backend.

## Confidence gate

Position in the pipeline: directly **after the segmentation backend** (`seggpt-rs`).

- Input: a `SegmentationResult` from the backend — a list of instances, each with `instance_id`, `confidence` and a binary `mask`.
- Output: a filtered `SegmentationResult` — instances below the confidence threshold are dropped, the selection mode (all / best one / top N) is applied, and every kept instance gets a freshly computed `rle` (COCO RLE) and `bbox`.

The ROS 2 node `confidence_gate` (package `confidence_gate_ros`) subscribes `~/input/segmentation` and publishes `~/output/gated`. It is always directed by `pipeline_scheduler` through `pipeline_scheduler_step` (v0.2.0-rc2; no standalone mode): ONCE gates the input with the command's `request_id` and reports DONE, CONTINUOUS gates every input from start to stop, and a Wiring announcement can move both ports. Masks must be `mono8`; an instance with an invalid mask is skipped (warning logged, listed in the ONCE DONE detail as `skipped: instance <id>: <reason>`) and the rest are gated as usual. Parameters and defaults: [modules/confidence_gate/config/confidence_gate.param.yaml](modules/confidence_gate/config/confidence_gate.param.yaml) (`processing.confidence_threshold` 0.0, `processing.selection` `all`, `processing.top_n` 1; `scheduler.*` for the scheduler).

Behaviour, parameters, RLE format and errors are described in [modules/confidence_gate/core/README.md](modules/confidence_gate/core/README.md).

## Status

| Part | State |
|---|---|
| Pure-Rust core (`modules/confidence_gate/core/`, no ROS dependency) | done — see [modules/confidence_gate/core/README.md](modules/confidence_gate/core/README.md) |
| ROS 2 node, parameter file + schema, `module.toml` (`modules/confidence_gate/`) | done |
| Scheduler integration (`pipeline_scheduler_step` v0.2.0-rc2) | done |

## Development

All builds and tests run inside Docker (modules use the shared image `ros_node-rs:main-rust-base`); nothing is installed on the host. Requires `docker` and `just`. The node follows the ros_node-rs template v0.1.0-rc3. The runtime image uses `RUNTIME_IMAGE=ros:humble-ros-core`. Its entrypoint loads the `vision_interfaces`, `pipeline_scheduler` and `confidence_gate` install trees in that order. Node specs run their container with a private IPC namespace (`--ipc private`), so they do not share the host's `/dev/shm`.

```bash
just test       # repo specs (test/bats/repo), then each module's cargo test
just lint       # each module: cargo fmt --check, cargo clippy -D warnings
```

CI runs the same two commands in the `gate` job.

`gate` is the only required check of the `main` ruleset, and the merge queue waits for it too. The name comes from `.github/required-checks`; to rename it, change both that file and the workflow, since the tests compare the two.

`just e2e` builds the confidence_gate runtime image and runs two ONCE requests in an isolated container using synthetic data from `example/`. It checks filtering, RLE, bounding boxes and status transitions, including failure without output when the scheduler skips segmentation. It compares results with `example/expected.json` (absolute float tolerance `1e-6`, exact otherwise) and prints `E2E PASS` or `E2E FAIL` (nonzero exit). Set `E2E_EXPECTED` to use another reference file or `E2E_ACTUAL` to compare saved JSON without starting the node.

## License

Apache-2.0. See [LICENSE](LICENSE).
