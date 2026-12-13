# 기획서: PPT 애니메이션 효과(움직임)까지 가져와 발표에서 똑같이 재생

> 상태: 기획(사용자 확인 전 — 앱 코드는 아직 안 고침). 2026-12-13
> 앞 단계: `.claude-office/work/20261125-0002-ppt-anim-import/01-기획서.md`(클릭 **순서**만 살림, 방법 (나)).
> 이번 = 그때 미룬 방법 (다) "실제 효과 재생".

## 1. 목표

PPT 를 편집 페이지로 가져올 때 **효과 종류·방향·길이·지연·동시/이어서 실행**까지 가져와,
발표 창에서 넘길 때 PowerPoint 와 같은 모양으로 움직이며 나타나고(사라지고) 한다.
편집 창에서도 효과를 보고 바꿀 수 있어야 한다.

## 2. PowerPoint 애니메이션 동작·속성 정리

### 2-1. 구조 (OOXML `p:timing`)
- 슬라이드 `p:timing/p:tnLst/p:par/p:cTn(nodeType=tmRoot)` 아래 `mainSeq`(주 시퀀스)와 `interactiveSeq`(트리거, 도형을 눌러야 시작).
- `mainSeq` 의 `childTnLst` 자식 `p:par` 하나 = **클릭 한 번**. 그 안에 효과들이 시간 순으로 들어 있다.
- 효과 하나 = `p:cTn` 에
  - `presetClass` : `entr`(나타내기) / `exit`(끝내기) / `emph`(강조) / `path`(이동 경로) / `verb`·`mediacall`
  - `presetID` : 효과 종류 번호, `presetSubtype` : 방향 등 변형
  - `nodeType` : `clickEffect`(클릭할 때) / `withEffect`(이전과 함께) / `afterEffect`(이전 다음에)
  - `dur`(ms), `delay`(부모 `p:cTn` 의 `stCondLst/p:cond@delay`), `repeatCount`, `autoRev`, `accel`·`decel`(가감속)
- 실제 움직임은 `childTnLst` 안의 **동작(behavior)** 들이다. 프리셋 번호를 몰라도 이것만 보면 그릴 수 있다.
  - `p:set` `style.visibility` = 보이기/감추기(나타내기 효과 맨 앞)
  - `p:animEffect filter="fade" | "wipe(down)" | "barn(inVertical)" | "box(in)" | "diamond(out)" | "circle(in)" | "wheel(1)" | "blinds(horizontal)" …` `transition="in|out"`
  - `p:anim` 속성 `ppt_x`·`ppt_y`·`ppt_w`·`ppt_h`·`style.rotation`, 키프레임 `tavLst`(값은 `#ppt_x+.1` 같은 수식)
  - `p:animScale`, `p:animRot`, `p:animMotion path="M 0 0 L 0.25 0.1"`(경로), `p:animClr`(색)
- 글 상자 문단별 등장: `p:bldP build="p"` + 효과의 `spTgt/txEl/pRg`. 낱말·글자 단위는 `p:iterate type="wd|lt"`.
- 슬라이드 전환은 별도 `p:transition`(페이드·밀어내기 등) — 애니메이션과 따로.

### 2-2. 실제 견본 집계 (~/Downloads·Documents·Desktop pptx 100개 중 애니메이션 있는 7개, 익명)

| 효과(presetID, subtype) | 동작 | 개수 |
|---|---|---|
| 16, 21 (나누기 추정) | `animEffect barn(inVertical)` | 205 |
| 10, 0 (밝기 변화) | `animEffect fade` | 37 |
| 42, 0 (떠오르기 추정) | `fade` + `anim ppt_x·ppt_y` | 24 |
| 1, 0 (나타내기) | `set visibility` 만 | 11 |
| 8, 32 (다이아몬드 추정) | `animEffect diamond(out)` | 3 |
| 22, 4 (닦아내기) | `animEffect wipe(down)` | 2 |

- 모두 `entr`. 강조·이동 경로·끝내기·트리거·반복·글자 단위 = 0. 길이는 500ms·1000ms 뿐.
- 시작: `clickEffect` 144, `withEffect` 136, `afterEffect` 2. 슬라이드 전환 효과 0.
- 이름 옆 "추정"은 presetID ↔ 메뉴 이름 대응을 PowerPoint 에서 직접 확인하지 않았다는 뜻(**미확인**). 그리는 데는 동작만 쓰므로 이름이 틀려도 모양은 맞다.

