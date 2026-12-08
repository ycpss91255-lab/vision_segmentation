# vision_segmentation

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

ビジョンシステムのセグメンテーション領域 pool です。モデルバックエンドの前後に置く、セグメンテーション専用の小さなモジュールを集めています。モデルバックエンド（例：`seggpt-rs`）はそれぞれ独立した repo とコンテナで、モジュールとバックエンドの接続は `pipeline_scheduler` が担当します。

初版のモジュールは **confidence gate** の 1 つだけです（ycpss91255-lab/vision_system#1 D36）。初版では prompt store は作らず、リクエストが例示画像と例示 mask を直接バックエンドに渡します。

## Confidence gate

pipeline 内の位置：**セグメンテーションバックエンド（`seggpt-rs`）の直後**。

- 入力：バックエンドが出力する `SegmentationResult`。物体のリストで、各物体は `instance_id`、`confidence`、二値 `mask` を持ちます。
- 出力：フィルタ後の `SegmentationResult`。信頼度がしきい値未満の物体を除き、選択モード（全部／最も高い 1 つ／上位 N 個）を適用し、残った各物体の `rle`（COCO RLE）と `bbox` を計算し直します。

`SegmentationResult` メッセージの送受信は予定している ROS 2 ラッパー（未実装）の役割で、現在のコアは `Vec<Instance>` を扱います。

動作、パラメータ、RLE 形式、エラーは [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) を参照してください。

## 現状

| 部分 | 状態 |
|---|---|
| 純 Rust コア（`modules/confidence_gate/core/`、ROS 非依存） | 完了。[modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) を参照 |
| モジュール構成 `modules/confidence_gate/`（ROS 2 crate、パラメータファイルと schema、`module.toml`） | 完了。node はまだメッセージを送受信しない |
| node の動作、スケジューラ統合 | 進行中（#21） |

## 開発

ビルドとテストはすべて Docker 内で実行します（モジュールは共有イメージ `ros_node-rs:main-rust-base` を使用）。ホストには何もインストールしません。`docker` と `just` が必要です。

```bash
just test       # repo 仕様テスト（test/bats/repo）、続いて各モジュールの cargo test
just lint       # 各モジュール：cargo fmt --check、cargo clippy -D warnings
```

CI の `gate` job が同じ 3 つのコマンドを実行します。

## ライセンス

Apache-2.0。[LICENSE](../LICENSE) を参照してください。
