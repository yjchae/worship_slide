# QA 1차: PPT 특수 모양(말풍선 등) 요소 가져오기

작성: 팀장 · 2026-12-13 · 대상: 1차 구현(plan.md 3절 '1차'). 이 환경 = 리눅스, Flutter 3.50.3(테스트용으로 설치), LibreOffice 24.2.

## 수용 기준 (plan.md 7절)

| 기준 | 결과 | 근거 |
|---|---|---|
| 말풍선 3종·구름 말풍선·구름·별 → `geom` 요소, 배경에서 지워짐, 원본과 외곽선이 겹침 | 통과 | `python/test_pptx_layout.py` `check_geom`·`check_geom_baked`(LibreOffice 굽기 포함), `screens/phase1-compare.png`(위 = LibreOffice 원본, 아래 = 가져온 요소를 앱이 구운 것). 시제품 PPT 6개 도형이 예전엔 모두 배경, 이제 모두 `geom` |
| 더블클릭·Enter 로 정의의 글 영역 안에서 고침 | 통과 | `test/page_geom_test.dart` '편집 창' · '글 영역 약 71%' |
| 편집 중과 굽기의 줄바꿈이 같음 | 통과(같은 경로) | 특수 모양도 같은 `_text`(편집기/`PageTextBlock`)를 글 영역 크기 안에 둔다 — 기존 `page_text_layout_test` 그대로 통과. 말풍선 전용 1px 비교는 따로 안 넣었다 |
| 꼬리가 상자 밖으로 나가도 안 잘림 | 통과 | `page_geom_test` 굽기 픽셀(상자 아래 꼬리 칠해짐) |
| 크기를 바꾸면 다시 계산, 둥근 모서리 안 늘어남 | 통과(엔진) | 정의가 크기마다 다시 계산된다(`shape_geometry_test` 늘인 구름). 편집 창 손잡이 끌기 테스트는 없음 |
| 채우기·테두리·두께·투명도·세로 맞춤·글자 서식 | 통과(경로 공유) | 같은 `PageShapeElement`·`applyShapeFormat` — `page_geom_test` '서식 적용 뒤에도 모양 남음' |
| 옛 JSON 그대로, `geom` 보존 | 통과 | 기존 테스트 전부 통과, `geom` 왕복·모르는 프리셋·깨진 geom 보존 테스트 |
| 회전·그라데이션 말풍선은 배경 + 까닭 | 통과 | `check_geom`: `dropped == {rotated, fill, geometry}` |
| 정의에 없는 프리셋 → 배경 | 통과 | `check_geom` `futureShape` → `geometry` |

## 실행한 테스트

- `flutter test test/shape_geometry_test.dart test/page_geom_test.dart` — 16개 통과
- 편집 페이지 관련 10개 파일(page_shape·page_editor·page_image·page_text_layout·ppt_layout_import·page_template·page_anim·page_rich_text + 위 둘) — 130개 통과
- 전체 `flutter test` — 926개 중 925개 통과. 실패 1개 `update_script_test`('새 파일을 못 넣으면 되돌린다')는 **변경을 빼고 돌려도 똑같이 실패** — 이 환경이 root 라 권한 오류를 흉내 낼 수 없어서다(이번 변경과 무관)
- `python3 python/test_pptx_layout.py` — 두 번 굽기 포함 통과
- `flutter analyze` — 새 경고 없음(사용 중단 안내 92건은 테스트용 Flutter 3.50 이 기존 코드에 내는 것)

## QA 검토(qa-review.md) 항목 처리

| # | 처리 |
|---|---|
| 1 꼬리 누름 판정 | 상자 기준 그대로(1차 수용) |
| 2 flip | 경로·글 영역만 뒤집기 — 엔진·굽기 픽셀 테스트 |
| 3 옛 앱 왕복 | `geom` = 새 type → 지금 배포판은 `PageUnknownElement` 로 보존. 옛 앱에서 '완료'하면 PNG 에서 사라짐 — 릴리즈 노트에 적을 것 |
| 4 페이지 틀 | 요소 JSON 그대로라 같은 경로. 전용 테스트는 없음 |
| 5 클릭 단계 | 요소가 되면 `appear` 가 붙는 기존 경로(요소 공통) |
| 6 그룹 안 말풍선 | 그룹의 다른 자식이 다 바뀌면 그룹째 요소(`check_geom` 슬라이드 2). 다른 자식이 회전이면 여전히 그룹째 배경 |
| 9 성능 | 결과 캐시(256개). 실제 끌기 체감은 미확인 |
| 10 라이선스 | **미해결** — 아래 |

## 미확인 / 남은 일

- **정의 파일 재배포 조건(D1)**: Ecma 사이트가 이 환경 네트워크에서 막혀 원문을 못 읽었다. `assets/shapes/preset_shapes.json` 을 레포에 넣을지 사용자 결정이 필요하다. 넣으면 `THIRD_PARTY_NOTICES.md` 에 Ecma 저작권 표시를 적는다.
- 실제 PowerPoint 로 구운 원본과의 비교, 실제 교회 견본(C: 말풍선 16개)으로 다시 세기 — 사용자 PC.
- macOS·Windows 실제 앱 실행(이 환경은 리눅스 테스트만).
- 경로 채우기 lighten·darken 근사 비율.
