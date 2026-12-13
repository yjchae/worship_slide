# 기술(백엔드): 특수 모양 가져오기 — Python·데이터

작성: 백엔드(팀장 겸) · 2026-12-13 · 기획 `plan.md`. DB 스키마·동기화·`.wsconti` 변경 **없음**(요소 JSON 이 배경 JSON `page_elements` 안에 하나 더 늘 뿐).

## 1. 프리셋 정의 데이터 (`plan.md` D1)

- `scripts/make_preset_shapes.py <presetShapeDefinitions.xml>` → `assets/shapes/preset_shapes.json`. 한 번 돌려 결과를 커밋(원본 XML 은 레포에 안 둔다).
- JSON 모양(앱·Python 이 같이 읽는다):

```jsonc
{
  "wedgeEllipseCallout": {
    "av": [["adj1", "val -20833"], ["adj2", "val 62500"]],     // 기본 조절값(순서 유지)
    "gd": [["dxPos", "*/ w adj1 100000"], ...],                  // 수식(순서대로 계산)
    "rect": ["il", "it", "ir", "ib"],                            // 글 영역(없으면 ["l","t","r","b"])
    "paths": [{
      "w": 0, "h": 0,               // 경로 좌표계(0 = 도형 크기)
      "fill": "norm",               // norm | none | lighten | lightenLess | darken | darkenLess
      "stroke": true,
      "cmds": [["M", "xPos", "yPos"], ["L", "x1", "y1"],
               ["A", "wd2", "hd2", "stAng1", "swAng"],          // arcTo wR hR stAng swAng
               ["Q", x1, y1, x2, y2], ["C", x1, y1, x2, y2, x3, y3], ["Z"]]
    }],
    "ah": [...]                      // 조절 손잡이(2차용, 1차는 읽기만)
  }
}
```
- 크기 어림: 원본 XML 약 290KB(시제품이 받은 사본). JSON 은 비슷하거나 조금 작다 — 미확인.
- `custGeom` 도 같은 모양(`av`·`gd`·`rect`·`paths`)이므로 Python 이 요소 JSON 에 그대로 넣는다.

## 2. 요소 JSON (`plan.md` D2 — type `geom`)

`PageShapeElement.toJson` 키에 `geom` 하나를 더하고 type 만 다르다. `shape`·`radius` 는 쓰지 않는다.

```jsonc
{
  "type": "geom", "id": "…", "rect": [x, y, w, h],
  "geom": {"preset": "wedgeEllipseCallout", "adj": {"adj1": -40000, "adj2": 80000}},
  //   또는 {"custom": {"av": […], "gd": […], "rect": […], "paths": […]}}
  "fill": "#EEEEEE", "fill_alpha": 1, "stroke": "#000000", "stroke_width": 1.0,
  "flip_h": false, "flip_v": false,
  "text": "…", "font_size": 20, "color": "#000000", "bold": false, "align": "center", "font_family": "…",
  "rich": "…", "valign": "middle",
  "appear": 1, "disappear": 3          // 있을 때만(지금 규칙)
}
```
- `adj` 는 원본 `avLst` 에 **있는 것만**(나머지는 정의 기본값). 값은 정수(`val N` 의 N).
- `rect` = PPT 도형 상자(`xfrm`). 꼬리가 상자 밖으로 나가도 상자는 그대로(PowerPoint 와 같다).

## 3. `python/pptx_layout.py` 변경

| 곳 | 지금 | 바꿈 |
|---|---|---|
| 모듈 머리 | `_SHAPES` 3종 | `_PRESETS = 프리셋 이름 집합` — `assets/shapes/preset_shapes.json` 을 읽는다(PyInstaller 에 같이 싣거나, 이름만 `python/preset_names.txt` 로 따로 — **구현 때 결정**, 테스트가 JSON 과 이름 목록이 같은지 본다) |
| `_convert_sp` 채우기/선 있는 도형 | `prst not in _SHAPES` → `_Drop("geometry")` | `_SHAPES` 면 지금 그대로. 아니고 `prst in _PRESETS` 이거나 `custGeom` 이면 `_geom_json(...)`. 그 밖은 `geometry` |
| `_convert_sp` 회전 | `rotated` | 그대로(회전된 말풍선은 배경) |
| 연결선(`cxnSp`·`_LINE_GEOMS` 밖) | `geometry` | 그대로(꺾은·곡선 연결선은 이번 범위 밖) |
| 새 `_geom_json` | — | `_shape_json` 과 같은 키 + `geom`. 글은 `_text_fields`, 세로 맞춤 `valign`(도형 기본 middle 아님 — 지금 `_VALIGN` 규칙 그대로, 프리셋 bodyPr 기본은 top) |
| 새 `_custom_geom(el)` | — | `a:custGeom` 의 `avLst`·`gdLst`·`rect`·`pathLst` → 1절 JSON. 경로 명령 `moveTo/lnTo/arcTo/quadBezTo/cubicBezTo/close`, 점 값은 숫자나 수식 이름 그대로(문자열) |
| 채우기·선 | `_resolve_fill`·`_resolve_line` | 그대로(그라데이션·점선이면 지금처럼 배경) |
| 그룹 | 자식 하나라도 실패 → 그룹 배경 | 그대로. 말풍선이 자식이면 이제 성공하므로 그룹 전체가 요소가 되는 경우가 는다 |
| `covered` | 배경 도형이 덮는 그림·도형 | 그대로. `_item_bbox` 는 상자 기준이라 **상자 밖 꼬리가 덮는 것은 못 본다**(QA 참고, 드물다고 본다) |
| `effects_lost` | 도형 효과 셈 | 그대로(말풍선 그림자는 빠짐으로 셈) |

`_shape_json` 의 `valign` 기본값 차이: 지금 도형은 PPT 에 anchor 가 없으면 `top` 이 된다(`_VALIGN.get(..., "top")`). 특수 모양도 같게 둔다 — PowerPoint 도형의 기본 anchor 는 테마·도형마다 달라 실제 견본에서 확인 필요(미확인).

## 4. self-check (`python/test_pptx_layout.py` 에 더함)

- python-pptx 로 만든 말풍선 3종·구름 말풍선·별·custGeom(삼각형 경로) → 요소 type `geom`, `geom.preset` 이름·`adj` 값·글이 맞다.
- 회전된 말풍선 → `dropped.rotated`, 그라데이션 말풍선 → `dropped.fill`.
- 정의에 없는 프리셋 이름(가짜 `prst="futureShape"`) → `dropped.geometry`.
- 말풍선이 든 그룹 → 그룹 전체 요소.
- 사진 위 말풍선 → 이제 `covered` 아님(사진·말풍선 둘 다 요소, 순서 유지).
- 배경 굽기(LibreOffice 있을 때만): 요소가 된 말풍선이 배경 PNG 에서 지워졌다.

## 5. 계약 문서

`planning/ppt-style-editor/shapes-contract.md` 에 `geom` 요소 절을 더한다(앱이 `PageElement.listFromJson` 으로 그대로 읽는다는 계약 유지).

## 6. 미확인

- 정의 파일 재배포 조건(D1).
- PyInstaller 산출물에 JSON 을 싣는 방법 — 이름 목록만 필요하면 작은 텍스트로 충분.
- 실제 PowerPoint 파일의 말풍선 `avLst`·기본 anchor — 견본 C 로 확인.
