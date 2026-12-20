# 🦅 クマタカ（*Nisaetus nipalensis*）狩り場選好性に関する3次元森林構造解析

> **概要**: 地上ハンドヘルドLiDAR（**mapry**）および UAV LiDAR（**DJI Terra: HiOmi / HiOmi1**）の3次元点群データを用い、絶滅危惧IB類クマタカの狩り場選好要因（**① 有効止まり木**・**② 連続林内空隙**・**③ 下層遮蔽率および地表面粗度 VRM**・**④ 広域樹種判別**・**⑤ 林内進入入口**）を解明するための卒業論文リポジトリです。

---

## 🗺️ 研究ロードマップ（これまでの成果 ＆ 今後の解析計画）

```mermaid
flowchart LR
    P1["✅ 1. 中間発表 & データ取得"] --> P2["✅ 2. 止まり木 人間判別確定版"]
    P1 --> P3["✅ 3. 下層遮蔽 & VRM 確立"]
    P1 --> P4["✅ 4. mapry vs UAV 比較"]
    P4 --> P5["✅ 5. 広域 4×4×2 + P99検証"]
    P5 --> P6["✅ 6. 樹種判別 & 進入入口"]
    P2 & P5 --> P6b["✅ 6b. 人間判別止まり木 & ドローン広域止まり木"]
    P5 --> P6c["🔜 6c. 階層別 水平連続空隙（1m刻み + 5階層）"]
    P6b & P6c --> P7["🔜 7. 2-4追加 & 大容量PC VRM/下層"]
    P7 --> P8["🎯 8. 統合解析・卒論執筆"]
```

### ✅ これまで完了した作業
| フェーズ | 内容と確定事項 |
|---|---|
| **① 中間発表・指摘対応** | 中間発表スライド全51枚の英訳完了。先生からの2つの指摘（急斜面正規化の歪み問題・止まり木の水平長2m等の高精度化）を解析方針へ反映。 |
| **② 止まり木抽出（人間判別確定版）** | `v8` 833件の全プロット人間目視判別（Round1/Round2/`v15`）の共通項から止まり木抽出基準を確立（※暫定 `v12` は不採用とし、人間判別ベースの基準を採用）。 |
| **③ 下層遮蔽 & VRM確立** | 急斜面でも歪まない **DTMメッシュ3D法線距離（`0.2〜1.3m`）** と、斜面傾きをキャンセルできる **高解像度CSF-DTM × VRM（3×3窓）** の手法を確立。 |
| **④ センサー比較 & 統一基準** | ドローン vs `mapry` 比較により中下層オクルージョン特性を解明。生態学的事実に合致する **`4×4×2 full`（`2.0×2.0×1.0m`）** を両センサー統一基準に決定。 |
| **⑤ 広域空間構造・樹種・入口** | `HiOmi` / `HiOmi1` 全域で連続空隙・樹種判別（針葉樹/広葉樹）・進入入口（ギャップ＋横向き）を算出。 |
| **⑥ P99検証 & 外縁除外** | 上位1%（66セル）を5項目の客観チェックリストで全数検証し、異常値（41セル）を除外。さらに外縁限界距離（`51.0 m`）に基づく外縁バッファ一律除外版も作成。 |
| **⑦ 人間判別に基づく止まり木再検証 & ドローン広域止まり木** | 全8プロット（`v8` 833件）の人間目視判別（Round1/Round2/`v15` 計577件）から「細く高密度で3D直線的に連続、幅広葉群を除外」の条件を確立し、ドローン広域（`HiOmi` / `HiOmi1`、タイル重複・境界二重カウント排除済み）から **3,143本**（Site A: 1,383本 / Site B: 1,760本）を抽出。1%（32本）目視検証で木部枝81.3%・スコア上位100%的中を確認し、高精度微調整（`Score >= 54.5`）を実施。 |
| **⑧ 階層別 水平連続空隙（進行中）** | 従来の地表接続「連続垂直空隙」に加え、林内を **1m刻み（0–25m）** および **5階層（0–5m / 5–10m / 10–15m / 15–20m / 20m–）** に分割した水平連続性解析を構築。 |

### 🔜 これから実施するタスク（卒論完成まで）
1. **サイトB（`2-4`）ドローンデータ追加 ＆ 精密位置合わせ**: `2-4` のドローン取得後、樹冠・DTM基準で `mapry` と位置合わせし、体積相関（$r$）を再評価する。
2. **大容量メモリPCでの全8プロット下層遮蔽・CSF-VRM算出**: CloudCompare の `Cloud/Mesh Dist`（`0.2〜1.3m`）と高解像度 CSF-DTM を全8プロットで実行し、VRM を集計する。
3. **統合解析（狩り記録有無 × 3D森林構造）**: 止まり木（人間判別確定版）・連続空隙（`4×4×2`）・下層遮蔽・VRM・樹種・進入入口を統合し、狩り場選好性の統計比較（記録あり vs なし）を行う。
4. **卒論執筆時の最終精査**: P99チェックリスト5条件の表現・閾値の最終確認、および `mapry` 単木計測精度検証（24本）の補足整理。

---

## 📌 現在の確定版：広域ドローン 通過可能林内空隙マップ

> [!IMPORTANT]
> **統一基準（2026年12月確定）**
> * **3D連続空隙**: `0.5m` ボクセル / **`4×4×2` (`2.0m × 2.0m × 1.0m`)** / 6近傍 / `0.2m〜CHM` / 地表到達 `<=2.0m`
> * **カラーバー上限**: `2,000 m³`（`≥ 2,000 m³` で上限固定）

