# 기술(프론트): 특수 모양 요소 — Dart/Flutter

작성: 프론트(팀장 겸) · 2026-12-13 · 기획 `plan.md`. macOS Swift·Windows C++·휴대폰 HTML **변경 없음**(편집 페이지는 구운 PNG 로만 나간다).

## 1. 새 파일

### `lib/src/features/praise/domain/shape_geometry.dart` — 수식 엔진

- `PresetShapes` : `assets/shapes/preset_shapes.json` 을 한 번 읽어 둔다(`ensureLoaded()` — 앱 시작(`main.dart`) 때, 테스트는 파일에서). 읽기 전에 그리면 상자만(아래 3절).
- `ShapeGeometryDef`(av·gd·rect·paths) — 프리셋이든 custGeom 이든 같은 모양.
- `ShapeOutline evaluate(ShapeGeometryDef def, Size size, Map<String, int> adj)` → `List<Path>`(채우기용·선용 구분) + `Rect textRect`.
  - 수식 연산 17개: `val */ +- +/ ?: abs at2 cat2 sat2 cos sin tan max min mod pin sqrt`, 각도 단위 60000 = 1°.
  - 내장 이름: `w h l t r b hc vc wd2…wd32 hd2…hd32 ss ls ssd2…ssd32 cd2 cd4 cd8 3cd4 3cd8 5cd8 7cd8`(시제품 목록 그대로).
  - 경로: 각 path 의 `w`·`h`(0 = 도형 크기)로 늘인다. **`arcTo` 는 경로 좌표계 반지름(wR, hR)으로 보이는 각도 → 매개변수 각을 바꾼 뒤 늘인다**(시제품에서 찾은 함정, `plan.md` 2절). Flutter 는 `Path.arcTo` 대신 점을 찍거나 `addArc` 를 각 변환과 함께 쓴다.
  - `fill: none` 경로는 채우지 않고, `stroke: false` 경로는 선을 안 긋는다. `lighten`·`darken` 등은 1차에서 채우기 색을 섞어 근사(lighten = 흰색 40%, darken = 검정 40% — 어림값, 미확인).
  - 결과를 `(def 정체, adj, size)` 로 캐시한다 — 구름은 명령이 수백 개라 그릴 때마다 다시 계산하지 않게.
- 순수 함수라 테스트하기 쉽다(위젯 없음).

### `scripts/make_preset_shapes.py`, `assets/shapes/preset_shapes.json`

`tech-backend.md` 1절. `pubspec.yaml` `assets:` 에 더한다.

## 2. 요소 모델 `domain/page_element.dart`

- `PageShapeElement` 에 `final PageGeometry? geometry;` 를 더한다(새 클래스를 만들지 않는다 — `is PageShapeElement` 로 도형을 세는 곳(편집 창 7곳·리본 7곳·콘티 목록 둘째 줄·틀 목록)이 저절로 따라온다).
  - `PageGeometry` = `{preset: String, adj: Map<String,int>}` 또는 `{custom: ShapeGeometryDef}`.
  - `geometry != null` 이면 `kind` 는 `rect` 로 두고 쓰지 않는다. `holdsText` = true. `radius` 는 저장하지 않는다.
- `fromJson`: type `geom` → `PageShapeElement(kind: rect, geometry: …)`. **`preset` 이 정의에 없거나 `geom` 이 깨졌으면 `PageUnknownElement` 로 JSON 그대로 보존**(미래 판 도형이 이 판에서 사라지지 않게).
- `toJson`: `geometry != null` 이면 type `geom` + `geom` 칸(`tech-backend.md` 2절 키 순서), `shape`·`radius` 는 안 쓴다.
- `copyWith`·복제·`applyShapeFormat`·`applyBoxFormat` 가 `geometry` 를 잃지 않게(copyWith 에 칸 추가). 지금 `copyWith(kind:)` 로 모양을 바꾸는 길은 없다.
- `fitRect` = `clampRect`(선이 아니므로).
- 굽기 캐시 키는 요소 JSON 이라 저절로 달라진다. 옛 요소는 안 바뀌므로 `_renderVersion` 은 그대로.

