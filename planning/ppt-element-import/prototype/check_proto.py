import sys, subprocess, math, xml.etree.ElementTree as ET
from pptx import Presentation
from pptx.util import Emu, Inches, Pt
from pptx.enum.shapes import MSO_SHAPE
from pptx.dml.color import RGBColor
sys.path.insert(0, ".")
from geom import evaluate, A
prs = Presentation(); prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
s = prs.slides.add_slide(prs.slide_layouts[6])
specs = [(MSO_SHAPE.OVAL_CALLOUT, 0.5, 0.5, 4, 2.5, {"adj1": "val -40000", "adj2": "val 80000"}),
         (MSO_SHAPE.ROUNDED_RECTANGULAR_CALLOUT, 5, 0.5, 4, 2, {}),
         (MSO_SHAPE.CLOUD_CALLOUT, 9.3, 0.5, 3.6, 2.5, {}),
         (MSO_SHAPE.RECTANGULAR_CALLOUT, 0.5, 4, 4, 2, {"adj1": "val 30000", "adj2": "val 90000"}),
         (MSO_SHAPE.STAR_5_POINT, 5.5, 3.8, 3, 3, {}),
         (MSO_SHAPE.CLOUD, 9.3, 4, 3.6, 2.6, {})]
for kind, x, y, w, h, adj in specs:
    sh = s.shapes.add_shape(kind, Inches(x), Inches(y), Inches(w), Inches(h))
    sh.fill.solid(); sh.fill.fore_color.rgb = RGBColor(0xEE, 0xEE, 0xEE); sh.line.color.rgb = RGBColor(0, 0, 0)
    sh.text_frame.text = "말풍선 안 글"; sh.text_frame.paragraphs[0].runs[0].font.size = Pt(20)
    sh.text_frame.paragraphs[0].runs[0].font.color.rgb = RGBColor(0, 0, 0)
    for i, (k, f) in enumerate(adj.items()):
        sh.adjustments[i] = int(f.split()[1]) / 100000
prs.save("t.pptx")
subprocess.run(["soffice", "--headless", "--convert-to", "pdf", "t.pptx"], capture_output=True, timeout=120)
import fitz
pix = fitz.open("t.pdf")[0].get_pixmap(dpi=96); pix.save("lo.png")
from PIL import Image, ImageDraw
img = Image.open("lo.png").convert("RGB"); d = ImageDraw.Draw(img)
scale = img.width / prs.slide_width
root = ET.parse("../geom/preset.xml").getroot()
for sh in s.shapes:
    geom = sh._element.find(f".//{A}prstGeom")
    adj = {g.get("name"): g.get("fmla") for g in geom.findall(f"{A}avLst/{A}gd")}
    defn = root.find(geom.get("prst"))
    paths, (l, t, r, b) = evaluate(defn, sh.width, sh.height, adj)
    ox, oy = sh.left, sh.top
    P = lambda p: ((ox + p[0]) * scale, (oy + p[1]) * scale)
    for path in paths:
        if not path["stroke"]: continue
        poly, cur = [], None
        for c in path["cmds"]:
            if c[0] == "M":
                if len(poly) > 1: d.line(poly, fill=(255, 0, 0), width=2)
                poly = [P(c[1])]
            elif c[0] == "Z": poly.append(poly[0]); d.line(poly, fill=(255, 0, 0), width=2); poly = []
            else:
                if c[0] in "CQ":
                    start = poly[-1]; ctrl = [P(q) for q in c[1:]]; pts = [start, *ctrl]
                    for i in range(1, 13):
                        tt = i / 12; q = pts[:]
                        while len(q) > 1: q = [((1-tt)*a[0]+tt*b2[0], (1-tt)*a[1]+tt*b2[1]) for a, b2 in zip(q, q[1:])]
                        poly.append(q[0])
                else: poly.append(P(c[1]))
        if len(poly) > 1: d.line(poly, fill=(255, 0, 0), width=2)
    d.rectangle([P((l, t)), P((r, b))], outline=(0, 0, 255), width=2)
    print(geom.get("prst"), [len(p["cmds"]) for p in paths], sh.left, sh.top)
img.save("overlay.png")
