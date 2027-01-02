# CLAUDE.md — Worship Slides

## 프로젝트 개요

Flutter 데스크탑 앱(macOS/Windows) + Python 백엔드로 구성된 예배 슬라이드 도구.

1. PPT/PPTX 폴더를 가져와 가사를 SQLite에 저장한다 (악보 이미지에서 OCR로 뽑아낼 수도 있다)
2. 성경(JSON)을 가져와 절 단위로 검색한다
3. 곡·성경·외부 PPT 이미지·빈 페이지를 "콘티"로 조립한다
4. 조립한 콘티를 보조 모니터에 **직접 발표**하거나, PPTX로 **내보낸다**

## 주요 명령어

```bash
flutter pub get
flutter run -d macos          # 실행
flutter build macos           # 빌드
flutter analyze
flutter test                  # test/ (페이지 파싱·슬라이드 렌더·헌금송 배경 굽기 등 단위 테스트)
flutter test test/sync_test.dart      # 찬양 동기화·클라우드 콘티(여러 PC 흉내) 단위 테스트
flutter test test/drive_sync_store_test.dart # 구글 드라이브 저장소(가짜 Drive 서버)·접속 키
flutter test test/db_backup_test.dart # 스키마 올리기 전 DB 자동 백업
flutter test test/bible_search_test.dart # 성경 본문 검색(띄어쓰기 무시·범위·강조·페이지 나누기)
flutter test test/song_search_test.dart  # 찬양 검색(searchSongs) 띄어쓰기·줄바꿈 무시·% 글자 그대로·제목만/가사만
flutter test test/bible_line_spacing_test.dart # 성경 줄 간격(bible_line_spacing) 저장·미리보기 줄 높이·넘침 + 찬양 낱말 단위 줄바꿈
flutter test test/song_line_spacing_test.dart # 찬양 줄 간격(song_line_spacing)·언어 간격(song_block_gap): 저장·미리보기 틈·넘침
flutter test test/bible_panel_layout_test.dart test/bible_display_title_test.dart # 성경 '역본 나란히': 넘침·제목 크기·절 사이 틈·굵기·제목·보조·추가 색·리본 제목 크기·색 칸·보조 색 칸 + 제목(`이사야 19장 1~2절`·시편 `편`·`Isaiah 19:1-2`)·bible_layout/bible_accent_color JSON·PPTX payload 이름표
flutter test test/bible_verse_range_test.dart # 나눠 담은 성경 제목 = 고른 절 전체: 범위 계산·PPTX 제목·저장 왕복
flutter test test/bible_voice_parse_test.dart # 성경 음성 검색: 말 → 역본·책·장·절 (한글 수사·범위·이어 말하기·SRGS 문법)
flutter test test/move_pages_test.dart # 발표 보기 페이지 옮기기·나누기
flutter test test/conti_text_parse_test.dart # 콘티 한번에 넣기: 콘티 글 → 번호·제목·조·(or 곡) + 곡 찾기
flutter test test/extra_language_test.dart # 추가 보조 언어(세 번째 줄) 페이지·콘티 저장·스타일·설교자 화면
flutter test test/page_format_test.dart # 페이지별 글자 서식(page_format): JSON·clamp·withPageFormat 키·저장·.wsconti 왕복·PPTX page_styles
flutter test test/conti_autosave_test.dart # 작업 콘티 자동 저장본: 왕복·목록/클라우드에서 숨김·하나만·비우면 없음·저장본 연결
flutter test test/conti_display_title_test.dart # 콘티 곡 표시 제목(contiTitle, `worship_conti_items.song_display_title`): 제목 규칙·저장 왕복
flutter test test/conti_group_test.dart # 콘티 항목 그룹: item_group 칸 추가(옛 DB)·저장·불러오기·이름 정규화
flutter test test/group_style_test.dart test/group_style_storage_test.dart # 그룹 배경·배경 음악: 우선순위·이름 바꾸기/풀기/삭제·bgm key·hold + group_styles 저장·덮어쓰기·자동 저장·옛 DB·.wsconti(영상·음악 빠짐)
flutter test test/group_style_page_test.dart # 그룹 ⋯ '배경·음악 설정…' 창·불러온 콘티 발표에서 그룹 음악·영상이 이어지고 그룹 밖에서 멈춤·'배경 음악' 칩(실제 페이지)
flutter test test/slide_group_test.dart # 발표 보기 격자 그룹 구간·머리줄 높이 계산(그룹 끝 '그룹 없음' 머리줄)
flutter test test/conti_tree_test.dart test/conti_tree_page_test.dart # 콘티 폴더 트리: 순수 함수·불변식·끌어 넣기/빼기/그룹째/접기 위젯·실제 페이지
flutter test test/song_parts_test.dart test/song_parts_page_test.dart # 곡 묶음(나뉜 곡을 한 곡으로 보기, `song_part`): 순수 함수·저장 / 실제 페이지(붙여 넣기·옮기기·음성·편집 변환·제거·묶기·풀기·좁은 폭)
flutter test test/slide_inline_editor_test.dart # 준비 화면 미리보기 글자 바로 고치기: 입력칸이 미리보기 글자와 같은 자리·크기, 누른 블록에 커서
flutter test test/thumb_click_test.dart # 썸네일 원클릭=고르기·더블클릭=이동·끌기·빈 곳 클릭 제스처가 서로 안 막는지
flutter test test/presenter_paste_target_test.dart # 발표 보기 ⌘/Ctrl+V: 클릭한 페이지 뒤(클릭 직후 0.3초 안에 눌러도)·고른 게 없으면 현재 페이지 뒤
flutter test test/page_image_test.dart # 슬라이드 편집 페이지: 요소 JSON·clamp·배경 page_elements·.wsconti 경로·화면 밖 PNG 굽기
flutter test test/page_rich_text_test.dart # 글 상자 글 줄 모델(Delta → 줄): 색 8자리·bold·글머리·번호·깨진 rich·저장 정규화·상자째 서식·모르는 요소 왕복
flutter test test/page_editor_test.dart # 슬라이드 편집 창: 손잡이·되돌리기·자동 이름·틀·캔버스 안 편집(더블클릭·Enter/F2·글자 키·Esc)·리본 서식·여러 개 고르기·순서
flutter test test/shape_geometry_test.dart test/page_geom_test.dart # PPT 특수 모양(말풍선·구름·별·custGeom): 정의 수식 엔진(직접 그린 11종·꼬리·글 영역·호 각도·뒤집기·노란 손잡이 풀기 solveHandle) + geom 요소 JSON 왕복·모르는 프리셋 보존·굽기 픽셀(상자 밖 꼬리)·글 영역·편집 창 글 고치기·손잡이 끌기(되돌리기·Esc·슬라이드 가장자리)·꼬리 누르기
flutter test test/page_shape_test.dart # 편집 페이지 도형: shape JSON 왕복·틀린 값·선 높이 0·끝점 flip·valign 없는 옛 JSON·굽기 픽셀·도형 넣기/서식/안 글·선 끝점 손잡이·범위 고르기·맞춤
flutter test test/page_clock_test.dart test/page_clock_present_test.dart # 편집 페이지 시계·타이머: 글 규칙·디자인·JSON·타이머 상태·여러 개·레이어 / 실제 페이지에서 발표·멈춤 (CLOCK_LAYER_OUT=폴더 면 레이어 HTML·dart.png)
flutter test test/page_table_test.dart # 편집 페이지 표: JSON·깨진 표 보존·합친 칸·굽기 픽셀·열/행 경계 끌기·칸 편집(Tab)·리본·도형으로 나누기·'표 ▾' 새 표 넣기·칸 고르기·행/열 넣기·삭제·합치기·나누기
flutter test test/page_shape3_test.dart # 3차 도형: 회전·그라데이션·점선·그림자·선 끝 JSON, bounds·맞춤·범위, 끌어서 그리기(drawnShape·Esc)·모양 바꾸기·회전 손잡이·회전 칸·돌린 크기 조절 기준점, custGeom 손잡이, 굽기 픽셀
flutter test test/page_text_layout_test.dart # 캔버스 안 편집기(Quill)와 굽기(PageTextBlock) 줄 배치 일치: 24·40·96pt × Pretendard·나눔명조 × 정렬 × 목록
flutter test test/page_template_test.dart # 페이지 틀: JSON 왕복·깨진 항목·기본 3개·그림 없으면 색만·틀 배경 입히기
flutter test test/ppt_layout_import_test.dart # PPT 를 편집 페이지로: 계약 JSON → 페이지·배경·요소·그룹 이름, 결과 창(0 인 줄 숨김·담지 않기·애니메이션 줄)·진행 줄 문구·빠진 것 알림·steps/anim_lost
flutter test test/page_anim_test.dart  # 편집 페이지 클릭 단계(appear·disappear): JSON 왕복·단계 나누기·다시 매기기·단계별 PNG·저장·나눈 조각은 일반 그림
flutter test test/page_effect_test.dart # 편집 페이지 움직이는 효과(anim_in·anim_out): JSON 보존·지우기·넘어가는 순간 바탕/층 나누기·효과 이름·발표 JSON anim
flutter test test/system_font_test.dart # 이 PC 글꼴: name 테이블(모든 언어·TTC)·TTC 한 글꼴 떼기·시스템 폴더에서 이름으로 올려 그리기(글꼴 없으면 skip)
flutter test test/chord_lyrics_test.dart # 코드 가사 순수 함수: 문법·strip·이스케이프·페이지 짝·조 바꾸기·다시 맞추기·코드 위 가사 변환
flutter test test/chord_repository_test.dart test/chord_conti_test.dart test/chord_leak_test.dart # 코드 저장 길(saveChords)·콘티 스냅샷·관객/PPTX 누출 없음
flutter test test/chord_sheet_test.dart  # 코드 악보 조각·ChordSheetView 배치·싱어 chord_lines/key_label·조 배지
flutter test test/auto_advance_timer_test.dart # 발표 자동 넘기기 타이머: 반복·한 번·멈춤·간격 칸
flutter test test/obs_caption_test.dart test/obs_overlay_store_test.dart test/obs_overlay_server_test.dart test/obs_overlay_dialog_test.dart # OBS 자막: 페이지 → 자막 규칙·설정 저장·서버(키·SSE·포트 충돌·글꼴)·설정 창
flutter test test/singer_web_server_test.dart test/presenter_pin_store_test.dart test/presenter_pin_dialog_test.dart # 휴대폰 서버: 고정 주소·발표자 PIN·잠금·Origin·깨진 /login 본문 + PIN 창
flutter test test/lyrics_page_grid_test.dart # 가사 수정 창 페이지 표·넘침 측정 (LYRICS_EDITOR_SHOT=경로 면 창을 PNG 로)
python3 python/test_render.py    # render 명령 self-check (LibreOffice 없으면 skip)
python3 python/test_animation.py # 애니메이션 단계 펼치기 self-check (LibreOffice 불필요)
python3 python/test_export_background.py # 항목별 배경 오버라이드 self-check (LibreOffice 불필요)
python3 python/test_export_text.py       # 가사 줄바꿈 self-check (LibreOffice 불필요)
python3 python/test_export_position.py   # 본문·제목 세로 미세 조정 self-check (LibreOffice 불필요)
python3 python/test_export_page_format.py # 페이지별 글자 서식(page_styles) self-check (LibreOffice 불필요)
python3 python/test_export_extra.py      # 추가 보조 언어(셋째 줄) 문단·색·크기 self-check (LibreOffice 불필요)
python3 python/test_export_bible_panel.py # 성경 '역본 나란히'(bible_layout panel) 제목·구분선·이름표·강조색 번호·내어쓰기 self-check (LibreOffice 불필요)
python3 python/test_split_language.py    # 한/보조 언어 줄 나누기 self-check (LibreOffice 불필요)
python3 python/test_sheet_lyrics.py      # 악보 가사 추출 self-check (Tesseract 없으면 OCR 부분만 skip)
python3 python/test_media.py             # PPT 안 동영상 꺼내기 self-check (LibreOffice 불필요)
python3 python/test_clipboard.py         # 편집 페이지 클립보드 그림(`clipboard` 명령) self-check
python3 python/test_eot_font.py [pptx]   # PPT 심은 글꼴(EOT/MTX) 풀기 self-check (pptx 를 주면 실제 글꼴까지 풀어 본다)
python3 python/test_pptx_layout.py       # PPT → 편집 페이지 요소(layout 명령) self-check — 특수 모양(geom)·진행 줄·SIGTERM 자식 정리·애니메이션 클릭 단계(appear·steps·anim_lost)·A/B판 잘라 내기·표(`table` 요소) 포함 (LibreOffice 없으면 두 번 굽기만 skip)

# 배포용 전체 빌드 (PyInstaller + Flutter 릴리즈 + dist/ 구성)
./scripts/build.sh    # macOS
./scripts/build.ps1   # Windows
```

**중요**: 앱은 `python/ppt_tool/ppt_tool`(PyInstaller 산출물)만 호출한다. 이 폴더는 git에 없으므로
클론 직후·`ppt_tool.py` 수정 시마다 위 빌드 스크립트를 한 번 돌려야 임포트·내보내기·발표가 동작한다.
(빌드 스크립트가 `.venv` 생성 + `python/requirements.txt` 설치까지 알아서 한다.)

## 아키텍처

### Flutter (Dart)

```
lib/
  main.dart                          -- sqflite FFI 초기화 후 WorshipSlidesApp 실행
  src/app.dart                       -- MaterialApp
  src/app_theme.dart                 -- 앱 화면 테마 7종(`AppThemeKind`: 밝은·어두운·레몬·아이보리·스카이·라벤더·미드나잇), Pretendard
  src/app_colors.dart                -- 앱 화면 색·둥글기 토큰 (슬라이드·발표 창·PPTX 색과 무관)
  src/features/praise/
    data/
      praise_database.dart           -- SQLite 스키마 + 마이그레이션 (현재 version 20)
      praise_repository.dart         -- 곡 CRUD (searchSongs, replaceAllSongs, deleteSongsByIds ...)
      worship_conti_repository.dart  -- 콘티 저장/불러오기 (곡 가사 스냅샷까지 함께 보관)
      sync_snapshot.dart             -- 찬양 동기화 파일 모양: SyncSnapshot(PC 한 대분) · SyncSong · SyncTranslation
      song_sync_repository.dart      -- 찬양 동기화 DB 쪽: 내 찬양 스냅샷 만들기 + 다른 PC 스냅샷 합치기·미리 세기
      conti_cloud_repository.dart    -- 클라우드 콘티: .wsconti 를 드라이브에 손으로 올리기/내려받기/지우기
      sync_store.dart                -- 동기화 저장소 SyncStore(폴더 하나에 이름으로 파일) + FolderSyncStore(테스트용)
      drive_sync_store.dart          -- DriveSyncStore(Drive REST v3) + DriveKey(접속 키 `WS1-…`)
      sync_service.dart              -- 동기화 설정(song_sync.json)·접속 키(sync_key.txt)·찬양 동기화 버튼·켤 때 1회 확인·클라우드 콘티
      python_bridge.dart             -- Process.run으로 ppt_tool 실행 (import / render / export / sheet / sheet-finish)
      export_style_store.dart        -- 스타일을 Application Support/export_style.json에 저장
      offering_design_store.dart     -- 헌금송 기본 디자인 → offering_design.json
      offering_background_composer.dart -- 헌금송 디자인을 배경 PNG 한 장으로 굽는다
      background_image_library.dart  -- 공통 배경 이미지 모음(등록 = 앱 폴더로 복사). 헌금송·항목 배경이 같이 쓴다
      atomic_file.dart               -- 임시 파일 → 이름 바꾸기 쓰기 (동기화·설정 파일 공용)
      fnv_hash.dart                  -- FNV-1a 16자리 hex (캐시·공유 파일 이름)
      screen_choice_store.dart       -- 발표·싱어 창 모니터 선택 → screen_choice.json
      sermon_design_store.dart       -- 설교 제목 페이지 마지막 디자인 → sermon_design.json
      page_template_store.dart       -- 페이지 틀(예배 시작·주일 광고·생일자 등) → page_templates.json, 기본 3개·틀 배경 입히기 순수 함수
      singer_web_server.dart         -- 휴대폰 싱어·리모컨 HTTP 서버(SSE) + cloudflared 임시 터널
      obs_overlay_server.dart        -- OBS 브라우저 소스용 자막 서버(고정 포트·키, SSE) + 자막 페이지 HTML `obsOverlayHtml`
      obs_overlay_store.dart         -- OBS 자막 설정(연결·디자인) → obs_overlay.json
      presenter_pin_store.dart       -- 휴대폰 발표자 모드 PIN(4자리) → presenter_pin.txt
      app_logger.dart                -- Application Support/logs/app.log (앱 내 "로그 보기"용)
      font_library.dart              -- 내장 무료 폰트를 Application Support/fonts 로 복사해 올린다
      source_file_watcher.dart       -- 바깥 프로그램에서 연 원본 PPT 가 저장되는지 수정 시각·크기로 지켜본다
      libreoffice_installer.dart     -- LibreOffice 설치 확인 + winget(Windows)·Homebrew(macOS) 자동 설치
    domain/
      slide_media.dart               -- SlideMedia (동영상·음악·유튜브 페이지)
      praise_song.dart               -- PraiseSong; 페이지 구분자는 빈 줄(\n\n). 코드 칸 chordLyrics·chordKey(+콘티 전용 chordTranspose·chordAccidental)
      chord_lyrics.dart              -- 코드 가사 순수 함수(문법 isChordName·stripChords·escape·matchedChordPages·조 바꾸기·realignChords). 기획 planning/chord-lyrics/plan.md
      lyrics_text.dart               -- normalizeEditableLyrics(가사 편집 글 정규화, lyrics_page_grid 가 다시 내보냄)
      export_style.dart              -- ExportStyle (가사/성경 각각의 색·크기·정렬·제목 표시 등)
      slide_background.dart          -- SlideBackground (콘티 항목 하나만 배경을 다르게, 편집 페이지 요소 page_elements)
      page_element.dart              -- 슬라이드 편집 페이지 요소 PageElement(그림·글 상자·도형 PageShapeElement(+특수 모양 PageGeometry)·모르는 종류 보존 PageUnknownElement)
      page_clock.dart                -- 시계·타이머 PageClockSpec(종류·디자인·글 규칙)·발표 중 상태 PageTimers
      shape_geometry.dart            -- PPT 도형 정의 수식 엔진(evaluateShape → 외곽선·글 영역) + 프리셋 정의 PresetShapes(assets/shapes/preset_shapes.json)
      offering_design.dart           -- OfferingDesign (헌금송 배경·계좌·색·크기·띠 높낮이)
      staging_item.dart              -- sealed StagingItem: Song / Bible / Image / Blank
      worship_conti.dart             -- 콘티 모델
      conti_text_parse.dart          -- 콘티 글 파싱(parseContiText) + 제목으로 곡 찾기(ContiSongMatcher, 띄어쓰기·문장부호 무시)
      page_format.dart               -- 페이지별 글자 서식(1단계 색·크기 비율): PageFormat·PageEntry·pageKey(본문 FNV)·ExportStyle.withPageFormat·pageStylesFor(PPTX). DB `worship_conti_items.page_format`(JSON, onOpen 멱등 추가, 스키마 20 유지), LoadContiResult.pageFormats(uid→PageFormat). 기획 `.claude-office/work/20261120-2336-five-fixes/`
      obs_caption.dart               -- 지금 페이지 → OBS 자막 순수 함수 obsCaptionFor(관객 화면 따라가기·숨김 까닭)
      conti_tree.dart                -- 콘티 폴더 트리 순수 함수: 행 계산·놓을 자리·항목/그룹 이동·만들기·풀기·이름·여백 없음 규칙
      group_style.dart               -- 그룹 배경·배경 음악 GroupStyle·GroupMusic + styleFor·effectiveBackground·groupMusicFor·renameStylePaths·removeStylePaths·pruneStyles
    presentation/
      praise_home_page.dart          -- 단일 화면(약 12,400줄). 검색·성경·디자인·콘티·발표 제어 전부 여기
      slide_page_data.dart           -- 발표 창에 보낼 한 페이지의 JSON 표현
      singer_view_data.dart          -- 싱어 화면에 보낼 현재+다음 페이지 JSON 표현
      page_anim_preview.dart         -- 편집 창 효과 미리 보기 PageAnimPreview(발표 창과 같은 fx 규칙)
      page_clock_view.dart           -- 시계·타이머 그리기(PageClockGlyphs·PageClockFace·PageClockLayer). page_clock_fields.dart = 속성 칸, page_timer_bar.dart = 발표 보기 멈춤·처음부터
      page_canvas.dart               -- 슬라이드 편집 페이지 PageCanvas(편집 창·굽기 공용) + PageComposer(1920x1080 PNG 굽기·캐시)
      page_editor_dialog.dart        -- 슬라이드 편집 창 PageEditorDialog: 요소 놓기·손잡이·되돌리기·여러 개 고르기·캔버스 안 글 편집, 창 안에서 compose 콜백으로 굽는다
      page_editor_ribbon.dart        -- 편집 창 위 리본 두 줄(PageInsertRow 삽입·순서·되돌리기 / PageFormatRow 글자 서식) + 위치·크기 칸 PageRectFields
      page_text_editor.dart          -- 캔버스 안 글 편집기 PageTextEditor(flutter_quill, 굽기와 같은 줄 규칙) + pageEditorDocument·pageRichOf
      page_rich_text.dart            -- 글 상자 글 줄 모델·굽기 렌더 PageTextBlock·넘침 측정 measurePageText·상자째 서식 applyBoxFormat
      page_template_dialog.dart      -- 페이지 틀 관리 창(목록·새 틀·편집·삭제) + '틀 배경' 칩 줄 PageTemplateChips + 리본 칸
      style_fields.dart              -- 공용 입력 부품 FieldBox·ColorField·HexColorDialog·FontFamilyPicker
      slide_render_view.dart         -- 미리보기/썸네일용 Flutter 슬라이드 렌더러 (textOnly = 가사 PNG 굽기용)
      slide_inline_editor.dart       -- 준비 화면 큰 미리보기에서 글자를 눌러 그 자리에서 고치기 SlideInlineEditor
      slide_text_layout.dart         -- 가사 상자 글자(원본→보조→추가 보조) + 넘침 측정. 렌더러와 넘침 경고가 같이 쓴다
      lyrics_editor_dialog.dart      -- 가사 수정 창: 페이지 표(좌 원본·가운데 보조·우 추가 보조) / 통째로
      conti_insert_target.dart       -- 콘티 행 위에 찬양·성경 절·콘티 항목(ContiRowDrag)을 끌어 놓을 자리(위 절반 = 앞·아래 절반 = 뒤, 삽입 선) ContiInsertTarget + 순수 판정 dropAfterHalf·insertIndexFor + BibleVerseDrag
      conti_tree_widgets.dart        -- 콘티 폴더 트리 목록: ContiTreeList(자동 스크롤·맨 끝 놓기 칸)·ContiGroupHeader·ContiRowDraggable + EdgeAutoScroll
      conti_song_row.dart            -- 콘티 목록의 곡 묶음 줄·조각 줄 ContiSongLine(폭 240 미만이면 배지·칩을 줄임)·모든 콘티 줄의 ⋯ 버튼 ContiMenuButton·화살표 ContiSongArrow·'섞임' 칩·항목 줄 첫 줄 ContiHeadLine(제목을 줄이다 120px 보다 좁아지면 뒤 칩을 다음 줄로)
      conti_group_widgets.dart       -- 그룹 이름 입력창 showGroupNameDialog
      conti_text_import_dialog.dart  -- 콘티 한번에 넣기: 콘티 글 붙여 넣기 → 줄마다 찾은 곡 확인(같은 제목 여럿이면 고르기) → 콘티 끝에 담기
      lyrics_page_grid.dart          -- 페이지 표 순수 모델(나누기·밀기·당기기·합치기) + 가사 페이지 형식 함수
      (data/claude_translator.dart  -- 가사 수정 창 '번역·변환': 원본 페이지 → 로컬 Claude Code CLI(`claude -p --json-schema`, API 키 없음)로 보조·추가 보조 칸 채우기.
                                        언어 이름에 '발음'이 들면 로마자 발음, 아니면 번역. claude 가 깔려 있고 로그인된 PC 에서만 된다)
      slide_backdrop.dart            -- 배경 영상(가사 뒤 반복 재생) 레이어 페이지 HTML + 발표 창 media JSON
      lyrics_overlay_renderer.dart   -- 배경 영상 위에 얹을 가사 투명 PNG 굽기(화면 밖 위젯 렌더)
      auto_advance_timer.dart        -- 발표 자동 넘기기 타이머(정한 간격마다 onElapsed, 반복/한 번). auto_advance_box.dart = 발표 보기 오른쪽 칸 UI
      presentation_timer.dart        -- 발표 경과 시간(기준 시각 방식). 발표 보기 시계·싱어 화면이 같이 본다
      offering_dialog.dart           -- 헌금송 디자인 등록 / 항목에 적용(높낮이) 다이얼로그
      presenter_pin_dialog.dart      -- 휴대폰 화면 창의 발표자 PIN 줄(PresenterPinRow)·바꾸기 창(PresenterPinDialog)
      media_player_html.dart         -- 발표 창 미디어 레이어 페이지 HTML·페이드 JS (mediaPlayerHtml)
      background_image_gallery.dart  -- 배경 이미지·영상 모음 격자 UI
      libreoffice_install_dialog.dart -- LibreOffice·cloudflared 자동 설치 안내창
      offering_overlay_painter.dart  -- 헌금송 띠(라인 + 헌금 + 계좌) painter. 미리보기·PNG 공용
      obs_overlay_dialog.dart        -- 'OBS 자막' 설정 창(연결·디자인 탭, 미리보기) + 앱 바 상태 점 버튼 ObsAppBarButton
      sync_dialog.dart               -- 동기화 설정 (파일 메뉴 '찬양·콘티 동기화'·상태 줄): 접속 키 넣기·찬양 동기화 버튼
      cloud_conti_dialog.dart        -- 클라우드 콘티 목록: 내려받기(이미 있으면 바꾸기)·클라우드에서 지우기
  src/features/bible/
    data/bible_repository.dart       -- 역본·책·장·절 조회, 본문 검색(searchVerses), JSON 임포트
    domain/bible_verse.dart
    domain/bible_text_search.dart    -- 본문 검색 범위(BibleSearchScope)·검색어 나누기·강조 위치·고른 절 페이지 나누기
  src/features/update/update_service.dart -- GitHub Releases(yjchae/worship_slide) 확인·다운로드
```

### 발표 창 (네이티브)

발표 화면은 Flutter가 아니라 **네이티브 창**이다. MethodChannel 3개로 제어한다.

- `worship_slides/presentation` — Dart → 네이티브: open / updatePage / toggleBlackout / close / mediaToggle / mediaSeek,
  싱어 화면 openSingerWindow / updateSinger / closeSingerWindow
- `worship_slides/presentation_main` — 네이티브 → Dart: `presentationClosed`, `singerClosed`, `mediaState`(재생 위치 JSON),
  `singerKey`(`"next"`/`"prev"` — 싱어 화면에 포커스가 있을 때 누른 넘기기 키)
- `worship_slides/save_panel` — 저장 위치 선택 (macOS NSSavePanel)
- `worship_slides/speech` — 성경 음성 검색: `start {grammar, hints}` / `stop`, 네이티브 → Dart `partial`·`final {text}`·`error {message}`
  (macOS `BibleSpeechListener` = Speech, Windows `speech_channel.cpp` = Windows.Media.SpeechRecognition)
- `worship_slides/ocr` — 악보 가사 줄 이미지 OCR: `isAvailable` / `recognize({paths})`
  (macOS `SheetTextRecognizer` = Vision, Windows `ocr_channel.cpp` = Windows.Media.Ocr)

| 플랫폼 | 구현 | 렌더링 |
|--------|------|--------|
| macOS  | `macos/Runner/MainFlutterWindow.swift` (`PresentationWindowController`) | WKWebView + 생성한 HTML/CSS |
| Windows| `windows/runner/presentation_channel.cpp` | GDI `DrawTextW` + GDI+ 이미지 |

보조 모니터가 있으면 그 화면에 borderless 전체화면으로, 없으면 1280x720 창으로 띄운다.
**macOS 이미지 페이지는 바탕(배경 색·배경 그림)이 같으면 문서를 다시 읽지 않고 그림만 바꾼다**(`swapImage`: 새 그림을 `decode()` 한 뒤 `<img>` 를 바꿔 끼움, 문서를 다 읽은 뒤(`didFinish`)에만).
다시 읽으면 새 문서가 그림을 다 풀기 전에 한두 프레임(실측 5~23ms) 배경만 그려져, 거의 같은 장이 이어지는 PPT 애니메이션 단계·편집 페이지 단계에서 화면이 떨려 보였다. Windows 는 GDI 이중 버퍼라 해당 없음.
관객 창은 **항상 위가 아니다**(macOS `level = .normal`, Windows `WS_EX_TOPMOST` 없음) — 다른 프로그램 창을 관객 모니터에 띄워 그 위에 올릴 수 있게.
대신 다른 프로그램이 앞에 있으면 그 모니터의 메뉴 막대(macOS, 디스플레이마다 별도 Spaces)·작업 표시줄(Windows, 모든 디스플레이에 표시)이 관객 창 위에 보일 수 있다.

**모니터 선택**: 앱 바 '발표 시작' 옆 모니터 버튼 → 관객·싱어 창 각각 '자동 / 모니터 N'. 네이티브 `getScreens`
(순서 = macOS `NSScreen.screens`, Windows `EnumDisplayMonitors`)가 목록을 주고, `openWindow`·`openSingerWindow` 가
`screen` 번호(-1 = 자동)를 받는다. 이미 열려 있으면 그 모니터로 옮긴다. 선택은 `Application Support/screen_choice.json`
에 번호+이름으로 남고(`ScreenChoiceStore`), **번호와 이름이 둘 다 맞을 때만** 쓴다(`ScreenChoice.resolve`) — 이름이 겹치는
모니터가 흔해서 이름만으로 찾으면 메인 창 모니터를 고를 수 있다. 메인 창 모니터·다른 쪽 창이 쓰는 모니터는 고를 수 없고,
열 때 그렇게 되어 있으면(메인 창을 옮김 등) 자동으로 연다.
전체화면 창은 연 뒤 모니터 해상도가 바뀌어도(프로젝터·AirPlay 가 연결 직후 해상도를 다시 잡음) 옛 크기로 남아 화면 밖으로
넘치므로, 화면 설정이 바뀌면 그 모니터의 지금 크기로 다시 맞춘다(발표·싱어 창). 모니터는 해상도가 바뀌어도 그대로인 값으로 찾는다 —
macOS `didChangeScreenParametersNotification` + `NSScreen.displayID`, Windows `WM_DISPLAYCHANGE` + 장치 이름(`monitor_fit.h`).
모니터가 (잠깐) 없으면 아무것도 안 한다 — 프로젝터는 해상도를 다시 잡으며 잠깐 빠졌다 돌아오는 일이 흔하고, 돌아오면 다음 알림에서 맞춘다
(빠지면 일반 창으로 내리는 처리를 넣었다가, 잠깐 빠진 순간 내려가서 영영 안 돌아와 뺐다).

