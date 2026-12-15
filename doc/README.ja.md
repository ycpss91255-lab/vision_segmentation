# vision_segmentation

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

ビジョンシステムのセグメンテーション領域 pool です。モデルバックエンドの前後に置く、セグメンテーション専用の小さなモジュールを集めています。モデルバックエンド（例：`seggpt-rs`）はそれぞれ独立した repo とコンテナで、モジュールとバックエンドの接続は `pipeline_scheduler` が担当します。

初版のモジュールは **confidence gate** の 1 つだけです（ycpss91255-lab/vision_system#1 D36）。初版では prompt store は作らず、リクエストが例示画像と例示 mask を直接バックエンドに渡します。

## Confidence gate

pipeline 内の位置：**セグメンテーションバックエンド（`seggpt-rs`）の直後**。

- 入力：バックエンドが出力する `SegmentationResult`。物体のリストで、各物体は `instance_id`、`confidence`、二値 `mask` を持ちます。
- 出力：フィルタ後の `SegmentationResult`。信頼度がしきい値未満の物体を除き、選択モード（全部／最も高い 1 つ／上位 N 個）を適用し、残った各物体の `rle`（COCO RLE）と `bbox` を計算し直します。

ROS 2 node `confidence_gate`（パッケージ `confidence_gate_ros`）は `~/input/segmentation` を購読し、`~/output/gated` に発行します。node は常に `pipeline_scheduler` から `pipeline_scheduler_step`（v0.2.0-rc2）経由で指揮され、単独モードはありません。ONCE はコマンドの `request_id` と一致する入力を処理して DONE を報告し、CONTINUOUS は start から stop までの全入力を処理します。接続公告で両方の port を移動できます。mask は `mono8` である必要があり、不正な mask の物体はスキップされ（warning を記録し、ONCE の DONE detail に `skipped: instance <id>: <理由>` として列挙）、残りは通常どおり処理されます。パラメータと既定値は [modules/confidence_gate/config/confidence_gate.param.yaml](../modules/confidence_gate/config/confidence_gate.param.yaml) を参照（`processing.confidence_threshold` 0.0、`processing.selection` `all`、`processing.top_n` 1。スケジューラ用は `scheduler.*`）。

動作、パラメータ、RLE 形式、エラーは [modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) を参照してください。

## 現状

| 部分 | 状態 |
|---|---|
| 純 Rust コア（`modules/confidence_gate/core/`、ROS 非依存） | 完了。[modules/confidence_gate/core/README.md](../modules/confidence_gate/core/README.md) を参照 |
| ROS 2 node、パラメータファイルと schema、`module.toml`（`modules/confidence_gate/`） | 完了 |
| スケジューラ統合（`pipeline_scheduler_step` v0.2.0-rc2） | 完了 |

## 開発

ビルドとテストはすべて Docker 内で実行します（モジュールは共有イメージ `ros_node-rs:main-rust-base` を使用）。ホストには何もインストールしません。`docker` と `just` が必要です。node は ros_node-rs テンプレート v0.1.0-rc3 に準拠しています。ランタイムイメージは `RUNTIME_IMAGE=ros:humble-ros-core` をベースにし、エントリーポイントで `vision_interfaces`、`pipeline_scheduler`、`confidence_gate` のインストール環境を順に読み込みます。node 仕様テストのコンテナはプライベート IPC namespace（`--ipc private`）を使い、ホストの `/dev/shm` を共有しません。

```bash
just test       # repo 仕様テスト（test/bats/repo）、続いて各モジュールの cargo test
just lint       # 各モジュール：cargo fmt --check、cargo clippy -D warnings
```

CI の `gate` job が同じ 2 つのコマンドを実行します。

`gate` は `main` ruleset で唯一の必須 check で、merge queue もこれを待ちます。名前は `.github/required-checks` で宣言されています。名前を変えるときは、このファイルと workflow を両方変更してください。テストが両者を照合します。

`just e2e` は confidence_gate の runtime イメージをビルドし、隔離したコンテナ内で `example/` の合成データを使って ONCE を 2 回実行します。しきい値による絞り込み、RLE、境界ボックス、状態遷移を検証し、スケジューラが segmentation をスキップすると出力なしで失敗することも確認します。`example/expected.json` と項目ごとに比較し（浮動小数点数の絶対許容誤差は `1e-6`、その他は完全一致）、最後に `E2E PASS` または `E2E FAIL`（終了コードは非ゼロ）を表示します。`E2E_EXPECTED` で別の期待値ファイルを指定できます。`E2E_ACTUAL` を指定するとノードを起動せずに保存済みの JSON を比較します。

## ライセンス

Apache-2.0。[LICENSE](../LICENSE) を参照してください。
