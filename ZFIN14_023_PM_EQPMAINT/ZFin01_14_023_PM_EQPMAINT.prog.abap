*&---------------------------------------------------------------------*
*& Report ZFIN01_14_023_PM_EQPMAINT
*&---------------------------------------------------------------------*
*& PM 設備維護模組 - 五層互動式報表（OO + WRITE + HIDE + Dialog）
*& Level 1: 工單清單（AFIH+AFKO+QMIH）
*& Level 2: 作業清單（AFVC）
*& Level 3: 設備主檔（EQUI）
*& Level 4: 同類型設備統計 Dialog（技術一：Report 呼叫 Dialog）
*& Level 5: 同類型設備工時統計報表（技術二：Dialog 呼叫 Report）
*&---------------------------------------------------------------------*
REPORT ZFIN01_14_023_PM_EQPMAINT.
TABLES: afih, aufk.  "宣告資料庫表格，供 SELECT-OPTIONS 參考欄位型別

"======================================================================
" SELECTION SCREEN：查詢條件輸入區
" s_iwerk：工廠（必填）
" s_ilart：活動類型（選填，留空代表全選）
" s_iphas：工單階段碼（選填，留空代表全選）
" p_bdonly：只顯示 Breakdown 停機工單的開關
" p_redhr：設備累計工時超過此值時整列標紅（預設 20 小時）
"======================================================================
SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE text-t01.
  SELECT-OPTIONS: s_iwerk FOR afih-iwerk OBLIGATORY,
                  s_ilart FOR afih-ilart,
                  s_iphas FOR afih-iphas.
  PARAMETERS: p_bdonly AS CHECKBOX,
              p_redhr  TYPE i DEFAULT 20.
SELECTION-SCREEN END OF BLOCK b1.

"======================================================================
" 全域變數：用於 HIDE 機制跨層傳遞使用者點選的鍵值
" gv_level：目前所在的報表層次（sy-listi）
" gv_hide_aufnr：被點選工單號碼（供 get_level3 SQL 使用）
" gv_hide_aufpl：被點選工單路由鍵（供 get_level2 查詢使用）
" gv_hide_equnr：被點選設備號碼（供 get_level3 查詢使用）
" gv_hide_iphas：被點選工單階段（供標題列顯示使用）
" gv_hide_eqtyp：被點選設備類型（供第四層同類設備查詢使用）
" gv_hide_total/active/normal：同類設備統計結果，供 Screen 100 欄位顯示
"======================================================================
DATA: gv_level      TYPE sy-listi,
      gv_hide_aufnr TYPE afih-aufnr,
      gv_hide_aufpl TYPE afko-aufpl,
      gv_hide_equnr TYPE afih-equnr,
      gv_hide_iphas TYPE afih-iphas,
      gv_hide_eqtyp TYPE equi-eqtyp,
      gv_hide_total  TYPE string,   "同類設備總台數
      gv_hide_active TYPE string,   "進行中工單台數
      gv_hide_normal TYPE string.   "正常運作台數