### 1. 手動判別確定版（P99上位1% 客観チェックリスト検証）
広域ドローン全域（Site A: 4,439セル、Site B: 2,172セル）のうち上位1%（P99：計66セル）について、120m広域オルソ・30m拡大オルソ・X-Z断面・CloudCompareを用いて以下の5つの客観基準（Yes/No）で全数検証を実施した。
1. **点群連続**: 周辺120m地図で点群の外縁・欠損境界に接していない
2. **森林被覆**: 建物・道路・伐採地・裸地ではなく森林である（人工構造物が混入していないか）
3. **DEM妥当**: 断面X-Zで地表が連続し、急崖・不自然な段差がない
4. **林内構造**: 樹冠下に幹・枝・下層・地表の点群が十分にある（上空の数点だけでスカスカでない）
5. **林分連続**: 林縁や道路などと接続せず周囲と連続した林分の一部である

| サイト | 処理後セル数 ($n$) | 平均 $\pm$ SD ($\text{m}^3$) | 中央値 ($\text{m}^3$) | 空隙率 平均 |
| :--- | :---: | :---: | :---: | :---: |
| **Site A (`HiOmi`)** | **4,409**（30セル除外 / 14セル保持） | 623.33 ± 487.15 | 590.38 | 44.35% |
| **Site B (`HiOmi1`)** | **2,161**（11セル除外 / 11セル保持） | 595.69 ± 528.26 | 515.00 | 39.99% |

![P99確定版 クリーンマップ（左: Site A / 右: Site B）](results/19_drone_p99_final/SiteA_vs_SiteB_final_side_by_side_clean.png)
*図1：P99客観検証後の確定版 通過可能林内空隙体積マップ（除外セルは白抜き・非表示）*

![P99確定版 注釈付きマップ（灰色×: 除外41セル / 青枠: 保持25セル）](results/19_drone_p99_final/SiteA_vs_SiteB_final_side_by_side_annotated.png)
*図2：検証位置の対応図（灰色 `×`＝チェックリストにより除外したPattern A、青枠＝健全な開けた森林として保持したPattern B）*

![P99確定版 サイト別体積分布](results/19_drone_p99_final/SiteA_vs_SiteB_final_distribution.png)
*図3：P99客観検証後のサイト別 通過可能林内空隙体積の分布比較（Site A vs Site B）*

![外縁バッファ前P99確定版 + mapry全プロット位置](results/19_drone_p99_final/SiteA_vs_SiteB_with_mapry_plots.png)
*図4：外縁バッファ除外前のP99確定版空隙マップ上への `mapry` 全プロット重ね合わせ（赤＝狩り記録あり、水色＝狩り記録なし）*

---

### 2. 外縁バッファ一律除外版（真の外縁からの距離 `Edge_Dist ≤ 51.0 m` 除外）
上記P99検証で除外されたPattern Aのうち、最も外縁から遠い限界点（Rank 28: Site A, `Edge_Dist = 51.0 m`）を基準とし、**両サイトの全セルから外縁距離 `51.0 m` 以内を一律除外**した客観空間ルール版。

| サイト | 処理後セル数 ($n$) | 平均 $\pm$ SD ($\text{m}^3$) | 中央値 ($\text{m}^3$) | 空隙率 平均 |
| :--- | :---: | :---: | :---: | :---: |
| **Site A (`HiOmi`)** | **3,247**（1,192セル除外） | 636.86 ± 489.38 | 610.88 | 43.11% |
| **Site B (`HiOmi1`)** | **1,346**（826セル除外） | 538.31 ± 503.78 | 442.75 | 36.39% |

![外縁バッファ一律除外 クリーンマップ](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_clean.png)
*図4：外縁51.0m一律除外後の林内空間マップ（林内コア領域のみ）*

![外縁バッファ一律除外 注釈付きマップ](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_annotated.png)
*図5：外縁51.0m一律除外の除外範囲（灰色＝除外された外縁バッファゾーン）*

![外縁バッファ一律除外 分布図](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_distribution.png)
*図6：外縁51.0m一律除外後のサイト別 通過可能林内空隙体積の分布比較*

---

### 3. ドローン広域 止まり木抽出（人間判別共通項ベース & 1%検証済み）
**目的と背景**: `mapry`（地上LiDAR）全8プロットの全クラスター（`v8` 833件）に対して人間が目視判別（Round 1・Round 2・`v15` 計577件）を実施し、「止まり木」の本質的特徴を定量化した。その結果、止まり木は **① 細く（`Width <= 1.15 m`, `RmsPerp3D <= 0.30 m`）、② 高密度・硬い木部表面（`StdZ <= 0.055 m`）、③ 3D直線的に連続（`Linearity3D >= 0.65`, `Planarity3D <= 0.28`）、④ 地上高 `2.3〜25.5 m`（`v12`の5m下限では低い止まり木を取りこぼしていた）、⑤ 傾き `45.5°` 以下** である一方、**葉群は2D平面状に横に広がる** ことが判明した。

**広域適用とアーティファクト対策**: これをドローン広域点群（`HiOmi` 26タイル / `HiOmi1` 13タイル）へ適用する際、重複タイル（`cloud0_cut*` 等）の除外とタイル境界での二重カウント排除（最近傍タイル中心帰属）を行い、飛行重複帯による直線状の偽陽性を完全に除去した。

| サイト | 抽出本数（P99全域） | 密度（本/ha） | コア森林（>51m） | 1%目視検証（n=32） |
| :--- | :---: | :---: | :---: | :---: |
| **Site A (`HiOmi`)** | **1,383** | 31.37 本/ha | 1,151 本（35.48 本/ha） | 木部枝 85.7% / 止まり木 42.9% |
| **Site B (`HiOmi1`)** | **1,760** | 81.44 本/ha | 1,218 本（90.49 本/ha） | 木部枝 77.8% / 止まり木 27.8% |

