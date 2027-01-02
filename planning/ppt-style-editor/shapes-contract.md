# `ppt_tool layout` 출력 계약 (3단계 PPTX → 편집 페이지)

작성: 백엔드 · 2026-11-24 · 구현 `python/pptx_layout.py`(+ `ppt_tool.py` `layout_presentation`), self-check `python/test_pptx_layout.py`.
요소 JSON 은 `lib/src/features/praise/domain/page_element.dart` 의 `toJson` 과 같은 키라 **`PageElement.listFromJson(slide['elements'])` 로 그대로 읽는다.**

## 부르기

```
ppt_tool layout <pptx|ppt 경로> <작업 폴더>
```

- 이름은 plan·QA(M9)·design 수용 기준을 따라 `layout`(백엔드 문서 초안의 `shapes` 는 버림).
- `<작업 폴더>` 는 앱이 만든 빈 임시 폴더를 준다. 꺼낸 그림·배경 PNG 가 여기 생긴다 — 앱이 `page_images/` 로 **복사한 뒤** 폴더를 지운다(경로를 그대로 저장하지 말 것).
- `.ppt` 는 LibreOffice 로 pptx 로 바꾼 뒤 같은 길(LibreOffice 없으면 아래 `libreoffice_missing`).
- stdout = JSON 한 개(ASCII 이스케이프), 경고는 stderr 에 `{"warning": …}` 줄, 진행 상황은 stderr 에 `{"progress": …}` 줄(아래). 걸린 시간: 견본 15~25장 6~10초(PowerPoint 첫 실행은 20초대).
- 렌더 캐시(`ppt_slides/`)를 쓰지 않는다 — 지운 사본은 가져올 때마다 달라서 쌓이기만 한다. 같은 파일을 다시 가져오면 다시 굽는다.
- 앱의 `PythonBridge.layout` 은 `Process.start` 로 띄워 stdout 을 모으고 stderr 를 줄 단위로 읽는다.
- **취소**: macOS 는 앱이 SIGTERM → Python 이 `Cancelled` 로 빠져나오며 자식 프로세스 그룹(soffice → soffice.bin, osascript)을 죽이고
  (`_run_child` 가 자식을 새 세션으로 띄워 `killpg`), PowerPoint 변환 중이었으면 **우리가 연 사본만** 닫고(`_MAC_POWERPOINT_CLOSE_SCRIPT`),
  임시 폴더를 `finally` 로 지운 뒤 종료 코드 130. 20초 안에 안 끝나면 앱이 SIGKILL. 앱은 끝날 때까지 기다린 뒤 작업 폴더를 지운다.
  Windows 는 SIGTERM 을 못 받으므로 앱이 `taskkill /PID <pid> /T /F` 로 트리째 끊는다 — Python `finally` 가 안 돌아 OS 임시 폴더
  (`praise_ppt_layout_*`)가 남을 수 있고, PowerPoint(COM 서버는 우리 자식이 아니다)는 숨은 사본을 연 채 남을 수 있다. **Windows 는 실제 실행 미확인.**

## 진행 줄 (stderr, 한 줄에 JSON 하나)

| 줄 | 때 | 앱 진행 창 |
|---|---|---|
| `{"progress": "convert"}` | `.ppt` → pptx 바꾸기 전 | 'PPT 를 pptx 로 바꾸는 중…' |
| `{"progress": "read", "n": 3, "total": 15}` | 슬라이드마다 읽기 전(n 은 1부터, 숨긴 장 포함) | '슬라이드 읽는 중… (3 / 15)' |
| `{"progress": "render"}` | 배경 굽기(두 번 굽기) 전 | '배경 굽는 중…' |
| `{"progress": "render", "n": 2}` | 애니메이션 걸린 배경 도형이 있는 파일만 — A 판을 구운 뒤 B 판 굽기 전 | '배경 굽는 중…' (같아도 된다) |
| `{"progress": "fonts"}` | 앱 목록 밖 글꼴이 있어 시스템 글꼴을 훑기 전 | '글꼴 확인 중…' |