"======================================================================
" Class 定義：lcl_report
" 封裝所有商業邏輯，嚴禁 FORM/ENDFORM/PERFORM
" Public Method 說明：
"   constructor         - 初始化私有變數
"   start               - 程式主入口
"   validate_selection  - 驗證查詢條件
"   handle_line_selection - 雙擊事件統一處理器
"   get_level1/2/3      - 各層資料查詢
"   display_level1/2/3  - 各層 WRITE 輸出
"   show_same_type_list - 技術一：同類設備統計計算（供 Screen 100 PBO 呼叫）
"   show_workhour_report - 技術二：工時統計 WRITE 報表（供 Screen 200 PBO 呼叫）
"======================================================================
CLASS lcl_report DEFINITION FINAL.
  PUBLIC SECTION.
    METHODS:
      constructor,
      start,
      validate_selection RETURNING VALUE(rv_ok) TYPE abap_bool,
      handle_line_selection,
      get_level1,
      get_level2 IMPORTING iv_aufpl TYPE afko-aufpl,
      get_level3 IMPORTING iv_equnr TYPE equi-equnr,
      display_level1,
      display_level2,
      display_level3,
      show_same_type_list,    "技術一：查詢同類設備統計，結果存入全域變數供 Screen 欄位使用
      show_workhour_report.   "技術二：輸出同類設備工時統計 WRITE 報表

  PRIVATE SECTION.
    "第一層資料結構：工單清單
    TYPES: BEGIN OF ty_level1,
             aufnr       TYPE afih-aufnr,    "工單號碼
             aufpl       TYPE afko-aufpl,    "作業路由鍵（串接 AFVC 用）
             equnr       TYPE afih-equnr,    "設備號碼
             iwerk       TYPE afih-iwerk,    "工廠
             auart       TYPE aufk-auart,    "工單類型（PM 單別）
             vaplz       TYPE aufk-vaplz,    "主工作中心
             ktext       TYPE aufk-ktext,    "故障描述
             ilart       TYPE afih-ilart,    "活動類型
             iphas       TYPE afih-iphas,    "工單階段碼
             breakdown   TYPE qmih-msaus,    "Breakdown 停機旗標
             total_arbei TYPE afvv-arbei,    "設備累計預計工時（所有工單加總）
           END OF ty_level1.

    "第二層資料結構：作業清單
    TYPES: BEGIN OF ty_level2,
             aufnr TYPE afih-aufnr,   "工單號碼
             aufpl TYPE afko-aufpl,   "作業路由鍵
             equnr TYPE afih-equnr,   "設備號碼
             vornr TYPE afvc-vornr,   "作業序號
             ltxa1 TYPE afvc-ltxa1,   "作業描述
             arbei TYPE afvv-arbei,   "預計工時
             ismnw TYPE afvv-ismnw,   "實際工時
           END OF ty_level2.

    "第三層資料結構：設備主檔
    TYPES: BEGIN OF ty_level3,
             equnr TYPE equi-equnr,   "設備號碼
             eqktx TYPE eqkt-eqktx,   "設備名稱（多語系）
             iloan TYPE afih-iloan,   "安裝號（連結 ILOA）
             tplnr TYPE iloa-tplnr,   "功能位置
             stort TYPE iloa-stort,   "安裝地點
             eqtyp TYPE equi-eqtyp,   "設備類型（供第四層查詢用）
           END OF ty_level3.

    "第四層中間結構：同類設備清單（目前僅供計算使用，未直接輸出）
    TYPES: BEGIN OF ty_same_type,
             equnr      TYPE equi-equnr,    "設備號碼
             stort      TYPE iloa-stort,    "安裝地點
             in_process TYPE abap_bool,     "是否有進行中工單
           END OF ty_same_type.

    "第五層資料結構：工時統計報表
    TYPES: BEGIN OF ty_workhour,
             equnr      TYPE equi-equnr,    "設備號碼
             eqktx      TYPE eqkt-eqktx,    "設備名稱
             total_plan TYPE afvv-arbei,    "累計預計工時
             total_act  TYPE afvv-ismnw,    "累計實際工時
             ratio      TYPE decfloat34,    "效率比 = 實際 ÷ 預計
           END OF ty_workhour.

    "私有內表與成員變數
    DATA: mt_level1      TYPE STANDARD TABLE OF ty_level1,
          mt_level2      TYPE STANDARD TABLE OF ty_level2,
          ms_level3      TYPE ty_level3,
          mv_curr_aufnr  TYPE afih-aufnr,
          mv_show_iwerk  TYPE abap_bool,   "工廠欄位是否逐列顯示
          mv_show_auart  TYPE abap_bool,   "PM單別欄位是否逐列顯示
          mv_show_vaplz  TYPE abap_bool,   "主工作中心欄位是否逐列顯示
          mv_fixed_iwerk TYPE afih-iwerk,  "固定工廠值（單一工廠時）
          mv_fixed_auart TYPE aufk-auart,  "固定PM單別值
          mv_fixed_vaplz TYPE aufk-vaplz.  "固定主工作中心值

    "私有輔助方法
    METHODS:
      write_level1_header,           "輸出第一層標題列與欄位標頭
      write_level2_header,           "輸出第二層標題列與欄位標頭
      write_level3_header,           "輸出第三層標題列
      get_phase_label                "IPHAS 數字碼 → 可讀中英文標記
          IMPORTING iv_iphas        TYPE afih-iphas
          RETURNING VALUE(rv_phase) TYPE string,
      format_text                    "空值保護：空白欄位補上 (未維護)
          IMPORTING iv_text         TYPE string
          RETURNING VALUE(rv_text)  TYPE string.
ENDCLASS.

