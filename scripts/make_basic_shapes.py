#!/usr/bin/env python3
"""앱이 직접 그리는 PPT 특수 모양(말풍선·구름·별) 정의 → 앱 에셋 JSON.

    python3 scripts/make_basic_shapes.py [assets/shapes/preset_shapes.json]

표준 정의 파일(ECMA presetShapeDefinitions.xml)은 라이선스를 확인하지 못해 쓰지 않는다. 여기 모양은 이 레포가
새로 그린 것이고, PPT 파일과 맞춰야 하는 **조절값의 뜻**(이름·기본값·단위 — 꼬리 끝 자리, 둥근 정도, 별 안쪽 반지름 비율)만
PowerPoint 와 같게 둔다. 그래서 PowerPoint 와 곡선이 조금 다를 수 있다(구름이 가장 다르다).

JSON 모양은 `python/drawing_geometry.py` `custom_geometry()` 와 같다(앱 `shape_geometry.dart` 가 계산):

    {"av": [[이름, 수식]], "gd": [[이름, 수식]], "rect": [l, t, r, b],
     "paths": [{"w", "h", "fill", "stroke", "cmds": [["M", x, y], ["L", x, y], ["A", wR, hR, 시작각, 쓸각],
                                                     ["C", x1, y1, x2, y2, x3, y3], ["Z"]]}]}

손잡이(편집 창의 노란 조절 손잡이) `ah` — 이 레포가 정한 형식:

    "ah": [{"x": 수식, "y": 수식, "adj_x": 조절값 이름, "min_x": 수, "max_x": 수, "adj_y": …, "min_y": …, "max_y": …}]

x·y = 손잡이 자리(상자 좌표). adj_x/adj_y = 그 방향으로 끌면 바꾸는 조절값(없으면 그 방향 고정).
편집 창은 끈 자리에 손잡이가 오도록 조절값을 거꾸로 푼다(한 축 = 조절값 하나, 단조).

수식: `*/ a b c` = a·b/c, `+- a b c` = a+b-c, `?: a b c` = a>0 이면 b 아니면 c, `pin a b c` = b 를 [a, c] 로,
`abs a`, `max a b`, `min a b`, `mod a b c` = √(a²+b²+c²), `cos r t` = r·cos t, `sin r t`, `at2 x y` = atan2(y, x).
각도 단위는 60000 = 1°. 이름 w h l t r b hc vc ss wd2 hd2 … 는 엔진이 준다.
"""

import json
import math
import sys
from pathlib import Path

DEG = 60000  # 각도 1°
FULL = 360 * DEG


class Shape:
    """수식 이름을 차례로 쌓는 도우미. `g(이름, 수식)` 은 이름을 돌려줘 다음 수식에 바로 쓴다."""

    def __init__(self, **adj):
        self.av = [[k, f"val {v}"] for k, v in adj.items()]
        self.gd = []
        self.paths = []
        self.rect = ["l", "t", "r", "b"]
        self.handles = []

    def g(self, name, fmla):
        self.gd.append([name, fmla])
        return name

    def path(self, cmds, w=0, h=0, fill="norm", stroke=True):
        self.paths.append({"w": w, "h": h, "fill": fill, "stroke": stroke, "cmds": cmds})

    def handle(self, x, y, adj_x=None, range_x=None, adj_y=None, range_y=None):
        """노란 조절 손잡이 하나. range = (최소, 최대) 조절값."""
        h = {"x": x, "y": y}
        if adj_x:
            h.update(adj_x=adj_x, min_x=range_x[0], max_x=range_x[1])
        if adj_y:
            h.update(adj_y=adj_y, min_y=range_y[0], max_y=range_y[1])
        self.handles.append(h)

    def json(self):
        out = {"av": self.av, "gd": self.gd, "rect": self.rect, "paths": self.paths}
        if self.handles:
            out["ah"] = self.handles
        return out


# ── 말풍선 꼬리 ───────────────────────────────────────────────────────────────
# adj1·adj2 = 꼬리 끝이 상자 가운데에서 떨어진 거리(폭·높이의 1/100000). PowerPoint 기본 (-20833, 62500).
TAIL_DEFAULT = {"adj1": -20833, "adj2": 62500}
# 꼬리 끝은 넓게 열어 둔다 — 실제로는 편집 창이 슬라이드 안으로 묶는다.
TAIL_RANGE = (-1000000, 1000000)


def _tail_handle(s):
    s.handle("xT", "yT", "adj1", TAIL_RANGE, "adj2", TAIL_RANGE)


def _tail_point(s):
    s.g("dx", "*/ w adj1 100000")
    s.g("dy", "*/ h adj2 100000")
    s.g("xT", "+- hc dx 0")
    s.g("yT", "+- vc dy 0")
    # 상자 비율을 지운 방향(가로로 더 나갔는지 세로로 더 나갔는지 가른다).
    s.g("ndx", "*/ dx h 1")
    s.g("ndy", "*/ dy w 1")
    s.g("abs_ndx", "abs ndx")
    s.g("abs_ndy", "abs ndy")
    s.g("horiz", "+- abs_ndx 0 abs_ndy")