**싱어 화면**: 발표 중 발표 보기 머리줄의 '싱어 창 열기' 버튼으로 여는 두 번째 네이티브 창. 디자인(배경·폰트·위치)은
무시하고 현재 페이지(크게, 63%) + 다음 페이지(작게, 37%)를 어두운 고정 레이아웃으로 그린다(글자 크기는 상자에
맞춰 자동). **줄은 원본 그대로**(자동 줄바꿈 없음) — 가장 긴 줄이 들어가게 글자를 줄여서 관객 화면과 줄 수가 같다.
단 그러다 글자가 창 높이의 3.5% 보다 작아지면(긴 성경 구절) 그때만 자동 줄바꿈한다. 스타일을 싣지 않는 별도 JSON(`SingerViewData`)을 받는다. 보조 가사는 디자인의 보조 언어 스위치를 따른다.
- 모니터를 고르지 않았으면(자동) 메인 창도 관객 화면도 아닌 모니터(3번째)가 있으면 거기 전체화면으로, 없으면 메인 창 모니터에 960x600 일반 창으로
  열린다. 사용자가 원하는 모니터로 끌어 놓고 **더블클릭(또는 F, Windows 는 F11 도)** 으로 전체화면을 켜고 끈다. ESC 는
  전체화면 풀기만, 창 닫기는 Ctrl+F4(macOS 는 ⌘F4 도) — 발표 창과 같은 이유(잘못 눌러 꺼지는 사고 방지)
- 열 때 키 포커스를 가져가지 않는다(메인 창 넘기기 단축키 유지). 싱어 창을 클릭해 포커스가 가도 화살표·Space·PageUp/Down 은
  `singerKey` 로 Dart 에 넘겨 똑같이 넘어간다
- **시계·경과 시간**: 머리줄에 `오후 7:32 · 12:05 / 20:00`(목표 80% 넘으면 주황, 넘기면 빨강). 값은 `PresentationTimer`
  (쌓인 시간 + 흐르기 시작한 시각) 하나 — 발표를 시작하면 0부터, 끝나면 멈춘다. 싱어 JSON `clock`
  (`show`·`elapsed_ms`·`running`·`target_ms`·`rev`)을 받은 순간부터 각 화면이 자기 시계로 센다(매초 안 보낸다).
  일시정지·리셋·목표·'싱어 표시' 스위치(발표 보기 경과 시간 칸)는 `rev` 를 올리고 알린다 → `_sendSingerView`.
  흐르는 `elapsed_ms` 는 다시 보낼지 비교할 때 뺀다(`_singerDedupeKey`). 휴대폰 서버는 `elapsed_ms` 를 빼고 저장했다가
  보낼 때 그 순간 값을 `{"clock_ms":N,` 로 맨 앞에 붙인다 — 늦게 연 휴대폰도 맞는 값을 받고, 폴링마다 1.5초 넘게 어긋날 때만 다시 맞춘다
- 갱신은 `_sendCurrentSlide` 에 얹혀 있다(페이지가 바뀌는 모든 경로가 거기를 지난다). 블랙아웃 중에도 가사는 계속
  보이고 "관객 화면 꺼짐" 표시만 뜬다. 발표를 끝내면 같이 닫힌다
- macOS `SingerWindowController`(MainFlutterWindow.swift, WKWebView HTML), Windows `windows/runner/singer_window.cpp`(GDI)
- **휴대폰 화면 — 싱어창**: 발표 보기 머리줄의 '모바일 연결' 버튼(발표 전에도 됨, 켜져 있으면 '모바일 연결됨') → 앱 안 HTTP 서버(`SingerWebServer`, `dart:io`, 포트 8765·쓰고 있으면 아무 빈 포트)를
  켜고 `http://<사설 IP>:<포트>` 와 그 QR(`qr_flutter`, 다이얼로그를 열 때마다 지금 IP 로 새로 만든다)을 보여 준다. 같은 와이파이의 휴대폰 브라우저가 SSE(`/events`)로 같은 `SingerViewData` JSON 을 받는다
  (`_sendSingerView` 에 얹혀 있다 — 네이티브 싱어 창이 닫혀 있어도 보낸다). 페이지 이미지는 로컬 경로를 내보내지 않고
  `/img/current`·`/img/next` 로 지금 두 장만 준다(망 안의 다른 기기가 아무 파일이나 읽지 못하게). 발표를 끝내면 같이 꺼지지만,
  사용자가 켜 둔 채('끄기' 안 누름) 끝냈으면 다음 발표 시작 때 저절로 다시 켠다(`_mobileWebWanted`, 실행 동안만).
  **키(토큰)가 없다** — 싱어창 `http://<IP>:<포트>/`, 발표자 모드 `/presenter`. 주소가 늘 같아서 발표를 껐다 켜거나 연결이 끊겨도
  휴대폰은 다시 찍을 필요 없이 저절로 다시 붙는다(SSE 가 닫히면 3초 뒤 새로 연다). 대신 같은 와이파이의 누구나 열 수 있다(사용자가 고른 편의 쪽).
  발표자 페이지의 요청만 `?p=1` 을 달아 발표자 쪽 값(메모·목록·조작)을 받는다.
  **발표자 쪽만 PIN 4자리**(`PresenterPinStore` → `Application Support/presenter_pin.txt`, 처음 무작위, 휴대폰 화면 창 '발표자 모드' 탭에서 보고 바꾼다):
  쿠키 `ws_pin`(HttpOnly·SameSite=Lax·1년)이 맞아야 하고 없으면 `/presenter` 는 PIN 입력 페이지(`pinPageHtml`, `POST /login`), `p=1` 요청은 401 → 휴대폰 페이지가 다시 읽혀 PIN 을 묻는다.
  PIN 을 바꾸면(`presenterPin` setter) 발표자 SSE 를 끊어 들어와 있던 휴대폰도 다시 묻는다. 5번 틀리면 30초 잠금(접속 주소마다 — 터널로 온 요청은 한 묶음).
  POST 는 Origin 이 Host(또는 터널 주소)와 다르면 403(같은 망의 다른 웹 페이지가 조작 못 하게). `/login` 본문은 256바이트까지, 깨진 본문은 틀린 PIN. 싱어창은 PIN 없이 열린다. 이미지는 `v`(경로+수정 시각)가
  지금 것과 다르면 404 + `no-store`(빠르게 넘길 때 브라우저가 엉뚱한 이미지를 기억하지 않게). start/stop 은 큐로 차례만 돈다.
  주소 후보는 사설망 IPv4 만, VPN·가상 머신 인터페이스는 빼고 와이파이·유선을 앞에 둔다(`lanAddresses`).
  화면 꺼짐 방지(`navigator.wakeLock`)는 https 에서만 되므로 같은 망(http) 주소에선 안 걸린다 — 휴대폰 자동 잠금을 끄라고 안내한다.
  처음엔 OS 방화벽이 들어오는 연결을 물으므로 허용해야 한다. 페이지 HTML 은 `singerPageHtml` 상수(네이티브 싱어와 같은 모양·맞춤 규칙)
  - **바깥 망(LTE 등) 주소**: `cloudflared` 가 깔려 있으면 서버를 켤 때 Cloudflare 임시 터널(`cloudflared tunnel --url`,
    계정 불필요)을 같이 띄워 `https://<이름>.trycloudflare.com/`(발표자 `/presenter`) QR 을 하나 더 보여 준다(`SingerWebServer.tunnel`).
    LibreOffice·Tesseract 같은 **선택 의존성** — 없으면 다이얼로그 안 '자동 설치' 버튼(`_CloudflaredInstallButton`, `LibreOfficeInstaller` 를 패키지 이름만 바꿔 씀: winget `Cloudflare.cloudflared`·`brew install cloudflared`)이 깔고 `retryTunnel` 로 서버는 그대로 둔 채 터널만 띄운다. 같은 망 주소는 그대로. 찾는 곳은 앱 폴더 →
    Homebrew·`Program Files`·WinGet Links → PATH(Finder 로 띄운 macOS 앱은 PATH 에 Homebrew 가 없다). 서버를 끄면 터널 프로세스도 죽인다.
    **인터넷이 잠깐 끊겨도 주소는 그대로다** — cloudflared 는 처음 붙은 뒤엔 포기하지 않고 같은 터널로 다시 붙는다
    (`supervisor.go` `retryForever`). `--retries 2` 는 다시 붙는 간격을 20~40초로 줄이려는 값(기본 5 면 최대 5분).
    프로세스가 죽었을 때만 `_runTunnel` 이 새로 띄우고, 그러면 주소가 바뀐다 — 임시 터널로는 피할 수 없다.
    앱 종료는 `AppLifecycleListener.onExitRequested` 에서 끄고, 그 신호가 안 오는 경우(강제 종료, Windows 에서 발표 창이
    열린 채 닫기 — Windows 는 마지막 창일 때만 종료 요청을 보낸다)는 pid 파일(임시 폴더)로 다음 시작 때 치운다(`killLeftoverTunnel`,
    이름이 cloudflared 일 때만). 터널 주소도 키가 없으니 주소를 아는 사람은 누구나 연다
    **임시 터널은 SSE 를 흘려보내지 않는다**(헤더만 오고 본문이 안 온다 — 실제로 확인). 그래서 https 로 열린 페이지는
    `/state`(지금 JSON)를 0.5초마다 묻고(실패하면 3초까지 늘려 계속, 화면이 가려지면 쉼), http(같은 망)만 SSE 를 쓴다. https 라 `navigator.wakeLock` 도 그쪽에서만 걸린다.
    트래픽은 Cloudflare 를 거쳐 가고(거기서 TLS 가 풀린다), 주소를 아는 사람은 어느 망에서든 본다
- **휴대폰 화면 — 발표자 주소 (발표자 모드 / 싱어창)**: 다이얼로그 탭 '싱어창 | 발표자 모드' 중 '발표자 모드' 쪽 QR. 서버·터널·페이지 HTML 은 싱어창과 같고, **경로만 다르다**
  (`/presenter`, `SingerWebServer.presenterPath`). 이 경로로 열면 `<body class="remote">` 로 내보내고, 머리줄 **[발표자 모드 | 싱어창]** 으로 두 화면을 오간다
  (기본 발표자 모드, 휴대폰마다 `localStorage` `presenter_view`, 문서 제목도 바뀐다). 싱어 주소(`/`) 화면엔 전환이 없다(싱어창만).
  - **발표자 모드**(`body.presenter`): 맨 위 '◀ 이전 · n / N·시계 · 다음 ▶'(기존 `go(±1)`, 처음·끝은 비활성), 제목 줄, 현재(폭 70%)·다음(오른쪽 작게) 16:9(`layoutPresenter`),
    아래 '모든 페이지' **한 줄 가로 스크롤**(세로·가로 화면 공통) 썸네일, '화면 끄기' 길게 누르기(가로 화면은 맨 위 ⏻). 가로 화면(`body.land`)은 위 두 줄이 한 줄이 된다.
    썸네일을 누르면 `goto&id=<슬라이드 키 uid:페이지:자동여백>` → `_handleRemoteControl` 이 `_slideInfoKey` 로 찾아 `_goToSlide`(없으면 무시).
    누른 칸은 점선 → 바뀌면 노란 테두리, 2초 안에 안 바뀌면 '페이지 목록이 바뀌었습니다' + 목록 다시 받기. 지금 칸은 가로 가운데로 스크롤하되 손으로 민 지 3초 안이면 안 한다(`n / N` 누르면 바로).
    목록은 `_sendSingerView` 가 `pages`(`phonePageList`)로 넘기고 서버는 JSON 엔 판 값 `pages_rev` 만 싣는다 — 휴대폰은 그 값이 바뀔 때·다시 연결될 때만 `GET /pages?p=1`(발표자 쪽만)로 받는다.
    그림 썸네일은 `/img/page/<n>?v=`(서버가 `thumbnailer` = `_phoneThumbnail` 로 폭 320 PNG 로 줄여 서버 켜 있는 동안 기억). 코드는 늘 끄고, 밀기·확대·양끝 누르기 제스처도 끈다(확대 표시도 안 한다)
  - **싱어창**(발표자 주소): 예전 '발표자 리모컨' 그대로 — 좌우 밀기·양쪽 끝(22%) 누르기 = 넘기기,
    두 손가락 = 확대(확대 중 한 손가락 = 옮기기), 가운데 두 번 누르기 = 확대 풀기, '화면 끄기' 0.6초 길게 = 블랙아웃. 발표자 메모도 보인다.
  - `POST /control?p=1`(발표자 쪽만, GET 은 403) → `SingerWebServer.onControl` = `_handleRemoteControl`. 응답에 바뀐 상태 JSON 을 실어
    터널(폴링)에서도 넘긴 휴대폰은 바로 바뀐다
  - 넘기기는 `from`(휴대폰이 보던 쪽 번호)이 지금 쪽과 같을 때만 — 늦게 온 요청·리모컨 두 대·PC 에서 먼저 넘긴 경우 두 장씩 넘어가지 않게.
    블랙아웃도 토글이 아니라 `on=0|1` 원하는 상태를 보낸다
  - 확대는 발표 보기 '영역 확대'(`_zoomCenter`·`_zoomScale`·`_sendZoom`) 그대로다. 휴대폰의 현재 페이지 칸은 비율이 자유롭고, 그 안에 가운데로 맞춘 **16:9 틀**(`slideFrame`)
    좌표 = 슬라이드 좌표. 단 가사 페이지는 휴대폰이 디자인 없이 글자만 그리므로 확대 위치가 실제 슬라이드 배치와 조금 다를 수 있다(PPT 이미지는 정확)
  - **발표자에게 메시지 = 알림, 60초 뒤 사라짐**: 발표 보기 '발표자에게 메시지' 칸에서 '보내기'(Enter)를 누를 때만 나간다(`_presenterMessage`, 페이지와 무관, 콘티에 저장 안 함). 입력칸은 서버(`SingerWebServer.running`)가 켜져 있을 때만 쓸 수 있고, 서버가 꺼지면(발표 종료 포함) 비운다.
    보낼 때마다 `message_id` 를 올리고 60초 타이머(`_messageTimer`, 새로 보내면 다시 시작)가 끝나면 PC 가 비워 다시 보낸다 — 기준 시계는 PC 하나. PC 칸엔 '보냄 · 1분 뒤 사라짐'.
    휴대폰(발표자 주소 두 모드 공통)은 `message_id` 가 바뀌면 맨 위 흰 띠(`#message`)를 페이드 인 + 진동 + 남은 시간 막대로 띄우고, 받은 순간부터 60초 뒤(PC 비움 신호를 놓쳐도) 또는 `message` 가 비면 페이드 아웃·자리 없앰. 띠를 누르면 그 휴대폰만 닫힌다.
    같은 글을 다시 보내도 id 가 바뀌어 다시 뜬다. `message`·`message_id` 는 `remoteOnlyKeys` 라 싱어 주소·네이티브 싱어 창에는 안 간다. 띠에서 시작한 터치는 확대도 넘기기도 안 한다(좌우 밀기까지 막는 점이 `#note` 와 다르다)
  - 싱어창(싱어 주소·발표자 주소 공통) 머리줄의 '좌우/위아래' 버튼으로 현재·다음 페이지 배치를 바꾼다. 휴대폰마다 `localStorage`(`singer_layout`)에 기억한다.
    현재·다음 사이 막대(`#split`)를 끌면 비율이 바뀐다(현재 몫 0.3~0.85, 기본 0.65, `singer_split`). 아이폰 가로 노치에 안 잘리게 좌우도 `safe-area-inset` 만큼 띄운다.
    다음 페이지 글자는 현재 페이지 글자의 0.75 배를 넘지 않는다(`fitAll`) — 짧은 다음 가사가 현재보다 크게 보이지 않게
  - `note`·`zoom`·`message`·`message_id`·`pages_rev` 는 `_sendSingerView` 가 얹고(`pages_rev` 는 서버가 만든다), 서버가 싱어 쪽(`p=1` 없음)에서는 뺀다(`remoteOnlyKeys`) — 싱어 화면에는 메모·페이지 목록이 안 보인다

### Python (`python/ppt_tool.py`, 약 3,100줄)

Flutter가 서브프로세스로 호출하고 stdout의 JSON을 읽는다.

- `import <폴더>` — `.ppt`/`.pptx` 재귀 탐색 → 한/영 가사 분리 → `{songs, processed_count, errors, libreoffice_missing}`
- `render <파일> [--no-animation]` — 외부 PPT/PDF 전 페이지를 PNG로
  (애니메이션 펼치기 → soffice → PDF → PyMuPDF → 페이지별 PNG).
  `.pdf`는 soffice 변환을 건너뛰므로 LibreOffice 없이도 된다
- `export <JSON payload>` — 콘티 + 스타일로 새 PPTX 생성 (곡/성경/이미지/빈 페이지 슬라이드)
- `sheet <파일 | --clipboard>` — 악보(이미지·PDF·클립보드 그림)에서 오선 아래 가사만 →
  `{source_name, lyrics, lines, page_count, staff_count, text_layer}`
  (OCR 이 필요한데 Tesseract 가 없으면 `{"error": "tesseract_missing"}`)
- `sheet <파일 | --clipboard> --ocr-lines <폴더>` — OS 내장 OCR 1단계: 가사 줄 이미지만 잘라 두고
  `{needs_ocr: true, job, images}` (OCR 이 필요 없으면 위와 같은 최종 결과)
- `clipboard <out.png>` — 클립보드 그림 → `{path}`(복사한 그림 파일이면 그 경로) / `{"error": "clipboard_empty"}`. Windows 편집 페이지 붙여넣기용
- `layout <pptx|ppt> <작업 폴더>` — 슬라이드마다 편집 페이지 요소(`page_elements` 형식) + 요소를 지우고 구운 배경 PNG(`python/pptx_layout.py`).
  계약은 `planning/ppt-style-editor/shapes-contract.md`. 그림·배경은 작업 폴더에 생기고 앱이 `page_images/` 로 복사한 뒤 지운다. `{"error": "libreoffice_missing"}`.
  stderr 에 진행 줄 `{"progress": "read", "n", "total"}`·`render`·`fonts`·`convert`, `percent`(전체 0~100, 모르면 없음 → 앱은 흐르는 막대). macOS LibreOffice 는 굽는 동안 진행을 안 알려 줘서 10장이 넘으면 쪽 범위 8묶음쯤으로 나눠 둘씩 동시에 굽고 합친다(`_convert_in_ranges`, 프로필 `libreoffice_profile_0·1`, 실패하면 한 번에). SIGTERM 을 받으면(`Cancelled`) 자식 프로세스 그룹(`_run_child`)을 죽이고 임시 폴더를 지운 뒤 130 으로 나간다
  글: 문단 `pPr/defRPr` 서식도 읽는다. 자동 번호(`buAutoNum`)는 앱 번호 목록(늘 1부터)이 아니라 PPT 에 보이던 번호(시작 번호·모양) 그대로 글자로 넣는다(`_auto_number` — 성경 절 번호). 번호 색은 `buClr`, 내어쓰기는 감긴 줄 앞 빈칸으로 맞춘다(`_keep_words`, 왼쪽 정렬만). 앱 목록·이 PC 에 없는 글꼴은 PPT 에 심은 것을 풀어 `fonts_installed` 에 싣는다(`_embedded_fonts`, 다시 켠 뒤엔 Dart `embeddedFontFiles` 가 캐시에서 찾는다).
  글꼴 파일은 이름마다 보통(400·기울임 아님)과 굵게를 OS/2 표로 고른다(`_pick_faces` = Dart `pickFontFaces`). 줄·문단 간격은 줄 서식 `line-height`(PowerPoint 한 줄 = 글자 크기 × 1.2, 글꼴 무관 — `LINE_EM`), 글자 간격·외곽선·번짐·그림자와 사진 테두리·그림자도 옮긴다. 못 옮긴 꾸밈만 `effects_lost`.
  Flutter 는 한글을 음절에서 끊어서, 감기는 한글 줄은 낱말 앞에서 **진짜 줄바꿈으로 나눠** 싣고(`_keep_words`, 글 상자·사각형만 — 표 칸·특수 모양은 아직) 글에 맞춘 상자(spAutoFit)는 높이로 PowerPoint 줄 수를 알아내 폭을 넓힌다(`_fit_grow`).
  사진의 EXIF 회전 표시는 1로 지운다(`_without_orientation` — PowerPoint 는 무시, Flutter 는 또 돌린다).
  애니메이션은 클릭 순서 + 나타내기·끝내기 효과(`anim_in`·`anim_out`, 아래 편집 페이지 '움직이는 효과')를 살린다: 요소에 클릭 단계 `appear`(나타남)·`disappear`(사라짐, > appear)를 싣는다(0 이면 키 없음). 단계 s 에서 보임 = appear ≤ s < disappear.
  두 값을 합쳐 슬라이드 안 1..n 으로 다시 매기고 슬라이드 `steps` = n + 1(1 = 없음). `anim_lost`(paragraph·exit·group_child·overlap·too_many, 0 아닌 것만) —
  사라졌다 다시 나타나는 것은 `exit`, 문단 단위 사라짐은 `paragraph` 로 센다. 첫 묶음이 `withEffect`·`afterEffect` 면 처음부터 보임.
  쉬는 장에서 한 번도 안 보이는 도형(자동 시작 첫 묶음에서 사라짐, 같은 클릭에 나타났다 사라짐)은 요소에서 빼고 배경에서도 지운다.
  **요소로 못 바꾼 도형(차트·세로 쓰기·모르는 프리셋…)은 배경이 아니라 겹침 순서 자리의 그림 요소로 떼어 낸다**(3차, `_detach` 자리):
  A판(그 도형 있음)·B판(지움, 배경) 두 번 구워 두 판이 다른 픽셀만 투명 PNG 로 잘라 낸다(`_detached_image`, 진행 줄 `render n=2`) — 애니메이션도 그 요소의 appear·disappear.
  겹치는 떼어 낸 도형은 한 장으로 묶어 가장 아래 자리에(단계가 다르면 처음부터 보임 = `overlap`), 두 판이 같으면 요소를 안 만든다. 동영상·소리는 배경(포스터)이고, 재생할 수 있는 동영상(mp4·m4v·mov·webm, 내장 또는 연결 파일)은 파일을 꺼내 `{type: video, rect, path}` 요소도 낸다(`_video_element`) — 앱은 이 요소를 그리지 않고(`PageUnknownElement` 로 보존) 발표 창이 그 자리에서 튼다(`pageVideoOf` → `_freePageVideo`, PPT 이미지 페이지 `_pptMedia` 와 같은 미디어 레이어, 같은 항목의 단계끼리 끊지 않음). `.wsconti`·클라우드에선 빼고(`mapBackgroundPaths`), 파일이 없으면 안 튼다. 이동 경로(`animMotion`, 시작점 → 끝점 직선, 곡선도 곧게)는 요소를 이동 전·후 조각으로 나누고(`_split_moves`) 뒤 조각에 `move` 효과를 단다 — 앞 조각은 그 클릭에 효과 없이 빠지고 뒤 조각이 옛 자리에서 미끄러져 온다. 떼어 낸 그림·문단·그룹 안 도형의 경로는 `anim_lost.path`. 굽지 않으면(테스트) 떼어 낸 자리는 빠진다.
  **표는 `table` 요소 하나다**(`_convert_table`, 형식은 계약 문서 '표'): 열·행 크기 + 칸(채우기·글·여백, 합친 칸 `rs`·`cs`) + 테두리 `lines`(맞닿은 변은 하나, 이어지는 같은 선은 합침). 빈 칸도 글 서식을 싣는다. 돌리거나 뒤집은 그룹 안 표는 그림.
  표 스타일은 파일의 `ppt/tableStyles.xml` 정의로 풀고, 정의 없음·세로 쓰기·300칸(`MAX_TABLE_CELLS`) 초과·그림/무늬 채우기·대각선 테두리면 표 전체를 그림으로 떼어 낸다(`dropped.table`). 클릭 단계·효과·이동 경로는 다른 도형처럼 표째 붙는다. 행 높이는 `h` 와 글이 감긴 높이 중 큰 값 — 낱말째 감기(`_wrapped_lines`)를 이 PC 에 깔린 그 글꼴 폭(없으면 Pretendard, 한글은 0.94em)으로 재고 줄 높이는 1.2 고정이라, 없는 글꼴은 한 줄 어긋날 수 있다.
  그룹은 자식마다 따로 바꾸고(못 바꾼 자식만 떼어 냄), 회전·뒤집은 그룹은 자식 자리를 캔버스 픽셀에서 돌리고 거울로 옮긴다(`_transform_group`). `_click_steps(with_kind=True)` 는 이 경로만 쓰고 render 경로는 그대로
- `sheet-finish <job.json> <ocr.json>` — 2단계: 앱이 읽은 결과(`{경로: [{text, confidence, x, y, w, h}]}`)로 마무리

## 중요 설계 결정

- **Python 실행 방식**: PyInstaller 실행 파일만 탐색·호출한다 (`.py`를 직접 실행하지 않는다).
  탐색 경로는 CWD·실행 파일 위치·`$PWD`의 모든 상위 폴더 아래 `python/[ppt_tool/]ppt_tool`
- **onefile이 아니라 onedir**: onefile은 호출마다 아카이브를 임시폴더에 풀고 macOS가 매번 검사해서
  **실행 1회당 약 10초**가 든다. onedir는 0.12초
- **가사 페이지 구분자**: 빈 줄(`\n\n`). 예전 `###` 구분자는 DB version 6 마이그레이션에서 일괄 변환됨.
  선행 빈 줄은 "빈 페이지"로 보존된다 (`praise_song.dart` 참고)
- **한/보조 언어 분리 기준** (`is_sub_line`): 한글이 없고 글자(alpha)가 있으면 보조 언어 줄.
  예전엔 라틴 비율 ≥ 60% 였는데 그러면 일본어·중국어가 한국어 쪽에 섞였다.
  숫자·기호만 있는 줄은 alpha 가 없어 예전처럼 본문 쪽에 남는다
  **단, 글자 색이 우선이다.** PPT 는 번역 가사를 다른 색(주로 주황 `FFC000`)으로 칠해 두므로, 한글 줄에 가장 많이 쓴
  색(`_main_lyrics_color`)과 같은 색인 영어 줄은 원곡 가사(`How great is our God`, `(x2)`)로 보고 본문에 남긴다.
  한글 줄이 없으면(영어 원곡) 흰색, 흰 줄도 없으면 가장 많이 쓴 색이 원본 색. 앱 화면의 "한글 가사"는 "원본 가사"로 부른다
- **DB 위치**: 실행 파일 옆 (`worship_slides.db`). macOS는 `.app`에서 3단계 위. 앱 폴더를 통째로 옮겨도 데이터가 따라온다
- **스키마 올리기 전 자동 백업** (`backupBeforeUpgrade`): DB 를 열기 **전에** 파일 헤더(오프셋 60, user_version)를 직접 읽어
  `PraiseDatabase.schemaVersion` 보다 낮으면 `worship_slides.db.v<옛 버전>.bak` 으로 복사해 둔다(임시 이름 → 이름 바꾸기, 남은 `-journal`·`-wal` 도 같이).
  같은 버전 사본이 이미 있으면 두고(처음 것이 가장 믿을 만하다), 새 DB·최신 DB 는 복사하지 않는다. 실패해도 앱은 연다(`app.log` `[db]`).
  옛 앱으로 돌아가야 하면 이 파일을 `worship_slides.db` 로 이름 바꿔 쓴다. 지우지 않는다(버전마다 한 개라 쌓이지 않는다)