줄마다 `"percent"`(0~100, 전체 기준)가 붙는다 — 읽기 0~3, 굽기 3~97(두 번 구우면 반씩, 한 번 안에서는 PDF 8할·PNG 2할), 글꼴 97.
`render` 줄은 굽는 동안 여러 번 온다. `percent` 가 없으면 얼마나 남았는지 모르는 것(PowerPoint 변환, 10장 이하, Windows)이라 앱은 흐르는 막대만 보인다.

모르는 단계는 앱이 무시한다(문구 그대로). `progress` 도 `warning` 도 아닌 stderr 줄은 실패했을 때 오류 문구가 된다.

## 오류

| stdout | 뜻 | 앱 |
|---|---|---|
| `{"error": "libreoffice_missing"}` | LibreOffice·PowerPoint 둘 다 없음(또는 PowerPoint 가 못 굽고 LibreOffice 없음) | 기존 LibreOffice 설치 안내(`LibreOfficeInstallDialog`), 설치 뒤 다시 |
| 종료 코드 ≠ 0 + stderr traceback | 파일 없음·깨진 pptx·쪽 수 불일치(`구운 쪽 수(N)가 슬라이드 수(M)와 다릅니다`) | 실패 알림. 쪽 수 불일치는 배경이 다른 장에 붙는 것을 막으려고 일부러 실패시킨다 |

## 성공 JSON

```jsonc
{
  "source_name": "파일 이름.pptx",          // NFC
  "slide_size": {"width": 12192000, "height": 6858000},  // EMU
  "aspect": 1.7778,                         // width/height
  "letterboxed": false,                     // 16:9 가 아님(±0.01) → 가운데에 놓고 여백(4:3 = 양옆 검정)
  "slides": [ /* 슬라이드마다 하나, 원본 순서, 숨긴 장 포함 */ ],
  "fonts": ["맑은 고딕", "배달의민족 도현"],   // 요소가 쓰는 글꼴 전부(빈 글 상자 제외)
  "fonts_missing": ["맑은 고딕"],            // 그중 앱 목록에도 이 PC 에도 없는 것
  "fonts_installed": [                       // 앱 목록엔 없지만 이 PC 에 깔렸거나 PPT 에 심은 것 — 앱이 이 파일을 읽어 그 이름으로 올린다(복사 안 함). 보통·굵게 파일이 따로 있으면 같은 family 로 두 줄이다(기울임 파일은 안 싣고 앱이 기울인다)
    {"family": "배달의민족 도현", "path": "/System/Library/AssetsV2/…/BMDoHyeon-Regular.otf", "index": 0}  // index = TTC 안 몇 번째
  ]
}
```

### `slides[i]`

```jsonc
{
  "index": 3,                 // 원본 슬라이드 번호(1부터)
  "hidden": false,            // 숨긴 슬라이드면 true — elements [], background_png null. 결정 8 A: 앱은 건너뛰고 결과 창에 'n장 건너뜀'
  "title": "제목 자리표시자 첫 줄" | null,   // sourceName 후보(없으면 '파일 이름 N')
  "background_png": "/작업폴더/bg_003.png" | null,  // 1920x1080 PNG. 요소로 바꾼 도형을 지운 슬라이드(마스터·배경 등 포함)
  "elements": [ /* page_elements 그대로, 뒤가 위 */ ],
  "dropped": {"chart": 1, "vertical_text": 1},  // 요소로 못 바꿔 그림으로 떼어 낸 도형 수(까닭별). 3차부터 그룹은 못 바꾼 자식마다 센다
  "effects_lost": 2,          // 요소로 받았지만 꾸밈을 못 옮긴 요소 수(글자 그라데이션·반사·안쪽 그림자, 점선·그라데이션 사진 테두리, 투명 사진의 그림자 등)
  "steps": 3,                 // 클릭 단계 장 수(1 = 애니메이션 없음, 숨긴 장도 1). 요소 appear·disappear 의 최댓값 + 1
  "anim_lost": {"exit": 1}    // 살리지 못한 애니메이션(아래 표) — 0 이 아닌 것만, 하나도 없으면 키 없음
}
```