CLASS lcl_report IMPLEMENTATION.

  "初始化所有私有成員變數
  METHOD constructor.
    CLEAR: mt_level1, mt_level2, ms_level3, mv_curr_aufnr,
           mv_show_iwerk, mv_show_auart, mv_show_vaplz,
           mv_fixed_iwerk, mv_fixed_auart, mv_fixed_vaplz.
  ENDMETHOD.

  "程式主入口：驗證條件 → 取第一層資料 → 顯示第一層
  METHOD start.
    IF me->validate_selection( ) = abap_false.
      RETURN.
    ENDIF.
    me->get_level1( ).
    me->display_level1( ).
  ENDMETHOD.

  "======================================================================
  " validate_selection：驗證 S_ILART 輸入值是否在工廠實際資料中存在
  " 邏輯：
  "   1. 查出該工廠下實際存在的所有 ILART
  "   2. 工廠無任何工單 → 回傳 false
  "   3. S_ILART 留空 → 視為全選，不驗證
  "   4. S_ILART 有值但無交集 → 回傳 false 並提示可用清單
  "======================================================================
  METHOD validate_selection.
    DATA: lt_avail_ilart TYPE SORTED TABLE OF afih-ilart WITH UNIQUE KEY table_line,
          lv_has_match   TYPE abap_bool VALUE abap_false,
          lv_list_text   TYPE string.

    rv_ok = abap_true.

    "查出該工廠下實際存在的活動類型
    SELECT DISTINCT ilart
      FROM afih
      WHERE iwerk IN @s_iwerk
      INTO TABLE @lt_avail_ilart.

    IF lt_avail_ilart IS INITIAL.
      WRITE: / '查無資料：所選工廠目前沒有任何 PM 維修工單（AFIH）。'.
      rv_ok = abap_false.
      RETURN.
    ENDIF.

    "S_ILART 留空視為全選，直接通過
    IF s_ilart[] IS INITIAL.
      RETURN.
    ENDIF.

    "檢核 S_ILART 是否與工廠可用清單有交集
    LOOP AT lt_avail_ilart INTO DATA(lv_ilart).
      IF lv_ilart IN s_ilart.
        lv_has_match = abap_true.
        EXIT.
      ENDIF.
    ENDLOOP.

    IF lv_has_match = abap_true.
      RETURN.
    ENDIF.

    rv_ok = abap_false.

    "組合可用 ILART 清單文字，提示使用者
    LOOP AT lt_avail_ilart INTO lv_ilart.
      IF lv_list_text IS INITIAL.
        lv_list_text = lv_ilart.
      ELSE.
        lv_list_text = |{ lv_list_text }, { lv_ilart }|.
      ENDIF.
    ENDLOOP.

    WRITE: / '輸入條件無對應資料：所選 S_ILART 在目前 S_IWERK 下不存在。'.
    WRITE: / |建議：此工廠可用 ILART 為 [{ lv_list_text }]。|.
    WRITE: / '請調整 S_ILART 或留空（代表全部）後再執行。'.
  ENDMETHOD.

  "======================================================================
  " get_level1：查詢第一層工單清單
  " 設計重點：
  "   1. 單一 JOIN SQL 取回所有原始資料（含每筆作業的 ARBEI）
  "   2. ABAP 內以 HASHED TABLE 累計同設備的 total_arbei
  "   3. SORT + 前一工單比對去重，確保每張工單只出現一列
  "   4. 判斷 AUART/VAPLZ/IWERK 是否為固定值，固定值集中顯示在標題列
  "======================================================================
  METHOD get_level1.
    "中間暫存結構：含每筆作業工時，用於後續累計計算
    TYPES: BEGIN OF ty_level1_raw,
             aufnr     TYPE afih-aufnr,
             aufpl     TYPE afko-aufpl,
             equnr     TYPE afih-equnr,
             iwerk     TYPE afih-iwerk,
             auart     TYPE aufk-auart,
             vaplz     TYPE aufk-vaplz,
             ktext     TYPE aufk-ktext,
             ilart     TYPE afih-ilart,
             iphas     TYPE afih-iphas,
             breakdown TYPE qmih-msaus,
             op_arbei  TYPE afvv-arbei,  "單筆作業預計工時（非累計）
           END OF ty_level1_raw.

    "以設備為 Key 的累計工時暫存表（HASHED TABLE 提升 READ 效能）
    TYPES: BEGIN OF ty_equnr_total,
             equnr       TYPE afih-equnr,
             total_arbei TYPE afvv-arbei,
           END OF ty_equnr_total.

    DATA: lt_level1_raw       TYPE STANDARD TABLE OF ty_level1_raw,
          lt_equnr_total      TYPE HASHED TABLE OF ty_equnr_total WITH UNIQUE KEY equnr,
          lv_prev_aufnr       TYPE afih-aufnr,
          lv_has_iphas_filter TYPE abap_bool.

    CLEAR mt_level1.
    "S_IPHAS 有值才啟用階段過濾，避免 IN 空表導致查無資料
    lv_has_iphas_filter = xsdbool( s_iphas[] IS NOT INITIAL ).

    "主查詢：JOIN 六張表，COALESCE 確保設備號碼優先從 AFIH 取，備援 QMIH
    SELECT afih~aufnr,
           afko~aufpl,
           COALESCE( afih~equnr, qmih~equnr ) AS equnr,
           afih~iwerk,
           aufk~auart,
           aufk~vaplz,
           aufk~ktext,
           afih~ilart,
           afih~iphas,
           qmih~msaus AS breakdown,
           afvv~arbei AS op_arbei
      FROM afih
      INNER JOIN afko ON afko~aufnr = afih~aufnr
      INNER JOIN aufk ON aufk~aufnr = afih~aufnr
      INNER JOIN afvc ON afvc~aufpl = afko~aufpl
      LEFT OUTER JOIN afvv ON afvv~aufpl = afvc~aufpl
                           AND afvv~aplzl = afvc~aplzl
      LEFT OUTER JOIN qmih ON qmih~qmnum = afih~qmnum
      WHERE afih~iwerk IN @s_iwerk
        AND afih~ilart IN @s_ilart
        AND ( @lv_has_iphas_filter = @abap_false OR afih~iphas IN @s_iphas )
        AND ( @p_bdonly = @abap_false OR qmih~msaus = 'X' )
      INTO TABLE @lt_level1_raw.

    SORT lt_level1_raw BY aufnr.

    "逐列處理原始資料：
    "  1. 累計同設備的 ARBEI 到 lt_equnr_total
    "  2. 比對前一工單號碼，相同則跳過（去除作業展開造成的重複列）
    LOOP AT lt_level1_raw INTO DATA(ls_raw).
      IF ls_raw-equnr IS NOT INITIAL.
        READ TABLE lt_equnr_total ASSIGNING FIELD-SYMBOL(<ls_total>)
            WITH TABLE KEY equnr = ls_raw-equnr.
        IF sy-subrc = 0.
          <ls_total>-total_arbei = <ls_total>-total_arbei + ls_raw-op_arbei.
        ELSE.
          INSERT VALUE #( equnr = ls_raw-equnr total_arbei = ls_raw-op_arbei )
              INTO TABLE lt_equnr_total.
        ENDIF.
      ENDIF.

      IF ls_raw-aufnr <> lv_prev_aufnr.
        APPEND VALUE ty_level1(
          aufnr       = ls_raw-aufnr
          aufpl       = ls_raw-aufpl
          equnr       = ls_raw-equnr
          iwerk       = ls_raw-iwerk
          auart       = ls_raw-auart
          vaplz       = ls_raw-vaplz
          ktext       = ls_raw-ktext
          ilart       = ls_raw-ilart
          iphas       = ls_raw-iphas
          breakdown   = ls_raw-breakdown
          total_arbei = 0 ) TO mt_level1.  "total_arbei 先填 0，後續回填
        lv_prev_aufnr = ls_raw-aufnr.
      ENDIF.
    ENDLOOP.

    "回填設備累計工時：將 lt_equnr_total 的計算結果寫回 mt_level1
    LOOP AT mt_level1 ASSIGNING FIELD-SYMBOL(<ls_l1_fill>) WHERE equnr IS NOT INITIAL.
      READ TABLE lt_equnr_total ASSIGNING <ls_total>
          WITH TABLE KEY equnr = <ls_l1_fill>-equnr.
      IF sy-subrc = 0.
        <ls_l1_fill>-total_arbei = <ls_total>-total_arbei.
      ENDIF.
    ENDLOOP.

    "判斷 IWERK/AUART/VAPLZ 是否為固定值
    "若查詢結果只有一種值，則不逐列顯示，改集中在標題列說明
    DATA: lt_iwerk TYPE SORTED TABLE OF afih-iwerk WITH UNIQUE KEY table_line,
          lt_auart TYPE SORTED TABLE OF aufk-auart WITH UNIQUE KEY table_line,
          lt_vaplz TYPE SORTED TABLE OF aufk-vaplz WITH UNIQUE KEY table_line.

    CLEAR: mv_show_iwerk, mv_show_auart, mv_show_vaplz,
           mv_fixed_iwerk, mv_fixed_auart, mv_fixed_vaplz.

    LOOP AT mt_level1 INTO DATA(ls_eval).
      INSERT ls_eval-iwerk INTO TABLE lt_iwerk.
      INSERT ls_eval-auart INTO TABLE lt_auart.
      INSERT ls_eval-vaplz INTO TABLE lt_vaplz.
    ENDLOOP.

    mv_show_iwerk = xsdbool( lines( lt_iwerk ) > 1 ).
    mv_show_auart = xsdbool( lines( lt_auart ) > 1 ).
    mv_show_vaplz = xsdbool( lines( lt_vaplz ) > 1 ).

    "固定值存入成員變數，供標題列顯示使用
    IF mv_show_iwerk = abap_false AND lt_iwerk IS NOT INITIAL.
      READ TABLE lt_iwerk INDEX 1 INTO mv_fixed_iwerk.
    ENDIF.
    IF mv_show_auart = abap_false AND lt_auart IS NOT INITIAL.
      READ TABLE lt_auart INDEX 1 INTO mv_fixed_auart.
    ENDIF.
    IF mv_show_vaplz = abap_false AND lt_vaplz IS NOT INITIAL.
      READ TABLE lt_vaplz INDEX 1 INTO mv_fixed_vaplz.
    ENDIF.

    gv_level = sy-listi.  "記錄目前報表層次
  ENDMETHOD.

  "======================================================================
  " get_level2：依 AUFPL 查詢該工單的所有作業明細
  " iv_aufpl 由 handle_line_selection 從 HIDE 取出後傳入
  "======================================================================
  METHOD get_level2.
    CLEAR mt_level2.

    SELECT afko~aufnr,
           afko~aufpl,
           COALESCE( afih~equnr, qmih~equnr ) AS equnr,
           afvc~vornr,    "作業序號
           afvc~ltxa1,    "作業描述
           afvv~arbei,    "預計工時
           afvv~ismnw     "實際工時
      FROM afko
      INNER JOIN afih ON afih~aufnr = afko~aufnr
      INNER JOIN afvc ON afvc~aufpl = afko~aufpl
      LEFT OUTER JOIN afvv ON afvv~aufpl = afvc~aufpl
                       AND afvv~aplzl = afvc~aplzl
      LEFT OUTER JOIN qmih ON qmih~qmnum = afih~qmnum
      WHERE afko~aufpl = @iv_aufpl
      INTO TABLE @mt_level2.

    "取第一列的工單號碼，供標題列顯示「目前所屬工單」
    IF mt_level2 IS NOT INITIAL.
      READ TABLE mt_level2 INDEX 1 INTO DATA(ls_first).
      IF sy-subrc = 0.
        mv_curr_aufnr = ls_first-aufnr.
      ENDIF.
    ENDIF.

    gv_level = sy-listi.
  ENDMETHOD.

  "======================================================================
  " get_level3：依 EQUNR 查詢設備主檔資料
  " 設計重點：
  "   - 設備名稱優先取系統語言（SY-LANGU），備援英文（'E'）
  "   - 安裝位置透過 AFIH-ILOAN → ILOA 連結取得
  "   - 使用全域變數 gv_hide_aufnr 作為 AFIH LEFT JOIN 的條件
  "======================================================================
  METHOD get_level3.
    CLEAR ms_level3.

    SELECT SINGLE equi~equnr,
                  COALESCE( eqkt_l~eqktx, eqkt_e~eqktx ) AS eqktx,
                  afih~iloan,
                  iloa~tplnr,   "功能位置
                  iloa~stort,   "安裝地點
                  equi~eqtyp    "設備類型（供第四層同類設備查詢用）
      FROM equi
      LEFT OUTER JOIN afih ON afih~aufnr = @gv_hide_aufnr
      LEFT OUTER JOIN iloa ON iloa~iloan = afih~iloan
      LEFT OUTER JOIN eqkt AS eqkt_l ON eqkt_l~equnr = equi~equnr
                                    AND eqkt_l~spras  = @sy-langu   "系統語言優先
      LEFT OUTER JOIN eqkt AS eqkt_e ON eqkt_e~equnr = equi~equnr
                                    AND eqkt_e~spras  = 'E'         "英文備援
      WHERE equi~equnr = @iv_equnr
      INTO @ms_level3.

    gv_level = sy-listi.
  ENDMETHOD.

  "======================================================================
  " display_level1：WRITE 輸出第一層工單清單
  " 設計重點：
  "   - 依 mv_show_auart / mv_show_vaplz 動態決定顯示哪些欄位（四種組合）
  "   - 設備累計工時超過 p_redhr 整列以 COL_NEGATIVE 標紅
  "   - 每列以 HIDE 儲存四個鍵值，供 AT LINE-SELECTION 使用
  "======================================================================
  METHOD display_level1.
    NEW-PAGE.
    me->write_level1_header( ).

    IF mt_level1 IS INITIAL.
      WRITE: / '查無符合條件資料。'.
      IF p_bdonly = abap_true.
        WRITE: / '提示：目前已勾選「只看故障停機」，可先取消勾選再查詢。'.
      ENDIF.
      RETURN.
    ENDIF.

    LOOP AT mt_level1 INTO DATA(ls_l1).
      DATA(lv_plan_hrs) = ls_l1-total_arbei.
      DATA(lv_phase)    = me->get_phase_label( ls_l1-iphas ).

      "超過工時門檻整列標紅，否則恢復預設顏色
      IF lv_plan_hrs > p_redhr.
        FORMAT COLOR COL_NEGATIVE INTENSIFIED ON.
      ELSE.
        FORMAT COLOR OFF.
      ENDIF.

      "依動態欄位旗標決定輸出格式（四種組合）
      IF mv_show_auart = abap_true AND mv_show_vaplz = abap_true.
        WRITE: / ls_l1-aufnr UNDER '工單',
                 ls_l1-equnr UNDER '設備',
                 ls_l1-auart UNDER 'PM單別',
                 ls_l1-vaplz UNDER 'MainWC',
                 ls_l1-ilart UNDER '活動類型',
                 ls_l1-iphas UNDER 'IPHAS',
                 lv_phase    UNDER 'PHAS標記',
                 ls_l1-breakdown UNDER '停機',
                 lv_plan_hrs UNDER '設備累計預計工時',
                 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備故障描述'.
      ELSEIF mv_show_auart = abap_true AND mv_show_vaplz = abap_false.
        WRITE: / ls_l1-aufnr UNDER '工單',
                 ls_l1-equnr UNDER '設備',
                 ls_l1-auart UNDER 'PM單別',
                 ls_l1-ilart UNDER '活動類型',
                 ls_l1-iphas UNDER 'IPHAS',
                 lv_phase    UNDER 'PHAS標記',
                 ls_l1-breakdown UNDER '停機',
                 lv_plan_hrs UNDER '設備累計預計工時',
                 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備故障描述'.
      ELSEIF mv_show_auart = abap_false AND mv_show_vaplz = abap_true.
        WRITE: / ls_l1-aufnr UNDER '工單',
                 ls_l1-equnr UNDER '設備',
                 ls_l1-vaplz UNDER 'MainWC',
                 ls_l1-ilart UNDER '活動類型',
                 ls_l1-iphas UNDER 'IPHAS',
                 lv_phase    UNDER 'PHAS標記',
                 ls_l1-breakdown UNDER '停機',
                 lv_plan_hrs UNDER '設備累計預計工時',
                 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備'.
      ELSE.
        WRITE: / ls_l1-aufnr UNDER '工單',
                 ls_l1-equnr UNDER '設備',
                 ls_l1-ilart UNDER '活動類型',
                 ls_l1-iphas UNDER 'IPHAS',
                 lv_phase    UNDER 'PHAS標記',
                 ls_l1-breakdown UNDER '停機',
                 lv_plan_hrs UNDER '設備累計預計工時',
                 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備故障描述'.
      ENDIF.

      "將本列的四個鍵值以 HIDE 隱藏，AT LINE-SELECTION 時取回
      gv_hide_aufnr = ls_l1-aufnr.
      gv_hide_aufpl = ls_l1-aufpl.
      gv_hide_equnr = ls_l1-equnr.
      gv_hide_iphas = ls_l1-iphas.
      HIDE: gv_hide_aufnr, gv_hide_aufpl, gv_hide_equnr, gv_hide_iphas.
    ENDLOOP.

    FORMAT COLOR OFF.
    SKIP.
    WRITE: / '提示：雙擊任一工單進入第二層（作業清單）'.
  ENDMETHOD.

  "======================================================================
  " display_level2：WRITE 輸出第二層作業清單
  " 實際工時（ISMNW）> 預計工時（ARBEI）時整列標紅
  " 每列以 HIDE 儲存設備號碼，供進入第三層使用
  "======================================================================
  METHOD display_level2.
    NEW-PAGE.
    me->write_level2_header( ).
    DATA(lv_has_overtime) = abap_false.  "是否有超時作業，用於顯示底部說明

    IF mt_level2 IS INITIAL.
      WRITE: / |工單 { gv_hide_aufnr } 查無作業明細。|.
      RETURN.
    ENDIF.

    LOOP AT mt_level2 INTO DATA(ls_l2).
      "格式化工時為 X.Xh 的可讀字串
      DATA(lv_plan_text) = |{ ls_l2-arbei DECIMALS = 1 }h|.
      DATA(lv_act_text)  = |{ ls_l2-ismnw DECIMALS = 1 }h|.

      "超時判斷：實際工時 > 預計工時
      IF ls_l2-ismnw > ls_l2-arbei.
        lv_has_overtime = abap_true.
        FORMAT COLOR COL_NEGATIVE INTENSIFIED ON.
      ELSE.
        FORMAT COLOR OFF.
      ENDIF.

      WRITE: / ls_l2-vornr UNDER '作業',
               ls_l2-ltxa1 UNDER '作業描述',
               lv_plan_text UNDER '預計工時',
               lv_act_text  UNDER '實際工時',
               ls_l2-equnr  UNDER '設備'.

      "儲存設備號碼供第三層使用
      gv_hide_equnr = ls_l2-equnr.
      HIDE gv_hide_equnr.
    ENDLOOP.

    FORMAT COLOR OFF.
    SKIP.

    "有超時作業時，在底部顯示說明文字
    IF lv_has_overtime = abap_true.
      WRITE: / '說明：紅色列表示作業超時（實際工時 > 預計工時）' COLOR COL_NEGATIVE.
      SKIP.
    ENDIF.
    WRITE: / '提示：雙擊任一作業進入第三層（設備主檔）'.
  ENDMETHOD.

  "======================================================================
  " display_level3：WRITE 輸出第三層設備主檔
  " 儲存 EQTYP 到全域變數，供第四層 CALL SCREEN 100 使用
  " 提示使用者可再次雙擊進入第四層同類設備統計
  "======================================================================
  METHOD display_level3.
    NEW-PAGE.
    me->write_level3_header( ).

    IF ms_level3-equnr IS INITIAL.
      WRITE: / |查無設備 { gv_hide_equnr } 主檔資料。|.
      RETURN.
    ENDIF.

    WRITE: / '設備號碼 :', ms_level3-equnr.
    WRITE: / '設備名稱 :', me->format_text( CONV string( ms_level3-eqktx ) ).
    WRITE: / '安裝位置 :', me->format_text( CONV string( ms_level3-tplnr ) ).
    WRITE: / '安裝地點 :', me->format_text( CONV string( ms_level3-stort ) ).
    WRITE: / '設備類型 :', me->format_text( CONV string( ms_level3-eqtyp ) ).

    "將設備類型存入全域變數，供第四層 show_same_type_list 查詢使用
    gv_hide_eqtyp = ms_level3-eqtyp.

    SKIP.
    WRITE: / '提示：再次雙擊可查看同類型設備清單。'.
  ENDMETHOD.

  "======================================================================
  " handle_line_selection：AT LINE-SELECTION 統一事件處理器
  " sy-listi 代表目前所在的報表層次：
  "   0 = 第一層（雙擊工單 → 取第二層作業資料）
  "   1 = 第二層（雙擊作業 → 取第三層設備主檔）
  "   2 = 第三層（雙擊設備 → 技術一：CALL SCREEN 100 跳出 Dialog）
  "   OTHERS = 其他（回到第一層）
  "======================================================================
  METHOD handle_line_selection.
    gv_level = sy-listi.
    CASE gv_level.
      WHEN 0.  "目前在第一層，雙擊後取第二層資料
        IF gv_hide_aufpl IS INITIAL.
          MESSAGE '未取得工單路由鍵值（AUFPL）。' TYPE 'S' DISPLAY LIKE 'E'.
          RETURN.
        ENDIF.
        me->get_level2( iv_aufpl = gv_hide_aufpl ).
        me->display_level2( ).

      WHEN 1.  "目前在第二層，雙擊後取第三層資料
        IF gv_hide_equnr IS INITIAL.
          MESSAGE '未取得設備號碼（EQUNR）。' TYPE 'S' DISPLAY LIKE 'E'.
          RETURN.
        ENDIF.
        me->get_level3( iv_equnr = gv_hide_equnr ).
        me->display_level3( ).

      WHEN 2.  "目前在第三層，雙擊後觸發技術一：呼叫 Dialog Screen 100
        IF gv_hide_eqtyp IS INITIAL.
          MESSAGE '未取得設備類型（EQTYP），無法查詢同類設備。' TYPE 'E'.
          RETURN.
        ENDIF.
        CALL SCREEN 100.  "技術一：Report 呼叫 Dialog

      WHEN OTHERS.  "預期外的層次，重新顯示第一層
        me->get_level1( ).
        me->display_level1( ).
    ENDCASE.
  ENDMETHOD.

  "======================================================================
  " show_same_type_list：技術一 — 同類設備統計計算
  " 由 Screen 100 的 PBO 模組 status_0100 呼叫
  " 功能：查詢同工廠、同設備類型的：
  "   1. 設備總台數（lv_total）
  "   2. 進行中工單台數（IPHAS = '2'，lv_active）
  "   3. 正常運作台數（lv_total - lv_active，lv_normal）
  " 結果存入全域字串變數，供 Screen 100 的 Layout 欄位綁定顯示
  "======================================================================
  METHOD show_same_type_list.

    IF gv_hide_eqtyp IS INITIAL.
      MESSAGE '未取得設備類型（EQTYP），無法查詢同類設備。' TYPE 'E'.
      RETURN.
    ENDIF.

    DATA lv_total  TYPE i.
    DATA lv_active TYPE i.
    DATA lv_normal TYPE i.
    DATA lv_iwerk  TYPE afih-iwerk.

    "先取得這台設備所屬的工廠（確保統計範圍限定在同工廠）
    SELECT SINGLE iwerk FROM afih
      WHERE equnr = @gv_hide_equnr
      INTO @lv_iwerk.

    "查同工廠、同類型設備總台數
    SELECT COUNT( DISTINCT equi~equnr )
      FROM equi
      INNER JOIN afih ON afih~equnr = equi~equnr
      WHERE equi~eqtyp = @gv_hide_eqtyp
        AND afih~iwerk = @lv_iwerk
      INTO @lv_total.

    "查同工廠、同類型、進行中工單台數（IPHAS = '2' 代表執行中）
    SELECT COUNT( DISTINCT afih~equnr )
      FROM afih
      INNER JOIN equi ON equi~equnr = afih~equnr
      WHERE equi~eqtyp = @gv_hide_eqtyp
        AND afih~iwerk = @lv_iwerk
        AND afih~iphas = '2'
      INTO @lv_active.

    "正常運作台數 = 總台數 - 進行中台數（下限為 0，避免負數）
    lv_normal = lv_total - lv_active.
    IF lv_normal < 0.
      lv_normal = 0.
    ENDIF.

    "存入全域變數，供 Screen 100 Layout 的文字欄位綁定顯示
    gv_hide_total  = lv_total.
    gv_hide_active = lv_active.
    gv_hide_normal = lv_normal.

  ENDMETHOD.

  "======================================================================
  " show_workhour_report：技術二 — 同類設備工時統計 WRITE 報表
  " 由 Screen 200 的 PBO 模組 status_0200 呼叫
  " 功能：以設備為單位彙總同類型設備的累計預計/實際工時
  "       計算效率比（實際 ÷ 預計），> 1.0 代表超時，整列標紅
  " 資料表：EQUI + AFIH + AFKO + AFVC + AFVV + EQKT（多語系名稱）
  "======================================================================
  METHOD show_workhour_report.
    DATA: lt_workhour TYPE STANDARD TABLE OF ty_workhour.

    IF gv_hide_eqtyp IS INITIAL.
      MESSAGE '未取得設備類型，無法產生工時統計報表。' TYPE 'E'.
      RETURN.
    ENDIF.

    "以設備為 GROUP BY 單位，加總預計/實際工時
    SELECT equi~equnr,
           COALESCE( eqkt_l~eqktx, eqkt_e~eqktx ) AS eqktx,
           SUM( afvv~arbei ) AS total_plan,   "累計預計工時
           SUM( afvv~ismnw ) AS total_act     "累計實際工時
      FROM equi
      INNER JOIN afih ON afih~equnr = equi~equnr
      INNER JOIN afko ON afko~aufnr = afih~aufnr
      INNER JOIN afvc ON afvc~aufpl = afko~aufpl
      LEFT OUTER JOIN afvv ON afvv~aufpl = afvc~aufpl
                  AND afvv~aplzl = afvc~aplzl
      LEFT OUTER JOIN eqkt AS eqkt_l ON eqkt_l~equnr = equi~equnr
                  AND eqkt_l~spras = @sy-langu
      LEFT OUTER JOIN eqkt AS eqkt_e ON eqkt_e~equnr = equi~equnr
                  AND eqkt_e~spras = 'E'
      WHERE equi~eqtyp = @gv_hide_eqtyp
      GROUP BY equi~equnr, COALESCE( eqkt_l~eqktx, eqkt_e~eqktx )
      INTO TABLE @lt_workhour.

    IF lt_workhour IS INITIAL.
      MESSAGE '查無此設備類型的工時紀錄。' TYPE 'I'.
      RETURN.
    ENDIF.

    "計算效率比：total_plan > 0 才計算，避免除以零
    LOOP AT lt_workhour ASSIGNING FIELD-SYMBOL(<ls_work>).
      IF <ls_work>-total_plan > 0.
        <ls_work>-ratio = <ls_work>-total_act / <ls_work>-total_plan.
      ELSE.
        <ls_work>-ratio = 0.
      ENDIF.
    ENDLOOP.

    "依累計預計工時降序排列，高負荷設備排在前面
    SORT lt_workhour BY total_plan DESCENDING.

    "輸出報表標題與欄位標頭
    NEW-PAGE.
    FORMAT COLOR COL_HEADING INTENSIFIED ON.
    WRITE: / |【工時統計報表】設備類型 { gv_hide_eqtyp }|.
    ULINE.
    WRITE: / '設備代碼', 18 '設備名稱', 70 '累計預計工時', 90 '累計實際工時', 110 '效率比'.
    ULINE.
    FORMAT COLOR OFF.

    "輸出各設備工時資料，效率比 > 1.0 整列標紅
    LOOP AT lt_workhour INTO DATA(ls_work).
      IF ls_work-ratio > 1.
        FORMAT COLOR COL_NEGATIVE INTENSIFIED ON.  "超時設備標紅
      ELSE.
        FORMAT COLOR OFF.
      ENDIF.

      WRITE: / ls_work-equnr UNDER '設備代碼',
               me->format_text( CONV string( ls_work-eqktx ) ) UNDER '設備名稱',
               ls_work-total_plan UNDER '累計預計工時',
               ls_work-total_act  UNDER '累計實際工時',
               |{ ls_work-ratio DECIMALS = 2 }| UNDER '效率比'.
    ENDLOOP.

    FORMAT COLOR OFF.
    SKIP.
    WRITE: / '說明：效率比 > 1 表示實際工時超過預計工時（紅色標示），為高風險設備。'.
  ENDMETHOD.

  "輸出第一層標題列，固定值欄位集中顯示，動態調整欄位標頭
  METHOD write_level1_header.
    FORMAT COLOR COL_HEADING INTENSIFIED ON.
    WRITE: / '【第一層】維修工單清單（AFIH + AFKO）'.
    IF mv_show_iwerk = abap_false AND mv_fixed_iwerk IS NOT INITIAL.
      WRITE: / |查詢工廠：{ mv_fixed_iwerk }|.
    ENDIF.
    IF mv_show_auart = abap_false AND mv_fixed_auart IS NOT INITIAL.
      WRITE: / |固定 PM單別：{ mv_fixed_auart }|.
    ENDIF.
    IF mv_show_vaplz = abap_false AND mv_fixed_vaplz IS NOT INITIAL.
      WRITE: / |固定 MainWC：{ mv_fixed_vaplz }|.
    ENDIF.
    ULINE.
    IF mv_show_auart = abap_true AND mv_show_vaplz = abap_true.
      WRITE: / '工單', 15 '設備', 36 'PM單別', 46 'MainWC', 61 '活動類型',
               73 'IPHAS', 81 'PHAS標記', 106 '停機', 117 '設備累計預計工時', 142 '設備故障描述'.
    ELSEIF mv_show_auart = abap_true AND mv_show_vaplz = abap_false.
      WRITE: / '工單', 15 '設備', 36 'PM單別', 49 '活動類型',
               61 'IPHAS', 69 'PHAS標記', 93 '停機', 105 '設備累計預計工時', 130 '設備故障描述'.
    ELSEIF mv_show_auart = abap_false AND mv_show_vaplz = abap_true.
      WRITE: / '工單', 15 '設備', 36 'MainWC', 49 '活動類型',
               61 'IPHAS', 69 'PHAS標記', 93 '停機', 105 '設備累計預計工時', 130 '設備故障描述'.
    ELSE.
      WRITE: / '工單', 15 '設備', 36 '活動類型', 49 'IPHAS',
               57 'PHAS標記', 83 '停機', 95 '設備累計預計工時', 120 '設備故障描述'.
    ENDIF.
    ULINE.
    FORMAT COLOR OFF.
  ENDMETHOD.

  "輸出第二層標題列，顯示所屬工單號碼與 PHAS 狀態
  METHOD write_level2_header.
    DATA(lv_phase) = me->get_phase_label( gv_hide_iphas ).
    FORMAT COLOR COL_HEADING INTENSIFIED ON.
    WRITE: / |【第二層】工單 { gv_hide_aufnr } 作業清單（AFVC）- { lv_phase }|.
    IF mv_show_auart = abap_false AND mv_fixed_auart IS NOT INITIAL.
      WRITE: / |PM單別：{ mv_fixed_auart }（固定值，不逐列顯示）|.
    ENDIF.
    IF mv_show_iwerk = abap_false AND mv_fixed_iwerk IS NOT INITIAL.
      WRITE: / |作業工廠：{ mv_fixed_iwerk }（固定值，不逐列顯示）|.
    ENDIF.
    ULINE.
    WRITE: / '作業', 10 '作業描述', 55 '預計工時', 69 '實際工時', 83 '設備'.
    ULINE.
    FORMAT COLOR OFF.
  ENDMETHOD.

  "輸出第三層標題列，顯示設備號碼與 PHAS 狀態
  METHOD write_level3_header.
    DATA(lv_phase) = me->get_phase_label( gv_hide_iphas ).
    FORMAT COLOR COL_HEADING INTENSIFIED ON.
    WRITE: / |【第三層】設備主檔（EQUI）- 設備 { gv_hide_equnr } - { lv_phase }|.
    ULINE.
    FORMAT COLOR OFF.
  ENDMETHOD.

  "======================================================================
  " get_phase_label：IPHAS 數字碼 → 可讀文字轉換
  " '0' = Outstanding（開立/規劃中）
  " '2' = In process（執行中）
  " '3','6' = Completed（已完成/結案）
  "======================================================================
  METHOD get_phase_label.
    CASE iv_iphas.
      WHEN '0'.
        rv_phase = 'Outstanding(開立/規劃中)'.
      WHEN '2'.
        rv_phase = 'In process(執行中)'.
      WHEN '3' OR '6'.
        rv_phase = 'Completed(已完成/結案)'.
      WHEN OTHERS.
        rv_phase = 'PHAS?(未定義)'.
    ENDCASE.
  ENDMETHOD.

  "空值保護：輸入為空時補上 (未維護) 提示，避免報表顯示空白欄位
  METHOD format_text.
    rv_text = iv_text.
    IF rv_text IS INITIAL.
      rv_text = '(未維護)'.
    ENDIF.
  ENDMETHOD.

