"""DrawingML 도형 정의(프리셋 정의·a:custGeom) → JSON. 표준 라이브러리만 쓴다.

앱 `lib/src/features/praise/domain/shape_geometry.dart` 가 이 JSON 을 계산한다.
`pptx_layout.py`(custGeom 가져오기)가 쓰고, 프리셋 에셋 `assets/shapes/preset_shapes.json`(`scripts/make_basic_shapes.py` 가 만듦)도 같은 모양이다.
"""

import json
import os
import sys

A = "{http://schemas.openxmlformats.org/drawingml/2006/main}"


def _local(tag):
    return tag.rsplit("}", 1)[-1] if isinstance(tag, str) else ""  # lxml 주석·처리 명령은 tag 가 함수


def _gds(parent):
    return [[gd.get("name"), gd.get("fmla")] for gd in (parent if parent is not None else [])]


def custom_geometry(node, ns=A):
    """`a:custGeom` 이나 프리셋 정의 요소 하나 → JSON 모양. ns = 자식 태그 이름공간."""
    rect = node.find(f"{ns}rect")
    paths = []
    path_list = node.find(f"{ns}pathLst")
    for p in (path_list if path_list is not None else []):
        cmds = []
        for c in p:
            kind = _local(c.tag)
            pts = [v for q in c.findall(f"{ns}pt") for v in (q.get("x"), q.get("y"))]
            if kind == "moveTo":
                cmds.append(["M", *pts])
            elif kind == "lnTo":
                cmds.append(["L", *pts])
            elif kind == "quadBezTo":
                cmds.append(["Q", *pts])
            elif kind == "cubicBezTo":
                cmds.append(["C", *pts])
            elif kind == "arcTo":
                cmds.append(["A", c.get("wR"), c.get("hR"), c.get("stAng"), c.get("swAng")])
            elif kind == "close":
                cmds.append(["Z"])
        paths.append({
            "w": int(p.get("w", 0)),
            "h": int(p.get("h", 0)),
            "fill": p.get("fill", "norm"),
            "stroke": p.get("stroke", "true") not in ("false", "0"),
            "cmds": cmds,
        })
    out = {
        "av": _gds(node.find(f"{ns}avLst")),
        "gd": _gds(node.find(f"{ns}gdLst")),
        "rect": [rect.get(k) for k in ("l", "t", "r", "b")] if rect is not None else ["l", "t", "r", "b"],
        "paths": paths,
    }
    handles = _xy_handles(node.find(f"{ns}ahLst"), ns)
    if handles:
        out["ah"] = handles
    return out


def _xy_handles(node, ns):
    """`a:ahLst` 의 `ahXY` → 앱 손잡이 형식 `{x, y, adj_x, min_x, max_x, adj_y, min_y, max_y}`.
    범위가 수식(가이드 이름)이거나 극좌표 손잡이(`ahPolar`)면 그 손잡이는 뺀다 — 앱은 숫자 범위만 안다.
    하나라도 틀리면 앱이 손잡이를 모두 버리므로 여기서 미리 거른다."""
    out = []
    for h in (node if node is not None else []):
        if _local(h.tag) != "ahXY":
            continue
        pos = h.find(f"{ns}pos")
        if pos is None or pos.get("x") is None or pos.get("y") is None:
            continue
        item = {"x": pos.get("x"), "y": pos.get("y")}
        ok = True
        for axis in ("x", "y"):
            ref = h.get(f"gdRef{axis.upper()}")
            if not ref:
                continue
            lo, hi = h.get(f"min{axis.upper()}", "0"), h.get(f"max{axis.upper()}", "0")
            try:
                lo, hi = int(lo), int(hi)
            except ValueError:
                ok = False
                break
            if lo > hi:
                ok = False
                break
            item.update({f"adj_{axis}": ref, f"min_{axis}": lo, f"max_{axis}": hi})
        if ok and ("adj_x" in item or "adj_y" in item):
            out.append(item)
    return out



def preset_json_path():
    """앱 에셋 `assets/shapes/preset_shapes.json`(PyInstaller 판은 번들 안 `shapes/`)."""
    if getattr(sys, "frozen", False):
        return os.path.join(sys._MEIPASS, "shapes", "preset_shapes.json")
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "shapes", "preset_shapes.json")


def preset_names():
    """앱이 그릴 수 있는 프리셋 이름. 에셋이 없거나 깨지면 빈 집합(특수 모양은 예전처럼 배경으로)."""
    try:
        with open(preset_json_path(), encoding="utf-8") as f:
            return frozenset(json.load(f))
    except (OSError, ValueError):
        return frozenset()