### 애니메이션 (`appear`·`disappear`·`steps`·`anim_lost`)

- 메인 시퀀스(`p:timing`)의 클릭 순서 + 나타내기·끝내기 **효과**(`anim_in`·`anim_out`, 아래)를 살린다. 강조·이동 경로·트리거는 버리고 센다.
- 요소 `"anim_in"`/`"anim_out"` = `{start(클릭부터 ms), dur(ms), fx:[…], ease?:[가속, 감속], src:{preset, sub}}` — 형식은 `planning/ppt-animation/plan.md` 6절.
  바로 나타나기(보이기만, 지연 없음)는 키 없음. `anim_in` 은 `appear` 0 이어도 있을 수 있다(첫 묶음 자동 시작 = 페이지가 처음 보일 때 재생).
- 중간 클릭 묶음이 클릭 없이 시작(`afterEffect`·`withEffect`)하면 **앞 클릭에 합친다**(같은 단계, 앞 묶음 끝 또는 같은 시각부터 start).
- 요소 `"appear": k`(k ≥ 1) = k 번째 클릭에 나타난다. 처음부터 보이면 키 없음.
- 요소 `"disappear": k`(k > appear) = k 번째 클릭에 사라진다(사라짐 효과 `presetClass="exit"`). 끝까지 보이면 키 없음.
  **단계 s 에서 보임 = `appear ≤ s` 이고 (`disappear` 없음 또는 `s < disappear`)**. 처음부터 보이던 요소의 사라짐은 `disappear` 만 있다.
- 한 슬라이드 안 `appear`·`disappear` 는 **합쳐서 1..n 연속**(쓰인 단계만 다시 매김), `steps` = n + 1. 애니메이션 없는 슬라이드는 `steps: 1` 말고는 예전 JSON 과 같다.
- 도형마다 **첫 효과가 나타남이면 그 단계에 나타나고**(아니면 처음부터 보임) 그 뒤 **첫 사라짐**에 사라진다. 쉬는 장에서 한 번도 안 보이는 도형
  (자동 시작 첫 묶음에서 사라짐, 같은 클릭에 나타났다 사라짐)은 요소에서 빼고 배경에서도 지운다(세지 않음). 사라진 뒤 다시 나타나는 것은 `exit` 로 세고 사라진 채 둔다.
- 첫 클릭 묶음이 클릭 없이 시작(첫 효과 `nodeType` 이 `withEffect`·`afterEffect`)하면 그 묶음은 처음부터 보인다(빈 첫 장이 생기지 않게). 긴 지연도 마찬가지.
- 그룹째 나타나거나 사라지면 그 그룹에서 나온 요소 모두 같은 `appear`·`disappear`.
- 표는 요소 하나라 단계·효과·이동 경로가 다른 도형처럼 표째 붙는다.
- **배경으로 남는 도형**(`dropped`)에 걸린 애니메이션: 그 도형까지 있는 A 판과 지운 B 판을 두 번 굽는다. `background_png` = B 판,
  도형의 바깥 상자를 A 판에서 잘라 `type: "image"` 요소(`appear`·`disappear`, 파일 `s<장>_<도형 번호>.png`)로 **요소 목록 맨 앞**에 넣는다.
  회전 도형은 바깥 상자째, 1920x1080 해상도 그대로. 굽지 않으면(앱 밖 시험) 이 애니메이션은 없어진다.