## 3. 그리기 `presentation/page_canvas.dart`

| 곳 | 바꿈 |
|---|---|
| `_shape` 의 `Stack` | `clipBehavior: Clip.none` — 꼬리가 상자 밖으로 나가도 그린다(바깥 캔버스 `Stack` 은 슬라이드 경계에서 자른다) |
| `_shape` 글 자리 | `geometry != null` 이면 `Padding(symmetric 7.2·3.6pt)` 대신 `Positioned.fromRect(outline.textRect)` 안에 같은 안쪽 여백 + `_text(e)`. flip 이면 글 영역 위치만 뒤집고 글자는 안 뒤집는다(PowerPoint 와 같음) |
| `PageShapePainter.paint` | `geometry != null` 이면 `ShapeGeometry.evaluate` 경로: 채우기 → 선, 선은 **경로 가운데 기준**(`plan.md` D6), flip 은 `canvas.scale(-1,1)` 등으로 경로만. 정의를 아직 못 읽었으면 상자 테두리만(굽기 전에 `ensureLoaded` 를 기다리므로 PNG 엔 안 나온다) |
| `PageComposer.compose` | 굽기 전 `PresetShapes.ensureLoaded()` (글꼴 올리기와 같은 자리) |

## 4. 편집 창

| 파일 | 바꿈 |
|---|---|
| `page_editor_ribbon.dart` `PageFormatRow` 도형 서식 | 특수 모양이 하나라도 고르면 '둥글기'(있다면) 숨김. 채우기·투명도·테두리·두께·세로 맞춤·글자 서식은 그대로 |
| `page_editor_dialog.dart` | 고르기·손잡이·누름 판정은 상자 기준 그대로(꼬리 부분 누름은 2차). 크기 손잡이 Shift = 비율 고정(도형 규칙 그대로). 편집 중 글 영역: `_editingFrame`(바깥 6px 띠로 옮기기)이 **상자** 기준인지 글 영역 기준인지 확인 — 글 영역 밖 상자 안을 끌면 옮기기가 자연스럽다 |
| 넘침 경고 `measurePageText` | 높이 기준을 글 영역(`textRect`)으로 |
| 리본 '도형 ▾' | 1차 변경 없음(2차에 말풍선 항목) |

## 5. 그 밖

- `pageAutoName`·`page_to_free.dart`: 도형과 같다(글 가진 요소).
- 콘티 목록 둘째 줄·틀 목록 도형 수: `is PageShapeElement` 라 저절로 센다.
- PPT 가져오기 결과 창 `PptLayoutResultDialog`: 변경 없음(까닭 수가 준다).

## 6. 테스트

| 파일 | 내용 |
|---|---|
| `test/shape_geometry_test.dart` (새) | 188종 모두 `evaluate` 가 예외 없이 끝난다 · `wedgeEllipseCallout`(adj1 −40000, adj2 80000, 400×250)의 꼬리 끝 = (0.1w, 1.3h) · 글 영역 폭 비율 ≈ 0.707 · `cloud` 글 영역 ≈ 0.65 · 같은 입력이면 캐시에서 같은 객체 · custGeom 삼각형 |
| `test/page_shape_test.dart` (더함) | `geom` JSON 왕복(키 순서 포함) · 모르는 preset → `PageUnknownElement` 로 원본 JSON 보존 · copyWith·서식 적용 뒤 `geometry` 유지 · 굽기 픽셀: 말풍선 꼬리(상자 밖) 픽셀이 칠해진다 |
| `test/page_text_layout_test.dart` (더함) | 말풍선 편집기와 굽기 줄 배치가 1px 안 |
| `test/page_editor_test.dart` (더함) | 말풍선 더블클릭 → 편집 들어감, 리본 채우기 바꾸기 |
| `test/ppt_layout_import_test.dart` (더함) | 계약 JSON 의 `geom` 요소 → 편집 페이지 요소 |

## 7. 미확인

- 구름(명령 수백 개)을 캔버스에서 끌 때 성능 — 캐시로 충분할 것으로 보나 재 봐야 한다.
- `lighten`·`darken` 근사 비율.
