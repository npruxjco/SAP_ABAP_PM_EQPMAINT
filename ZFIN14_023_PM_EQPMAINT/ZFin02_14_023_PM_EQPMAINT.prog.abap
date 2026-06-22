*&---------------------------------------------------------------------*
*& Report ZFIN02_14_023_PM_EQPMAINT
*&---------------------------------------------------------------------*
*& PM 設備維護模組 - 三層互動式報表（OO ALV + Dialog Screen）
*& Level 1: 工單清單（AFIH+AFKO+QMIH）→ Screen 100
*& Level 2: 作業清單（AFVC）          → Screen 200
*& Level 3: 設備主檔（EQUI）          → Screen 300
*& 升級重點：從 WRITE+HIDE 改為 OO ALV Grid，每層各自對應一個 Dialog Screen
*&---------------------------------------------------------------------*
REPORT ZFIN02_14_023_PM_EQPMAINT.
TYPE-POOLS: lvc.        "載入 ALV Layout/FieldCatalog 相關型別定義
TABLES: afih, aufk.    "宣告資料庫表格，供 SELECT-OPTIONS 參考欄位型別

"======================================================================
" SELECTION SCREEN：查詢條件輸入區
" s_iwerk：工廠（必填），s_ilart：活動類型，s_iphas：工單階段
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
" 全域變數：用於跨 Screen 傳遞使用者點選的鍵值
" gv_level：目前報表層次（保留供相容用）
" gv_hide_aufnr：被點選工單號碼（供 get_level3 JOIN 條件使用）
" gv_hide_aufpl：被點選作業路由鍵（供 get_level2 查詢使用）
" gv_hide_equnr：被點選設備號碼（供 get_level3 查詢使用）
" gv_hide_iphas：被點選工單階段（供標題列顯示使用）
"======================================================================
DATA: gv_level      TYPE sy-listi,
      gv_hide_aufnr TYPE afih-aufnr,
      gv_hide_aufpl TYPE afko-aufpl,
      gv_hide_equnr TYPE afih-equnr,
      gv_hide_iphas TYPE afih-iphas.

"DEFERRED 宣告：因 lcl_event_handler 需引用 lcl_report，
"必須先用 DEFERRED 讓編譯器知道 lcl_report 之後會定義
CLASS lcl_report DEFINITION DEFERRED.

"======================================================================
" Class lcl_event_handler：ALV Grid 雙擊事件處理器
" 設計目的：將 ALV 的 double_click 事件與 lcl_report 的業務邏輯解耦
" 每個 ALV Grid（第一層、第二層）各建立一個獨立的 handler 物件
" mv_level 記錄此 handler 屬於哪一層，傳入 handle_alv_double_click
"======================================================================
CLASS lcl_event_handler DEFINITION FINAL.
  PUBLIC SECTION.
    METHODS:
      constructor                      "初始化：綁定 report 物件與所屬層次
          IMPORTING io_report TYPE REF TO lcl_report
                    iv_level  TYPE i,
      on_double_click                  "雙擊事件：轉發給 lcl_report 處理
          FOR EVENT double_click OF cl_gui_alv_grid
          IMPORTING e_row e_column.
  PRIVATE SECTION.
    DATA: mo_report TYPE REF TO lcl_report,  "指向主報表物件
          mv_level  TYPE i.                  "此 handler 所屬的報表層次（1或2）
ENDCLASS.

