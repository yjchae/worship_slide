# 2차 프론트 기술 문서 (Dart/Flutter)

네이티브(macOS Swift·Windows C++)·휴대폰 HTML 은 **바뀌지 않는다** — 편집 페이지는 구운 PNG 로만 나가고, 2차는 편집 창 안 동작뿐이다.

## 1. 엔진: 손잡이 정의 읽기·자리 계산·값 풀기 — `domain/shape_geometry.dart`

### 정의 JSON 에 `ah`(손잡이) 칸 — 백엔드 문서 §1 형식
```dart
class ShapeHandleDef {            // 새 클래스
  final String x, y;              // 손잡이 자리 = 수식 이름(또는 숫자 글자)
  final String? adjX, adjY;       // 가로·세로로 바꾸는 조절값 이름(null = 그 방향 고정)
  final double minX, maxX, minY, maxY; // 조절값 범위(조절값 단위)
}
```
- `ShapeGeometryDef` 에 `final List<ShapeHandleDef> handles` 추가. `fromJson` 은 `ah` 가 없거나 틀리면 빈 목록(모양은 그대로 쓰게 — 손잡이 하나 틀렸다고 도형이 안 보이면 안 된다).
- `ShapeOutline` 에 `final List<Offset> handlePoints` 추가 — `evaluateShape` 가 수식을 다 돈 뒤 `ah` 의 x·y 를 읽어 뒤집기(`place`)까지 적용한 점. 캐시 키는 지금 그대로(adj·크기·flip) — 같은 결과에 점이 붙을 뿐.

### 값 거꾸로 풀기 (드래그 자리 → 조절값)
```dart
/// 손잡이 [index] 를 상자 좌표 [target] 으로 옮기는 조절값(바뀐 것만). 범위로 묶는다.
Map<String, double> solveHandle(ShapeGeometryDef def, Size size, Map<String, double> adj,
    int index, Offset target, {bool flipH = false, bool flipV = false});
```
- 방향마다 1차원으로 푼다: `adjX` 를 바꿔 손잡이 x 가 `target.dx` 가 되게, `adjY` 로 y. 직접 쓴 11종은 손잡이 한 축이 조절값 하나에 **단조**로 걸리므로, 범위 양 끝에서 계산한 두 점으로 할선법(secant) → 최대 8번 + 이분법 보호. 범위 밖이면 가까운 끝.
  - 할선법을 쓰는 이유: 수식마다 역함수를 따로 쓰지 않고 정의 하나로 끝낸다(새 모양을 더해도 엔진은 그대로).
  - 뒤집기는 `evaluateShape(flipH:, flipV:)` 결과로 풀므로 따로 처리하지 않는다.
- 결과는 정수로 반올림(PPT 와 같은 정수 조절값, JSON 깔끔). 오차는 상자 1px 의 1/1000 쯤이라 안 보인다(미확인 — 단위 테스트로 고정).
- 끄는 동안 매 프레임 부른다. 계산 한 번 = 수식 수십 개 × 최대 ~10번이라 가볍다고 보지만 **실측 미확인**. 끄는 동안은 결과 캐시를 늘 빗나가 256 칸을 밀어낸다 → 손잡이 계산용 평가는 `cache: false` 인자로 캐시에 안 넣는다.

## 2. 요소: 조절값 바꾸기 — `domain/page_element.dart`

- `PageGeometry.withAdj(Map<String, double> changed)` — `raw['adj']` 에 합쳐 새 `PageGeometry`(나머지 키·모르는 키 그대로). 값이 정의 기본값과 같아도 지우지 않는다(단순하게).
- `PageShapeElement.copyWith(geometry:)` 는 1차에 이미 있다.
- `PageGeometry.handles` → `def?.handles ?? const []` (custom 은 빈 목록 — 2차 범위 밖).

## 3. 편집 창 — `presentation/page_editor_dialog.dart`

### 3-1 노란 손잡이 `_adjustHandles(cs, e, size)` (새 함수, `_lineHandles` 옆)
- 조건: `selected is PageShapeElement && selected.geometry?.handles.isNotEmpty == true && _selection.length == 1 && _editingId == null`.
  `build` 의 손잡이 줄(지금 `_lineHandles` / `_handles` 분기) 뒤에 **더해서** 쌓는다 — 크기 손잡이 위에 오게(겹치면 노란 쪽이 잡힘, plan §7).
- 자리: `outline.handlePoints[i]` + 요소 상자 왼쪽 위(px). 표시 = 11px 노란 마름모(`Color(0xFFFFC000)`, 1px 진한 테두리), 누름 칸 20px(`_lineHandles` 와 같은 값). `Semantics(label: '조절 손잡이 N')`, 키 `page-adjust-$i`.
- 끌기: `onPanStart` → `_history.record(_elements)`, 시작 adj·상자 저장. `onPanUpdate` → 누적 이동을 상자 좌표로 바꿔 `solveHandle` → `_replace(e.copyWith(geometry: geom.withAdj(changed)), record: false)`. `onPanEnd` → 정리. (`_lineHandles` 와 같은 틀.)
- **E3 슬라이드 안 묶기**: 목표점을 먼저 슬라이드(0..size)로 자른 뒤 상자 좌표로 바꾼다. 그래서 별·둥글기처럼 상자 안 손잡이엔 영향이 없다.
- 커서 `SystemMouseCursors.precise`.

