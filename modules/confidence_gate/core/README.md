# confidence_gate_core

confidence gate 的純 Rust 核心（ycpss91255-lab/vision_segmentation#21），不依賴 ROS（D9）。
放在分割後端（seggpt-rs）之後：過濾物體，並替留下來的每個物體補上 `rle` 與 `bbox`。
ROS 2 外層在 [`../ros/`](../ros/)（crate `confidence_gate_ros`），參數檔在 [`../config/confidence_gate.param.yaml`](../config/confidence_gate.param.yaml)。

## 輸入與輸出

- 輸入：`Vec<Instance>`，每個物體有 `instance_id`、`confidence`、`mask`（`Mask`：寬、高、row-major 的 `u8`，非 0 為前景）
- 輸出：過濾後的 `Vec<Instance>`；每個留下的物體重新計算 `rle` 與 `bbox`（輸入的舊值會被覆寫）

## 行為

| 項目 | 規則 |
|---|---|
| 信心門檻 | `confidence < threshold` 的物體移除，等於門檻的保留；`confidence` 為 NaN 的物體移除 |
| `All` | 留下所有過門檻的物體，**保持輸入順序** |
| `Best` | 只留信心最高的一個 |
| `TopN(n)` | 留信心最高的 n 個（n 大於物體數就全部留下）；依信心由高到低排列 |
| 同分 | `Best`／`TopN` 依 `instance_id` 由小到大 |
| `rle` | COCO RLE：column-major（Fortran 順序），counts 從背景 run 開始（第一個像素是前景時 counts[0] = 0），尺寸為 `[height, width]`；字串為 pycocotools 的壓縮 counts 字串，可用 `pycocotools.mask.decode({"size": [h, w], "counts": rle})` 解碼 |
| `bbox` | 前景像素的最小外框 `x_offset, y_offset, width, height`（pixel）；沒有前景時為 `(0, 0, 0, 0)` |
| 空 mask | 不會出錯：物體照信心規則處理，`rle` 為全背景、`bbox` 為 `(0, 0, 0, 0)`；0 像素的 mask 編為 counts `[0]`（字串 `"0"`） |

RLE 字串格式為暫定，需與 ycpss91255-lab/vision_interfaces#1 的 `Instance.rle` 定義一致。

## 參數

| 核心參數 | 參數檔中的名稱 | 型別 | 限制 | 預設值 |
|---|---|---|---|---|
| `threshold` | `processing.confidence_threshold` | f32 | 0 到 1（含），不可為 NaN | `0.0`（不過濾） |
| `selection` | `processing.selection`（`all`／`best`／`top_n`）、`processing.top_n` | `All`／`Best`／`TopN(n)` | `n` 至少為 1 | `all`（D38）；`top_n` 為 `1` |

預設值只放在參數檔 [`../config/confidence_gate.param.yaml`](../config/confidence_gate.param.yaml)（D50），限制同時寫在 [`../schema/confidence_gate.schema.json`](../schema/confidence_gate.schema.json)。

核心程式不寫預設值；`GateConfig::new` 驗證參數，違反時回傳 `ConfigError`。

## 錯誤

- `MaskError::DataLengthMismatch`：mask 資料長度不等於 寬 × 高
- `ConfigError::ThresholdOutOfRange`、`ConfigError::ZeroTopN`

兩者都實作 `Display` 與 `std::error::Error`。

## 開發

所有建置與測試都在 Docker 內執行（模組映像 [`../Dockerfile`](../Dockerfile)，即共用映像 `ros_node-rs:main-rust-base`）。在 `modules/confidence_gate/` 執行：

```bash
just test   # cargo test --workspace（core 與 ros）
just lint   # cargo fmt --check、cargo clippy -D warnings
```
