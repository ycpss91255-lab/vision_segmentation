# vision_segmentation

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

視覺系統的分割領域 pool：放在模型後端前後、分割專用的小模組。模型後端（例如 `seggpt-rs`）各自是獨立的 repo 和容器；模組與後端之間的接線由 `pipeline_scheduler` 負責。

第一版只有一個模組：**confidence gate**（ycpss91255-lab/vision_system#1 D36）。第一版不做 prompt store，請求直接帶範例圖與範例 mask 傳給後端。

## Confidence gate

在 pipeline 中的位置：緊接在**分割後端（`seggpt-rs`）之後**。

- 輸入：後端輸出的 `SegmentationResult`，是物體的清單，每個物體有 `instance_id`、`confidence` 和二值 `mask`。
- 輸出：過濾後的 `SegmentationResult`：信心低於門檻的物體被移除，再套用選擇模式（全部／最高一個／前 N 個），每個留下的物體重新計算 `rle`（COCO RLE）與 `bbox`。

ROS 2 node `confidence_gate`（套件 `confidence_gate_ros`）訂閱 `~/input/segmentation`、發布 `~/output/gated`。node 一律由 `pipeline_scheduler` 透過 `pipeline_scheduler_step`（v0.2.0-rc2）指揮，沒有獨立模式：ONCE 處理與指令 `request_id` 相同的輸入並回報 DONE，CONTINUOUS 在 start 與 stop 之間處理每一則，接線公告可以搬動兩個 port。mask 必須是 `mono8`；mask 不合法的物體會被跳過（記錄 warning，並在 ONCE 的 DONE detail 列為 `skipped: instance <id>: <原因>`），其餘照常處理。參數與預設值見 [modules/confidence_gate/config/confidence_gate.param.yaml](../modules/confidence_gate/config/confidence_gate.param.yaml)（`processing.confidence_threshold` 0.0、`processing.selection` `all`、`processing.top_n` 1；排程器用 `scheduler.*`）。

行為、參數、RLE 格式與錯誤請見 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md)。

## 現況

| 部分 | 狀態 |
|---|---|
| 純 Rust 核心（`modules/confidence_gate/core/`，不依賴 ROS） | 完成，見 [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) |
| ROS 2 node、參數檔與 schema、`module.toml`（`modules/confidence_gate/`） | 完成 |
| 排程器整合（`pipeline_scheduler_step` v0.2.0-rc2） | 完成 |

## 開發

所有建置與測試都在 Docker 內執行（模組使用共用映像 `ros_node-rs:main-rust-base`），主機上不安裝任何東西。需要 `docker` 和 `just`。node 依循 ros_node-rs 範本 v0.1.0-rc3。執行階段映像以 `RUNTIME_IMAGE=ros:humble-ros-core` 為基底，進入點依序載入 `vision_interfaces`、`pipeline_scheduler` 與 `confidence_gate` 的安裝環境。node 規格測試的容器使用私有 IPC namespace（`--ipc private`），不共用主機的 `/dev/shm`。

```bash
just test       # repo 規格測試（test/bats/repo），再跑各模組的 cargo test
just lint       # 各模組：cargo fmt --check、cargo clippy -D warnings
```

CI 的 `gate` job 執行同樣兩個指令。

`gate` 是 `main` ruleset 唯一的必要 check，merge queue 也等它。名稱來自 `.github/required-checks`；改名時要同時改這個檔案和 workflow，測試會比對兩者。

`just e2e` 建置 confidence_gate runtime 映像，在隔離容器中以 `example/` 的合成資料執行兩次 ONCE。檢查門檻過濾、RLE、邊界框與狀態序列，並確認排程器略過 segmentation 時步驟失敗且沒有輸出。結果逐項比對 `example/expected.json`（浮點數絕對容差 `1e-6`，其餘完全相等），最後印出 `E2E PASS` 或 `E2E FAIL`（結束碼非零）。可用 `E2E_EXPECTED` 指定其他預期檔，或用 `E2E_ACTUAL` 指定已儲存的 JSON，只做比對，不啟動節點。

## 授權

Apache-2.0，見 [LICENSE](../LICENSE)。