- **찬양·콘티 동기화 (구글 드라이브) — 모두 손으로 한다**: 처음엔 1분마다·고친 3초 뒤 자동으로 맞췄는데
  자동이라서 생기는 문제(동시에 쓰기·반쯤 올라온 파일·재시도·시계 차이)가 끝없이 나와 **버튼을 누를 때만** 맞추도록 바꿨다.
  자동으로 하는 건 **프로그램을 켤 때 한 번** 서버를 보고(`SyncService.checkForUpdates`) 새 찬양·바뀐 찬양·새 콘티가 있으면
  알림 창으로 묻는 것뿐이다('나중에 / 콘티 보기 / 찬양 동기화'). 이 확인은 DB 를 안 바꾼다 — 실제 합치기를 트랜잭션 안에서
  돌리고 되돌려 센다(`SongSyncRepository.preview`, 셈이 합치기와 똑같다. 켤 때 한 번이라 그동안 DB 쓰기가 잠깐 막히는 건 감수).
  **지난번에 안 올린 이 PC 의 수정**도 알린다 — 내 파일과 지금 찬양을 비교한다(`_ownFileUpToDate`, 쓴 시각·표시·PC 이름 빼고).
  한 번 알린 클라우드 콘티는 `song_sync.json` 의 `seen_contis` 에 남겨 다음에 켤 때 다시 알리지 않는다(클라우드 창엔 그대로)
  - SQLite 파일을 드라이브에 두지 않는다(두 PC 가 동시에 쓰면 깨지거나 사본이 생긴다)
  - **접속은 Drive REST API 로 직접, 키 하나로** (`DriveSyncStore`): PC 에 드라이브 앱·구글 로그인이 필요 없다. 관리자가
    `scripts/make_sync_key.py`(OAuth 데스크톱 클라이언트 JSON 필요, 콘솔 준비는 스크립트 머리말)를 한 번 돌려 자기 계정으로 로그인하면
    폴더를 만들고 `WS1-` + base64url(JSON: client_id·client_secret·refresh_token·folder_id·folder_name) 키를 출력한다.
    사용자는 동기화 창에 붙여 넣기만 한다(`SyncService.connect` 가 폴더까지 열어 보고 `Application Support/sync_key.txt` 에 저장).
    **키는 git·배포 zip 에 넣지 않는다**(공개 레포) — 관리자가 쓸 사람에게만 따로 건넨다. 모든 PC 가 관리자 계정으로 접속하지만
    권한이 `drive.file` 이라 이 앱이 만든 파일만 보인다(손으로 만든 폴더는 못 본다 → 폴더도 스크립트가 만든다). 동의 화면을
    '프로덕션'으로 게시해야 refresh token 이 7일 뒤 만료되지 않는다. 키를 끊으면(구글 계정 권한) 모든 PC 가 막히고 새 키를 건넨다
  - 파일은 폴더 하나에 평평하게 둔다(하위 폴더를 만들면 두 PC 가 동시에 만들 때 둘이 된다). 드라이브는 같은 이름 파일을 여럿
    둘 수 있어서 쓸 때는 가장 최근 것을 바꾸고 지울 때는 모두 지운다. 올리기는 늘 resumable 한 번(단순 올리기는 5MB 까지).
    테스트는 같은 `SyncStore` 를 로컬 폴더로 구현한 `FolderSyncStore` 로 여러 PC 를 흉내 낸다(`useStore`)
  - **찬양 동기화 버튼**(`syncSongs`): PC 마다 자기 찬양 전부를 JSON 파일 하나로만 쓴다(`<기기 id>.json`).
    누르면 다른 PC 파일들을 읽어 합치고 내 파일을 쓴다. 찬양을 고치면 상태 줄에 '동기화 안 한 찬양 있음'만 뜬다(`hasLocalChanges`)
  - 곡마다 `praise_songs.uid`(무작위 32자 hex) + `updated_at`(ms, DB version 17). id 는 PC 마다·임포트마다 달라서 못 쓴다.
    **곡마다 나중에 고친 쪽이 이긴다**(같은 시각이면 내용 문자열 비교 — 어느 PC 에서든 같은 답). 지운 곡은 `song_tombstones` 에
    남아 다른 PC 에서도 지운다(전체 초기화도). 지운 뒤 다른 PC 에서 고쳤으면 고친 쪽이 이긴다
  - 보조 언어 가사는 곡과 따로 (제목, 언어)마다 맞춘다(`song_translations.updated_at` + `translation_tombstones`) — 곡 레코드에
    실으면 같은 제목의 다른 곡·받는 쪽에만 있는 언어가 지워졌다
  - 두 PC 가 따로 가져온 같은 곡(제목·원본·영어 가사가 **똑같음**)은 작은 uid 로 합치고 `song_uid_aliases`(옛 uid → 지금 uid)에 남겨
    파일에도 싣는다. **제목만 같고 가사가 다르면 둘 다 남긴다.** 합친 뒤 따로 고쳐 가사가 달라졌으면 한쪽에 새 uid 를 준다.
    합치기 반복 중에 uid 를 합치면(`_renameUid`) 뒤에 오는 옛 uid 의 판도 지금 uid 로 다룬다
  - 지운 기록에 **내용 해시**(`content_hash`, 제목·가사 FNV)도 싣는다(`deleted_content`) — 동기화를 켜기 전에 한 PC 에서 지운 곡이
    다른 PC 의 같은 곡(uid 만 다름)으로 되살아나지 않게. 지운 쪽이 같은 내용 곡을 아직 갖고 있으면 번지지 않는다(`_ContentTombstones`)
  - 고치거나 지운 시각은 그 곡의 지금 시각보다 늘 늦게 찍는다(`PraiseRepository._after`, 시계가 앞선 PC 에서 온 곡 대비).
    곡을 열었다 그냥 저장하면(`updateSong` 에 바뀐 게 없으면) 시각을 안 올린다. `replaceAllSongs` 는 같은 제목·가사 곡의 uid 를
    그대로 쓰고(전체 교체가 "모두 삭제 + 새로 추가"로 번지지 않게) 파일 이름만 바뀌었으면 시각을 올린다
  - 기기 id 가 겹치는 PC(설정 폴더째 복제·마이그레이션) 대비: 내 파일에 실행마다 새 표시(`writer`)와 쓴 시각(`written_at`)을 싣고,
    그 시각을 **파일보다 먼저** 설정에 남긴다(못 남기면 쓰지 않는다). 이번 실행에서 쓴 뒤 다른 표시로 바뀌었거나, 처음 볼 때 내
    기록보다 늦게 쓰였으면 다른 PC 다 → 새 id 로 비킨다. `written_at` 은 내용 비교에서 빼고(안 바뀌었으면 다시 안 쓴다) 맨 앞에 붙인다
  - **합칠 때 내 파일(`<기기 id>.json`)도 같이 합친다**(`_withOwn`). 정말 내 것이면 지난 상태라 바뀌는 게 없다. 한 PC 에 앱을 두 군데
    풀면 DB 는 실행 파일 옆이라 따로인데 설정(기기 id·`written_at`)은 Application Support 하나라 같아서 위 검사로도 못 가린다 —
    예전엔 그 파일을 "내 것"으로 보고 안 읽은 채 덮어써서 다른 쪽에서 지운 곡이 영영 안 지워졌다
  - 다른 PC 파일을 못 읽으면(받다 끊김·깨짐) 그 PC 만 빼고 합치고 "N개 못 읽음, 잠시 뒤 다시 눌러 달라"고 알린다
    (`SyncStatus.warning` — 실패(`lastError`)가 아니라 상태 줄은 '동기화 확인 필요').
    레코드 하나가 이상하면 그것만 버린다. 파일 읽기·JSON 풀기/만들기·곡 내용 해시는 `Isolate.run`(곡 수천 곡이면 몇 MB).
    설정 읽기·폴더 바꾸기·동기화·확인은 한 큐로 차례대로 돈다. 임시 파일 → 이름 바꾸기는 `atomic_file.dart` 한 곳
  - **콘티는 클라우드에 올리기·내려받기**(`ContiCloudRepository`, 자동 동기화 없음): '콘티 불러오기' 창의 콘티 옆 구름 버튼 = 올리기,
    '클라우드에서 내려받기'(또는 동기화 창 '클라우드 콘티') = 목록에서 골라 받기·클라우드에서 지우기. 파일은 '파일로 내보내기'와 같은
    `.wsconti`(이미지까지 base64 로 담김) = `conti_<콘티 uid>.wsconti` + 목록용 정보 `conti_<콘티 uid>.json`(찬양 파일과 같은 폴더, `conti_` 로 가른다)
    (정보를 나중에 쓰므로 목록에 보이면 콘티 파일도 다 쓴 것). `worship_contis.uid`(version 17)가 파일 이름이라 같은 콘티를 다시 올리면
    덮어쓰고, 다시 받으면 그 콘티를 바꾼다(`importContiFile(cloudUid:)` — 정보 파일 uid 로 넣는다). '파일에서 가져오기'는 늘 새 콘티다.
    **`.wsconti` 가져오기는 파일에 담겨 온 이미지만 쓴다** — 담기지 않은 경로(보낸 PC 의 로컬 경로)는 버리고(이미지 자리는 없는 파일
    `.missing` → 유실), `image_source_path` 는 안 받고, 미디어는 유튜브만 받는다. 그대로 두면 이 PC 의 같은 경로에 있는 아무 파일이나
    다시 내보내거나 올릴 때 실려 나간다. 클라우드 일은 키가 없거나 폴더를 못 열면 오류로 막는다.
    다시 받을 때 옛 `imported_contis/<시각>/` 이미지 폴더는 지우지 않는다(다른 콘티가 쓸 수도 있어 — 디스크가 조금씩 는다)
  - `.wsconti` 내보내기·가져오기의 파일 읽기·base64·JSON·이미지 풀기는 `Isolate.run`(PPT 수백 장이면 수백 MB). 가져오기는 다 푼 뒤에
    DB 에 넣고, 도중에 실패하면 푼 폴더를 지운다. **이 PC 가 올린 콘티는 클라우드 창에서 다시 받기 버튼을 숨긴다**(원본보다 못한
    사본으로 바뀌지 않게 — 동영상·음악 경로와 '원본 열어 수정' 연결이 빠진다). 다른 PC 에서 받은 콘티를 다시 받을 때도 그렇다고 묻는다
  - '안 올린 수정' 표시는 '찬양 동기화'를 **누른 순간** 이후에 고친 것이 있으면 남는다(`_localChangeCount`)
    정보 파일 uid 는 32자리 hex 만 받는다(파일 이름으로 쓰므로). 받을 때 곡 항목은 `worship_conti_items.song_uid` 로 그 PC 의 곡에
    다시 잇는다(`.wsconti` 공통 — 예전 콘티는 내보낼 때 지금 곡의 uid·가사로 채운다, `portableItemRow`). 클라우드에서 지워도 이미
    받은 PC 의 콘티는 남는다. 동영상·음악 파일은 안 실린다(`.wsconti` 와 같다)
  - **덮어쓰기 저장**: 작업 콘티는 불러온(저장한) 콘티와 **id 가 아니라 uid 로** 이어진다(클라우드에서 다시 받으면 id 가 바뀐다). `saveConti(overwriteUid:)` 는 한 트랜잭션에서 이름·항목만 바꾸고
    id·uid 는 그대로라 다시 올리면 같은 클라우드 파일이 바뀐다. 그래서 `worship_contis.created_at` 은 **'마지막 저장 시각'**이다(`max(지금, 옛값+1)`, 처음 만든 날은 남지 않는다) — 목록 정렬과
    클라우드 판 비교에 쓴다. 값이 같으면 같은 판, 크고 작음은 시계 차이로 틀릴 수 있다. 이 PC 에 없는 곡의 `song_uid` 는 옛 항목에서 제목으로 되살린다. 올리기는 여전히 손으로 한다.
    올리기 전 확인은 `SyncService.cloudConti(uid)` — 목록과 달리 읽기 실패를 던진다(못 읽은 것을 '없음'으로 보면 다른 PC 판을 묻지 않고 덮어쓴다)
    저장 창은 Enter·주 버튼이 늘 '새 콘티로 저장'이다. 저장본 덮어쓰기는 '덮어쓰기' 버튼 + 확인창을 거칠 때만이다(`SaveContiDialog`).
    이름이 같으면 같은 이름 콘티가 하나 더 생긴다고 안내한다
  - **끊기**: 구글 드라이브 요청은 모두 `abortTrigger` 를 단다(`DriveSyncStore._abortable`). 받는 쪽은 조각 사이 30초가 멎으면,
    요청 하나가 10분(`maxRequest`)을 넘으면 끊는다 — 올리기(PUT)는 본문을 다 보낸 뒤에야 응답이 와서 30초 제한을 못 건다.
    손으로는 '동기화 취소'·콘티 올리기 버튼(올리는 중에 누름)·클라우드 창의 X 가 `SyncService.cancel` → 진행 중 요청을 **모두** 끊는다.
    취소는 다음 작업이 시작될 때(`_prepare`·`_requireStore` 의 `resetCancel`)까지 남아서, 요청 사이(합치기·DB 작업 중)에 눌러도 뒤 요청이 안 나간다.
    끊긴 작업은 `cancelledMessage`('취소했습니다.')로 실패하고 화면은 오류 창을 띄우지 않는다(`isCancelled`)
  - 시계가 크게 틀린 PC 는 "나중에 고친 쪽" 판정이 틀릴 수 있다(OS 자동 시간 맞추기를 켜 두면 된다)
- **찬양 검색도 띄어쓰기를 무시한다** (`searchSongs`): 검색어를 통째로(낱말 AND 아님) 공백·줄바꿈을 빼고 제목·가사의 같은 압축값과 `LIKE … ESCAPE` 로 비교한다.
  REPLACE 사슬·이스케이프는 성경과 같은 `compactSqlOf`·`escapeLike`(`bible_text_search.dart`). 공백만 든 검색어 = 전체 목록
- **성경 본문 검색** (성경 검색 탭의 '장절 | 본문' 토글): 본문 모드는 낱말(공백으로 나눔, AND)이 모두 든 절을 찾는다.
  **띄어쓰기는 무시한다** — 낱말도 본문도 공백을 빼고 `LIKE` 로 비교한다(`'이처럼사랑'` 이 `'이처럼 사랑하사'` 에 걸린다).
  FTS 를 안 쓴 이유: SQLite FTS 토크나이저는 공백으로 낱말을 나눠 `'사랑'` 으로 `'사랑하사'` 를 못 찾는다(한국어 조사·어미).
  공백으로 보는 글자는 `bibleIgnoredSpaces`(공백·탭·줄바꿈·NBSP·전각 공백) 하나 — SQL `REPLACE` 사슬과 강조(`bibleMatchRanges`)가 같이 쓴다.
  결과는 정경 순서로 앞 200절, 전체 수는 같은 쿼리의 `COUNT(*) OVER ()`(한 번 훑기, sqlite3 패키지가 SQLite 3.25+ 를 같이 싣는다).
  3만여 절 리눅스 인메모리 측정: 걸리는 절이 적으면 약 40ms(COUNT 따로 = 두 번 훑기는 약 80~120ms), 모든 절이 걸리는 최악은 약 60~110ms
  (창 함수가 걸린 행을 다 모아서 — LIMIT 로 일찍 멈추는 두 번 쿼리는 약 40ms). 실제 검색은 대부분 앞쪽이라 창 함수를 골랐다. 스키마(색인)는 그대로다.
  본문 검색어는 controller listener 로 받는다 — `onChanged` 는 한글 조합이 끝날 때(글자 그대로) 안 불려서 마지막 글자가 검색되지 않았다.
  절 목록은 ListView 가 아니라 줄을 모두 만든다(`_buildVerseList`, 한 장 최대 176절·결과 200절) — '이 장 보기' 가 감긴 줄 높이를 어림하지 않고 그 절로 정확히 간다.
  **역본을 바꿔도 검색값(책·장·절·본문 검색어·범위 책)은 남기고** 새 역본으로 다시 찾는다(`_selectVersion`, 책은 같은 정경 자리로 옮김 — `_mapBook`). 지우기는 검색 칸 오른쪽 '검색 지우기' 버튼(`_clearSearch`).
  범위 = 전체 / 구약(앞 39권) / 신약(뒤 27권) / 책 하나. 66권이 아닌 역본은 구약·신약 칸을 숨긴다(`mapBookName` 과 같은 순서 가정).
  결과 줄의 '이 장 보기' = 장절 모드로 그 장을 열고 그 절을 골라 둔다. 본문 모드에선 여러 책·장을 같이 고를 수 있어서
  페이지는 (책, 장)마다 따로 만든다(`bibleVersePages`) — 장절 모드는 묶음이 하나라 예전과 같다
- **성경 줄 간격** (기획 `.claude-office/work/20261125-2345-bible-line-spacing/`): `ExportStyle.bibleLineSpacing`(JSON `bible_line_spacing`, 배율 기본 1.0, 0.8~2.0, `fromJson`·`ExportStyleStore` 두 곳) = 리본 성경 탭 '본문' 묶음 '줄 간격 %'.
  성경 본문·보조·추가 줄의 지금 줄 높이(본문 1.25·보조 1.3)에 곱한다. 렌더러 네 곳(미리보기 `SlideTextLayout.bodySpan`·넘침 측정, macOS·Windows 발표 창, PPTX)이 같은 키를 읽고 찬양엔 안 쓴다(찬양은 아래 `song_line_spacing`).
  **줄바꿈은 낱말 단위**: Flutter 는 한글을 음절 사이에서 끊으므로 미리보기는 낱말 안에 word joiner(U+2060, `SlideTextLayout.keepWords`, 한글 음절 사이와 한글↔ASCII 숫자·영문 사이에만(`3천명`·`Jesus께서`) — 영문끼리·이모지·결합 문자·NFD 자모는 건드리지 않는다)를 넣는다 — 성경은 `_splitNum`, 찬양은 `bodySpan`(이중으로 넣지 않는다). 상자보다 긴 낱말만 억지로 끊는다
- **찬양 줄 간격·언어 간격**: 리본 찬양 탭 '줄 간격 %' = `songLineSpacing`(JSON `song_line_spacing`, 성경과 같은 배율 규칙·0.8~2.0), '언어 간격 %' = `songBlockGap`(JSON `song_block_gap`, 원본·보조·추가 보조 블록 사이 틈 = **본문** 글자 크기 × 값, 기본 0.4, 0~2.0). `fromJson`·`ExportStyleStore` 두 곳.
  렌더러 네 곳이 같은 키를 읽는다(미리보기 `SlideTextLayout.songBody`, macOS 는 블록 글자 기준 em 으로 바꿔 넣음, Windows `slide_.blockGap`, PPTX `space_before` — 키가 없으면 틈 없음). 예전엔 미리보기·PPTX 에 틈이 없었다. 성경은 이 두 값을 안 쓴다(틈 0.4 고정). 편집 페이지로 바꾸기(`page_to_free.dart`)엔 안 옮겨진다
- **성경 '역본 나란히' 레이아웃** (기획 `.claude-office/work/20261202-1945-bible-layout/`): `ExportStyle.bibleLayout`(`enum BibleLayout { classic, panel }`, JSON `bible_layout`, 모르는 값 = classic)·`bibleAccentColor`(JSON `bible_accent_color`, 기본 `#D9C27A`) — `fromJson`·`ExportStyleStore` 두 곳. 전역 값이고 classic 은 예전 모양 그대로.
  panel = 왼쪽 위 제목(`bibleDisplayTitle`: `이사야 19장 1~2절`, 시편은 `편`, 한글 없는 책은 `Isaiah 19:1-2`) + 구분선 + 역본마다 이름표(강조색) 블록, 절 번호는 강조색·마침표 없음·내어쓰기, 보조·추가 블록은 본문 색 72% 를 배경에 섞은 색. **소제목(단락 제목)은 없다**(대표 결정 — DB·콘티 저장 형식 그대로).
  PPTX 는 `python_bridge` 가 성경 항목에 `display_title`·`version_label`·`sub_label`·`extra_label` 을 싣고(참조를 `exportPresentation(bibleVersions:)` 로 못 풀면 제목 = 참조, 이름표 없음) `ppt_tool.py` `_add_bible_panel_slide` 가 글 상자·선으로 그린다(자동 축소 없음). 배치 수치는 기획 폴더 `01-디자인.md`.
  '자유 편집 페이지로 바꾸기'도 이 모양을 따른다(`page_to_free.dart` `_panelElements`: 제목·구분선 + 역본마다 이름표 글 상자·테두리 없는 절 표(번호 | 본문), 감긴 줄은 진짜 줄바꿈).
  발표 창은 panel 성경을 투명 `textOnly` PNG 로 구워 그림 페이지로 보낸다(`_presentablePage`, 배경은 네이티브가 깐다). 싱어·휴대폰·OBS 는 글 그대로 받는다.
  제목 크기는 본문(`bibleFontSize`)과 따로 `biblePanelTitleFontSize`(JSON `bible_panel_title_font_size`, 기본 42, 16~120 clamp, `fromJson`·`ExportStyleStore` 두 곳; PPTX 는 키가 없으면 본문 × 1.4). 제목 상자 높이 = max(0.8in, 크기 × 1.25pt)이고 0.8in 를 넘은 만큼 구분선(1.35in)·본문 시작(1.6in)을 내린다(본문 끝 7.1in·자동 축소 없음 그대로).
  제목 색도 따로 `biblePanelTitleTextColor`(JSON `bible_panel_title_text_color`, 기본 null = 본문 색 `bibleTextColor` 을 따름 — null 이면 JSON 에 안 쓴다, `fromJson`·`ExportStyleStore` 두 곳, 화면은 `effectiveBiblePanelTitleColor`; PPTX 도 키가 없으면 본문 색).
  보조·추가 블록 색도 따로 `biblePanelSubTextColor`·`biblePanelExtraTextColor`(JSON `bible_panel_sub_text_color`·`bible_panel_extra_text_color`, 기본 null = 본문 색 72%, null 이면 JSON 에 안 쓴다, 화면은 `effectiveBiblePanelSubColor`·`effectiveBiblePanelExtraColor` → `panelBlocks`). 주 역본 블록은 `bibleTextColor`. 찬양과 같이 쓰는 `englishTextColor`·`extraTextColor` 는 panel 에 안 쓰인다.
  절 사이 틈 = 그 블록 글자 크기 × 0.4(둘째 절부터·번호 있는 줄만, PPTX `spcBef`). 굵기: 제목·본문·절 번호는 보통(w400), 역본 이름표만 굵게(미리보기·발표 w600, PPTX bold).
  리본 성경 탭: '레이아웃' 묶음 = 모양·강조색(panel 일 때만). 제목 크기·색은 따로 칸을 두지 않고 **'제목' 묶음의 크기 칸·색 칸 하나씩**이 panel 이면 `biblePanelTitleFontSize`(16~120)·`effectiveBiblePanelTitleColor`(바꾸면 `biblePanelTitleTextColor`)를, classic 이면 `bibleTitleFontSize`(8~28)·`bibleTitleTextColor` 를 보이고 바꾼다(panel 제목은 표시 스위치와 무관하게 늘 보여 두 칸은 안 잠근다. 한 번 바꾼 panel 제목 색을 '본문 색 따르기'로 되돌리는 칸은 없다). 본문 '색상' 줄의 보조·추가 칸도 같은 방식 — panel 이면 `effectiveBiblePanelSub/ExtraColor` 를 보이고 `biblePanelSub/ExtraTextColor` 를 바꾸며, classic 이면 찬양 공통 `englishTextColor`·`extraTextColor`(칸을 새로 만들지 않는다). panel 에서 '제목' 묶음의 나머지(표시·위치·미세 조정)와 본문 위치·정렬은 흐리게 잠근다(한 번만 흐림, 안내 '역본 나란히에서는 제목 크기·색만 바꿀 수 있습니다.').
- **발표 보기 성경 본문 역본 바꾸기** (기획 `planning/conti-tree-dnd-version/`, A 단계): 현재 슬라이드가 성경 페이지(자동 여백 제외)일 때만 머리줄 '역본 ○○ ▾' 칩이 나온다. 고르면 `_changeBibleVersion` 이 그 항목의 참조 앞 역본·본문을 새 역본 같은 장으로 다시 만들고(`switchBibleVersion`, `bible_text_search.dart` 순수 함수 — 그 역본에 없는 절은 참조에서 빼고 알림, 하나도 없으면 안 바꿈), 보조·추가 칸은 **전역** `bibleSubVersion`/`bibleExtraVersion` 기준으로 다시 읽는다(새 주 역본과 같으면 비고, 되돌리면 다시 찬다). uid·배경·메모·그룹·위치는 그대로, 보던 슬라이드는 슬라이드 키로 다시 찾고 `_sendCurrentSlide` 로 관객 화면에 반영. 66권이 아닌 역본은 메뉴에서 비활성(`_bibleBookCounts`). 손으로 고친 본문은 구별할 수 없어 확인창 대신 스낵바 '되돌리기'·⌘/Ctrl+Z 로 돌린다 — `_moveUndo`/`_undoSeq` 스택을 같이 써서(직전 1회, 그 사이 콘티가 바뀌었으면 되돌리지 않고 알림) 엉뚱한 삭제·옮기기가 먼저 돌아가지 않는다. 항목 스냅샷이 바뀔 뿐이라 저장·`.wsconti`·PPTX 는 그대로. 읽는 사이 항목이 고쳐졌으면 덮지 않는다. `test/bible_version_switch_test.dart`
- **나눠 담은 성경 제목 = 고른 절 전체**: 한 번에 고른 절을 여러 페이지로 나눠 담으면(검색 담기·끌기·음성, `_bibleItemsFor`) 모든 페이지 제목이 `창세기 1:1-10` 처럼 전체를 보인다.
  `BibleStagingItem.verseRange`(`1-10`, 같은 책·장끼리 `bibleVerseRange`, 한 페이지면 '')를 따로 두고 `slideTitle` 이 참조의 절 자리만 바꿔 만든다 — `reference` 는 늘 그 페이지 절이라 역본 바꾸기·콘티 목록은 그대로다.
  발표·미리보기·panel 제목·PPTX·OBS·싱어는 `slideTitle`. DB `worship_conti_items.bible_verse_range`(스키마 20 그대로, `ensureBibleVerseRangeColumn`). 옛 콘티는 예전 제목 그대로. 성경 항목을 고칠 때는 `copyWith` 를 쓴다(범위 유지). `test/bible_verse_range_test.dart`
- **성경 음성 검색** (기획 `planning/bible-voice-search/plan.md`): 발표 보기 툴바의 말하는 사람 아이콘. 켜 두면 계속 듣고
  "다니엘 3장 1절에서 10절"·"시편 107편 5절"·"17절"(앞 책·장 이어 말하기)을 들으면 그 구절 페이지를 **현재 페이지 바로 뒤**에 넣는다
  (붙여 넣기와 같은 `_insertItemsAfterSlide`, 관객 화면은 그대로 — 상태 줄 '바로 띄우기'·'되돌리기'). 발표 보기 탭을 떠나면 끈다.
  페이지를 안 넘기고 또 말하면 지난번 넣은 항목 뒤에 잇는다(`_voiceChain`, 순서가 뒤집히지 않게).
  들은 마디는 `_voiceQueue` 로 하나씩 처리하고 중복 표시는 기다리기 전에 남긴다. 되돌리기는 넣기 직전 상태(`_VoiceUndo`)로
  곡·PPT 나눈 것까지 되돌리되, 그 사이 무엇이든(항목·메모·지운 페이지·배경) 바뀌었으면 넣은 항목만 뺀다.
  되돌린 뒤 관객 화면은 넣기 전 기준 페이지(또는 뒤였으면 빠진 장 수만큼 당긴 자리)로. 띄우기·되돌리기 버튼은 다음에 넣거나 되돌릴 때까지 남는다.
  역본은 켤 때 새번역(없으면 첫 역본), 역본 이름을 말하면 그 뒤로 그 역본.
  **DB 역본 이름이 자모가 풀린 꼴(NFD)인 경우가 있어**(실제 DB 에서 확인) 비교는 `composeHangul` 로 합쳐서 한다. 같은 구절은 10분 안에 다시 넣지 않는다.
  항목은 성경 검색 탭 담기와 같은 `_bibleItemsFor`(보조·추가 역본·페이지당 절 수 `_BibleSearchPanelState._versesPerPage`).
  말 → 구절은 순수 함수 `parseBibleVoice`(`bible_voice_parse.dart`, 정경 66권 순서 번호 → 역본 책 이름, 한글 수사, 책 없이 한글 수사로 시작하는
  말은 글 맨 앞일 때만, `N:N` 은 책이 있을 때만 — '오후 3:30'). macOS 는 1.2초 말이 끊기면 그 마디를 `final` 로 넘기고 새 요청으로 잇는다(50초 상한, 온디바이스가 되면 켠다).
  Windows 는 말풍선(들리는 말 전부)이 중요해서 자유 받아쓰기(`SpeechRecognitionTopicConstraint` Dictation, '온라인 음성 인식' 설정 필요)를 먼저 쓰고, 안 되면 Dart 가 만든 SRGS 문법(`bibleVoiceGrammar`, 앞뒤 GARBAGE)으로 오프라인으로 듣고
  확신도 Medium 미만은 버린다(문법일 때만). 한국어 음성 언어 팩이 필요하다. 켜기·끄기는 한 번에 하나씩(`State::op`), 늦은 켜기는 뒤 요청이 있으면 건너뛴다.
  macOS 는 입력 장치가 바뀌면(`AVAudioEngineConfigurationChange`) 새 장치로 다시 켜고, 없으면(샘플레이트 0) 켜지 않는다 — 그대로 `installTap` 하면 잡을 수 없는 예외로 앱이 죽는다. C++ 은 오류 코드만 보내고 한글 안내는 `SpeechListener._describe`.
  **실제 음성 인식은 사람이 말해 봐야 확인된다**(Windows 는 PR CI 컴파일만)
- **콘티 한번에 넣기** (콘티 순서 머리줄 ⋯ '콘티 관리' 메뉴의 '콘티 글로 한 번에 넣기', `ContiTextImportDialog`): 단톡방에 올리는 콘티 글을 붙여 넣으면 줄마다 곡을 찾아 콘티 끝에 담는다.
  `<…>` 로 시작하는 머리말 줄은 빼고(꺾쇠 뒤에 글이 붙어도), 번호 줄이 있으면 번호 줄 + 번호 없이 `->`·`→` 로 시작하는 이어 부르기 줄만 곡이다.
  번호는 `1.`·`1)` 꼴(뒤에 숫자가 오면 날짜 `11.01` 이라 아님, `:` 는 시각이라 안 받음)이거나 `1 제목` 꼴이 **두 줄 이상**일 때만 — `7 Days` 같은 제목 하나가 번호 모드를 켜지 않게.
  끝의 조(`F`·`Bb`·`F#m`·`F-G`·`(Key Bb)`, 대소문자 가림 — 영어 제목 끝 낱말 보호, 괄호는 짝이 맞을 때만)와 앞의 `->` 는 떼고,
  `(or 다른 곡)` 은 후보로 같이 찾는다. 제목 비교는 한글 자모 합치기(`composeHangul`, NFD 복사 대비) + 소문자 + 글자·숫자만(`normalizeSongTitle`), 괄호 안을 뺀 제목도 본다.
  똑같은 제목이 없을 때만 부분 일치(짧은 쪽 3자 이상, 제목마다 8곡까지).
  **똑같은 제목 곡이 딱 하나일 때만 미리 고른다** — 같은 제목이 여럿이거나 비슷한 제목뿐이면 고를 때까지 '담기'를 막는다(비슷한 제목을 미리 고르면 엉뚱한 곡이 확인 없이 담겼다).
  후보마다 첫 가사·쪽 수·파일 이름을 보이고 마우스를 올리면 가사 앞부분. 없으면 건너뛴다('직접 찾기' = 제목·가사 검색, 입력이 0.2초 멈추면 찾는다).
  정규화한 제목·가사는 `ContiSongMatcher.build`(`Isolate.run`)가 한 번에 만든다(곡 수천 곡이면 화면이 멈췄다).
  담을 때는 `_withSubLyrics` 를 거친다(더블클릭 담기와 같다). 보조 가사를 못 읽은 곡은 원본 가사로 담고 알린다(`app.log` `[conti-text]`)