> **精度検証と微調整**: 1%層化サンプリング（32本）の目視確認では、葉群混入をわずか `12.5%`（4/32）に抑制し、木部枝として `81.3%`（26/32）を正確に捕捉した。さらに `CompositeScore >= 54.5 & Linearity3D >= 0.86 & Planarity3D <= 0.11` による微調整では、人間確定「止まり木」を **100%（11/11）保持** したまま下位ノイズを除外できることを確認した。

![ドローン止まり木 点分布マップ（51mバッファなし・P99全域）](results/21_drone_perches/Drone_Perches_PointMap_NoEdgeBuffer_P99Full.png)
*図7：51m外縁バッファ制限なし（P99クリーン全域）のドローン止まり木 点分布マップ（Site A vs Site B）*

![ドローン止まり木 10m密度マップ（51mバッファなし・P99全域）](results/21_drone_perches/Drone_Perches_10m_Density_Map.png)
*図8：51m外縁バッファ制限なし（P99クリーン全域）の10mメッシュ別 止まり木密度マップ（Site A vs Site B）*

---

### 4. 階層別 水平連続空隙解析（`0–25m` 1m刻みスライス ＋ 5mごと5階層）
**目的と手法**: 従来の「地表接続（垂直方向）の連続空隙」に加え、クマタカが**どの高さの層を水平方向に長距離移動・滑空できるか**を評価するため、林内を地上高 `0–25 m` の範囲で **1m刻み（25層：`5×5`配置）** および **5mごとの5階層（`0–5m`, `5–10m`, `10–15m`, `15–20m`, `20m–`）** に分割し、`4×4×2`（`2.0m × 2.0m × 1.0m`）ウィンドウの水平連結性（通過可能面積率・最大連結回廊シェア・連結塊ごとの色分け・層厚濃淡）を解析した。

**主な知見（生態学的解釈）**:
- **下層（`0–5m`）と中層（`5–10m`）**: `0–2m` は低木・地形により分断（通過率 `6.8〜18.8%`）されているが、`3〜10m` 帯に入ると林冠下・幹間の空間が一気に開け、最大通過率 **`61.6%`（Site A）/ `57.1%`（Site B）**、単一の最大連結回廊が全体の **約86〜94%** を占める広大な水平飛行回廊が形成される。
- **林冠下〜林冠層（`10–25m`）**: `15m` を超えると枝葉の閉鎖により急激に水平連結性が低下し（`15–20m` で通過率 `31.9〜35.3%`、`20m–` で `~10%`）、林冠上部では孤立した林冠ギャップのみが点在する構造へ変化する。

| 階層（5m刻み） | Site A 通過可能率 / 最大連結シェア | Site B 通過可能率 / 最大連結シェア | 空間構造の特徴 |
| :--- | :---: | :---: | :--- |
| **`0–5 m`（下層）** | 70.1% / 93.3% | 67.3% / 88.6% | `0–2m`は低木で分断、`3–5m`で大きく連結 |
| **`5–10 m`（中層）** | **71.2% / 94.0%** | **66.5% / 85.8%** | 林内最大の水平連続飛行回廊（平均層厚 `3.8〜3.9m`） |
| **`10–15 m`（林冠下）** | 54.8% / 76.7% | 56.6% / 76.1% | 樹冠下部が入り始め連結が徐々に分割 |
| **`15–20 m`（林冠下部）** | 31.9% / 41.2% | 35.3% / 23.6% | 連続回廊が途切れ複数ポケットへ分断 |
| **`20 m–`（林冠上部）** | 10.2% / 8.9% | 9.8% / 5.3% | 孤立した樹冠ギャップのみ残存 |

![5m階層別 水平連続回廊マップ（連結成分色分け）](results/22_drone_horizontal_void/SiteA_vs_SiteB_5mStrata_ConnectedCorridors.png)
*図9：5階層別（0–5m〜20m–）水平連結回廊マップ（同一色＝水平に途切れず連結している空間、濃青＝最大連結回廊）*

![5m階層別 層厚5色分けマップ](results/22_drone_horizontal_void/SiteA_vs_SiteB_5mStrata_Thickness_ColorCoded.png)
*図10：5階層別（0–5m〜20m–）層厚5色分けマップ（1m=水色 / 2m=緑 / 3m=黄 / 4m=橙 / 5m=赤紫）*

![高さ別 水平連結性プロファイル（0–25m）](results/22_drone_horizontal_void/SiteA_vs_SiteB_Horizontal_Profile_Chart.png)
*図11：1m刻み（0–25m）の通過可能面積率（左）および最大連結回廊シェア（右）の垂直プロファイル*

![Site A 1m細切り水平連続マップ（0–25m）](results/22_drone_horizontal_void/HiOmi_SiteA_1m_Slices_Grid.png)
*図12：Site A（HiOmi）1m刻み細切り水平連続空間マップ（0–1m〜24–25m 全25層）*

![Site B 1m細切り水平連続マップ（0–25m）](results/22_drone_horizontal_void/HiOmi1_SiteB_1m_Slices_Grid.png)
*図13：Site B（HiOmi1）1m刻み細切り水平連続空間マップ（0–1m〜24–25m 全25層）*

---

### 5. `5–15 m` 水平連続空隙重ね合わせ ＆ `CHM (DSM - DTM)` ＆ 大径木（`DBH >= 60 cm`）マップ
- **`5–15 m` 重ね合わせマップ**: クマタカの主な林内飛翔帯である `5–15 m`（1m×10層）について、各平面位置で何m分の連続空間が重なっているかを濃淡で表示。
- **CHM（`DSM - DTM`, 0.5 m解像度）**: 両サイトの樹冠高モデルを構築し、Geoラスター（`.asc`）および比較マップとして出力。
- **胸高直径（`1.3 m`）`60 cm` 以上 大径木マップ**: 地上 `0.8–4.5 m` の幹連続性・`1.0–1.8 m` での厳密なKåsa円フィッティングおよび上層幹径整合により大径木候補を抽出し、**4階級（`60–75 cm`・`75–90 cm`・`90–120 cm`・`120 cm+`）** に色分けして可視化（`drone_chm_5_15m_dbh60/`）。