def _wedge_rect_cmds(s, rad):
    """사각형(rad 가 있으면 둥근 사각형) 네 변. 꼬리 끝에 가까운 변 하나만 밑변 가운데 점을 꼬리 끝으로 끌어낸다.

    네 변 모두 '밑변 시작·가운데·끝' 세 점을 지나고, 고르지 않은 변의 가운데 점은 변 위에 있어 보이지 않는다.
    밑변 폭은 변 길이의 1/6, 가운데는 꼬리 끝을 변에 내린 자리(변의 1/4~3/4, 모서리 둥근 곳은 피함)."""
    s.g("bw", "*/ w 1 12")  # 가로 변 밑변 반폭
    s.g("bh", "*/ h 1 12")  # 세로 변 밑변 반폭
    s.g("xLo0", "*/ w 1 4")
    s.g("xHi0", "*/ w 3 4")
    s.g("yLo0", "*/ h 1 4")
    s.g("yHi0", "*/ h 3 4")
    s.g("xLo1", f"+- {rad} bw 0")
    s.g("xHi1", f"+- r 0 xLo1")
    s.g("yLo1", f"+- {rad} bh 0")
    s.g("yHi1", f"+- b 0 yLo1")
    s.g("xLo", "max xLo0 xLo1")
    s.g("xHi", "min xHi0 xHi1")
    s.g("yLo", "max yLo0 yLo1")
    s.g("yHi", "min yHi0 yHi1")
    s.g("bx", "pin xLo xT xHi")
    s.g("by", "pin yLo yT yHi")
    s.g("bx1", "+- bx 0 bw")
    s.g("bx2", "+- bx bw 0")
    s.g("by1", "+- by 0 bh")
    s.g("by2", "+- by bh 0")
    # 변마다 가운데 점: 고른 변이면 꼬리 끝, 아니면 밑변 가운데.
    s.g("bTx0", "?: dy xT bx")
    s.g("bTy0", "?: dy yT b")
    s.g("bTx", "?: horiz bx bTx0")
    s.g("bTy", "?: horiz b bTy0")
    s.g("tTx0", "?: dy bx xT")
    s.g("tTy0", "?: dy t yT")
    s.g("tTx", "?: horiz bx tTx0")
    s.g("tTy", "?: horiz t tTy0")
    s.g("rTx0", "?: dx xT r")
    s.g("rTy0", "?: dx yT by")
    s.g("rTx", "?: horiz rTx0 r")
    s.g("rTy", "?: horiz rTy0 by")
    s.g("lTx0", "?: dx l xT")
    s.g("lTy0", "?: dx by yT")
    s.g("lTx", "?: horiz lTx0 l")
    s.g("lTy", "?: horiz lTy0 by")

    q = 90 * DEG
    corner = rad != "0"

    def arc(start):
        return [["A", rad, rad, str(start), str(q)]] if corner else []

    if corner:
        s.g("lr", f"+- l {rad} 0")
        s.g("rr", f"+- r 0 {rad}")
        s.g("tr", f"+- t {rad} 0")
        s.g("br", f"+- b 0 {rad}")
    lx, rx, ty, by_ = ("lr", "rr", "tr", "br") if corner else ("l", "r", "t", "b")
    return [
        ["M", lx, "t"],
        ["L", "bx1", "t"], ["L", "tTx", "tTy"], ["L", "bx2", "t"], ["L", rx, "t"],
        *arc(270 * DEG),
        ["L", "r", "by1"], ["L", "rTx", "rTy"], ["L", "r", "by2"], ["L", "r", by_],
        *arc(0),
        ["L", "bx2", "b"], ["L", "bTx", "bTy"], ["L", "bx1", "b"], ["L", lx, "b"],
        *arc(90 * DEG),
        ["L", "l", "by2"], ["L", "lTx", "lTy"], ["L", "l", "by1"], ["L", "l", ty],
        *arc(180 * DEG),
        ["Z"],
    ]


def wedge_rect_callout():
    s = Shape(**TAIL_DEFAULT)
    _tail_point(s)
    s.path(_wedge_rect_cmds(s, "0"))
    _tail_handle(s)
    return s


def wedge_round_rect_callout():
    # adj3 = 모서리 반지름(짧은 변의 1/100000), PowerPoint 기본 16667.
    s = Shape(**TAIL_DEFAULT, adj3=16667)
    _tail_point(s)
    s.g("a3", "pin 0 adj3 50000")
    s.g("rad", "*/ ss a3 100000")
    s.path(_wedge_rect_cmds(s, "rad"))
    # 글 영역: 둥근 모서리만큼 조금 들인다(반지름의 약 0.29 = 1 - 1/√2).
    s.g("ins", "*/ rad 29289 100000")
    s.g("il", "+- l ins 0")
    s.g("ir", "+- r 0 ins")
    s.g("it", "+- t ins 0")
    s.g("ib", "+- b 0 ins")
    s.rect = ["il", "it", "ir", "ib"]
    _tail_handle(s)
    # 둥근 정도: 위 변에서 둥근 곳이 끝나는 점을 가로로 끈다.
    s.handle("lr", "t", "adj3", (0, 50000))
    return s


def _ellipse_text_rect(s):
    """타원에 내접하는 가운데 사각형(반지름 × 1/√2)."""
    s.g("idx", "*/ wd2 70711 100000")
    s.g("idy", "*/ hd2 70711 100000")
    s.g("il", "+- hc 0 idx")
    s.g("ir", "+- hc idx 0")
    s.g("it", "+- vc 0 idy")
    s.g("ib", "+- vc idy 0")
    s.rect = ["il", "it", "ir", "ib"]


def wedge_ellipse_callout():
    """타원 몸통 + 꼬리. 꼬리 밑변 두 점은 꼬리 방향에서 ±10°(타원 매개변수 각) 떨어진 타원 위 점."""
    s = Shape(**TAIL_DEFAULT)
    s.g("dx", "*/ w adj1 100000")
    s.g("dy", "*/ h adj2 100000")
    s.g("xT", "+- hc dx 0")
    s.g("yT", "+- vc dy 0")
    s.g("ndx", "*/ dx h 1")
    s.g("ndy", "*/ dy w 1")
    s.g("dir", "at2 ndx ndy")
    s.g("t1", f"+- dir {10 * DEG} 0")
    s.g("t2", f"+- dir 0 {10 * DEG}")
    s.g("ex1", "cos wd2 t1")
    s.g("ey1", "sin hd2 t1")
    s.g("ex2", "cos wd2 t2")
    s.g("ey2", "sin hd2 t2")
    s.g("x1", "+- hc ex1 0")
    s.g("y1", "+- vc ey1 0")
    # 호 각도는 '보이는 각도'라 타원 위 점의 실제 방향으로 준다.
    s.g("a1", "at2 ex1 ey1")
    s.g("a2", "at2 ex2 ey2")
    s.g("sw0", "+- a2 0 a1")
    s.g("sw1", f"+- sw0 {FULL} 0")
    s.g("sw", "?: sw0 sw0 sw1")
    s.path([["M", "xT", "yT"], ["L", "x1", "y1"], ["A", "wd2", "hd2", "a1", "sw"], ["Z"]])
    _ellipse_text_rect(s)
    _tail_handle(s)
    return s


# ── 구름 ─────────────────────────────────────────────────────────────────────
CLOUD_UNIT = 100000  # 구름 경로 자기 좌표계(상자에 늘인다)