**결론**: "프리셋 번호별로 효과를 다시 만드는" 대신 **동작 몇 가지(보이기·투명도·자르기 모양·이동·크기·회전)를 일반적으로 해석**하면
견본의 100% 를 덮고, 흔한 나머지 나타내기/끝내기(날아오기·확대·닦아내기 방향·원형·상자 등)도 같은 코드로 덮인다.

## 3. 지금 구조 (바뀌는 곳만)

- Python `python/pptx_layout.py` `_appear_steps` → `ppt_tool._click_steps(with_kind=True)`: 클릭 묶음 → 요소 `appear`·`disappear`. 효과 종류·속도는 버린다.
- Dart `domain/page_element.dart`: `appear`·`disappear`, `pageSteps`/`elementsAtStep` → 단계마다 PNG(`_composeFreeStep`).
- 발표 창은 단계 PNG 를 이미지 페이지로 받는다(macOS `swapImage` 로 그림만 바꿔 끼움, Windows GDI+ `DrawImage`).
- 즉 지금 발표 창은 "요소"를 모른다 → 움직이려면 **요소 층**을 발표 창에 넘겨야 한다.

## 4. 방법

### 추천: 단계 PNG 는 그대로 + "넘어가는 순간"에만 움직임 층을 얹는다

단계 k-1 → k 로 **앞으로 한 칸** 넘어갈 때만:
1. 바탕 = 그 단계에서 **움직이지 않는** 요소만 구운 PNG(`anim_base`)
2. 층 = 이번 클릭에 움직이는 요소마다 투명 PNG 한 장(요소 상자 크기, 회전 포함) + 효과 목록
3. 발표 창이 바탕 위에 층을 효과대로 재생하고, 끝나면 **원래 단계 k PNG 로 바꿔 끼운다**(지금과 같은 최종 화면)

- 뒤로 가기·번호 점프·썸네일 클릭·붙여 넣기 직후 등은 지금처럼 PNG 를 바로 보인다(PowerPoint 도 뒤로 가면 효과 없이 보인다).
- 끝나고 PNG 로 바꿔 끼우므로 움직임 계산이 조금 틀려도 최종 화면은 늘 정확하다.
- 싱어·휴대폰·OBS·PPTX·썸네일은 그대로 단계 PNG(움직임 없음).
- 재생 중 다시 넘기면 PowerPoint 처럼 지금 효과를 끝 상태로 건너뛰고 다음으로 간다.

비교한 다른 방법:
| | 추천(전환 순간 층) | 발표 창이 요소 전부를 직접 그림 | 단계 사이 교차 페이드만 |
|---|---|---|---|
| 모양 일치 | 효과 그대로 | 그대로 | 페이드만 |
| 렌더러 | 층 몇 장 + 효과 재생기 | 편집 페이지 렌더러를 Swift·C++ 로 다시 만듦(글·도형·특수 모양) | 아주 작음 |
| 최종 화면 | 굽은 PNG = 정확 | 렌더러마다 차이 | 정확 |
| 작업량 | 중간~큼 | 매우 큼 | 작음 |

### 알려진 한계 (추천안)
- 움직이는 동안만 겹침 순서가 틀릴 수 있다: 움직이는 요소를 바탕 **위**에 그리므로, 원래 그 위에 있던 안 움직이는 요소가 잠깐 가려진다. 끝나면 PNG 로 바뀌어 맞는다.
  (필요하면 2단계에서 바탕을 "아래·위" 두 장으로 나눈다.)
- 문단 단위 등장, 강조, 이동 경로, 트리거, 반복은 1단계 제외(아래 범위).

## 5. 범위

### 1단계 (이번)
1. **가져오기**: 나타내기·끝내기 효과의 동작을 요소 JSON 에 싣는다(아래 6).
2. **같은 클릭 안의 시간**: `withEffect`(동시)·`afterEffect`(앞 효과 끝난 뒤)·`delay`·`dur` 를 클릭 시작 기준 `start` ms 로 풀어 싣는다.
3. **중간 자동 묶음**: 첫 효과가 `afterEffect` 인 묶음(클릭 없이 앞 묶음 뒤 자동)을 **앞 클릭에 합친다**(지금은 클릭 한 번으로 세서 원본보다 많이 눌러야 한다). 첫 묶음 자동 시작은 지금처럼 "처음부터 보임" 대신, 슬라이드가 **처음 보일 때 재생**한다(결정 3).
4. **발표 창 재생기**: macOS(WKWebView CSS 애니메이션)·Windows(GDI+ 타이머 그리기) 둘 다.
5. **편집 창**: 요소 오른쪽 패널 '나타나는 순서' 옆에 '효과'(없음·나타내기·밝기 변화·닦아내기 4방향·나누기·확대·날아오기 4방향·떠오르기 + "가져온 효과")·'길이'·'시작(클릭할 때/이전과 함께/이전 다음에)'·'미리 보기' 버튼.
6. **결과 창**: '애니메이션 효과 N곳 가져옴', 못 가져온 것(강조·경로·문단·트리거)은 줄로 센다(`anim_lost` 에 `emph`·`path`·`trigger` 추가).