| `anim_lost` 키 | 뜻 (값 = 도형 수) |
|---|---|
| `paragraph` | 문단 단위 등장 — 상자째 **첫 문단 단계**에 나타난다(`appear` 있음). 문단 단위 사라짐은 무시(끝까지 보임) |
| `exit` | 사라진 뒤 다시 나타남 — 다시 나타남은 무시(첫 사라짐부터 끝까지 안 보임) |
| `group_child` | 그룹 안 도형만 노린 효과 — 처음부터 보임 |
| `overlap` | 배경 도형끼리 겹치는데 (나타남, 사라짐) 단계가 다름 — 잘라 내면 서로 비치므로 처음부터 끝까지 배경에 남김 |
| `emph` / `path` | 강조 / 이동 경로 효과 — 그 움직임만 빠짐(단계는 그대로) |
| `trigger` | 도형을 눌러 시작하는 효과(`interactiveSeq`) — 빠짐 |
| `too_many` | 단계(나타남·사라짐 합쳐)가 30(`ANIM_MAX_STEPS_PER_SLIDE`) 넘음 — 그 슬라이드 애니메이션 모두 버림(값 = 걸린 맨 위 도형 수) |

- 앱 항목: `ImageStagingItem(imagePaths: [단계마다 구운 PNG — steps 장], sourceName: title ?? '파일 이름 index', sourcePath: null)` +
  `SlideBackground(color: 검정, imagePath: background_png(복사본), pageElements: elements)` → `PageComposer.compose`(plan 3단계 그대로).
- 결과 창 숫자: '그림으로 둔 요소 K개' = Σ`dropped` 값, '빠진 꾸밈 J곳' = Σ`effects_lost`, '숨긴 슬라이드 n장' = `hidden` 수,
  '16:9 아님(여백을 둠)' = `letterboxed`, '없는 글꼴' = `fonts_missing`. 장 번호가 필요하면 `index`.
- 4:3 은 결정 4대로 **편집 페이지로 만든다**(plan 의 '만들지 않음'은 결정 4 로 바뀜). 좌표·배경 PNG 모두 16:9 캔버스 기준이다.

### `dropped` 까닭

| 값 | 뜻 |
|---|---|
| `rotated` | (3차부터 안 씀 — 회전은 요소의 `rot`, 회전·뒤집은 그룹은 자식 자리로 풀린다) |
| `geometry` | 앱 프리셋 정의(`assets/shapes/preset_shapes.json`)에 없는 모양, 꺾인·곡선 연결선, 빈 custGeom, 사각형이 아닌 그림 틀 (말풍선·별 등 정의에 있는 것은 2026-12 부터 `geom` 요소) |
| `fill` | 그라데이션·패턴·그림 채우기(테마 style 이 그라데이션인 도형 포함) |
| `line` | 그라데이션·점선 테두리, 양쪽 끝 모두 화살표 |
| `vertical_text` | 세로 쓰기 |
| `picture_format` | png/jpg 가 아닌 그림(emf·wmf·gif·tiff·svg 만 든 것·링크 그림) |
| `picture_effect` | 투명도·흑백·색 바꾸기·예술 효과가 걸린 그림 |
| `picture_crop` | 음수 자르기(그림 바깥 여백) 등 Pillow 로 못 자르는 자르기 |
| `media` | 동영상·소리(포스터 그림은 배경에 남음) |
| `table` | `table` 요소로 못 바꾼 표(표 전체가 그림): 표 스타일(`tableStyleId`) 정의가 파일에 없음, 세로 쓰기 칸, 300칸 초과, 그림·무늬 채우기 칸, 그라데이션 테두리, 대각선 테두리, 행·열 정보 이상, 오른쪽부터 쓰는 표, 돌리거나 뒤집은 그룹 안 표 |
| `chart` · `smartart` · `ole` | graphicFrame 종류 |
| `group` | 자식 하나라도 못 받는 그룹(그룹째 배경) |
| `covered` | (3차부터 안 씀 — 못 바꾼 도형도 겹침 순서 자리의 그림 요소라 덮인 요소를 배경으로 보낼 일이 없다) |
| `other` | 그 밖(AlternateContent·잉크 등) 또는 읽다 난 예외 |

