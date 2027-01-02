"""PPTX 슬라이드 → 슬라이드 편집 페이지 요소(page_elements) — `ppt_tool layout <pptx> <out_dir>`.

받을 수 있는 것(글 상자·자리표시자 글·사각형·둥근 사각형·타원·선·화살표·png/jpg 그림·표, 그것만 든 그룹)은
요소 JSON 으로 내고, 나머지(차트·SmartArt·회전·그라데이션·다른 모양·효과 그림 …)는 슬라이드에 남긴 채
"요소로 바꾼 것을 지운 사본"을 기존 굽기 경로로 구워 슬라이드마다 배경 PNG 로 쓴다(두 번 굽기).
요소 JSON 키는 lib/src/features/praise/domain/page_element.dart, 글 서식은 page_rich_text.dart 와 같다.
출력 계약: planning/ppt-style-editor/shapes-contract.md
"""
import colorsys
import copy
import functools
import io
import itertools
import json
import os
import struct
import sys
import tempfile
import uuid
from pathlib import Path

from lxml import etree

from drawing_geometry import custom_geometry, preset_names
from pptx import Presentation

_A = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
_P = "{http://schemas.openxmlformats.org/presentationml/2006/main}"
_R = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
_RT_THEME = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme"
_RT_TABLE_STYLES = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/tableStyles"

CANVAS_W, CANVAS_H = 1920, 1080
CANVAS_ASPECT = CANVAS_W / CANVAS_H
BASE_PT = 540  # 앱 글자 크기 기준: 슬라이드 높이 = 540pt
EMU_PER_PT = 12700
MIN_FONT, MAX_FONT = 8, 300  # PageTextElement.minFontSize·maxFontSize
MAX_STROKE = 40  # PageShapeElement.maxStrokeWidth
DEFAULT_INSETS = (91440, 45720, 91440, 45720)  # l, t, r, b (EMU) — PPT 기본
APP_INSET = [7.2, 3.6, 7.2, 3.6]  # 앱 도형 안쪽 여백 기본값(540pt 기준 pt) — 같으면 `inset` 을 안 쓴다
_SHAPES = {"rect": "rect", "roundRect": "round_rect", "ellipse": "ellipse"}
# 그 밖의 프리셋(말풍선·구름·별 …)은 앱이 정의를 계산해 그리는 특수 모양(`geom`) — 앱 에셋에 있는 이름만.
_PRESETS = preset_names()
_LINE_GEOMS = {"line", "straightConnector1"}
_IMAGE_EXTS = {"png": "png", "jpg": "jpg", "jpeg": "jpg"}
_ALIGN = {"l": "left", "ctr": "center", "r": "right"}
_VALIGN = {"ctr": "middle", "b": "bottom"}
_GRAPHIC_KINDS = {"table": "table", "chart": "chart", "diagram": "smartart", "ole": "ole"}
_PRESET_COLORS = {
    "black": "000000", "white": "FFFFFF", "red": "FF0000", "green": "008000", "blue": "0000FF",
    "yellow": "FFFF00", "gray": "808080", "grey": "808080", "orange": "FFA500", "purple": "800080",
    "cyan": "00FFFF", "magenta": "FF00FF", "darkGray": "A9A9A9", "lightGray": "D3D3D3", "navy": "000080",
}
# 앱에 늘 있는 글꼴(pubspec 3종 + assets/fonts/free). 글꼴을 더하면 여기도.
APP_FONTS = {
    "Pretendard", "NanumGothic", "NanumMyeongjo", "Black Han Sans", "Do Hyeon", "Gothic A1",
    "IBM Plex Sans KR", "Jua", "Nanum Pen Script", "Nanum Pen",
}


def _local(tag):
    return tag.split("}")[-1] if isinstance(tag, str) else ""


def _int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


# ── 색 ────────────────────────────────────────────────────────────────

class _Theme:
    def __init__(self, master):
        theme = etree.fromstring(master.part.part_related_by(_RT_THEME).blob)
        self.colors = {}
        scheme = theme.find(f".//{_A}clrScheme")
        for slot in scheme if scheme is not None else ():
            child = slot[0] if len(slot) else None
            if child is not None:
                value = child.get("lastClr") if _local(child.tag) == "sysClr" else child.get("val")
                if value:
                    self.colors[_local(slot.tag)] = value.upper()
        self.fonts = {}
        for key, tag in (("mj", "majorFont"), ("mn", "minorFont")):
            node = theme.find(f".//{_A}{tag}")
            if node is None:
                continue
            latin = node.find(f"{_A}latin")
            ea = node.find(f"{_A}ea")
            hang = next((f.get("typeface") for f in node.findall(f"{_A}font") if f.get("script") == "Hang"), None)
            self.fonts[key] = {
                "lt": latin.get("typeface") if latin is not None else "",
                # ea 가 비면 PowerPoint 는 언어별 글꼴(Hang)을 쓴다.
                "ea": (ea.get("typeface") if ea is not None else "") or hang or "",
            }
        fmt = theme.find(f".//{_A}fmtScheme")
        def styles(tag):
            node = fmt.find(f"{_A}{tag}") if fmt is not None else None
            return list(node) if node is not None else []
        self.fill_styles = styles("fillStyleLst")
        self.bg_fill_styles = styles("bgFillStyleLst")
        self.line_styles = styles("lnStyleLst")


def _hls_apply(rgb, fn):
    h, l, s = colorsys.rgb_to_hls(*rgb)
    h, l, s = fn(h, l, s)
    return colorsys.hls_to_rgb(h, min(max(l, 0), 1), min(max(s, 0), 1))


def _to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _to_srgb(c):
    return c * 12.92 if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


class _Colors:
    """schemeClr 를 이 슬라이드의 색 대응(clrMap)·테마로 푼다."""

    def __init__(self, theme, clr_map):
        self.theme = theme
        self.map = clr_map

    def resolve(self, node, ph=None):
        """색 요소(srgbClr 등) → ('#RRGGBB', alpha) 또는 None."""
        kind = _local(node.tag)
        alpha = 1.0
        if kind == "srgbClr":
            hex_ = node.get("val")
        elif kind == "sysClr":
            hex_ = node.get("lastClr") or ("000000" if node.get("val") == "windowText" else "FFFFFF")
        elif kind == "prstClr":
            hex_ = _PRESET_COLORS.get(node.get("val"))
        elif kind == "schemeClr":
            val = node.get("val")
            if val == "phClr":
                if ph is None:
                    return None
                hex_, alpha = ph[0][1:], ph[1]
            else:
                hex_ = self.theme.colors.get(self.map.get(val, val))
        elif kind == "scrgbClr":
            hex_ = "".join(f"{round(min(max(_to_srgb(_int(node.get(k)) / 100000), 0), 1) * 255):02X}" for k in "rgb")
        elif kind == "hslClr":
            r, g, b = colorsys.hls_to_rgb(_int(node.get("hue")) / 21600000, _int(node.get("lum")) / 100000, _int(node.get("sat")) / 100000)
            hex_ = "".join(f"{round(c * 255):02X}" for c in (r, g, b))
        else:
            return None
        if not hex_ or len(hex_) != 6:
            return None
        rgb = tuple(int(hex_[i:i + 2], 16) / 255 for i in (0, 2, 4))
        for mod in node:
            m, v = _local(mod.tag), _int(mod.get("val"), 100000) / 100000
            if m == "lumMod":
                rgb = _hls_apply(rgb, lambda h, l, s: (h, l * v, s))
            elif m == "lumOff":
                rgb = _hls_apply(rgb, lambda h, l, s: (h, l + v, s))
            elif m == "satMod":
                rgb = _hls_apply(rgb, lambda h, l, s: (h, l, s * v))
            elif m == "shade":  # 검정·흰색 섞기는 선형 RGB 에서(PowerPoint·LibreOffice 와 같게)
                rgb = tuple(_to_srgb(_to_linear(c) * v) for c in rgb)
            elif m == "tint":
                rgb = tuple(_to_srgb(_to_linear(c) * v + 1 - v) for c in rgb)
            elif m == "alpha":
                alpha = v
            elif m == "alphaMod":
                alpha *= v
            # ponytail: hueOff·gamma 등 드문 변형은 무시 — 색이 조금 다를 수 있다.
        return "#" + "".join(f"{round(min(max(c, 0), 1) * 255):02X}" for c in rgb), min(max(alpha, 0), 1)

    def first(self, parent, ph=None):
        """parent 안 첫 색 요소를 푼다."""
        if parent is None:
            return None
        for child in parent:
            if _local(child.tag).endswith("Clr"):
                return self.resolve(child, ph)
        return None


# ── 글 상속 ───────────────────────────────────────────────────────────

def _ph_info(el):
    ph = el.find(f"./{_P}nvSpPr/{_P}nvPr/{_P}ph")
    if ph is None:
        ph = el.find(f"./*/{_P}nvPr/{_P}ph")
    if ph is None:
        return None
    return ph.get("type") or "obj", ph.get("idx") or "0"


_MASTER_PH = {"ctrTitle": "title", "title": "title", "dt": "dt", "ftr": "ftr", "sldNum": "sldNum"}


def _find_ph(tree_root, ph_type, idx, by_idx):
    for el in tree_root.iter(f"{_P}sp"):
        info = _ph_info(el)
        if info is None:
            continue
        if by_idx and info[1] == idx and idx != "0":
            return el
        if not by_idx or idx == "0":
            want = _MASTER_PH.get(ph_type, "body")
            if _MASTER_PH.get(info[0], "body") == want:
                return el
    return None


class _Slide:
    """한 슬라이드를 풀 때 필요한 것(테마·색 대응·레이아웃·마스터·기본 글 스타일)."""

    def __init__(self, prs, slide, theme_cache):
        layout = slide.slide_layout
        master = layout.slide_master
        key = id(master)
        if key not in theme_cache:
            theme_cache[key] = _Theme(master)
        self.theme = theme_cache[key]
        base_map = master._element.find(f"{_P}clrMap")
        clr_map = dict(base_map.attrib) if base_map is not None else {"bg1": "lt1", "tx1": "dk1", "bg2": "lt2", "tx2": "dk2"}
        for owner in (layout._element, slide._element):
            override = owner.find(f"{_P}clrMapOvr/{_A}overrideClrMapping")
            if override is not None:
                clr_map = dict(override.attrib)
        self.colors = _Colors(self.theme, clr_map)
        self.slide = slide
        self.prs_part = prs.part
        self.source_dir = getattr(prs, "_ws_source_dir", None)
        self.layout_root = layout._element
        self.master_root = master._element
        self.default_text = prs.part._element.find(f"{_P}defaultTextStyle")
        self.tx_styles = master._element.find(f"{_P}txStyles")

    def placeholder_chain(self, el):
        """자리표시자면 (레이아웃 것, 마스터 것). 아니면 (None, None)."""
        info = _ph_info(el)
        if info is None:
            return None, None
        layout_ph = _find_ph(self.layout_root, info[0], info[1], by_idx=True)
        master_type = _ph_info(layout_ph)[0] if layout_ph is not None else info[0]
        return layout_ph, _find_ph(self.master_root, master_type, "0", by_idx=False)

    def level_styles(self, el, level):
        """글 서식을 찾을 lvlNpPr 들(가까운 것부터) + 도형 style fontRef."""
        tag = f"{_A}lvl{level + 1}pPr"
        out = []
        def add(owner):
            if owner is None:
                return
            node = owner.find(f"{_P}txBody/{_A}lstStyle/{tag}")
            if node is not None:
                out.append(node)
        add(el)
        layout_ph, master_ph = self.placeholder_chain(el)
        info = _ph_info(el)
        if info is not None:
            add(layout_ph)
            add(master_ph)
            if self.tx_styles is not None:
                kind = _MASTER_PH.get(info[0], "body")
                style = {"title": "titleStyle", "body": "bodyStyle"}.get(kind, "otherStyle")
                node = self.tx_styles.find(f"{_P}{style}/{tag}")
                if node is not None:
                    out.append(node)
        else:
            if self.default_text is not None:
                node = self.default_text.find(tag)
                if node is not None:
                    out.append(node)
            if self.tx_styles is not None:
                node = self.tx_styles.find(f"{_P}otherStyle/{tag}")
                if node is not None:
                    out.append(node)
        return out

    def body_pr(self, el):
        """bodyPr 들(가까운 것부터, 자리표시자는 레이아웃·마스터까지)."""
        out = [el.find(f"{_P}txBody/{_A}bodyPr")]
        out += [ph.find(f"{_P}txBody/{_A}bodyPr") for ph in self.placeholder_chain(el) if ph is not None]
        return [b for b in out if b is not None]

    def xfrm(self, el):
        """도형 자리(EMU, 자기 좌표계). 자리표시자는 레이아웃·마스터에서 물려받는다."""
        for owner in (el, *self.placeholder_chain(el)):
            if owner is None:
                continue
            x = owner.find(f"{_P}spPr/{_A}xfrm")
            if x is None:
                x = owner.find(f"{_P}grpSpPr/{_A}xfrm")
            if x is None:
                x = owner.find(f"{_P}xfrm")
            if x is not None and x.find(f"{_A}off") is not None and x.find(f"{_A}ext") is not None:
                return x
        return None

    def font(self, typeface):
        if typeface and typeface.startswith("+"):
            # +mj-lt, +mn-ea … (cs 는 latin 으로)
            group, _, script = typeface[1:].partition("-")
            fonts = self.theme.fonts.get(group, {})
            return fonts.get("ea" if script == "ea" else "lt") or fonts.get("lt") or None
        return typeface or None


def _first_attr(nodes, attr):
    for n in nodes:
        if n is not None and n.get(attr) is not None:
            return n.get(attr)
    return None


def _is_east_asian(text):
    return any(
        0xAC00 <= o <= 0xD7A3 or 0x1100 <= o <= 0x11FF or 0x3130 <= o <= 0x318F
        or 0x3040 <= o <= 0x30FF or 0x4E00 <= o <= 0x9FFF
        for o in map(ord, text)
    )


def _text_effects(ctx, nodes, size_scale):
    """글자 꾸밈 → (앱 글자 서식 {outline·glow·text_shadow}, 못 옮긴 것 있음). 값은 빈칸으로 나눈 글(page_rich_text.dart pageTextShadows)."""
    out, lost = {}, nodes[0] is not None and nodes[0].find(f"{_A}gradFill") is not None
    pt = lambda v: _fmt(_int(v) / EMU_PER_PT * size_scale)
    first = lambda tag: next((n.find(f"{_A}{tag}") for n in nodes if n is not None and n.find(f"{_A}{tag}") is not None), None)
    ln = first("ln")
    if ln is not None and ln.find(f"{_A}noFill") is None:
        color = ctx.colors.first(ln.find(f"{_A}solidFill")) if ln.find(f"{_A}solidFill") is not None else None
        if color is not None:
            out["outline"] = f"{color[0]} {_fmt(color[1])} {pt(ln.get('w', 9525))}"
        else:
            lost = lost or len(ln) > 0
    for node in first("effectLst") if first("effectLst") is not None else ():
        kind, color = _local(node.tag), ctx.colors.first(node)
        if kind == "glow" and color is not None:
            if _int(node.get("rad")):  # 반지름 없는 번짐은 안 보인다
                out["glow"] = f"{color[0]} {_fmt(color[1])} {pt(node.get('rad'))}"
        elif kind == "outerShdw" and color is not None:
            out["text_shadow"] = " ".join([color[0], _fmt(color[1]), pt(node.get("blurRad")), pt(node.get("dist")),
                                           _fmt(_int(node.get("dir")) / 60000 % 360)])
        else:
            lost = True
    return out, lost


def _fmt(value):
    return f"{value:.2f}".rstrip("0").rstrip(".")


