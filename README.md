
# SAP ABAP PM 設備維護報表系統 (Equipment Maintenance Report)
## 專案簡介
本專案以 **SAP GBI（Global Bike Inc.）** 訓練系統為基礎，針對 **工廠維護（Plant Maintenance, PM）模組**，完全使用 ABAP 從零開發的客製化報表系統。

本系統核心價值在於解決工廠實務上「報表資訊過於分散」的痛點。藉由程式邏輯還原了 SAP 核心 T-Code **IW38 (工單清單) / IW33 (工單顯示) / IE03 (設備顯示)** 的資料關聯，將原本需要多個畫面切換的查詢動作，整合成單一的下鑽式（Drill-down）互動報表。讓使用者能從「維修工單」一路下鑽至「作業明細」與「設備主檔」

### 🚀 開發時程與版本演進
專案依據開發階段與導入的技術，分為三個獨立的程式實作
1. **期中版：Classic List 三層架構 (`ZMID14_023_PM_EQPMAINT.prog.abap`)**
   - 使用傳統的 `WRITE` 與 `HIDE` 分頁技術，實現工單、作業、設備的三層基礎鑽取。
   - 包含基礎的 Selection Screen 驗證與 Open SQL 多表 JOIN 操作。
2. **期末版一：Dialog 五層架構 (`ZFin01_14_023_PM_EQPMAINT.prog.abap`)**
   - 延續 Classic List，但深度整合 Dialog Screen (Module Pool)。
   - 實作 Level 4「同類型設備統計」與 Level 5「工時效率交叉報表」，結合了 *Report 呼叫 Dialog* 以及 *Dialog 返回呼叫 Report* 的混合技術。
3. **期末版二：OO ALV Grid 最終優化版 (`ZFin02_14_023_PM_EQPMAINT.prog.abap`)**
   - 捨棄傳統 `WRITE`，全面重構並導入 Object-Oriented ABAP。
   - 結合 `CL_GUI_ALV_GRID` 與各層獨立的 Dialog Screen Containers (`Screen 100/200/300`)。
   - 利用專屬的 Event Handler 類別來解耦處理 ALV 的 `DOUBLE_CLICK` 事件。


## 🛠 技術萃取與亮點

| 技術領域 | 應用說明 |
|------|------|
| **Architecture (物件導向)** | 採用 Local Class (`LCL_REPORT` & `LCL_EVENT_HANDLER`) 封裝所有商業邏輯與狀態。嚴格避免使用巨集或 `FORM/PERFORM`，提升程式碼模組化、可讀性與未來擴充性。 |
| **UI Context (報表呈現)** | 完整體現 ABAP 畫面的演化史：從原生的 **Classic List (WRITE/HIDE/AT LINE-SELECTION)** 分頁，進階至強大的 **OO ALV Grid (`CL_GUI_ALV_GRID`)**，並精確處理物件的生命週期與資料更新 (`refresh_table_display`)。 |
| **Dialog Programming** | 大量運用 **Module Pool** 技術，建立 Screen 100/200/300 實現跳窗互動 (Modal Dialog) 與 Custom Container 佈局。利用 PBO/PAI 模組精準控制畫面跳轉與 `Set PF-Status / Titlebar` GUI 狀態整合。 |
| **Open SQL (資料庫存取)** | 熟練運用 Open SQL 設計高難度的查詢效能，透過 `INNER JOIN` 與 `LEFT OUTER JOIN` 一次性精確串接高達 9 張 PM 模組核心表：`AFIH`, `AFKO`, `AUFK` (工單); `AFVC`, `AFVV` (作業與工時); `QMIH` (通知單停機狀態); `EQUI`, `ILOA`, `EQKT` (設備主檔與語系)。並使用 `COALESCE` 等現代語法處理資料備援容錯。 |
| **Data Visualization** | 實作了依據業務邏輯的**自訂條件標色機制**：如設定 `ROWCOLOR` 型別處理在累計工時超標或作業超時（實際>預計）時，將該 ALV 列動態渲染為告警紅色 (`C610`)。 |

---

## 🔍 功能模組說明

###  Selection Screen (查詢條件)
- **工廠代碼 (IWERK)**：必填過濾條件（以 `DL00` 為預設驗證環境）。
- **活動類型 (ILART)**：選填。內建動態檢核，會自動查詢該工廠存在哪些可用維修代碼並即時阻擋不合理輸入。
- **篩選開關**：提供「只顯示 Breakdown (故障停機) 工單」與「自訂紅燈警告預計工時門檻」的快速選項。