def _cloud_cmds():
    """타원 둘레에 크기가 번갈아 다른 혹 11개를 베지어 곡선으로 붙인 구름(경로 좌표 0~100000)."""
    n = 11
    base_rx, base_ry = 0.40, 0.38
    bulge = [0.15, 0.11, 0.14, 0.10, 0.15, 0.12, 0.13, 0.10, 0.15, 0.11, 0.13]
    start = math.radians(-100)
    pts = []
    for i in range(n + 1):
        a = start + 2 * math.pi * i / n
        pts.append((0.5 + base_rx * math.cos(a), 0.5 + base_ry * math.sin(a), a))
    segs = []
    for i in range(n):
        (x0, y0, a0), (x1, y1, a1) = pts[i], pts[i + 1]
        k = bulge[i] * 1.33  # 베지어 조절점을 바깥으로 민 거리(혹 높이 ≈ 0.75 × k)
        # 조절점: 두 끝점에서 바깥(그 자리 반지름 방향)으로, 조금씩 서로 벌려 둥근 혹이 되게.
        c0 = (x0 + k * math.cos(a0 - 0.18), y0 + k * math.sin(a0 - 0.18))
        c1 = (x1 + k * math.cos(a1 + 0.18), y1 + k * math.sin(a1 + 0.18))
        segs.append((c0, c1, (x1, y1)))

    # 곡선 전체가 상자(0~1)를 꽉 채우게 늘인다.
    def bez(p0, c0, c1, p1, t):
        u = 1 - t
        return tuple(u**3 * p0[j] + 3 * u * u * t * c0[j] + 3 * u * t * t * c1[j] + t**3 * p1[j] for j in (0, 1))

    xs, ys = [], []
    p = pts[0][:2]
    for c0, c1, p1 in segs:
        for t in range(21):
            x, y = bez(p, c0, c1, p1, t / 20)
            xs.append(x)
            ys.append(y)
        p = p1
    mx, Mx, my, My = min(xs), max(xs), min(ys), max(ys)

    def fit(q):
        return (str(round((q[0] - mx) / (Mx - mx) * CLOUD_UNIT)), str(round((q[1] - my) / (My - my) * CLOUD_UNIT)))

    cmds = [["M", *fit(pts[0][:2])]]
    for c0, c1, p1 in segs:
        cmds.append(["C", *fit(c0), *fit(c1), *fit(p1)])
    cmds.append(["Z"])
    return cmds


def _cloud_text_rect(s):
    # 혹 안쪽 몸통에 들어가는 가운데 사각형: 폭 63%, 높이 58%.
    s.g("tl", "*/ w 18500 100000")
    s.g("tr", "*/ w 81500 100000")
    s.g("tt", "*/ h 21000 100000")
    s.g("tb", "*/ h 79000 100000")
    s.rect = ["tl", "tt", "tr", "tb"]


def cloud():
    s = Shape()
    s.path(_cloud_cmds(), w=CLOUD_UNIT, h=CLOUD_UNIT)
    _cloud_text_rect(s)
    return s


def cloud_callout():
    """구름 + 꼬리 끝으로 갈수록 작아지는 타원 셋(가장 작은 것이 꼬리 끝)."""
    s = Shape(**TAIL_DEFAULT)
    s.path(_cloud_cmds(), w=CLOUD_UNIT, h=CLOUD_UNIT)
    s.g("dx", "*/ w adj1 100000")
    s.g("dy", "*/ h adj2 100000")
    # 가운데에서 꼬리 끝까지 길이(상자 비율 × 100000).
    s.g("ux", "*/ adj1 1 1")
    s.g("uy", "*/ adj2 1 1")
    s.g("len0", "mod ux uy 0")
    s.g("len", "max len0 1")
    # 거품 셋은 꼬리 끝(가장 작은 것)에서 몸통 쪽으로 반지름만큼 띄워 늘어놓는다 — 겹치지 않는다.
    # 몸통 가장자리(가운데에서 상자 반쯤)까지 자리가 모자라면 거품을 줄인다(최소 40%).
    # 길이·반지름은 상자 비율 × 100000(상자를 정사각형으로 본 자리라 거품은 상자 비율대로 늘어난 타원).
    s.g("room0", "+- len 0 50000")
    s.g("room", "max room0 0")
    s.g("sc0", "*/ room 100000 30000")
    s.g("sc1", "min sc0 100000")
    s.g("sc", "max sc1 40000")
    s.g("xT", "+- hc dx 0")
    s.g("yT", "+- vc dy 0")
    for i, size in ((1, 7000), (2, 4800), (3, 2800)):
        s.g(f"rs{i}", f"*/ sc {size} 100000")
    s.g("sp", "*/ rs3 6 10")
    s.g("d3", "+- len 0 0")
    s.g("d2a", "+- d3 0 rs3")
    s.g("d2b", "+- d2a 0 sp")
    s.g("d2", "+- d2b 0 rs2")
    s.g("d1a", "+- d2 0 rs2")
    s.g("d1b", "+- d1a 0 sp")
    s.g("d1", "+- d1b 0 rs1")
    cmds = []
    for i in (1, 2, 3):
        s.g(f"f{i}", f"*/ d{i} 100000 len")
        s.g(f"cx{i}a", f"*/ dx f{i} 100000")
        s.g(f"cy{i}a", f"*/ dy f{i} 100000")
        s.g(f"cx{i}", f"+- hc cx{i}a 0")
        s.g(f"cy{i}", f"+- vc cy{i}a 0")
        s.g(f"rx{i}", f"*/ w rs{i} 100000")
        s.g(f"ry{i}", f"*/ h rs{i} 100000")
        s.g(f"sx{i}", f"+- cx{i} rx{i} 0")
        cmds += [["M", f"sx{i}", f"cy{i}"], ["A", f"rx{i}", f"ry{i}", "0", str(FULL)], ["Z"]]
    s.path(cmds)
    _cloud_text_rect(s)
    _tail_handle(s)
    return s


# ── 별 ───────────────────────────────────────────────────────────────────────
# adj = 안쪽 꼭짓점 반지름 ÷ 바깥 반지름 × 50000. 기본값은 PowerPoint 와 같게(별마다 다르다).
STAR_DEFAULTS = {4: 12500, 5: 19098, 6: 28868, 8: 38250, 10: 42533, 12: 37500, 16: 37500, 24: 37500, 32: 37500}