"======================================================================
" Class lcl_report：主報表邏輯
" 封裝所有商業邏輯與 ALV 顯示，嚴禁 FORM/ENDFORM/PERFORM
" 升級重點：
"   - 三層各使用 cl_gui_alv_grid 取代 WRITE 輸出
"   - 每層對應一個 Dialog Screen（100/200/300）
"   - 雙擊透過 lcl_event_handler → handle_alv_double_click 處理
"   - 顏色改用 row_color 欄位（LVC 色碼 C610）取代 FORMAT COLOR
"======================================================================
CLASS lcl_report DEFINITION FINAL.
  PUBLIC SECTION.
    METHODS:
      constructor,                     "初始化所有私有變數
      start,                           "程式主入口：驗證 → 取資料 → 呼叫 Screen 100
      validate_selection               "驗證查詢條件
          RETURNING VALUE(rv_ok) TYPE abap_bool,
      get_level1,                      "查詢第一層工單清單資料
      get_level2                       "查詢第二層作業清單資料
          IMPORTING iv_aufpl TYPE afko-aufpl,
      get_level3                       "查詢第三層設備主檔資料
          IMPORTING iv_equnr TYPE equi-equnr,
      display_level1,                  "建立/更新第一層 ALV Grid（Screen 100）
      display_level2,                  "建立/更新第二層 ALV Grid（Screen 200）
      display_level3,                  "建立/更新第三層 ALV Grid（Screen 300）
      handle_alv_double_click          "ALV 雙擊統一處理器：依層次取資料並跳 Screen
          IMPORTING iv_level TYPE i
                    iv_row   TYPE i.

  PRIVATE SECTION.
    "第一層資料結構：工單清單
    "新增 phase_text（IPHAS 可讀文字）、row_color（ALV 列色碼）
    TYPES: BEGIN OF ty_level1,
             aufnr       TYPE afih-aufnr,    "工單號碼
             aufpl       TYPE afko-aufpl,    "作業路由鍵
             equnr       TYPE afih-equnr,    "設備號碼
             iwerk       TYPE afih-iwerk,    "工廠
             auart       TYPE aufk-auart,    "工單類型（PM 單別）
             vaplz       TYPE aufk-vaplz,    "主工作中心
             ktext       TYPE aufk-ktext,    "故障描述
             ilart       TYPE afih-ilart,    "活動類型
             iphas       TYPE afih-iphas,    "工單階段碼
             phase_text  TYPE string,        "IPHAS 對應的可讀中文標記
             breakdown   TYPE qmih-msaus,    "Breakdown 停機旗標
             total_arbei TYPE afvv-arbei,    "設備累計預計工時
             row_color   TYPE c LENGTH 4,    "ALV 列顏色（C610=紅，空=預設）
           END OF ty_level1.

    "第二層資料結構：作業清單（新增 row_color）
    TYPES: BEGIN OF ty_level2,
             aufnr     TYPE afih-aufnr,   "工單號碼
             aufpl     TYPE afko-aufpl,   "作業路由鍵
             equnr     TYPE afih-equnr,   "設備號碼
             vornr     TYPE afvc-vornr,   "作業序號
             ltxa1     TYPE afvc-ltxa1,   "作業描述
             arbei     TYPE afvv-arbei,   "預計工時
             ismnw     TYPE afvv-ismnw,   "實際工時
             row_color TYPE c LENGTH 4,   "超時標紅色碼
           END OF ty_level2.

    "第三層資料結構：設備主檔
    TYPES: BEGIN OF ty_level3,
             equnr TYPE equi-equnr,   "設備號碼
             eqktx TYPE eqkt-eqktx,   "設備名稱（多語系）
             iloan TYPE afih-iloan,   "安裝號
             tplnr TYPE iloa-tplnr,   "功能位置
             stort TYPE iloa-stort,   "安裝地點
             eqtyp TYPE equi-eqtyp,   "設備類型
           END OF ty_level3.

    "私有內表、物件與成員變數
    DATA: mt_level1      TYPE STANDARD TABLE OF ty_level1,
          mt_level2      TYPE STANDARD TABLE OF ty_level2,
          mt_level3      TYPE STANDARD TABLE OF ty_level3, "供 ALV 顯示用的單筆包裝表
          ms_level3      TYPE ty_level3,
          mv_curr_aufnr  TYPE afih-aufnr,
          mv_show_iwerk  TYPE abap_bool,
          mv_show_auart  TYPE abap_bool,
          mv_show_vaplz  TYPE abap_bool,
          mv_fixed_iwerk TYPE afih-iwerk,
          mv_fixed_auart TYPE aufk-auart,
          mv_fixed_vaplz TYPE aufk-vaplz,
          "ALV 容器與 Grid 物件（每層各一組）
          mo_cc_alv1     TYPE REF TO cl_gui_custom_container,  "Screen 100 容器
          mo_cc_alv2     TYPE REF TO cl_gui_custom_container,  "Screen 200 容器
          mo_cc_alv3     TYPE REF TO cl_gui_custom_container,  "Screen 300 容器
          mo_alv1        TYPE REF TO cl_gui_alv_grid,          "第一層 ALV Grid
          mo_alv2        TYPE REF TO cl_gui_alv_grid,          "第二層 ALV Grid
          mo_alv3        TYPE REF TO cl_gui_alv_grid,          "第三層 ALV Grid
          mo_handler1    TYPE REF TO lcl_event_handler,        "第一層雙擊 handler
          mo_handler2    TYPE REF TO lcl_event_handler,        "第二層雙擊 handler
          mv_alv3_ready  TYPE abap_bool,                       "第三層是否已初始化
          "Screen Layout 中 Custom Container 的名稱（對應 Screen Painter 設定）
          mv_cc_alv1_name TYPE scrfname VALUE 'CC_ALV1',
          mv_cc_alv2_name TYPE scrfname VALUE 'CC_ALV2',
          mv_cc_alv3_name TYPE scrfname VALUE 'CC_ALV3'.

    METHODS:
      get_phase_label                  "IPHAS 數字碼 → 可讀中英文標記
          IMPORTING iv_iphas        TYPE afih-iphas
          RETURNING VALUE(rv_phase) TYPE string.
