*&---------------------------------------------------------------------*
*& Report ZMID14_023_PM_EQPMAINT
*&---------------------------------------------------------------------*
*& PM 設備維護模組 - 三層互動式報表（OO + WRITE + HIDE）
*& Level 1: 工單清單（AFIH+AFKO+QMIH）
*& Level 2: 作業清單（AFVC）
*& Level 3: 設備主檔（EQUI）
*&---------------------------------------------------------------------*

REPORT ZMID014_023_PM_EQPMAINT.
TABLES: afih, aufk.

SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE text-t01.
	SELECT-OPTIONS: s_iwerk FOR afih-iwerk OBLIGATORY,
								s_ilart FOR afih-ilart,
								s_iphas FOR afih-iphas.
	PARAMETERS: p_bdonly AS CHECKBOX,
							p_redhr  TYPE i DEFAULT 20.
SELECTION-SCREEN END OF BLOCK b1.

DATA: gv_level      TYPE sy-listi,
			gv_hide_aufnr TYPE afih-aufnr,
			gv_hide_aufpl TYPE afko-aufpl,
			gv_hide_equnr TYPE afih-equnr,
			gv_hide_iphas TYPE afih-iphas.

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
			display_level3.

	PRIVATE SECTION.
		TYPES: BEGIN OF ty_level1,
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
						 total_arbei TYPE afvv-arbei,
					 END OF ty_level1.

		TYPES: BEGIN OF ty_level2,
						 aufnr TYPE afih-aufnr,
						 aufpl TYPE afko-aufpl,
						 equnr TYPE afih-equnr,
						 vornr TYPE afvc-vornr,
						 ltxa1 TYPE afvc-ltxa1,
						 arbei TYPE afvv-arbei,
						 ismnw TYPE afvv-ismnw,
					 END OF ty_level2.

		TYPES: BEGIN OF ty_level3,
						 equnr TYPE equi-equnr,
						 eqktx TYPE eqkt-eqktx,
						 iloan TYPE afih-iloan,
						 tplnr TYPE iloa-tplnr,
						 stort TYPE iloa-stort,
						 eqtyp TYPE equi-eqtyp,
					 END OF ty_level3.

		DATA: mt_level1 TYPE STANDARD TABLE OF ty_level1,
					mt_level2 TYPE STANDARD TABLE OF ty_level2,
					ms_level3 TYPE ty_level3,
					mv_curr_aufnr TYPE afih-aufnr,
					mv_show_iwerk TYPE abap_bool,
					mv_show_auart TYPE abap_bool,
					mv_show_vaplz TYPE abap_bool,
					mv_fixed_iwerk TYPE afih-iwerk,
					mv_fixed_auart TYPE aufk-auart,
					mv_fixed_vaplz TYPE aufk-vaplz.

		METHODS:
			write_level1_header,
			write_level2_header,
			write_level3_header,
			get_phase_label IMPORTING iv_iphas TYPE afih-iphas RETURNING VALUE(rv_phase) TYPE string,
			format_text IMPORTING iv_text TYPE string RETURNING VALUE(rv_text) TYPE string.
ENDCLASS.