![5-15m水平空隙重ね合わせマップ（色分け版）](results/23_chm_515_dbh60/SiteA_vs_SiteB_5to15m_Void_Overlay_ColorCoded.png)
*図14：5–15m 水平連続空隙の重ね合わせマップ（水色 1–2m / 緑 3–4m / 黄 5–6m / 橙 7–8m / 赤 9–10m）*

![CHM比較マップ（Site A vs Site B）](results/23_chm_515_dbh60/SiteA_vs_SiteB_CHM_Map.png)
*図15：樹冠高モデル CHM（DSM - DTM、0.5m解像度）のサイト間比較*

![DBH 60cm以上 大径木色別マップ（プロット位置付き）](results/23_chm_515_dbh60/SiteA_vs_SiteB_DBH60cm_BigTrees_WithPlots.png)
*図16：胸高直径（1.3m）60cm以上の大径木候補 4階級色分け ＋ mapryプロット位置（赤枠＝記録あり / 青枠＝記録なし）*

---

### 6. 止まり木密度 × 樹種判別（針葉樹林 vs 広葉樹林）重ね合わせ解析
10mメッシュ単位で「ドローン抽出止まり木密度」と「樹種判別（針葉樹 vs 広葉樹）」を空間結合し、どちらの林相で止まり木が多いかを定量比較（`drone_perch_vs_species/`）。

| サイト | 針葉樹林（`本/ha` / 出現セル率） | 広葉樹林（`本/ha` / 出現セル率） | 広葉樹 / 針葉樹 比 |
| :--- | :---: | :---: | :---: |
| **Site A (`HiOmi`)** | `25.01 本/ha` (560本 / 22.39ha, 18.6%) | **`44.37 本/ha`** (701本 / 15.80ha, 27.6%) | **1.77 倍** |
| **Site B (`HiOmi1`)** | `64.50 本/ha` (703本 / 10.90ha, 36.3%) | **`110.39 本/ha`** (935本 / 8.47ha, 52.1%) | **1.71 倍** |
| **両サイト合計** | `37.94 本/ha` (1,263本 / 33.29ha, 24.4%) | **`67.41 本/ha`** (1,636本 / 24.27ha, 36.1%) | **1.78 倍** |

![止まり木密度 × 樹種重ね合わせマップ](results/24_perch_vs_species/SiteA_vs_SiteB_Perch_on_Species_Overlay.png)
*図17：針葉樹林（緑）vs 広葉樹林（淡黄）上への止まり木密度重ね合わせマップ ＆ 林相別止まり木密度比較グラフ*

---

### 7. プロット `2-1` 追加後 ドローン vs `mapry` 連続空隙比較（順位相関・一致度評価）
`2-1` の実位置特定を反映し、全7プロット（Site A: `1-1〜1-4` / Site B: `2-1, 2-2, 2-3`）の `4×4×2 full` 連続空隙体積を再集計した。レンジの広いデータの影響を受けにくい **スピアマン順位相関係数（$\rho$）** と、手法間誤差（$\text{m}^3$）を示す **RMSE・MAE** を併用している。

- **Pearson $r = 0.9875$ / Spearman $\rho = 0.8571$ / RMSE $= 66.22\text{ m}^3$ / MAE $= 48.50\text{ m}^3$**（$n = 7$）

![ドローン vs mapry 4x4x2 相関散布図（2-1追加・Spearman対応）](results/25_drone_vs_mapry_v2/Drone_vs_Mapry_4x4x2_Correlation_With_2_1_v2_GroundDTM.png)
*図18：プロット 2-1 追加後のドローン vs mapry 連続空隙一致度（Pearson $r$・Spearman $\rho$・RMSE・MAE）*

---

### 8. `0–10 m` 水平連続空隙・地形（尾根/谷・傾斜角）・3D法線距離 下層植生密度
- **`0–10 m` 水平連続空隙重ね合わせマップ**: 地上 `0–10 m`（1 m × 10層）の通過可能厚みを5色で可視化。
- **尾根/谷マップ（TPI）＆ 傾斜角マップ**: UAV `1.0 m` DTM（森林下高精細地表）から TPI（尾根/谷）および傾斜角（5階級）を算出。
- **非正規化 3D法線距離 下層植生密度（全8プロット）**: 標高正規化を行わず、DTM 3Dメッシュへの最短法線距離 `0.20–1.30 m` 層を切り出し、3Dボクセル占有率・点密度を比較。

![0-10m水平空隙重ね合わせマップ](results/26_void_0to10m/SiteA_vs_SiteB_0to10m_Void_Overlay_ColorCoded.png)
*図19：0–10m 水平連続空隙重ね合わせマップ（水色 1–2m / 緑 3–4m / 黄 5–6m / 橙 7–8m / 赤 9–10m）*

![尾根谷地形分類マップ](results/27_terrain_slope/SiteA_vs_SiteB_Ridge_Valley_Landform_Map.png)
*図20：1.0m UAV DTM による尾根・谷地形分類マップ（TPI + 10m等高線 + 全8プロット）*

![傾斜角マップ](results/27_terrain_slope/SiteA_vs_SiteB_Slope_Angle_Map.png)
*図21：1.0m UAV DTM による斜面傾斜角マップ（0–15° / 15–25° / 25–35° / 35–45° / 45°+）*