ENDCLASS.

CLASS lcl_report IMPLEMENTATION.

  "初始化所有私有成員變數
  METHOD constructor.
    CLEAR: mt_level1, mt_level2, ms_level3, mv_curr_aufnr,
           mv_show_iwerk, mv_show_auart, mv_show_vaplz,
           mv_fixed_iwerk, mv_fixed_auart, mv_fixed_vaplz.
  ENDMETHOD.

  "程式主入口：驗證 → 取第一層資料 → 呼叫 Screen 100 顯示 ALV
  METHOD start.
    IF me->validate_selection( ) = abap_false.
      RETURN.
    ENDIF.
    me->get_level1( ).
    me->display_level1( ).
    CALL SCREEN 100.  "進入第一層 Dialog Screen
  ENDMETHOD.

  "======================================================================
  " validate_selection：驗證 S_ILART 輸入值是否在工廠實際資料中存在
  " 邏輯：
  "   1. 查出該工廠下實際存在的所有 ILART
  "   2. 工廠無任何工單 → 回傳 false
  "   3. S_ILART 留空 → 視為全選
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
  " 與 Q1 相同的資料邏輯，額外新增：
  "   - phase_text 回填（LOOP 呼叫 get_phase_label）
  "   - row_color 設定（C610 = ALV 紅色，取代 FORMAT COLOR）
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

    "以設備為 Key 的累計工時暫存表
    TYPES: BEGIN OF ty_equnr_total,
             equnr       TYPE afih-equnr,
             total_arbei TYPE afvv-arbei,
           END OF ty_equnr_total.

    DATA: lt_level1_raw       TYPE STANDARD TABLE OF ty_level1_raw,
          lt_equnr_total      TYPE HASHED TABLE OF ty_equnr_total WITH UNIQUE KEY equnr,
          lv_prev_aufnr       TYPE afih-aufnr,
          lv_has_iphas_filter TYPE abap_bool.

    CLEAR mt_level1.
    "S_IPHAS 有值才啟用階段過濾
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

    "逐列處理：累計同設備 ARBEI + 去除重複工單列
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
          total_arbei = 0 ) TO mt_level1.
        lv_prev_aufnr = ls_raw-aufnr.
      ENDIF.
    ENDLOOP.

    "回填設備累計工時
    LOOP AT mt_level1 ASSIGNING FIELD-SYMBOL(<ls_l1_fill>) WHERE equnr IS NOT INITIAL.
      READ TABLE lt_equnr_total ASSIGNING <ls_total>
          WITH TABLE KEY equnr = <ls_l1_fill>-equnr.
      IF sy-subrc = 0.
        <ls_l1_fill>-total_arbei = <ls_total>-total_arbei.
      ENDIF.
    ENDLOOP.

    "回填 IPHAS 可讀文字到 phase_text 欄位
    LOOP AT mt_level1 ASSIGNING FIELD-SYMBOL(<ls_l1_phase>).
      <ls_l1_phase>-phase_text = me->get_phase_label( <ls_l1_phase>-iphas ).
    ENDLOOP.

    "設定 ALV 列顏色：累計工時超過門檻標 C610（紅色），否則清空
    LOOP AT mt_level1 ASSIGNING FIELD-SYMBOL(<ls_l1_color>).
      IF <ls_l1_color>-total_arbei > p_redhr.
        <ls_l1_color>-row_color = 'C610'.  "C610 = ALV 紅色底色
      ELSE.
        CLEAR <ls_l1_color>-row_color.
      ENDIF.
    ENDLOOP.

    "判斷 IWERK/AUART/VAPLZ 是否為固定值（單一值則不逐列顯示）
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

    IF mv_show_iwerk = abap_false AND lt_iwerk IS NOT INITIAL.
      READ TABLE lt_iwerk INDEX 1 INTO mv_fixed_iwerk.
    ENDIF.
    IF mv_show_auart = abap_false AND lt_auart IS NOT INITIAL.
      READ TABLE lt_auart INDEX 1 INTO mv_fixed_auart.
    ENDIF.
    IF mv_show_vaplz = abap_false AND lt_vaplz IS NOT INITIAL.
      READ TABLE lt_vaplz INDEX 1 INTO mv_fixed_vaplz.
    ENDIF.

    gv_level = sy-listi.
  ENDMETHOD.

  "======================================================================
  " get_level2：依 AUFPL 查詢作業明細
  " 新增：查詢後立即計算 row_color（實際工時 > 預計工時 → 標紅）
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

    "取第一列工單號碼供標題顯示使用
    IF mt_level2 IS NOT INITIAL.
      READ TABLE mt_level2 INDEX 1 INTO DATA(ls_first).
      IF sy-subrc = 0.
        mv_curr_aufnr = ls_first-aufnr.
      ENDIF.
    ENDIF.

    "設定 ALV 列顏色：實際工時 > 預計工時 → 超時標紅
    LOOP AT mt_level2 ASSIGNING FIELD-SYMBOL(<ls_l2_color>).
      IF <ls_l2_color>-ismnw > <ls_l2_color>-arbei.
        <ls_l2_color>-row_color = 'C610'.
      ELSE.
        CLEAR <ls_l2_color>-row_color.
      ENDIF.
    ENDLOOP.

    gv_level = sy-listi.
  ENDMETHOD.

  "======================================================================
  " get_level3：依 EQUNR 查詢設備主檔
  " 設備名稱優先取系統語言，備援英文
  " 安裝位置透過 AFIH-ILOAN → ILOA 連結取得
  "======================================================================
  METHOD get_level3.
    CLEAR ms_level3.

    SELECT SINGLE equi~equnr,
                  COALESCE( eqkt_l~eqktx, eqkt_e~eqktx ) AS eqktx,
                  afih~iloan,
                  iloa~tplnr,
                  iloa~stort,
                  equi~eqtyp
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
  " display_level1：建立第一層 ALV Grid（Screen 100 的 CC_ALV1 容器）
  " 設計重點：
  "   - 首次執行才 CREATE OBJECT，避免重複建立容器（SAP GUI 會報錯）
  "   - ls_layout-info_fname = 'ROW_COLOR'：告知 ALV 以此欄位決定列顏色
  "   - ROW_COLOR 欄位設 no_out = 'X'：隱藏不顯示給使用者
  "   - 雙擊事件由 mo_handler1 處理，傳入 iv_level = 1
  "======================================================================
  METHOD display_level1.
    DATA: lt_fcat   TYPE lvc_t_fcat,
          ls_layout TYPE lvc_s_layo.

    IF mt_level1 IS INITIAL.
      MESSAGE '查無符合條件資料。' TYPE 'I'.
      RETURN.
    ENDIF.

    "首次進入 Screen 100 才建立容器與 ALV Grid 物件
    IF mo_cc_alv1 IS INITIAL.
      CREATE OBJECT mo_cc_alv1 EXPORTING container_name = mv_cc_alv1_name.
      CREATE OBJECT mo_alv1    EXPORTING i_parent       = mo_cc_alv1.
      "建立事件 handler 並綁定到 mo_alv1 的 double_click 事件
      CREATE OBJECT mo_handler1 EXPORTING io_report = me iv_level = 1.
      SET HANDLER mo_handler1->on_double_click FOR mo_alv1.
    ENDIF.

    "指定 ROW_COLOR 欄位為列顏色來源
    ls_layout-info_fname = 'ROW_COLOR'.

    "定義欄位目錄（FieldCatalog）
    lt_fcat = VALUE lvc_t_fcat(
      ( fieldname = 'ROW_COLOR'   no_out    = 'X' )              "隱藏色碼欄位
      ( fieldname = 'AUFNR'       coltext   = '工單'       outputlen = 14 )
      ( fieldname = 'EQUNR'       coltext   = '設備'       outputlen = 18 )
      ( fieldname = 'AUART'       coltext   = 'PM單別'     outputlen = 8  )
      ( fieldname = 'VAPLZ'       coltext   = 'MainWC'               )
      ( fieldname = 'ILART'       coltext   = '活動類型'   outputlen = 8  )
      ( fieldname = 'IPHAS'       coltext   = 'IPHAS'      outputlen = 8  )
      ( fieldname = 'PHASE_TEXT'  coltext   = 'PHAS標記'   outputlen = 18 )
      ( fieldname = 'BREAKDOWN'   coltext   = '停機'       outputlen = 8  )
      ( fieldname = 'TOTAL_ARBEI' coltext   = '設備累計預計工時' outputlen = 15 )
      ( fieldname = 'KTEXT'       coltext   = '設備故障描述' outputlen = 18 ) ).

    mo_alv1->set_table_for_first_display(
      EXPORTING is_layout       = ls_layout
      CHANGING  it_outtab       = mt_level1
                it_fieldcatalog = lt_fcat ).
  ENDMETHOD.

  "======================================================================
  " display_level2：建立第二層 ALV Grid（Screen 200 的 CC_ALV2 容器）
  " 雙擊事件由 mo_handler2 處理，傳入 iv_level = 2
  "======================================================================
  METHOD display_level2.
    DATA: lt_fcat   TYPE lvc_t_fcat,
          ls_layout TYPE lvc_s_layo.

    IF mt_level2 IS INITIAL.
      MESSAGE |工單 { gv_hide_aufnr } 查無作業明細。| TYPE 'I'.
      RETURN.
    ENDIF.

    "首次進入 Screen 200 才建立容器與 ALV Grid 物件
    IF mo_cc_alv2 IS INITIAL.
      CREATE OBJECT mo_cc_alv2 EXPORTING container_name = mv_cc_alv2_name.
      CREATE OBJECT mo_alv2    EXPORTING i_parent       = mo_cc_alv2.
      CREATE OBJECT mo_handler2 EXPORTING io_report = me iv_level = 2.
      SET HANDLER mo_handler2->on_double_click FOR mo_alv2.
    ENDIF.

    ls_layout-info_fname = 'ROW_COLOR'.

    lt_fcat = VALUE lvc_t_fcat(
      ( fieldname = 'ROW_COLOR' no_out  = 'X' )
      ( fieldname = 'VORNR'     coltext = '作業'               )
      ( fieldname = 'LTXA1'     coltext = '作業描述' outputlen = 20 )
      ( fieldname = 'ARBEI'     coltext = '預計工時'            )
      ( fieldname = 'ISMNW'     coltext = '實際工時'            )
      ( fieldname = 'EQUNR'     coltext = '設備'     outputlen = 18 ) ).

    mo_alv2->set_table_for_first_display(
      EXPORTING is_layout       = ls_layout
      CHANGING  it_outtab       = mt_level2
                it_fieldcatalog = lt_fcat ).
  ENDMETHOD.

  "======================================================================
  " display_level3：建立/更新第三層 ALV Grid（Screen 300 的 CC_ALV3 容器）
  " 設計重點：
  "   - 第三層為單筆資料，需包裝成 mt_level3（內表）才能傳給 ALV
  "   - mv_alv3_ready 旗標控制是否呼叫 set_table_for_first_display（首次）
  "     或 refresh_table_display（後續更新），避免重複初始化錯誤
  "   - 第三層為最底層，不需建立雙擊 handler
  "======================================================================
  METHOD display_level3.
    DATA: lt_fcat TYPE lvc_t_fcat.

    IF ms_level3-equnr IS INITIAL.
      MESSAGE |查無設備 { gv_hide_equnr } 主檔資料。| TYPE 'I'.
      RETURN.
    ENDIF.

    "首次進入 Screen 300 才建立容器與 ALV Grid 物件
    IF mo_cc_alv3 IS INITIAL.
      CREATE OBJECT mo_cc_alv3 EXPORTING container_name = mv_cc_alv3_name.
      CREATE OBJECT mo_alv3    EXPORTING i_parent       = mo_cc_alv3.
    ENDIF.

    lt_fcat = VALUE lvc_t_fcat(
      ( fieldname = 'EQUNR' coltext = '設備號碼' outputlen = 18 )
      ( fieldname = 'EQKTX' coltext = '設備名稱' outputlen = 18 )
      ( fieldname = 'TPLNR' coltext = '安裝位置' outputlen = 18 )
      ( fieldname = 'STORT' coltext = '安裝地點'               )
      ( fieldname = 'EQTYP' coltext = '設備類型'               ) ).

    "將單筆結構包裝成單列內表供 ALV 顯示
    mt_level3 = VALUE #( ( ms_level3 ) ).

    IF mv_alv3_ready = abap_false.
      "首次顯示：完整初始化 ALV
      mo_alv3->set_table_for_first_display(
        CHANGING it_outtab       = mt_level3
                 it_fieldcatalog = lt_fcat ).
      mv_alv3_ready = abap_true.
    ELSE.
      "後續更新：只刷新資料，不重新初始化 Layout
      mo_alv3->refresh_table_display( ).
    ENDIF.
  ENDMETHOD.

  "======================================================================
  " handle_alv_double_click：ALV 雙擊統一處理器
  " 由 lcl_event_handler 的 on_double_click 事件轉發呼叫
  " iv_level = 1：雙擊第一層工單 → 取第二層作業資料 → CALL SCREEN 200
  " iv_level = 2：雙擊第二層作業 → 取第三層設備資料 → CALL SCREEN 300
  " iv_row：ALV 被點選的列索引，用於 READ TABLE INDEX 取得該列資料
  "======================================================================
  METHOD handle_alv_double_click.
    CASE iv_level.
      WHEN 1.  "第一層雙擊：跳到第二層作業清單
        READ TABLE mt_level1 INDEX iv_row INTO DATA(ls_level1).
        IF sy-subrc <> 0.
          RETURN.
        ENDIF.
        "將被點選工單的鍵值存入全域變數
        gv_hide_aufnr = ls_level1-aufnr.
        gv_hide_aufpl = ls_level1-aufpl.
        gv_hide_equnr = ls_level1-equnr.
        gv_hide_iphas = ls_level1-iphas.
        me->get_level2( iv_aufpl = gv_hide_aufpl ).
        me->display_level2( ).
        CALL SCREEN 200.  "開啟第二層 Dialog Screen

      WHEN 2.  "第二層雙擊：跳到第三層設備主檔
        READ TABLE mt_level2 INDEX iv_row INTO DATA(ls_level2).
        IF sy-subrc <> 0.
          RETURN.
        ENDIF.
        gv_hide_equnr = ls_level2-equnr.
        me->get_level3( iv_equnr = gv_hide_equnr ).
        me->display_level3( ).
        CALL SCREEN 300.  "開啟第三層 Dialog Screen

      WHEN OTHERS.
        RETURN.
    ENDCASE.
  ENDMETHOD.

  "======================================================================
  " get_phase_label：IPHAS 數字碼 → 可讀文字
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

