# 🦅 クマタカ（*Nisaetus nipalensis*）狩り場選好性に関する3次元森林構造解析

> **概要**: 地上ハンドヘルドLiDAR（**mapry**）および UAV LiDAR（**DJI Terra: HiOmi / HiOmi1**）の3次元点群データを用い、絶滅危惧IB類クマタカの狩り場選好要因（**① 有効止まり木**・**② 連続林内空隙**・**③ 下層遮蔽率および地表面粗度 VRM**・**④ 広域樹種判別**・**⑤ 林内進入入口**）を解明するための全解析コード・比較結果・試行錯誤の記録をまとめた卒業論文リポジトリです。

---

## 📁 リポジトリ構成ガイド（どこに何があるか）

| フォルダ / ファイル | 中身（日本語案内） |
| :--- | :--- |
| **`scripts/01_perch_extraction/v12_final/`** | **【確定版】止まり木抽出スクリプト**（`v12`: 5〜20m・傾き45°以下・太い倒木・4ボクセル以上） |
| **`scripts/02_mapry_validation/`** | 地上LiDAR（`mapry`）単木計測 vs 現地調査24本の精度検証スクリプト |
| **`scripts/03_understory_and_vrm/`** | 下層遮蔽率（`0.2〜1.3m`）および 高精細CSF-DTMを用いた地表面粗度（`VRM 3×3`）解析コード |
| **`scripts/04_drone_vs_mapry/`** | ドローン vs `mapry` の同一プロット連続空隙比較・相関散布図スクリプト |
| **`scripts/05_drone_3d_pockets/`** | 旧・広域ドローン `5×5×2` 試行版（比較参考用） |
| **`scripts/08_mapry_4x4x2_full/`** | **【確定版】`mapry` 3D連続空隙（`4×4×2 full`: `0.2m〜樹冠`・`<=2.0m`地表接続）** |
| **`scripts/09_drone_4x4x2_full/`** | **【確定版】広域ドローン 3D連続空隙（`4×4×2 full`）** |
| **`scripts/10_drone_tree_species/`** | **【確定版】広域ドローン 10mメッシュ樹種判別（針葉樹 vs 広葉樹）＋ GeoJSON出力** |
| **`scripts/11_drone_4x4x2_siteA_cut/`** | サイトA `cloud0_cut.las` 差し替え ＋ エッジ10m除外版マップ |
| **`scripts/12_drone_entrances/`** | **林内進入入口抽出（樹冠ギャップ入口 ＋ 斜面横向き入口、エッジ10m除外）** |
| **`results/`** | 上記 `01`〜`12` の全サマリーCSV・出力マップ画像（PNG） |
| **`docs/`** | [全会話の完全記録](docs/01_CONVERSATION_FLOW_AND_SUMMARY.md) / [確定仕様・参考文献](docs/02_FINAL_DECISIONS_AND_METHODS.md) / [全コード一覧](docs/03_ALL_SOURCE_CODES.md) |
| **`kumataka_thesis_summary.html`** | Chromeで開けるローカル用ビジュアルまとめページ（`open_in_chrome.bat` で起動） |

> [!IMPORTANT]
> **論文執筆時の統一基準（2026年12月確定）**
> * **3D連続空隙**: `0.5m` ボクセル / **`4×4×2` (`2.0m × 2.0m × 1.0m`)** / 6近傍 / `0.2m〜CHM` / 地表到達 `<=2.0m` / `mapry` 10点未満ノイズ無視
> * **止まり木**: **`v12`**（`5〜20m` + 倒木・傾き45°以下・水平長 `>=1.5m`・`>=4`ボクセル）
> * **広域エッジ対策**: フライト境界の低密度ノイズ・エッジ効果を防ぐため、外周 **10m（20ボクセル）** を除外

---

## 🗺️ 研究全体のロードマップ（中間発表〜現在〜最終目標）