![DTM 3D法線距離 下層植生密度](results/28_understory_3d_dtm/Understory_3D_NormalDist_Density_All8Plots.png)
*図22：DTM最短3D法線距離（0.20–1.30m）による非正規化 下層植生密度比較（全8プロット）*

---

### 9. C2M 3D法線距離 下層遮蔽率（NRD）＆ 統合統計解析・4類型トリアージマップ（`merged_13_14` 一本化版）
- **全8プロット ＆ 広域UAV C2M NRD（`0.20–1.30 m`）**: Open3D BVH を用い、0.5m DTM メッシュへの符号付き3D法線距離から下層植生遮蔽率 `NRD` を算出（Site A 平均 `46.3%` / Site B 平均 `42.2%`）。
- **統合統計解析（`1-3`・`1-4` 統合 `n=6`、Spearman $|\rho| \ge 0.80$ 重複除外後 12 独立変数）**:
  - **最も強く分離した 2 変数（$|r_{rb}| = 1.000, p = 0.100$）**: **樹冠高のばらつき（`chm_std`：`5.10 m` vs `2.99 m`）** と **最寄り進入入口距離（`dist_entrance_min`：`25.5 m` vs `53.9 m`）**。上位 2 変数 CART 交差検証正答率は **`100.0%`**。
  - **下層遮蔽率（UAV NRD `10m/15m`）**: 効果量 $|r_{rb}| = 0.778$（狩りあり中央値 `57.0%` vs なし `37.3%`）と上位に浮上。

![全8プロット C2M NRD 比較図](results/28_understory_3d_dtm/Fig_All8Plots_C2M_NRD_Summary_For_Professor.png)
*図23：全8プロット C2M（3D法線距離 0.20–1.30m）下層植生遮蔽率 NRD の比較（棒グラフ＋1m平面図）*

![広域UAV C2M NRD マップ](results/28_understory_3d_dtm/SiteA_vs_SiteB_WideArea_C2M_NRD_Map.png)
*図24：広域UAV C2M 下層植生遮蔽率 NRD マップ（青＝疎 / 黄＝中 / 赤＝密 ＋ 全プロット位置）*

![精選独立変数 群間比較箱ひげ図](results/29_multiscale_threshold_triage/fig2_nrd_boxplots.png)
*図25：NRD統合・重複除外後の独立変数による群間比較（箱ひげ図＋全プロット点）*

![広域PCAバイプロット](results/29_multiscale_threshold_triage/fig3_nrd_pca_biplot.png)
*図26：広域背景PCA（25m移動窓・NRD統合版）とプロット投影*

![独立上位2変数 CART決定木](results/29_multiscale_threshold_triage/fig4_nrd_cart.png)
*図27：独立上位2変数（CHM標準偏差 × 最寄り入口距離）による決定木（LOOCV 100.0%）*

![4類型トリアージマップ試作](results/29_multiscale_threshold_triage/fig5_triage_map_SiteA_vs_SiteB.png)
*図28：4類型トリアージマップ試作（保全・最優先間伐・中長期誘導・対象外）*

![空隙不足量マップ](results/29_multiscale_threshold_triage/fig6_void_deficit_map_SiteA_vs_SiteB.png)
*図29：間伐優先エリア（Type B）における 3D連続空隙不足量 $\Delta V$ マップ*

---

## 📂 過去の作業・他解析の記録（クリックで開閉）

<details>
<summary><b>🗺️ 第0〜1章：中間発表前の方針 ＆ 止まり木抽出の進化（v8 → v12確定）</b></summary>

- **中間発表前（v3〜v8）**: 地上LiDAR（`mapry`）を用い、`4×4×1`（`2.0×2.0×0.5m`）連続空隙・初期止まり木・DTM標高正規化（`Z - DTM`）で解析。
- **v9→v12の改良**: 葉群誤検出・境界エッジ・急傾斜枯死木を排除するため、ギャップ補完3Dクラスタリング＋PCA直線性＋プロット端1m除外＋直上/直下クリア＋傾き45°以下＋4ボクセル以上＋水平長1.5m以上を統合し、**`v12`** を最終確定版とした。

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

</details>

<details>
<summary><b>⛰️ 第2章：急斜面における下層遮蔽率（0.2〜1.3m）と地表粗度（VRM）</b></summary>

- **下層遮蔽率**: 座標軸を回転・正規化せず、穴のない `DTM mesh` への **3D符号付き最短法線距離（CloudCompare `Cloud/Mesh Dist`）** で `0.2〜1.3m` 層を切り出し集計（先行検証: `1-1` = 22.66%, `1-2` = 35.79%）。
- **地表粗度（VRM）**: `CSF` で落葉落枝込みの高解像度DTMを作成し、斜面の傾きを除去できる **VRM（Vector Ruggedness Measure; 3×3移動窓・5%トリム平均併用）** で算出（先行テスト: `1-1` が `1-2` の約3.6倍）。

</details>

<details>
<summary><b>📊 第3章-1：ドローン vs mapry 同一プロット連続空隙比較（相関散布図）</b></summary>

- 樹冠上端（CHM）以下のみに限定して比較した結果、**割合相関 $r = 0.716$（$R^2 = 0.512$）、体積相関 $r = 0.371$（$R^2 = 0.137$）**。
- 稜線・開けた林分（`1-3`, `1-4`）では一致度が高い一方、針葉樹林や中層混雑林（`1-1`, `2-3`）では上空照射のオクルージョンによりドローンが空隙を過大評価する傾向を確認。

![ドローン vs mapry 相関散布図](results/04_drone_vs_mapry/drone_vs_mapry_scatter.png)

</details>

<details>
<summary><b>🧪 第3章-2（過去の試行錯誤）：5×5×2版・未フィルタ版・初期エッジ/ポリゴン除去テスト</b></summary>