LINE_EM = 1.2  # PowerPoint 한 줄 높이 = 글자 크기 × 1.2. 글꼴과 상관없다(글에 맞춘 상자 높이로 확인: 맑은 고딕·Arial·나눔손글씨 모두 1.21)


def _spacing(pnodes, tag):
    """문단 간격 lnSpc·spcBef·spcAft → (비율, None) | (None, pt) | None."""
    node = next((n.find(f"{_A}{tag}/*") for n in pnodes if n is not None and n.find(f"{_A}{tag}/*") is not None), None)
    if node is None:
        return None
    value = _int(node.get("val"))
    return (None, value / 100) if _local(node.tag) == "spcPts" else (value / 100000, None)


def _line_pitch(space, size):
    """줄 간격 (비율, pt, 줄 앞 간격 pt) → 크기 size 인 줄의 (줄 높이, 앞 간격) pt."""
    ratio, points, before = space
    return (points if points is not None else LINE_EM * ratio * size), before


def _auto_number(kind, n):
    """PPT 자동 번호(buAutoNum type) n 번째에 보이는 글자. 모르는 모양은 아라비아 숫자."""
    if kind.startswith("circleNum") and 1 <= n <= 20:
        return chr(0x2460 + n - 1)
    text = str(n)
    if kind.startswith("alpha"):
        text = chr(ord("a") + (n - 1) % 26) * ((n - 1) // 26 + 1)
    elif kind.startswith("roman"):
        text, rest = "", n
        for value, mark in ((1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"),
                            (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")):
            text += mark * (rest // value)
            rest %= value
    if kind.startswith(("alphaUc", "romanUc")):
        text = text.upper()
    if kind.endswith("ParenBoth"):
        return f"({text})"
    return text + (")" if kind.endswith("ParenR") else "." if kind.endswith("Period") else "")


def _read_text(ctx, el, font_scale, size_scale, reduction=0):
    """도형 글 → (줄 목록 [(spans, list, space)], space = (줄 간격 비율, 정한 pt, 줄 앞 간격 pt), list = "bullet" | 감긴 줄 앞 빈칸 수(번호 줄, 음수 = 번호 없이 이어진 줄) | None, 첫 문단 정렬, 효과 있음). span = (글, 서식 dict)."""
    body = el.find(f"{_P}txBody")
    if body is None:
        return [], "left", False
    style_ref = el.find(f"{_P}style/{_A}fontRef")
    lines, align, effect = [], None, False
    after = None  # 앞 문단 뒤 간격(pt). 첫 문단 앞·마지막 문단 뒤 간격은 안 보인다
    counters = {}  # 자동 번호: 수준 → (모양, 시작 번호, 지금 번호)
    for para in body.findall(f"{_A}p"):
        ppr = para.find(f"{_A}pPr")
        level = min(_int(ppr.get("lvl") if ppr is not None else 0), 8)
        levels = ctx.level_styles(el, level)
        pnodes = [ppr, *levels]
        # 문단에 바로 적힌 defRPr 도 PowerPoint 가 쓴다(python-pptx 로 만든 PPT 의 제목 색·굵기).
        defs = [node.find(f"{_A}defRPr") for node in pnodes if node is not None]
        bullet = auto = None
        follow = None  # 줄바꿈(<a:br>)으로 이어진 줄의 목록 값
        for node in pnodes:
            if node is None:
                continue
            kinds = {_local(c.tag) for c in node}
            if "buNone" in kinds:
                break
            if "buAutoNum" in kinds:
                auto = node.find(f"{_A}buAutoNum")
                break
            if kinds & {"buChar", "buBlip"}:
                bullet = "bullet"
                break
        segments = [[]]
        for item in para:
            kind = _local(item.tag)
            if kind == "br":
                segments.append([])
                continue
            if kind not in ("r", "fld"):
                continue
            text = "".join(t.text or "" for t in item.findall(f"{_A}t"))
            if not text:
                continue
            rpr = item.find(f"{_A}rPr")
            nodes = [rpr, *defs]
            effects, lost = _text_effects(ctx, nodes, size_scale)
            effect = effect or lost
            size = _int(_first_attr(nodes, "sz"), 1800) / 100 * font_scale * size_scale
            color = None
            for n in nodes:
                if n is None:
                    continue
                fill = n.find(f"{_A}solidFill")
                if fill is not None:
                    color = ctx.colors.first(fill)
                    break
                if n.find(f"{_A}gradFill") is not None:
                    stop = n.find(f"{_A}gradFill/{_A}gsLst/{_A}gs")
                    color = ctx.colors.first(stop)
                    break
            if color is None and style_ref is not None:
                color = ctx.colors.first(style_ref)
            # 한글이 든 run 은 ea 글꼴(상속 끝까지 찾은 뒤에야 latin), 아니면 latin.
            face_tag = "ea" if _is_east_asian(text) else "latin"
            face = next((
                ctx.font(node.get("typeface"))
                for tag in dict.fromkeys((face_tag, "latin"))
                for n in nodes if n is not None
                for node in [n.find(f"{_A}{tag}")]
                if node is not None and ctx.font(node.get("typeface"))
            ), None)
            if face is None:
                ref = style_ref.get("idx") if style_ref is not None else "minor"
                face = ctx.font(f"+{'mj' if ref == 'major' else 'mn'}-{'ea' if face_tag == 'ea' else 'lt'}")
            underline = _first_attr(nodes, "u")
            strike = _first_attr(nodes, "strike")
            mark = rpr.find(f"{_A}highlight") if rpr is not None else None  # 형광펜
            segments[-1].append((text, {
                "size": size,
                "color": (color or ctx.colors.resolve(etree.Element(f"{_A}schemeClr", val="tx1")) or ("#000000", 1))[0],
                "bold": _first_attr(nodes, "b") in ("1", "true"),
                "italic": _first_attr(nodes, "i") in ("1", "true"),
                "underline": underline not in (None, "none"),
                "strike": strike not in (None, "noStrike"),
                "background": (ctx.colors.first(mark) or (None,))[0] if mark is not None else None,
                "font": face or "",
                "spacing": round(_int(_first_attr(nodes, "spc")) / 100 * size_scale, 2),
                **effects,
            }))
        has_text = any(t.strip() for seg in segments for t, _ in seg)
        ratio, points = _spacing(pnodes, "lnSpc") or (1, None)
        ratio = max(ratio - reduction, 0.1) if ratio else None  # '넘치면 줄이기'가 줄인 줄 간격
        points = points * size_scale if points is not None else None
        biggest = max((a["size"] for seg in segments for _, a in seg), default=_int(_first_attr([para.find(f"{_A}endParaRPr"), *defs], "sz"), 1800) / 100 * font_scale * size_scale)
        gap = lambda v: 0 if v is None else v[1] * size_scale if v[1] is not None else v[0] * LINE_EM * biggest
        before = 0 if after is None else after + gap(_spacing(pnodes, "spcBef"))
        after = gap(_spacing(pnodes, "spcAft"))
        if align is None and has_text:
            align = _ALIGN.get(_first_attr(pnodes, "algn"), "left")
        # 자동 번호는 PPT 에 보이던 숫자 그대로 글자로 넣는다 — 앱 번호 목록은 늘 1부터라 성경 절 번호(startAt)가 바뀐다.
        # 글이 없는 문단은 번호가 안 보이고 세지도 않는다. 번호 없는 문단은 그 수준부터 아래 번호를 끊는다.
        if auto is None or has_text:
            counters = {k: v for k, v in counters.items() if k < level or (auto is not None and k == level)}
        if auto is not None and has_text:
            key = (auto.get("type") or "arabicPeriod", _int(auto.get("startAt"), 1))
            last = counters.get(level)
            number = last[2] + 1 if last and last[:2] == key else key[1]
            counters[level] = (*key, number)
            attrs = next(a for seg in segments for t, a in seg if t.strip())
            mark = next((c for n in pnodes if n is not None for c in n if _local(c.tag) in ("buClr", "buClrTx")), None)
            color = ctx.colors.first(mark) if mark is not None and _local(mark.tag) == "buClr" else None
            attrs = {**attrs, "color": color[0] if color else attrs["color"],
                     "underline": False, "strike": False, "background": None}
            text = _auto_number(key[0], number)
            # 내어쓰기(indent < 0): 글은 번호 뒤 그 자리에서 시작하고 감긴 줄도 거기 맞춘다. 번호가 더 넓으면 바로 붙는다.
            # ponytail: 빈칸 개수로 맞춰 반 칸까지 어긋난다. 정확히 하려면 글 상자 모델에 줄 들여쓰기가 필요하다.
            em = lambda t: sum(_char_em(ch, attrs["font"], attrs["bold"]) for ch in t) * attrs["size"]
            hang = -_int(_first_attr(pnodes, "indent")) / EMU_PER_PT * size_scale
            gap = max(0, round((hang - em(text)) / em(" "))) if hang > 0 else 1
            bullet = round((hang if hang > 0 else em(text + " ")) / em(" ")) if align == "left" else None
            follow = -bullet if bullet and hang > 0 else None
            segments[0].insert(0, (text + " " * gap, attrs))
        for i, seg in enumerate(segments):
            # 줄바꿈(<a:br>)으로 이어진 줄은 첫 줄만 목록 기호. 번호 줄이면 내어쓰기는 따라간다.
            lines.append((seg, bullet if (i == 0 and has_text) else follow if any(t.strip() for t, _ in seg) else None,
                          (ratio, points, before if i == 0 else 0)))
    return lines, align or "left", effect


def _fmt_size(value):
    return f"{value:.1f}".rstrip("0").rstrip(".")


def _most_common(values):
    counts = {}
    for value, weight in values:
        counts[value] = counts.get(value, 0) + weight
    return max(counts, key=counts.get) if counts else None


def _text_fields(lines, align):
    """줄 목록 → PageTextElement 글 칸(text·font_size·color·bold·align·font_family·rich)."""
    # _keep_words 를 안 거친 글(표 칸·특수 모양·줄바꿈 없는 상자)도 번호 문단의 이어진 줄은 번호 뒤에 맞춘다.
    lines = [([(" " * -b, spans[0][1]), *spans], None, s) if isinstance(b, int) and b < 0 else (spans, b, s) for spans, b, s in lines]
    runs = [(text, a) for spans, *_ in lines for text, a in spans]
    weighted = lambda key: _most_common((a[key], len(t)) for t, a in runs)
    clamp = lambda v: min(max(v, MIN_FONT), MAX_FONT)
    box = {
        "size": round(clamp(weighted("size") or 40), 1),
        "color": weighted("color") or "#FFFFFF",
        "bold": bool(weighted("bold")),
        "font": weighted("font") or "Pretendard",
    }
    ops = []
    def add(text, attrs):
        # page_rich_text.dart pageRichOps 와 같게: 같은 서식 덩어리는 합친다.
        if ops and ops[-1].get("attributes", {}) == attrs:
            ops[-1]["insert"] += text
        else:
            ops.append({"insert": text, **({"attributes": attrs} if attrs else {})})
    # 한 줄짜리 보통 글은 줄 높이를 안 싣는다(평문 그대로).
    pitched = len(lines) > 1 or any(s[0] != 1 or s[1] is not None for *_, s in lines)
    for spans, bullet, space in lines:
        for text, a in spans:
            attrs = {}
            if a["bold"] != box["bold"]:
                attrs["bold"] = a["bold"]
            for key in ("italic", "underline", "strike"):
                if a[key]:
                    attrs[key] = True
            if a["background"]:
                attrs["background"] = a["background"]
            if a["color"] != box["color"]:
                attrs["color"] = a["color"]
            if round(clamp(a["size"]), 1) != box["size"]:
                attrs["size"] = _fmt_size(clamp(a["size"]))
            if a["font"] and a["font"] != box["font"]:
                attrs["font"] = a["font"]
            if a.get("spacing"):
                attrs["spacing"] = a["spacing"]
            attrs.update({k: a[k] for k in ("outline", "glow", "text_shadow") if k in a})
            add(text, attrs)
        attrs = {"list": bullet} if bullet == "bullet" else {}
        if pitched:
            # 줄 높이(글자 크기의 배수). 앱 줄 높이는 상자 기본 크기와 그 줄 글자 중 큰 쪽에 곱해진다.
            size = max((a["size"] for _, a in spans), default=box["size"])
            attrs["line-height"] = round(sum(_line_pitch(space, size)) / max(size, box["size"]), 3)
        add("\n", attrs)
    fields = {
        "text": "\n".join("".join(t for t, _ in spans) for spans, *_ in lines),
        "font_size": box["size"],
        "color": box["color"],
        "bold": box["bold"],
        "align": align,
        "font_family": box["font"],
    }
    if any("attributes" in op for op in ops):
        fields["rich"] = json.dumps(ops, ensure_ascii=False, separators=(",", ":"))
    return fields


# ── 자리·좌표 ─────────────────────────────────────────────────────────

class _Frame:
    """슬라이드 EMU → 16:9 캔버스 0~1. 16:9 가 아니면 가운데에 놓는다(4:3 은 양옆, 더 넓으면 위아래 여백)."""

    def __init__(self, width, height):
        if width / height <= CANVAS_ASPECT:
            self.canvas_w, self.canvas_h = height * CANVAS_ASPECT, height
        else:
            self.canvas_w, self.canvas_h = width, width / CANVAS_ASPECT
        self.off_x = (self.canvas_w - width) / 2
        self.off_y = (self.canvas_h - height) / 2
        self.size_scale = BASE_PT / (self.canvas_h / EMU_PER_PT)  # pt → 540pt 기준

    def rect(self, x, y, w, h):
        return [
            round((x + self.off_x) / self.canvas_w, 5),
            round((y + self.off_y) / self.canvas_h, 5),
            round(w / self.canvas_w, 5),
            round(h / self.canvas_h, 5),
        ]


def _apply(tf, x, y, w, h):
    ax, bx, ay, by = tf
    return ax * x + bx, ay * y + by, ax * w, ay * h


def _child_transform(tf, xfrm):
    off, ext = xfrm.find(f"{_A}off"), xfrm.find(f"{_A}ext")
    ch_off, ch_ext = xfrm.find(f"{_A}chOff"), xfrm.find(f"{_A}chExt")
    sx = _int(ext.get("cx")) / _int(ch_ext.get("cx"), 1) if ch_ext is not None and _int(ch_ext.get("cx")) else 1
    sy = _int(ext.get("cy")) / _int(ch_ext.get("cy"), 1) if ch_ext is not None and _int(ch_ext.get("cy")) else 1
    cx0 = _int(ch_off.get("x")) if ch_off is not None else _int(off.get("x"))
    cy0 = _int(ch_off.get("y")) if ch_off is not None else _int(off.get("y"))
    ax, bx, ay, by = tf
    return (
        ax * sx, ax * (_int(off.get("x")) - cx0 * sx) + bx,
        ay * sy, ay * (_int(off.get("y")) - cy0 * sy) + by,
    )


def _xywh(xfrm):
    off, ext = xfrm.find(f"{_A}off"), xfrm.find(f"{_A}ext")
    return _int(off.get("x")), _int(off.get("y")), _int(ext.get("cx")), _int(ext.get("cy"))


def _bbox(xfrm, tf):
    """회전까지 넣은 슬라이드 EMU 바깥 상자 (x0, y0, x1, y1)."""
    x, y, w, h = _apply(tf, *_xywh(xfrm))
    rot = _int(xfrm.get("rot")) / 60000
    if rot % 180:
        import math
        r = math.radians(rot)
        bw = abs(w * math.cos(r)) + abs(h * math.sin(r))
        bh = abs(w * math.sin(r)) + abs(h * math.cos(r))
        cx, cy = x + w / 2, y + h / 2
        return cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2
    return x, y, x + w, y + h


def _overlaps(a, b):
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


# ── 요소 바꾸기 ───────────────────────────────────────────────────────

class _Drop(Exception):
    """이 도형은 요소로 못 바꾼다(배경 그림에 남긴다). args[0] = 까닭."""


def _new_id():
    return uuid.uuid4().hex[:16]


def _gradient(ctx, node, ph=None):
    """a:gradFill → (첫 색 (hex, 알파), 앱 `fill_grad` JSON). 멈춤이 둘 미만이면 _Drop."""
    stops = []
    for gs in node.findall(f"{_A}gsLst/{_A}gs"):
        color = ctx.colors.first(gs, ph)
        if color is not None:
            stops.append([round(_int(gs.get("pos")) / 100000, 4), color[0], round(color[1], 3)])
    if len(stops) < 2:
        raise _Drop("fill")
    stops.sort(key=lambda s: s[0])
    lin = node.find(f"{_A}lin")
    radial = node.find(f"{_A}path") is not None
    angle = _int(lin.get("ang")) / 60000 if lin is not None else 90
    return (stops[0][1], stops[0][2]), {"type": "radial" if radial else "linear", "angle": round(angle % 360, 3), "stops": stops}


def _resolve_fill(ctx, el):
    """채우기 → (None | (색, 알파), 그라데이션 JSON | None). 무늬·그림 채우기는 _Drop."""
    sppr = el.find(f"{_P}spPr")
    for child in sppr if sppr is not None else ():
        kind = _local(child.tag)
        if kind == "noFill":
            return None, None
        if kind == "solidFill":
            return ctx.colors.first(child), None
        if kind == "gradFill":
            return _gradient(ctx, child)
        if kind in ("pattFill", "blipFill", "grpFill"):
            raise _Drop("fill")
    ref = el.find(f"{_P}style/{_A}fillRef")
    idx = _int(ref.get("idx")) if ref is not None else 0
    if idx == 0:
        return None, None
    styles = ctx.theme.bg_fill_styles if idx >= 1001 else ctx.theme.fill_styles
    pos = (idx - 1001 if idx >= 1001 else idx - 1)
    style = styles[pos] if 0 <= pos < len(styles) else None
    if style is None or _local(style.tag) == "noFill":
        return None, None
    ph = ctx.colors.first(ref)
    if _local(style.tag) == "gradFill":
        return _gradient(ctx, style, ph)
    if _local(style.tag) != "solidFill":
        raise _Drop("fill")
    return ctx.colors.first(style, ph=ph), None


_DASHES = {"sysDot", "sysDash", "dash", "dashDot", "lgDash", "lgDashDot", "lgDashDotDot", "sysDashDot", "sysDashDotDot"}
_LINE_ENDS = {"triangle", "stealth", "arrow", "oval", "diamond"}


def _resolve_line(ctx, el, size_scale):
    """선 → None(없음) 또는 (색, 두께 pt 540 기준, (시작 모양, 끝 모양) | None, 점선 이름 | None). 그라데이션·무늬 선은 _Drop."""
    ln = el.find(f"{_P}spPr/{_A}ln")
    ref = el.find(f"{_P}style/{_A}lnRef")
    idx = _int(ref.get("idx")) if ref is not None else 0
    style = ctx.theme.line_styles[idx - 1] if 0 < idx <= len(ctx.theme.line_styles) else None
    nodes = [n for n in (ln, style) if n is not None]
    color = None
    for n in nodes:
        kinds = {_local(c.tag): c for c in n}
        if "noFill" in kinds:
            return None
        if "solidFill" in kinds:
            color = ctx.colors.first(kinds["solidFill"], ph=ctx.colors.first(ref) if n is style else None)
            break
        if kinds.keys() & {"gradFill", "pattFill"}:
            raise _Drop("line")
    if color is None:
        return None
    dash = None
    for n in nodes:
        d = n.find(f"{_A}prstDash")
        if d is not None:
            dash = d.get("val")
            break
        if n.find(f"{_A}custDash") is not None:
            dash = "dash"  # 사용자 점선은 가장 가까운 파선으로
            break
    width = _int(_first_attr(nodes, "w"), 9525) / EMU_PER_PT * size_scale
    def end(tag):
        node = ln.find(f"{_A}{tag}") if ln is not None else None
        kind = node.get("type") if node is not None else None
        return kind if kind in _LINE_ENDS else None
    return color, round(min(width, MAX_STROKE), 2), (end("headEnd"), end("tailEnd")), (dash if dash in _DASHES else None)


def _shadow(ctx, el, size_scale):
    """spPr 효과의 바깥 그림자 → 앱 `shadow` JSON(없으면 None)."""
    node = el.find(f"{_P}spPr/{_A}effectLst/{_A}outerShdw")
    if node is None:
        return None
    color = ctx.colors.first(node) or ("#000000", 0.4)
    pt = lambda v: round(_int(v) / EMU_PER_PT * size_scale, 2)
    return {
        "color": color[0], "alpha": round(color[1], 3),
        "blur": pt(node.get("blurRad")), "dist": pt(node.get("dist")),
        "dir": round(_int(node.get("dir")) / 60000 % 360, 3),
    }


def _shape_effect(el, shadow_ok=False):
    """앱이 못 그리는 효과가 있는지(shadow_ok 면 바깥 그림자는 그린다)."""
    effect = el.find(f"{_P}spPr/{_A}effectLst")
    if effect is None:
        return False
    return any(not (shadow_ok and _local(c.tag) == "outerShdw") for c in effect)


def _rot(xfrm):
    """회전(도, 0 이상 360 미만)."""
    return round(_int(xfrm.get("rot")) / 60000 % 360, 3)


def _line_from_points(ax, ay, bx, by):
    """두 끝점 → (x, y, w, h, flip_h, flip_v)."""
    return min(ax, bx), min(ay, by), abs(bx - ax), abs(by - ay), ax > bx, ay > by


def _rotate_point(px, py, cx, cy, deg):
    import math
    r = math.radians(deg)
    dx, dy = px - cx, py - cy
    return cx + dx * math.cos(r) - dy * math.sin(r), cy + dx * math.sin(r) + dy * math.cos(r)


def _convert_sp(ctx, frame, el, tf, connector=False):
    """sp·cxnSp → (요소 목록, 효과 빠짐 여부). 못 바꾸면 _Drop."""
    xfrm = ctx.xfrm(el)
    if xfrm is None:
        raise _Drop("geometry")
    rot = _rot(xfrm)
    geom = el.find(f"{_P}spPr/{_A}prstGeom")
    prst = geom.get("prst") if geom is not None else None
    if prst is None and el.find(f"{_P}spPr/{_A}custGeom") is not None:
        prst = "custom"
    if prst is None and _ph_info(el) is not None:
        prst = "rect"  # 자리표시자는 모양을 레이아웃에서 물려받는다 — 사실상 사각형
    x, y, w, h = _apply(tf, *_xywh(xfrm))
    flip_h, flip_v = xfrm.get("flipH") == "1", xfrm.get("flipV") == "1"
    shadow = _shadow(ctx, el, frame.size_scale)
    decor = {"shadow": shadow}

    if prst in _LINE_GEOMS:
        line = _resolve_line(ctx, el, frame.size_scale)
        if line is None:
            return [], False
        color, width, (head, tail), dash = line
        if head and not tail:  # 앱 화살표 머리는 끝점 — 시작점에만 머리가 있으면 방향을 뒤집는다
            flip_h, flip_v = not flip_h, not flip_v
            head, tail = None, head
        if rot:  # 선은 회전 대신 돌린 두 끝점으로
            ax, ay = x + (w if flip_h else 0), y + (h if flip_v else 0)
            bx, by = x + (0 if flip_h else w), y + (0 if flip_v else h)
            cx, cy = x + w / 2, y + h / 2
            ax, ay = _rotate_point(ax, ay, cx, cy, rot)
            bx, by = _rotate_point(bx, by, cx, cy, rot)
            x, y, w, h, flip_h, flip_v = _line_from_points(ax, ay, bx, by)
        return [_shape_json(frame, x, y, w, h, "arrow" if tail else "line", None, color, width,
                            flip_h=flip_h, flip_v=flip_v, dash=dash, head_end=head, tail_end=tail,
                            **decor)], _shape_effect(el, shadow_ok=True)
    if connector and prst not in _PRESETS:
        raise _Drop("geometry")

    body_prs = ctx.body_pr(el)
    if _first_attr(body_prs, "vert") not in (None, "horz"):
        raise _Drop("vertical_text")
    autofit = next((c for b in body_prs for c in b if _local(c.tag) in ("normAutofit", "spAutoFit", "noAutofit")), None)
    font_scale = _int(autofit.get("fontScale"), 100000) / 100000 if autofit is not None and _local(autofit.tag) == "normAutofit" else 1
    reduction = _int(autofit.get("lnSpcReduction")) / 100000 if autofit is not None and _local(autofit.tag) == "normAutofit" else 0
    lines, align, text_effect = _read_text(ctx, el, font_scale, frame.size_scale, reduction)
    has_text = any(t.strip() for spans, *_ in lines for t, _ in spans)
    fill, grad = _resolve_fill(ctx, el)
    line = _resolve_line(ctx, el, frame.size_scale)
    effect = _shape_effect(el, shadow_ok=True) or text_effect
    valign = _VALIGN.get(_first_attr(body_prs, "anchor"), "top")

    # 안쪽 여백은 글자처럼 그룹 배율(tf)을 안 탄다(PowerPoint·LibreOffice 와 같게).
    insets = [_int(_first_attr(body_prs, k), d) for k, d in zip(("lIns", "tIns", "rIns", "bIns"), DEFAULT_INSETS)]

    wraps = _first_attr(body_prs, "wrap") != "none"
    if fill is None and line is None:
        if not has_text:
            return [], False  # 안 보이는 도형·빈 자리표시자
        tx, ty = x + insets[0], y + insets[1]
        tw, th = w - insets[0] - insets[2], h - insets[1] - insets[3]
        if tw <= 0:  # 줄인 그룹 안 작은 상자 — 여백이 상자보다 크면 그 방향 여백은 버린다
            tx, tw = x, max(w, 1)
        if th <= 0:
            ty, th = y, max(h, 1)
        if wraps:
            _, _, ew, eh = _xywh(xfrm)
            grow = _fit_grow(ctx, el, insets, ew, eh) if autofit is not None and _local(autofit.tag) == "spAutoFit" else 0
            room = tw * (1 + grow) / EMU_PER_PT * frame.size_scale
            tight = any(_wrap_breaks(spans, room * 0.95) for spans, *_ in lines)
            lines = _keep_words(lines, room)
            # 빠듯한 줄이 글자 폭 오차로 또 감기지 않게 조금 더 넓힌다(글 자리는 정렬 기준으로 그대로).
            grow = tw * (grow + (0.05 if tight else 0))
            tx -= {"left": 0, "center": grow / 2, "right": grow}[align]
            tw += grow
        else:
            # 줄바꿈 없는 상자는 PowerPoint 글꼴 폭에 꼭 맞게 잡혀 있다 — 앱 글꼴이 조금만 넓어도 줄이 바뀌니 넓혀 둔다.
            # ponytail: 30% 고정 여유, 실제 글 폭을 재려면 글꼴 측정이 필요하다.
            grow = tw * 0.3
            tx -= {"left": 0, "center": grow / 2, "right": grow}[align]
            tw += grow
        if rot:
            # 글 상자를 돌릴 때도 축은 도형 가운데 — 안쪽 여백이 비대칭이면 가운데가 옮겨 가니 그만큼 되돌린다.
            ox, oy = x + w / 2, y + h / 2
            ncx, ncy = _rotate_point(tx + tw / 2, ty + th / 2, ox, oy, rot)
            tx, ty = ncx - tw / 2, ncy - th / 2
        element = {"type": "text", "id": _new_id(), "rect": frame.rect(tx, ty, tw, th), **_text_fields(lines, align)}
        if valign != "top":
            element["valign"] = valign
        if rot:
            element["rot"] = rot
        return [element], effect

    stroke = dict(stroke=line[0] if line else None, stroke_width=line[1] if line else 0)
    line_decor = dict(dash=line[3] if line else None)
    if has_text:
        decor["inset"] = [round(max(v, 0) / EMU_PER_PT * frame.size_scale, 1) for v in insets]
    if has_text and wraps and prst in ("rect", "roundRect"):  # 다른 모양은 글 영역 폭을 여기서 모른다
        lines = _keep_words(lines, (w - insets[0] - insets[2]) / EMU_PER_PT * frame.size_scale)
    if prst not in _SHAPES:
        geom = _geometry_spec(el, prst)
        if geom is None:
            raise _Drop("geometry")
        if line:
            head, tail = line[2]
            line_decor.update(head_end=head, tail_end=tail)
        shape = _shape_json(frame, x, y, w, h, "rect", fill, stroke["stroke"], stroke["stroke_width"],
                            flip_h=flip_h, flip_v=flip_v, valign=valign, grad=grad, rot=rot,
                            text=_text_fields(lines, align) if has_text else None, **line_decor, **decor)
        return [_as_geom(shape, geom)], effect
    radius = 0.1667
    if prst == "roundRect":
        gd = el.find(f"{_P}spPr/{_A}prstGeom/{_A}avLst/{_A}gd")
        if gd is not None and (gd.get("fmla") or "").startswith("val "):
            radius = min(max(_int(gd.get("fmla")[4:]) / 100000, 0), 0.5)
    return [_shape_json(frame, x, y, w, h, _SHAPES[prst], fill, stroke["stroke"], stroke["stroke_width"],
                        radius=radius, valign=valign, grad=grad, rot=rot,
                        text=_text_fields(lines, align) if has_text else None, **line_decor, **decor)], effect


def _shape_json(frame, x, y, w, h, kind, fill, stroke, stroke_width, flip_h=False, flip_v=False,
                radius=0.1667, valign="middle", text=None, grad=None, dash=None, shadow=None,
                head_end=None, tail_end=None, rot=0, inset=None):
    """PageShapeElement.toJson 과 같은 키·순서(새 꾸밈 키는 있을 때만)."""
    text = text or {"text": "", "font_size": 40, "color": "#000000", "bold": False, "align": "center", "font_family": "Pretendard"}
    out = {
        "type": "shape",
        "id": _new_id(),
        "rect": frame.rect(x, y, w, h),
        "shape": kind,
        "fill": fill[0] if fill else None,
        "fill_alpha": round(fill[1], 3) if fill else 1,
        "stroke": stroke[0] if stroke else None,
        "stroke_width": stroke_width,
        "radius": round(radius, 4),
        "flip_h": flip_h,
        "flip_v": flip_v,
    }
    if grad:
        out["fill_grad"] = grad
    if dash:
        out["dash"] = dash
    if shadow:
        out["shadow"] = shadow
    if head_end:
        out["head_end"] = head_end
    if tail_end and not (kind == "arrow" and tail_end == "triangle"):  # 화살표 기본 끝(1·2차 JSON 그대로)
        out["tail_end"] = tail_end
    out.update(text)
    out["valign"] = valign
    if inset and inset != APP_INSET:
        out["inset"] = inset
    if rot:
        out["rot"] = rot
    return out


def _geometry_spec(el, prst):
    """특수 모양의 `geom` 칸 — 프리셋이면 {preset, adj}, 자유 경로(custGeom)면 {custom}. 못 그리면 None."""
    if prst == "custom":
        geom = custom_geometry(el.find(f"{_P}spPr/{_A}custGeom"))
        return {"custom": geom} if geom["paths"] and any(p["cmds"] for p in geom["paths"]) else None
    if prst not in _PRESETS:
        return None
    adj = {}
    for gd in el.findall(f"{_P}spPr/{_A}prstGeom/{_A}avLst/{_A}gd"):
        parts = (gd.get("fmla") or "").split()
        if len(parts) == 2 and parts[0] == "val":
            try:
                adj[gd.get("name")] = int(parts[1])
            except ValueError:
                pass
    return {"preset": prst, **({"adj": adj} if adj else {})}


def _as_geom(shape, geom):
    """도형 JSON → 특수 모양 JSON(PageShapeElement.toJson 의 `geom` 판: shape·radius 대신 geom)."""
    out = {"type": "geom", "id": shape["id"], "rect": shape["rect"], "geom": geom}
    out.update((k, v) for k, v in shape.items() if k not in ("type", "id", "rect", "shape", "radius"))
    return out


def _without_orientation(blob):
    """사진의 회전 표시(EXIF Orientation)를 1(그대로)로. PowerPoint 는 이 표시를 무시하고 xfrm rot 로 돌리는데
    Flutter 는 표시대로 한 번 더 돌린다. 화질이 안 떨어지게 다시 저장하지 않고 그 값만 고친다."""
    from PIL import Image

    try:
        with Image.open(io.BytesIO(blob)) as image:
            if image.getexif().get(0x0112, 1) == 1:
                return blob
    except Exception:  # Pillow 가 못 읽는 그림은 그대로
        return blob
    out = bytearray(blob)
    # 태그 0x0112 · SHORT · 1개 · 값 2~8 — IFD 항목 하나의 모양.
    for order, head in (("little", b"\x12\x01\x03\x00\x01\x00\x00\x00"), ("big", b"\x01\x12\x00\x03\x00\x00\x00\x01")):
        at = blob.find(head)
        if at >= 0 and 2 <= int.from_bytes(blob[at + 8:at + 10], order) <= 8:
            out[at + 8:at + 10] = (1).to_bytes(2, order)
            break
    return bytes(out)


def _convert_pic(ctx, frame, el, tf, out_dir, name):
    """그림 → 그림 요소(파일은 out_dir 로 꺼낸다)."""
    from PIL import Image, ImageOps

    nv = el.find(f"{_P}nvPicPr/{_P}nvPr")
    if nv is not None and (
        nv.find(f"{_A}videoFile") is not None or nv.find(f"{_A}audioFile") is not None
        or any(_local(c.tag) == "media" for c in nv.iter())
    ):
        raise _Drop("media")
    xfrm = ctx.xfrm(el)
    if xfrm is None:
        return [], False
    geom = el.find(f"{_P}spPr/{_A}prstGeom")
    if geom is not None and geom.get("prst") != "rect":
        raise _Drop("geometry")
    blip = el.find(f"{_P}blipFill/{_A}blip")
    rid = blip.get(f"{_R}embed") if blip is not None else None
    if not rid:
        if blip is None:
            return [], False  # 빈 그림 자리표시자
        raise _Drop("picture_format")
    for child in blip:
        # 투명도·흑백·색 바꾸기 같은 그림 효과(extLst 의 예술 효과 포함)는 앱이 못 그린다.
        if _local(child.tag) != "extLst" or any(_local(n.tag) == "imgProps" for n in child.iter()):
            raise _Drop("picture_effect")
    part = ctx.slide.part.related_part(rid)
    ext = _IMAGE_EXTS.get(str(part.partname).rsplit(".", 1)[-1].lower())
    if ext is None:
        raise _Drop("picture_format")
    src = el.find(f"{_P}blipFill/{_A}srcRect")
    crop = [_int(src.get(k)) / 100000 if src is not None else 0 for k in ("l", "t", "r", "b")]
    if any(c < 0 for c in crop) or crop[0] + crop[2] >= 1 or crop[1] + crop[3] >= 1:
        raise _Drop("picture_crop")
    flip_h, flip_v = xfrm.get("flipH") == "1", xfrm.get("flipV") == "1"
    path = Path(out_dir) / f"{name}.{ext}"
    if any(crop) or flip_h or flip_v:
        with Image.open(io.BytesIO(part.blob)) as image:
            image.load()
            iw, ih = image.size
            image = image.crop((round(crop[0] * iw), round(crop[1] * ih), round(iw * (1 - crop[2])), round(ih * (1 - crop[3]))))
            if flip_h:
                image = ImageOps.mirror(image)
            if flip_v:
                image = ImageOps.flip(image)
            if ext == "jpg":
                image.convert("RGB").save(path, quality=95)
            else:
                image.save(path)
    else:
        path.write_bytes(_without_orientation(part.blob))
    x, y, w, h = _apply(tf, *_xywh(xfrm))
    try:
        line = _resolve_line(ctx, el, frame.size_scale)
        lost = line is not None and line[3] is not None  # 점선 테두리는 실선으로
    except _Drop:  # 그라데이션·무늬 테두리는 버린다
        line, lost = None, True
    image = {"type": "image", "id": _new_id(), "rect": frame.rect(x, y, w, h), "path": str(path)}
    if _rot(xfrm):
        image["rot"] = _rot(xfrm)
    if line:
        image.update(stroke=line[0][0], stroke_width=line[1])
    shadow = _shadow(ctx, el, frame.size_scale)
    if shadow:
        # 앱은 네모 그림자만 그린다 — 비치는 그림(오려 낸 사진·로고)은 네모 얼룩이 되니 버리고 센다.
        with Image.open(path) as file:
            if "A" in file.getbands() or "transparency" in file.info:
                lost = True
            else:
                image["shadow"] = shadow
    return [image], lost or _shape_effect(el, shadow_ok=True)


# ── 표 ────────────────────────────────────────────────────────────────

MAX_TABLE_CELLS = 300  # 넘으면 그림으로 둔다(편집 창이 무거워진다)
# 표 스타일 부분, 뒤가 이긴다.
_TABLE_PARTS = ("wholeTbl", "band2V", "band1V", "band2H", "band1H", "lastCol", "firstCol", "lastRow", "firstRow",
                "seCell", "swCell", "neCell", "nwCell")
_CELL_LINES = {"left": "lnL", "right": "lnR", "top": "lnT", "bottom": "lnB", "tl2br": "lnTlToBr", "tr2bl": "lnBlToTr"}
_FILL_TAGS = ("noFill", "solidFill", "gradFill", "pattFill", "blipFill", "grpFill")


def _fill_node(parent):
    return next((c for c in parent if _local(c.tag) in _FILL_TAGS), None) if parent is not None else None


def _table_style(ctx, tbl_pr):
    """표 스타일 정의(없이 직접 서식만 쓰는 표는 빈 요소). 파일에 정의가 없으면 모양을 모르니 _Drop."""
    inline = tbl_pr.find(f"{_A}tableStyle")
    if inline is not None:
        return inline
    style_id = tbl_pr.findtext(f"{_A}tableStyleId")
    if not style_id:
        return etree.Element(f"{_A}tblStyle")
    try:
        blob = ctx.prs_part.part_related_by(_RT_TABLE_STYLES).blob
        styles = etree.fromstring(blob, etree.XMLParser(remove_comments=True))
    except (KeyError, etree.XMLSyntaxError):  # 표 스타일 파일이 없거나 깨짐
        raise _Drop("table")
    style = next((s for s in styles if s.get("styleId") == style_id), None)
    if style is None:
        raise _Drop("table")
    return style


def _table_parts(tbl_pr, r, c, rows, cols):
    """칸 (r, c) 에 걸리는 표 스타일 부분 [(이름, 첫 행, 끝 행, 첫 열, 끝 열)] — 뒤가 이긴다."""
    on = lambda flag: tbl_pr.get(flag) in ("1", "true")
    first_r, last_r = on("firstRow") and r == 0, on("lastRow") and r == rows - 1
    first_c, last_c = on("firstCol") and c == 0, on("lastCol") and c == cols - 1
    row, col = (r, r, 0, cols - 1), (0, rows - 1, c, c)
    hits = {
        "wholeTbl": (0, rows - 1, 0, cols - 1),
        f"band{1 + (c - on('firstCol')) % 2}V": on("bandCol") and not (first_c or last_c) and col,
        f"band{1 + (r - on('firstRow')) % 2}H": on("bandRow") and not (first_r or last_r) and row,
        "lastCol": last_c and col, "firstCol": first_c and col, "lastRow": last_r and row, "firstRow": first_r and row,
        "seCell": last_r and last_c and (r, r, c, c), "swCell": last_r and first_c and (r, r, c, c),
        "neCell": first_r and last_c and (r, r, c, c), "nwCell": first_r and first_c and (r, r, c, c),
    }
    return [(name, *hits[name]) for name in _TABLE_PARTS if hits.get(name)]


def _cell_sp(tc, tc_pr, tbl_pr, style, parts):
    """표 칸 → 임시 p:sp(표 스타일을 푼 채우기·글 서식) — 도형용 `_resolve_fill`·`_read_text` 를 그대로 쓰려고."""
    sp = etree.Element(f"{_P}sp")
    sp_pr = etree.SubElement(sp, f"{_P}spPr")

    fills = [style.find(f"{_A}tblBg"), *(style.find(f"{_A}{name}/{_A}tcStyle") for name, *_ in parts)]
    fill = _fill_node(tc_pr)
    for owner in reversed(fills):
        if fill is None and owner is not None:
            fill = _fill_node(owner.find(f"{_A}fill"))
            if fill is None:
                fill = owner.find(f"{_A}fillRef")
    if fill is None:
        fill = _fill_node(tbl_pr)
    if fill is not None:
        owner = etree.SubElement(sp, f"{_P}style") if _local(fill.tag) == "fillRef" else sp_pr
        owner.append(copy.deepcopy(fill))

    body = etree.SubElement(sp, f"{_P}txBody")
    for child in tc.find(f"{_A}txBody") if tc.find(f"{_A}txBody") is not None else ():
        if _local(child.tag) != "bodyPr":
            body.append(copy.deepcopy(child))

    # 표 스타일의 글 서식은 칸 lstStyle 자리에 — run·칸 서식보다 약하고 프레젠테이션 기본보다 세다.
    # ponytail: 표 스타일의 글꼴(fontRef·font)은 안 읽는다 — 내장 스타일은 모두 본문 글꼴이다.
    attrs, color = {}, None
    for name, *_ in parts:
        text = style.find(f"{_A}{name}/{_A}tcTxStyle")
        if text is None:
            continue
        attrs.update({k: "1" if text.get(k) == "on" else "0" for k in ("b", "i") if text.get(k) in ("on", "off")})
        color = next((c for c in text if _local(c.tag).endswith("Clr")), color)
    if attrs or color is not None:
        lst = body.find(f"{_A}lstStyle")
        if lst is None:
            lst = etree.SubElement(body, f"{_A}lstStyle")
        for n in range(1, 10):
            level = lst.find(f"{_A}lvl{n}pPr")
            if level is None:
                level = etree.SubElement(lst, f"{_A}lvl{n}pPr")
            rpr = level.find(f"{_A}defRPr")
            if rpr is None:
                rpr = etree.SubElement(level, f"{_A}defRPr")
            for k, v in attrs.items():
                if rpr.get(k) is None:
                    rpr.set(k, v)
            if color is not None and _fill_node(rpr) is None:
                etree.SubElement(rpr, f"{_A}solidFill").append(copy.deepcopy(color))
    return sp


_embedded = []  # 이번 PPT 에 심은 글꼴(_embedded_fonts 결과)


def _font_file(family, bold):
    """그 글꼴의 (경로, TTC 번호) — 이 PC 에 깔린 것, 없으면 PPT 에 심은 것. 둘 다 없으면 None."""
    paths = installed_fonts().get(family) or [(f["path"], f["index"]) for f in _embedded if f["family"] == family]
    return paths[-1 if bold else 0] if paths else None


@functools.lru_cache(maxsize=None)
def _char_em(ch, family, bold):
    """글자 폭(em) — 이 PC 에 깔린 그 글꼴로, 없으면 앱에 실린 Pretendard 로 잰다."""
    import ppt_tool  # 늦은 import — ppt_tool 이 이 모듈을 부른다

    path, face = (family != "Pretendard" and _font_file(family, bold)) or (
        ppt_tool._get_font_path(f"Pretendard-{'Bold' if bold else 'Regular'}.ttf"), None)
    font = _measure_font(path, face or 0)
    width = font.getlength(ch) / 100
    # 없는 글꼴은 대개 맑은 고딕·나눔고딕(0.92~0.94em). 그 글꼴에 한글이 없으면 준 폭은 '없는 글자' 네모의 것이다.
    if _is_east_asian(ch) and (face is None and family != "Pretendard" or bytes(font.getmask(ch)) == bytes(font.getmask("\uffff"))):
        width = max(width, 0.94)
    return width


@functools.lru_cache(maxsize=None)
def _measure_font(path, face):
    from PIL import ImageFont

    return ImageFont.truetype(path, 100, index=face)


def _wrap_breaks(spans, room, rest=None):
    """폭 room(pt)에 글이 감기는 자리(다음 줄 첫 글자 번호) 목록. 한글도 낱말째 넘긴다(PowerPoint·LibreOffice).
    rest = 둘째 줄부터의 폭. 하이픈·빗금 뒤, 여는 괄호 앞, 한자·가나 사이는 끊고, 상자보다 긴 낱말만 글자에서 끊는다."""
    rest = (room if rest is None else rest) - 0.01
    room -= 0.01  # 폭이 딱 맞으면 넘긴다(LibreOffice 와 같게)
    breaks, used, word, start = [], 0, 0, 0  # used = 이 줄에 확정된 폭, word = 아직 안 끝난 낱말 폭, start = 그 낱말 첫 글자
    for i, (ch, attrs) in enumerate((ch, attrs) for text, attrs in spans for ch in text):
        width = _char_em(ch, attrs["font"], attrs["bold"]) * attrs["size"] + attrs.get("spacing", 0)
        if ch.isspace():
            used, word, start = used + word + width, 0, i + 1
            continue
        if ch == "(":
            used, word, start = used + word, 0, i
        if used and used + word + width > room:
            breaks.append(start)
            used, room = 0, rest
        if word and word + width > room:
            breaks.append(i)
            word, start, room = 0, i, rest
        word += width
        if ch in "-/" or 0x3040 <= ord(ch) <= 0x30FF or 0x4E00 <= ord(ch) <= 0x9FFF:
            used, word, start = used + word, 0, i + 1
    return breaks


def _line_rooms(spans, bullet, room):
    """(첫 줄 폭, 감긴 줄 폭) — 번호 줄은 내어쓰기만큼 좁다."""
    if not isinstance(bullet, int):
        return room, room
    attrs = spans[0][1]
    rest = max(room - _char_em(" ", attrs["font"], attrs["bold"]) * attrs["size"] * abs(bullet), room / 2)
    return rest if bullet < 0 else room, rest


def _wrapped_lines(spans, bullet, room):
    return 1 + len(_wrap_breaks(spans, *_line_rooms(spans, bullet, room)))


def _keep_words(lines, room):
    """상자에서 감기는 한글 줄을 PowerPoint 가 감는 자리(낱말 앞)에서 미리 나눈다 — Flutter 는 한글을 음절 사이에서 끊는다.
    목록 줄은 내어쓰기가 풀리므로, 영문만 있는 줄은 Flutter 도 낱말째 넘기므로 그대로 둔다.
    번호 줄은 영문도 나누고, 감긴 줄 앞에 빈칸을 넣어 번호 뒤에 맞춘다(내어쓰기)."""
    out = []
    for spans, bullet, space in lines:
        text = "".join(t for t, _ in spans)
        number = isinstance(bullet, int)
        if number:
            pad = " " * abs(bullet), spans[0][1]
            breaks = _wrap_breaks(spans, *_line_rooms(spans, bullet, room))
        else:
            breaks = [] if bullet or not _is_east_asian(text) else _wrap_breaks(spans, room)
        for a, b in zip([0, *breaks], [*breaks, len(text)]):
            part, at = [], 0
            for t, attrs in spans:
                piece = t[max(a - at, 0):max(b - at, 0)]
                at += len(t)
                if piece:
                    part.append((piece, attrs))
            if b < len(text) and part:  # 넘긴 자리의 빈칸은 뺀다(가운데 정렬이 밀리지 않게)
                part[-1] = (part[-1][0].rstrip(), part[-1][1])
            if number and (a or bullet < 0):
                part.insert(0, pad)
            out.append((part, None if number else bullet, (*space[:2], 0) if a else space))  # 문단 앞 간격은 첫 줄만
    return out


def _fit_grow(ctx, el, insets, w, h):
    """'글에 맞춘 상자'(spAutoFit)의 높이 h(EMU)에는 PowerPoint 가 감은 줄 수가 들어 있다. 우리 글자 폭으로 재면 줄이 더
    생기는 상자를 얼마나 넓혀야 같은 줄 수가 되는지(비율, 0 = 그대로). 30% 로도 안 되면 높이를 믿지 않는다."""
    margins = dict(zip(("marL", "marT", "marR", "marB"), insets))
    for step in range(16):
        grow = step * 0.02
        if _cell_height(ctx, el, margins, w * (1 + grow)) <= h * 1.08:
            return grow
    return 0


def _cell_height(ctx, sp, tc_pr, width):
    """칸 글이 다 들어가는 높이(EMU). PowerPoint 는 행이 모자라면 이만큼 늘려 그린다.
    ponytail: 이 PC 에 없는 글꼴은 Pretendard 폭 — 낱말이 칸 끝에 아슬아슬하면 한 줄 어긋날 수 있다."""
    lines, _, _ = _read_text(ctx, sp, 1, 1)
    defaults = [level.find(f"{_A}defRPr") for level in ctx.level_styles(sp, 0)]
    empty = _int(_first_attr([*sp.iter(f"{_A}endParaRPr"), *defaults], "sz"), 1800) / 100
    room = (width - _int(tc_pr.get("marL"), DEFAULT_INSETS[0]) - _int(tc_pr.get("marR"), DEFAULT_INSETS[2])) / EMU_PER_PT
    text = 0
    for spans, bullet, space in lines:
        pitch, before = _line_pitch(space, max((a["size"] for _, a in spans), default=empty))
        text += before + pitch * _wrapped_lines(spans, bullet, room)
    return text * EMU_PER_PT + _int(tc_pr.get("marT"), DEFAULT_INSETS[1]) + _int(tc_pr.get("marB"), DEFAULT_INSETS[3])


# 칸 글 칸의 기본값(도형과 같다) — 같으면 안 쓴다.
_CELL_DEFAULTS = {"text": "", "font_size": 40, "color": "#000000", "bold": False, "align": "center",
                  "font_family": "Pretendard", "valign": "middle", "fill_alpha": 1, "inset": APP_INSET}


def _cell_json(ctx, frame, sp, tc_pr):
    """임시 칸 도형 → (칸 JSON 의 채우기·글 칸, 효과 빠짐 여부). 못 바꾸면 _Drop."""
    fill, grad = _resolve_fill(ctx, sp)
    lines, align, effect = _read_text(ctx, sp, 1, frame.size_scale)
    blank = not any(t.strip() for spans, *_ in lines for t, _ in spans)
    if blank:  # 빈 칸도 나중에 쓸 글 서식을 싣는다 — 글자 하나를 넣어 읽고 글만 비운다
        body = sp.find(f"{_P}txBody")
        style = next(body.iter(f"{_A}rPr", f"{_A}endParaRPr"), None)
        paras = body.findall(f"{_A}p")
        ppr = paras[0].find(f"{_A}pPr") if paras else None
        _remove(paras)
        para = etree.SubElement(body, f"{_A}p")
        if ppr is not None:
            para.append(ppr)
        run = etree.SubElement(para, f"{_A}r")
        if style is not None:
            style.tag = f"{_A}rPr"
            run.append(style)
        etree.SubElement(run, f"{_A}t").text = "가"
        lines, align, effect = *_read_text(ctx, sp, 1, frame.size_scale)[:2], False
    cell = {
        "fill_alpha": round(fill[1], 3) if fill else 1,
        **_text_fields(lines, align),
        "valign": _VALIGN.get(tc_pr.get("anchor"), "top"),
        "inset": [round(max(_int(tc_pr.get(k), d), 0) / EMU_PER_PT * frame.size_scale, 1)
                  for k, d in zip(("marL", "marT", "marR", "marB"), DEFAULT_INSETS)],
    }
    if blank:
        cell["text"] = ""
        cell.pop("rich", None)
    cell = {k: v for k, v in cell.items() if k not in _CELL_DEFAULTS or v != _CELL_DEFAULTS[k]}
    return {"fill": fill[0] if fill else None, **({"fill_grad": grad} if grad else {}), **cell}, effect


def _convert_table(ctx, frame, el, tf):
    """표 → (`table` 요소 하나, 효과 빠짐 수). 못 바꾸면 _Drop(표 전체가 그림). 형식은 shapes-contract.md."""
    for group in el.iterancestors(f"{_P}grpSp"):  # 앱은 표를 못 돌린다
        x = group.find(f"{_P}grpSpPr/{_A}xfrm")
        if x is not None and (_rot(x) or "1" in (x.get("flipH"), x.get("flipV"))):
            raise _Drop("table")
    xfrm = ctx.xfrm(el)
    tbl = el.find(f".//{_A}tbl")
    if xfrm is None or tbl is None:
        raise _Drop("table")
    tbl_pr = tbl.find(f"{_A}tblPr")
    if tbl_pr is None:
        tbl_pr = etree.Element(f"{_A}tblPr")
    widths = [_int(g.get("w")) for g in tbl.findall(f"{_A}tblGrid/{_A}gridCol")]
    trs = tbl.findall(f"{_A}tr")
    heights = [_int(tr.get("h")) for tr in trs]
    grid = [tr.findall(f"{_A}tc") for tr in trs]
    rows, cols = len(grid), len(widths)
    if (not 0 < rows * cols <= MAX_TABLE_CELLS or min(widths) <= 0 or min(heights) < 0
            or any(len(row) != cols for row in grid) or tbl_pr.get("rtl") in ("1", "true")):
        raise _Drop("table")
    style = _table_style(ctx, tbl_pr)

    # 그룹 배율은 칸 크기에만 — 글자와 여백은 그대로라 행을 늘릴지는 배율을 곱한 폭·높이로 본다.
    widths, heights = [w * tf[0] for w in widths], [h * tf[2] for h in heights]

    # 합친 칸: owner[칸 자리] = 그 자리를 덮는 칸의 자리
    owner, spans = {}, {}
    for r, c in itertools.product(range(rows), range(cols)):
        tc = grid[r][c]
        merged = any(tc.get(k) in ("1", "true") for k in ("hMerge", "vMerge"))
        if merged != ((r, c) in owner):
            raise _Drop("table")
        if merged:
            continue
        r1, c1 = r + max(_int(tc.get("rowSpan"), 1), 1), c + max(_int(tc.get("gridSpan"), 1), 1)
        if r1 > rows or c1 > cols:
            raise _Drop("table")
        spans[r, c] = r1, c1
        for spot in itertools.product(range(r, r1), range(c, c1)):
            if spot in owner:
                raise _Drop("table")
            owner[spot] = r, c

    def props(spot):
        node = grid[spot[0]][spot[1]].find(f"{_A}tcPr")
        return node if node is not None else etree.Element(f"{_A}tcPr")

    def border(spot, side):
        """칸 한 변(또는 대각선) → (우선순위, 선 | None). 직접 서식 > 표 스타일(뒤 부분이 이김)."""
        r, c = spot
        rank, node = -1, None
        for pr in (props(spot), props(owner[spot])):
            direct = pr.find(f"{_A}{_CELL_LINES[side]}")
            if _fill_node(direct) is not None:
                rank, node = len(_TABLE_PARTS), direct
                break
        else:
            for name, r0, r1, c0, c1 in reversed(_table_parts(tbl_pr, r, c, rows, cols)):
                outer = {"left": c == c0, "right": c == c1, "top": r == r0, "bottom": r == r1}.get(side, True)
                key = side if outer else "insideV" if side in ("left", "right") else "insideH"
                holder = style.find(f"{_A}{name}/{_A}tcStyle/{_A}tcBdr/{_A}{key}")
                if holder is not None and len(holder):
                    rank, node = _TABLE_PARTS.index(name), holder[0]
                    break
        if node is None:
            return rank, None
        node = copy.deepcopy(node)
        holder = etree.Element(f"{_P}sp")
        if _local(node.tag) == "lnRef":
            etree.SubElement(holder, f"{_P}style").append(node)
        else:
            node.tag = f"{_A}ln"
            etree.SubElement(holder, f"{_P}spPr").append(node)
        return rank, _resolve_line(ctx, holder, frame.size_scale)

    def shared(a, a_side, b, b_side):
        """맞닿은 두 칸 사이 선 하나 — 센 서식이, 같으면 보이는·굵은 쪽이 이긴다. 합친 칸 안쪽은 없음."""
        if a in owner and b in owner and owner[a] == owner[b]:
            return None
        found = [border(spot, side) for spot, side in ((a, a_side), (b, b_side)) if spot in owner]
        return max(found, key=lambda f: (f[0], f[1] is not None, f[1][1] if f[1] else 0))[1]

    cells = {}
    for spot in spans:
        tc_pr = props(spot)
        if tc_pr.get("vert") not in (None, "horz") or any(border(spot, d)[1] for d in ("tl2br", "tr2bl")):
            raise _Drop("table")
        cells[spot] = _cell_sp(grid[spot[0]][spot[1]], tc_pr, tbl_pr, style, _table_parts(tbl_pr, *spot, rows, cols))
    for (r, c), (r1, c1) in sorted(spans.items(), key=lambda s: s[1][0]):  # 여러 행 칸은 모자란 만큼 마지막 행을 늘린다
        need = _cell_height(ctx, cells[r, c], props((r, c)), sum(widths[c:c1]))
        heights[r1 - 1] += max(need - sum(heights[r:r1]), 0)

    # 칸 경계는 캔버스 픽셀에 맞춘다 — 반 픽셀에서 맞닿은 칸 사이로 뒤 배경이 실선처럼 비친다.
    def edges(start, sizes, pixel):
        out = [round(start / pixel)]
        for v in itertools.accumulate(sizes):
            out.append(max(round((start + v) / pixel), out[-1] + 1))
        return out

    x0, y0, _, _ = _apply(tf, *_xywh(xfrm))
    xs = edges(x0 + frame.off_x, widths, frame.canvas_w / CANVAS_W)
    ys = edges(y0 + frame.off_y, heights, frame.canvas_h / CANVAS_H)

    out, effects = [], int(tbl_pr.find(f"{_A}effectLst/*") is not None)
    for (r, c), (r1, c1) in spans.items():
        cell, effect = _cell_json(ctx, frame, cells[r, c], props((r, c)))
        out.append({"r": r, "c": c, **({"rs": r1 - r} if r1 - r > 1 else {}), **({"cs": c1 - c} if c1 - c > 1 else {}), **cell})
        effects += effect

    lines = []

    def add_lines(axis, edge_count, count, key):
        for i in range(edge_count + 1):
            for line, run in itertools.groupby(range(count), key=lambda j: key(i, j)):
                run = list(run)
                if line:
                    lines.append({axis: i, "from": run[0], "to": run[-1] + 1, "stroke": line[0][0], "stroke_width": line[1],
                                  **({"dash": line[3]} if line[3] else {})})

    add_lines("h", rows, cols, lambda r, c: shared((r - 1, c), "bottom", (r, c), "top"))
    add_lines("v", cols, rows, lambda c, r: shared((r, c - 1), "right", (r, c), "left"))
    sizes = lambda marks: [b - a for a, b in itertools.pairwise(marks)]
    return [{
        "type": "table", "id": _new_id(), "rect": _ratio_rect(xs[0], ys[0], xs[-1] - xs[0], ys[-1] - ys[0]),
        "cols": sizes(xs), "rows": sizes(ys), "cells": out, **({"lines": lines} if lines else {}),
    }], effects


def _convert(ctx, frame, el, tf, out_dir, name):
    """맨 위 도형 하나(그룹이면 자식 전부) → (요소 목록, 효과 빠짐 수). 못 바꾸면 _Drop.

    요소마다 `_src`(그 요소를 만든 XML 도형 — 배경을 구울 때 지울 것)를 단다. 그룹 안에서 못 바꾼 자식은
    그룹째 버리지 않고 떼어 낼 자리(`_detached`)로 그 자리에 남긴다 — 나중에 그 도형만 잘라 그림 요소가 된다.
    """
    kind = _local(el.tag)
    if kind in ("sp", "cxnSp", "pic"):
        if kind == "pic":
            elements, effect = _convert_pic(ctx, frame, el, tf, out_dir, name)
        else:
            elements, effect = _convert_sp(ctx, frame, el, tf, connector=kind == "cxnSp")
        for e in elements:
            e["_src"] = el
        return elements, int(effect)
    if kind == "graphicFrame":
        data = el.find(f".//{_A}graphicData")
        uri = (data.get("uri") or "") if data is not None else ""
        reason = next((v for k, v in _GRAPHIC_KINDS.items() if uri.endswith(k) or f"/{k}" in uri), "other")
        if reason != "table":
            raise _Drop(reason)
        try:
            elements, effects = _convert_table(ctx, frame, el, tf)
        except _Drop:  # 칸 하나라도 못 옮기면(무늬 채우기·그라데이션 선 …) 표 전체를 그림으로
            raise _Drop(reason)
        for e in elements:
            e["_src"] = el
        return elements, effects
    if kind == "grpSp":
        xfrm = el.find(f"{_P}grpSpPr/{_A}xfrm")
        if xfrm is None or xfrm.find(f"{_A}off") is None or xfrm.find(f"{_A}ext") is None:
            raise _Drop("group")
        child_tf = _child_transform(tf, xfrm)
        out, effects = [], 0
        for i, child in enumerate(c for c in el if _local(c.tag) in _SHAPE_TAGS):
            try:
                elements, effect = _convert(ctx, frame, child, child_tf, out_dir, f"{name}_{i + 1}")
            except _Drop as drop:
                elements, effect = _dropped(ctx, frame, child, child_tf, drop.args[0], out_dir, f"{name}_{i + 1}"), 0
            out += elements
            effects += effect
        gx, gy, gw, gh = _apply(tf, *_xywh(xfrm))
        _transform_group(out, frame, (gx, gy, gw, gh), _rot(xfrm), xfrm.get("flipH") == "1", xfrm.get("flipV") == "1")
        return out, effects
    raise _Drop("other")  # AlternateContent·contentPart 등


_SHAPE_TAGS = ("sp", "cxnSp", "pic", "graphicFrame", "grpSp")


# 앱 발표 창이 트는 동영상(ppt_tool PLAYABLE_VIDEO_EXTENSIONS 와 같다).
_VIDEO_EXTS = (".mp4", ".m4v", ".mov", ".webm")


def _dropped(ctx, frame, el, tf, reason, out_dir, name):
    """못 바꾼 도형 → [떼어 낼 자리] (+ 동영상이면 `video` 요소 — 포스터는 배경에 남고 앱이 그 자리에 동영상을 튼다)."""
    out = [_detached(ctx, frame, el, tf, reason)]
    if reason == "media":
        try:
            video = _video_element(ctx, frame, el, tf, out_dir, name)
        except Exception as error:  # 동영상을 못 꺼내도 포스터는 남는다
            print(json.dumps({"warning": f"동영상을 꺼내지 못했습니다: {error}"}, ensure_ascii=True), file=sys.stderr)
            video = None
        if video:
            out.append(video)
    return out


def _video_element(ctx, frame, el, tf, out_dir, name):
    """동영상 그림 → {type: video, id, rect, path}(파일은 out_dir 로 꺼낸다). 소리·재생 못 하는 형식·없는 연결 파일은 None.

    내장 파일은 p14:media r:embed, 연결만 한 파일은 a:videoFile r:link(file:///… 또는 PPT 기준 상대 경로)가 가리킨다.
    앱이 모르는 type 이라 옛 앱은 보존만 한다(PageUnknownElement)."""
    import shutil
    import urllib.parse

    nv = el.find(f"{_P}nvPicPr/{_P}nvPr")
    video = None if nv is None else nv.find(f"{_A}videoFile")
    xfrm = ctx.xfrm(el)
    if video is None or xfrm is None:
        return None
    rels = ctx.slide.part.rels
    media = next((c for c in nv.iter() if _local(c.tag) == "media"), None)
    for rid in (media.get(f"{_R}embed") if media is not None else None, video.get(f"{_R}link")):
        rel = rels.get(rid) if rid else None
        if rel is None:
            continue
        if rel.is_external:
            target = rel.target_ref
            linked = urllib.parse.unquote(target[len("file:///"):] if target.startswith("file:///") else target)
            src = Path(linked)
            if not src.is_absolute():
                src = Path(ctx.source_dir or ".") / src
            ext = src.suffix.lower()
            if ext not in _VIDEO_EXTS or not src.is_file():
                continue
            path = Path(out_dir) / f"{name}_video{ext}"
            shutil.copyfile(src, path)
        else:
            part = rel.target_part
            ext = "." + str(part.partname).rsplit(".", 1)[-1].lower()
            if ext not in _VIDEO_EXTS:
                continue
            path = Path(out_dir) / f"{name}_video{ext}"
            path.write_bytes(part.blob)
        x, y, w, h = _apply(tf, *_xywh(xfrm))
        return {"type": "video", "id": _new_id(), "rect": frame.rect(x, y, w, h), "path": str(path)}
    return None


def _detached(ctx, frame, el, tf, reason):
    """요소로 못 바꾼 도형 → 떼어 낼 자리. 배경을 두 번 구워(그 도형 있음·없음) 그 도형만 잘라 그림 요소로 바꾼다.
    box = 캔버스 픽셀 바깥 상자(실수). media 는 떼지 않고 배경에 둔다(keep)."""
    x0, y0, x1, y1 = _item_bbox(ctx, el, tf)

    def px(v, off, size, full):
        return min(max((v + off) / size * full, 0), full)

    # 도형은 xfrm 상자 밖으로도 그린다(광선·부드러운 가장자리·넘친 세로 글, ext 보다 길게 그려진 표 행). 잘라 낼 자리를
    # 넓혀 두고 A·B 판이 다른 픽셀만 남긴다(`_detached_image`) — 다른 떼어 낼 자리와 겹치면 `_cluster_detached` 가 한 장으로 묶는다.
    # ponytail: 고정 여백 — 이보다 멀리 그려진 효과는 잘린다. 표는 행이 아래로만 늘어나니 캔버스 아래 끝까지.
    pad_x, pad_y = CANVAS_W * _DETACH_PAD, CANVAS_H * _DETACH_PAD
    box = (
        max(px(x0, frame.off_x, frame.canvas_w, CANVAS_W) - pad_x, 0),
        max(px(y0, frame.off_y, frame.canvas_h, CANVAS_H) - pad_y, 0),
        min(px(x1, frame.off_x, frame.canvas_w, CANVAS_W) + pad_x, CANVAS_W),
        CANVAS_H if _local(el.tag) == "graphicFrame" else min(px(y1, frame.off_y, frame.canvas_h, CANVAS_H) + pad_y, CANVAS_H),
    )
    return {"type": "_detach", "els": [el], "box": box, "reason": reason, "keep": reason == "media"}


_DETACH_PAD = 0.05  # 떼어 낼 자리 둘레 여백(캔버스 비율)


def _transform_group(elements, frame, group, rot, flip_h, flip_v):
    """그룹 회전·뒤집기를 자식 요소(그룹을 안 돌린 자리로 바꾼 것)에 입힌다 — 캔버스 픽셀에서 그룹 가운데를 축으로.
    뒤집기는 자리를 거울로 옮기고 도형은 flip 을 뒤집고 회전은 반대로, 그림은 파일을 뒤집는다. 글은 뒤집을 수 없어
    위아래 뒤집기를 180° 회전으로 본다(PowerPoint 와 같다). 선은 회전 대신 끝점을 옮긴다."""
    if not (rot or flip_h or flip_v):
        return
    gr = frame.rect(*group)
    cx, cy = (gr[0] + gr[2] / 2) * CANVAS_W, (gr[1] + gr[3] / 2) * CANVAS_H

    def point(px, py):
        if flip_h:
            px = 2 * cx - px
        if flip_v:
            py = 2 * cy - py
        return _rotate_point(px, py, cx, cy, rot)

    for e in elements:
        if e["type"] == "_detach":
            x0, y0, x1, y1 = e["box"]
            pts = [point(x, y) for x in (x0, x1) for y in (y0, y1)]
            e["box"] = (
                max(min(p[0] for p in pts), 0), max(min(p[1] for p in pts), 0),
                min(max(p[0] for p in pts), CANVAS_W), min(max(p[1] for p in pts), CANVAS_H),
            )
            continue
        x, y, w, h = e["rect"]
        x, y, w, h = x * CANVAS_W, y * CANVAS_H, w * CANVAS_W, h * CANVAS_H
        if e["type"] == "shape" and e.get("shape") in ("line", "arrow"):
            ax, ay = x + (w if e["flip_h"] else 0), y + (h if e["flip_v"] else 0)
            bx, by = x + (0 if e["flip_h"] else w), y + (0 if e["flip_v"] else h)
            (ax, ay), (bx, by) = point(ax, ay), point(bx, by)
            x, y, w, h, e["flip_h"], e["flip_v"] = _line_from_points(ax, ay, bx, by)
            e["rect"] = _ratio_rect(x, y, w, h)
            continue
        r = e.get("rot", 0)
        if flip_h != flip_v:
            r = -r
        if e["type"] in ("shape", "geom"):
            e["flip_h"] = e.get("flip_h", False) != flip_h
            e["flip_v"] = e.get("flip_v", False) != flip_v
        elif e["type"] == "image":
            _flip_image_file(e["path"], flip_h, flip_v)
        elif e["type"] == "text" and flip_v:
            r += 180
        r = round((r + rot) % 360, 3)
        ncx, ncy = point(x + w / 2, y + h / 2)
        e["rect"] = _ratio_rect(ncx - w / 2, ncy - h / 2, w, h)
        if r:
            e["rot"] = r
        else:
            e.pop("rot", None)


def _ratio_rect(x, y, w, h):
    """캔버스 픽셀 → 요소 rect(0~1)."""
    return [round(x / CANVAS_W, 5), round(y / CANVAS_H, 5), round(w / CANVAS_W, 5), round(h / CANVAS_H, 5)]


def _flip_image_file(path, flip_h, flip_v):
    from PIL import Image, ImageOps

    with Image.open(path) as image:
        image.load()
        fmt = image.format
        if flip_h:
            image = ImageOps.mirror(image)
        if flip_v:
            image = ImageOps.flip(image)
        if fmt == "JPEG":
            image.convert("RGB").save(path, quality=95)
        else:
            image.save(path)


def _item_bbox(ctx, el, tf=(1, 0, 1, 0)):
    xfrm = ctx.xfrm(el) if _local(el.tag) != "grpSp" else el.find(f"{_P}grpSpPr/{_A}xfrm")
    if xfrm is None or xfrm.find(f"{_A}off") is None or xfrm.find(f"{_A}ext") is None:
        return (float("-inf"),) * 2 + (float("inf"),) * 2  # 모르면 다 덮는다고 본다
    return _bbox(xfrm, tf)


def _slide_title(slide):
    for shape in slide.placeholders:
        if _ph_info(shape._element) and _ph_info(shape._element)[0] in ("title", "ctrTitle") and shape.has_text_frame:
            text = shape.text_frame.text.strip()
            if text:
                return text.splitlines()[0].strip()
    return None


def _appear_steps(root, items, box=None, scale=(1, 1)):
    """메인 시퀀스 → ({맨 위 도형 번호: (나타나는 단계, 사라지는 단계 | None)}, anim_lost 셈, {번호: 효과 키},
    {번호: [(이동 단계, (dx, dy) 캔버스 비율, 효과 키)]}).

    첫 묶음이 클릭 없이 시작(withEffect·afterEffect)하면 그 묶음은 단계 0(처음부터 — 효과는 슬라이드가 처음 보일 때),
    중간 묶음이 클릭 없이 시작하면 앞 클릭에 합친다(PowerPoint 는 앞 묶음 뒤 저절로 재생). 나타남이 먼저면 그 단계에
    나타나고(아니면 처음부터 보임), 그 뒤 첫 사라짐에 사라진다. 사라지는 단계 0 = 쉬는 장에선 한 번도 안 보임 — 요소를 뺀다.
    사라진 뒤 다시 나타남(끝까지 사라진 채)·문단 단위(상자째 첫 문단 단계, 문단 사라짐은 무시)·그룹 안 도형만 노린 것·
    강조·트리거는 센다. 이동 경로(animMotion, 시작점 → 끝점 직선)는 네 번째 값으로 — `_split_moves` 가 요소를 이동 전·후
    두 개로 나누고 뒤의 것에 이동 효과(move)를 단다(곡선 경로도 끝점까지 곧게 간다). 문단 단위·그룹 안 도형의 경로는 센다. 효과 키(`anim_in`·`anim_out`, `_effect_spec`)는 box(번호 → 슬라이드 비율 상자)가 있을 때만.
    """
    import ppt_tool  # 늦은 import — ppt_tool 이 이 모듈을 부른다

    groups = ppt_tool._click_steps(root, with_kind=True)
    top = {ppt_tool._shape_id(el): n for n, el in enumerate(items)}
    nested = {ppt_tool._shape_id(c) for el in items if _local(el.tag) == "grpSp" for c in ppt_tool._iter_shapes(el)}
    events, lost, moves = {}, {}, {}
    step, step_end, last_offset = -1, 0, 0
    for kind, effects, group in groups:
        for preset, spid, _, _ in effects:
            if preset == "emph":
                lost.setdefault(preset, set()).add(spid)
        effects = [e for e in effects if e[0] in ("entr", "exit", "path")]
        if not effects:
            continue
        if step < 0 or kind == "clickEffect":
            step = step + 1 if step >= 0 else (1 if kind == "clickEffect" else 0)
            offset = step_end = 0
        else:  # 클릭 없이 앞 묶음에 이어짐 — 같은 단계, 앞 묶음 뒤(이전과 함께면 앞 묶음과 같이)
            offset = last_offset if kind == "withEffect" else step_end
        last_offset = offset
        for preset, spid, paragraphs, node in effects:
            start = offset + _start_delay(node, group)
            step_end = max(step_end, start + _effect_dur(node))
            if preset == "path":
                delta = _motion_delta(node)
                if spid in top and paragraphs is None and delta:
                    spec = _move_spec(node, start, delta, scale)
                    moves.setdefault(top[spid], []).append((step, spec["fx"][0]["off"], spec))
                elif delta:
                    lost.setdefault("path", set()).add(spid)
                continue
            if spid in top:
                if paragraphs is not None:
                    lost.setdefault("paragraph", set()).add(spid)
                    if preset == "exit":
                        continue
                events.setdefault(top[spid], []).append((step, preset, node, start))
            elif spid in nested:
                lost.setdefault("group_child", set()).add(spid)
    # 동영상 누르면 멈추기(mediacall)는 PowerPoint 가 저절로 다는 것 — 앱 재생바가 같은 일을 한다.
    trigger = sum(1 for seq in root.iter(f"{_P}cTn") if seq.get("nodeType") == "interactiveSeq"
                  for c in seq.iter(f"{_P}cTn") if c.get("presetClass") not in (None, "mediacall"))
    if trigger:
        lost["trigger"] = set(range(trigger))
    steps, anims = {}, {}
    for n, evs in events.items():
        appear = evs[0][0] if evs[0][1] == "entr" else 0
        disappear = None
        keys = {}
        if evs[0][1] == "entr" and box:
            keys["anim_in"] = _effect_spec(evs[0][2], evs[0][3], box(n), scale)
        for step, preset, node, start in evs:
            if disappear is None and preset == "exit":
                disappear = step if step > appear else 0
                if disappear and box:
                    keys["anim_out"] = _effect_spec(node, start, box(n), scale)
            elif disappear is not None and preset == "entr":
                lost.setdefault("exit", set()).add(n)  # 다시 나타남 — 사라진 채로 둔다
                break
        if appear or disappear is not None:
            steps[n] = (appear, disappear)
        keys = {k: v for k, v in keys.items() if v}
        if keys and disappear != 0:
            anims[n] = keys
    used = {k for a, d in steps.values() for k in (a, d) if k} | {m[0] for mv in moves.values() for m in mv}
    if len(used) > ppt_tool.ANIM_MAX_STEPS_PER_SLIDE:
        lost["too_many"] = set(steps) | set(moves)
        steps, anims, moves = {}, {}, {}
    return steps, {kind: len(v) for kind, v in lost.items()}, anims, moves


# ── 효과 속성(길이·지연·동작) ─────────────────────────────────────────

def _cond_delay(ctn):
    cond = ctn.find(f"{_P}stCondLst/{_P}cond")
    v = cond.get("delay") if cond is not None else None
    return int(v) if v and v.lstrip("-").isdigit() else 0  # indefinite(클릭 기다림) = 0


def _start_delay(node, group):
    """효과 cTn 이 클릭 묶음 시작에서 몇 ms 뒤에 시작하는지 — 묶음 안 조상 cTn 의 지연을 다 더한다(이어서 실행 사슬)."""
    stop = group.find(f"{_P}cTn")
    total, x = 0, node
    while x is not None and x is not stop and x is not group:
        if x.tag == f"{_P}cTn":
            total += _cond_delay(x)
        x = x.getparent()
    return total


def _behaviors(node):
    kids = node.find(f"{_P}childTnLst")
    return [] if kids is None else [b for b in kids if b.find(f"{_P}cBhvr") is not None]


def _effect_dur(node):
    """효과 길이(ms) = 동작마다 (지연 + 길이) 중 가장 긴 것. indefinite 는 뺀다."""
    end = 0
    for b in _behaviors(node):
        ctn = b.find(f"{_P}cBhvr/{_P}cTn")
        dur = ctn.get("dur", "") if ctn is not None else ""
        if dur.isdigit():
            end = max(end, _cond_delay(ctn) + int(dur))
    return end


def _fmla(text, env):
    """PowerPoint 값 수식(`#ppt_x+.1`, `0-#ppt_w/2`) → 숫자. 모르면 None. 사칙연산·괄호·몇 함수만(eval 안 씀)."""
    import ast
    import math

    funcs = {"sin": math.sin, "cos": math.cos, "tan": math.tan, "abs": abs, "sqrt": math.sqrt, "min": min, "max": max}
    ops = {ast.Add: lambda a, b: a + b, ast.Sub: lambda a, b: a - b, ast.Mult: lambda a, b: a * b,
           ast.Div: lambda a, b: a / b, ast.Pow: lambda a, b: a ** b}

    def ev(n):
        if isinstance(n, ast.Expression):
            return ev(n.body)
        if isinstance(n, ast.Constant) and isinstance(n.value, (int, float)):
            return float(n.value)
        if isinstance(n, ast.Name) and n.id in env:
            return env[n.id]
        if isinstance(n, ast.UnaryOp) and isinstance(n.op, (ast.USub, ast.UAdd)):
            return -ev(n.operand) if isinstance(n.op, ast.USub) else ev(n.operand)
        if isinstance(n, ast.BinOp) and type(n.op) in ops:
            return ops[type(n.op)](ev(n.left), ev(n.right))
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in funcs:
            return funcs[n.func.id](*[ev(a) for a in n.args])
        raise ValueError(n)

    try:
        return ev(ast.parse(str(text).replace("#", "").replace("^", "**").strip(), mode="eval"))
    except (SyntaxError, ValueError, TypeError, ZeroDivisionError, OverflowError):
        return None


def _anim_values(b, env):
    """p:anim 의 키프레임 값(첫·끝). tavLst 가 없으면 from/to."""
    vals = []
    for tav in b.iter(f"{_P}tav"):
        v = next((x.get("val") for x in tav.iter() if x.tag in (f"{_P}fltVal", f"{_P}strVal", f"{_P}intVal")), None)
        vals.append(_fmla(v, env) if v is not None else None)
    if not vals:
        vals = [_fmla(b.get(k), env) if b.get(k) is not None else None for k in ("from", "to")]
    return (vals[0], vals[-1]) if vals and vals[0] is not None and vals[-1] is not None else None


def _effect_spec(node, start, box, scale):
    """효과 cTn → `anim_in`/`anim_out` 값 {start, dur, fx, ease?, src} (계약 `planning/ppt-animation/plan.md` 6절).

    fx 의 off = 효과 바깥 상태(나타내기 = 시작, 끝내기 = 끝): fade / clip(PowerPoint filter 이름·방향) /
    move(캔버스 비율 차이) / scale(배율) / rot(도). 바로 나타나기(set 만, 지연 없음)는 None — 지금처럼 그 단계에 바로.
    box = 슬라이드 비율 (x0, y0, x1, y1), scale = 슬라이드 비율 → 캔버스 비율.
    ponytail: 키프레임은 첫·끝만(튕기기 같은 중간 값 버림), animMotion(경로)·animClr 무시.
    """
    import math

    out = node.get("presetClass") == "exit"
    x0, y0, x1, y1 = box if all(math.isfinite(v) for v in box) else (0, 0, 0, 0)  # 상자를 모름 — 이동·크기는 0 기준
    env = {"ppt_x": (x0 + x1) / 2, "ppt_y": (y0 + y1) / 2, "ppt_w": x1 - x0, "ppt_h": y1 - y0}
    fx, move, size = [], [0.0, 0.0], [1.0, 1.0]
    for b in _behaviors(node):
        tag = _local(b.tag)
        attrs = [a.text for a in b.iter(f"{_P}attrName")]
        if tag == "animEffect":
            name = b.get("filter", "")
            if name == "fade":
                fx.append({"t": "fade"})
            elif name:
                shape, _, arg = name.partition("(")
                fx.append({"t": "clip", "shape": shape.strip(), **({"dir": arg.rstrip(")")} if arg else {})})
        elif tag == "anim" and attrs:
            pair = _anim_values(b, env)
            if pair is None:
                continue
            v = pair[-1] if out else pair[0]
            a = attrs[0]
            if a in ("ppt_x", "ppt_y"):
                i = a == "ppt_y"
                move[i] = (v - env[a]) * scale[i]
            elif a in ("ppt_w", "ppt_h") and env[a] > 0:
                size[a == "ppt_h"] = max(v / env[a], 0)
            elif a in ("style.rotation", "r"):
                fx.append({"t": "rot", "off": round(v, 2)})
            elif a == "style.opacity" and v < 1:
                fx.append({"t": "fade"})
        elif tag == "animScale":
            src = b.find(f"{_P}from")
            if src is not None:
                fx.append({"t": "scale", "off": [_int(src.get("x")) / 100000, _int(src.get("y")) / 100000]})
        elif tag == "animRot" and b.get("by"):
            by = _int(b.get("by")) / 60000
            fx.append({"t": "rot", "off": round(by if out else -by, 2)})
    if move != [0.0, 0.0]:
        fx.append({"t": "move", "off": [round(move[0], 5), round(move[1], 5)]})
    if size != [1.0, 1.0]:
        fx.append({"t": "scale", "off": [round(size[0], 5), round(size[1], 5)]})
    if not fx and not start:
        return None
    spec = {"start": start, "dur": _effect_dur(node) if fx else 0, "fx": fx}
    accel, decel = _int(node.get("accel")) / 100000, _int(node.get("decel")) / 100000
    if accel or decel:
        spec["ease"] = [accel, decel]
    spec["src"] = {"preset": _int(node.get("presetID")), "sub": _int(node.get("presetSubtype"))}
    return spec


_ANIM_KEYS = ("anim_in", "anim_out")


def _motion_delta(node):
    """이동 경로 효과 → 시작점에서 끝점까지 (dx, dy) 슬라이드 비율. 경로가 없거나 제자리면 None.
    경로 글(`M 0 0 L 0.29 0.004 E`)의 첫 점·끝 점만 본다(ponytail: 곡선·꺾인 경로도 끝점까지 곧게)."""
    import re

    for m in node.iter(f"{_P}animMotion"):
        nums = [float(v) for v in re.findall(r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?", m.get("path") or "")]
        if len(nums) >= 4:
            dx, dy = nums[-2] - nums[0], nums[-1] - nums[1]
            if abs(dx) > 1e-4 or abs(dy) > 1e-4:
                return dx, dy
        by = m.find(f"{_P}by")
        if by is not None:  # path 없이 by(1/100000 비율)만 있는 경우
            dx, dy = _int(by.get("x")) / 100000, _int(by.get("y")) / 100000
            if dx or dy:
                return dx, dy
    return None


def _move_spec(node, start, delta, scale):
    """이동 경로 → 이동 뒤 요소의 `anim_in`: 이동 전 자리(off = -이동 거리, 캔버스 비율)에서 지금 자리로 온다."""
    dx, dy = delta[0] * scale[0], delta[1] * scale[1]
    spec = {"start": start, "dur": _effect_dur(node), "fx": [{"t": "move", "off": [round(-dx, 5), round(-dy, 5)]}]}
    accel, decel = _int(node.get("accel")) / 100000, _int(node.get("decel")) / 100000
    if accel or decel:
        spec["ease"] = [accel, decel]
    spec["src"] = {"preset": _int(node.get("presetID")), "sub": _int(node.get("presetSubtype"))}
    return spec


def _split_moves(e, moves, appear, disappear):
    """요소 하나 → 이동 단계마다 나눈 요소들. 앞 조각은 다음 이동 단계에서 (효과 없이) 사라지고, 뒤 조각은 그 단계에
    옮긴 자리에서 이동 효과로 나타난다 — 넘기면 미끄러져 가는 것처럼 보인다. 나타나는 효과는 첫 조각, 사라지는 효과는 끝 조각."""
    out, rect = [], list(e["rect"])
    bounds = [appear or 0] + [m[0] for m in moves] + [disappear]
    for i in range(len(bounds) - 1):
        piece = {k: v for k, v in e.items() if k not in ("appear", "disappear", *_ANIM_KEYS)}
        if i:
            off = moves[i - 1][1]
            rect = [round(rect[0] - off[0], 5), round(rect[1] - off[1], 5), rect[2], rect[3]]
            piece["id"] = _new_id()
            piece["anim_in"] = moves[i - 1][2]
        elif "anim_in" in e:
            piece["anim_in"] = e["anim_in"]
        if i == len(bounds) - 2 and "anim_out" in e:
            piece["anim_out"] = e["anim_out"]
        piece["rect"] = list(rect)
        piece.update(_step_keys(bounds[i], bounds[i + 1]))
        out.append(piece)
    return out


def _step_keys(appear, disappear):
    """요소 JSON 에 얹을 키 — 0·None 은 안 쓴다(옛 JSON 과 같게)."""
    return {**({"appear": appear} if appear else {}), **({"disappear": disappear} if disappear else {})}


def _number_steps(info):
    """쓰인 단계(나타남·사라짐 합쳐)만 1..n 으로 다시 매기고 info['steps'] = n + 1(1 = 애니메이션 없음)."""
    keys = ("appear", "disappear")
    rank = {k: i + 1 for i, k in enumerate(sorted({e[key] for e in info["elements"] for key in keys if key in e}))}
    for e in info["elements"]:
        for key in keys:
            if key in e:
                e[key] = rank[e[key]]
    info["steps"] = len(rank) + 1


def convert_slide(prs, slide, index, frame, out_dir, theme_cache):
    """슬라이드 하나 → (결과 dict, 사본에서 지울 도형 목록).

    결과 elements 에는 떼어 낼 자리(`type: _detach`)가 겹침 순서대로 섞여 있다 — 배경을 구우면(`_bake_backgrounds`)
    그 도형만 잘라 낸 그림 요소로 바뀌고, 굽지 않으면 빠진다. 서로 겹치는 떼어 낼 자리는 한 장으로 묶는다
    (따로 자르면 서로의 조각이 비친다) — 자리는 가장 아래 것.
    """
    ctx = _Slide(prs, slide, theme_cache)
    tree = slide._element.find(f"{_P}cSld/{_P}spTree")
    items = [c for c in tree if _local(c.tag) not in ("nvGrpSpPr", "grpSpPr", "extLst")]
    results = []  # [el, elements, effects]
    for n, el in enumerate(items):
        try:
            elements, effects = _convert(ctx, frame, el, (1, 0, 1, 0), out_dir, f"s{index:03d}_{n + 1}")
            results.append([el, elements, effects])
        except _Drop as drop:
            results.append([el, _dropped(ctx, frame, el, (1, 0, 1, 0), drop.args[0], out_dir, f"s{index:03d}_{n + 1}"), 0])
        except Exception as error:  # 이상한 도형 하나 때문에 가져오기 전체가 죽지 않게
            print(json.dumps({"warning": f"슬라이드 {index} 도형을 그림으로 둡니다: {error}"}, ensure_ascii=True), file=sys.stderr)
            results.append([el, [_detached(ctx, frame, el, (1, 0, 1, 0), "other")], 0])
    sw, sh = prs.slide_width, prs.slide_height
    steps, lost, anims, moves = _appear_steps(
        slide._element, items,
        box=lambda n: tuple(v / d for v, d in zip(_item_bbox(ctx, items[n]), (sw, sh, sw, sh))),
        scale=(sw / frame.canvas_w, sh / frame.canvas_h))
    removals = []
    for n, r in enumerate(results):
        el, elements, _ = r
        appear, disappear = steps.get(n, (0, None))
        if disappear == 0:  # 쉬는 장에선 안 보인다 — 요소도 배경도 없이
            for e in elements:
                if e["type"] == "image":
                    Path(e["path"]).unlink(missing_ok=True)
            r[1], r[2] = [], 0
            removals.append(el)
            continue
        if not elements and _local(el.tag) != "grpSp":
            removals.append(el)  # 안 보이는 도형
        for e in elements:
            if e["type"] == "video":
                continue  # 포스터는 배경에 남고 동영상은 그 페이지 내내 — 단계 없음
            if e["type"] != "_detach":
                removals.append(e.pop("_src"))
            if n in steps:
                e.update(_step_keys(appear, disappear))
            e.update(anims.get(n, {}))
        mv = [m for m in moves.get(n, []) if m[0] > appear and (disappear is None or m[0] < disappear)]
        if mv:
            split = []
            for e in elements:
                if e["type"] in ("_detach", "video"):  # 떼어 낸 그림은 자리를 모른다 — 처음 자리 그대로
                    split.append(e)
                    lost["path"] = lost.get("path", 0) + (e["type"] == "_detach")
                else:
                    split += _split_moves(e, mv, appear, disappear)
            r[1] = split
    dropped = {}
    flat = []
    for _, elements, _ in results:
        for e in elements:
            if e["type"] == "_detach":
                dropped[e["reason"]] = dropped.get(e["reason"], 0) + 1
                if e["keep"]:
                    continue  # media — 배경에 그대로
            flat.append(e)
    overlap = _cluster_detached(flat)
    if overlap:
        lost["overlap"] = lost.get("overlap", 0) + overlap
    info = {
        "index": index,
        "hidden": False,
        "title": _slide_title(slide),
        "background_png": None,
        "elements": flat,
        "dropped": dropped,
        "effects_lost": sum(r[2] for r in results),
    }
    if lost:
        info["anim_lost"] = lost
    return info, removals


def _cluster_detached(elements):
    """겹치는 떼어 낼 자리를 하나로 합친다(가장 아래 자리에, 상자는 합집합). 클릭 단계가 서로 다르면 처음부터 보이게 두고
    그 수를 돌려준다(anim_lost.overlap)."""
    spots = [e for e in elements if e["type"] == "_detach"]
    merged = True
    while merged:
        merged = False
        for i, a in enumerate(spots):
            for b in spots[i + 1:]:
                if _overlaps(a["box"], b["box"]):
                    a["els"] += b["els"]
                    a["box"] = (min(a["box"][0], b["box"][0]), min(a["box"][1], b["box"][1]),
                                max(a["box"][2], b["box"][2]), max(a["box"][3], b["box"][3]))
                    a.setdefault("members", [_step_keys(a.get("appear"), a.get("disappear"))])
                    a["members"].append(_step_keys(b.get("appear"), b.get("disappear")))
                    spots.remove(b)
                    elements.remove(b)
                    merged = True
                    break
            if merged:
                break
    overlap = 0
    for a in spots:
        members = a.pop("members", None)
        if members and any(m != members[0] for m in members):
            overlap += sum(1 for m in members if m)
            for key in ("appear", "disappear", *_ANIM_KEYS):
                a.pop(key, None)
    return overlap


# ── 글꼴 ──────────────────────────────────────────────────────────────

def _font_dirs():
    home = Path.home()
    if sys.platform == "win32":
        windir = Path(os.environ.get("WINDIR", r"C:\Windows"))
        local = os.environ.get("LOCALAPPDATA")
        return [windir / "Fonts"] + ([Path(local) / "Microsoft" / "Windows" / "Fonts"] if local else [])
    if sys.platform == "darwin":
        from glob import glob
        return [Path(p) for p in (
            "/System/Library/Fonts", "/Library/Fonts", str(home / "Library" / "Fonts"),
            *glob("/System/Library/AssetsV2/com_apple_MobileAsset_Font*"),
            "/Applications/Microsoft PowerPoint.app/Contents/Resources/DFonts",  # ppt_tool.MAC_POWERPOINT_FONTS
        )]
    return [Path("/usr/share/fonts"), Path("/usr/local/share/fonts"), home / ".fonts", home / ".local/share/fonts"]


def _font_faces(f):
    """TTF/OTF/TTC 파일(바이너리 열기) → [(이름 목록(name ID 1·4·16, 모든 언어), 글꼴 번호(TTC 안 몇 번째, 아니면 0), 굵기, 기울임)].
    파일 전체가 아니라 머리·표 목록·name·OS/2 표만 읽는다(Windows 는 글꼴 폴더가 수백 MB 이고 읽는 파일마다 백신이 검사한다)."""
    def read(offset, length):
        f.seek(offset)
        data = f.read(length)
        if len(data) < length:
            raise ValueError("짧은 글꼴 파일")
        return data

    offsets = [0]
    if read(0, 4) == b"ttcf":
        count = struct.unpack(">I", read(8, 4))[0]
        offsets = list(struct.unpack(f">{count}I", read(12, 4 * count)))
    faces = []
    for face, base in enumerate(offsets):
        num = struct.unpack(">H", read(base + 4, 2))[0]
        directory = read(base + 12, 16 * num)
        names, weight, italic = [], 400, False
        for i in range(num):
            rec = 16 * i
            tag = directory[rec:rec + 4]
            table, size = struct.unpack(">II", directory[rec + 8:rec + 16])
            if tag == b"OS/2" and size >= 64:
                data = read(table, 64)
                selection = struct.unpack(">H", data[62:64])[0]
                weight = struct.unpack(">H", data[4:6])[0] or 400
                weight = weight * 100 if weight < 10 else weight
                if selection & 0x20:  # 굵게 표시가 있으면 굵기 값이 400 이어도 굵은 글꼴
                    weight = max(weight, 700)
                italic = bool(selection & 0x01)
            if tag != b"name":
                continue
            data = read(table, size)
            _, count, strings = struct.unpack(">HHH", data[:6])
            for j in range(count):
                platform, enc, _, name_id, length, off = struct.unpack(">6H", data[6 + 12 * j:18 + 12 * j])
                if name_id not in (1, 4, 16):
                    continue
                raw = data[strings + off:strings + off + length]
                if platform in (0, 3):
                    names.append(raw.decode("utf-16-be", "ignore").strip())
                elif platform == 1 and enc == 0:
                    names.append(raw.decode("mac_roman", "ignore").strip())
        faces.append((list(dict.fromkeys(n for n in names if n)), face, weight, italic))
    return faces


def _pick_faces(faces):
    """한 이름의 글꼴 파일들 [(경로, 번호, 굵기, 기울임)] → [보통(경로, 번호), 굵게(있을 때)]. 기울임은 앱이 기울여 그린다.
    규칙은 font_library.dart pickFontFaces 와 같다."""
    regular = min(faces, key=lambda f: (f[3], abs(f[2] - 400)))
    bold = min((f for f in faces if not f[3] and f[2] >= 600), key=lambda f: abs(f[2] - 700), default=None)
    return [regular[:2]] + ([bold[:2]] if bold and bold[:2] != regular[:2] else [])


@functools.lru_cache(maxsize=None)
def installed_fonts():
    """이 PC 에 깔린 글꼴 {이름(한글·영문 모두): [보통(파일 경로, TTC 안 번호), 굵게(있을 때)]}."""
    found = {}
    for folder in _font_dirs():
        if not folder.is_dir():
            continue
        for root, _, files in os.walk(folder):
            for file in files:
                if file.lower().endswith((".ttf", ".otf", ".ttc")):
                    path = Path(root, file)
                    try:
                        with open(path, "rb") as f:
                            faces = _font_faces(f)
                        for names, *face in faces:
                            for name in names:
                                found.setdefault(name, []).append((str(path), *face))
                    except (OSError, struct.error, ValueError):
                        pass
    return {name: _pick_faces(faces) for name, faces in found.items()}


def _embedded_fonts(pptx_path):
    """PPT 에 심은 글꼴 → [{family, path, index}](보통·굵게 파일마다 하나). 큰 글꼴은 푸는 데 10초가 넘어 이 PC 에 있는 것은 안 푼다."""
    import zipfile

    import ppt_tool  # 늦은 import — ppt_tool 이 이 모듈을 부른다

    found = []
    rels = "{http://schemas.openxmlformats.org/package/2006/relationships}Relationship"
    try:
        with zipfile.ZipFile(pptx_path) as archive:
            targets = {n.get("Id"): n.get("Target") for n in
                       etree.fromstring(archive.read("ppt/_rels/presentation.xml.rels")).iter(rels)}
            for font in etree.fromstring(archive.read("ppt/presentation.xml")).iter(f"{_P}embeddedFont"):
                family = font.find(f"{_P}font").get("typeface")
                if family in APP_FONTS or family in installed_fonts():
                    continue
                for style in ("regular", "bold"):  # 기울임은 앱이 기울여 그린다
                    node = font.find(f"{_P}{style}")
                    target = targets.get(node.get(f"{_R}id")) if node is not None else None
                    if not target:
                        continue
                    name = target.lstrip("/") if target.startswith("/") else f"ppt/{target}"
                    path = ppt_tool.unpack_embedded_font(archive.read(name))
                    if path:
                        found.append({"family": family, "path": str(path), "index": 0})
    except (OSError, KeyError, AttributeError, zipfile.BadZipFile, etree.XMLSyntaxError) as error:
        print(json.dumps({"warning": f"심은 글꼴 목록을 못 읽었습니다: {error}"}, ensure_ascii=True), file=sys.stderr)
    return found


def _used_fonts(slides):
    used = set()
    for s in slides:
        for e in (part for e in s["elements"] for part in e.get("cells", [e])):
            if e.get("text"):
                used.add(e.get("font_family", "Pretendard"))
            for op in json.loads(e.get("rich") or "[]"):
                font = op.get("attributes", {}).get("font")
                if font:
                    used.add(font)
    return used


def _progress(stage, **counts):
    """진행 상황 한 줄(stderr). stdout 은 결과 JSON 자리라 건드리지 않는다. 형식은 shapes-contract.md."""
    print(json.dumps({"progress": stage, **counts}, ensure_ascii=True), file=sys.stderr, flush=True)


# ── 두 번 굽기 ────────────────────────────────────────────────────────

def _remove(elements):
    for el in elements:
        parent = el.getparent()
        if parent is not None:
            parent.remove(el)


_BULKY_RELS = ("image", "hdphoto", "media", "video", "audio", "chart", "chartEx", "package", "oleObject")


def _drop_unused_parts(prs):
    """지운 도형이 쓰던 그림·동영상·차트를 사본에서 뺀다. 도형만 지우면 파일은 그대로 남아(200MB PPT 면 사본도 200MB)
    PowerPoint 가 두 번 여는 동안 시간 초과가 난다. 남은 XML 이 가리키는 것과 레이아웃·메모는 둔다."""
    for slide in prs.slides:
        used = {v for node in slide._element.iter() for v in node.attrib.values()}
        rels = slide.part.rels
        for rid, rel in list(rels.items()):
            if rel.reltype.rsplit("/", 1)[-1] in _BULKY_RELS and rid not in used:
                rels.pop(rid)


def _baked_pages(prs, folder, to_pdf, slides, report):
    """지금 prs 를 구워 숨기지 않은 슬라이드마다 (1920x1080 그림, slides[i]).
    report(0~1 또는 None) = 이번 굽기가 어디까지 됐는지. PDF 만들기가 8할이다(164장 실측 65초 / 13초)."""
    import pymupdf
    from PIL import Image

    folder.mkdir()
    stripped = folder / "layout.pptx"
    _drop_unused_parts(prs)
    prs.save(str(stripped))
    pdf_dir = folder / "pdf"
    pdf_dir.mkdir()
    pdf_path = to_pdf(stripped, pdf_dir, lambda part: report(None if part is None else part * 0.8))
    pymupdf.TOOLS.mupdf_display_errors(False)
    pymupdf.TOOLS.mupdf_display_warnings(False)
    with pymupdf.open(str(pdf_path)) as document:
        if document.page_count != len(slides):
            raise RuntimeError(f"구운 쪽 수({document.page_count})가 슬라이드 수({len(slides)})와 다릅니다")
        for done, (page, info) in enumerate(zip(document, slides)):
            report(0.8 + 0.2 * done / len(slides))
            if info["hidden"]:
                continue
            zoom = min(CANVAS_W / max(page.rect.width, 1), CANVAS_H / max(page.rect.height, 1))
            pixmap = page.get_pixmap(matrix=pymupdf.Matrix(zoom, zoom))
            image = Image.frombytes("RGB", (pixmap.width, pixmap.height), pixmap.samples)
            if image.size != (CANVAS_W, CANVAS_H):
                canvas = Image.new("RGB", (CANVAS_W, CANVAS_H), "black")
                canvas.paste(image, ((CANVAS_W - image.width) // 2, (CANVAS_H - image.height) // 2))
                image = canvas
            yield image, info


def _detached_image(a, b):
    """A 판 조각(그 도형 있음)과 B 판 조각(없음) → (투명 바탕 RGBA, 그린 자리 bbox) — 두 판이 같은 픽셀은 투명.
    가장자리 안티에일리어싱은 차이만큼 반투명. 다른 데가 없으면 (None, None)."""
    from PIL import Image, ImageChops

    diff = ImageChops.difference(a, b)
    r, g, bl = diff.split()
    strength = ImageChops.lighter(ImageChops.lighter(r, g), bl)
    alpha = strength.point(lambda v: 255 if v >= _DETACH_THRESHOLD else v * 255 // _DETACH_THRESHOLD)
    box = alpha.point(lambda v: 255 if v >= 8 else 0).getbbox()
    if box is None:
        return None, None
    out = a.convert("RGBA")
    out.putalpha(alpha)
    return out.crop(box), box


_DETACH_THRESHOLD = 24  # 채널 차이 이만큼이면 불투명(PDF 굽기 잡음·JPEG 아님 — 같은 판 두 번이라 작다)


def _bake_backgrounds(prs, slides, removals, frame, out_dir, to_pdf):
    """요소로 바꾼 도형을 지운 사본을 구워 slides[i]['background_png'] 를 채우고, 떼어 낼 자리(`_detach`)를 그림 요소로 바꾼다.

    떼어 낼 자리가 있으면 두 번 굽는다 — A 판(그 도형 있음)과 B 판(지움, 배경)이 다른 픽셀만 남겨 투명 바탕 그림으로 자르고
    그 자리(겹침 순서)에 그림 요소로 둔다. 회전 도형도 그린 모양대로 잘린다(바깥 상자 안 다른 픽셀만).
    """
    for slide in prs.slides:
        root = slide._element
        root.attrib.pop("show", None)  # 숨긴 장도 굽는다 — 쪽 번호 = 슬라이드 번호로 맞추려고
        timing = root.find(f"{_P}timing")
        if timing is not None:
            root.remove(timing)  # 지운 도형을 가리키는 애니메이션이 남지 않게
    _remove(removals)
    for slide, info in zip(prs.slides, slides):
        if info["hidden"]:  # 쪽 번호만 맞추면 된다 — 그 안의 큰 그림은 구울 필요가 없다
            _remove([el for el in slide.shapes._spTree if _local(el.tag) not in ("nvGrpSpPr", "grpSpPr", "extLst")])
    spots = {
        info["index"]: [e for e in info["elements"] if e["type"] == "_detach"]
        for info in slides if not info["hidden"]
    }
    with tempfile.TemporaryDirectory(prefix="praise_ppt_layout_") as temp:
        crops = {}  # id(spot) → A 판 조각 경로
        passes = 2 if any(spots.values()) else 1

        def report(part, number=1):
            extra = {} if part is None else {"percent": round(3 + 94 * (number - 1 + part) / passes, 1)}
            _progress("render", **({"n": 2} if number == 2 else {}), **extra)

        if any(spots.values()):
            for image, info in _baked_pages(prs, Path(temp) / "a", to_pdf, slides, report):
                for k, spot in enumerate(spots.get(info["index"], ())):
                    box = tuple(round(v) for v in spot["box"])
                    if box[2] <= box[0] or box[3] <= box[1]:
                        continue  # 캔버스 밖 — 어차피 안 보인다
                    path = Path(temp) / f"a_{info['index']:03d}_{k}.png"
                    image.crop(box).save(path)
                    crops[id(spot)] = (path, box)
            for found in spots.values():
                for spot in found:
                    _remove(spot["els"])
            _progress("render", n=2)
        from PIL import Image

        for image, info in _baked_pages(
                prs, Path(temp) / "b", to_pdf, slides, lambda part: report(part, passes)):
            path = Path(out_dir) / f"bg_{info['index']:03d}.png"
            image.save(path)
            info["background_png"] = str(path)
            out = []
            for e in info["elements"]:
                if e["type"] != "_detach":
                    out.append(e)
                    continue
                crop = crops.get(id(e))
                if crop is None:
                    continue
                with Image.open(crop[0]) as a:
                    piece, inner = _detached_image(a.convert("RGB"), image.crop(crop[1]))
                if piece is None:
                    continue  # 배경과 똑같다 — 떼어 낼 것이 없다
                x0, y0 = crop[1][0] + inner[0], crop[1][1] + inner[1]
                file = Path(out_dir) / f"s{info['index']:03d}_cut{len(out) + 1}.png"
                piece.save(file)
                out.append({
                    "type": "image", "id": _new_id(),
                    "rect": _ratio_rect(x0, y0, piece.width, piece.height),
                    "path": str(file), **_step_keys(e.get("appear"), e.get("disappear")),
                    **{k: e[k] for k in _ANIM_KEYS if k in e},
                })
            info["elements"] = out


def layout_presentation(pptx_path, out_dir, to_pdf=None, source_name=None, source_dir=None):
    """pptx → 결과 dict. to_pdf(pptx, 폴더, 진행 알림(0~1, 모르면 None)) → pdf 경로를 주면 배경 그림까지 굽는다(None 이면 굽지 않음 — 테스트용).
    source_dir = 원본 PPT 폴더(연결만 한 동영상의 상대 경로 기준, 없으면 pptx 폴더)."""
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    prs = Presentation(str(pptx_path))
    prs._ws_source_dir = str(source_dir or Path(pptx_path).parent)
    width, height = prs.slide_width, prs.slide_height
    frame = _Frame(width, height)
    theme_cache, slides, removals = {}, [], []
    _embedded[:] = _embedded_fonts(pptx_path)
    _char_em.cache_clear()
    total = len(prs.slides)
    for index, slide in enumerate(prs.slides, start=1):
        _progress("read", n=index, total=total, percent=round(3 * index / total, 1))
        if slide._element.get("show") in ("0", "false"):
            slides.append({
                "index": index, "hidden": True, "title": _slide_title(slide), "background_png": None,
                "elements": [], "dropped": {}, "effects_lost": 0, "steps": 1,
            })
            continue
        info, remove = convert_slide(prs, slide, index, frame, out_dir, theme_cache)
        slides.append(info)
        removals += remove
    if to_pdf is not None:
        _progress("render")
        _bake_backgrounds(prs, slides, removals, frame, out_dir, to_pdf)
    else:  # 굽지 않으면 떼어 낼 자리는 그릴 그림이 없다
        for info in slides:
            info["elements"] = [e for e in info["elements"] if e["type"] != "_detach"]
    for info in slides:
        if not info["hidden"]:
            _number_steps(info)
    used = _used_fonts(slides)
    if used - APP_FONTS:
        _progress("fonts", percent=97)
    installed = installed_fonts() if used - APP_FONTS else {}
    embedded = [f for f in _embedded if f["family"] in used - APP_FONTS - installed.keys()]
    return {
        "source_name": source_name or Path(pptx_path).name,
        "slide_size": {"width": width, "height": height},
        "aspect": round(width / height, 4),
        "letterboxed": abs(width / height - CANVAS_ASPECT) > 0.01,
        "slides": slides,
        "fonts": sorted(used),
        "fonts_missing": sorted(used - APP_FONTS - installed.keys() - {f["family"] for f in embedded}),
        # 앱 목록엔 없지만 이 PC 에 깔렸거나 PPT 에 심은 글꼴 — 앱이 이 파일을 읽어 그 이름으로 올린다(복사하지 않는다).
        "fonts_installed": [
            {"family": f, "path": path, "index": index}
            for f in sorted(used - APP_FONTS) for path, index in installed.get(f, ())
        ] + embedded,
    }