```mermaid
flowchart TD
    A["1. 中間発表完了 (51枚英訳) & UAVデータ取得"] --> B["2. 止まり木抽出の高度化 (v9→v13→v12確定)"]
    A --> C["3. mapry単木計測の精度検証 (現地調査24本)"]
    A --> D["4. 急斜面の下層遮蔽 & 地表粗度 (VRM)"]
    A --> E["5. 連続林内空隙 (mapry vs UAV比較 & 広域3D解析)"]
    E --> F["6. UAV広域樹種判別 (針葉樹 vs 広葉樹)"]
    E --> H["7. 林内進入入口抽出 (ギャップ + 斜面横向き)"]
    B & D & E & F & H --> G["8. 統合解析 (サイトB獲物データ×空間構造 / サイトA検証)"]
```

---

## 📖 これまでの解析の道のり（中間発表前〜現在までの全記録）

### 第0章：中間発表前の方針（初期構築〜v8）
中間発表（全51スライド・英語版も作成）時点では、地上ハンドヘルドLiDAR（**mapry**）を用いて以下の3つの初期軸でクマタカの狩り場環境を定量化していた：
1. **連続林内空隙（初期 `v8`: `4×4×1` = `2.0m × 2.0m × 0.5m`）**: 地上 `0.2〜2.0m` から3次元で連続して繋がる `2.0m` 四方の空間を抽出。
2. **止まり木抽出（初期 `v3`〜`v8`）**: 地上 `2.0m` 以上で `StdZ` が小さく水平に近い25cmボクセルのうち、連続空隙に接するものを抽出。
3. **下層遮蔽・急斜面正規化**: DTMで標高正規化（`Z - DTM`）した上で下層植生を評価する方針としていた。
- **中間発表で受けた指摘**: ①「急斜面の正規化は斜面のポテンシャルを消し、木を歪めないか？」、②「止まり木は横長さ2m等の条件でさらに高精度化できるのではないか？」。これらを受けて以下の第1章以降の改良を実施した。

---

### 第1章：止まり木（パーチ）抽出アルゴリズムの進化（v8 → v9 → v10 → v11 → v12）
中間発表時点（`v8`）では、2.0m×2.0m連続空隙に接する25cmボクセルを単純抽出していたため、**葉群の誤検出・プロット境界のエッジ効果・急傾斜の枯死木・孤立小断片**が多数含まれていた。段階的に以下の改良・検証を実施した：
1. **v9**: ギャップ補完3Dクラスタリング（水平0.65m・垂直0.35m）＋ **水平長さ ≧ 2.0m** ＋ **PCA直線性フィルター** を導入し、非記録プロット（Plot 3=0, Plot 7=29）を大幅削減。
2. **v10**: **プロット端 1.0m 除外（エッジ効果排除）**、**直上 1.0m クリア（≦50点）**、**直下 1.0m クリア（≦30点）** を追加（※密度150点フィルターは厳しすぎたため15点に戻した）。
3. **v11**: 斜面地形に対応するため **枝の垂直真下の最低点からの高さ ≧ 5.0m** を導入し、Plot 3・7 が完全に `0本` となった。
4. **v12【最終確定版】**: 1〜3ボクセルの孤立断片を除外する **4ボクセル以上**、クマタカが止まれない **傾き 45° 以下**（`1-4` 枯死立木を除外）、**5m未満の太い倒木（≧80点）許可**、レーザーが薄い **20m以上の上層誤検出除外**、**水平長さ ≧ 1.5m** を統合。
   - ※ 0.5〜2.0mのRAW LAS直接抽出やCloudCompare手動トレース（`Trace polyline`）も試みたが、前者は立木幹の混入、後者は3D操作困難のため不採用とし、**`v12` を客観的最終版として採用**。