CLASS lcl_report IMPLEMENTATION.

	METHOD constructor.
		CLEAR: mt_level1, mt_level2, ms_level3, mv_curr_aufnr,
				 mv_show_iwerk, mv_show_auart, mv_show_vaplz,
				 mv_fixed_iwerk, mv_fixed_auart, mv_fixed_vaplz.
	ENDMETHOD.

	METHOD start.
		IF me->validate_selection( ) = abap_false.
			RETURN.
		ENDIF.

		me->get_level1( ).
		me->display_level1( ).
	ENDMETHOD.

	METHOD validate_selection.
		DATA: lt_avail_ilart TYPE SORTED TABLE OF afih-ilart WITH UNIQUE KEY table_line,
					lv_has_match   TYPE abap_bool VALUE abap_false,
					lv_list_text   TYPE string.

		rv_ok = abap_true.

		" 先查出目前工廠條件下，實際存在的維修活動類型
		SELECT DISTINCT ilart
			FROM afih
			WHERE iwerk IN @s_iwerk
			INTO TABLE @lt_avail_ilart.

		IF lt_avail_ilart IS INITIAL.
			WRITE: / '查無資料：所選工廠目前沒有任何 PM 維修工單（AFIH）。'.
			rv_ok = abap_false.
			RETURN.
		ENDIF.

		" 若使用者未輸入 S_ILART，視為全選，不需擋
		IF s_ilart[] IS INITIAL.
			RETURN.
		ENDIF.

		" 檢核輸入的 ILART 是否與工廠可用值有交集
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

	METHOD get_level1.
		TYPES: BEGIN OF ty_level1_raw,
						 aufnr       TYPE afih-aufnr,
						 aufpl       TYPE afko-aufpl,
						 equnr       TYPE afih-equnr,
						 iwerk       TYPE afih-iwerk,
						 auart       TYPE aufk-auart,
						 vaplz       TYPE aufk-vaplz,
						 ktext       TYPE aufk-ktext,
						 ilart       TYPE afih-ilart,
						 iphas       TYPE afih-iphas,
						 breakdown   TYPE qmih-msaus,
						 op_arbei    TYPE afvv-arbei,
					 END OF ty_level1_raw.

		TYPES: BEGIN OF ty_equnr_total,
						 equnr       TYPE afih-equnr,
						 total_arbei TYPE afvv-arbei,
					 END OF ty_equnr_total.

		DATA: lt_level1_raw  TYPE STANDARD TABLE OF ty_level1_raw,
					lt_equnr_total TYPE HASHED TABLE OF ty_equnr_total WITH UNIQUE KEY equnr,
					lv_prev_aufnr  TYPE afih-aufnr,
					lv_has_iphas_filter TYPE abap_bool.

		CLEAR mt_level1.
		lv_has_iphas_filter = xsdbool( s_iphas[] IS NOT INITIAL ).

		" Data Retrieval: 以 JOIN 一次取回第一層資料與作業預計工時，再於內表完成設備累計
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

		LOOP AT lt_level1_raw INTO DATA(ls_raw).
			IF ls_raw-equnr IS NOT INITIAL.
				READ TABLE lt_equnr_total ASSIGNING FIELD-SYMBOL(<ls_total>) WITH TABLE KEY equnr = ls_raw-equnr.
				IF sy-subrc = 0.
					<ls_total>-total_arbei = <ls_total>-total_arbei + ls_raw-op_arbei.
				ELSE.
					INSERT VALUE #( equnr = ls_raw-equnr total_arbei = ls_raw-op_arbei ) INTO TABLE lt_equnr_total.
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

		LOOP AT mt_level1 ASSIGNING FIELD-SYMBOL(<ls_l1_fill>) WHERE equnr IS NOT INITIAL.
			READ TABLE lt_equnr_total ASSIGNING <ls_total> WITH TABLE KEY equnr = <ls_l1_fill>-equnr.
			IF sy-subrc = 0.
				<ls_l1_fill>-total_arbei = <ls_total>-total_arbei.
			ENDIF.
		ENDLOOP.

		" 若 AUART/VAPLZ 在結果中為固定值，則不作為逐列欄位顯示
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

	METHOD get_level2.
		CLEAR mt_level2.

		SELECT afko~aufnr,
					 afko~aufpl,
					 COALESCE( afih~equnr, qmih~equnr ) AS equnr,
					 afvc~vornr,
					 afvc~ltxa1,
					 afvv~arbei,
					 afvv~ismnw
			FROM afko
			INNER JOIN afih ON afih~aufnr = afko~aufnr
			INNER JOIN afvc ON afvc~aufpl = afko~aufpl
			LEFT OUTER JOIN afvv ON afvv~aufpl = afvc~aufpl
											 AND afvv~aplzl = afvc~aplzl
			LEFT OUTER JOIN qmih ON qmih~qmnum = afih~qmnum
			WHERE afko~aufpl = @iv_aufpl
			INTO TABLE @mt_level2.

		IF mt_level2 IS NOT INITIAL.
			READ TABLE mt_level2 INDEX 1 INTO DATA(ls_first).
			IF sy-subrc = 0.
				mv_curr_aufnr = ls_first-aufnr.
			ENDIF.
		ENDIF.

		gv_level = sy-listi.
	ENDMETHOD.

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
																				AND eqkt_l~spras = @sy-langu
			LEFT OUTER JOIN eqkt AS eqkt_e ON eqkt_e~equnr = equi~equnr
																				AND eqkt_e~spras = 'E'
			WHERE equi~equnr = @iv_equnr
			INTO @ms_level3.

		gv_level = sy-listi.
	ENDMETHOD.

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
			DATA(lv_phase) = me->get_phase_label( ls_l1-iphas ).

			IF lv_plan_hrs > p_redhr.
				FORMAT COLOR COL_NEGATIVE INTENSIFIED ON.
			ELSE.
				FORMAT COLOR OFF.
			ENDIF.


			IF mv_show_auart = abap_true AND mv_show_vaplz = abap_true.
				WRITE: / ls_l1-aufnr UNDER '工單',
								 ls_l1-equnr UNDER '設備',
								 ls_l1-auart UNDER 'PM單別',
								 ls_l1-vaplz UNDER 'MainWC',
								 ls_l1-ilart UNDER '活動類型',
								 ls_l1-iphas UNDER 'IPHAS',
								 lv_phase UNDER 'PHAS標記',
								 ls_l1-breakdown UNDER '停機',
								 lv_plan_hrs UNDER '設備累計預計工時',
								 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備故障描述'.
			ELSEIF mv_show_auart = abap_true AND mv_show_vaplz = abap_false.
				WRITE: / ls_l1-aufnr UNDER '工單',
								 ls_l1-equnr UNDER '設備',
								 ls_l1-auart UNDER 'PM單別',
								 ls_l1-ilart UNDER '活動類型',
								 ls_l1-iphas UNDER 'IPHAS',
								 lv_phase UNDER 'PHAS標記',
								 ls_l1-breakdown UNDER '停機',
								 lv_plan_hrs UNDER '設備累計預計工時',
								 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備故障描述'.
			ELSEIF mv_show_auart = abap_false AND mv_show_vaplz = abap_true.
				WRITE: / ls_l1-aufnr UNDER '工單',
								 ls_l1-equnr UNDER '設備',
								 ls_l1-vaplz UNDER 'MainWC',
								 ls_l1-ilart UNDER '活動類型',
								 ls_l1-iphas UNDER 'IPHAS',
								 lv_phase UNDER 'PHAS標記',
								 ls_l1-breakdown UNDER '停機',
								 lv_plan_hrs UNDER '設備累計預計工時',
								 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備'.
			ELSE.
				WRITE: / ls_l1-aufnr UNDER '工單',
								 ls_l1-equnr UNDER '設備',
								 ls_l1-ilart UNDER '活動類型',
								 ls_l1-iphas UNDER 'IPHAS',
								 lv_phase UNDER 'PHAS標記',
								 ls_l1-breakdown UNDER '停機',
								 lv_plan_hrs UNDER '設備累計預計工時',
								 me->format_text( CONV string( ls_l1-ktext ) ) UNDER '設備故障描述'.
			ENDIF.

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

	METHOD display_level2.
		NEW-PAGE.
		me->write_level2_header( ).
		DATA(lv_has_overtime) = abap_false.

		IF mt_level2 IS INITIAL.
			WRITE: / |工單 { gv_hide_aufnr } 查無作業明細。|.
			RETURN.
		ENDIF.

		LOOP AT mt_level2 INTO DATA(ls_l2).
			DATA(lv_plan_text) = |{ ls_l2-arbei DECIMALS = 1 }h|.
			DATA(lv_act_text)  = |{ ls_l2-ismnw DECIMALS = 1 }h|.

			IF ls_l2-ismnw > ls_l2-arbei.
				lv_has_overtime = abap_true.
				FORMAT COLOR COL_NEGATIVE INTENSIFIED ON.
			ELSE.
				FORMAT COLOR OFF.
			ENDIF.

			WRITE: / ls_l2-vornr UNDER '作業',
							 ls_l2-ltxa1 UNDER '作業描述',
							 lv_plan_text UNDER '預計工時',
							 lv_act_text UNDER '實際工時',
							 ls_l2-equnr UNDER '設備'.

			gv_hide_equnr = ls_l2-equnr.
			HIDE gv_hide_equnr.
		ENDLOOP.

		FORMAT COLOR OFF.

		SKIP.
		IF lv_has_overtime = abap_true.
			WRITE: / '說明：紅色列表示作業超時（實際工時 > 預計工時）' COLOR COL_NEGATIVE.
			SKIP.
		ENDIF.
		WRITE: / '提示：雙擊任一作業進入第三層（設備主檔）'.
	ENDMETHOD.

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

		SKIP.
		WRITE: / '已到最底層；再次雙擊只會顯示提示訊息。'.
	ENDMETHOD.

	METHOD handle_line_selection.
        gv_level = sy-listi.
		CASE gv_level.
			WHEN 0.
				IF gv_hide_aufpl IS INITIAL.
					MESSAGE '未取得工單路由鍵值（AUFPL）。' TYPE 'S' DISPLAY LIKE 'E'.
					RETURN.
				ENDIF.
				me->get_level2( iv_aufpl = gv_hide_aufpl ).
				me->display_level2( ).

			WHEN 1.
				IF gv_hide_equnr IS INITIAL.
					MESSAGE '未取得設備號碼（EQUNR）。' TYPE 'S' DISPLAY LIKE 'E'.
					RETURN.
				ENDIF.
				me->get_level3( iv_equnr = gv_hide_equnr ).
				me->display_level3( ).

			WHEN 2.
				MESSAGE '第三層為最底層，無更多明細。' TYPE 'S'.

			WHEN OTHERS.
				me->get_level1( ).
				me->display_level1( ).
		ENDCASE.
	ENDMETHOD.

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
			WRITE: / '工單', 15 '設備', 36 'PM單別', 46 'MainWC', 61 '活動類型', 73 'IPHAS', 81 'PHAS標記', 106 '停機', 117 '設備累計預計工時', 142 '設備故障描述'.
		ELSEIF mv_show_auart = abap_true AND mv_show_vaplz = abap_false.
			WRITE: / '工單', 15 '設備', 36 'PM單別', 49 '活動類型', 61 'IPHAS', 69 'PHAS標記', 93 '停機', 105 '設備累計預計工時', 130 '設備故障描述'.
		ELSEIF mv_show_auart = abap_false AND mv_show_vaplz = abap_true.
			WRITE: / '工單', 15 '設備', 36 'MainWC', 49 '活動類型', 61 'IPHAS', 69 'PHAS標記', 93 '停機', 105 '設備累計預計工時', 130 '設備故障描述'.
		ELSE.
			WRITE: / '工單', 15 '設備', 36 '活動類型', 49 'IPHAS', 57 'PHAS標記', 83 '停機', 95 '設備累計預計工時', 120 '設備故障描述'.
		ENDIF.
		ULINE.
		FORMAT COLOR OFF.
	ENDMETHOD.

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

	METHOD write_level3_header.
		DATA(lv_phase) = me->get_phase_label( gv_hide_iphas ).
		FORMAT COLOR COL_HEADING INTENSIFIED ON.
		WRITE: / |【第三層】設備主檔（EQUI）- 設備 { gv_hide_equnr } - { lv_phase }|.
		ULINE.
		FORMAT COLOR OFF.
	ENDMETHOD.

	METHOD get_phase_label.
		" 商業邏輯：以 AFIH-IPHAS 映射到 PM 常用階段語意
		" 依本系統觀察：IPHAS='0' 通常對應 AUFK-PHAS0(建立)，與 PHAS1 同屬前期/待執行
		" PHAS1: 開立/規劃中、PHAS2: 執行中、PHAS3: 已完成/結案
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

	METHOD format_text.
		rv_text = iv_text.
		IF rv_text IS INITIAL.
			rv_text = '(未維護)'.
		ENDIF.
	ENDMETHOD.

ENDCLASS.

DATA go_report TYPE REF TO lcl_report.

START-OF-SELECTION.
	CREATE OBJECT go_report.
	go_report->start( ).

AT LINE-SELECTION.
	go_report->handle_line_selection( ).