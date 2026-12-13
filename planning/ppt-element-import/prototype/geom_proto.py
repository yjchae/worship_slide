"""ECMA presetShapeDefinitions 수식 엔진 시제품: 도형 → (경로 목록, 글 영역)."""
# 시제품(레포 코드 아님). 정의 파일 presetShapeDefinitions.xml 은 라이선스 확인 전이라 레포에 넣지 않는다 — 인자로 경로를 준다.
import math, sys, xml.etree.ElementTree as ET
A = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
ANG = 60000  # 1도 = 60000

def evaluate(defn, w, h, adj=None):
    v = {"w": w, "h": h, "l": 0, "t": 0, "r": w, "b": h, "hc": w/2, "vc": h/2,
         "wd2": w/2, "hd2": h/2, "wd3": w/3, "wd4": w/4, "wd5": w/5, "wd6": w/6, "wd8": w/8,
         "wd10": w/10, "wd12": w/12, "wd16": w/16, "wd32": w/32, "hd3": h/3, "hd4": h/4, "hd5": h/5,
         "hd6": h/6, "hd8": h/8, "hd10": h/10, "hd12": h/12, "hd16": h/16, "hd32": h/32,
         "ss": min(w, h), "ls": max(w, h), "ssd2": min(w,h)/2, "ssd4": min(w,h)/4, "ssd6": min(w,h)/6,
         "ssd8": min(w,h)/8, "ssd16": min(w,h)/16, "ssd32": min(w,h)/32,
         "cd2": 10800000, "cd4": 5400000, "cd8": 2700000, "3cd4": 16200000, "3cd8": 8100000,
         "5cd8": 13500000, "7cd8": 18900000}
    def val(x):
        try: return float(x)
        except ValueError: return v[x]
    def run(name, fmla):
        op, *a = fmla.split(); a = [val(x) for x in a]
        rad = lambda x: x / ANG * math.pi / 180
        v[name] = {
            "val": lambda: a[0], "*/": lambda: a[0]*a[1]/a[2], "+-": lambda: a[0]+a[1]-a[2],
            "+/": lambda: (a[0]+a[1])/a[2], "?:": lambda: a[1] if a[0] > 0 else a[2],
            "abs": lambda: abs(a[0]), "at2": lambda: math.degrees(math.atan2(a[1], a[0]))*ANG,
            "cat2": lambda: a[0]*math.cos(math.atan2(a[2], a[1])), "sat2": lambda: a[0]*math.sin(math.atan2(a[2], a[1])),
            "cos": lambda: a[0]*math.cos(rad(a[1])), "sin": lambda: a[0]*math.sin(rad(a[1])),
            "tan": lambda: a[0]*math.tan(rad(a[1])), "max": lambda: max(a[0], a[1]), "min": lambda: min(a[0], a[1]),
            "mod": lambda: math.sqrt(a[0]**2+a[1]**2+a[2]**2), "pin": lambda: a[1] if a[1] < a[0] else (a[2] if a[1] > a[2] else a[1]) if True else 0,
            "sqrt": lambda: math.sqrt(a[0]),
        }[op]()
        if op == "pin": v[name] = min(max(a[1], a[0]), a[2])
    av = defn.find(f"{A}avLst")
    for gd in (av if av is not None else []):
        run(gd.get("name"), (adj or {}).get(gd.get("name")) or gd.get("fmla"))
    gl = defn.find(f"{A}gdLst")
    for gd in (gl if gl is not None else []):
        run(gd.get("name"), gd.get("fmla"))
    paths = []
    for p in defn.find(f"{A}pathLst"):
        pw, ph = float(p.get("w", 0)) or w, float(p.get("h", 0)) or h
        sx, sy = w/pw, h/ph
        pts, cur, start = [], (0, 0), None
        for c in p:
            tag = c.tag[len(A):]
            P = [(val(q.get("x"))*sx, val(q.get("y"))*sy) for q in c.findall(f"{A}pt")]
            if tag == "moveTo": cur = start = P[0]; pts.append(("M", P[0]))
            elif tag == "lnTo": cur = P[0]; pts.append(("L", P[0]))
            elif tag in ("cubicBezTo", "quadBezTo"): cur = P[-1]; pts.append(("C" if tag[0]=="c" else "Q", *P))
            elif tag == "arcTo":
                wr0, hr0 = val(c.get("wR")), val(c.get("hR")); wr, hr = wr0*sx, hr0*sy
                st, sw = val(c.get("stAng"))/ANG, val(c.get("swAng"))/ANG
                # 각도는 '보이는 각도' → 타원 매개변수 각으로
                par = lambda deg: math.atan2(wr0*math.sin(math.radians(deg)), hr0*math.cos(math.radians(deg)))
                t0 = par(st)
                cx = cur[0] - wr*math.cos(t0); cy = cur[1] - hr*math.sin(t0)
                for i in range(1, 25):
                    t = par(st + sw*i/24)
                    # 한 바퀴 넘게 도는 큰 호는 연속되게
                    cur = (cx + wr*math.cos(t), cy + hr*math.sin(t)); pts.append(("L", cur))
            elif tag == "close": pts.append(("Z",)); cur = start
        paths.append({"cmds": pts, "fill": p.get("fill", "norm") != "none", "stroke": p.get("stroke", "true") != "false"})
    rect = defn.find(f"{A}rect")
    text = tuple(val(rect.get(k)) for k in "ltrb") if rect is not None else (0, 0, w, h)
    return paths, text

if __name__ == "__main__":
    root = ET.parse(sys.argv[1]).getroot()
    ok, bad = 0, []
    for d in root:
        try: evaluate(d, 400, 300); ok += 1
        except Exception as e: bad.append((d.tag, repr(e)))
    print("ok", ok, "fail", len(bad), bad[:5])