| プロット | 狩り記録 | 中間発表 (v8) | v9 (長さ2m+PCA) | **v12 最終確定 (ボクセル / 枝数)** | v12 平均高 |
|---|---|---|---|---|---|
| **1-1** | **あり** | 895 | 407 (15本) | **42 (5本)** | 11.57 m |
| **1-2** | なし | 785 | 143 (5本) | **53 (5本)** | 9.51 m |
| **1-3** | **あり** | 38 | 0 | **0 (0本)** | - |
| **1-4** | **あり** | 1032 | 301 (13本) | **45 (4本)** | 8.78 m |
| **2-1** | **あり** | 1084 | 357 (16本) | **9 (1本)** | 18.44 m |
| **2-2** | なし | 434 | 119 (14本) | **16 (2本)** | 4.43 m |
| **2-3** | なし | 265 | 29 (12本) | **0 (0本)** | - |
| **2-4** | **あり** | 1632 | 521 (16本) | **270 (11本)** | 10.53 m |

---

### 第2章：急斜面における下層遮蔽率（`0.2〜1.3 m`）と地表粗度（`VRM`）
- **課題**: 中間発表で「急斜面をZ引き算で正規化すると斜面のポテンシャルや樹幹の垂直性が歪む」と指摘を受けた。また、`0〜0.2m` 層の単純な `StdZ` では層厚20cmと斜度自体が乗ってしまい `0.0695m` vs `0.0627m`（約7mm差）の誤差レベルとなった。
- **確立した方針**:
  1. **下層遮蔽率**: 座標軸を回転・正規化せず、穴のない `DTM mesh` への **3D符号付き最短法線距離（CloudCompare `Cloud/Mesh Dist`）** で `0.2〜1.3m` 層を切り出し集計（大容量メモリPCで実施）。先行検証では `1-1` = **22.66%**, `1-2` = **35.79%**。
  2. **地表粗度（VRM）**: 地上LiDARでは落葉落枝も地面最下面として計測されるため、**CloudCompare の `CSF` で高解像度DTM（落葉落枝込み）** を作成し、斜面の傾きを完全に除去できる **VRM（Vector Ruggedness Measure; Sappington et al., 2007）の 3×3移動窓法（5%トリム平均併用）** で算出（先行テストでは `1-1` が `1-2` の約3.6倍高い粗度）。

---

### 第3章：ドローン vs mapry 連続空隙比較 & 広域3D空間ポケット解析
1. **プロット比較（GPS四隅切り出し）**:
   - ドローン（UTM 53N）と mapry（平面直角6系）を比較。樹冠上端（CHM）以下のみに限定した結果、**割合相関 $r = 0.716$（$R^2 = 0.512$）、体積相関 $r = 0.371$（$R^2 = 0.137$）**。
   - **判明した特性**: 稜線・開けた林分（`1-3`, `1-4`）では一致度が高い一方、針葉樹林や中層混雑林（`1-1`, `2-3`）では上空からのレーザー遮蔽（オクルージョン）によりドローンが空隙を過大評価する傾向を確認。

![ドローン vs mapry 相関散布図](results/04_drone_vs_mapry/drone_vs_mapry_scatter.png)

2. **広域ドローン全域（`HiOmi` 10.3億点 / `HiOmi1` 5.8億点）3D空間ポケット解析 & ウィンドウサイズ試行錯誤（`5×5×2` → `4×4×2`）**:
   - **Configuration Space 方式（3D収縮 → 6近傍ラベリング → 膨張復元）** を実装。
   - **試行錯誤と棄却理由（`5×5×2` の限界）**: 当初、ドローン広域データのみで感度分析を行った際、`4×4×2`（`2.0×2.0×1.0m`）ではサイトAの最大ポケットが267万m³に繋がりすぎるように見えたため、一時 **`5×5×2`（`2.5×2.5×1.0m`）** を仮採用した。しかし、真の林内構造を捉えている地上LiDAR（`mapry`）に `5×5×2` を適用したところ、**実際にクマタカの狩り記録があるプロット（`1-1`, `1-3`, `2-1`）まで `0.0 m³` と判定されてしまい、生態学的事実と矛盾する（厳しすぎる）ことが判明**した。
   - **最終決定（`4×4×2` 統一基準の採用）**: クマタカの翼開長（約1.4〜1.6m）＋飛行余裕として妥当であり、かつ **`mapry` 上で狩り記録地点の空間構造を破綻なく定量化できた `4×4×2`（`0.2m〜樹冠`、`<=2.0m` 接続、10点未満微小ノイズ許容）** を両センサー共通の統一基準として採用した（ドローン側で広く連結する傾向は、上空照射による中下層遮蔽というセンサー特性として考察する）。

