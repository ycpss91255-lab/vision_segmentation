# vision_segmentation

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

视觉系统的分割领域 pool：放在模型后端前后、分割专用的小模块。模型后端（例如 `seggpt-rs`）各自是独立的 repo 和容器；模块与后端之间的接线由 `pipeline_scheduler` 负责。

第一版只有一个模块：**confidence gate**（ycpss91255-lab/vision_system#1 D36）。第一版不做 prompt store，请求直接带示例图与示例 mask 传给后端。

## Confidence gate

在 pipeline 中的位置：紧接在**分割后端（`seggpt-rs`）之后**。

- 输入：后端输出的 `SegmentationResult`，是物体的列表，每个物体有 `instance_id`、`confidence` 和二值 `mask`。
- 输出：过滤后的 `SegmentationResult`：置信度低于阈值的物体被移除，再应用选择模式（全部／最高一个／前 N 个），每个保留的物体重新计算 `rle`（COCO RLE）与 `bbox`。

ROS 2 node `confidence_gate`（包 `confidence_gate_ros`）订阅 `~/input/segmentation`、发布 `~/output/gated`。mask 必须是 `mono8`；目前 mask 不合法的消息整条不发、记录 error（暂定）。参数与默认值见 [modules/confidence_gate/config/confidence_gate.param.yaml](../modules/confidence_gate/config/confidence_gate.param.yaml)（`processing.confidence_threshold` 0.0、`processing.selection` `all`、`processing.top_n` 1）。

行为、参数、RLE 格式与错误请见 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md)。

## 现状

| 部分 | 状态 |
|---|---|
| 纯 Rust 核心（`modules/confidence_gate/core/`，不依赖 ROS） | 完成，见 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) |
| ROS 2 node、参数文件与 schema、`module.toml`（`modules/confidence_gate/`） | 完成 |
| 调度器集成 | 等 ycpss91255-lab/pipeline_scheduler#2 |

## 开发

所有构建与测试都在 Docker 内执行（模块使用共享镜像 `ros_node-rs:main-rust-base`），主机上不安装任何东西。需要 `docker` 和 `just`。

```bash
just test       # repo 规格测试（test/bats/repo），再跑各模块的 cargo test
just lint       # 各模块：cargo fmt --check、cargo clippy -D warnings
```

CI 的 `gate` job 执行同样三个命令。

## 许可证

Apache-2.0，见 [LICENSE](../LICENSE)。