### 하지 않음 (다음 후보)
- 강조(`emph`: 회전·크기 펄스·색 바꾸기), 이동 경로(`path`), 트리거(`interactiveSeq`), 반복·자동 되감기
- 문단·낱말·글자 단위 등장(글 상자를 문단마다 요소로 쪼개야 함)
- 슬라이드 전환 효과(`p:transition`, 견본 0)
- 기존 'PPT 이미지'(통째 PNG) 가져오기 경로 — 도형을 떼어 낼 수 없어 효과 불가. 편집 페이지 가져오기를 쓰도록 안내
- PPTX 내보내기에 애니메이션 쓰기, 싱어·휴대폰·OBS 재생

## 6. 데이터 (JSON 계약)

요소 선택 키 `anim_in` / `anim_out`(없으면 지금과 같음 = 그 단계에 바로 나타남/사라짐):

```json
"appear": 2,
"anim_in": {
  "start": 0, "dur": 500,
  "fx": [ {"t": "clip", "shape": "barn", "dir": "inVertical"},
          {"t": "fade"},
          {"t": "move", "off": [0, 0.1]},
          {"t": "scale", "off": [0, 0]},
          {"t": "rot", "off": -90} ],
  "ease": [0, 0],
  "src": {"preset": 16, "sub": 21}
}
```
- `off` = 효과 바깥 상태(나타내기는 시작, 끝내기는 끝). 렌더러는 나타내기 off → 제자리, 끝내기 제자리 → off.
- `t`: `fade`(투명도 0→1) / `clip`(PowerPoint `filter` 이름 그대로: wipe·barn·box·diamond·circle·plus·wedge·wheel·blinds·checkerboard·strips·randombar·dissolve, `dir`) / `move`(슬라이드 비율 시작 위치 차이) / `scale` / `rot`(도).
- 모르는 `t`·`shape` 는 무시(그 부분 없이 재생) — 옛 판도 끝 PNG 는 같다.
- `ppt_x` 등 수식(`#ppt_x+.1`, `0-#ppt_w/2`)은 Python 이 요소 상자 값으로 **숫자로 풀어** 싣는다(렌더러에 수식 해석기 없음).
- `src` 는 편집 창 이름 표시·다시 내보내기 대비 원본 보존용.
- 키가 없으면 JSON·굽기 캐시 키 그대로(옛 페이지·옛 앱 호환). 옛 앱은 키를 모르고 지나가며, 옛 앱에서 다시 편집하면 효과가 사라진다(단계는 남음).

발표 창에 넘기는 페이지 JSON(`SlidePageData`)에 앞으로 넘길 때만 선택 칸:
```json
"anim": { "base": "<움직이지 않는 요소 PNG>",
          "layers": [ {"path": "<요소 투명 PNG>", "rect": [x,y,w,h], "in": {...}, "out": {...}} ] }
```
- 층 PNG 는 `PageComposer` 로 요소 하나만 투명 바탕에 구워 캐시(`page_images/anim_<FNV>.png`). 단계 PNG 를 구울 때 같이 굽는다.

## 7. 바뀌는 곳 (파일·함수)

**Python** (`python/pptx_layout.py`, `python/ppt_tool.py`)
- `_click_steps(with_kind=True)` → 효과마다 `cTn` 노드도 돌려주게 넓힘(기존 render 경로 결과는 그대로).
- 새 `_effect_spec(cTn, el_rect)` → 위 `anim_in/out`(동작 해석, 수식 숫자화, start = 묶음 안 누적 시간).
- `_appear_steps` → 중간 `afterEffect` 묶음을 앞 클릭에 합침, `emph`·`path`·`trigger` 를 `anim_lost` 에.
- 계약 문서 `planning/ppt-style-editor/shapes-contract.md` 갱신. 테스트 `python/test_pptx_layout.py`(합성 timing XML).