- **코드 가사** (기획 `planning/chord-lyrics/plan.md`, DB version 20): `praise_songs.chord_lyrics`(ChordPro 인라인 `[G]주 은[D/F#]혜`, NULL = 없음)·`chord_key`·`chord_updated_at`.
  **원본 가사 `lyrics` 가 기준**이고 코드 글은 `stripChords(코드 글) == lyrics` 인 페이지만 보인다(어긋나면 숨김, 자동으로 지우지 않음).
  코드를 DB 에 쓰는 길은 `PraiseRepository.saveChords` 하나 — `toMap` 에 코드 칸이 없어서 가사만 고치는 길이 코드를 덮지 않는다. 코드 시각은 곡 `updated_at` 과 따로다.
  `replaceAllSongs` 는 uid 를 이어 쓰는 곡의 코드를 옮기고, `addNewSongs` 고치기는 `realignChords` 가 확실할 때만 저장한다.
  동기화는 스냅샷 `chords` 구역(`SyncChord`, `_mergeChords`)으로 따로 맞춘다 — 옛 앱은 이 키를 모르고 지나갈 뿐 코드를 못 지운다. 합칠 때 코드를 다시 맞추지 않는다.
  콘티 항목은 `song_chord_lyrics`·`song_chord_key`·`song_transpose`(−11..11, 그 밖은 0)·`song_chord_accidental`('' / '#' / 'b') 스냅샷. 곡을 나누면(`_songWithPages`) 코드가 페이지를 따라간다.
  **관객 화면·PPTX 에는 코드가 없다** — `SlidePageData`·`PythonBridge.exportPayload` 에 코드 칸이 없다(`test/chord_leak_test.dart`)
  - **보이는 곳 = macOS 싱어 창 · 휴대폰 · 발표 보기**(Windows 싱어 창은 2차 — `_nativeSingerChords` 가 macOS 만, 스위치도 숨긴다).
    싱어 JSON `chord_lines`(`[{t: strip 한 줄, c: [[UTF-16 오프셋, 조 바꾼 이름]]}]`)·`key_label`. 렌더러(HTML·Swift)는 이것만 읽고 ChordPro 를 풀지 않는다.
    네이티브 싱어용은 발표 보기 툴바 '싱어 코드'(`PresenterViewState.singerChords`, 실행 동안만)가 켜졌을 때만 싣고, 휴대폰용은 늘 싣고 휴대폰 '코드' 버튼(`localStorage` `singer_chords`)이 정한다.
    줄 자르기 규칙은 세 렌더러 같다(`chordPieces`: 조각 폭 = max(가사, 코드 + 0.4em)). 원본 덩어리(코드 줄 포함) 다음에 보조 덩어리
  - 발표 보기 '코드 보기'(`chordView`): 현재 칸을 `ChordSheetView`(관객용 `SlideRenderView` 와 따로)로, 구석에 관객 화면 작은 그림. 코드 보기 중엔 확대·포인터를 흐리게 하고 포인터를 안 보낸다
  - 조: 콘티 곡 항목 조 칩(`ChordKeyChip`, `G→A`)·`ChordTransposeDialog` → `_setChordTranspose`(콘티 항목만, 라이브러리 곡 그대로, 싱어만 다시 보낸다). 조를 바꿨을 때만 조 배지 `A (원래 G, +2)`(`chordKeyLabelOf`, 중립 회색)
  - 가사 수정 창 코드 모드(`LyricsEditorDialog`): 코드 글 편집(`ChordTextController`)·미리보기 글자 눌러 넣기(`ChordPickDialog`, 다이어토닉·이 곡 코드)·'코드 위 가사' 2쌍 이상 붙여 넣으면 인라인 변환 배너.
    같은 코드 쓰는 페이지: 코드 칸 아래 '같은 가사 N페이지에도 넣기'(후렴 반복), 페이지 메뉴 '이 페이지 코드만 복사'·'코드 붙여 넣기 (가사 그대로)'(고른 행 전부).
    `copyChordsToPage` 가 가사 줄을 순서대로 짝짓고 줄 안은 공백 뺀 몇 번째 글자로 자리를 잡는다(2절처럼 가사가 달라도 같은 음절에). 콘티 한번에 넣기는 조 칸(`contiKeyPlan`)
- **DB 갱신** (`replaceAllSongs`): 전체 삭제 후 재삽입 (증분 갱신 아님)
- **폴더 다시 가져오기** (`addNewSongs`): 같은 제목에 원본 가사까지 같으면 건너뛰고, 원본+보조 가사의 줄 모음
  (순서 무시)이 같으면 나누기 규칙만 바뀐 것으로 보고 **기존 곡을 고친다**(새 곡을 만들지 않는다). 나머지는 새로 넣는다
- **콘티 저장 시 가사 스냅샷**: 곡 id만이 아니라 당시 가사(`song_lyrics`)까지 저장한다.
  나중에 곡을 지우거나 다시 임포트해도 저장한 콘티가 깨지지 않는다
  불러올 때 제목도 저장 당시 제목(`song_title`)을 쓴다 — 동기화로 라이브러리 제목이 바뀌어도 콘티는 안 바뀐다.
  스냅샷이 빈 옛 행은 version 19 에서 그때 곡으로 굳혔다(`freezeContiSongSnapshots`). 가사 스냅샷만 있고 영어 칸이 빈 행은
  영어를 '' 로 둔다(예전 불러오기와 같게 — 지금 영어 가사를 넣으면 옛 원본과 새 보조가 섞인다).
  찬양 동기화는 콘티 행(`worship_conti_items`)을 건드리지 않는다.
  원본(라이브러리) 곡을 고쳐도 작업 콘티는 저절로 안 바뀐다 — 곡 전체를 담은 항목(가사가 고치기 전 원본과 같은 것)이 있으면
  '콘티도 바꿀까요'를 묻고 기본은 그대로 두기다(`_offerStagedSongUpdate`). 바꾸면 보던 페이지는 (항목, 페이지)로 다시 찾는다.
  보조 언어 다시 입히기의 기준 곡은 검색 결과가 아니라 DB 에서 id 로 읽는다(`PraiseRepository.songsByIds`)
- **콘티 그룹** (시작곡·말씀·헌신송 같은 구간 이름): 콘티 항목마다 그룹 이름 하나(`worship_conti_items.item_group`, NULL = 없음).
  스키마 버전은 20 그대로 — 열 때마다 `ensureItemGroupColumn`(`onOpen`, 멱등)이 칸이 없으면 더한다(옛 DB·옛 앱 호환). 작업 콘티는 항목 uid → 이름 맵(`_itemGroups`)을 `_noSpacerUids` 와 같은 자리에서 같이 옮긴다.
  이름 정규화는 `normalizeItemGroup`(data), 그룹 이름 입력창(`showGroupNameDialog`)은 `conti_group_widgets.dart`, 발표 보기 '모든 페이지' 격자의 구간·머리줄 높이 계산은 순수 함수 `slide_group.dart`.
  **격자 머리줄**: 그룹 구간은 늘 있고, 그룹이 끝난 뒤 이어지는 그룹 없는 구간에도 흐린 '그룹 없음' 머리줄이 있다(`sectionHasHeader` — 맨 앞 그룹 없는 구간만 없음. 그룹 하나만 만들면 뒤의 모든 항목이 그 그룹처럼 보이던 문제).
  썸네일 줄에는 그룹이 시작되는 페이지에만 이름 라벨. 붙여 넣기·끌기·음성으로 넣은 항목은 놓은 자리 항목의 그룹에 든다(그룹 마지막 뒤여도 앞 그룹 — 의도). 편집 탭의 빈·편집·동영상 페이지 추가는 앞뒤 항목이 같은 그룹 안일 때만 그 그룹에 든다(`_groupInside` — 안 그러면 그룹 구간이 갈라진다).
  - **폴더 트리 (편집 탭 콘티 목록, 기획 `planning/conti-tree-dnd-version/` C 단계)**: 데이터는 평면 목록 + `_itemGroups` 그대로(DB·`.wsconti`·스키마 20 불변)이고 화면만 트리다.
    불변식 = 한 그룹의 항목은 목록에서 이어진다 — 끌어 넣기·빼기·그룹째 이동은 목록을 실제로 재배치한다. 하위 그룹은 경로 `상위/하위`로 최대 3단(`maxGroupDepth`). 순수 함수는 `domain/conti_tree.dart`
    (`contiRows` 행 계산, `resolveDrop` 놓을 자리, `moveItemTo`·`moveGroupTo`·`groupStepIndex`·`createGroupWith`·`ungroup`·`renameGroup`·`uniqueGroupName`·`validGroupAt`), 목록 위젯은 `conti_tree_widgets.dart`
    (`ContiTreeList` = 스크롤 + 가장자리 자동 스크롤 + 목록 아래 빈 자리 '맨 끝에 놓기', `ContiGroupHeader`, `ContiRowDraggable`, `EdgeAutoScroll`) — `ReorderableListView` 는 걷어 냈다.
    - 끌기: 행 전체(`ContiRowDraggable`, 마우스·펜, 6px 넘게 움직여야 끌기 — 살짝 흔들린 클릭은 고르기). 손잡이 아이콘은 없고, 손가락은 목록 스크롤이라 못 끈다(사용자 결정).
    - 항목별 수정·헌금송·배경·제거는 줄 오른쪽 끝 ⋯ 메뉴 하나(`ContiMenuButton`, 항목은 `_itemMenu`)에 있다. 줄에 버튼을 따로 두지 않는다.
    - 행: 그룹 머리줄(▸/▾·폴더 아이콘·이름·항목 수 배지·⋯ 메뉴) + 소속 항목은 들여쓰고 세로 가이드선. 그룹 밖 항목은 그대로. 번호는 접어도 전체 번호를 유지한다.
    - 그룹 식별 = (이름, 구간 시작 uid)(`groupKey`, `ContiGroupRun.startUid`). 옛 콘티에서 떨어진 같은 이름은 별개 그룹이고 이름 바꾸기·풀기·삭제도 그 구간만 건드린다. 만들기·이름 바꾸기는 이미 있는 이름이면 거절한다.
      뒤에 붙이기(`_appendConti`)는 이미 있는 이름과 겹치는 붙은 그룹에 ' (2)' 를 달아 한 그룹으로 합쳐지지 않게 한다.
    - 놓을 자리: 항목 행 위/아래 절반 = 그 앞/뒤(그 항목의 그룹), 머리줄 위 절반 = 그룹 밖 앞, 머리줄 아래 절반 = 그룹 맨 앞(접힌 그룹은 맨 끝), 그룹 마지막 항목 아래 절반 = 그룹 끝, 목록 아래 빈 자리 = 맨 끝·그룹 밖.
      곡·성경 절 끌기(B 단계 `ContiInsertTarget`)도 같은 규칙(`_dropOnConti(data, ContiSpot)`)이고 그룹은 읽은 뒤에도 그 자리가 그 그룹에 닿아 있을 때만 쓴다(`validGroupAt`). 그룹째 끌 때는 다른 그룹 안 행이면 그 그룹 블록 앞/뒤.
    - '그룹 만들기'(콘티 머리줄 폴더+ 버튼, `_createGroup`): 이름 입력창에 '고른 항목 넣기' 체크(고른 항목이 있을 때, 기본 켬). 끄면 빈 그룹 — **세션 한정**(`_emptyGroups`, 목록 맨 끝에 머리줄만, 저장하면 사라진다고 저장 안내에 적는다)이고 접힘(`_collapsedGroups`)도 세션 한정이다.
      ⋯ 메뉴: 이름 바꾸기 / 위·아래로 이동 / 그룹 풀기(항목 유지) / 그룹과 항목 삭제(확인). 예전 항목별 그룹 칩·번호 범위 지정은 트리가 대체해 없앴다(가운데 항목만 지정하면 그룹이 쪼개졌다).
    - 이동·그룹 연산은 `_trackedEdit` 한 곳을 지난다: 보던 슬라이드를 키로 다시 찾고(발표 중 관객 화면 유지), `_moveUndo`/`_undoSeq` 에 올려 ⌘/Ctrl+Z·스낵바 '되돌리기'가 되돌린다(`_VoiceUndo` 가 `emptyGroups` 도 담는다). 옮기기는 `_mediaGroups` 를 잃지 않고 '여백 없음' 은 예전 순서 바꾸기와 같은 규칙(`moveBlock`).
      발표 중 그룹과 항목을 삭제해 보던 슬라이드가 사라지면 가까운 슬라이드로 간다. `test/conti_tree_test.dart`(순수 함수·불변식 무작위·목록 위젯 제스처), `test/conti_tree_page_test.dart`(실제 페이지)
  **썸네일 클릭 체계**: 원클릭 = 고르기(약 0.3초 뒤 확정 — 더블클릭과 가르려고), 더블클릭 = 고르기 해제 + 그 페이지로 이동, 빈 곳 클릭 = 해제. **우클릭 = 메뉴**(`_showThumbMenu`: 편집 / 이 다음에 붙여 넣기 / 이 다음에 새 페이지 추가… / 삭제 — 고른 페이지와 상관없이 우클릭한 그 페이지에만. hover 수정·삭제 버튼은 실수로 지우는 일이 많아 없앴다). 새 페이지는 툴바와 달리 항목 뒤가 아니라 그 페이지 바로 뒤(`_addPageAfterSlide`, 곡 중간이면 붙여 넣기처럼 나눈다). 선택 체크 배지는 좌상단
  **편집 탭 콘티 목록 다중 선택**: 클릭 = 하나(미리보기), Shift+클릭 = 앵커(마지막으로 클릭한 항목)~클릭 범위, ⌘/Ctrl+클릭 = 하나씩 더하기·빼기(Shift+⌘/Ctrl = 기존에 범위 더하기). 순수 함수 `applyContiSelect`(`conti_tree.dart`). 범위·선택은 **보이는 항목만** — 그룹 머리줄·접힌 그룹 안 항목은 안 들고(접힌 그룹을 가로지르는 범위는 건너뛴다), 앵커가 안 보이면 그 항목 하나. 상태는 `_stagingSelected`+`_stagingAnchor`이고 미리보기 항목이 그 안에 있을 때만 유효하다(다른 경로로 미리보기가 바뀌면 미리보기 하나로 돌아감, `_selectedUids`). 고른 항목은 끌면 한 덩어리로 이동(`ContiRowDrag.uids`·`moveItemsTo`: 목록 순서 유지, 이어진 것끼리는 '여백 없음' 표시까지 한 블록으로, 그룹 안·밖 포함), 편집 탭에서 Delete/Backspace = 확인 후 일괄 삭제(`_handleContiDeleteKey`, 입력칸 포커스면 글자로), '그룹 만들기' = 고른 전부 넣기(`createGroupWithItems`, 가장 앞 항목 자리). 이동·삭제는 `_trackedEdit` 되돌리기. 행 ⋯ 메뉴의 '제거'는 여러 개를 골랐어도 그 줄 하나만(곡 묶음 줄이면 조각 전부) 확인 없이 지우고 되돌리기가 된다. `test/conti_multi_select_test.dart`
- **콘티 목록 미리보기·페이지 줄** (편집 탭): 모든 줄(항목·곡 묶음·조각·페이지)이 `ContiSongLine` 하나다 — 번호(아래 ▸) · 첫 페이지 미리보기(폭 `songThumbWidth`, 좁으면 줄고 236 미만이면 없음) · 글 · ⋯.
  보이는 페이지가 2장 이상이면 ▸ 로 페이지 줄을 펼친다(`_expandedItems`, 실행 동안만, 처음엔 접힘). 나뉜 곡은 묶음을 펼치면 조각의 페이지까지 나오고 쪽 번호는 곡 전체로 센다. `contiRows` 는 페이지를 모르고 화면 줄만 `_contiLines`(`_ContiLine`)가 만든다 — 끌어 놓기의 rowIndex 는 그대로.
  페이지 줄 클릭·Shift·⌘/Ctrl = 페이지 고르기(`_markedPages`, 늘 `_selectedPages` 로 본다). 고른 페이지가 있으면 `_selectedUids` 는 비고 Delete 는 그 페이지만 지운다(`_deleteSelectedPages` → `_deleteSlides`). ←/→ 로 옮기거나 지운 뒤에도 페이지 고르기를 이어 간다 — 안 그러면 다음 Delete 가 곡째 지운다. 페이지 줄은 끌 수 없고, 놓으면 그 항목 뒤다.
  하단 페이지 줄은 그룹 안 그림(PPT) 항목이면 같은 그룹에서 이어진 그림 항목 전부(`_previewUids`), 아니면 그 항목만. 미리보기가 바뀌면 목록이 그 줄로 스크롤한다(`ContiTreeList.revealKey`).
  미리보기 크기는 콘티 목록(폭)·하단 줄(높이) 따로 −/+ 버튼으로 바꾸고(하단은 위 막대 끌기도) `preview_size.json` 에 남는다(`preview_size.dart`). 글 자리 124 는 늘 남겨서 콘티 칸 폭만큼만 커진다.
- **곡 묶음 (나뉜 곡을 한 곡으로 보기)**: 곡 중간을 고치면 콘티 항목은 여전히 조각으로 나뉘지만 `_songParts`(uid → 묶음 번호)로 묶어 목록엔 한 줄로 보인다. 슬라이드·관객 화면·PPTX 는 묶음을 모른다(장 수·여백·순서 그대로).
  묶음 = **이어져 있고 번호와 그룹 경로가 같은 항목 2개 이상**. 번호 맵을 직접 보지 말고 늘 `songRuns`·`songPartBetween`(`conti_tree.dart`)을 거친다 — 하나만 남거나 떨어지면 저절로 평범한 항목이 된다.
  저장 칸 `worship_conti_items.song_part`(스키마 20 그대로, `ensureSongPartColumn`, NULL = 없음). 옛 앱·옛 콘티는 조각으로 보인다.
  - 드는 규칙: 곡 가운데에 들어온 것은 종류·출처와 상관없이 그 곡(다른 묶음이면 흡수), 맨 앞·맨 끝 바깥은 별개. 단 그 곡에서 나온 페이지(옮기기, 일부 복사 = 후렴 반복)는 끝에 놓아도 그 곡이고, 곡 **전체** 복사는 늘 별개다.
    `_rebuildItem`(나누기)·`_insertItemsAfterSlide`(붙여 넣기·옮기기·음성, `_copiedParts`)·`_insertNewItem`(새 페이지·PDF)·`_insertItemsAt`(끌어 넣기)이 번호를 단다. 묶음 밖 PPT 는 나뉘어도 안 묶는다.
  - 번호·'N개'·그룹 배지·`n/m` 은 묶음을 1로 센다(`contiNumbers`·`_unitCount`). 줄을 펼치면(`_expandedSongs`, 실행 동안만) 조각마다 `1~2쪽` 줄이 나온다.
  - 곡 줄의 고르기·끌기·제거·그룹은 조각 전부, 조·표시 제목·원래 조는 같은 곡 조각 전부(`_updateSameSong`), 배경·헌금송은 `songBackgroundUids`·`songOfferingUids`. 값이 섞여 있으면 바꾸기 전에 묻는다. 가사·서식·메모는 조각별.
  - '한 곡으로 묶기'(머리줄 고리 버튼, 이어진 줄 2개 이상·같은 그룹·곡 1개 이상)·'묶음 풀기'(곡 줄 ⋯)는 번호만 바꾸고 ⌘/Ctrl+Z 로 되돌아간다.
- **그룹 배경·배경 음악** (기획 `.claude-office/work/20261206-1200-group-background-music/`): 그룹 경로 → `GroupStyle`(`domain/group_style.dart`, 배경 = 색·이미지·영상·어둡기만, 음악 = 로컬 파일 하나 + 볼륨 0~1)을
  콘티 행 한 칸 `worship_contis.group_styles`(JSON `{경로: GroupStyle}`, NULL = 없음, 스키마 20 유지 — `ensureGroupStylesColumn` 이 `onOpen` 에서 멱등 추가)에 둔다. 항목에 써 넣지 않으므로 끌어 넣기·빼기·옮기기는 저절로 따라가고,
  경로가 바뀌는 이름 바꾸기·옮기기(`renameStylePaths(from, to)`)·풀기(`to` = null, 하위 키 한 단 올림)·삭제(`removeStylePaths`)·뒤에 붙이기 ' (2)' 만 키를 고친다. `saveConti`·`loadConti` 는 키를 `normalizeItemGroup` 으로 정리하고 쓰이지 않는 경로를 버린다(`pruneStyles`) — 빈 그룹(세션 한정) 스타일은 저장하면 사라진다.
  - 우선순위: 항목 배경 > 하위 그룹 > 상위 그룹 > 전역(`effectiveBackground`), 배경·음악은 따로 물려받는다(`styleFor`). 자동 여백은 앞 항목 uid 로 본다. 영상 이어 틀기는 `SlideBackdrop` key(경로·어둡기)가 원래 항목을 안 따져서 네이티브 수정 없이 된다
  - `.wsconti`·클라우드: 머리값 `group_styles` 에 배경 이미지만 싣는다(`mapBackgroundPaths` 로 pack/unpack, 배경 영상·음악은 보낼 때·받을 때 둘 다 뺀다). 옛 앱은 이 칸을 모른다 — 옛 앱에서 새로 저장하면 그룹 스타일이 사라진다
  - **배경 음악 레이어**: 슬라이드 JSON `bgm` = `{key: 'bgm|경로|볼륨', kind: 'audio', source, fade_out: 2, hold, html}`(`SlidePageData.bgmJson`, 값은 `groupMusicFor(그룹, styles, leadingBlank:)` — 맨 앞 빈 페이지는 없음). html 은 `mediaPlayerHtml(loop: true, volume:)`(늘 반복, 끝나기 전 페이드 없음, 볼륨은 페이드 값에 곱한 뒤 제곱).
    발표 창은 미디어 레이어와 **따로** 소리 전용 레이어를 하나 더 둔다(macOS `bgmView` 1×1 WKWebView, Windows `bgm_` = 두 번째 `MediaLayer`, 타이머 id 는 생성자 인자 — `kMediaTimer`·`kBgmTimer`). key 가 같으면 그대로(그룹 안 넘기기·이름 다른 이웃 그룹이어도 같은 음악·볼륨이면 이어짐), 다르면 옛 것을 2초 페이드 아웃하고 새로 처음부터.
    `hold` = 이 페이지에 자체 미디어(`media`, 배경 영상 빼고)가 있음 → `setBlack(true)` 로 잠시 멈췄다가 다음 페이지에서 이어 간다. 처음부터 hold 면 띄우지 않고 기다린다. **블랙아웃과 무관**(꺼진 동안에도 계속, 꺼진 사이 넘겨도 따라간다 — 그래서 `updatePage` 의 블랙아웃 조기 반환보다 앞에서 맞춘다). 발표를 끝내면(창 닫기) 바로 끊는다.
  - 화면: 편집 탭 그룹 머리줄 ⋯ '배경·음악 설정…'(`_editGroupStyle`, 빈 그룹이면 비활성)에서 배경·음악을 정하고, 정한 그룹은 머리줄에 표시(툴팁). 발표 중 지금 페이지에 그룹 음악이 있으면
    발표 보기에 '배경 음악' 칩(`_toggleBgm`, 포커스 안 받음). 멈춤 상태는 `_bgmPaused` — 보낸 음악 key 가 바뀌거나 발표를 끝내면 풀린다.
    발표 보기 '배경 음악 멈춤/재생' = 메서드 `bgmToggle`(인자 없음, `toggle()` — hold 중이면 무시, 손으로 멈춘 채면 hold 가 풀려도 멈춘 그대로). 옛 네이티브는 `bgm` 칸을 무시한다. macOS WKWebView 에서 반복·hold·페이드 재생 확인(wav·m4a·mp3 — WAV 는 `el.loop` 로는 한 바퀴 뒤 멈춰서 `onended` 로 다시 튼다), **Windows 는 미확인**
- **끌어 놓아 콘티 원하는 자리에 담기** (기획 `planning/conti-tree-dnd-version/` B 단계): 찬양 검색 결과(`Draggable<PraiseSong>`)와 성경 검색 절 앞의 끌기 손잡이(`BibleVerseDrag` — 체크 토글과 안 겹치게 별도 손잡이, 고른 절 중 하나를 끌면 고른 전부)를 콘티 행(`ContiInsertTarget`, 행 위 절반 = 앞·아래 절반 = 뒤, 선 표시)에 놓으면 `_dropOnConti` → `_insertItemsAt` 이 그 자리에 넣는다.
  행 위 DragTarget 오버레이이고 가장 안쪽 DragTarget 이 이겨서 패널 전체 '맨 끝에 놓기'·더블클릭·담기 버튼(맨 끝)은 행 밖·기존 길에서만 일한다(`test/conti_insert_target_test.dart`). 콘티 항목 순서 바꾸기·그룹 이동은 위 폴더 트리가 같은 `ContiInsertTarget` 으로 받는다.
  성경은 놓은 뒤 DB 를 읽는 동안 콘티가 바뀔 수 있어 **자리를 읽은 뒤 기준 uid 로 다시 찾고** 없으면 맨 끝. 그룹은 기준 항목의 것을 이어받고, 여백은 예전 순서 바꾸기처럼 앞 항목의 '여백 없음' 표시만 풀어 사이에 둔다(끝에 넣을 땐 안 건드림).
  발표 중이면 보던 슬라이드를 `_slideInfoKey` 로 다시 찾아 관객 화면은 그대로이고 싱어 '다음'만 갱신한다. 놓은 항목은 2초 강조(`_contiFlashUids`, 발표 보기용 `_flashInserted` 와 별개). 되돌리기는 없다.
- **작업 콘티 자동 저장** (`saveAutosave`·`loadAutosave`·`clearAutosave`): 작업 콘티를 DB 의 숨은 콘티 하나(uid `autosave`)에 늘 덮어쓴다 — 저장 형식은 `saveConti` 그대로.
  uid 가 32자리 hex 가 아니라 클라우드·`.wsconti` 로 못 나가고 `listContis`(불러오기 목록·`contisByUid`)에서 뺀다. 이어진 저장본 uid 는 이름 칸(`자동 저장본:<uid>`)에 싣는다.
  메인 화면 `setState` 를 덮어 첫 변경 3초 뒤 쓰고(다시 잡지 않음), 원래 상태(항목 목록·지운 표시·메모·배경·여백·그룹·서식·연결)가 지난번과 같으면 안 쓴다. 앱 종료 요청 때 남은 것을 쓴다.
  켤 때 자동 저장본이 있으면 **정상 종료여도 늘** '되살리기 / 버리기'를 묻고(사용자 결정), 묻기 전엔 쓰지 않는다(빈 작업 콘티가 지우지 않게). 버리면 지운다.
  가사 수정 창 안에서 '저장' 전에 입력 중이던 글은 안 살아난다(사용자가 필요 없다고 함). `flutter test`(`FLUTTER_TEST`)에선 끈다 — 위젯 테스트가 실행 파일 옆 DB 하나를 같이 쓴다
- **새 콘티** (콘티 순서 머리줄 ⋯ '콘티 관리' 메뉴 — 저장·불러오기도 거기, `_newConti`): 확인 후 담긴 항목만 비운다(`_replaceConti`, 불러오기와 같은 초기화). 저장한 콘티는 그대로고 발표 중에는 막는다
- **콘티 불러오기 뒤에 붙이기** (`_appendConti`): 항목이 있으면 취소·뒤에 붙이기·교체를 묻는다. 붙이기는 불러온 항목·메모·배경·여백 없음을 맨 끝에 더할 뿐이라 기존 항목 표시·원본 감시·보던 페이지·저장본 연결(`_linkedConti`)이 그대로고, 빠진 항목 수는 `_linkedMissing` 에 더한다. 발표 중에도 된다(관객 화면은 그대로, 싱어 '다음'만 갱신)
- **OBS 자막** (기획 `planning/obs-overlay/`, 1단계): 방송 PC 의 OBS '브라우저' 소스에 `http://<IP>:8766/obs?k=<키>` 를 넣으면
  관객 화면과 같은 순간에 찬양 가사·성경 본문이 **투명 바탕** 자막으로 넘어간다(크로마키·OBS 쪽 재작업 없이). 위치·크기는 OBS 에서 조절한다.
  - 서버 `ObsOverlayServer` 는 싱어 서버와 **따로**다 — 포트(기본 8766)·키(16자, 처음 한 번 만들어 `obs_overlay.json` 에)가 **고정**이고 설정에서 켜 두면 앱이 켜져 있는 동안 상시.
    포트를 다른 프로그램이 쓰면 다른 포트로 옮기지 않고 `portInUse` 로 알린다(주소가 바뀌면 OBS 소스가 조용히 깨진다). '다른 PC 의 OBS 에서 받기'(`allow_lan`, 기본 켬) = 0.0.0.0, 끄면 127.0.0.1.
    읽기 전용(GET 만, POST 403). `/obs`·`/obs/events`(SSE)·`/obs/state`·`/obs/font/<n>`(지금 디자인 글꼴 — 내장 3종은 에셋, 무료 글꼴은 파일, 이 PC 글꼴은 이름만)
  - 무엇을 보낼지는 순수 함수 `obsCaptionFor`(`domain/obs_caption.dart`): **관객 화면 따라가기** — 발표 전·블랙아웃·'잠시 숨기기'(실행 동안만)·그림(PPT·편집 페이지)·미디어·빈 페이지·자동 여백은 투명.
    보조·추가 보조·성경 참조·곡 제목·설교 제목 페이지는 **OBS 설정의 스위치**(관객 디자인과 무관). 설교 부제는 보조 스위치와 상관없이 싣는다. 코드·메모·송폼·로컬 경로는 처음부터 `ObsSlide` 에 안 들어온다
  - 보내는 자리: `_sendCurrentSlide` **맨 앞**(관객 창 응답·가사 PNG 굽기를 기다리지 않음) + 메인 `build` 뒤 프레임 콜백(`_scheduleObsSync`) — 삭제·콘티 불러오기·블랙아웃·발표 시작/종료처럼
    `_sendCurrentSlide` 를 안 지나는 길도 화면은 다시 그리므로 여기서 잡힌다. 같은 JSON 이면 서버가 다시 안 보낸다. 앱 종료·서버 끄기 전에 '투명'을 한 번 보낸다
  - 페이지(`obsOverlayHtml`)는 1080 높이 기준 px 를 창 높이 비율로 그리고, 외곽선(16방향 text-shadow)·그림자·띠(없음/글 폭/화면 폭)·아래/위 기준선에서 자라기·최대 높이를 넘으면 글자 축소(이분 탐색)·두 층 크로스페이드.
    SSE 가 끊기면 1초 안에 감춘다(앱이 꺼져도 마지막 가사가 방송에 남지 않게), EventSource 가 다시 붙으면 지금 자막을 받는다. `&preview=1` = 바둑판 + 상태 글
  - UI: 모니터 메뉴 'OBS 자막 (방송 브라우저 소스)…' → `ObsOverlayDialog`(연결·디자인 탭, 값을 바꾸면 바로 저장·반영, 미리보기는 Flutter 근사). 켜 두면 앱 바에 상태 점 버튼(회색 연결 없음·초록 연결됨·빨강 오류·주황 숨김)
  - **미확인(실제 OBS)**: OBS 브라우저 소스의 투명 합성·SSE 유지·`FontFace`, 앱보다 OBS 를 먼저 켰을 때(소스 '새로 고침' 필요할 수 있음), 방화벽 허용 창. 1단계는 그림 페이지 글자를 못 보낸다(PPT 글 뽑기는 이후 단계)
- **콘티 파일 내보내기/가져오기** (`.wsconti`, 다른 PC 로 옮기기): 불러오기 다이얼로그의 항목별 내보내기 버튼 /
  "파일에서 가져오기". `exportContiFile` 이 DB 행을 그대로 JSON 에 담고, 행이 가리키는 이미지(PPT 페이지·항목 배경·
  헌금송 PNG 와 그 원본)는 base64 로 같이 넣어 경로 자리를 키로 바꾼다. `importContiFile` 은
  `Application Support/imported_contis/<시각>/` 에 풀고 경로를 되돌려 **로컬 콘티 목록에 새 콘티로 넣는다**.
  `song_id` 는 받는 쪽 DB 와 안 맞으므로 빼고, 곡 제목은 `worship_conti_items.song_title`(DB version 13) 스냅샷으로 간다
