# vision_segmentation

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

視覺系統的分割領域 pool：放在模型後端前後、分割專用的小模組。模型後端（例如 `seggpt-rs`）各自是獨立的 repo 和容器；模組與後端之間的接線由 `pipeline_scheduler` 負責。

第一版只有一個模組：**confidence gate**（ycpss91255-lab/vision_system#1 D36）。第一版不做 prompt store，請求直接帶範例圖與範例 mask 傳給後端。

## Confidence gate

在 pipeline 中的位置：緊接在**分割後端（`seggpt-rs`）之後**。

- 輸入：後端輸出的 `SegmentationResult`，是物體的清單，每個物體有 `instance_id`、`confidence` 和二值 `mask`。
- 輸出：過濾後的 `SegmentationResult`：信心低於門檻的物體被移除，再套用選擇模式（全部／最高一個／前 N 個），每個留下的物體重新計算 `rle`（COCO RLE）與 `bbox`。

收發 `SegmentationResult` 訊息是預定的 ROS 2 外層（尚未實作）；目前核心處理的是 `Vec<Instance>`。

行為、參數、RLE 格式與錯誤請見 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md)。

## 現況

| 部分 | 狀態 |
|---|---|
| 純 Rust 核心（`modules/confidence_gate/core/`，不依賴 ROS） | 完成，見 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) |
| 模組結構 `modules/confidence_gate/`（ROS 2 crate、參數檔與 schema、`module.toml`） | 完成；node 還不收發訊息 |
| node 行為、排程器整合 | 進行中（#21） |

## 開發

所有建置與測試都在 Docker 內執行（模組使用共用映像 `ros_node-rs:main-rust-base`），主機上不安裝任何東西。需要 `docker` 和 `just`。

```bash
just test       # repo 規格測試（test/bats/repo），再跑各模組的 cargo test
just lint       # 各模組：cargo fmt --check、cargo clippy -D warnings
```

CI 的 `gate` job 執行同樣三個指令。

## 授權

Apache-2.0，見 [LICENSE](../LICENSE)。