def star(n):
    """바깥 꼭짓점이 상자를 꽉 채우게 늘인 n각 별(맨 위 꼭짓점이 위 가운데)."""
    s = Shape(adj=STAR_DEFAULTS[n])
    s.g("a", "pin 0 adj 50000")
    outer = [-math.pi / 2 + 2 * math.pi * k / n for k in range(n)]
    inner = [a + math.pi / n for a in outer]
    xs = [math.cos(a) for a in outer]
    ys = [math.sin(a) for a in outer]
    mx, Mx, my, My = min(xs), max(xs), min(ys), max(ys)
    sx, sy = Mx - mx, My - my

    def k(v):
        return round(v * 100000)

    s.g("ox", f"*/ w {k(-mx / sx)} 100000")  # 별 가운데 자리
    s.g("oy", f"*/ h {k(-my / sy)} 100000")
    cmds = []
    for i, (ao, ai) in enumerate(zip(outer, inner)):
        s.g(f"xo{i}", f"*/ w {k((math.cos(ao) - mx) / sx)} 100000")
        s.g(f"yo{i}", f"*/ h {k((math.sin(ao) - my) / sy)} 100000")
        # 안쪽: 가운데 + 비율(a/50000) × 방향.
        s.g(f"ri{i}x", f"*/ a {k(math.cos(ai) / sx)} 50000")
        s.g(f"ri{i}y", f"*/ a {k(math.sin(ai) / sy)} 50000")
        s.g(f"dxi{i}", f"*/ w ri{i}x 100000")
        s.g(f"dyi{i}", f"*/ h ri{i}y 100000")
        s.g(f"xi{i}", f"+- ox dxi{i} 0")
        s.g(f"yi{i}", f"+- oy dyi{i} 0")
        cmds += [["M" if i == 0 else "L", f"xo{i}", f"yo{i}"], ["L", f"xi{i}", f"yi{i}"]]
    cmds.append(["Z"])
    s.path(cmds)
    # 글 영역: 안쪽 꼭짓점 원에 내접하는 사각형.
    s.g("tx0", f"*/ a {k(0.70711 / sx)} 50000")
    s.g("ty0", f"*/ a {k(0.70711 / sy)} 50000")
    s.g("tx", "*/ w tx0 100000")
    s.g("ty", "*/ h ty0 100000")
    s.g("il", "+- ox 0 tx")
    s.g("ir", "+- ox tx 0")
    s.g("it", "+- oy 0 ty")
    s.g("ib", "+- oy ty 0")
    s.rect = ["il", "it", "ir", "ib"]
    # 뾰족한 정도: 가운데 세로줄 위, 안쪽 반지름 자리. 위아래로만 끈다(adj 가 크면 위로).
    s.g("hy0", f"*/ a {k(1 / sy)} 50000")
    s.g("hy1", "*/ h hy0 100000")
    s.g("hy", "+- oy 0 hy1")
    s.handle("ox", "hy", adj_y="adj", range_y=(0, 50000))
    return s


# ── 기본 도형·블록 화살표·순서도·연결선 (3차) ───────────────────────────────────
# 모두 이 레포가 새로 그린 모양이다. 조절값 이름·기본값만 PowerPoint 와 같게 두려 했고(확인 못 한 것도 있다 — 미확인),
# PPT 에 다른 조절값이 들어 있으면 정의의 av 에 있는 이름만 쓴다(나머지는 무시).

PCT = 100000


def _f(s, axis, frac, name=None):
    """상자 폭(axis 'w')·높이('h') × frac(0~1) 를 이름으로."""
    name = name or f"{axis}{round(frac * PCT)}".replace("-", "m")
    return s.g(name, f"*/ {axis} {round(frac * PCT)} {PCT}")


def _poly(s, pts, **path):
    """(x 비율, y 비율) 점들을 잇는 닫힌 다각형."""
    cmds = []
    for i, (fx, fy) in enumerate(pts):
        cmds.append(["M" if i == 0 else "L", _f(s, "w", fx), _f(s, "h", fy)])
    cmds.append(["Z"])
    s.path(cmds, **path)


def _text_frac(s, l, t, r, b):
    s.rect = [_f(s, "w", l), _f(s, "h", t), _f(s, "w", r), _f(s, "h", b)]


def triangle():
    s = Shape(adj=50000)
    s.g("a", "pin 0 adj 100000")
    s.g("xA", "*/ w a 100000")
    s.path([["M", "xA", "t"], ["L", "r", "b"], ["L", "l", "b"], ["Z"]])
    s.g("il", "*/ xA 1 2")
    s.g("ir0", "+- xA w 0")
    s.g("ir", "*/ ir0 1 2")
    s.rect = ["il", "vc", "ir", "b"]
    s.handle("xA", "t", "adj", (0, 100000))
    return s


def rt_triangle():
    s = Shape()
    _poly(s, [(0, 0), (1, 1), (0, 1)])
    _text_frac(s, 1 / 12, 7 / 12, 7 / 12, 11 / 12)
    return s