###  鑽取式報表架構 (Drill-Down Data Level)
這是一個樹狀查詢結構，使用者可藉由點擊/雙擊報表行來逐層展開：
* **Level 1: 工單清單 (Order List)**
    * 提供宏觀的維修任務總覽。動態計算出每台設備包含的**總累計預計工時**，若超出使用者定義的門檻則整列標紅（高負荷設備）。並具備欄位優化機制，若某查詢結果的「工廠」或「單別」為單一固定值，會自動從逐列欄位中隱藏，改為集中顯示在標題列。
* **Level 2: 作業明細清單 (Operation List)**
    * 針對被點擊工單展開所有相關的維修步驟（Operations）。此層重點關注工廠執行效率，若該步驟的「實際工時 (`ISMNW`)」大於「預計工時 (`ARBEI`)」，系統會將該列呈現告警色。
* **Level 3: 設備主檔資訊 (Equipment Master)**
    * 總結該工單/作業針對的機器設備詳情。支援多語系設備名稱抓取（優先抓取目前的 `sy-langu`，若未維護則優雅地切換至英文 `E` 備援），並提供設備的功能位置 (`TPLNR`) 與設備類型 (`EQTYP`) 等特徵。

* **Level 4 & 5 (期末 ZFin01 版本專屬進階實作)**
    * **統計對話框 (Level 4)**：雙擊設備後彈出 Modal Screen，即時 SQL 統計在此工廠內「同類型設備 (`EQTYP`)」的總備品數量、正在發包執行維修中的數量，以及計算出現正正常運作的數量。
    * **工時交叉報表 (Level 5)**：點擊彈出視窗的自訂按鈕後，透過變更畫面輸出控制的方式，列出廠區內所有同類型設備各自的總累計工時，與其「工時效率比（實際/預計）」。



## 📊 ER Model 資料表關聯圖

### 期中專案
<details>
<summary>點擊展開：期中版 ER 圖 (Classic List)</summary>

![ER Diagram Mid](ZMID14_023_PM_EQPMAINT/ZMID14_023_PM_EQPMAINT_ER圖.png)
</details>

### 期末專案
<details>
<summary>點擊展開：期末版 ER 圖 (ALV Grid/Dialog)</summary>

![ER Diagram Final](ZFIN14_023_PM_EQPMAINT/ZFin14_023_PM_EQPMAINT_ER圖.png)
</details>



## 📁 專案檔案結構

| 目錄/檔案路徑 | 說明 |
|------|------|
| **`ZMID14_023_PM_EQPMAINT/`** | **期中版：三層 Classic List 報表** |
| ├── `ZMID14_023_PM_EQPMAINT.prog.abap` | 期中版主程式源碼 |
| ├── `ZMID14_023_PM_EQPMAINT.pdf` | 期中專案報告與系統設計文件 |
| └── `ZMID14_023_PM_EQPMAINT_ER圖.png` | 期中版資料表關聯圖 |
| **`ZFIN14_023_PM_EQPMAINT/`** | **期末版：五層 OO/ALV/Dialog 互動報表** |
| ├── `ZFin01_14_023_PM_EQPMAINT.prog.abap` | 五層報表源碼 (技術核心實證) |
| ├── `ZFin02_14_023_PM_EQPMAINT.prog.abap` | ALV Grid 最終優化版程式源碼 |
| ├── `ZFin14_023_PM_EQPMAINT.pdf` | 期末專案報告與開發紀錄 |
| └── `ZFin14_023_PM_EQPMAINT_ER圖.png` | 期末版資料表關聯圖 |

---

## 🤖 AI 協同開發紀錄 (GenAI Integration)

在開發此專案的過程中，結合了 **Perplexity AI** 與 **GitHub Copilot** 進行協同開發與除錯

- **架構設計**：與 AI 討論 OO ABAP 的類別封裝與設計模式。
- **問題排查**：請 AI 協助分析 SQL 效能瓶頸，以及處理 `INNER JOIN` 與 `LEFT OUTER JOIN` 的資料對應問題。
- **介面優化**：與 AI 探討 ALV 的 `ROWCOLOR` 型別處理與 Dialog PBO/PAI 畫面控制的最佳實踐。
*(詳細的 Prompt 與互動除錯歷程可參閱各目錄內的 PDF 報告文件)*