**Dart**
- `domain/page_element.dart`: `PageAnim`(fx 목록·start·dur·ease·src) + `animIn`/`animOut`, `fromJson` 틀린 값 버림, 기본값이면 키 없음.
- 새 순수 함수 `animTransition(elements, k)` → (바탕 요소, 움직이는 요소 + 효과) — 테스트 대상.
- `praise_home_page.dart` `_composeFreePage`/`_composeFreeStep`: 층 PNG·바탕 PNG 굽기, `_sendCurrentSlide`/`_presentablePage` 가 "앞으로 한 칸"일 때만 `anim` 을 싣는다.
- `slide_page_data.dart`: `anim` 칸(싱어·휴대폰 JSON 엔 안 실음).
- `page_editor_dialog.dart`: 효과 칸·미리 보기(Flutter `AnimationController` 로 같은 fx 재생 — 발표 창과 같은 규칙).

**macOS** `macos/Runner/MainFlutterWindow.swift`
- 이미지 페이지 HTML 에 `playAnim(json)`: 바탕 `<img>` + 층 `<img>` 들을 절대 위치로, fx 를 CSS `@keyframes`(opacity·clip-path inset/polygon/circle·transform)로. 끝나면 `swapImage(단계 PNG)`.
- 다시 넘기면 진행 중 효과 즉시 끝.

**Windows** `windows/runner/presentation_channel.cpp`
- `SetTimer`(약 16ms) 재생 루프: 바탕 그리고 층마다 GDI+ `ImageAttributes`(투명도)·`Graphics::SetClip`(모양 경로)·`TranslateTransform/ScaleTransform/RotateTransform`. 이미 이중 버퍼.
- **실행 확인 불가**(CI 컴파일만) — 실기 확인 필요.

## 8. 사용자 흐름
1. 파일 → 'PPT 를 편집 페이지로 가져오기' → 결과 창 '애니메이션 효과 61곳 가져옴 · 가져오지 못한 효과 0'.
2. 발표 → 넘길 때 원본처럼 나누기·페이드·떠오르기로 나타난다. 뒤로 가면 바로 보인다.
3. 편집 창에서 요소를 고르면 '효과: 나누기(세로 안쪽) · 0.5초 · 클릭할 때' — 바꾸고 '미리 보기'.

## 9. 수용 기준

**Python**
- [ ] 견본과 같은 6종 동작 XML → `anim_in.fx` 가 기대값(barn/fade/move/visibility만/diamond/wipe), `dur` 500·1000.
- [ ] withEffect 둘 = 같은 `start`, afterEffect = 앞 효과 `start + dur + delay`.
- [ ] 중간 afterEffect 묶음이 앞 클릭에 합쳐져 `steps` 가 하나 준다.
- [ ] `ppt_x`·`ppt_y` 수식이 숫자 `move.from` 으로 풀린다.
- [ ] emph·path·trigger 는 `anim_lost` 에 세고 단계는 지금처럼.
- [ ] 애니메이션 없는 슬라이드·render 경로 결과 변경 없음(`test_animation.py` 그대로 통과).

**Dart**
- [ ] `anim_in/out` 왕복, 기본값이면 키 없음(옛 JSON·캐시 키 동일), 모르는 `t` 보존.
- [ ] `animTransition`: 단계 2→3 에서 바탕 = 움직이지 않는 요소, 층 = appear 3·disappear 3 요소.
- [ ] 앞으로 한 칸일 때만 `SlidePageData.anim`, 뒤로·점프·싱어 JSON 엔 없음.
- [ ] 효과 칸 변경 → 저장·`.wsconti` 왕복 유지, 되돌리기 한 묶음.

**수동 (macOS, 이후 Windows)**
- [ ] 견본 하나를 PowerPoint 와 나란히: 순서·모양·길이가 같아 보임, 끝 화면 = 지금 PNG.
- [ ] 빠르게 연타해도 화면이 꼬이지 않고 마지막 단계 PNG 로 끝난다.
- [ ] 확대·포인터·블랙아웃 중 넘김에서 깨짐 없음(재생 중 확대는 효과 끝으로 건너뜀).

## 10. 결정할 것 (추천안 포함)

1. **방법** — 전환 순간 층 얹기(추천) / 발표 창 전체 요소 렌더러 / 교차 페이드만.
2. **효과 저장 모양** — 동작 기반 `fx` 목록(추천, 프리셋을 몰라도 그림) / presetID 만 저장하고 렌더러가 번호별 구현. [되돌리기 어려움: JSON 키]
3. **첫 묶음 자동 시작** — 슬라이드가 처음 보일 때 재생(추천, 원본과 같음) / 지금처럼 처음부터 보임.
4. **중간 afterEffect 묶음** — 앞 클릭에 합침(추천) / 지금처럼 클릭 하나로.
5. **Windows 재생** — 1단계에 같이(추천, 같은 JSON) / macOS 먼저, Windows 는 단계 PNG 그대로.
6. **편집 창 효과 목록** — 위 10여 종 + 가져온 효과 유지(추천) / 가져온 효과만 보기(편집 불가).
7. **슬라이드 전환 효과** — 이번 제외(추천, 견본 0) / 같이.