ENDCLASS.

DATA go_report TYPE REF TO lcl_report.  "全域報表物件

"======================================================================
" Screen 100 PBO：技術一 Dialog 畫面的輸出模組
" 設定 GUI Status（含 BACK、STAT 工時統計報表按鈕）
" 呼叫 show_same_type_list 計算同類設備統計，結果存入全域變數
" Screen 100 的 Layout 欄位綁定 gv_hide_* 全域變數顯示統計數值
"======================================================================
MODULE status_0100 OUTPUT.
  SET PF-STATUS 'ZGUI100'.    "載入 GUI Status（含工時統計報表按鈕與返回按鈕）
  SET TITLEBAR  'ZTIT100'.    "設定畫面標題
  go_report->show_same_type_list( ).  "計算同類設備統計數值
ENDMODULE.

"Screen 100 PAI：處理使用者按下按鈕的動作
MODULE user_command_0100 INPUT.
  CASE sy-ucomm.
    WHEN 'STAT'.                    "點擊「工時統計報表」按鈕 → 呼叫 Screen 200（技術二）
      CALL SCREEN 200.
    WHEN 'BACK' OR 'CANC' OR 'EXIT'.  "返回 → 關閉 Dialog，回到第三層報表
      LEAVE TO SCREEN 0.
  ENDCASE.