- **`5×5×2`（`2.5×2.5×1.0m`）試行**: `mapry` 上で狩り記録プロット（`1-1`, `1-3`, `2-1`）まで `0.0 m³` となり生態学的事実と矛盾したため棄却し、`4×4×2` に統一。
- **`09_drone_4x4x2_full` 未フィルタ版**: 外縁・急崖の極端な高値（最大2,931 m³）によりカラーバーが圧縮されていたため、P99客観検証へ移行。

| 5×5×2 空隙率 (Site A) | 5×5×2 空隙率 (Site B) |
|---|---|
| ![HiOmi 552](results/05_drone_3d_pockets/HiOmi_SiteA_void_map.png) | ![HiOmi1 552](results/05_drone_3d_pockets/HiOmi1_SiteB_void_map.png) |

| 4×4×2 未フィルタ 体積強調 (Site A) | 4×4×2 未フィルタ 体積強調 (Site B) |
|---|---|
| ![HiOmi 09](results/09_drone_4x4x2_full/HiOmi_SiteA_void_vol_impact_map.png) | ![HiOmi1 09](results/09_drone_4x4x2_full/HiOmi1_SiteB_void_vol_impact_map.png) |

| 14: 自動エッジ除去 (Site A) | 18: ポリゴン外Tukey除去 (Site A) |
|---|---|
| ![HiOmi 14](results/14_drone_edge_filtered/HiOmi_SiteA_void_vol_standard_map.png) | ![HiOmi 18](results/18_drone_poly_outer_filtered/HiOmi_SiteA_void_vol_standard_map.png) |

</details>

<details>
<summary><b>🚪 第3章-3：林内進入入口抽出（樹冠ギャップ入口 ＋ 斜面横向き入口）</b></summary>

- `4×4×2 full` の連続空隙に直接接続する進入経路を抽出（外周10m除外）。`v2` では `DCHM <= 2.0m` の開放空間基準を統合し、`HiOmi`（サイトA）でギャップのみ `134`・横向きのみ `222`・両方 `145` メッシュ、`HiOmi1`（サイトB）で `49`・`109`・`74` メッシュを検出。

| 入り口統合マップ v2 (Site A) | 入り口統合マップ v2 (Site B) |
|---|---|
| ![HiOmi 入り口統合 v2](results/16_drone_entrances_v2/HiOmi_SiteA_combined_entrance_map.png) | ![HiOmi1 入り口統合 v2](results/16_drone_entrances_v2/HiOmi1_SiteB_combined_entrance_map.png) |

| ギャップ単独 v2 (Site A) | 横向き単独 v2 (Site A) |
|---|---|
| ![HiOmi ギャップ v2](results/16_drone_entrances_v2/HiOmi_SiteA_gap_entrance_map.png) | ![HiOmi 横向き v2](results/16_drone_entrances_v2/HiOmi_SiteA_lateral_entrance_map.png) |

</details>

<details>
<summary><b>🌲 第4章：広域ドローン 樹種判別（針葉樹 vs 広葉樹）</b></summary>

- UAV点群の **RGB色（正規化緑度 `ExG`・明度）＋ 樹冠形状（CHM凹凸）＋ レーザー地表透過率** を統合し、10mメッシュ単位で分類（`HiOmi`: 針葉樹 52.1% / 広葉樹 38.5%、`HiOmi1`: 針葉樹 51.9% / 広葉樹 40.3%）。

| 樹種判別マップ (Site A) | 樹種判別マップ (Site B) |
|---|---|
| ![HiOmi 樹種](results/10_drone_tree_species/HiOmi_SiteA_species_map.png) | ![HiOmi1 樹種](results/10_drone_tree_species/HiOmi1_SiteB_species_map.png) |

</details>

<details>
<summary><b>📁 リポジトリ構成・全ソースコード・ドキュメント一覧</b></summary>

| フォルダ / ファイル | 中身（日本語案内） |
| :--- | :--- |
| **`scripts/01_perch_extraction/v12_final/`** | **【確定版】止まり木抽出スクリプト**（`v12`） |
| **`scripts/02_mapry_validation/`** | 地上LiDAR（`mapry`）単木計測 vs 現地調査24本の精度検証 |
| **`scripts/03_understory_and_vrm/`** | 下層遮蔽率（`0.2〜1.3m`）および 地表面粗度（`VRM 3×3`） |
| **`scripts/04_drone_vs_mapry/`** | ドローン vs `mapry` 連続空隙比較・相関散布図 |
| **`scripts/08_mapry_4x4x2_full/`** | **【確定版】`mapry` 3D連続空隙（`4×4×2 full`）** |
| **`scripts/09_drone_4x4x2_full/`** | **【確定版】広域ドローン 3D連続空隙（`4×4×2 full`）** |
| **`scripts/10_drone_tree_species/`** | **【確定版】広域ドローン 10mメッシュ樹種判別** |
| **`scripts/12_drone_entrances/`** | 林内進入入口抽出（ギャップ＋横向き） |
| **`scripts/19_drone_p99_final/`** | **【確定版】P99上位1%（66セル）客観チェックリスト検証 & 最終クリーニング** |
| **`scripts/20_drone_edge_buffer/`** | **外縁バッファ一律除外版（`Edge_Dist <= 51.0 m` 除外）** |
| **`docs/`** | [全会話の完全記録](docs/01_CONVERSATION_FLOW_AND_SUMMARY.md) / [確定仕様・参考文献](docs/02_FINAL_DECISIONS_AND_METHODS.md) / [全コード一覧](docs/03_ALL_SOURCE_CODES.md) |
| **`kumataka_thesis_summary.html`** | Chrome用ビジュアルまとめページ（`open_in_chrome.bat` で起動） |

</details>

---

<details>
<summary><b>🆕 自動追加された最新マップ一覧（クリックで開閉）</b></summary>