버리는 것(세지 않음): 빈 자리표시자·글 없는 투명 도형, 애니메이션 효과 모양(클릭 순서만 `appear`·`disappear` 로 살림), 노트·전환, 슬라이드 밖에 완전히 나간 요소는 그대로 내보내 Dart `clampRect` 가 안으로 당긴다(PowerPoint 에서도 안 보이니 대개 없다).

## 요소 (page_element.dart 와 같은 키)

공통: `id` = 16자리 hex, `rect` = `[x, y, w, h]` 16:9 캔버스 비율(소수 5자리). 16:9 가 아니면 가운데로 옮긴 좌표다.
글자·두께 단위 = **540pt 기준 pt** = 원본 pt × 540 / 캔버스 높이(pt). 13.333×7.5in 는 ×1, 10×5.625in 는 ×1.333, 10×7.5in(4:3) 는 ×1.

### 표 `type: "table"` — 표 하나가 요소 하나

```jsonc
{"type":"table","id":"16자리 hex","rect":[x,y,w,h],
 "cols":[168,250,250],"rows":[62,62],
 "cells":[{"r":0,"c":0,"rs":2,"cs":2,"fill":"#145338"|null,"fill_alpha":0.5,"fill_grad":{…},
           "text":"1조","font_size":15.8,"color":"#F8E3A3","bold":true,"align":"left|center|right",
           "font_family":"맑은 고딕","rich":"Delta ops JSON 문자열","valign":"top|middle|bottom","inset":[5,2,5,2]}],
 "lines":[{"h":1,"from":0,"to":3,"stroke":"#FFFFFF","stroke_width":1,"dash":"dash"}]}
```

- `cols`·`rows`: 양수 비율(열 너비·행 높이). 실제 크기는 `rect` × 비율 / 합. 가져오기는 1920x1080 픽셀 정수로 내고 `rect` 도 픽셀에 맞춘다 —
  **그릴 때도 칸 경계를 픽셀로 반올림**한다(맞닿은 칸 사이로 배경이 비치지 않게).
- `cells`: 행 → 열 순서. `r`·`c` 는 0부터, `rs`·`cs`(덮는 행·열 수)는 1이면 키 없음. 합친 칸에 가려진 자리는 싣지 않는다. 읽을 때 없는 자리는 투명한 빈 칸.
  - `fill` 은 늘 쓴다(`null` = 채우기 없음). 나머지는 아래 도형과 같은 키·단위이고 **도형 기본값이면 키 없음**:
    `text` "" · `font_size` 40 · `color` "#000000" · `bold` false · `align` "center" · `font_family` "Pretendard" · `valign` "middle" · `fill_alpha` 1 · `inset` [7.2,3.6,7.2,3.6].
    `rich`·`fill_grad` 는 있을 때만.
  - 빈 칸도 글 서식·`inset` 을 싣는다(그 칸에 글을 쓰면 원본 서식). 크기는 `endParaRPr` → 표 스타일 → 프레젠테이션 기본, 없으면 18pt.
  - 채우기 없는 칸의 여백도 `inset` 이다(글 상자처럼 `rect` 를 줄이지 않는다).
- `lines`: 칸 위에 순서대로 그리는 테두리. 가로선은 `h`, 세로선은 `v` = 경계 번호(0 = 맨 위·왼쪽, 끝 = 행·열 수) 중 하나만. `from`~`to` = 지나는 칸 범위(`to` 는 안 듦).
  선 두께의 가운데가 경계에 온다(도형 `line` 과 같다). `dash` 는 있을 때만. 선이 없으면 `lines` 키 없음.
- 공통 키 `appear`·`disappear`·`anim_in`·`anim_out` 은 표째 붙는다. `rot` 은 없다.
- 가져오기 규칙: 맞닿은 칸 사이 테두리는 하나(직접 서식 > 표 스타일, 같으면 보이는·굵은 쪽), 이어지는 같은 선은 합친다.
  표 스타일 순서는 `wholeTbl` < 줄무늬 < 첫/끝 열 < 첫/끝 행 < 모서리 칸 < 칸 직접 서식(`tblPr` 스위치 `firstRow`·`bandRow` …를 따른다).