| HiOmi (サイトA: 空隙率% 5×5×2参考) | HiOmi1 (サイトB: 空隙率% 5×5×2参考) |
|---|---|
| *(削除済み)* | *(削除済み)* |

| HiOmi (サイトA: 体積標準 5×5×2参考) | HiOmi1 (サイトB: 体積標準 5×5×2参考) |
|---|---|
| *(削除済み)* | *(削除済み)* |

| HiOmi (サイトA: 体積強調 5×5×2参考) | HiOmi1 (サイトB: 体積強調 5×5×2参考) |
|---|---|
| *(削除済み)* | *(削除済み)* |

| HiOmi (サイトA: 空隙率% 4×4×2確定版・未フィルタ) | HiOmi1 (サイトB: 空隙率% 4×4×2確定版・未フィルタ) |
|---|---|
| ![HiOmi 4x4x2未フィルタ 空隙率](results/09_drone_4x4x2_full/HiOmi_SiteA_void_map.png) | ![HiOmi1 4x4x2確定 空隙率](results/09_drone_4x4x2_full/HiOmi1_SiteB_void_map.png) |

| HiOmi (サイトA: 体積強調 4×4×2確定版・未フィルタ) | HiOmi1 (サイトB: 体積強調 4×4×2確定版・未フィルタ) |
|---|---|
| ![HiOmi 4x4x2未フィルタ 体積強調](results/09_drone_4x4x2_full/HiOmi_SiteA_void_vol_impact_map.png) | ![HiOmi1 4x4x2確定 体積強調](results/09_drone_4x4x2_full/HiOmi1_SiteB_void_vol_impact_map.png) |

| HiOmi (サイトA: 外縁外れ値自動除去 体積標準) | HiOmi1 (サイトB: 外縁外れ値自動除去 体積標準) |
|---|---|
| *(削除済み)* | *(削除済み)* |

| HiOmi (サイトA: ポリゴン外Tukey外れ値除去 体積標準) | HiOmi1 (サイトB: ポリゴン外Tukey外れ値除去 体積標準) |
|---|---|
| *(削除済み)* | *(削除済み)* |

#### サイトA 追加検証マップ（`cloud0_cut`・`_cnoise`・元データ外縁除去・KMLポリゴン）
| HiOmi (サイトA: cloud0_cut 空隙率%) | HiOmi (サイトA: _cnoise版 空隙率%) |
|---|---|
| *(削除済み)* | *(削除済み)* |

| HiOmi (サイトA: 通過可能エリアカバー率 標準) | HiOmi (サイトA: 通過可能エリアカバー率 細分化版) |
|---|---|
| ![HiOmi 通過可能エリア標準](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_passable_area_map.png) | ![HiOmi 通過可能エリア細分化](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_passable_area_map_fine.png) |

| HiOmi (サイトA元データ: 外縁除去 空隙率%) | HiOmi (サイトA元データ: 外縁除去 体積標準) |
|---|---|
| ![HiOmi 元データ外縁除去 空隙率](results/15_drone_siteA_raw_filtered/HiOmi_SiteA_void_map.png) | ![HiOmi 元データ外縁除去 体積標準](results/15_drone_siteA_raw_filtered/HiOmi_SiteA_void_vol_standard_map.png) |

| HiOmi (サイトA: KMLポリゴン外縁クリップ 空隙率%) | HiOmi (サイトA: KMLポリゴン外縁クリップ 体積標準) |
|---|---|
| *(削除済み)* | *(削除済み)* |