ENDCLASS.

CLASS lcl_event_handler IMPLEMENTATION.

  "儲存主報表物件參考與所屬層次
  METHOD constructor.
    mo_report = io_report.
    mv_level  = iv_level.
  ENDMETHOD.

  "======================================================================
  " on_double_click：ALV Grid 雙擊事件的實際觸發點
  " e_row-index：被點選列的索引（從 1 開始）
  " 驗證 report 物件已綁定且列索引有效後，轉發給主報表處理
  "======================================================================
  METHOD on_double_click.
    IF mo_report IS BOUND AND e_row-index > 0.
      mo_report->handle_alv_double_click(
          iv_level = mv_level
          iv_row   = CONV i( e_row-index ) ).
    ENDIF.
  ENDMETHOD.

ENDCLASS.

DATA go_report TYPE REF TO lcl_report.  "全域報表物件

"======================================================================
" Screen 100 PBO：第一層工單清單畫面
" display_level1 在 start( ) 已呼叫過，PBO 再次呼叫確保 ALV 正確初始化
"======================================================================
MODULE status_0100 OUTPUT.
  SET PF-STATUS 'ZGUI100'.  "設定 GUI Status（含返回按鈕）
  SET TITLEBAR  'ZTIT100'.  "設定畫面標題
  go_report->display_level1( ).