- 행 높이 = `h` 와 '줄 수 × 글자 크기 × 1.2 + 위아래 여백' 중 큰 값. 감기는 줄은 낱말째(하이픈·빗금 뒤, 여는 괄호 앞에서도 끊음) 이 PC 에 깔린 그 글꼴 폭으로 세고, 없는 글꼴은 Pretendard 폭(한글 0.94em)이라 한 줄 어긋날 수 있다. 문단에 직접 정한 줄 간격(`lnSpc`)도 곱한다.
- 그룹 배율은 열·행 크기에만 곱한다(글자·여백은 그대로). 돌리거나 뒤집은 그룹 안 표는 그림(`dropped.table`).

### 글 상자 `type: "text"` — 채우기·테두리가 없는 도형의 글(모양 상관없음)·자리표시자 글

```jsonc
{"type":"text","id":"…","rect":[…],
 "text":"평문(줄 = \\n)", "font_size":44, "color":"#RRGGBB", "bold":false,
 "align":"left|center|right", "font_family":"맑은 고딕",
 "rich":"Delta ops JSON 문자열",   // 서식이 하나라도 있을 때만
 "valign":"middle|bottom"}         // top 이면 키 없음(Dart toJson 과 같다)
```

- `rect` 는 PPT 안쪽 여백(lIns/tIns/rIns/bIns, 기본 0.1in/0.05in)을 뺀 글 자리. `wrap="none"` 상자는 정렬 기준을 두고 폭을 30% 넓힌다(앱 글꼴이 넓을 때 줄이 바뀌지 않게).
- 상자 기본값(`font_size`·`color`·`bold`·`font_family`)은 글자 수로 가장 많이 쓴 값. 정렬은 **첫 글 있는 문단** 정렬(결정 M16 A, justify/dist → left).
- 크기는 `normAutofit fontScale` 을 곱한 값, 8~300 으로 자른다. `lnSpcReduction`·줄 간격·문단 간격·자간·첨자는 버린다.

### 도형 `type: "shape"` — 채우기나 테두리가 있는 rect·roundRect·ellipse, 선·연결선

```jsonc
{"type":"shape","id":"…","rect":[…],"shape":"rect|round_rect|ellipse|line|arrow",
 "fill":"#RRGGBB"|null,"fill_alpha":1,"stroke":"#RRGGBB"|null,"stroke_width":2.0,
 "radius":0.1667,"flip_h":false,"flip_v":false,
 "text":"","font_size":40,"color":"#000000","bold":false,"align":"center","font_family":"Pretendard",
 "rich":"…"/*있을 때만*/,"valign":"middle|top|bottom"}
```

- 채우기는 `solidFill`(+ 테마 `fillRef` 가 단색일 때), 투명도는 색의 `alpha` → `fill_alpha`. 테두리는 `ln` 단색 실선 또는 테마 `lnRef`. 두께 0~40.
- `radius` = roundRect `adj`(짧은 변 대비, 기본 0.1667). 사각형·타원의 `flip_*` 는 원본 값(모양엔 영향 없음).
- 선(`line`, `straightConnector1`): `rect` 의 대각선, **높이나 너비가 0** 일 수 있다(가로선) — Dart `clampFlatRect` 가 받는다. 끝(tailEnd)에 머리가 있으면 `arrow`,
  시작(headEnd)에만 있으면 `flip_h`·`flip_v` 를 뒤집은 `arrow`. 선의 글 칸은 기본값.
- 글 없는 도형의 글 칸은 Dart 도형 기본값(검정 40 가운데 Pretendard).
- 선택 키 `"inset":[왼, 위, 오른, 아래]`(540pt 기준 pt, 소수 첫째 자리, 음수는 0, 그룹 배율은 안 탐) = 안쪽 여백(`bodyPr` `lIns`…). `geom` 도 같다. 글이 있고 앱 기본 `[7.2,3.6,7.2,3.6]` 과 다를 때만 쓴다. 글 상자(`text`)는 여백을 뺀 `rect` 로 낸다.