3. **林内進入入口抽出（樹冠ギャップ入口 ＋ 斜面・林縁の横向き入口、エッジ10m除外）**:
   - `4×4×2 full` の連続空隙に直接接続する進入経路を抽出。さらに `v2` では `DCHM <= 2.0m` の開放空間基準を統合し、`HiOmi`（サイトA）でギャップのみ `134`・横向きのみ `222`・両方 `145` メッシュ、`HiOmi1`（サイトB）で `49`・`109`・`74` メッシュを検出。

| HiOmi (サイトA: 入り口統合マップ v1) | HiOmi1 (サイトB: 入り口統合マップ v1) |
|---|---|
| ![HiOmi 入り口統合マップ v1](results/12_drone_entrances/HiOmi_SiteA_combined_entrance_map.png) | ![HiOmi1 入り口統合マップ v1](results/12_drone_entrances/HiOmi1_SiteB_combined_entrance_map.png) |

| HiOmi (サイトA: ギャップ単独 v2) | HiOmi1 (サイトB: ギャップ単独 v2) |
|---|---|
| ![HiOmi ギャップ単独 v2](results/16_drone_entrances_v2/HiOmi_SiteA_gap_entrance_map.png) | ![HiOmi1 ギャップ単独 v2](results/16_drone_entrances_v2/HiOmi1_SiteB_gap_entrance_map.png) |

| HiOmi (サイトA: 横向き単独 v2) | HiOmi1 (サイトB: 横向き単独 v2) |
|---|---|
| ![HiOmi 横向き単独 v2](results/16_drone_entrances_v2/HiOmi_SiteA_lateral_entrance_map.png) | ![HiOmi1 横向き単独 v2](results/16_drone_entrances_v2/HiOmi1_SiteB_lateral_entrance_map.png) |

| HiOmi (サイトA: 入り口統合マップ v2) | HiOmi1 (サイトB: 入り口統合マップ v2) |
|---|---|
| ![HiOmi 入り口統合マップ v2](results/16_drone_entrances_v2/HiOmi_SiteA_combined_entrance_map.png) | ![HiOmi1 入り口統合マップ v2](results/16_drone_entrances_v2/HiOmi1_SiteB_combined_entrance_map.png) |

---

### 第4章：広域ドローン 樹種判別（針葉樹 vs 広葉樹）
UAV点群の **RGB色（正規化緑度 `ExG`・明度）＋ 樹冠形状（CHM凹凸）＋ レーザー地表透過率** を統合し、10mメッシュ単位で針葉樹・広葉樹・混交林を分類（`HiOmi`: 針葉樹 52.1% / 広葉樹 38.5%、`HiOmi1`: 針葉樹 51.9% / 広葉樹 40.3%）。

| HiOmi (サイトA全域: 樹種判別) | HiOmi1 (サイトB全域: 樹種判別) |
|---|---|
| ![HiOmi 樹種マップ](results/10_drone_tree_species/HiOmi_SiteA_species_map.png) | ![HiOmi1 樹種マップ](results/10_drone_tree_species/HiOmi1_SiteB_species_map.png) |

---

## 💻 全ソースコード・詳細ドキュメント
- 📄 **[全解析スクリプト ソースコード完全一覧（折りたたみボタン付き）](docs/03_ALL_SOURCE_CODES.md)**
- 📜 **[チャット全会話の完全記録](docs/01_CONVERSATION_FLOW_AND_SUMMARY.md)**
- 📐 **[確定解析仕様・数式・参考文献一覧](docs/02_FINAL_DECISIONS_AND_METHODS.md)**
- 🌐 **Google Chrome用まとめページ**: `kumataka_thesis_summary.html`（`open_in_chrome.bat` で起動）

---

## 🆕 自動追加された最新マップ一覧
### HiOmi_SiteA_CrossSection_and_3D ($rel)
*(削除済み)*

### HiOmi1_SiteB_CrossSection_and_3D ($rel)
*(削除済み)*

### Plot1_1-1_CrossSection_and_3D ($rel)
![Plot1_1-1_CrossSection_and_3D](results/05_drone_3d_pockets/Plot1_1-1_CrossSection_and_3D.png)