ENDMODULE.

MODULE user_command_0100 INPUT.
  CASE sy-ucomm.
    WHEN 'BACK' OR 'CANC' OR 'EXIT'.
      LEAVE TO SCREEN 0.  "返回上一層或關閉程式
  ENDCASE.
ENDMODULE.

"Screen 200 PBO：第二層作業清單畫面
MODULE status_0200 OUTPUT.
  SET PF-STATUS 'ZGUI200'.
  SET TITLEBAR  'ZTIT200'.
  go_report->display_level2( ).
ENDMODULE.

MODULE user_command_0200 INPUT.
  CASE sy-ucomm.
    WHEN 'BACK' OR 'CANC' OR 'EXIT'.
      LEAVE TO SCREEN 0.
  ENDCASE.
ENDMODULE.

"Screen 300 PBO：第三層設備主檔畫面（最底層）
MODULE status_0300 OUTPUT.
  SET PF-STATUS 'ZGUI300'.
  SET TITLEBAR  'ZTIT300'.
  go_report->display_level3( ).
ENDMODULE.

MODULE user_command_0300 INPUT.
  CASE sy-ucomm.
    WHEN 'BACK' OR 'CANC' OR 'EXIT'.
      LEAVE TO SCREEN 0.
  ENDCASE.
ENDMODULE.

"程式主進入點
START-OF-SELECTION.
  CREATE OBJECT go_report.  "建立報表物件
  go_report->start( ).      "執行：驗證 → 取資料 → CALL SCREEN 100