## 11. 위험
- Windows 렌더러는 실행해 볼 수 없다(CI 컴파일만). 효과 모양 차이는 실기에서만 보인다.
- 층 PNG 만큼 굽는 시간·디스크 증가(움직이는 요소 수만큼, 견본 기준 약 280장).
- `clip` 모양 중 wheel·wedge·dissolve·checkerboard 등은 근사. 가감속(`accel/decel`) 미세 차이.
- 움직이는 동안 겹침 순서 오차(4장 한계).
- presetID ↔ 이름 대응 일부 미확인 — 편집 창 이름 표시만 영향.

견본 집계 스크립트(레포 밖): /private/tmp/claude-501/s/701895374913/scratchpad/scan.py

## 12. 결정 (2026-12-13)
- 10절 1~7 모두 추천안으로 진행.
- 지금 구조(한 슬라이드 = 콘티 항목 하나 + 요소 목록 하나, 단계는 구운 PNG 여러 장)는 그대로 쓴다 — 효과는 요소에 붙이고, 단계 PNG 는 "효과 끝 화면"이 된다.
  - 효과 재생 조건 = 같은 항목의 k-1 장 → k 장(슬라이드 키 `uid:페이지`).
  - 일부 단계만 떼어 낸 조각은 지금처럼 일반 그림 페이지(효과도 없음).
  - 발표 보기 썸네일은 단계 수만큼 그대로.

## 13. 구현 결과 (2026-12-13, 커밋 전)
- Python: `_appear_steps` 가 효과마다 `anim_in`/`anim_out`(`_effect_spec`)을 싣고, 중간 자동 묶음을 앞 클릭에 합치고, `emph`·`path`·`trigger` 를 센다.
  견본 7개: 효과 268곳(나누기 203·밝기 변화 36·떠오르기 24·다이아몬드 3·닦아내기 2), 시작 지연 모두 0.
- Dart: `PageElement.animIn/animOut`(`PageAnim`, JSON 그대로 보존), `domain/page_anim.dart`(`pageAnimTransition`·`pageAnimJson`·편집 창 효과 목록),
  `_nextSlide` → `_sendCurrentSlide` 가 `_pageAnimFor` 로 바탕·층 PNG 를 굽고(다음 단계는 미리) `SlidePageData.anim` 을 싣는다(0.4초 안에 못 구우면 효과 없이).
- macOS: `animScript`(`playAnim`, Web Animations + clip-path). Chrome 에서 시간별 상태 확인. Windows: `PaintAnim`(GDI+, 15ms 타이머) — **컴파일·실행 미확인**(PR CI 필요).
- 편집 창: '나타날 때 효과'·'사라질 때 효과'·'길이'. 목록 밖 효과는 '가져온 효과'로 보존.
- 결과 창: 효과 수, '가져오지 못한 효과'(강조·이동 경로·트리거) 줄.
- 안 한 것: 편집 창 '미리 보기' 버튼, 시작 방식(클릭할 때/이전과 함께/이전 다음에) 칸 — 가져온 지연(start)은 그대로 둔다.
- 미확인: PowerPoint 실제 화면과 나란히 비교, `barn(inVertical)` 의 방향 해석(바깥 → 안쪽으로 드러남으로 그림).

## 14. 남은 것 처리 (2026-12-13)
- 겹침 순서: `pageAnimTransition` 이 바탕 = 처음 움직이는 요소 아래만, 그 위는 겹침 순서대로 층(움직이는 요소 하나씩 + 사이의 안 움직이는 요소 묶음 = 고정 층, `in`·`out` 없음). 4장 한계 해소.
- 편집 창: '시작'(클릭과 함께 / N초 뒤 / 이전 효과 다음에) + 미리 보기 버튼(`PageAnimPreview`, Flutter 로 같은 규칙 재생). 테스트 `page_editor_test` '효과:'.
- 나누기 방향: OOXML filter 이름(`barn(inVertical)` = 세로 가르기, 양쪽 가장자리 → 가운데로 드러남 / `out…` = 가운데 → 바깥)을 그대로 따른다. PowerPoint 화면과 나란히 비교는 여전히 **미확인**.
- Windows: 코드 다시 검토(/W4 /WX 대비 int→float 형 변환). **컴파일은 이 Mac 에서 불가 — PR CI 필요.**