def diamond():
    s = Shape()
    _poly(s, [(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
    _text_frac(s, 0.25, 0.25, 0.75, 0.75)
    return s


def parallelogram():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 100000")
    s.g("x2", "*/ ss a 100000")
    s.g("x3", "+- r 0 x2")
    s.path([["M", "x2", "t"], ["L", "r", "t"], ["L", "x3", "b"], ["L", "l", "b"], ["Z"]])
    s.g("il", "*/ x2 1 2")
    s.g("ir", "+- r 0 il")
    s.rect = ["il", "t", "ir", "b"]
    s.handle("x2", "t", "adj", (0, 100000))
    return s


def trapezoid():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 50000")
    s.g("x2", "*/ ss a 100000")
    s.g("x3", "+- r 0 x2")
    s.path([["M", "l", "b"], ["L", "x2", "t"], ["L", "x3", "t"], ["L", "r", "b"], ["Z"]])
    s.g("il", "*/ x2 2 3")
    s.g("ir", "+- r 0 il")
    s.rect = ["il", "vc", "ir", "b"]
    s.handle("x2", "t", "adj", (0, 50000))
    return s


def pentagon():
    s = Shape()
    pts = [(0.5 + 0.5 * math.cos(math.radians(-90 + 72 * k)), math.sin(math.radians(-90 + 72 * k))) for k in range(5)]
    ys = [p[1] for p in pts]
    lo, hi = min(ys), max(ys)
    _poly(s, [(x, (y - lo) / (hi - lo)) for x, y in pts])
    _text_frac(s, 0.19, 0.3, 0.81, 0.92)
    return s


def hexagon():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 50000")
    s.g("x1", "*/ ss a 100000")
    s.g("x2", "+- r 0 x1")
    s.path([["M", "l", "vc"], ["L", "x1", "t"], ["L", "x2", "t"], ["L", "r", "vc"], ["L", "x2", "b"], ["L", "x1", "b"], ["Z"]])
    s.g("il", "*/ x1 1 2")
    s.g("ir", "+- r 0 il")
    s.rect = ["il", "t", "ir", "b"]
    s.handle("x1", "t", "adj", (0, 50000))
    return s


def octagon():
    s = Shape(adj=29289)
    s.g("a", "pin 0 adj 50000")
    s.g("x1", "*/ ss a 100000")
    s.g("x2", "+- r 0 x1")
    s.g("y2", "+- b 0 x1")
    s.path([["M", "l", "x1"], ["L", "x1", "t"], ["L", "x2", "t"], ["L", "r", "x1"], ["L", "r", "y2"],
            ["L", "x2", "b"], ["L", "x1", "b"], ["L", "l", "y2"], ["Z"]])
    s.g("il", "*/ x1 1 2")
    s.g("ir", "+- r 0 il")
    s.g("ib", "+- b 0 il")
    s.rect = ["il", "il", "ir", "ib"]
    s.handle("x1", "t", "adj", (0, 50000))
    return s


def plus():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 50000")
    s.g("x1", "*/ ss a 100000")
    s.g("x2", "+- r 0 x1")
    s.g("y2", "+- b 0 x1")
    s.path([["M", "l", "x1"], ["L", "x1", "x1"], ["L", "x1", "t"], ["L", "x2", "t"], ["L", "x2", "x1"], ["L", "r", "x1"],
            ["L", "r", "y2"], ["L", "x2", "y2"], ["L", "x2", "b"], ["L", "x1", "b"], ["L", "x1", "y2"], ["L", "l", "y2"], ["Z"]])
    s.rect = ["l", "x1", "r", "y2"]
    s.handle("x1", "t", "adj", (0, 50000))
    return s


def frame():
    s = Shape(adj1=12500)
    s.g("a", "pin 0 adj1 50000")
    s.g("x1", "*/ ss a 100000")
    s.g("x2", "+- r 0 x1")
    s.g("y2", "+- b 0 x1")
    # 안쪽 사각형은 반대 방향으로 돌아 구멍이 된다.
    s.path([["M", "l", "t"], ["L", "r", "t"], ["L", "r", "b"], ["L", "l", "b"], ["Z"],
            ["M", "x1", "x1"], ["L", "x1", "y2"], ["L", "x2", "y2"], ["L", "x2", "x1"], ["Z"]])
    s.rect = ["x1", "x1", "x2", "y2"]
    s.handle("x1", "t", "adj1", (0, 50000))
    return s


def can():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 50000")
    s.g("y1", "*/ ss a 200000")
    s.g("y2", "+- y1 y1 0")
    s.g("y3", "+- b 0 y1")
    s.path([["M", "l", "y1"], ["L", "l", "y3"], ["A", "wd2", "y1", str(180 * DEG), str(-180 * DEG)],
            ["L", "r", "y1"], ["A", "wd2", "y1", "0", str(-180 * DEG)], ["Z"]])
    s.path([["M", "l", "y1"], ["A", "wd2", "y1", str(180 * DEG), str(360 * DEG)], ["Z"]], fill="lighten")
    s.rect = ["l", "y2", "r", "y3"]
    s.handle("hc", "y2", adj_y="adj", range_y=(0, 50000))
    return s


def cube():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 100000")
    s.g("dy", "*/ ss a 100000")
    s.g("x4", "+- r 0 dy")
    s.g("y4", "+- b 0 dy")
    s.path([["M", "l", "dy"], ["L", "x4", "dy"], ["L", "x4", "b"], ["L", "l", "b"], ["Z"]])
    s.path([["M", "l", "dy"], ["L", "dy", "t"], ["L", "r", "t"], ["L", "x4", "dy"], ["Z"]], fill="lightenLess")
    s.path([["M", "x4", "dy"], ["L", "r", "t"], ["L", "r", "y4"], ["L", "x4", "b"], ["Z"]], fill="darkenLess")
    s.rect = ["l", "dy", "x4", "b"]
    s.handle("l", "dy", adj_y="adj", range_y=(0, 100000))
    return s


def heart():
    s = Shape()
    u = 100000

    def p(x, y):
        return [str(round(x * u / 100)), str(round(y * u / 100))]
    s.path([["M", *p(50, 28)],
            ["C", *p(50, 10), *p(70, 0), *p(85, 4)],
            ["C", *p(100, 9), *p(102, 35), *p(90, 55)],
            ["C", *p(80, 72), *p(60, 85), *p(50, 100)],
            ["C", *p(40, 85), *p(20, 72), *p(10, 55)],
            ["C", *p(-2, 35), *p(0, 9), *p(15, 4)],
            ["C", *p(30, 0), *p(50, 10), *p(50, 28)],
            ["Z"]], w=u, h=u)
    _text_frac(s, 0.2, 0.2, 0.8, 0.65)
    return s


def lightning_bolt():
    s = Shape()
    _poly(s, [(0.40, 0), (0.70, 0), (0.52, 0.36), (0.78, 0.36), (0.26, 1), (0.40, 0.52), (0.18, 0.52)])
    _text_frac(s, 0.3, 0.35, 0.6, 0.6)
    return s


def sun():
    s = Shape(adj=25000)
    s.g("a", "pin 12500 adj 46875")
    # 해 반지름 비율 = 1 - 2·adj(반너비 대비), 살 밑동 = 그보다 조금 밖.
    s.g("rc", "+- 100000 0 a")
    s.g("rc2", "+- rc 0 a")
    s.g("rb", "+- rc2 12000 0")
    s.g("rxc", "*/ wd2 rc2 100000")
    s.g("ryc", "*/ hd2 rc2 100000")
    s.g("rxb", "*/ wd2 rb 100000")
    s.g("ryb", "*/ hd2 rb 100000")
    cmds = []
    for k in range(8):
        a = k * 45
        for tag, ang, rx, ry in (("t", a, "wd2", "hd2"), ("b1", a - 9, "rxb", "ryb"), ("b2", a + 9, "rxb", "ryb")):
            s.g(f"dx{k}{tag}", f"cos {rx} {ang * DEG}")
            s.g(f"dy{k}{tag}", f"sin {ry} {ang * DEG}")
            s.g(f"x{k}{tag}", f"+- hc dx{k}{tag} 0")
            s.g(f"y{k}{tag}", f"+- vc dy{k}{tag} 0")
        cmds += [["M", f"x{k}t", f"y{k}t"], ["L", f"x{k}b1", f"y{k}b1"], ["L", f"x{k}b2", f"y{k}b2"], ["Z"]]
    s.g("xc", "+- hc rxc 0")
    cmds += [["M", "xc", "vc"], ["A", "rxc", "ryc", "0", str(360 * DEG)], ["Z"]]
    s.path(cmds)
    s.g("tx", "*/ rxc 70711 100000")
    s.g("ty", "*/ ryc 70711 100000")
    s.g("il", "+- hc 0 tx")
    s.g("ir", "+- hc tx 0")
    s.g("it", "+- vc 0 ty")
    s.g("ib", "+- vc ty 0")
    s.rect = ["il", "it", "ir", "ib"]
    s.g("hx", "+- hc 0 rxc")
    s.handle("hx", "vc", "adj", (12500, 46875))
    return s


def moon():
    s = Shape(adj=50000)
    s.g("a", "pin 0 adj 87500")
    s.g("ai", "+- 100000 0 a")
    s.g("wi", "*/ w ai 100000")
    s.g("xh", "+- r 0 wi")
    s.path([["M", "r", "t"], ["A", "w", "hd2", str(270 * DEG), str(-180 * DEG)],
            ["A", "wi", "hd2", str(90 * DEG), str(180 * DEG)], ["Z"]])
    s.g("ir", "*/ xh 9 10")
    s.g("ib", "+- vc hd4 0")
    s.rect = ["wd8", "hd4", "ir", "ib"]
    s.handle("xh", "vc", "adj", (0, 87500))
    return s


def donut():
    s = Shape(adj=25000)
    s.g("a", "pin 0 adj 50000")
    s.g("dr", "*/ ss a 100000")
    s.g("iwd2", "+- wd2 0 dr")
    s.g("ihd2", "+- hd2 0 dr")
    s.path([["M", "l", "vc"], ["A", "wd2", "hd2", str(180 * DEG), str(360 * DEG)], ["Z"],
            ["M", "dr", "vc"], ["A", "iwd2", "ihd2", str(180 * DEG), str(-360 * DEG)], ["Z"]])
    s.g("tx", "*/ wd2 70711 100000")
    s.g("ty", "*/ hd2 70711 100000")
    s.g("il", "+- hc 0 tx")
    s.g("ir", "+- hc tx 0")
    s.g("it", "+- vc 0 ty")
    s.g("ib", "+- vc ty 0")
    s.rect = ["il", "it", "ir", "ib"]
    s.handle("dr", "vc", "adj", (0, 50000))
    return s


def chevron(home=False):
    s = Shape(adj=50000)
    s.g("a", "pin 0 adj 100000")
    s.g("x1", "*/ ss a 100000")
    s.g("x2", "+- r 0 x1")
    cmds = [["M", "l", "t"], ["L", "x2", "t"], ["L", "r", "vc"], ["L", "x2", "b"], ["L", "l", "b"]]
    if not home:
        cmds.append(["L", "x1", "vc"])
    cmds.append(["Z"])
    s.path(cmds)
    s.rect = ["l" if home else "x1", "t", "x2", "b"]
    s.handle("x2", "t", "adj", (0, 100000))
    return s


def _arrow_h(s, left_head, right_head):
    """가로 블록 화살표. adj1 = 몸통 두께(높이 대비), adj2 = 머리 길이(짧은 변 대비)."""
    s.g("a1", "pin 0 adj1 100000")
    s.g("a2", "pin 0 adj2 100000")
    s.g("dy1", "*/ h a1 200000")
    s.g("y1", "+- vc 0 dy1")
    s.g("y2", "+- vc dy1 0")
    s.g("dx2", "*/ ss a2 100000")
    s.g("xR", "+- r 0 dx2")
    s.g("xL", "+- l dx2 0")
    x_start = "xL" if left_head else "l"
    x_end = "xR" if right_head else "r"
    cmds = [["M", x_start, "y1"], ["L", x_end, "y1"]]
    cmds += [["L", "xR", "t"], ["L", "r", "vc"], ["L", "xR", "b"], ["L", "xR", "y2"]] if right_head else [["L", "r", "y2"]]
    cmds += [["L", x_start, "y2"]]
    cmds += [["L", "xL", "b"], ["L", "l", "vc"], ["L", "xL", "t"], ["Z"]] if left_head else [["L", "l", "y1"], ["Z"]]
    if not left_head:
        cmds = cmds[:-2] + [["Z"]]
    s.path(cmds)
    s.rect = [x_start, "y1", x_end, "y2"]
    hx = "xR" if right_head else "xL"
    s.handle(hx, "y1", "adj2", (0, 100000), "adj1", (0, 100000))


def _arrow_v(s, up_head, down_head):
    s.g("a1", "pin 0 adj1 100000")
    s.g("a2", "pin 0 adj2 100000")
    s.g("dx1", "*/ w a1 200000")
    s.g("x1", "+- hc 0 dx1")
    s.g("x2", "+- hc dx1 0")
    s.g("dy2", "*/ ss a2 100000")
    s.g("yB", "+- b 0 dy2")
    s.g("yT", "+- t dy2 0")
    y_start = "yT" if up_head else "t"
    y_end = "yB" if down_head else "b"
    cmds = [["M", "x1", y_start]]
    if up_head:
        cmds = [["M", "x1", "yT"], ["L", "l", "yT"], ["L", "hc", "t"], ["L", "r", "yT"], ["L", "x2", "yT"]]
    else:
        cmds = [["M", "x1", "t"], ["L", "x2", "t"]]
    if down_head:
        cmds += [["L", "x2", "yB"], ["L", "r", "yB"], ["L", "hc", "b"], ["L", "l", "yB"], ["L", "x1", "yB"]]
    else:
        cmds += [["L", "x2", "b"], ["L", "x1", "b"]]
    cmds.append(["Z"])
    s.path(cmds)
    s.rect = ["x1", y_start, "x2", y_end]
    hy = "yB" if down_head else "yT"
    s.handle("x1", hy, "adj1", (0, 100000), "adj2", (0, 100000))


def block_arrow(kind):
    s = Shape(adj1=50000, adj2=50000)
    if kind == "right":
        _arrow_h(s, False, True)
    elif kind == "left":
        _arrow_h(s, True, False)
    elif kind == "leftRight":
        _arrow_h(s, True, True)
    elif kind == "up":
        _arrow_v(s, True, False)
    elif kind == "down":
        _arrow_v(s, False, True)
    else:
        _arrow_v(s, True, True)
    return s


def snip1_rect():
    s = Shape(adj=16667)
    s.g("a", "pin 0 adj 50000")
    s.g("dx", "*/ ss a 100000")
    s.g("x1", "+- r 0 dx")
    s.path([["M", "l", "t"], ["L", "x1", "t"], ["L", "r", "dx"], ["L", "r", "b"], ["L", "l", "b"], ["Z"]])
    s.g("it", "*/ dx 1 2")
    s.rect = ["l", "it", "r", "b"]
    s.handle("x1", "t", "adj", (0, 50000))
    return s


def round1_rect():
    s = Shape(adj=16667)
    s.g("a", "pin 0 adj 50000")
    s.g("dx", "*/ ss a 100000")
    s.g("x1", "+- r 0 dx")
    s.path([["M", "l", "t"], ["L", "x1", "t"], ["A", "dx", "dx", str(270 * DEG), str(90 * DEG)],
            ["L", "r", "b"], ["L", "l", "b"], ["Z"]])
    s.g("it", "*/ dx 29289 100000")
    s.g("ir", "+- r 0 it")
    s.rect = ["l", "it", "ir", "b"]
    s.handle("x1", "t", "adj", (0, 50000))
    return s


def round2_same_rect():
    s = Shape(adj1=16667, adj2=0)
    s.g("a1", "pin 0 adj1 50000")
    s.g("a2", "pin 0 adj2 50000")
    s.g("tx", "*/ ss a1 100000")
    s.g("bx", "*/ ss a2 100000")
    s.g("tr", "+- r 0 tx")
    s.g("br", "+- r 0 bx")
    s.g("by", "+- b 0 bx")
    s.path([["M", "tx", "t"], ["L", "tr", "t"], ["A", "tx", "tx", str(270 * DEG), str(90 * DEG)],
            ["L", "r", "by"], ["A", "bx", "bx", "0", str(90 * DEG)],
            ["L", "bx", "b"], ["A", "bx", "bx", str(90 * DEG), str(90 * DEG)],
            ["L", "l", "tx"], ["A", "tx", "tx", str(180 * DEG), str(90 * DEG)], ["Z"]])
    s.g("it", "*/ tx 29289 100000")
    s.rect = ["it", "it", "r", "b"]
    s.handle("tr", "t", "adj1", (0, 50000))
    return s


def plaque():
    s = Shape(adj=16667)
    s.g("a", "pin 0 adj 50000")
    s.g("x1", "*/ ss a 100000")
    s.g("x2", "+- r 0 x1")
    s.g("y2", "+- b 0 x1")
    q = 90 * DEG
    s.path([["M", "l", "x1"], ["A", "x1", "x1", str(90 * DEG), str(-q)],
            ["L", "x2", "t"], ["A", "x1", "x1", str(180 * DEG), str(-q)],
            ["L", "r", "y2"], ["A", "x1", "x1", str(270 * DEG), str(-q)],
            ["L", "x1", "b"], ["A", "x1", "x1", "0", str(-q)], ["Z"]])
    s.g("in", "*/ x1 70711 100000")
    s.g("ir", "+- r 0 in")
    s.g("ib", "+- b 0 in")
    s.rect = ["in", "in", "ir", "ib"]
    s.handle("x1", "t", "adj", (0, 50000))
    return s


def flow_terminator():
    s = Shape()
    s.g("rr", "min hd2 wd2")
    s.g("x2", "+- r 0 rr")
    s.path([["M", "rr", "t"], ["L", "x2", "t"], ["A", "rr", "hd2", str(270 * DEG), str(180 * DEG)],
            ["L", "rr", "b"], ["A", "rr", "hd2", str(90 * DEG), str(180 * DEG)], ["Z"]])
    s.g("il", "*/ rr 29289 100000")
    s.g("ir", "+- r 0 il")
    s.rect = ["il", "t", "ir", "b"]
    return s


def flow_document():
    s = Shape()
    u = 100000

    def p(x, y):
        return [str(round(x * u / 100)), str(round(y * u / 100))]
    s.path([["M", *p(0, 0)], ["L", *p(100, 0)], ["L", *p(100, 80)],
            ["C", *p(80, 66), *p(62, 72), *p(48, 84)],
            ["C", *p(34, 96), *p(16, 100), *p(0, 90)], ["Z"]], w=u, h=u)
    _text_frac(s, 0, 0, 1, 0.8)
    return s


def flow_predefined():
    s = Shape()
    _poly(s, [(0, 0), (1, 0), (1, 1), (0, 1)])
    x1, x2 = _f(s, "w", 1 / 8), _f(s, "w", 7 / 8)
    s.path([["M", x1, "t"], ["L", x1, "b"], ["M", x2, "t"], ["L", x2, "b"]], fill="none")
    s.rect = [x1, "t", x2, "b"]
    return s


def flow_alt_process():
    s = Shape()
    s.g("rr", "*/ ss 1 6")
    s.g("x2", "+- r 0 rr")
    s.g("y2", "+- b 0 rr")
    q = 90 * DEG
    s.path([["M", "rr", "t"], ["L", "x2", "t"], ["A", "rr", "rr", str(270 * DEG), str(q)],
            ["L", "r", "y2"], ["A", "rr", "rr", "0", str(q)],
            ["L", "rr", "b"], ["A", "rr", "rr", str(90 * DEG), str(q)],
            ["L", "l", "rr"], ["A", "rr", "rr", str(180 * DEG), str(q)], ["Z"]])
    return s


def flow_connector():
    s = Shape()
    s.path([["M", "l", "vc"], ["A", "wd2", "hd2", str(180 * DEG), str(360 * DEG)], ["Z"]])
    _text_frac(s, 0.15, 0.15, 0.85, 0.85)
    return s


# ── 연결선(채우기 없는 열린 경로) ─────────────────────────────────────────────

def _connector(s, cmds):
    s.path(cmds, fill="none")


def bent_connector(n):
    if n == 2:
        s = Shape()
        _connector(s, [["M", "l", "t"], ["L", "r", "t"], ["L", "r", "b"]])
        return s
    s = Shape(**{f"adj{i}": 50000 for i in range(1, n - 1)})
    s.g("x1", "*/ w adj1 100000")
    if n == 3:
        _connector(s, [["M", "l", "t"], ["L", "x1", "t"], ["L", "x1", "b"], ["L", "r", "b"]])
        s.handle("x1", "vc", "adj1", TAIL_RANGE)
        return s
    s.g("y2", "*/ h adj2 100000")
    if n == 4:
        _connector(s, [["M", "l", "t"], ["L", "x1", "t"], ["L", "x1", "y2"], ["L", "r", "y2"], ["L", "r", "b"]])
        s.g("hx", "*/ x1 1 1")
        s.g("hy0", "+- t y2 0")
        s.g("hy", "*/ hy0 1 2")
        s.handle("x1", "hy", "adj1", TAIL_RANGE)
        s.g("hx2", "+- x1 r 0")
        s.g("hx2h", "*/ hx2 1 2")
        s.handle("hx2h", "y2", adj_y="adj2", range_y=TAIL_RANGE)
        return s
    s.g("x3", "*/ w adj3 100000")
    _connector(s, [["M", "l", "t"], ["L", "x1", "t"], ["L", "x1", "y2"], ["L", "x3", "y2"], ["L", "x3", "b"], ["L", "r", "b"]])
    s.g("hy0", "*/ y2 1 2")
    s.handle("x1", "hy0", "adj1", TAIL_RANGE)
    s.g("hx2", "+- x1 x3 0")
    s.g("hx2h", "*/ hx2 1 2")
    s.handle("hx2h", "y2", adj_y="adj2", range_y=TAIL_RANGE)
    s.g("hy3a", "+- y2 b 0")
    s.g("hy3", "*/ hy3a 1 2")
    s.handle("x3", "hy3", "adj3", TAIL_RANGE)
    return s


def curved_connector(n):
    if n == 2:
        s = Shape()
        _connector(s, [["M", "l", "t"], ["C", "wd2", "t", "r", "hd2", "r", "b"]])
        return s
    s = Shape(**{f"adj{i}": 50000 for i in range(1, n - 1)})
    s.g("x1", "*/ w adj1 100000")
    s.g("x2", "*/ x1 1 2")
    s.g("x3a", "+- r x1 0")
    s.g("x3", "*/ x3a 1 2")
    if n == 3:
        # 두 번째 곡선의 첫 조절점은 가운데 아래 1/4(hd4 의 거울).
        s.g("y3", "+- vc hd4 0")
        _connector(s, [["M", "l", "t"], ["C", "x2", "t", "x1", "hd4", "x1", "vc"],
                       ["C", "x1", "y3", "x3", "b", "r", "b"]])
        s.handle("x1", "vc", "adj1", TAIL_RANGE)
        return s
    s.g("y2", "*/ h adj2 100000")
    s.g("y1", "*/ y2 1 2")
    s.g("y3a", "+- y2 b 0")
    s.g("y3", "*/ y3a 1 2")
    if n == 4:
        s.g("x4", "+- x1 r 0")
        s.g("x5", "*/ x4 1 2")
        _connector(s, [["M", "l", "t"], ["C", "x2", "t", "x1", "y1", "x1", "y1"],
                       ["C", "x1", "y2", "x5", "y2", "x5", "y2"],
                       ["C", "r", "y2", "r", "y3", "r", "b"]])
        s.handle("x1", "y1", "adj1", TAIL_RANGE)
        s.handle("x5", "y2", adj_y="adj2", range_y=TAIL_RANGE)
        return s
    s.g("x6", "*/ w adj3 100000")
    s.g("x7a", "+- x1 x6 0")
    s.g("x7", "*/ x7a 1 2")
    s.g("x8a", "+- x6 r 0")
    s.g("x8", "*/ x8a 1 2")
    _connector(s, [["M", "l", "t"], ["C", "x2", "t", "x1", "y1", "x1", "y1"],
                   ["C", "x1", "y2", "x7", "y2", "x7", "y2"],
                   ["C", "x6", "y2", "x6", "y3", "x6", "y3"],
                   ["C", "x6", "b", "x8", "b", "r", "b"]])
    s.handle("x1", "y1", "adj1", TAIL_RANGE)
    s.handle("x7", "y2", adj_y="adj2", range_y=TAIL_RANGE)
    s.handle("x6", "y3", "adj3", TAIL_RANGE)
    return s



def _rect_shape():
    s = Shape()
    _poly(s, [(0, 0), (1, 0), (1, 1), (0, 1)])
    return s


def _flow_io():
    s = Shape()
    _poly(s, [(0.2, 0), (1, 0), (0.8, 1), (0, 1)])
    _text_frac(s, 0.2, 0, 0.8, 1)
    return s


def _flow_manual_input():
    s = Shape()
    _poly(s, [(0, 0.2), (1, 0), (1, 1), (0, 1)])
    _text_frac(s, 0, 0.2, 1, 1)
    return s


def _flow_preparation():
    s = Shape()
    _poly(s, [(0, 0.5), (0.2, 0), (0.8, 0), (1, 0.5), (0.8, 1), (0.2, 1)])
    _text_frac(s, 0.2, 0, 0.8, 1)
    return s


def build():
    shapes = {
        "wedgeRectCallout": wedge_rect_callout(),
        "wedgeRoundRectCallout": wedge_round_rect_callout(),
        "wedgeEllipseCallout": wedge_ellipse_callout(),
        "cloud": cloud(),
        "cloudCallout": cloud_callout(),
        **{f"star{n}": star(n) for n in STAR_DEFAULTS},
        "triangle": triangle(),
        "rtTriangle": rt_triangle(),
        "diamond": diamond(),
        "parallelogram": parallelogram(),
        "trapezoid": trapezoid(),
        "pentagon": pentagon(),
        "hexagon": hexagon(),
        "octagon": octagon(),
        "plus": plus(),
        "frame": frame(),
        "can": can(),
        "cube": cube(),
        "heart": heart(),
        "lightningBolt": lightning_bolt(),
        "sun": sun(),
        "moon": moon(),
        "donut": donut(),
        "chevron": chevron(),
        "homePlate": chevron(home=True),
        "rightArrow": block_arrow("right"),
        "leftArrow": block_arrow("left"),
        "upArrow": block_arrow("up"),
        "downArrow": block_arrow("down"),
        "leftRightArrow": block_arrow("leftRight"),
        "upDownArrow": block_arrow("upDown"),
        "snip1Rect": snip1_rect(),
        "round1Rect": round1_rect(),
        "round2SameRect": round2_same_rect(),
        "plaque": plaque(),
        "flowChartProcess": _rect_shape(),
        "flowChartAlternateProcess": flow_alt_process(),
        "flowChartDecision": diamond(),
        "flowChartTerminator": flow_terminator(),
        "flowChartDocument": flow_document(),
        "flowChartPredefinedProcess": flow_predefined(),
        "flowChartConnector": flow_connector(),
        "flowChartInputOutput": _flow_io(),
        "flowChartManualInput": _flow_manual_input(),
        "flowChartPreparation": _flow_preparation(),
        **{f"bentConnector{n}": bent_connector(n) for n in (2, 3, 4, 5)},
        **{f"curvedConnector{n}": curved_connector(n) for n in (2, 3, 4, 5)},
    }
    return {name: s.json() for name, s in shapes.items()}


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent.parent / "assets/shapes/preset_shapes.json")
    data = build()
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(data, ensure_ascii=True, separators=(",", ":"), sort_keys=True) + "\n")
    print(f"{len(data)}개 도형 → {out} ({out.stat().st_size // 1024}KB)")


if __name__ == "__main__":
    main()