### 3-2 꼬리 누름 판정
- 지금 덮개는 `Positioned.fromRect(px(e.rect))` + `HitTestBehavior.opaque`. 특수 모양이면:
  - 덮개 자리 = 상자 ∪ 외곽선 경로 범위(`ShapeOutline.paths` 를 합친 곡선 범위, 슬라이드로 자름).
  - `GestureDetector.behavior = deferToChild` + 자식 `CustomPaint(painter: _GeomHitPainter(boxInOverlay, outlinePaths))` — `hitTest` = 상자 안 **또는** 경로 `contains`. 선(`_LineHitPainter`)과 같은 방식.
  - 덮개가 넓어져도 꼬리 밖 투명한 곳은 false 라 아래 요소가 눌린다(수용 기준).
- 고르기 테두리(`_handles` 의 상자)·크기 손잡이·`pageElementsInRange`·`alignPageElements`·`PageRectFields` 는 **상자 그대로**(plan §2).
- 곡선 범위: `Path.getBounds` 는 베지어 조절점을 넣어 크다(1차 구름 테스트에서 확인) → 넓은 덮개도 hit painter 가 막으니 정확할 필요는 없다. `getBounds` 그대로 써도 된다.

### 3-3 새로 넣기
- `newShape(elements, selectedId, kind)` 는 그대로 두고 `newGeomShape(elements, selectedId, String preset)` 추가 — 같은 서식 이어받기 규칙(면 도형끼리), 크기는 E5(말풍선 `Rect.fromLTWH(0.35, 0.375, 0.3, 0.25)`, 그 밖은 지금 정사각형), `geometry: PageGeometry.fromJson({'preset': preset})`.
- `_addGeom(String preset)`: `_commit` → `_select` → 말풍선·구름이면 `_startEdit(selectAll: true)`(새 글 상자와 같게). 별은 편집으로 안 들어간다.

## 4. 리본 — `presentation/page_editor_ribbon.dart`

- `PageInsertRow` 에 `onAddGeom: ValueChanged<String>` 추가.
- '도형 ▾' 메뉴: 지금 `_menuButton<PageShapeKind>` 는 아이콘(`IconData`)만 받는다 → 메뉴를 `_ShapeMenuButton`(새 위젯, `MenuAnchor`)로 바꿔 항목 = `sealed class PageShapeChoice { Basic(kind) | Preset(name) }`.
  - 구역 머리줄 '기본 도형' / '말풍선' / '구름·별'(작은 회색 글씨, 누를 수 없음), 구역 사이 `Divider`.
  - 특수 모양 항목 앞 그림 = `ShapeThumb(preset)` — 20×20 `CustomPaint` 로 `evaluateShape` 외곽선을 `onSurfaceVariant` 선으로. 말풍선은 상자를 작게 잡아 꼬리가 칸 안에 들게(상자 14×10 + 꼬리).
  - 이름은 `PageGeometry.presetLabels`(1차) — 별은 '별 5각' 처럼 꼭짓점 수를 붙이게 표를 고친다(지금 모두 '별').
  - 정의를 못 읽었으면(`PresetShapes.isLoaded` 이고 이름이 없음) 그 항목은 숨긴다.

## 5. 테스트

| 파일 | 내용 |
|---|---|
| `test/shape_geometry_test.dart` | `ah` 파싱(없음·틀림 = 빈 목록), `handlePoints` = 꼬리 끝(뒤집기 포함), `solveHandle` 왕복(adj → 점 → adj, 11종 손잡이 모두, 오차 ≤ 1), 범위 밖 목표 → 끝값 |
| `test/page_geom_test.dart` | `withAdj` 가 모르는 키 보존, 노란 손잡이: 하나만 고르면 보이고 여럿·편집 중엔 없음, 끌기 → 꼬리 끝이 놓은 자리(1px) + `geom.adj` 저장 + ⌘Z 한 번에 복원, 슬라이드 밖으로 끌면 가장자리 |
| 〃 | 꼬리 누름: 다른 요소를 고른 채 꼬리 안 점 누르기 → 말풍선 골라짐, 덮개 안 꼬리 밖 점 → 아래 요소가 골라짐 |
| `test/page_shape_test.dart` | 메뉴: 구역 머리줄 3개·항목 16개, '타원 말풍선' → `type geom`·편집 시작·크기 E5, 별 → 편집 안 함, 서식 이어받기 |

## 6. 바뀌지 않는 것 (확인용)

`PageCanvas`·`PageShapePainter`·`PageComposer`(굽기), 렌더러 네 곳, 싱어·휴대폰·OBS, `.wsconti`·클라우드·페이지 틀 형식, 클릭 단계.