### 특수 모양 `type: "geom"` — 채우기나 테두리가 있는 그 밖의 프리셋(말풍선·구름·별 …)·custGeom (2026-12, `planning/ppt-element-import/`)

```jsonc
{"type":"geom","id":"…","rect":[…],
 "geom":{"preset":"wedgeEllipseCallout","adj":{"adj1":-40000,"adj2":80000}/*바꾼 것만, 없으면 키 없음*/}
      /* 또는 {"custom":{"av":[[이름,수식]],"gd":[[이름,수식]],"rect":[l,t,r,b],"paths":[{"w","h","fill","stroke","cmds":[["M",x,y],…]}]}} */,
 "fill":…,"fill_alpha":…,"stroke":…,"stroke_width":…,"flip_h":…,"flip_v":…,
 "text":…,"font_size":…,"color":…,"bold":…,"align":…,"font_family":…,"rich":…,"valign":…}
```

- 도형 JSON 에서 `shape`·`radius` 를 빼고 `geom` 을 넣은 것(키 순서도 Dart `toJson` 과 같다, `pptx_layout._as_geom`). 채우기·선·회전 규칙은 도형과 같다(그라데이션·점선·회전이면 `dropped`).
- `preset` 은 앱 에셋에 있는 이름만 낸다(`_PRESETS`). `adj` 값은 `avLst` 의 `val N` 정수. custGeom 은 `python/drawing_geometry.py` `custom_geometry` 모양 그대로(값은 글자 — 앱이 계산).
- 글은 앱이 정의의 글 영역(`rect`) 안 + 안쪽 여백에 놓는다. 꼬리처럼 `rect` 밖으로 나간 부분도 그린다.
- 2차 전 배포판(도형 2단계까지)은 `geom` 을 모르는 요소로 보존한다(캔버스엔 안 보임).

### 그림 `type: "image"`

```jsonc
{"type":"image","id":"…","rect":[…],"path":"/작업폴더/s003_2.png",
 "stroke":"#FFFFFF","stroke_width":3,"shadow":{…}}   // 셋 다 있을 때만. 형식은 도형과 같고 선은 사진 가장자리 가운데
```

모든 요소에 `"appear": k`·`"disappear": k` 가 붙을 수 있다(위 '애니메이션').

- png·jpg(jpeg)만. `srcRect` 자르기·좌우/상하 뒤집기는 Pillow 로 미리 적용한 파일. 자르기·뒤집기가 없으면 원본 바이트 그대로.
- 파일 이름 `s<장 3자리>_<도형 번호>[_<그룹 안 번호>…].<png|jpg>`. 확장자 그대로 `page_images/` 로 복사하면 된다(`PageComposer` 가 읽는 형식).

## `rich` (Delta) — `page_rich_text.dart` 가 읽는 것만

- 줄 = 문단(`\n`). `<a:br>` 도 `\n`(한 줄 더) — 목록 문단이면 **첫 줄에만** `list`.
- 글자 속성(상자 기본값과 다를 때만): `bold`(true/false), `italic`·`underline`·`strike`(true 만), `color`("#RRGGBB"), `size`(문자열 pt, 소수 1자리까지 예 `"20"`·`"43.2"`), `font`(글꼴 이름).
- 줄 속성: `list`: `"bullet"`(buChar·buBlip). 글이 없는 문단엔 안 붙인다. 자동 번호(buAutoNum)는 목록이 아니라 **PPT 에 보이던 번호 그대로 글자**로 줄 앞에 넣는다(`5. `, 시작 번호·모양 반영 — 앱 번호 목록은 늘 1부터라 성경 절 번호가 바뀐다). 번호 색은 `buClr`, 감긴 줄과 줄바꿈(`<a:br>`) 뒷줄은 앞에 빈칸을 넣어 번호 뒤에 맞춘다(줄바꿈 뒷줄은 내어쓰기가 있을 때만).
- 같은 서식 덩어리는 합친다(`pageRichOps` 와 같은 규칙) — 서식 없는 글과 줄 끝 `\n` 은 한 op.