- **다국어 (보조 언어)**: 렌더러 네 곳(미리보기·macOS·Windows·PPTX)은 원래부터 본문 아래
  `english_text` 한 줄을 그린다. 그래서 다국어는 **그 칸에 무엇을 넣을지**만 정하는 기능이고
  렌더링 코드는 하나도 안 건드렸다.
  - **찬양**: `praise_songs.english_lyrics` 가 기본 언어('영어')를 그대로 맡고, 그 밖의 언어만
    `song_translations(song_title, language, lyrics)` 에 둔다. 키가 곡 id 가 아니라 **제목**인
    이유 — `replaceAllSongs` 가 전체 삭제 후 재삽입이라 id 가 임포트마다 바뀐다
  - **곡을 콘티에 담는 순간** 선택 언어 가사를 `englishLyrics` 슬롯에 확정해 넣는다
    (`_withSubLyrics`). 가사 스냅샷과 같은 방식이라 슬라이드·미리보기·내보내기·발표·콘티 저장은
    다국어를 전혀 모른다. 언어를 바꾸면 `_reapplySubLanguage` 가 담긴 곡들만 다시 입힌다
  - **폴더 임포트 때 언어를 묻는다.** '영어'가 아니면 곡을 새로 만들지 않고 **제목 기준으로
    가사만** 붙인다 — 같은 곡의 한글 가사가 파일마다 미묘하게 달라 중복 곡이 생기는 걸 막는다
  - **성경**: `ExportStyle.bibleSubVersion` 에 역본 하나를 전역으로 고르면 절을 콘티에 담을 때
    그 역본 본문을 `BibleStagingItem.subText` 에 함께 담는다 (DB `worship_conti_items.bible_sub_text`).
    역본마다 책 이름이 다르므로(창세기/Genesis) `mapBookName` 이 이름 → 정경 순서 index 순으로
    짝을 찾는다. 권 수가 다르면 포기하고 보조 본문 없이 담는다.
    역본을 나중에 바꿔도 **이미 담은 성경 항목에 다시 입힌다**(`_reapplyBibleVersions`, 찬양의 `_reapplySubLanguage` 와 같은 일, 바뀐 칸만).
    역본·책·장·절은 항목 참조(`역본 책 장:절`, `_buildReference`)를 `parseBibleReference` 로 다시 풀어 얻는다 — 참조 모양을 바꾸면 둘 다 고친다
  - `subLanguage`·`bibleSubVersion` 은 `ExportStyle` 에 얹혀 `export_style.json` 에 저장된다.
    렌더러는 둘 다 읽지 않는다 (담을 때 이미 결정되어 있다). `ExportStyleStore.load` 가 예전엔 이 두 키를
    안 읽어서 다시 켜면 '영어'·'없음'으로 돌아갔다 — 새 키를 더하면 `ExportStyle.fromJson` 과 스토어 **두 곳**에 다 넣는다
  - **추가 보조 언어 (관객 화면 세 번째 줄, 기획 `planning/trilingual-display/plan.md`)**: 보조 칸 옆에
    고정 칸 하나를 더 둔다(`List` 로 일반화하지 않음). 곡 `PraiseSong.extraLyrics`(DB `praise_songs` 엔 없음, 콘티 스냅샷 전용),
    성경·빈 페이지 `extraText`, 슬라이드 `SlidePageData.extraText`(JSON `extra_text`). 콘티 저장은
    `worship_conti_items.song_extra_lyrics`·`bible_extra_text`·`blank_extra_text`(DB version 18).
    `pairedPages` 는 `LyricsPage`(korean·english·extra) — 곡을 고치거나 나눌 때는 `copyWith`·`_songWithPages` 로 만들어
    추가 칸을 빠뜨리지 않는다. 언어는 `ExportStyle.extraLanguage`·`bibleExtraVersion`(기본 '' = 없음)을 담을 때 입힌다
    (`_withSubLyrics`·`_reapplySubLanguage`, 성경은 `_loadOtherVersionVerses` + `versesText`). 보조와 같은 언어는 담지 않는다.
    글자 크기는 본문 × 비율(`sub/extra_font_ratio`, 성경은 `bible_*`) — `subFontSizeFor`·`extraFontSizeFor`, 설교 부제
    `englishFontSize` 가 이긴다. 싱어 화면에는 보내지 않는다.
    렌더러 네 곳 모두 보조 다음에 같은 방식으로 셋째 블록을 그린다(Dart `SlideTextLayout.bodySpan`, macOS `.extra-text`,
    Windows `slide_.extra`, PPTX `extra_lyrics` 문단). 발표 창은 비율을 모른다 — `SlidePageData.toJson` 이 그 페이지의
    `english_font_size`·`extra_font_size`(pt)를 계산해 싣는다. 그래서 성경 보조 크기도 이제 성경 본문 기준이다(예전엔 찬양 본문 × 0.8)
  - **휴대폰 화면(싱어·발표자 리모컨)은 원본만** (`_buildSingerViewData(slides, true)` → `_singerWeb.update`): 보조 가사를 뺀다.
    설교 페이지 부제는 내용이라 그대로 보인다. 앱의 발표 보기·네이티브 싱어 창은 예전처럼 다 보인다
    (`SlidePageData.originalOnly` 는 남아 있지만 지금은 아무도 켜지 않는다)
  - **넘침 경고(자동 축소 안 함)**: `SlideTextLayout.overflowRatio` 가 미리보기와 같은 글자 배치로 높이를 재서 5.4인치 상자를 넘으면
    발표 보기 썸네일 빨간 테두리·'넘침' 배지, 콘티 목록 '넘침 N', 가사 수정 창 행 경고·미리보기 점선. 미리보기·macOS 는 넘치면
    글자만 줄여 상자 폭으로 다시 감고(`SlideTextLayout.fitScale`·macOS 글자 크기 루프 — 상자째 scale 하면 폭까지 줄어 성경 두 역본이 폭 60% 만 썼다)
    Windows·PPTX 는 안 줄이므로. 성경 본문 상자는 폭 96%(찬양 90%, 렌더러 네 곳 같은 값) 화면마다 다르게 깨진다 — 그래서 경고로 알린다. 값은 "약 N%"(발표 창 줄바꿈과 조금 다를 수 있다).
    발표 창은 보조 블록마다 앞에 틈(Windows 본문 × 0.4, macOS 0.4em)을 두므로 측정도 블록마다 본문 × 0.4 를 더한다. 캐시 키는 해시(`Object.hashAll`)
  - 언어를 바꾸면(`_reapplySubLanguage(subChanged:, extraChanged:)`) **바뀐 칸만** 다시 입힌다. 나눈·고친 곡에서 원본 페이지를 못 찾은
    페이지는 그 칸을 비운다(옛 언어 글이 남지 않게). 바뀜 여부는 '실제로 쓰이는 추가 보조'(보조와 같으면 없음)로 따진다.
    번역이 원본보다 길어 장 수가 바뀌면 `remapTrailingPages` 가 자동 여백 표시·메모만 새 끝으로 옮기고(앞 페이지 번호는 그대로라
    지운 표시를 풀지 않는다), 보던 슬라이드는 (항목, 페이지)로 다시 찾는다
  - **가사 수정 창** (`LyricsEditorDialog`): 한 행 = 관객 화면 한 장. 칸에 빈 줄이 든 글을 넣으면(붙여 넣기·엔터 두 번)
    빈 줄마다 아래 행으로 나누고 그 열의 아래 칸은 밀어 내린다(덮어쓰지 않음, 3조각 이상이면 되돌리기 배너). 칸 도구 '위로 당기기'(위 칸에 잇는다)·
    '아래로 밀기'는 그 언어 열만 옮긴다. 페이지 번호를 눌러 행을 고르고(Shift 범위·⌘/Ctrl 하나씩) 행 메뉴 '복사'·'위/아래에 붙여 넣기' 또는 ⌘/Ctrl+C·V(입력칸 밖 = 표 포커스 `_tableFocus`, 붙여 넣기는 고른 행 아래)로
    세 언어째 옮긴다(`insertRows`, 복사본은 static 이라 창을 닫아도 다른 곡에 붙여 넣을 수 있다, 되돌리기 배너). 저장 형식은 그대로(빈 줄 = 페이지)라 '통째로' 보기와 오가도 잃지 않는다
  - **켜기/끄기**는 리본 찬양 탭 '보조 언어'·성경 탭 '보조 역본' 줄의 스위치 = `includeEnglishLyrics`
    (`include_english_lyrics`). 렌더러 네 곳이 원래부터 읽는 값이라 담긴 보조 가사는 그대로 두고 표시만 끈다.
    값이 하나라 두 탭 스위치가 같이 움직인다
- **항목별 배경 오버라이드**: "헌금송만 다른 배경"처럼 콘티 일부만 배경을 다르게 하는 기능.
  전역 `ExportStyle` 은 그대로 두고, 항목 uid → `SlideBackground`(색 + 이미지 경로) 맵
  (`_itemBackgrounds`)을 따로 들고 다닌다. 메모(`_slideNotes`)와 같은 방식이라 `StagingItem`
  4형제를 건드리지 않는다.
  - 적용은 `ExportStyle.withBackground()` 한 곳. 오버라이드가 있으면 배경 **색과 이미지를
    통째로** 대체하므로, 색만 담긴 오버라이드는 "전역 배경 이미지 위가 아니라 단색"이 된다
  - 발표 창(네이티브)은 페이지마다 style JSON을 통째로 받으므로 자동으로 따라온다.
    macOS 는 WKWebView CSS(`background-size:cover`), Windows 는 GDI+ 로 같은 cover 규칙을
    직접 그린다(`PaintBackgroundImage`). 확대(zoom)도 양쪽 다 배경까지 같이 따라간다
  - **배경 이미지는 PNG/JPG 만** 고르게 막아 뒀다. 미리보기(Flutter)·Windows 발표 창(GDI+)·
    PPTX 세 군데가 모두 확실히 읽는 형식이 이 둘이다 (GDI+ 는 WebP·HEIC 를 못 읽는다)
  - 항목이 만드는 모든 페이지 + 뒤에 자동으로 붙는 여백까지 같은 배경을 쓴다
    (Dart `_allSlides` 는 앞 항목의 uid 를, Python `export_presentation` 은 앞 항목의
    background 를 그대로 빌려 쓴다)
  - 저장은 `worship_conti_items.background` 한 칸(JSON, DB version 11)
- **배경 영상** (가사 뒤 반복 재생, '항목 배경' 다이얼로그의 '배경 영상'): `SlideBackground.videoPath`·`videoDim`
  (JSON `video_path`·`video_dim`, 마이그레이션 없음). 영상은 `BackgroundImageLibrary.videos()`(`Application Support/background_videos/`,
  mp4·m4v·mov) 에서 고른다. **발표 창에서만** 튼다 — 미리보기는 영상 썸네일(`BackgroundImageLibrary.thumbnail`, 없으면 만든다)에 어둡기·가사를 얹고 영상 파일이 없으면 평소 슬라이드, PPTX 는 배경 이미지(없으면 색)를 쓰고, `.wsconti`·클라우드 콘티는
  `mapBackgroundPaths` 가 영상 칸을 지운다(보낼 때·받을 때 둘 다). PPT 이미지 페이지·자체 미디어가 있는 페이지에는 안 깐다(`_backdropFor`).
  - Windows 슬라이드는 부모 창 GDI, 미디어 레이어는 그 위 WebView2 자식 창이라 GDI 글자를 영상 위에 못 그린다. 그래서 **가사만
    투명 PNG 로 구워**(`LyricsOverlayRenderer`, 미리보기와 같은 `SlideRenderView(textOnly: true)` 를 화면 밖에서 1920x1080 으로)
    레이어 페이지가 `배경 색 → 영상(cover) → 어둡게 → 가사 PNG(contain)` 를 겹쳐 그린다. 두 플랫폼이 같은 방식이다
  - 발표 창엔 평소 미디어와 같은 `media` 칸으로 간다(`SlideBackdrop.toPageJson`, `backdrop: true`). **key 는 영상 경로·어둡기뿐**이라
    페이지를 넘기거나 지워도, 붙여 넣기로 곡이 둘로 나뉘어도, 같은 영상 곡이 이어져도 끊지 않는다. key 가 같으면 네이티브는
    `overlay_js`(`setOverlay(url)`)가 바뀌었을 때만 실행한다. 레이어는 다 읽은 PNG 로만 바꾼다(깜빡임 없음)
  - **슬라이드 편집 페이지(생일자·광고·틀로 넣은 페이지)에도 깐다**: 항목 배경에 영상이 있으면 `_composeFreeStep` 이 요소만 **투명 바탕**으로 굽는다(`PageComposer.compose(transparent:)`, 캐시 키에 `transparent` — 불투명 페이지 키는 그대로).
    그래서 그림 페이지처럼 항목 배경 색·그림 위에 얹혀 미리보기·PPTX·영상 없을 때(`.wsconti` 로 영상이 빠져도)는 평소와 같고, 발표 창은 그 PNG 를 `LyricsOverlayRenderer.adopt` 로 가사 PNG 폴더에 복사해 레이어에 얹는다(Windows 레이어는 처음 연결한 폴더 하나만 읽는다).
    고르는 곳 = '항목 배경' 다이얼로그(편집 페이지면 영상 칸이 보인다)·편집 창 '페이지 배경'(틀 편집 제외 — 틀은 영상을 저장하지 않는다). 휴대폰·싱어 썸네일은 투명 PNG 라 배경 없이 보인다
  - PNG 이름 = 페이지 글자·스타일의 FNV 해시(`lyrics_overlays/ov_<해시>.png`), 하루 지난 것은 처음 쓸 때 지운다. 보낼 때 굽고 다음 페이지는
    미리 굽는다(`_presentablePage`). 굽는 사이 다음 페이지로 넘어갔으면 옛 페이지는 보내지 않는다(`_pageSendSeq`). 못 구우면 평소 슬라이드
  - Windows 는 PNG 폴더를 `https://overlay.worship/` 로 매핑한다(`overlay_dir`). macOS 는 file://. 레이어가 아직 읽히는 중이면
    `overlay_js` 가 false 를 돌려주고 macOS 는 0.2초 뒤 다시 부른다(`applyOverlay`, Windows 는 `Run` 이 미뤄 둔다)
  - 슬라이더를 끄는 동안처럼 요청이 몰리면 아직 안 구운 페이지는 60ms 기다렸다가 더 새 요청이 왔으면 굽지 않는다(`isStale`)
  - 가사가 레이어 안에 있으므로 **영역 확대·포인터도 레이어가 그린다**(`setZoom`·`setPtr`, 슬라이드와 같은 계산).
    네이티브는 확대·포인터가 바뀔 때·새 레이어를 띄울 때 레이어에도 넘긴다(macOS `WKUserScript`·Windows `ZoomPointerJs`)
  - 화면 비율이 16:9 가 아니면 가사 PNG 가 contain 으로 들어가 평소 슬라이드(가로로 늘어남)와 위치가 조금 다르다. 소리는 늘 끈다.
    재생바는 안 뜬다. 블랙아웃은 레이어 전체를 0.4초에 걸쳐 감춘다
- **헌금송**: 찬양을 "배경 이미지 + 노란 '헌금' · '은행 계좌' 두 줄 + 위아래 라인" 위에 띄우는 기능.
  **항목별 배경 오버라이드 위에 얹었다** — 띠까지 그린 그림을 1920x1080 PNG 한 장으로 구워
  (`OfferingBackgroundComposer`) 그 항목의 `SlideBackground.imagePath` 로 건다. 그래서 렌더러 네 곳은
  헌금송을 전혀 모르고, 가사는 평소처럼 그 위에 그려진다.
  - 기본 디자인(배경·은행·계좌·색·크기)은 `OfferingDesign` → `offering_design.json`.
    디자인 리본 '공통' 탭의 헌금송 묶음("헌금송 디자인 등록")에서 고친다
  - 콘티 항목(찬양·빈 페이지) ⋯ 메뉴의 '헌금송으로 표시' → `OfferingDialog`. **띠 높낮이(`bandCenterY`, 인치)는
    곡마다 다르다** — 가사가 긴 곡은 띠를 위/아래로 비킨다. 항목 다이얼로그에는 높낮이·가사 위치만
    있고 배경·계좌·글자·라인은 리본 '공통' 탭에서만 고친다(공통 설정). 아직 등록 전이면 항목 메뉴가
    등록 다이얼로그부터 연다
  - 미리보기와 PNG 굽기가 같은 `OfferingOverlayPainter` 를 쓴다. 미리보기에서 맞춘 위치가 곧 실제 위치
  - `SlideBackground.offering` 에 구운 디자인(높낮이 포함)을 함께 저장한다(DB `background` JSON 한 칸,
    마이그레이션 없음). 다시 열어 높낮이만 고치거나, 콘티를 불러왔는데 PNG 가 없으면 다시 굽는 데 쓴다
  - PNG 는 `Application Support/offering_backgrounds/offering_<해시>.png`. 키 = 디자인 JSON + 배경
    원본의 수정 시각·크기. 그리는 방식이 바뀌면 `_renderVersion` 을 올린다. 예전 파일은 지우지 않는다
  - **가사는 띠 위쪽** (`OfferingDesign.lyricsAboveBand`, 기본 **끔** — 켜 두면 찬양 디자인에서 맞춘 가사 위치가 헌금송에서만 확 바뀌어서 껐다. JSON 키 `lyrics_above_band_v2`): 그 항목만 가사를 하단 기준 +
    "상자 아래쪽이 띠 윗선 `lyricsGap`(기본 0.4인치, 다이얼로그에서 0~1.5 조절) 위"가 되는 미세 조정으로 낸다(`OfferingOverlayPainter.lyricsPlacement`).
    가사가 길면 위로 자란다. 값은 `SlideBackground.lyricsPosition`/`lyricsOffsetY`(JSON `text_position`/
    `text_offset_y`)에 실리고 `withBackground()` 가 찬양 가사 키만 덮어쓴다(성경 키는 그대로).
    발표 창은 페이지마다 style 을 받으니 자동, PPTX 는 `ppt_tool.py` `_style_for_item` 이 같은 키를 덮어쓴다.
    미세 조정 범위(±2.0)를 넘는 높이면 잘리므로 다이얼로그가 "띠를 내려 달라"고 알린다.
    그래서 기본 높낮이는 가운데가 아니라 아래쪽(5.9인치)이다
  - **배경 이미지는 공통 모음에서 고른다** (`BackgroundImageLibrary`, 격자 UI `BackgroundImageGallery`):
    여러 장 등록해 두고 리본 '공통' 탭의 전체 배경·헌금송 디자인 등록·"항목 배경" 다이얼로그 세 곳에서 한 장씩 고른다.
    등록하면 `Application Support/offering_images/`(헌금송 전용 시절 이름 그대로) 로 복사하고, 폴더가 곧 목록이다.
    모음에서 지우면 그 파일을 직접 쓰는 일반 항목 배경(저장한 콘티 포함)은 색만 남는다 — 삭제 전에 확인을 받는다.
    헌금송은 따로 구운 PNG 라 영향 없다
  - **배경 영상 모음**도 같은 클래스(`BackgroundImageLibrary.videos()`, `Application Support/background_videos/`, mp4·m4v·mov·webm)다.
    리본 '공통' 탭 미디어 묶음의 '배경 영상'에서 등록·삭제하고, 동영상 페이지 다이얼로그(`_MediaPageDialog`)와 '항목 배경'의 배경 영상(위)이 같은 격자로 고른다.
    썸네일은 영상 옆 `<영상>.thumb.png` — 격자를 먼저 띄운 뒤 없는 것만 `presentation` 채널 `videoThumbnail {path, out}` 으로 하나씩 만든다
    (macOS AVAssetImageGenerator 1초 지점, Windows 탐색기 썸네일 `IShellItemImageFactory`, `.part` 에 쓰고 성공하면 이름 바꾸기).
    못 만들면 아이콘+파일 이름이고 그 실행 동안 다시 시도하지 않는다. 영상 등록도 `.part` 로 복사한 뒤 이름을 바꾼다(큰 파일이 잘려 남지 않게)
  - "항목 배경" 다이얼로그에서 색·이미지를 손으로 바꾸면 헌금송 정보와 가사 위치는 떨어져 나간다(일반 배경이 된다)
