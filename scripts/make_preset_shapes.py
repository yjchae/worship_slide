#!/usr/bin/env python3
"""PowerPoint 프리셋 도형 정의(ECMA-376 presetShapeDefinitions.xml) → 앱 에셋 JSON.

    python3 scripts/make_preset_shapes.py <presetShapeDefinitions.xml> [assets/shapes/preset_shapes.json]

한 번 돌려 결과 JSON 을 커밋한다(원본 XML 은 레포에 두지 않는다). 앱(`shape_geometry.dart`)과
PPT 가져오기(`python/pptx_layout.py`)가 같은 JSON 을 읽는다. 모양은 `custom_geometry()` 와 같다:

    {"av": [[이름, 수식]], "gd": [[이름, 수식]], "rect": [l, t, r, b],
     "paths": [{"w", "h", "fill", "stroke", "cmds": [["M", x, y], ["L", x, y], ["A", wR, hR, st, sw],
                                                     ["Q", x1, y1, x2, y2], ["C", x1, y1, x2, y2, x3, y3], ["Z"]]}]}

값(x·y·수식 인자)은 숫자 글자나 수식 이름 글자 그대로다 — 계산은 읽는 쪽이 한다.
"""

import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "python"))
from drawing_geometry import A, _local, custom_geometry  # noqa: E402


def convert(xml_path):
    root = ET.parse(xml_path).getroot()
    out = {}
    for d in root:
        # 정의 파일은 자식에 이름공간이 붙은 판과 안 붙은 판이 있다.
        ns = A if d.find(f"{A}pathLst") is not None else ""
        out[_local(d.tag)] = custom_geometry(d, ns)
    return out


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    out = Path(sys.argv[2] if len(sys.argv) > 2 else Path(__file__).parent.parent / "assets/shapes/preset_shapes.json")
    data = convert(sys.argv[1])
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(data, ensure_ascii=True, separators=(",", ":"), sort_keys=True) + "\n")
    print(f"{len(data)}개 도형 → {out} ({out.stat().st_size // 1024}KB)")


if __name__ == "__main__":
    main()