PPT 에서 가져온 꾸밈(리본에 칸은 없다. 편집해도 남고, 모르는 앱은 무시한다). 길이는 모두 540pt 기준 pt:

- 줄 서식 `line-height`(숫자) = 줄 높이 ÷ 글자 크기. PowerPoint 한 줄은 글꼴과 무관하게 1.2 라서 `1.2 × 줄 간격 비율`이고,
  문단 앞·뒤 간격은 그 문단 첫 줄에 더한다(첫 문단 앞·마지막 문단 뒤는 뺀다). 한 줄뿐인 100% 글에는 안 싣는다.
- 글자 서식 `spacing`(숫자) = 글자 간격, `outline` = `"#색 투명도 두께"`, `glow` = `"#색 투명도 반지름"`,
  `text_shadow` = `"#색 투명도 번짐 거리 방향(도)"`.

## 상속·색·글꼴 (Python 이 푼 값만 나간다)

- 글: run `rPr` → (도형) `lstStyle` → 레이아웃 같은 idx 자리표시자 → 마스터 같은 종류 자리표시자 → 마스터 `txStyles`(title/body/other) ·
  (자리표시자가 아니면) `p:style/fontRef` 색 → 프레젠테이션 `defaultTextStyle` → 마스터 `otherStyle`. 문단 정렬·글머리도 같은 사슬. 크기 기본 18pt.
- `bodyPr`(anchor·여백·autofit·wrap·vert)와 자리(xfrm)는 도형 → 레이아웃 → 마스터 자리표시자.
- 색: srgb·scheme(마스터 `clrMap` ← 레이아웃·슬라이드 `clrMapOvr`)·sys(lastClr)·prst(흔한 15색)·scrgb·hsl + `lumMod`·`lumOff`·`satMod`·`tint`·`shade`·`alpha`. 그 밖 변형은 무시.
- 글꼴: 한글·한자·가나가 든 run 은 `ea`, 아니면 `latin`. `+mj-lt`·`+mn-ea` 는 테마에서, 테마 `ea` 가 비면 `<a:font script="Hang">`.
- `fonts_missing`: Python 이 시스템 글꼴 폴더(macOS `/System/Library/Fonts`·`/Library/Fonts`·`~/Library/Fonts`·AssetsV2, Windows `%WINDIR%\Fonts`·사용자 글꼴)의
  name 테이블(ID 1·4·16, **모든 언어 이름**)과 앱 글꼴 목록(`pptx_layout.APP_FONTS` — pubspec 3종 + `assets/fonts/free` 6종)에 없는 이름.
  Flutter 는 시스템 글꼴을 이름으로 찾아 주지 않으므로 앱이 `fonts_installed` 파일을 `loadFontFromList` 로 올린다(`FontLibrary.loadSystemFont`, 다시 켠 뒤엔 `ensureFamilies` 가 이름으로 다시 찾는다).

## 받는 쪽(Dart)에서 주의할 것

- 요소는 늘 배경 그림 **위**에 그려진다. 2차까지는 배경으로 남는 도형에 덮인 그림·도형을 `covered` 로 같이 배경에 넣었다.
  3차부터는 못 바꾼 도형을 A판·B판 차이로 잘라 낸 투명 그림 요소(`type: image`)로 그 겹침 자리에 둔다(`plan-phase3.md` 구현 메모). 배경에는 슬라이드 배경·레이아웃·동영상만 남는다.
- `PageElement.fromJson` 이 `clampRect`(최대 2, 5% 이상 보이게)로 자리를 고친다. 아주 작은 w·h 는 그대로 둔다 — 2% 하한은 편집 창에서 크기를 조절할 때만.
- 배경 PNG 는 이미 검정 여백까지 그린 1920x1080 이라 `SlideBackground.color` 는 무엇이든 보이지 않는다.