- **미디어(동영상·음악·유튜브)**: '새 페이지 추가' 메뉴의 동영상/음악/유튜브 페이지 = `BlankStagingItem.media`(`SlideMedia`,
  DB `worship_conti_items.media` JSON, version 16). PPT 안 동영상은 `ppt_tool render` 가 페이지 PNG 옆에
  `NNNN.media.json`({file, rect}) + 동영상을 꺼내 두고(`extract_slide_videos`, 재생 가능한 mp4·m4v·mov·webm 만) Dart `_pptMedia` 가 찾는다 —
  나누기·복사가 이미지 경로만 옮겨도 따라간다. `.wsconti` 에는 동영상이 안 실린다(포스터 이미지만).
  - 발표 창은 슬라이드 위에 **미디어 레이어**(macOS 두 번째 WKWebView, Windows WebView2 자식 창 `media_layer.cpp`)를 얹는다.
    레이어 페이지 HTML·페이드 JS 는 Dart `mediaPlayerHtml` 하나다(`SlidePageData.toJson` 의 `media.html`). 네이티브는 `fadeOut()`·`toggle()`·`setBlack(on)`·`seek(초)` 만 부른다.
    **재생바**: 레이어 페이지가 0.25초마다 `{"t","d","p"}` 를 올리고(macOS `webkit.messageHandlers.media`, Windows `chrome.webview.postMessage` — 지금 레이어 것만)
    네이티브가 `presentation_main` `mediaState` 로 넘긴다 → `MediaPlayback` → 발표 보기 헤더 아래 `_MediaBar`(멈춤/재생·10초 앞뒤·끌기 = `mediaSeek {t}`).
    큰 화면 setState 를 피하려고 `ValueNotifier` 로만 다시 그린다. 관객 화면엔 재생바가 없다
    `media.key`(항목 uid + 종류·경로·자리)가 같으면 페이지를 다시 그려도 끊지 않는다 — PPT 애니메이션 단계는 이어서 재생된다.
    바뀌면 옛 레이어를 페이드 아웃시켜 `fade_out` 초 뒤 치우고 새 레이어는 바로 띄운다. 음악은 1×1 크기(숨기면 재생이 멈출 수 있다)
  - 페이드: 소리는 0~1 을 제곱해 볼륨으로, 동영상은 투명도까지. 페이드 인은 실제 재생 시작(`playing`·유튜브 PLAYING)부터 센다.
    끝나기 `fade_out` 초 전부터 자동으로 줄인다. PPT 동영상 페이드 = 리본 '공통' `ExportStyle.mediaFadeIn/Out`, 미디어 페이지는 항목마다
  - 유튜브는 출처 없는 페이지(file://·NavigateToString)에서 재생을 막아서(오류 153) macOS 는 `loadHTMLString(baseURL: https://localhost/)`,
    Windows 는 임시 HTML 을 가상 호스트 `https://app.worship/` 로 띄운다. 로컬 파일은 macOS `loadFileURL`, Windows `https://media.worship/`(파일 폴더 매핑)
  - Windows 는 NuGet `Microsoft.Web.WebView2`(정적 로더, `windows/runner/CMakeLists.txt` FetchContent)를 쓴다. 런타임이 없으면 레이어만 안 뜬다.
    배경이 불투명 검정이라 페이드 아웃이 슬라이드가 아니라 검정으로 빠진다(macOS 는 투명). 발표 창은 `WS_CLIPCHILDREN`
  - 확대·포인터는 미디어 레이어를 따라가지 않는다(레이어 아래에 그려진다 — 배경 영상 레이어만 예외). PPTX 내보내기는 미디어 페이지를 빈/문구 페이지로 낸다
  - MuPDF 는 경고를 stdout 에 찍어 결과 JSON 을 깨뜨린다(동영상 PPT 의 PDF 'Screen annotations') — render 에서 끈다
- **설교 제목 페이지** (기존 데이터만): '새 페이지 추가' 메뉴에서는 뺐다(기획 `.claude-office/work/20261103-0941-unified-page-editor/`) —
  새 설교 제목은 슬라이드 편집 페이지(글 상자 여러 개)로 만든다. 이미 있는 설교 페이지·`.wsconti` 는 변환하지 않고 아래처럼 보이고 콘티 줄 ⋯ 메뉴의 '설교 제목 디자인 수정'·'내용 수정'으로 고친다.
  설교 제목 페이지 = 문구가 든 `BlankStagingItem` + 항목별 배경 오버라이드. `SlideBackground` 에 `fontFamily`·`fontSize`·`textColor`·`isSermon`
  (JSON `font_family`·`font_size`·`text_color`·`sermon`)을 얹었고 `withBackground()`·`_style_for_item` 이 가사 키만 덮어쓴다 —
  DB 스키마는 그대로다. **주제 = 본문(`mainText`), 부제(예: 말씀 구절) = 보조 줄(`englishText`)**. 부제 크기·색은
  `subFontSize`·`subTextColor`(JSON `english_font_size`·`english_text_color`) → style 의 `english_font_size`·`english_text_color`.
  `english_font_size` 는 렌더러 네 곳이 읽는 새 키로, 없으면 예전처럼 본문의 0.8 배(`ExportStyle.effectiveEnglishFontSize`).
  설교 페이지는 디자인의 보조 언어 스위치를 꺼도 부제가 보인다(`withBackground`·`_style_for_item` 이 `include_english_lyrics` 를 켠다).
  마지막 디자인은 `sermon_design.json`(`SermonDesignStore`)에 남아 다음 설교 페이지의 시작값이 된다.
  설교 페이지의 ⋯ 메뉴 '설교 제목 디자인 수정'은 `_SermonPageDialog` 를 열고(일반 빈 페이지로 되돌리기 포함), 헌금송 메뉴는 숨긴다.
  PPTX 는 문구가 든 빈 페이지를 한 장의 가사 슬라이드로 그린다(예전엔 빈 페이지 문구가 PPTX 에서 빠졌다)
- **슬라이드 편집 페이지** (기획 `.claude-office/work/20261102-1953-page-image-title/01-기획서.md`): 그림(파일·클립보드)·글 상자를 원하는 만큼 한 페이지에 놓는다.
  '새 페이지 추가'(편집 탭 콘티 머리줄·발표 보기 툴바, 메뉴 = 빈 / 슬라이드 편집 / 동영상 / 음악 / 유튜브)의 '슬라이드 편집 페이지', 콘티 목록 태그 '편집'.
  편집 창에서 아무것도 안 고르면 오른쪽에 '페이지 배경'(색 + 공통 배경 이미지 모음, 새 페이지 시작값 = 전역 배경)이 보이고, 결과 `PageEditorResult.background` 가
  `_itemBackgrounds` 에 들어가 그 배경으로 굽는다(배경은 되돌리기에 안 넣는다). '글 상자 추가'는 고른(없으면 마지막) 글 상자의 글꼴·크기·색·굵기·정렬을 이어받는다(`newTextBox`).
  **요소 목록을 저장하고 화면에는 1920x1080 PNG 한 장으로 구워** 기존 PPT 이미지 길로 보낸다 — 렌더러 네 곳(미리보기·macOS·Windows·PPTX)·싱어·확대·포인터는 이 페이지를 모른다.
  - 요소 `PageElement`(`domain/page_element.dart`, sealed: `PageImageElement(path)` / `PageTextElement(text, fontSize(540pt 기준), color, bold, align, fontFamily)`),
    `rect` 0~1(`clampRect` = 읽기·저장은 아주 작은 w·h 도 그대로(PPT 의 얇은 선·작은 칸), 최대 2, 슬라이드 안 5% 이상. 편집 창에서 크기를 조절할 때만 2% 하한), 뒤 요소가 위. 저장은 항목 배경 JSON `page_elements`(`SlideBackground.pageElements`, 마이그레이션 없음),
    판별 `isFreePage`. ⋯ 메뉴 '배경 바꾸기'로 색을 바꿔도 `withPageElementsOf` 로 요소를 옮겨 붙이고 다시 굽는다. 틀린 요소는 읽을 때 버린다.
    글 상자는 `valign`(top|middle|bottom, 기본 top 이면 JSON 에 안 쓴다 — 옛 페이지 JSON·굽기 캐시 키 그대로).
    **이 판이 모르는 `type`(글자)은 `PageUnknownElement` 로 JSON 그대로 보존**한다 — 캔버스·굽기에 안 그리고 고를 수 없지만 저장·`.wsconti`·틀에 그대로 돌아간다(새 판이 만든 도형이 이 판에서 고쳐도 사라지지 않게. 이 판 이전 앱은 여전히 버린다)
  - **캔버스 안 글 편집 + 리본** (기획 `planning/ppt-style-editor/`, 1단계): 글은 오른쪽 패널이 아니라 **캔버스 위 그 상자 자리**에서 고친다. `PageCanvas(editingId:, editor:)` 가 그 요소의 글 대신 `PageTextEditor`(flutter_quill)를 같은 `Positioned`/`OverflowBox` 자리에 끼운다(굽기는 둘 다 null).
    들어가기 = 더블클릭(누른 자리 커서) · 고른 상태 Enter/F2(글 끝) · '글 상자' 추가 직후 · 고른 채 글자 키(편집 시작만, 커서 글 끝 — 그 글자는 안 넣는다: 입력기에 안 붙은 캔버스가 받는 글자는 한글 입력기에서 라틴 자판이라 '한'이 갈라진다) · 새 페이지 첫 상자(통째 선택). 나가기 = Esc(상자는 고른 채, 한 번 더 = 해제) · 빈 곳·다른 요소 누르기.
    편집 중 Delete·Backspace·방향키·⌘A·⌘V 는 글자만, ⌘D·⌘[ ] 는 무시. 편집 중인 상자는 안쪽이 편집기(끌기 = 글자 고르기)이고 바깥 6px 띠를 끌면 옮긴다(`_editingFrame`). Quill 의 `onTapOutsideEnabled` 는 끄고 리본은 `TextFieldTapRegion` 이라 리본을 눌러도 편집이 이어진다.
    **되돌리기**: 편집 중 ⌘/Ctrl+Z·리본 되돌리기 = Quill 글자 단위(⌘⇧Z 는 `PageTextEditor` 가 Quill redo 로), 편집 밖 = 창 되돌리기(`PageEditHistory`). 편집 하나(시작~끝)가 창 기록 한 묶음(`_editSession`, 띠로 옮기면 끊긴다).
    Quill 단축키 덮기는 `customShortcuts` — **Quill 기본과 같은 `const SingleActivator` 면 같은 객체라 맵에서 Quill 것에 덮인다**(Esc 는 `includeRepeats: false` 로 달리 둔다).
    **편집 화면 = 굽기**: 굽기 렌더를 줄 단위 `PageTextBlock`(`page_rich_text.dart`)으로 바꿨다 — 줄마다 RichText, strut = 상자 기본 서식, 줄 간격 0, 목록은 왼쪽 기호 칸(폭 = flutter_quill `TextBlockUtils` 공식) + 내어쓰기, 기호 크기·색은 줄 첫 글자. 편집기는 같은 값(`DefaultStyles` paragraph·lists·align 간격 0, `indentWidthBuilder`, `customLeadingBlockBuilder` = 같은 `pageListMarker`)에 글자는 pt 그대로 + `textScaler`.
    정렬은 상자 하나 — 편집기에 넣을 때 줄마다 `align` 을 넣고(`pageEditorDocument`) 돌려받을 때 뺀다(`pageRichOf`). 받는 서식은 `pageInlineKeys`(굵게·기울임·밑줄·취소선·색·형광펜 `background`·크기·글꼴) + 목록(bullet·ordered)뿐이고 나머지(Quill 단축키의 제목·코드·들여쓰기, 붙여 넣은 서식)는 편집 중 바로 걷어 낸다(`_stripUnsupported`). `bold:false` = 굵은 상자 안 보통 글자(`customStyleBuilder`).
    PPT 에서 가져온 꾸밈도 받는다: 글자 `spacing`·`outline`·`glow`·`text_shadow`(`pageDecorationKeys`, `pageTextShadows` 가 그림자로 그린다)·줄 `line-height`(줄마다 strut). 리본에 칸은 없다. Quill 은 모르는 서식을 새로 친 글자에 안 이어서 `_KeepDecorationRule` 이 잇는다.
    `_renderVersion` 2(다시 열어 확인하면 새 방식으로 구워져 옛 페이지의 글머리 감김·작은 글자 줄 높이가 조금 달라질 수 있다 — 감수). 일치는 `test/page_text_layout_test.dart` 가 1px 안으로 고정. `measurePageText` 가 넘침 경고·'편집 페이지로 바꾸기'(`page_to_free.dart`) 측정.
    **리본**(`page_editor_ribbon.dart`, 두 줄 늘 자리 차지 — 고르기를 바꿔도 캔버스가 안 튄다): 줄 1 그림·붙여 넣기·글 상자 | 복제·삭제 | 순서 4개 | 되돌리기·다시 하기, 줄 2 '글자 서식' 글꼴(`FontFamilyPicker`, 목록에 없으면 '(없는 글꼴)')·크기(입력+목록+한 단계 크게/작게)·B I U S·색·형광펜(없음/색, PPT `<a:highlight>` 도 이걸로 온다)·정렬·글머리·번호·서식 지우기. 섞인 값은 빈칸, 글 상자를 안 고르면 모두 비활성 + 안내.
    편집 중이면 고른 글자에(Quill `formatSelection`, 커서만이면 다음 글자), **상자만 골랐으면 글 전체**(`applyBoxFormat`: 글꼴·크기·색·굵게는 상자 기본값 + 같은 속성 직접 지정 지움, 기울임·밑줄·취소선·목록은 모든 글자/줄, 한 단계 크게는 크기 차이 유지). 정렬은 늘 상자 단위. 편집 밖 ⌘/Ctrl+B·I·U 도 같은 길.
    **여러 개 고르기**: Shift/⌘·Ctrl+클릭으로 더하고 빼며(`_selection`), 함께 끌기·방향키·Delete·복제·순서(`reorderPageElements`, 고른 것끼리 순서 유지). 손잡이·위치 칸은 하나일 때만, 여럿이면 전체를 감싸는 점선. 오른쪽 패널(폭 280) = 안 고름: 페이지 이름·배경 / 글 상자: 위치·크기 숫자(`PageRectFields`, 1920×1080 기준)·넘침 경고 / 그림: 그림 설정 + 위치·크기 / 여러 개: 안내.
    `PageTextElement.rich`(Delta ops JSON, 서식 없으면 null)·`text`(평문) 저장 형식은 그대로. 렌더러 네 곳·PPTX 는 여전히 구운 PNG 만 본다. PPTX 가져오기는 3단계
  - **도형** (2단계): `PageShapeElement`(type `shape`)는 **`PageTextElement` 를 물려받는다** — 글 칸(text·rich·font_size·color·bold·align·font_family·valign)을 그대로 써서 캔버스 안 편집·리본 글자 서식·굽기 줄 배치·넘침·`pageAutoName` 이 도형 안 글에도 저절로 된다.
    그래서 '글 상자만' 세는 곳은 `is PageTextElement && is! PageShapeElement`, 글을 담는지는 `holdsText`(선·화살표만 false)로 가린다. `switch` 에서는 `PageShapeElement()` 를 `PageTextElement()` 보다 앞에 둔다.
    JSON 키(decisions.md 8): `shape`(rect|round_rect|ellipse|line|arrow, 모르면 rect)·`fill`(#RRGGBB, null = 없음, 키 없음 = 흰색)·`fill_alpha`(0~1)·`stroke`(null = 없음)·`stroke_width`(540pt 기준 0~40)·`radius`(짧은 변 대비 0~0.5, 기본 0.1667)·`flip_h`/`flip_v` + 글 칸·`valign`(도형 기본 middle, 늘 쓴다). 틀린 숫자는 범위 안으로, rect 가 틀리면 버린다.
    **선·화살표** = rect 의 대각선(시작 모서리 = flip, 화살표 머리 = 끝점, 길이·폭 = 두께 × 4), 글 없음, 너비·높이 0 허용 — `clampFlatRect`. 요소 자리는 늘 `e.fitRect(r)`(선만 flat)로 맞춘다(끌기·방향키·복제·위치 칸·맞춤 — `clampRect` 를 직접 쓰면 가로선이 비스듬해진다). 끝점 `linePoints`/`withLinePoints`.
    그리기 `PageShapePainter`(page_canvas.dart, 채우기 → 테두리, 사각형·타원 테두리는 상자 안쪽으로) 위에 안쪽 여백(선택 키 `inset: [왼, 위, 오른, 아래]`, 540pt 기준 pt — 없으면 좌우 7.2·상하 3.6 = 0.1in·0.05in, PPT 도형 `bodyPr`·표 칸 여백에서 온다) 안 같은 `PageTextBlock`/편집기, valign = `OverflowBox` 정렬. 옛 요소 모양은 안 바뀌어 `_renderVersion` 은 2 그대로.
    편집 창: 리본 줄 1 '도형 ▾'(`newShape` — 가운데 화면 정사각형, 선은 가로선, 고른/마지막 도형 서식 이어받기, 처음은 흰 채우기·테두리 없음·검정 40pt 가운데·세로 가운데, 선은 흰 선)·'맞춤 ▾'(`alignPageElements`, 하나 = 슬라이드 기준·여럿 = 고른 범위 기준).
    도형(글 상자와 섞이지 않게)을 고르면 줄 2 '도형 서식' = 채우기(없음 메뉴)·투명도(끄는 동안 되돌리기 한 묶음)·테두리(없음)·두께(없음이면 비활성)·세로 맞춤 + 글자 묶음, 적용은 `applyShapeFormat`(선은 채우기·세로 맞춤·테두리 없음 무시). 글자 서식은 글을 담는 것에만.
    사각형·둥근 사각형·타원은 더블클릭·Enter·F2 로 안에 글, 선·화살표는 두 번 누름 인식기를 안 단다(달면 빠른 두 번 누름이 고르기를 푼다) — 양 끝 손잡이 2개(`_lineHandles`), 덮개는 16px 로 넓히고 선에서 8px 안만 누름(`_LineHitPainter`). 크기 손잡이는 도형이면 Shift = 비율 고정(그림은 반대).
    빈 곳 끌기 = 범위로 고르기(`PageCanvas` 를 감싼 GestureDetector, `DragStartBehavior.down`, 걸친 요소 `pageElementsInRange`, Shift/⌘·Ctrl = 더하기, 편집 중엔 꺼서 글자 고르기와 안 겹침). 콘티 목록 둘째 줄·틀 목록은 도형 수를 따로 센다.
    옛 앱(1단계 이전)은 도형을 버리고 1단계 앱은 `PageUnknownElement` 로 보존한다(편집 창엔 안 보임). 반지름 손잡이는 없다(회전·끌어서 그리기는 3차 — 아래)
  - **표**: `PageTableElement`(type `table`, 형식 `planning/ppt-style-editor/shapes-contract.md`). 고르고 옮기는 단위는 표, 글·서식을 고치는 단위는 칸이다. `parts`(칸 = 사각형 도형, 테두리 = 선 도형)로 펼쳐 도형과 같은 길로 그리고 편집한다.
    칸 id 는 `<표 id>/<r>/<c>`(저장 안 함), 칸 경계는 1920×1080 픽셀에 맞춘다. 깨진 표는 `PageUnknownElement` 로 원본 보존. 글이 넘치면 그 행과 표 높이가 는다(`fitTableRows`, 저절로 줄지 않음). 회전 없음.
    더블클릭·Enter·F2 = 칸 편집, Tab·Shift+Tab = 다음·이전 칸, 고른 표의 안쪽 경계 끌기 = 열·행 크기(`dragTableEdge`). 리본은 고른 칸(없으면 편집 중인 칸), 표만 고르면 모든 칸(`_targetRange`). '도형으로 나누기'(`splitTable`).
    **칸 고르기**: 고른 표를 한 번 더 누르면 그 칸, 그 뒤 끌기·Shift+클릭·Shift+방향키 = 범위(늘 네모, 걸친 합친 칸은 통째로 `tableRange`). 상태는 두 모서리 `_cellAnchor`·`_cellHead`. 고른 동안 Delete = 글만 지움, 방향키·Tab = 칸 이동, 표 옮기기는 바깥 띠, Esc = 표 → 해제.
    글 편집 중 다른 칸까지 끌면 칸 고르기로 바뀐다(`Listener` 로 포인터를 직접 본다. 편집기는 한 프레임 뒤에 거둔다 — Quill 이 끌기 뒤처리를 다음 프레임에 해서 예외가 났다).
    행·열 넣기/삭제·칸 합치기/나누기·고른 칸 테두리는 순수 함수 `page_table_ops.dart`(열 = 표를 뒤집어 행 함수, 테두리는 칸 변마다 풀었다가 다시 합침), 버튼은 오른쪽 속성 패널. 고른 행·열 수만큼 넣고, 넘치면 왼쪽·위로 당긴 뒤 줄인다. 칸 300개까지(`maxTableCells`), 모든 행·열을 지우면 표 삭제
    새 표 = 리본 '표 ▾' 격자(10행×8열까지, `_TableMenuButton` → `newTable`: 흰 칸·검정 24pt·회색 1pt 테두리) → 첫 칸 편집. v1.2.51 이하 앱은 표를 보존하지만 안 그린다(다시 편집해 완료하면 화면에서 빠짐)
  - **시계·타이머** (리본 '시계 ▾'): `PageClockElement`(type `clock`, `clock`: clock|countdown|until|countup + `seconds`·`hour12`·`duration`(초)·`target`(분)·`design`·`accent` + 글꼴·크기·색·굵게·정렬). 한 페이지에 몇 개든 넣는다(`newClock` 이 마지막 시계의 모양을 이어받아 비켜 놓는다).
    디자인 `PageClockDesign` 11종: 글자만·둥근 판·숫자 카드·진행 막대·원형 링·원판 `dial`(시계 = 바늘 시계, 타이머 = 남은 만큼 찬 판)·숫자판 `face`·테두리 캡슐 `capsule`·분할 막대 `segments`·점선 링 `dots`·미니멀 바늘 `minimal`. `face`·`minimal`은 시계 전용(타이머로 바꾸면 `dial`). 메뉴 '아날로그 시계' = 시계 + `face`. 견본은 고정된 샘플 시각·진행률로 비교하고, 카운트다운은 1·3·5·10분을 바로 고를 수 있다. 꾸밈 색 `accent`는 디자인을 바꾸거나 ‘기본색으로’를 누르면 디자인 기본색으로 돌아간다. 모르는 종류는 `PageUnknownElement` 로 보존, 모르는 디자인은 글자만.
    **PNG 에 굽지 않는다**(`bakedElements`) — 앱 화면은 `PageClockLayer`, 발표 창은 배경 영상과 같은 미디어 레이어(`SlideBackdrop(videoPath: null)`, key `clock`) 위 canvas 에 JS 로 그린다. 글자는 Dart 가 구운 글자 그림(`ov_c_<해시>.png`)이라 발표 창에 글꼴이 없어도 같다.
    글·모양 규칙이 두 군데다: `PageClockSpec.read`·`PageClockGlyphs.paint`(Dart) = `reading`·`drawClock`(`slide_backdrop.dart` JS). 하나를 고치면 둘 다 고치고 CLOCK_LAYER_OUT 으로 비교한다.
    타이머(countdown·countup)는 그 페이지가 관객 화면에 처음 나갈 때 시작하고 다른 페이지에 갔다 와도 이어서 흐른다(`_pageTimers`, 발표 시작·종료 때 비움). 발표 보기 `PageTimerBar` 에서 타이머마다 멈춤·계속·처음부터.
    한계: 늘 다른 요소 위에 보인다. PPTX·휴대폰·싱어·틀 썸네일엔 안 나온다. 페이지 자체 동영상(PPT)이 있으면 안 보인다. 시계가 있는 단계로 넘어갈 땐 움직이는 효과를 안 튼다. Windows 는 WebView2 가 있어야 한다(레이어가 다 뜰 때까지 1x1 로 둬 검은 번쩍임을 막음 — **실행 미확인**)
  - **특수 모양** (기획 `planning/ppt-element-import/`, 1차): PPT 의 말풍선·구름·별 프리셋(11종)과 자유 경로(custGeom)를 **모양 그대로 그리고 안의 글을 고칠 수 있는 요소**로 가져온다.
    같은 `PageShapeElement` 에 `geometry`(`PageGeometry`)만 더했고 JSON 은 **type `geom`**(`shape`·`radius` 대신 `geom: {preset, adj}` 또는 `{custom: 정의}`, 나머지 키는 도형과 같다) — 지금 배포판(2단계)은 모르는 `shape` 값을 사각형으로 굳히므로 새 type 으로 둬 `PageUnknownElement` 로 보존되게 했다.
    `geom` 은 읽은 JSON 그대로(`PageGeometry.raw`) 되돌려 써서 이 판이 모르는 프리셋 이름도 지우지 않는다(모양만 안 그림). `geom` 이 깨졌으면 `PageUnknownElement`.
    모양 계산은 `domain/shape_geometry.dart` `evaluateShape`(ECMA-376 DrawingML 수식 17종, 결과 캐시) → 외곽선 경로 + 글 영역. **`arcTo` 각도는 '보이는 각도'라 경로 자기 좌표의 반지름으로 타원 매개변수 각으로 바꾼 뒤 늘인다**(안 그러면 타원 말풍선·구름이 어긋난다).
    프리셋 정의는 `assets/shapes/preset_shapes.json`(`scripts/make_basic_shapes.py` 가 **직접 쓴 수식**으로 만든다 — 말풍선 4종(사각형·둥근 사각형·타원·구름)·구름·별 4·5·6·8·10·12 + 3차 추가분(아래). ECMA `presetShapeDefinitions.xml` 은 라이선스를 확인 못 해 쓰지 않는다. 조절값 이름·기본값·뜻만 PowerPoint 와 같고 곡선은 조금 다르다(구름이 가장 다름). 다른 프리셋은 떼어 낸 그림 요소로. Python 공용 `python/drawing_geometry.py`) — `main.dart`·굽기 전(`PageComposer.compose`)에 `PresetShapes.ensureLoaded()`. 못 읽으면 그 도형만 안 보인다.
    그리기 = `PageShapePainter._paintGeometry`(채우기 → 선, 선은 PowerPoint 처럼 **경로 가운데**, 경로 fill 모드 lighten/darken 은 흰·검정 섞기 어림) + 글은 정의의 글 영역(`textRect`) 안 + 기존 안쪽 여백. 꼬리처럼 **상자 밖으로 나간 부분도 자르지 않는다**(`Clip.none`, 슬라이드 경계에서만 잘림).
    flip 은 경로·글 영역 자리만 뒤집고 글자는 안 뒤집는다. 넘침 경고도 글 영역 기준. 범위 고르기·맞춤은 **상자 기준**이고, 누르기는 상자 안 **또는 그린 모양 안**(상자 밖 꼬리를 눌러도 그 말풍선, `_GeomHitPainter` — 덮개를 상자∪경로 범위로 넓히고 꾸밈은 상자 자리에)
    **2차(기획 `planning/ppt-element-import/plan-phase2.md`)**: 리본 '도형 ▾' 메뉴가 기본 도형·말풍선 4종·구름·별(격자, `ShapeThumb` 썸네일) 세 묶음(`pageCalloutPresets`·`pageCloudStarPresets`, 정의에 없는 이름은 숨김) → `newGeomShape`(말풍선 = 30%×25%, 구름·별 = 화면 정사각형, 서식은 `newShape` 처럼 이어받기). 말풍선·구름은 넣자마자 글 편집, 별은 아님.
    **노란 조절 손잡이**: 정의 JSON 의 `ah`(`[{x, y, adj_x, min_x, max_x, adj_y, min_y, max_y}]`, 우리 형식 — `make_basic_shapes.py` `Shape.handle`)를 `ShapeHandleDef` 로 읽어 `ShapeOutline.handlePoints`(flip 반영)에 그린다(말풍선 꼬리 끝, 둥근 말풍선 둥글기, 별 뾰족함). 하나만 골랐고 글 편집 중이 아닐 때만, 크기 손잡이와 12px 안이면 그리는 자리만 비킨다.
    끌면 끈 자리(슬라이드 안으로 묶음)에 손잡이가 오도록 `solveHandle` 이 축마다 할선+이분법으로 조절값을 거꾸로 풀어 정수로 `geom.adj` 에 쓴다(`PageGeometry.withAdj`). `DragStartBehavior.down`(끌기 문턱만큼 뒤처지지 않게), 끌기 하나 = 되돌리기 한 묶음, 끄는 중 Esc = 끌기 전 모양 + 기록 버림(`PageEditHistory.dropLast`), 끄는 중 되돌리기는 그 끌기를 끝낸다. 풀이는 Illinois 거짓 위치법.
    굽기 캐시 키(`PageComposer.cacheKey`)에 쓰인 프리셋 정의 JSON 을 싣는다(`PresetShapes.definitionText` — 정의를 고치면 다시 굽는다, 특수 모양 없는 페이지 키는 그대로). 메뉴는 정의를 읽은 이름만 낸다. 꼬리 조절값 범위는 ±1000000(슬라이드 밖은 끌기에서 막는다).
    구름 말풍선 생각 거품은 반지름으로 간격을 잡아 꼬리 끝에서 차례로 놓는다(짧은 꼬리면 같이 작아진다).
    가져오기(`pptx_layout.py` `_geometry_spec`·`_as_geom`): 앱 에셋에 있는 프리셋(`_PRESETS`)이거나 custGeom 이면 `geom`, 아니면 떼어 낸 그림 요소(`dropped` geometry 등). PyInstaller 는 JSON 을 `shapes/` 로 싣는다(build.sh·ps1)
    **3차(기획 `planning/ppt-element-import/plan-phase3.md`)**: 요소 선택 키(기본값이면 안 씀 — 옛 JSON·캐시 키 그대로) `rot`(모든 요소, 도·시계 방향, 선은 늘 0 = 끝점으로)·`fill_grad`(`PageGradient`, `fill` 엔 첫 색 — 옛 앱은 단색)·`dash`(prstDash 이름, `pageDashPatterns`)·`shadow`(`PageShadow`)·`head_end`/`tail_end`(`PageLineEnd`, `arrow` 는 없으면 삼각형 = `effectiveTail`).
    회전은 화면 픽셀 공간에서 상자 가운데 축(`rect` 는 안 돌린 상자), 캔버스 `Transform.rotate`, 바깥 상자 `PageElement.bounds` 로 범위 고르기·맞춤·여러 개 점선. 편집 창: 위 가운데 둥근 회전 손잡이(Shift = 15°), 덮개도 같이 돌리고 끌기 거리는 `rotateOffset` 으로 화면 방향, 크기 손잡이는 돌린 자리에서 반대쪽을 붙든다(`keepRotatedAnchor`), 노란 손잡이도 돌린 좌표로, 오른쪽 '회전 (°)' 칸.
    그리기 `PageShapePainter`: 그림자 → 채우기(그라데이션 shader) → 선(점선 `dashedPath`) → 선 끝 모양. 열린 경로(연결선 `isOpenLine`)는 글을 안 담는다.
    프리셋 61종(기본 도형·블록 화살표·순서도·꺾인/곡선 연결선 2~5·별 16·24·32 더함, 모두 직접 쓴 수식). '도형 ▾'은 넓은 갤러리(`_ShapeMenuButton`, `MenuAnchor`) — 고르면 **끌어서 그리기**(덮개 `page-draw-overlay`: 끌기 = 그 상자·연결선은 끈 방향, 누르기 = 기본 크기 그 자리, Shift = 정사각형·선 45°, Enter = 가운데, Esc = 취소, `drawnShape`).
    리본 줄 2 '모양 ▾' = 모양 바꾸기(`changeShape`, 자리·회전·서식·글 유지, 선 ↔ 면은 안 바뀜)·그라데이션 메뉴(방향·끝 색·없음)·'선 모양'·시작/끝 모양(열린 선)·'그림자'. custGeom 의 `ahXY`(숫자 범위만)도 노란 손잡이(`drawing_geometry._xy_handles`)
  - 항목은 `ImageStagingItem(imagePaths: [구운 PNG…], sourceName: 페이지 이름, sourcePath: null)` — 복사·옮기기·저장·PPTX(그림 한 장씩)는 손댈 게 없고 옛 앱에서도 보인다
  - **클릭 단계(애니메이션, 기획 `.claude-office/work/20261125-0002-ppt-anim-import/`, 사라짐 `…/20261125-0059-ppt-anim-exit/`)**: 요소마다 `appear`(0 = 처음부터, 1..30 = 몇 번째 클릭)와
    `disappear`(0 = 끝까지 보임, 아니면 appear 보다 큰 클릭 번호, 상한 30 — 틀린 값·appear 이하는 읽을 때 0). 둘 다 JSON 0 이면 키 없음 — 옛 JSON·굽기 캐시 키 그대로, 옛 앱은 disappear 를 모르고 끝까지 보인다.
    단계 s 에서 보임 = `appear ≤ s` 이고 (`disappear` 0 이거나 `s < disappear`)(`PageElement.visibleAt`).
    appear·disappear 에 쓰인 단계마다 PNG 한 장(`pageSteps`·`elementsAtStep`, appear {0,1,1,3} → 3장)이라 한 항목이 여러 장이 되고 발표에서 넘길 때마다 다음 요소가 나타나거나 사라진다(움직이는 효과 없음, 렌더러 그대로).
    사라지는 요소가 있으면 마지막 장은 '전부'가 아니다(캔버스·틀 썸네일은 늘 모든 요소).
    편집 창 '완료'는 빈 단계를 당겨(`normalizeAppear`, appear·disappear 를 합쳐 1..n 연속) 단계마다 `compose` 를 부르고 `PageEditorResult.imagePaths` 로 돌려준다(틀 모드는 단계 무시 한 장 = 썸네일, appear·disappear 는 남김).
    오른쪽 패널 '나타나는 순서'(처음부터 / k번째 클릭)·'사라지는 순서'(없음 / 나타남 뒤 k번째 클릭 — 더 이르게는 못 고르고, 나타남을 사라짐 이후로 옮기면 사라짐은 바로 다음 클릭으로 밀린다),
    여럿이면 한꺼번에·섞이면 빈칸, 창 되돌리기 한 묶음. 캔버스 왼쪽 위 단계 배지(편집 창만, '1'·'1→3'·'→3'), 안 골랐을 때 '클릭 단계 N장'.
    앱 쪽 `_composeFreePage` 가 모든 단계를 굽고 `_setFreePageImages` 가 장 수가 바뀌면 `remapReloadedPages`(범위 밖 메모만 버림)·`_findSlideAfterReload` 로 맞춘다. `_restoreFreePages` 는 PNG 하나라도 없거나 장 수 ≠ 단계 수면 다시 굽는다.
    **여러 장 편집 페이지를 일부만 떼면**(옮기기·나누기·붙여 넣기 복사·음성 넣기 — `_rebuildItem`·`_slidesToPieces` 의 `pieceBackground`) 요소 목록이 그 장들과 안 맞으므로 조각은 요소를 뺀 일반 그림 페이지가 되고 안내가 뜬다(통째면 그대로).
    옛 앱에서 다시 편집하면 appear·disappear 가 사라져 모든 요소가 보이는 한 장이 된다
  - **움직이는 효과(기획 `planning/ppt-animation/plan.md`)**: 요소 선택 키 `anim_in`·`anim_out`(`PageAnim`, `{start, dur, fx:[{t: fade|clip|move|scale|rot, off…}], ease?, src?}`, 읽은 JSON 그대로 보존 — 모르는 fx 도 남는다, 빈 효과 = 키 없음).
    단계 PNG 는 그대로이고 **`_nextSlide`(한 칸 앞으로)일 때만** `_pageAnimFor` 가 바탕(안 움직이는 요소)·층(움직이는 요소마다 슬라이드 크기 투명 PNG)을 구워(`pageAnimTransition`, 다음 단계는 미리) `SlidePageData.anim` 에 싣는다 — 같은 항목의 앞 단계에서 올 때, 0단계(자동 시작 효과)는 다른 항목에서 들어올 때만, 0.4초 안에 못 구우면 효과 없이.
    발표 창이 재생한 뒤 단계 그림으로 바꿔 끼운다(macOS `animScript` `playAnim` = Web Animations + clip-path, Windows `PaintAnim` = GDI+ 15ms 타이머). 뒤로·점프·싱어·휴대폰·OBS·PPTX 는 효과 없음. 층은 겹침 순서대로다 — 움직이는 요소 위에 있던 안 움직이는 요소는 묶어서 고정 층(`in`·`out` 없음)으로 보내 재생 중에도 가리지 않는다.
    PPT 가져오기는 동작(`animEffect` filter·`anim` ppt_x/y/w/h 수식·`animScale`·`animRot`)을 해석하고(`_effect_spec`), 중간 '이전 다음에' 묶음은 앞 클릭에 합친다. 강조·트리거는 `anim_lost` 에 센다(동영상 누르면 멈추기 `mediacall` 은 안 센다). 이동 경로는 위 `layout` 처럼 이동 전·후 조각. 편집 창 '나타날 때 효과'·'사라질 때 효과'·'길이'(`pageEffectPresets`)·'시작'(클릭과 함께 / N초 뒤 / 이전 효과 다음에 = `pageEffectsEnd` — PowerPoint 의 이전과 함께·이전 다음에는 같은 순서 번호 + 이 칸)·미리 보기(`PageAnimPreview`, 편집 창 안에서 그 클릭을 재생). fx 해석은 세 곳(macOS `__clip`·Windows `AnimClip`·Dart `pageAnimClip`)이 같아야 한다
  - 굽기 `PageComposer.compose`(`presentation/page_canvas.dart`): 편집 창과 같은 `PageCanvas`(1920x1080 논리 크기 + FittedBox, 배경 색 → 배경 그림 cover → 요소,
    주변 테마·글자 배율 안 탐)를 `renderWidgetToImage` 로. **그림은 미리 디코딩한 `ui.Image`(`PageComposer.loadImages`, 긴 변 2560)** — `Image.file` 은 화면 밖에서 빈칸으로 찍힌다.
    파일 `page_images/render_<FNV>.png`(키 = 요소 JSON + 배경 색·그림 + 쓰인 파일 수정 시각·크기 + `_renderVersion`), 같으면 다시 안 굽고 옛 파일은 안 지운다. 글꼴(FontLibrary)을 올린 뒤에 굽는다
  - 그림 원본은 `page_images/`(`BackgroundImageLibrary.pages()`, png·jpg·jpeg·gif·bmp·webp)로 복사. `.wsconti`·클라우드는 `_backgroundPathSlots` 가 그림 요소 경로도 싣고, 못 실은 그림은 받을 때 빠진다
  - 클립보드 `PythonBridge.clipboardImage()`: macOS `worship_slides/ocr` `clipboardImage`, Windows `ppt_tool clipboard <out.png>`(Pillow, `_grab_clipboard_image` 를 악보 붙여넣기와 같이 씀).
    복사한 파일이면 그 경로, 그림이면 임시 PNG(다음 붙여넣기에 덮어써지니 바로 복사), 그림 확장자가 아니면 null
  - 편집 창 `PageEditorDialog`(`presentation/page_editor_dialog.dart`)는 '완료' 때 창 안에서 `compose` 콜백으로 굽고, 실패하면 창을 닫지 않는다. 다시 고쳐도 항목 uid 는 그대로
  - 콘티 불러오기·뒤에 붙이기 때 구운 PNG 가 없으면 요소 목록으로 다시 굽는다(`_restoreFreePages`, `app.log` `[page]`)
  - 2차 '이미지 페이지'(`image_rect`·제목 키, 렌더러 네 곳 변경)는 되돌렸다(`SlideBackground.imageRect` 등도 지웠다)
  - **PPT 를 편집 페이지로 가져오기** (기획 `planning/ppt-style-editor/` 3단계, 파일 메뉴 'PPT · PDF 가져오기' — 고른 파일 중 .ppt·.pptx 는 늘 이 길(파일마다 결과 창), .pdf 만 예전 그림 페이지 길 `_insertPptImages`): 파일 → `PythonBridge.layout`(`Process.start`, 임시 작업 폴더, 진행 창 문구는 stderr 진행 줄 → `pptLayoutProgressLabel`.
    '취소' = macOS SIGTERM(Python 이 soffice·osascript 를 죽이고 PowerPoint 는 우리 사본만 닫는다)·Windows `taskkill /T`(실행 미확인) → 끝나기를 기다려 작업 폴더를 지운다) →
    결과 창 `PptLayoutResultDialog`(s6: 슬라이드 N장 중 M장·그림으로 둔 요소·빠진 꾸밈·없는 글꼴·16:9 아님·숨긴 슬라이드·'애니메이션 N장 → 클릭 단계 M장'·'처음부터 보이게 둔 애니메이션'(`anim_lost` 까닭, exit 빼고)·'다시 나타나지 않는 애니메이션'(`anim_lost.exit`, 사라진 채로 둠), 0 인 줄 숨김) → '콘티에 담기'면
    배경 PNG·그림을 `page_images/` 로 복사(`register`)하고 작업 폴더를 지운 뒤 슬라이드마다 편집 페이지(검정 + 배경 PNG + 요소, 이름 = 슬라이드 제목 또는 '파일 이름 N')를 구워
    콘티 끝에 파일 이름 그룹(`pptImportGroupName`)으로 넣는다(`_importPptAsPages`, `_trackedEdit` 라 되돌리기 됨). 숨긴 슬라이드는 건너뛰고, 4:3 은 여백을 둔 16:9 로 만든다.
    애니메이션: 요소의 `appear`·`disappear`·슬라이드 `steps`(없으면 1)·`anim_lost`(`PptLayoutSlide.steps`·`animLost`)를 읽어 위 클릭 단계 편집 페이지로 넣는다(장 수 = steps). 배경에 굽히는 도형의 애니메이션은 그 영역을 잘라 낸 그림 요소 + appear 로 온다(진행 줄 `render` n=2 = '애니메이션 배경 굽는 중…').
    순수 함수는 `domain/ppt_layout.dart`(`PptLayout`·`pptLayoutFiles`·`pptLayoutPages` — 못 옮긴 그림 요소는 뺀다). 편집 창 배경 격자는 모음 밖 `page_images/` 배경을 '가져온 배경' 칸으로 보이고 다른 칸을 골라도 남긴다.
    그림 복사·페이지 굽기 실패·배경 PNG 누락은 세어(`pptLayoutLost`·`pptImportProblems`) 담은 뒤 따로 스낵바 + `app.log` `[page]`. 하나도 못 만들면 옮긴 사본도 지운다.
    **이 PC 글꼴**: 앱 목록 밖인데 이 PC 에 깔린 PPT 글꼴은 결과 `fonts_installed`(파일 경로·TTC 번호)를 `FontLibrary.loadSystemFont` 가 **읽기만 해서** 그 이름으로 `loadFontFromList`
    (앱 폴더로 복사하지 않는다 — 라이선스. TTC 는 `singleFontBytes` 로 그 글꼴만 메모리에서 뗀다). 실행 동안만이라 편집 창을 열 때·굽기 전에 `ensureFamilies(pageFontFamilies(…))` 가
    시스템 글꼴 폴더(macOS AssetsV2 포함)를 한 번 훑어(`indexFontFiles`, Isolate, name ID 1·4·16 모든 언어 — '맑은 고딕' 같은 한글 이름) 다시 올린다.
    `loadFontFromList` 뒤 글꼴 바뀜 알림이 한 박자 늦게 와서 바로 화면 밖 굽기를 하면 debug assert 에 걸리므로 한 박자 기다린다.
    `FontFamilyPicker` 는 그렇게 올린 글꼴에 '(이 PC 글꼴)', 정말 없는 글꼴에만 '(없는 글꼴)'
  - **페이지 틀** (기획 `.claude-office/work/20261108-1745-fixed-backgrounds/`): 예배 시작·주일 광고·생일자처럼 자주 쓰는 편집 페이지의 시작값(이름 + 배경 색·그림 + 요소)을
    `page_templates.json`(`PageTemplateStore`, 처음 켜면 기본 3개 = 그때 전역 배경)에 둔다. 리본 '공통' '페이지 틀' 묶음·'새 페이지 추가' 메뉴 '페이지 틀 관리…' → `PageTemplateDialog`.
    틀 편집은 같은 `PageEditorDialog(templateMode: true)` — 이름 칸 '틀 이름', 빈 글 상자(광고 내용·생일자 이름 자리)도 남기고, 구운 PNG 는 썸네일(`previewPath`)이 된다.
    메뉴에서 틀을 고르면 틀로 채운 편집 창 → 평범한 편집 페이지로 **복사해** 넣는다(틀과 이어지지 않아 틀을 고쳐도 넣은 페이지는 그대로, 콘티·`.wsconti` 형식 그대로).
    편집 창 '페이지 배경'과 항목 배경 다이얼로그의 '틀 배경' 칩은 색·그림만 가져온다(요소 유지, 헌금송·영상은 떨어짐 — `applyTemplateBackground`). 그림 파일이 없으면 색만(`usableTemplateDesign`).
    파일이 깨지면 기본 3개로 시작하고 원래 파일은 처음 저장할 때까지 두며 관리 창에 빨간 줄로 알린다. PC 사이 동기화는 없다
- **표시용 제목** (`PraiseSong.displayTitle`): 발표 슬라이드 제목·콘티 목록·PPTX 는 '(와이드 스크린)'·'와이드스크린'·오타('와일드스크린',
  '와이드 스크림')·'(와이드)'·'.ppt' 를 뗀 제목을 쓴다. DB 제목은 그대로 둔다 — `song_translations` 가 제목을 키로 쓴다
- **문단 안 줄바꿈**: 가져오기(`extract_lines_from_shape`)는 run 과 `<a:br>` 만 이어 붙여 `<a:br>` 에서 줄을 나눈다(필드 `<a:fld>` 는 뺀다).
  예전엔 run 만 이어 붙여 영어 가사가 'historyDeath' 처럼 붙었다. 다시 가져오기의 '나누기만 바뀐 곡' 판정은 공백 뺀 글자 모음 비교다
- **외부 PPT 애니메이션**: LibreOffice가 PDF로 굽는 순간 애니메이션은 사라지고 "다 나타난 마지막
  상태" 한 장만 남는다. 그래서 PDF로 넘기기 전에 pptx의 `<p:timing>`(메인 시퀀스)을 읽어
  **클릭 한 번 = 페이지 한 장**으로 슬라이드를 복제해 둔다 (`expand_animation_steps`).
  움직이는 효과 자체는 재현하지 못하지만 "클릭할 때마다 하나씩 나타난다"는 순서는 살아난다.
  도형 단위(`spTgt`)와 문단 단위(`txEl/pRg`, 가사 한 줄씩 등장) 둘 다 지원하고 사라짐(`exit`)도 따라간다.
  - 문단을 감출 때는 글자만 지우고 빈 문단은 남긴다. 문단째 지우면 나머지 줄이 위아래로 밀린다
  - 슬라이드당 30단계 / 파일당 600페이지를 넘으면 펼치기를 포기하고 원본대로 한 장씩 굽는다
  - 결과는 `image_paths`가 길어지는 것뿐이라 Dart·발표 창·내보내기·콘티 저장은 손댈 게 없다
  - `.ppt`는 XML을 못 여니 pptx로 먼저 바꾼 뒤에 본다. 다만 **LibreOffice가 `.ppt`를 저장할 때
    애니메이션을 버리는 것은 확인됐고, 진짜 PowerPoint가 만든 `.ppt`를 읽을 때 타이밍이
    남는지는 미확인**이다. 안 남으면 그냥 예전처럼 한 장씩 구워진다
- **외부 PPT 수정 (원본 열어 수정)**: 앱 안에 PPT 편집기를 만들지 않고, 원본 파일을 OS 기본 프로그램
  (PowerPoint 등, macOS `open` / Windows 네이티브 `openFile` = `ShellExecuteW`)으로 열어 고치게 한다.
  Windows 에서 `explorer <경로>` 는 경로의 쉼표를 구분자로 읽고, `cmd /c start` 는 Dart 인자 따옴표 규칙
  (공백이 있을 때만 감싼다)과 어긋나서 네이티브로 뺐다. macOS 는 `open` 의 종료 코드로 실패를 가린다. 콘티 항목의 ⋯ 메뉴
  '원본 열어 수정' / '원본에서 다시 불러오기'.
  - `ImageStagingItem.sourcePath` 에 구운 원본 경로를 담는다(DB `worship_conti_items.image_source_path`,
    version 15). **원본의 일부 페이지만 담은 항목(나누기·복사)은 null** — 다시 구우면 전 페이지가 들어와
    페이지가 겹친다. 발표 보기에서 지운 페이지만 빠진 항목은 원본 그대로라 남긴다.
    `.wsconti` 내보내기에서는 뺀다(다른 PC 경로라 뜻이 없다)
  - 저장 감지는 `SourceFileWatcher` 가 2초마다 수정 시각·크기를 본다. `File.watch` 를 안 쓰는 이유 —
    PowerPoint 는 임시 파일에 쓰고 이름을 바꿔 저장해서 파일 하나에 건 감시가 끊긴다. 바뀐 뒤
    **같은 값이 한 번 더 나와야**(저장이 끝나야) 다시 굽는다. 상태는 **비동기**로 읽는다(원본이 NAS·USB 면
    동기 stat 이 발표 넘기기를 멈춘다). 항목을 빼면(`_removeStagingWhere` → `_pruneSourceWatches`) 그
    원본 감시를 끄고, 콘티를 불러오면 모두 끈다 — 다른 콘티가 같은 파일을 쓸 때 멋대로 다시 굽지 않게
  - 다시 구워도 항목 uid 는 그대로라 배경·헌금송·여백 설정은 남는다. **보던 슬라이드는 번호가 아니라
    (항목, 페이지)로 다시 찾는다**(`_findSlideAfterReload`) — 앞 항목 장 수가 바뀌어도 관객 화면이 넘어가지 않게.
    지운 페이지·메모는 `remapReloadedPages`: 장 수가 같으면 그대로, 다르면 지운 표시를 풀고(안내) 범위 밖
    메모만 버린다. 자동 여백(`uid:장수`)의 표시·메모는 새 끝으로 옮긴다
  - Python 은 손댈 게 없다 — 렌더 캐시 키에 원본의 수정 시각·크기가 들어 있어 저장 후 다시 구우면
    새 폴더에 굽고, 예전 콘티가 가리키는 옛 폴더는 그대로 남는다
- **악보 가사 추출**: 오선을 좌표로 먼저 찾아 "오선 아래"만 OCR 에 넘긴다. 제목·작곡가(첫 단 위)와
  코드 기호(다음 단 바로 위)를 글자 모양으로 거르는 것보다 훨씬 정확하다.
  - 오선 찾기는 이미지 처리 라이브러리 없이 **행별 검은 비율**(Pillow `resize((1, h), BOX)` = 가로 평균)
    하나로 한다. 가로로 평균 내면 오선만 1에 가깝고 글자 줄은 0.35를 잘 안 넘는다.
    줄 간격은 모든 선 간격의 **중앙값** — 한 단 안의 간격이 4개, 단 사이 간격이 1개라 늘 줄 간격이 된다
  - **띠를 통째로 넘기지 않고 글 줄 하나씩** 잘라 `--psm 7`(한 줄 모드)로 넘긴다. 가사는 음표에 맞춰
    띄엄띄엄 놓여서 여러 줄 모드(`--psm 6`)는 한 줄을 두 줄로 쪼갠다
  - **코드 기호 거르기**: 오선 사이 글 줄 중 마지막 줄이 위쪽(가사·오선)보다 **아래 단에 더 붙어 있으면**
    그 단의 코드다. 거리 비교라 악보마다 다른 여백에 영향을 안 받는다. `is_chord_line`(C, G7, Am/E 만
    있는 줄)이 2차 그물
  - **하이픈은 양옆 공백까지 지워 붙인다** (`할 - 렐 - 루 - 야` → `할렐루야`). 음절을 잇는 기호라
    공백을 남기면 안 된다
  - **한 글자 토막도 붙인다** (`주 의 인 자` → `주의인자`, `join_single_syllables`). 악보는 음표 하나에
    음절 하나를 놓느라 띄어 쓴 것이라 단어 사이가 아니다. 단, **양쪽이 다 한글일 때만** 붙인다 —
    영어 가사의 `I am a boy` 까지 붙으면 안 되고, 절 번호(`1.`)도 한글이 아니라 떨어져 남는다
  - **글자가 박힌 PDF(악보 프로그램 출력본)는 OCR 을 아예 안 탄다.** PyMuPDF 로 낱말과 좌표를
    꺼내 같은 띠 안의 낱말을 x 순서로 잇는다(`_words_to_lyric_lines`). 오인식이 없고 Tesseract 도
    필요 없다. 오선 찾기는 그대로 구운 이미지로 하므로 **PDF 좌표(72dpi)를 이미지 배율로 맞춰야
    한다**(`OCR_DPI / 72`). 낱말이 하나도 없는 쪽(그림·스캔본)만 OCR 로 넘어간다 →
    그래서 `tesseract_missing` 판정은 파일을 연 **뒤에** 한다
  - **그림 악보는 먼저 다듬는다** (`prepare_sheet_image`): 바탕 펴기(`flatten_background`, 그림자·회색 종이 → 흰색) →
    기울기 바로잡기(`find_skew_angle`, ±4° 중 행 비율 제곱합이 가장 큰 각) → 오선 줄 간격을 22px(`_TARGET_STAFF_SPACING`)로
    맞추는 크기 조정. 작은 캡처(줄 간격 7~8px)는 1·2절 줄 사이 틈이 1~2px 라 두 줄이 한 덩어리로 잡혀 아무것도 못 읽었다.
    문턱값은 둘 — 오선은 Otsu 값(흐린 가는 선도 잡게. 흐린 JPEG 라 Otsu 와 255 의 중간값이 단을 더 찾으면 그 값), 글 줄은 `min(Otsu, 160)`(JPEG 얼룩이 글자로 안 잡히게)
  - **오선에 이어진 악보 기호를 먼저 지운다** (`erase_staff_symbols`): 오선 다섯 줄에서 번져 나가면(마디선·기둥으로 다 이어져 있다)
    음표·기둥·붙임줄이 한 덩어리로 지워지고 가사·코드 글자만 남는다. 그 뒤에 글 줄을 찾는다. 낮은 음표가 오선 아래로
    길게 내려온 실제 악보는 음표+가사 첫 줄이 한 덩어리로 잡혀 '덧줄 음표'로 통째로 버려졌다(가사 절반이 사라짐).
    음표가 글자에 닿은 곳은 글자까지 지워지므로, 가사 줄 높이 안은 원본으로 되살린다 — 줄을 80% 넘게 꿰뚫는 기둥 열만 빼고
    (`restore_lyric_band`). 기둥이 지워지면 다음 단의 코드 줄이 혼자 남으므로 `is_chord_line` 은 띄어쓰기 없는
    `CG’DmCFCG’C` 도 코드로 본다(영문자 대부분이 A~G 대문자·m). 글 줄 높이 중앙값의 40% 미만(붙임줄·저작권 문구)은 버리고,
    60% 미만은 띠 맨 위에서 아래 줄이 더 있을 때만 버린다(소문자뿐인 `for ever` 줄은 60% 쯤이라)
  - **가사 한 줄 이미지** (`_lyric_line_image`): 줄에서 한 줄 간격쯤 떨어진 행에 걸친 덩어리(음표 기둥)를 지운다 —
    단, 글 줄 안에서 가늘 때만(넓으면 흐려서 음표가 글자에 붙은 것이라 글자를 살린다). 음표 자리 때문에 벌어진
    글자 사이를 줄 높이의 0.6 배로 줄이고(`_squeeze_gaps`, 큰 틈 뒤 낱말을 확신도 0·숫자 잡음으로 읽었다),
    글 줄 높이를 48px 로 맞춘 뒤 흑백으로 굳히고 획을 1px 굵힌다(손글씨풍 글꼴의 가는 `라`·`나` 를 빠뜨려서)
  - **언어는 줄마다 따로 읽어 확신도로 고른다** (`_ocr_lyric_line`, TSV 출력): `kor+eng` 를 한 번에 쓰면 한 줄 안에서
    음절마다 언어를 오가며 읽어 한글 줄을 통째로 영문 잡음으로(`뽑의노래로` → `ol Layae`), 영어 줄을 한글로 읽었다.
    점수는 글자 수로 가중한 평균 확신도, 글자 없는 토막(음표를 읽은 숫자)은 0 점. 기둥을 읽은 `l`·`i`·`j` 는 버리고,
    영어 줄의 외따로 선 `|` 는 `I` 로 본다. Tesseract 는 줄마다 스레드 풀로 동시에 돌린다(`OMP_THREAD_LIMIT=1`)
  - **1·2절 순서** (`order_lyric_lines`): 한 단 아래 겹친 절을 위에서 아래로 읽으면 엇갈려 나오므로, 줄 수가 같은 단이
    이어진 구간마다 1절 끝까지 → 빈 줄 → 2절 끝까지로 편다. 빈 줄은 앱에서 페이지 나눔이 된다(`lyrics`; `lines` 엔 빈 줄 없음).
    단 끝에서 하이픈으로 끊긴 영어 낱말(`Lift -` ↵ `ing`)은 앞 줄에 붙인다 — 한글 줄 끝 하이픈은 '음 끌기'라 안 붙인다.
    뒷줄 첫 토막이 흔한 낱말(`for`, `the`…, `_COMMON_ENGLISH_WORDS`)이면 안 붙인다(흐려서 하이픈만 남은 경우)
  - **못 읽은 줄은 자리를 남긴다** (`_finish_line` → None, 코드 줄은 `_CHORD_LINE` 으로 아예 뺀다). 빼 버리면 그 단의 줄 수가
    줄어 2절 줄이 1절로 밀린다. 띠 맨 끝에 섞인 다음 단 코드 줄이 뭉개져 None 이 되는 일이 많아서, 맨 끝 None 은 이웃 단의
    (맨 끝 None 뺀) 줄 수에 맞출 때만 덜어 낸다(`_trim_unread_lines`)
  - '다음 단에 붙은 줄' 규칙은 한 줄 간격 안 + **글자가 성길 때**(쪽의 글 줄 밀도 상위 25% 의 65% 미만, `_sparse_row_limit`)
    + 띠에 다른 줄이 있을 때만이다. 코드 없이 빽빽한 찬송가의 마지막 절을 지키려고. 글자가 박힌 PDF 도 음표를 지운 뒤 줄을 찾는다
  - 다음 단 윗선에 한 줄 간격 안으로 붙은 글 줄 덩어리는 거리 비교 없이 그 단의 음표로 보고 버린다(흐린 그림에선 기둥이
    글 줄로 잡혀 코드 줄과 오선 사이를 메운다). 줄 간격 절반보다 얇은 덩어리는 그 전에 먼저 거른다
  - 측정(LilyPond 로 만든 코드+2절 악보, 300dpi·100dpi 캡처·JPEG·기울어진 사진·그림자+흐림): 예전 평균 약 64%
    (흐린 사진은 33%) → 약 99%. 실제 찬양 악보 사진(손글씨풍 가사 글꼴, 2절+후렴, JPEG): 약 42% → 약 69%.
    줄 구조·절 순서는 맞고 남은 오류는 손글씨풍 글자 오인식(`을`→`옹`, `믿`→`민`) — Tesseract 자체의 한계다
  - 오선 사이 띠에서 **끝에서부터** 아래 단에 더 붙은 덩어리(코드·위로 삐진 음표)를 걷어 내고,
    띠 첫 행부터 검은 첫 덩어리(오선에 붙은 덧줄 음표)도 버린다
  - **오선 없는 가사·코드 악보**(쪽 전체를 한 번에 읽는 경로): 맨 윗줄이 다른 줄보다 1.5배 넘게 크면 제목으로 보고 뺀다.
    `<verse1>`·`[Chorus]`·`후렴` 같은 구조 표시는 `_SECTION_LINE` → 절 나눔(빈 줄)이 된다(`_SECTION_BREAK`).
    괄호 안 연주 메모(`(verse로 갈땐 D/A)`, `(F# if keyup)`)는 코드나 key 가 들어 있을 때만 지운다(`(x2)` 는 남김).
    코드 줄 판별은 앞의 구조 표시(`Inter Bb F Eb`)를 떼고 보고, OCR 이 뭉갠 코드(`Bo`=B♭, `DIC`=D/C)도 줄의 60% 이상이면 코드다
  - 여러 쪽 PDF(콘티 전체)는 모든 쪽을 읽어 **한 곡으로 합친다**(사용자가 고른 방식 — 곡별로 나누지 않는다)
  - **클립보드 붙여넣기** (`sheet --clipboard`, '악보 가져오기' 옆 붙여넣기 버튼): Pillow `ImageGrab.grabclipboard()`
    라 Dart 쪽 클립보드 패키지가 필요 없다. **macOS 는 예외** — Pillow 가 부르는 osascript 가 붙여넣기 허용 창(화면에 안 뜸)에서 멈춰서, 앱(`worship_slides/ocr` `clipboardImage`)이 직접 읽어 파일 경로로 넘긴다. 진행 창엔 '취소'가 있다. 복사한 파일 경로 목록도 받는다. 없으면 `{"error": "clipboard_empty"}`.
    투명 배경 그림은 흰 바탕에 얹어서 읽는다
  - **글자 읽기는 OS 내장 OCR 이 먼저다** (`PythonBridge.extractSheetLyrics`): 오선·줄 찾기와 정리는 Python 이 하고
    (`layout_sheet` → `resolve_sheet_lines`), 잘라 낸 줄 이미지만 앱이 `worship_slides/ocr` 로 읽는다. 실제 악보 사진(손글씨풍
    가사 글꼴)에서 Tesseract 가 약 69% 에 머물러서 넣었다. 두 단계라 ppt_tool 을 두 번 부른다(`--ocr-lines` → `sheet-finish`)
    - macOS: Vision `VNRecognizeTextRequest`(정확 모드, 3번째 판 = 한국어, **macOS 13 이상**). 사전 교정은 끈다(띄엄띄엄 음절을
      엉뚱한 낱말로 바꿀 수 있어서). 좌표는 아래가 0 이라 뒤집어서 넘긴다
    - Windows: Windows.Media.Ocr 한국어 엔진(**한국어 언어 팩/OCR 기능이 깔려 있어야** 함, 영문도 같이 읽는다). C++/WinRT
      `.get()` 은 UI(STA) 스레드에서 못 기다려서 작업 스레드에서 읽고 메시지 전용 창으로 UI 스레드에 넘겨 응답한다.
      확신도를 안 줘서 1.0. `OcrEngine.MaxImageDimension` 을 넘는 그림은 못 읽으므로 Python 이 긴 변을 2500px 로 줄여 보낸다
    - OS OCR 용 줄 이미지는 흑백으로 굳히지 않는다(`binarize=False`). 굳히고 굵힌 글자는 Tesseract 용이다.
      대신 **절반으로 줄이고 흰 여백을 두른다**(`_native_line_image`) — Vision 이 글자 높이 48px·여백 없는 띄엄띄엄한 줄을
      빈 결과로 돌려줬다(콘티 PDF 한 쪽에서 12줄 중 8줄). Windows OCR 에서는 확인 못 했다
    - `isAvailable` 이 false(옛 macOS, 한국어 OCR 없는 Windows)거나 `recognize` 가 PlatformException 이면 Tesseract 로 읽는다.
      답은 앱이 켜져 있는 동안 기억한다
    - **이 경로는 이 레포의 리눅스 환경에서 실행해 보지 못했다**(Swift·C++ 는 CI 에서만 컴파일). 정확도 수치는 Tesseract 기준이다
  - Tesseract 는 LibreOffice 와 같은 **선택 시스템 의존성**이다. 없으면 그 기능만 막고 설치 안내를 띄운다
    (`TesseractMissingException` → `_showTesseractDialog`). `kor` 언어 데이터가 없으면 `eng` 로만 읽는다
  - 읽어 온 가사는 `_SheetLyricsDialog` 에서 고친 뒤 **곡 편집 다이얼로그로 넘어간다**. 그래서
    `_openSongEditor` 는 `song == null` 이 아니라 **`edited.id == null`** 로 새 곡 여부를 가린다
    (악보 초안은 song 은 있고 id 만 없다)
- **LibreOffice 는 내장하지 않고 자동 설치한다** (`LibreOfficeInstaller`, `LibreOfficeInstallDialog`):
  수백 MB 라 내장하면 업데이트 zip(덮어쓰기 방식이라 매번 통째로 받는다)이 무거워진다. 없으면 안내창의 '자동 설치'가
  Windows 는 `winget install --id TheDocumentFoundation.LibreOffice`, macOS 는 `brew install --cask libreoffice` 를 돌린다
  (Homebrew 는 `/opt/homebrew`·`/usr/local` 에서 직접 찾는다). 도구가 없으면 다운로드 페이지만 안내한다.
  성공 여부는 종료 코드가 아니라 **설치 후 `soffice` 가 실제로 있는지**로 가린다 — 찾는 경로는 `ppt_tool.py`
  `get_libreoffice_executable` 과 같아야 한다. 설치되면 하던 일을 다시 한다: 폴더 가져오기는 같은 폴더를 다시
  가져오고(이미 들어간 곡은 중복으로 건너뜀), PPT 이미지 넣기는 못 구운 파일만 다시 굽는다(뒤의 PDF 는 기다리지 않고 먼저 들어간다). 출력은 `app.log` 에 `[libreoffice]`
- **macOS LibreOffice 글꼴** (`_libreoffice_env`): macOS LibreOffice(26.8 에서 확인)는 fontconfig 로 글꼴을 찾는데 기본 설정에
  맥 글꼴 폴더가 없어 한글 글꼴을 하나도 못 쓴다 → 내장 라틴·히브리 글꼴로 그려 **한글이 통째로 빠진 PNG** 가 나왔다(PDF 엔 글자가 있다).
  soffice 를 부를 때마다 맥 글꼴 폴더(+ 앱 내장 무료 글꼴 폴더)를 적은 `~/Library/Caches/worship_slides/fontconfig/fonts.conf` 를
  `FONTCONFIG_FILE` 로 넘긴다. PowerPoint 앱 안 글꼴(`MAC_POWERPOINT_FONTS`, 맑은 고딕·굴림·Calibri — 시스템엔 없다)도 넣고, `_font_dirs`·Dart `systemFontDirs` 도 같은 폴더를 본다(macOS `RENDER_CACHE_VERSION` 7). 사용자가 이미 `FONTCONFIG_FILE` 을 정해 뒀으면 건드리지 않는다. 이 수정으로 `RENDER_CACHE_VERSION` 은 macOS 만 3(Windows 는 2 그대로)
- **외부 PPT 는 PowerPoint 가 있으면 PowerPoint 로 굽는다** (`_convert_to_pdf` → `_convert_with_powerpoint`): 파일에 심은 글꼴
  (`ppt/fonts/*.fntdata`, EOT+MTX 압축)을 LibreOffice 는 못 읽고 대체 글꼴로 그려 크기·줄바꿈이 깨진다. PowerPoint 로 PDF 를 만들고
  원본은 저장하지 않는다(우리가 연 문서만 닫고, 우리가 띄웠고 남은 문서가 없을 때만 끈다). 없거나 실패·시간 초과(180초)면 예전 LibreOffice 경로.
  **단, macOS 의 `layout`(편집 페이지 배경)은 LibreOffice 먼저, 없거나 실패하면 PowerPoint** (`_convert_to_pdf_for_layout`) — 글·표·도형은 앱이 그려서 차이가 작고 PowerPoint 허용 창에 막히지 않는다. Windows 와 `render` 는 PowerPoint 먼저.
  LibreOffice 는 전용 프로필(`<캐시>/libreoffice_profile`)로 띄운다 — 사용자가 켜 둔 LibreOffice 가 변환을 맡으면 넘긴 글꼴을 못 본다.
  시간 제한은 `_powerpoint_timeout`: 180초 + 50장·50MB 를 넘는 만큼 장마다 2초·MB 마다 1초(최대 15분). macOS 에서 파일을 여는 시간은 `_powerpoint_open_timeout`(60초 + 10MB 넘는 MB 마다 1초, 최대 160초 — 허용 창에서 멈추는 곳이라 작은 파일은 짧게)이고, 스크립트 안 시간 초과(-1712)도 시간 초과 표시를 남긴다. `layout` 은 굽기 전에 지운 도형이 쓰던 그림·동영상·차트와 숨긴 장의 도형을 사본에서 뺀다(`_drop_unused_parts` — 안 빼면 200MB PPT 를 두 번 연다).
  macOS 는 osascript(stdin 스크립트). PowerPoint 는 샌드박스라 처음 보는 폴더의 파일을 열면 '파일 액세스 부여' 창을 띄운다. 그래서 사본을
  **고정 작업 폴더** `Application Support/worship_slides/powerpoint/` 에 겹치지 않는 이름(`slides_<uuid>`)으로 두고 연다 — 처음 한 번 허용하면
  PowerPoint 가 기억한다(사본·PDF 는 끝나면 지우고 폴더는 남긴다). 허용 창이 뒤에 숨지 않게 열기 전에 PowerPoint 를 `activate` 한다.
  (`~$` 이름이면 묻지 않는다는 우회는 실제로는 안 통했다.)
  Windows 는 PowerShell COM(`Presentations.Open(path, ReadOnly, , WithWindow=False)` → `SaveAs(pdf, 32)`, 새 의존성 없음 — **실제 실행은 확인 못 했다**).
  시간 초과가 한 번 나면 하루 동안 PowerPoint 를 건너뛴다(`~/Library/Caches/worship_slides/powerpoint_timeout` 파일). PowerPoint 가 있으면 LibreOffice 없이도 .pptx 는 굽힌다.
  PowerPoint 가 있는데 실패해서 LibreOffice 로 구웠으면 `meta.json` 에 `powerpoint_failed` 를 남기고, 다음 render 때 PowerPoint 를 쓸 수 있으면(시간 초과 표시가 없으면) 같은 폴더에 다시 굽는다.
  숨긴 슬라이드를 PowerPoint 가 PDF 에 넣는지는 **미확인**이다(빠지면 쪽 수가 달라져 동영상 짝짓기가 어긋난다). 이 변경으로 `RENDER_CACHE_VERSION` 은 macOS 5·Windows 4
- **PPT 에 심은 글꼴** (`python/eot_font.py`, `_embedded_font_dir`): `ppt/fonts/*.fntdata` 는 EOT 이고 대개 MicroType Express(MTX) 압축이다.
  LibreOffice 는 못 읽어 대체 글꼴로 그리고(크기·줄바꿈이 깨짐), 심은 글꼴에 **'미리 보기/인쇄만 허용'(fsType 0x4)** 이 섞여 있으면
  macOS PowerPoint 는 문서를 편집 잠금으로 열어 'PDF 로 저장'이 비활성 — AppleScript 저장은 오류도 없이 아무것도 안 한다(그래서 `powerpoint_failed` 만 남았다).
  - 그래서 그런 pptx 는 macOS 에서 PowerPoint 를 건너뛰고(`has_restricted_embedded_fonts`) LibreOffice 로 굽되, 심은 글꼴을 TTF 로 풀어
    이번 변환 전용 폴더에 두고 fontconfig `<include>` + `<dir>` 로 넘긴다(`_libreoffice_env_with_fonts`). 같은 글꼴도 PPT 마다 일부 글자만 담겼을 수 있어 폴더는 변환마다 따로
  - MTX 풀기는 W3C 명세(https://www.w3.org/Submission/MTX/)를 순수 Python 으로 옮겼다: LZCOMP(적응 허프만 3개 + 런 렝스) → CTF(글리프 세 쌍 좌표·push 데이터·hop 코드·cvt) → TTF.
    `hdmx`·`VDMX`(힌팅 결과 캐시)·`DSIG` 는 되살리지 않고 뺀다. 첫 윤곽 값은 '점 수'가 아니라 '끝점 번호(점 수-1)'다(명세 5.7.2 — 반대로 읽으면 글리프 흐름이 어긋난다). OpenType(CFF) 글꼴은 `glyf` 가 없어 표만 다시 묶는다
  - 큰 글꼴(맑은 고딕 6MB)은 푸는 데 약 13초라 푼 TTF 는 `~/Library/Caches/worship_slides/embedded_fonts/<sha1>.ttf` 에 캐시한다. 포함 금지(fsType 0x2) 글꼴은 쓰지 않는다
  - Windows LibreOffice 는 fontconfig 를 안 쓰고 시스템 글꼴 목록만 봐서, 변환하는 동안만 HKCU 글꼴로 등록했다가 지운다(`_temporary_windows_fonts`, 이름표 `worship_slides embedded …` — 죽어서 남으면 다음 변환 때 치움. **실제 Windows 실행은 미확인**, `RENDER_CACHE_VERSION` 5). 이 변경으로 macOS `RENDER_CACHE_VERSION` 6
  - macOS PowerPoint '파일 액세스 부여' 창은 폴더를 한 번 허용해도 파일마다 다시 뜨는 일이 있다(이 Mac 에서 확인). 창에서 '선택…'으로 작업 폴더 자체를 골라야 한다
- **PPT 렌더 캐시 위치**: `~/Library/Application Support/worship_slides/ppt_slides/<해시>/`.
  Caches가 아닌 이유 — 저장한 콘티가 나중에 이미지 유실로 깨지면 안 되기 때문.
  (`.ppt`→`.pptx` 변환 캐시는 유실돼도 되므로 `~/Library/Caches/worship_slides/ppt_import_cache/`)
  굽는 방식이 바뀌면 `RENDER_CACHE_VERSION`을 올린다. 키가 달라져 다시 굽지만, 예전 폴더는
  저장된 콘티가 참조하고 있을 수 있으므로 지우지 않는다
- **폰트**: 앱은 번들 폰트(Pretendard/NanumGothic/NanumMyeongjo)를 쓰지만, 내보낸 PPTX를 PowerPoint에서
  열 때 필요하므로 `_ensure_fonts_installed`가 사용자 폰트 폴더에 복사한다.
  단, PyInstaller에는 **Pretendard만** 번들되어 있다
- **내장 무료 폰트** (`FontLibrary`): 무료(OFL) 폰트 몇 종을 `assets/fonts/free/`(라이선스 txt 포함)에
  넣어 두고 **pubspec `fonts:` 가 아니라** 첫 실행 때 `Application Support/fonts/` 로 복사해 올린다 —
  발표 창·PPTX 가 실제 파일 경로를 알아야 해서다. **사용자가 폰트를 직접 추가하는 기능은 라이선스
  책임 문제로 일부러 뺐다.** 폰트를 더 넣을 땐 OFL 등 재배포 가능한 것만, 가변(variable) 폰트는 피한다
  - family 이름은 파일의 name 테이블(name ID 1, 영어)에서 읽는다(`readFontInfo`). Windows GDI 와
    PowerPoint 가 이 이름으로 찾으므로 Flutter `loadFontFromList` 이름도 똑같이 맞춘다
  - Dart 는 style JSON 을 보낼 때(`SlidePageData.toJson`, `PythonBridge.export`) `font_files`
    `[{path, weight}]` 를 붙인다. `export_style.json` 에는 저장하지 않는다.
    macOS 는 data URI `@font-face`, Windows 는 `AddFontResourceExW(FR_PRIVATE)`,
    Python 은 사용자 폰트 폴더에 복사(+ Windows 레지스트리·`AddFontResourceW`)
- **PPTX 배경 XML 위치**: `p:bg` 는 `p:sld` 가 아니라 **`p:cSld` 의 첫 자식**이다.
  자리를 틀리면 PowerPoint 가 배경을 조용히 무시한다 (`_apply_slide_background` 참고)
- **가사 줄바꿈은 `<a:br/>`**: 한 run 의 `<a:t>` 안에 날 줄바꿈 문자를 넣으면 OOXML 상
  줄바꿈이 아니라서 뷰어마다 다르게 그려진다 (LibreOffice 는 가운데 정렬을 무시하고
  줄을 양쪽으로 벌린다). `_add_text_run` 이 줄마다 run 을 만들고 사이에 `<a:br/>` 를 넣는다.
  `<a:br>` 에도 크기·굵기·글꼴을 넣어야 줄 높이가 본문과 같아진다.
  성경 본문은 내어쓰기 때문에 원래 줄마다 문단을 만들므로 이 경로를 타지 않는다
- **좌표계 일치**: 미리보기·발표 창·PPTX가 같게 보여야 한다. 기준은 슬라이드 높이 7.5인치 = 540pt,
  `fontScale = 높이 / 540`. Swift HTML은 `calc(N / 540 * 100vh)`로 맞춘다
- **세로 위치 = 기준선 + 미세 조정**: 상단/중단/하단(`text_position`, `title_vertical_position`)은
  세 칸짜리 고정값이라 그 사이 높이를 못 맞춘다. 그래서 미세 조정 값(인치, + = 아래, ±2.0,
  0.05 단위)을 따로 둔다. 본문은 `text_offset_y`/`bible_text_offset_y`,
  제목은 `title_offset_y`/`bible_title_offset_y` 네 개가 서로 독립이다.
  - **본문 상자는 크기가 고정(0.6인치 위, 5.4인치 높이)이고 미세 조정이 그 상자를 통째로 민다.**
    높이를 건드리지 않으므로 상단/중단/하단 어느 기준을 골라도 밀어 준 만큼 똑같이 움직인다
  - **예전 "본문 상단 여백"(`text_box_top`)은 제거됐다.** 상자의 위쪽만 끌어내려 높이까지
    같이 줄이던 값이라 기준마다 효과가 달랐다 — 상자 아래쪽이 늘 6.0인치에 붙어 있어서
    **하단 기준에서는 아무 효과가 없었고, 중단 기준에서는 절반만** 움직였다. 낼 수 있던 위치
    (상단 0.3~2.2 / 중단 중심 3.15~4.10)는 모두 미세 조정 범위 안에 들어온다.
    예전 `export_style.json` 은 `migrateLegacyTopMargin()`(`export_style.dart`)이 기준선별로
    환산해 미세 조정 값에 더한다 — 상단은 그대로, 중단은 절반, 하단은 0. 콘티는 스타일을
    저장하지 않으므로 옮길 게 없다
  - 제목은 상자 높이가 0.55인치로 고정이라 기준선에 그냥 더하면 된다
    (`slide_render_view.dart`의 `titleTop`, `ppt_tool.py`의 `_add_title_textbox`,
    `presentation_channel.cpp`의 `ty`). macOS 는 제목을 `top`/`bottom` 퍼센트로
    붙이므로 `calc(1.5% ± Nvh)`로 넣는다 — **아래로 미는 값은 `top` 에는 더하고
    `bottom` 에서는 뺀다**. 가운데+중단은 `translateX`/`translateY` 가 서로를 덮으므로
    `translate()` 하나로 합쳐 쓴다
  - 계산하는 곳이 네 군데다. 하나만 고치면 미리보기와 실제 화면이 어긋난다 —
    `slide_render_view.dart`(미리보기), `MainFlutterWindow.swift`(macOS 발표),
    `presentation_channel.cpp`(Windows 발표), `ppt_tool.py`의
    `_lyrics_box_vertical_layout`·`_add_title_textbox`(PPTX).
    허용 범위(±2.0)도 네 곳이 같아야 한다
  - 키가 없는 예전 설정·콘티는 0으로 읽혀 기존 동작 그대로다

- **디자인 리본**: 폰트·색·위치 설정은 오른쪽 패널이 아니라 접이식 리본(`_DesignRibbon`)에 있다.
  메인 탭(콘티 준비/발표 보기)·파일 메뉴(가져오기·PPTX 내보내기·동기화 등)·발표 시작은 맨 위 앱 바(`_TopBar`) 한 줄에 있고
  (좁으면 가로 스크롤, 발표 시작/종료 버튼 `presentationButton` 만 스크롤 밖 오른쪽 끝에 고정), 보관함 정보(곡 수·폴더·진행률·버전)는
  맨 아래 `_StatusBar` 다. 리본은 두 탭 모두 앱 바 바로 아래 같은 자리이고(접어도 머리줄은 보인다), 머리줄(디자인 탭)과 내용을 한 카드에 담는다. 두 탭이 같이 쓰고, `_updateStyle` 이 발표 창에 현재 페이지를
  다시 보내므로 발표 중에도 바로 반영된다. 찬양/성경 리본 탭은 편집 탭에선 고른 콘티 항목,
  발표 보기에선 현재 슬라이드를 따라 자동 전환된다.
  - 탭(공통·찬양·성경)마다 기능별 하위 칩(`_RibbonGroup.label`)으로 한 묶음씩 보이고, 넘치면 가로 스크롤·좌우 이동 버튼(더 못 가는 쪽은 비활성).
    글자 크기는 슬라이더가 아니라 ±1 버튼 + 직접 입력(`_FontSizeField`). 리본은 처음에 접혀 있다
  - 리본은 `FocusTraversalGroup(descendantsAreTraversable: false)` 라 **Tab 으로 들어가지 않는다**. Tab 키로 포커스가 슬라이더에 들어가면
    발표 단축키(←/→)를 슬라이더가 가로채 슬라이드 대신 값이 바뀐다(`test/conti_tree_page_test.dart`). 예전엔 `ExcludeFocus` 였는데
    글자 크기 입력칸이 포커스를 받아야 해서 바꿨다 — 입력칸은 눌러야만 포커스를 받고 Enter·바깥 클릭이면 놓는다. 마우스 클릭은
    원래 포커스를 가져가지 않으므로 마우스 조작은 영향 없다
- **미리보기 글자 바로 고치기** (준비 화면, `SlideInlineEditor`): 큰 미리보기의 글자를 누르면 같은 자리·글꼴·크기의 입력칸이 보이는 언어 블록마다 열리고 누른 글자에 커서가 간다.
  바깥 클릭·Esc·포커스를 잃음(F5 발표 시작 등, 다른 앱에 다녀오는 건 빼고) = 저장(취소는 ⌘/Ctrl+Z), 안 바뀌었으면 아무것도 안 한다. 저장은 '페이지 편집' 창과 같은 `_applySlideEdit`(이 콘티에서만, 라이브러리 곡은 그대로). 찬양은 빈 줄을 뺀다(페이지가 나뉘지 않게).
  상자·글자 모양은 `SlideTextLayout.bodyBox`·`editStyles` — 렌더러의 글 자리를 바꾸면 같이 고친다. 성경은 절 번호가 글의 일부로 보여 고치는 동안 내어쓰기가 없다. 그림(PPT·편집 페이지)·미디어 페이지는 안 된다(편집 페이지는 '페이지 편집')
- **앱 화면 테마**: 7종(`AppThemeKind`)을 앱 바 팔레트 메뉴로 고른다(`appThemeKind`, `Application Support/ui_theme.txt` 에 enum 이름 — 예전 `light`/`dark` 값도 그대로 읽힌다).
  밝은·어두운은 원래 상수 그대로, 나머지는 `_tinted()` 로 바탕·선·강조·선택색만 바꿔 만든다. `primary` 는 흰 바탕 위 아이콘·글자로도 쓰이므로 늘 진하게 둔다.
  위젯에 색을 직접 박지 말고 `colorScheme` 을 쓴다 — 그래야 모든 테마를 따라간다.
  테마 색은 바탕·구분선·테두리(`outlineVariant`/`outline`)·탭 밑줄·포커스(`secondary`)·선택 표시(`*Container`)에만 싣는다
- **자동 넘기기** (발표 보기 오른쪽 칸 '경과 시간' 아래, `AutoAdvanceBox`): 간격(분·초, 1초 이상)·반복/한 번·시작/멈춤. 발표 중에만 시작할 수 있다.
  시간이 차면 `_autoAdvanceSlide` → `_nextSlide`(키보드 → 와 같은 길이라 관객·싱어·휴대폰이 같이 넘어간다). 다음 마감은 '지난 마감 + 간격'이라
  2번에서 5분 반복으로 시작하면 5분에 3번, 10분에 4번이다. 손으로 넘겨도 박자는 그대로(마감을 다시 잡지 않는다), 도는 중에 간격을 바꾸면 그때부터 새로 센다.
  마지막 페이지에 닿거나 발표가 끝나면(`_resetPresentationState`) 멈춘다. 타이머는 `PresenterViewState.autoAdvance` 에 있어 탭을 옮겨도 돈다. 설정은 저장하지 않는다(실행 동안만)
- **발표 보기 썸네일 줄 높이**: 현재 슬라이드와 아래 썸네일 줄 사이 막대를 끌어 바꾼다
  (`PresenterViewState.stripHeight`, 최소 80, 현재 슬라이드 쪽에 180 은 남긴다)

## 발표 모드 단축키

`praise_home_page.dart` `_handleKeyEvent`(발표 `FocusScope` 의 `onKeyEvent`) — F5 발표 시작(`_handleStartKey`, 역시 전역), →/↓/Space 다음, ←/↑ 이전, 숫자+Enter 해당 슬라이드로 점프, B 블랙아웃, Ctrl+F4 발표 종료(macOS 는 ⌃F4 를 시스템이 가져갈 수 있어 ⌘F4 도. ESC 는 번호 입력 취소만 — 잘못 눌러 꺼지는 사고 방지. macOS·Windows 발표 창도 같다).

받는 조건은 `presenterKeysActive` — 다이얼로그·메뉴가 없고 **발표 중이거나 발표 보기 탭이 보일 때**. 편집 탭에서 발표 전이면 ←/→ 만 받아 고른 콘티 항목 안에서 미리보기 페이지를 옮긴다(`_handlePreviewKey`, 처음·끝에서 멈춤, 입력칸 제외). 발표 중에도 편집 탭 화면(콘티·미리보기)을 한 번 누르면 그때부터 ←/→ 는 관객 화면이 아니라 미리보기를 옮긴다(`_preparationFocused`, 탭을 옮기면 풀림 — ↑/↓·Space·번호는 그대로 관객 화면). 찬양·말씀 추가 창이 열려 있으면 ESC 로 닫는다(`_closesResources`, 검색 칸에 커서가 있어도·발표 중에도). 나머지 키는 건드리지 않는다.
발표 전에는 앱 안의 현재 페이지만 옮긴다(썸네일 클릭과 같다). B·Ctrl+F4 는 발표 중에만. 입력칸에 커서가 있으면 글자로 둔다(Ctrl+F4 만 받는다).
**전역 핸들러로 옮기면 안 된다** — 전역 핸들러가 true 를 돌려줘도 키는 포커스 쪽으로 가서 앱 기본 Shortcuts 가 방향키로 포커스를 옮기고 Space·Enter 로 버튼을 누른다. FocusScope 의 handled 만 이걸 막는다.
그래서 전역 핸들러(`_pullFocusToPresenter`)는 처리하지 않고 포커스만 맞춘다: 발표 단축키가 눌렸는데 포커스가 스코프 밖이고 입력칸이 아니면 `requestScopeFocus` 후 바로 적용한다. 전역 핸들러가 포커스 전달보다 먼저 돌아서 같은 키가 그대로 처리된다. Tab 같은 다른 키는 건드리지 않는다.
누르고 있을 때의 반복 키는 동작 없이 삼킨다(한 번만 동작 + 포커스 안 옮겨짐).
Tab 으로 버튼에 포커스를 둔 채 Space·방향키는 페이지를 넘기고 버튼은 안 눌린다. 번호 입력이 없을 때의 Enter 는 그 버튼을 누른다.

발표 보기 탭에서 Ctrl+F(macOS ⌘F) = 곡 찾기 입력칸으로 (`_PresenterConsoleState._handleFindKey`, 전역 핸들러 —
콘솔은 IndexedStack 에 늘 살아 있으므로 `isActive` 로 탭이 보일 때만 받는다). 찾기 범위는 입력칸 옆 '제목 | 가사'
(`PresenterViewState.searchScope`). 제목은 항목 첫 페이지, 가사는 원본·보조 가사가 맞는 그 페이지로 간다.
입력칸 안 ESC 는 발표 종료가 아니라 입력칸에서 빠져나오기만 한다.
F3 = 입력된 검색어로 다음 찾기, F2 = 이전 찾기(같은 전역 핸들러, 끝에 닿으면 처음/끝으로 돈다).

발표 보기 썸네일: ⌘/Ctrl+클릭 = 하나씩 골라 담기, Shift+클릭 = 범위, Delete/Backspace = 고른 페이지 한꺼번에 삭제,
ESC = 고르기 취소, ⌘/Ctrl+C·V = 복사·붙여 넣기(`_handleEditKey`). 복사는 고른 게 없으면 현재 페이지이고, 복사한 뒤 고르기를 푼다.
붙여 넣기는 클릭(⌘/Ctrl+클릭·Shift+클릭 포함)으로 고른 페이지가 있으면 그중 가장 뒤 페이지 바로 뒤에(고르기는 풀린다, 클립보드가 비었으면 그대로), 없으면 현재 페이지 바로 뒤에 새 콘티 항목으로 들어간다. 원클릭은 더블클릭 대기(약 0.3초) 뒤에 확정되므로, 그 사이 ⌘/Ctrl+C·V·Delete 가 오면 손 뗀 썸네일을 먼저 고른 것으로 반영하고(`_flushPendingTap`) 늦게 온 탭은 버린다(`_tapConsumed`) — 같은 곡의 페이지는 곡 한 항목으로 묶고(제목·배경 유지), 자동 여백은 빼고 복사한다.
곡·PPT 중간 페이지면 그 항목을 둘로 나눠(`_splitStagingItem`) 사이에 넣는다(앞부분 끝 빈 가사 페이지는 곡에 담으면 사라지므로 빈 페이지 항목으로 뺀다).
관객 화면은 번호가 아니라 보던 슬라이드 키(`_slideInfoKey`, `uid:페이지:자동여백`)로 다시 찾는다 — 나눈 곡·옮겨 간 여백의 새 키는 `_insertItemsAfterSlide` 가 `renamed` 에 적는다(끌어 옮기기도 같다). 못 찾으면 늘어난 장 수만큼 민다.
붙여 넣기·끌어 옮기기·음성 넣기는 **자동 여백을 새로 만들지 않는다**(`_insertItemsAfterSlide`) — 앞 조각·넣은 항목끼리·뒤 항목 모두 여백 없이 잇고, 장 수는 넣은 만큼만 는다.
놓은 페이지 바로 뒤가 그 항목의 자동 여백일 때(곡·PPT 끝)만 그 여백이 넣은 것 뒤로 옮겨 간다 — 넣은 마지막 항목이 여백을 못 그리면(빈 페이지, 말씀 → 말씀) 앞 항목에 그대로 둔다. 원래 여백이 없던 자리(빈·동영상 페이지, 말씀 → 말씀)는 여백 없이 잇는다. 여백 페이지 위에서 붙여 넣으면 여백 뒤에 들어가고 그 여백은 그대로다. 콘티 끝에 넣으면 마지막 항목의 여백 없음 표시는 풀어 둔다(나중에 편집 탭에서 뒤에 담는 곡 앞엔 평소처럼 여백이 붙게).
편집 탭에서 곡을 담을 때 붙는 자동 여백은 그대로다. 항목을 빼거나 옮기면(`_removeStagingWhere`, `_onStagingReorder`) 앞 항목의 여백 없음 표시가 정리된다.
붙여 넣기·끌어 옮기기·음성 넣기로 들어간 페이지(자동 여백 제외)는 8초 동안 테두리+배지로 강조하고 그 자리로 스크롤, 머리줄에 'N~M번에 붙여 넣음'(`_flashInserted`·`_InsertFlash`). 편집 탭 콘티 목록은 같은 이름 항목에 `n/m` 을 붙인다(`sameTitleOrdinals`, 화면 계산·저장 안 함).
여백 빼기는 지운 페이지 키가 아니라 항목 uid 집합(`_noSpacerUids`, 썸네일에서 자동 여백을 지워도 여기로 간다)이고, 콘티 저장(`worship_conti_items.no_spacer`, DB version 14)·PPTX 내보내기(`no_spacer`)에도 실린다.
고른 게 없으면 Delete 는 아무것도 안 한다(띄운 페이지 보호).
**삭제는 한 번 더 묻는다**(`_deleteSlides`, 썸네일 우클릭 메뉴·Delete 키 공통 — 잘못 눌러 지우는 일이 많았다). 묻는 사이 번호가 바뀌어도 되게 슬라이드 키로 들고 있다가 다시 찾는다.
지운 뒤 ⌘/Ctrl+Z(`_handleEditKey` → `_undoLastSlideEdit` → `_undoDeleteSlides`) 또는 안내 줄의 '되돌리기'로 되살린다. ⌘/Ctrl+Z 는 끌어 옮기기·삭제 중 **더 나중에 한 것**을 되돌린다(`_undoSeq`). 되돌리기 기록(`_deleteUndo`, 최대 30번)은 그 삭제가 **새로 더한** 지운 표시·여백 없음 표시만 담아
되돌릴 때 그것만 빼므로 그 사이 다른 편집은 그대로다. 관객 화면은 보던 페이지 키로 다시 찾는다. 콘티를 불러오거나 새로 만들면 기록을 비운다.
**끌어 놓기로 페이지 옮기기** (`_moveSlides`, 썸네일 줄·모든 페이지 격자 공통 `_ThumbDragDrop`): 썸네일을 끌어 다른 썸네일의
왼쪽 절반(앞)·오른쪽 절반(뒤)에 놓는다. 골라 담은 페이지를 끌면 고른 것 전부가 간다(곡 통째로 = Shift+클릭으로 고른 뒤 끌기).
외부 PPT 중간에 찬양·말씀을 끼워 넣거나 PPT 안 순서를 바꾸는 용도다. **버리는 페이지는 없다** — PPT 중간에 놓으면 PPT 를 앞·뒤 두 항목으로
나누고 그 사이에 넣는다(붙여 넣기와 같은 `_insertItemsAfterSlide`). 옮긴 페이지는 원래 항목에서 **숨기지 않고 실제로 뺀다**
(`_takePagesOut` — 지운 표시로 숨기면 그 곡을 '수정'할 때 표시가 풀려 같은 페이지가 두 군데 생긴다).
  - 일부 페이지만 담은 항목 만들기는 `itemsFromPages` 하나다(복사·옮기기·나누기 공통, `test/move_pages_test.dart`). 곡 끝에 오는 빈 페이지는
    가사로 담으면 사라지므로 빈 페이지 항목으로 떼고 여백 없이 잇는다. 페이지 전부면 원래 항목 그대로(PPT 원본 경로 유지).
    항목을 다시 만들 때 메모·지운 표시·자동 여백 메모·'여백 없음'은 `_rebuildItem` 이 옮긴다
  - **관객 화면은 보던 페이지 그대로다**: 빼기·나누기·옮기기 단계마다 바뀐 슬라이드 키(`uid:페이지:자동여백`)를 적어 두고 그걸로 다시 찾는다.
    보던 페이지가 없어지면(옮긴 곡의 자동 여백) 옮기지 않은 앞쪽 페이지 → 뒤쪽 페이지 순. 나누기·옮기기로 새 uid 를 받은 항목은
    `_mediaGroups`(새 uid → 원래 미디어 묶음)를 이어받아 재생 중인 동영상을 처음부터 다시 틀지 않는다
  - 놓은 자리의 여백 규칙은 붙여 넣기와 같다(새 여백 없음, 항목 끝에 놓으면 원래 여백이 놓은 페이지 뒤로 간다)
  - 곡 끝 페이지를 옮겨 남은 곡이 떼어 낸 빈 페이지로 끝나면(빈 페이지 항목엔 자동 여백이 없다) 여백 자리에 빈 페이지 항목을 하나 더 둔다(`_rebuildItem`)
  - 끌 페이지는 끌기 시작할 때 번호가 아니라 내용 키(`_dragKey`)로 적어 두고 놓을 때 다시 찾는다. 그 사이 원본 PPT 를 다시 구워 못 찾으면 옮기지 않는다
  - 가장자리 자동 스크롤은 스크롤할 때마다 같은 자리의 포인터 이동을 흘려 넣는다(`GestureBinding.handlePointerEvent`) — Draggable 은 마우스가
    움직일 때만 밑의 썸네일을 다시 찾아서, 마우스를 멈춘 채 놓으면 스크롤 전 썸네일에 놓이거나 놓기가 사라졌다
  - **멈춘 끌기 풀기**: 손 뗌 신호를 놓치면(OS·창 전환) Draggable 이 끝나지 않아 끌기 그림만 마우스를 따라다니고 아무것도 안 된다.
    끄는 동안 전역 포인터 경로(`_watchDrag`)로 보다가 버튼 없는 움직임(hover)·다른 포인터 누름이 오면, 또는 ESC(`_handleEditKey`, 포커스 무관)를 누르면
    그 포인터의 `PointerCancelEvent` 를 만들어 보내 놓기 없이 취소한다(`cancelDrag`, 바인딩이 포인터를 잊었으면 라우터에 직접)
  - **옮기기 되돌리기**: ⌘/Ctrl+Z 또는 머리줄 '옮김' 표시 옆 '되돌리기'(`_undoMoveSlides`). 옮기기 직전 상태를 `_VoiceUndo` 로 잡아 두고
    옮긴 직후 상태와 지금이 같을 때만 통째로 되돌린다(그 사이 콘티를 고쳤으면 알리기만). 마지막 한 번만, 콘티를 불러오면 지운다
맨 앞 빈 페이지·자동 여백은 끌 수 없고 놓을 자리로만 쓴다. 끄는 동안 목록 가장자리에 가면 저절로 스크롤한다(`_EdgeAutoScroll`).
툴바 '새 페이지 추가' = 현재 항목 뒤에 빈 페이지를 넣고 바로 편집(`_addBlankAfterCurrentSlide`).
직접 넣은 빈 페이지 앞에도 자동 여백은 그대로 붙는다(예전엔 빈 페이지가 여백 자리를 대신해 장 수가 안 늘었다).

## 배포

- `scripts/build.sh` / `build.ps1` → `dist/worship_slides/` (앱 + `python/ppt_tool/`)
- macOS 배포본에는 Gatekeeper 해제용 `Unlock Worship Slides.command`와 안내 txt가 함께 들어간다 (서명 없음)
- `v*` 태그를 푸시하면 `.github/workflows`가 macOS/Windows zip을 만들어 Release에 올린다
- **PR 을 열면 같은 워크플로가 자동으로 돈다**(문서만 바뀐 PR 은 제외). Swift·C++ 발표 창 코드는
  여기서만 실제로 컴파일되므로 네이티브 쪽 사실상 유일한 검증 수단이다. 브랜치를 직접 빌드해
  받고 싶으면 Actions → Build Release → Run workflow 로 그 브랜치를 골라 아티팩트를 받는다
  (`ppt_tool` PyInstaller 빌드까지 CI 가 하므로 로컬 재빌드가 필요 없다)
- **배포 zip 은 `worship_slides/` 폴더를 최상위에 포함해야 한다.** 앱 내장 업데이터
  (`update_service.dart`)가 압축을 푼 뒤 그 폴더를 찾아 설치 폴더에 덮어쓴다. 폴더가 없으면
  아무것도 복사하지 못하고 조용히 재시작만 한다. Windows 는 `Compress-Archive -Path dist/worship_slides`
  (뒤에 `\*` 를 붙이면 내용물만 담긴다), macOS 는 `ditto --keepParent`
- **Windows 업데이터** (`_applyWindows`): **PowerShell 을 쓰지 않고 앱이 직접 덮어쓴다.** 예전엔 숨은
  PowerShell(.ps1, `-ExecutionPolicy Bypass -WindowStyle Hidden`)에 맡겼는데 실제 PC 에서 스크립트가 한 줄도 안 돌았다
  (로그조차 안 생김 — 백신이 이 조합을 막는 것으로 본다). 지금은 `tar.exe`(Win10 1803+ 기본)로 풀고,
  실행 중이라 잠긴 exe·dll·app.so 는 **덮어쓸 순 없어도 이름은 바꿀 수 있어서** `.old` 로 비켜 둔 뒤 새 파일을 넣고
  (`applyUpdateFiles`), 새 exe 를 띄우고 종료한다. `.old` 는 다음 시작 때 `cleanupWindowsLeftovers`(main.dart)가 지운다.
  과정은 `app.log` 에 `[update]` 로 남는다. **업데이트를 실행하는 건 깔려 있는 옛 버전의 코드**라서,
  고친 업데이터는 한 번 수동으로 덮어써 설치해야 그다음 업데이트부터 쓰인다
- 업데이트는 폴더를 지우지 않고 **덮어쓰기**다. 실행 파일 옆 `worship_slides.db` 가 살아남아야 하기 때문.
  수동으로 새 빌드를 받아 갈아끼울 때도 폴더째 교체하지 말고 덮어써야 곡·콘티가 유지된다
- 앱은 시작 시 `yjchae/worship_slide`(이 레포)의 최신 릴리즈를 확인해 업데이트 배너를 띄운다.
  v1.1.14 까지는 별도 공개 레포 `yjchae/make_ppt-releases` 를 봤다(당시 이 레포가 private).
  그 버전들은 여전히 그쪽만 보므로, 옮긴 뒤 첫 릴리즈 zip 은 `make_ppt-releases` 에도 한 번 올려야 옛 설치본이 넘어온다
  **릴리즈 태그와 `pubspec.yaml`의 version이 같아야 한다**

## 의존성

- Dart: `file_picker`, `sqflite_common_ffi`, `path`, `path_provider`, `package_info_plus`, `http`, `qr_flutter`, `cupertino_icons`
- Windows 네이티브: NuGet `Microsoft.Web.WebView2`(CMake FetchContent, 미디어 레이어)
- Python: `python-pptx`, `pymupdf`, `pyinstaller`, `pillow`(악보 오선 찾기)
- 시스템: LibreOffice(`soffice`) — `.ppt` 임포트와 PPT 이미지 렌더에 필요 (없으면 해당 기능만 비활성)
- 시스템: Tesseract OCR — 악보 가사 추출에 필요. 한국어는 `kor` 언어 데이터까지 (없으면 해당 기능만 비활성)
- 시스템: `cloudflared` — 휴대폰 화면 바깥 망 주소 (선택). OS OCR(macOS Vision·Windows.Media.Ocr)이 Tesseract 보다 먼저
- 라이선스 목록은 `THIRD_PARTY_NOTICES.md`. **의존성·글꼴을 더하면 거기도 적는다** (PyMuPDF 는 AGPL-3.0)

## 기타

- `make_ppt_guide.py`, `make_user_guide.py` — 사용자 가이드 pptx/docx 생성 스크립트 (앱과 무관)
- `docs/` — GitHub Pages 홈(`index.md`)·개인정보처리방침(`privacy.md`, OAuth 동의 화면 게시용)·사용 설명서·동기화 키 안내
- `scripts/make_sync_key.py` — 동기화 접속 키 만들기 (관리자용)
- `AGENTS.md` — 이 파일을 가리키는 포인터
