# vision_segmentation

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

视觉系统的分割领域 pool：放在模型后端前后、分割专用的小模块。模型后端（例如 `seggpt-rs`）各自是独立的 repo 和容器；模块与后端之间的接线由 `pipeline_scheduler` 负责。

第一版只有一个模块：**confidence gate**（ycpss91255-lab/vision_system#1 D36）。第一版不做 prompt store，请求直接带示例图与示例 mask 传给后端。

## Confidence gate

在 pipeline 中的位置：紧接在**分割后端（`seggpt-rs`）之后**。

- 输入：后端输出的 `SegmentationResult`，是物体的列表，每个物体有 `instance_id`、`confidence` 和二值 `mask`。
- 输出：过滤后的 `SegmentationResult`：置信度低于阈值的物体被移除，再应用选择模式（全部／最高一个／前 N 个），每个保留的物体重新计算 `rle`（COCO RLE）与 `bbox`。

ROS 2 node `confidence_gate`（包 `confidence_gate_ros`）订阅 `~/input/segmentation`、发布 `~/output/gated`。node 一律由 `pipeline_scheduler` 通过 `pipeline_scheduler_step`（v0.2.0-rc2）指挥，没有独立模式：ONCE 处理与指令 `request_id` 相同的输入并回报 DONE，CONTINUOUS 在 start 与 stop 之间处理每一条，接线公告可以移动两个 port。mask 必须是 `mono8`；mask 不合法的物体会被跳过（记录 warning，并在 ONCE 的 DONE detail 列为 `skipped: instance <id>: <原因>`），其余照常处理。参数与默认值见 [modules/confidence_gate/config/confidence_gate.param.yaml](../modules/confidence_gate/config/confidence_gate.param.yaml)（`processing.confidence_threshold` 0.0、`processing.selection` `all`、`processing.top_n` 1；调度器用 `scheduler.*`）。

行为、参数、RLE 格式与错误请见 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md)。

## 现状

| 部分 | 状态 |
|---|---|
| 纯 Rust 核心（`modules/confidence_gate/core/`，不依赖 ROS） | 完成，见 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) |
| ROS 2 node、参数文件与 schema、`module.toml`（`modules/confidence_gate/`） | 完成 |
| 调度器集成（`pipeline_scheduler_step` v0.2.0-rc2） | 完成 |

## 开发

所有构建与测试都在 Docker 内执行（模块使用共享镜像 `ros_node-rs:main-rust-base`），主机上不安装任何东西。需要 `docker` 和 `just`。node 遵循 ros_node-rs 模板 v0.1.0-rc3。运行时镜像以 `RUNTIME_IMAGE=ros:humble-ros-core` 为基础，入口脚本依次加载 `vision_interfaces`、`pipeline_scheduler` 和 `confidence_gate` 的安装环境。node 规格测试的容器使用私有 IPC namespace（`--ipc private`），不共用主机的 `/dev/shm`。

```bash
just test       # repo 规格测试（test/bats/repo），再跑各模块的 cargo test
just lint       # 各模块：cargo fmt --check、cargo clippy -D warnings
```

CI 的 `gate` job 执行同样两个命令。

`gate` 是 `main` ruleset 唯一的必要 check，merge queue 也等它。名称来自 `.github/required-checks`；改名时要同时改这个文件和 workflow，测试会比对两者。

`just e2e` 构建 confidence_gate runtime 镜像，在隔离容器中用 `example/` 的合成数据执行两次 ONCE。检查阈值过滤、RLE、边界框和状态序列，并确认调度器跳过 segmentation 时步骤失败且没有输出。结果逐项对比 `example/expected.json`（浮点数绝对容差 `1e-6`，其余完全相等），最后打印 `E2E PASS` 或 `E2E FAIL`（退出码非零）。可用 `E2E_EXPECTED` 指定其他预期文件，或用 `E2E_ACTUAL` 指定已保存的 JSON，仅做对比，不启动节点。

## 许可证

Apache-2.0，见 [LICENSE](../LICENSE)。