### Plot4_1-4_CrossSection_and_3D ($rel)
![Plot4_1-4_CrossSection_and_3D](results/05_drone_3d_pockets/Plot4_1-4_CrossSection_and_3D.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
*(削除済み)*

### HiOmi1_SiteB_void_vol_standard_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_standard_map ($rel)
*(削除済み)*

### HiOmi_SiteA_gap_entrance_map ($rel)
![HiOmi_SiteA_gap_entrance_map](results/12_drone_entrances/HiOmi_SiteA_gap_entrance_map.png)

### HiOmi_SiteA_lateral_entrance_map ($rel)
![HiOmi_SiteA_lateral_entrance_map](results/12_drone_entrances/HiOmi_SiteA_lateral_entrance_map.png)

### HiOmi1_SiteB_gap_entrance_map ($rel)
![HiOmi1_SiteB_gap_entrance_map](results/12_drone_entrances/HiOmi1_SiteB_gap_entrance_map.png)

### HiOmi1_SiteB_lateral_entrance_map ($rel)
![HiOmi1_SiteB_lateral_entrance_map](results/12_drone_entrances/HiOmi1_SiteB_lateral_entrance_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_standard_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi1_SiteB_void_map ($rel)
*(削除済み)*

### HiOmi1_SiteB_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_map ($rel)
*(削除済み)*

### HiOmi_SiteA_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi1_SiteB_void_map ($rel)
*(削除済み)*

### HiOmi1_SiteB_void_vol_impact_map ($rel)
*(削除済み)*

### HiOmi_SiteA_CrossSection_and_3D ($rel)
![HiOmi_SiteA_CrossSection_and_3D](results/05_drone_3d_pockets/HiOmi_SiteA_CrossSection_and_3D.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/05_drone_3d_pockets/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/05_drone_3d_pockets/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/05_drone_3d_pockets/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_CrossSection_and_3D ($rel)
![HiOmi1_SiteB_CrossSection_and_3D](results/05_drone_3d_pockets/HiOmi1_SiteB_CrossSection_and_3D.png)

### HiOmi1_SiteB_void_map ($rel)
![HiOmi1_SiteB_void_map](results/05_drone_3d_pockets/HiOmi1_SiteB_void_map.png)

### HiOmi1_SiteB_void_vol_impact_map ($rel)
![HiOmi1_SiteB_void_vol_impact_map](results/05_drone_3d_pockets/HiOmi1_SiteB_void_vol_impact_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/05_drone_3d_pockets/HiOmi1_SiteB_void_vol_standard_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/09_drone_4x4x2_full/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/09_drone_4x4x2_full/HiOmi1_SiteB_void_vol_standard_map.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/13_drone_siteA_cnoise/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/13_drone_siteA_cnoise/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/13_drone_siteA_cnoise/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/14_drone_edge_filtered/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/14_drone_edge_filtered/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/14_drone_edge_filtered/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_void_map ($rel)
![HiOmi1_SiteB_void_map](results/14_drone_edge_filtered/HiOmi1_SiteB_void_map.png)

### HiOmi1_SiteB_void_vol_impact_map ($rel)
![HiOmi1_SiteB_void_vol_impact_map](results/14_drone_edge_filtered/HiOmi1_SiteB_void_vol_impact_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/14_drone_edge_filtered/HiOmi1_SiteB_void_vol_standard_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/15_drone_siteA_raw_filtered/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/17_drone_siteA_polygon/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/17_drone_siteA_polygon/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/17_drone_siteA_polygon/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/18_drone_poly_outer_filtered/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/18_drone_poly_outer_filtered/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/18_drone_poly_outer_filtered/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_void_map ($rel)
![HiOmi1_SiteB_void_map](results/18_drone_poly_outer_filtered/HiOmi1_SiteB_void_map.png)

### HiOmi1_SiteB_void_vol_impact_map ($rel)
![HiOmi1_SiteB_void_vol_impact_map](results/18_drone_poly_outer_filtered/HiOmi1_SiteB_void_vol_impact_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/18_drone_poly_outer_filtered/HiOmi1_SiteB_void_vol_standard_map.png)