## 🆕 自動追加された最新マップ一覧
### HiOmi_SiteA_CrossSection_and_3D ($rel)
![HiOmi_SiteA_CrossSection_and_3D](results/05_drone_3d_pockets/HiOmi_SiteA_CrossSection_and_3D.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/05_drone_3d_pockets/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/05_drone_3d_pockets/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_CrossSection_and_3D ($rel)
![HiOmi1_SiteB_CrossSection_and_3D](results/05_drone_3d_pockets/HiOmi1_SiteB_CrossSection_and_3D.png)

### HiOmi1_SiteB_void_vol_impact_map ($rel)
![HiOmi1_SiteB_void_vol_impact_map](results/05_drone_3d_pockets/HiOmi1_SiteB_void_vol_impact_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/05_drone_3d_pockets/HiOmi1_SiteB_void_vol_standard_map.png)

### Plot1_1-1_CrossSection_and_3D ($rel)
![Plot1_1-1_CrossSection_and_3D](results/05_drone_3d_pockets/Plot1_1-1_CrossSection_and_3D.png)

### Plot4_1-4_CrossSection_and_3D ($rel)
![Plot4_1-4_CrossSection_and_3D](results/05_drone_3d_pockets/Plot4_1-4_CrossSection_and_3D.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/09_drone_4x4x2_full/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/09_drone_4x4x2_full/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_void_map ($rel)
![HiOmi1_SiteB_void_map](results/09_drone_4x4x2_full/HiOmi1_SiteB_void_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/09_drone_4x4x2_full/HiOmi1_SiteB_void_vol_standard_map.png)

### HiOmi_SiteA_passable_area_map ($rel)
![HiOmi_SiteA_passable_area_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_passable_area_map.png)

### HiOmi_SiteA_passable_area_map_fine ($rel)
![HiOmi_SiteA_passable_area_map_fine](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_passable_area_map_fine.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/11_drone_4x4x2_siteA_cut/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi_SiteA_combined_entrance_map ($rel)
![HiOmi_SiteA_combined_entrance_map](results/12_drone_entrances/HiOmi_SiteA_combined_entrance_map.png)

### HiOmi_SiteA_gap_entrance_map ($rel)
![HiOmi_SiteA_gap_entrance_map](results/12_drone_entrances/HiOmi_SiteA_gap_entrance_map.png)

### HiOmi_SiteA_lateral_entrance_map ($rel)
![HiOmi_SiteA_lateral_entrance_map](results/12_drone_entrances/HiOmi_SiteA_lateral_entrance_map.png)

### HiOmi1_SiteB_combined_entrance_map ($rel)
![HiOmi1_SiteB_combined_entrance_map](results/12_drone_entrances/HiOmi1_SiteB_combined_entrance_map.png)

### HiOmi1_SiteB_gap_entrance_map ($rel)
![HiOmi1_SiteB_gap_entrance_map](results/12_drone_entrances/HiOmi1_SiteB_gap_entrance_map.png)

### HiOmi1_SiteB_lateral_entrance_map ($rel)
![HiOmi1_SiteB_lateral_entrance_map](results/12_drone_entrances/HiOmi1_SiteB_lateral_entrance_map.png)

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

### HiOmi1_SiteB_void_map ($rel)
![HiOmi1_SiteB_void_map](results/14_drone_edge_filtered/HiOmi1_SiteB_void_map.png)

### HiOmi1_SiteB_void_vol_impact_map ($rel)
![HiOmi1_SiteB_void_vol_impact_map](results/14_drone_edge_filtered/HiOmi1_SiteB_void_vol_impact_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/14_drone_edge_filtered/HiOmi1_SiteB_void_vol_standard_map.png)

### HiOmi_SiteA_void_map ($rel)
![HiOmi_SiteA_void_map](results/15_drone_siteA_raw_filtered/HiOmi_SiteA_void_map.png)

### HiOmi_SiteA_void_vol_impact_map ($rel)
![HiOmi_SiteA_void_vol_impact_map](results/15_drone_siteA_raw_filtered/HiOmi_SiteA_void_vol_impact_map.png)

### HiOmi_SiteA_void_vol_standard_map ($rel)
![HiOmi_SiteA_void_vol_standard_map](results/15_drone_siteA_raw_filtered/HiOmi_SiteA_void_vol_standard_map.png)

### HiOmi1_SiteB_gap_entrance_map ($rel)
![HiOmi1_SiteB_gap_entrance_map](results/16_drone_entrances_v2/HiOmi1_SiteB_gap_entrance_map.png)

### HiOmi1_SiteB_lateral_entrance_map ($rel)
![HiOmi1_SiteB_lateral_entrance_map](results/16_drone_entrances_v2/HiOmi1_SiteB_lateral_entrance_map.png)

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

### HiOmi1_SiteB_void_map ($rel)
![HiOmi1_SiteB_void_map](results/18_drone_poly_outer_filtered/HiOmi1_SiteB_void_map.png)

### HiOmi1_SiteB_void_vol_impact_map ($rel)
![HiOmi1_SiteB_void_vol_impact_map](results/18_drone_poly_outer_filtered/HiOmi1_SiteB_void_vol_impact_map.png)

### HiOmi1_SiteB_void_vol_standard_map ($rel)
![HiOmi1_SiteB_void_vol_standard_map](results/18_drone_poly_outer_filtered/HiOmi1_SiteB_void_vol_standard_map.png)

### HiOmi_SiteA_final_map_annotated ($rel)
![HiOmi_SiteA_final_map_annotated](results/19_drone_p99_final/HiOmi_SiteA_final_map_annotated.png)

### HiOmi_SiteA_final_map_clean ($rel)
![HiOmi_SiteA_final_map_clean](results/19_drone_p99_final/HiOmi_SiteA_final_map_clean.png)

### HiOmi1_SiteB_final_map_annotated ($rel)
![HiOmi1_SiteB_final_map_annotated](results/19_drone_p99_final/HiOmi1_SiteB_final_map_annotated.png)

### HiOmi1_SiteB_final_map_clean ($rel)
![HiOmi1_SiteB_final_map_clean](results/19_drone_p99_final/HiOmi1_SiteB_final_map_clean.png)

### SiteA_vs_SiteB_with_mapry_plots_20261207_163702 ($rel)
![SiteA_vs_SiteB_with_mapry_plots_20261207_163702](results/19_drone_p99_final/SiteA_vs_SiteB_with_mapry_plots_20261207_163702.png)

### SiteA_vs_SiteB_edge_cleaned_annotated_20261207_160432 ($rel)
![SiteA_vs_SiteB_edge_cleaned_annotated_20261207_160432](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_annotated_20261207_160432.png)

### SiteA_vs_SiteB_edge_cleaned_annotated_20261207_163641 ($rel)
![SiteA_vs_SiteB_edge_cleaned_annotated_20261207_163641](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_annotated_20261207_163641.png)

### SiteA_vs_SiteB_edge_cleaned_clean_20261207_160432 ($rel)
![SiteA_vs_SiteB_edge_cleaned_clean_20261207_160432](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_clean_20261207_160432.png)

### SiteA_vs_SiteB_edge_cleaned_clean_20261207_163641 ($rel)
![SiteA_vs_SiteB_edge_cleaned_clean_20261207_163641](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_clean_20261207_163641.png)

### SiteA_vs_SiteB_edge_cleaned_distribution_20261207_160432 ($rel)
![SiteA_vs_SiteB_edge_cleaned_distribution_20261207_160432](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_distribution_20261207_160432.png)

### SiteA_vs_SiteB_edge_cleaned_distribution_20261207_163641 ($rel)
![SiteA_vs_SiteB_edge_cleaned_distribution_20261207_163641](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_distribution_20261207_163641.png)

### SiteA_vs_SiteB_with_mapry_plots_20261207_182103 ($rel)
![SiteA_vs_SiteB_with_mapry_plots_20261207_182103](results/19_drone_p99_final/SiteA_vs_SiteB_with_mapry_plots_20261207_182103.png)

### SiteA_vs_SiteB_with_mapry_plots_20261208_131431 ($rel)
![SiteA_vs_SiteB_with_mapry_plots_20261208_131431](results/19_drone_p99_final/SiteA_vs_SiteB_with_mapry_plots_20261208_131431.png)

### SiteA_vs_SiteB_edge_cleaned_annotated_20261208_011414 ($rel)
![SiteA_vs_SiteB_edge_cleaned_annotated_20261208_011414](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_annotated_20261208_011414.png)

### SiteA_vs_SiteB_edge_cleaned_clean_20261208_011414 ($rel)
![SiteA_vs_SiteB_edge_cleaned_clean_20261208_011414](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_clean_20261208_011414.png)

### SiteA_vs_SiteB_edge_cleaned_distribution_20261208_011414 ($rel)
![SiteA_vs_SiteB_edge_cleaned_distribution_20261208_011414](results/20_drone_edge_buffer/SiteA_vs_SiteB_edge_cleaned_distribution_20261208_011414.png)

### kumataka_442_diagonal_concept ($rel)
![kumataka_442_diagonal_concept](results/kumataka_442_diagonal_concept.png)

### SiteA_vs_SiteB_5to15m_Void_Overlay_ColorCoded ($rel)
![SiteA_vs_SiteB_5to15m_Void_Overlay_ColorCoded](results/23_chm_515_dbh60/SiteA_vs_SiteB_5to15m_Void_Overlay_ColorCoded.png)

### SiteA_vs_SiteB_5to15m_Void_Overlay ($rel)
![SiteA_vs_SiteB_5to15m_Void_Overlay](results/23_chm_515_dbh60/SiteA_vs_SiteB_5to15m_Void_Overlay.png)

</details>

### fig1_nrd_heatmap ($rel)
![fig1_nrd_heatmap](results/29_multiscale_threshold_triage/fig1_nrd_heatmap.png)

### SiteA_vs_SiteB_Species_1m_Map ($rel)
![SiteA_vs_SiteB_Species_1m_Map](results/10_drone_tree_species/SiteA_vs_SiteB_Species_1m_Map.png)

### SiteA_vs_SiteB_Species_1m_Map ($rel)
![SiteA_vs_SiteB_Species_1m_Map](results/24_perch_vs_species/SiteA_vs_SiteB_Species_1m_Map.png)

### SiteA_vs_SiteB_Perch_on_Species_1m_Overlay ($rel)
![SiteA_vs_SiteB_Perch_on_Species_1m_Overlay](results/10_drone_tree_species/SiteA_vs_SiteB_Perch_on_Species_1m_Overlay.png)

### SiteA_vs_SiteB_Perch_on_Species_1m_Overlay ($rel)
![SiteA_vs_SiteB_Perch_on_Species_1m_Overlay](results/24_perch_vs_species/SiteA_vs_SiteB_Perch_on_Species_1m_Overlay.png)

### SiteA_vs_SiteB_0to10m_Void_Overlay_Monochrome ($rel)
![SiteA_vs_SiteB_0to10m_Void_Overlay_Monochrome](results/26_void_0to10m/SiteA_vs_SiteB_0to10m_Void_Overlay_Monochrome.png)

### SiteA_vs_SiteB_0to10m_Void_Overlay_Monochrome ($rel)
![SiteA_vs_SiteB_0to10m_Void_Overlay_Monochrome](results/22_drone_horizontal_void/SiteA_vs_SiteB_0to10m_Void_Overlay_Monochrome.png)