ENDMODULE.

"======================================================================
" Screen 200 PBO：技術二 Dialog 呼叫 Report 的關鍵模組
" SUPPRESS DIALOG：取消 Screen 200 的畫面繪製（不顯示空白 Screen）
" LEAVE TO LIST-PROCESSING AND RETURN TO SCREEN 0：
"   從 Dialog 切換為 List Processing 模式，允許在 Dialog 內執行 WRITE 輸出
"   AND RETURN TO SCREEN 0：輸出完成後自動返回（不需再按返回鍵）
" 接著呼叫 show_workhour_report 輸出工時統計 WRITE 報表
"======================================================================
MODULE status_0200 OUTPUT.
  SUPPRESS DIALOG.                              "取消 Screen 200 畫面繪製
  LEAVE TO LIST-PROCESSING AND RETURN TO SCREEN 0.  "切換為 List 輸出模式
  go_report->show_workhour_report( ).           "輸出工時統計報表
ENDMODULE.

"程式主進入點
START-OF-SELECTION.
  CREATE OBJECT go_report.  "建立報表物件
  go_report->start( ).      "執行：驗證 → 取資料 → 顯示第一層

"雙擊事件進入點：委派至 Class 的 handle_line_selection 方法
AT LINE-SELECTION.
  go_report->handle_line_selection( ).