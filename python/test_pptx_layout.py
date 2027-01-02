"""layout 명령(PPTX → 편집 페이지 요소) self-check: python3 python/test_pptx_layout.py

python-pptx 로 견본을 만들어 받음·떨어뜨림 분류, 좌표·글자 크기 환산, 상속(마스터 제목 크기·테마 색),
Delta 서식, 그룹 풀기, 그림 자르기, 4:3 여백, 숨긴 슬라이드, 애니메이션 클릭 단계(appear·disappear·steps·anim_lost), 표(`table` 요소 하나)를 확인한다.
두 번 굽기(배경 PNG, 애니메이션 배경 도형 잘라 내기)는 LibreOffice·PowerPoint 가 없으면 skip.
"""
import io
import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from lxml import etree
from PIL import Image
from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.shapes import MSO_CONNECTOR, MSO_SHAPE
from pptx.oxml.ns import qn
from pptx.util import Emu, Inches, Pt

import ppt_tool
import pptx_layout
from test_animation import _NS_DECL, _timing

A = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
# Dart PageTextElement/PageShapeElement/PageImageElement.toJson 의 키
TEXT_KEYS = {"type", "id", "rect", "text", "font_size", "color", "bold", "align", "font_family"}
SHAPE_KEYS = TEXT_KEYS | {"shape", "fill", "fill_alpha", "stroke", "stroke_width", "radius", "flip_h", "flip_v", "valign"}
IMAGE_KEYS = {"type", "id", "rect", "path"}
GEOM_KEYS = (SHAPE_KEYS - {"shape", "radius"}) | {"geom"}  # 특수 모양(말풍선 등)
# 있을 때만 쓰는 키(3차: 회전·그라데이션·점선·그림자·선 끝)
OPTIONAL_KEYS = {"rich", "valign", "rot", "fill_grad", "dash", "shadow", "head_end", "tail_end", "inset"}


def close(a, b, tol=0.002):
    return abs(a - b) <= tol


def solid_bg(slide, hex_):
    slide.background.fill.solid()
    slide.background.fill.fore_color.rgb = RGBColor.from_string(hex_)


def textbox(slide, x, y, w, h, text, size=None):
    box = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
    box.text_frame.text = text
    if size:
        box.text_frame.paragraphs[0].runs[0].font.size = Pt(size)
    return box


def solid_shape(slide, kind, x, y, w, h, hex_):
    shape = getattr(slide, "shapes", slide).add_shape(kind, Inches(x), Inches(y), Inches(w), Inches(h))
    shape.fill.solid()
    shape.fill.fore_color.rgb = RGBColor.from_string(hex_)
    shape.line.fill.background()
    return shape


def unknown_shape(slide, x, y, w, h, hex_):
    """요소가 못 되는 도형(세로 쓰기 글 상자 → 떼어 낸 그림). 사각형 채우기는 그대로 그려진다."""
    shape = solid_shape(slide, MSO_SHAPE.RECTANGLE, x, y, w, h, hex_)
    shape.text_frame.text = "세"
    shape.text_frame._txBody.find(qn("a:bodyPr")).set("vert", "vert")
    return shape


def make_main(path, picture):
    """13.333x7.5in 16:9 견본."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    blank = prs.slide_layouts[6]

    # 1: 제목 자리표시자(크기는 마스터 titleStyle 44pt 를 물려받음) + 서식 글 상자 + normAutofit
    s1 = prs.slides.add_slide(prs.slide_layouts[5])
    solid_bg(s1, "102030")
    s1.shapes.title.text = "제목"
    box = textbox(s1, 1, 2, 6, 2, "굵은")
    tf = box.text_frame
    tf.word_wrap = True
    run = tf.paragraphs[0].runs[0]
    run.font.size, run.font.bold, run.font.color.rgb = Pt(30), True, RGBColor(0xFF, 0x00, 0x00)
    r2 = tf.paragraphs[0].add_run()
    r2.text, r2.font.size, r2.font.italic = "기울임", Pt(20), True
    r2.font.color.rgb = RGBColor(0xFF, 0x00, 0x00)
    p2 = tf.add_paragraph()
    p2.text = "글머리"
    p2.runs[0].font.size, p2.runs[0].font.bold = Pt(30), True
    p2.runs[0].font.color.rgb = RGBColor(0xFF, 0x00, 0x00)
    etree.SubElement(p2._p.get_or_add_pPr(), qn("a:buChar"), char="•")
    fit = textbox(s1, 7, 2, 4, 2, "줄여 맞춤", size=40)
    body_pr = fit.text_frame._txBody.find(qn("a:bodyPr"))
    for child in list(body_pr):
        body_pr.remove(child)  # add_textbox 의 spAutoFit 대신
    etree.SubElement(body_pr, qn("a:normAutofit"), fontScale="62500")
    fit.text_frame.paragraphs[0].alignment = 2  # 가운데
    body_pr.set("anchor", "ctr")

    # 2: 도형 5종 + 테마 색(accent1 lumMod 75%) + 그라데이션(p:style fillRef 3) + 회전 + 표
    s2 = prs.slides.add_slide(blank)
    solid_bg(s2, "203040")
    rect = solid_shape(s2, MSO_SHAPE.RECTANGLE, 1, 1, 2, 1, "FF0000")
    rect.text_frame.text = "안"
    solid_shape(s2, MSO_SHAPE.ROUNDED_RECTANGLE, 4, 1, 2, 1, "00FF00")
    ellipse = s2.shapes.add_shape(MSO_SHAPE.OVAL, Inches(7), Inches(1), Inches(2), Inches(1))
    ellipse.fill.background()
    ellipse.line.color.rgb = RGBColor(0, 0, 255)
    ellipse.line.width = Pt(2)
    theme = solid_shape(s2, MSO_SHAPE.RECTANGLE, 10, 1, 2, 1, "000000")
    srgb = theme._element.spPr.find(qn("a:solidFill"))
    srgb.clear()
    scheme = etree.SubElement(srgb, qn("a:schemeClr"), val="accent1")
    etree.SubElement(scheme, qn("a:lumMod"), val="75000")
    line = s2.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Inches(1), Inches(4), Inches(5), Inches(4))
    line.line.color.rgb = RGBColor(0xFF, 0xFF, 0xFF)
    line.line.width = Pt(3)
    arrow = s2.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Inches(6), Inches(5), Inches(3), Inches(3))
    arrow.line.color.rgb = RGBColor(0xFF, 0xFF, 0xFF)
    etree.SubElement(arrow.line._get_or_add_ln(), qn("a:tailEnd"), type="triangle")
    s2.shapes.add_shape(MSO_SHAPE.RECTANGLE, Inches(1), Inches(6), Inches(1), Inches(1))  # 기본 style = 그라데이션
    rotated = solid_shape(s2, MSO_SHAPE.RECTANGLE, 8, 5, 2, 1, "FFFF00")
    rotated.rotation = 30
    s2.shapes.add_table(2, 2, Inches(10), Inches(5), Inches(2), Inches(1))

    # 3: 그룹 — 받을 수 있는 그룹(자식 좌표 2배)·회전 도형이 든 그룹, 잘라 낸 그림, 덮인 그림
    s3 = prs.slides.add_slide(blank)
    solid_bg(s3, "304050")
    group = s3.shapes.add_group_shape()
    solid_shape(group.shapes, MSO_SHAPE.RECTANGLE, 0, 0, 1, 1, "FF00FF")
    solid_shape(group.shapes, MSO_SHAPE.RECTANGLE, 1, 1, 1, 1, "00FFFF")
    xfrm = group._element.grpSpPr.find(qn("a:xfrm"))
    xfrm.find(qn("a:off")).set("x", str(Inches(2)))
    xfrm.find(qn("a:off")).set("y", str(Inches(2)))
    xfrm.find(qn("a:ext")).set("cx", str(Inches(4)))
    xfrm.find(qn("a:ext")).set("cy", str(Inches(4)))
    bad = s3.shapes.add_group_shape()
    solid_shape(bad.shapes, MSO_SHAPE.RECTANGLE, 8, 0.5, 1, 1, "FFFFFF")
    solid_shape(bad.shapes, MSO_SHAPE.RECTANGLE, 10, 0.5, 1, 1, "FFFFFF").rotation = 45
    pic = s3.shapes.add_picture(str(picture), Inches(8), Inches(3), Inches(2), Inches(2))
    pic.crop_left = 0.5
    s3.shapes.add_picture(str(picture), Inches(1), Inches(6), Inches(2), Inches(1))
    solid_shape(s3, MSO_SHAPE.RECTANGLE, 2, 6.2, 1, 0.5, "123456").rotation = 10  # 위 그림을 덮는다

    # 4: 숨긴 슬라이드, 5: 빈 제목 자리표시자뿐
    s4 = prs.slides.add_slide(blank)
    solid_bg(s4, "405060")
    textbox(s4, 1, 1, 3, 1, "숨김")
    s4._element.set("show", "0")
    s5 = prs.slides.add_slide(prs.slide_layouts[5])
    solid_bg(s5, "506070")
    prs.save(str(path))


def make_sized(path, width, height, size):
    prs = Presentation()
    prs.slide_width, prs.slide_height = width, height
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    solid_bg(slide, "336699")
    box = slide.shapes.add_textbox(0, 0, width, Inches(1))
    box.text_frame.text = "가"
    box.text_frame.word_wrap = True
    box.text_frame.paragraphs[0].runs[0].font.size = Pt(size)
    body_pr = box.text_frame._txBody.find(qn("a:bodyPr"))
    for key in ("lIns", "tIns", "rIns", "bIns"):
        body_pr.set(key, "0")
    solid_shape(slide, MSO_SHAPE.RECTANGLE, 0, 2, 1, 1, "FF0000")
    prs.save(str(path))


def effect(spid, node_type="clickEffect", preset="entr", paragraph=None):
    """메인 시퀀스 효과 하나. 클릭 묶음 = effect 들을 이은 글."""
    target = f'<p:txEl><p:pRg st="{paragraph}" end="{paragraph}"/></p:txEl>' if paragraph is not None else ""
    return (
        f'<p:par><p:cTn id="{900 + int(spid)}" presetID="1" presetClass="{preset}" fill="hold" nodeType="{node_type}">'
        f'<p:childTnLst><p:set><p:cBhvr><p:cTn id="{950 + int(spid)}" dur="1" fill="hold"/>'
        f'<p:tgtEl><p:spTgt spid="{spid}">{target}</p:spTgt></p:tgtEl>'
        f'<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr>'
        f'<p:to><p:strVal val="visible"/></p:to></p:set></p:childTnLst></p:cTn></p:par>'
    )


def animate(slide, clicks):
    slide._element.append(etree.fromstring(_timing(clicks)))


def make_anim(path):
    """애니메이션 견본. 1: 클릭·이전과 함께·클릭 2: 첫 묶음 이전과 함께 3: 첫 묶음 이전 다음 뿐
    4: 문단·사라짐·그룹 자식·그룹째 5: 31단계 6: 떼어 낼 도형 셋 — 하나 겹침 없음, 둘은 서로 겹치고 단계가 다름
    7: 나타남 → 사라짐 → 다른 것 나타남, 사라졌다 다시 나타남, 같은 클릭에 나타났다 사라짐, 문단 사라짐, 그룹째 사라짐
    8: 첫 묶음(자동)에 사라짐, 처음부터 보이던 떼어 낼 도형이 클릭에 사라짐."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    blank = prs.slide_layouts[6]
    def new(color):
        slide = prs.slides.add_slide(blank)
        solid_bg(slide, color)
        return slide

    s1 = new("101010")
    a, b, c = (textbox(s1, 1, y, 4, 1, t).shape_id for y, t in ((1, "가"), (2, "나"), (3, "다")))
    animate(s1, [effect(a) + effect(b, "withEffect"), effect(c)])

    s2 = new("101010")
    a, b = (textbox(s2, 1, y, 4, 1, t).shape_id for y, t in ((1, "가"), (2, "나")))
    animate(s2, [effect(a, "withEffect"), effect(b)])

    s3 = new("101010")
    a = textbox(s3, 1, 1, 4, 1, "가").shape_id
    animate(s3, [effect(a, "afterEffect")])

    s4 = new("101010")
    para = textbox(s4, 1, 1, 4, 2, "첫 줄")
    para.text_frame.add_paragraph().text = "둘째 줄"
    gone = textbox(s4, 6, 1, 4, 1, "사라짐").shape_id
    child_group = s4.shapes.add_group_shape()
    child = solid_shape(child_group.shapes, MSO_SHAPE.RECTANGLE, 1, 4, 1, 1, "FF0000").shape_id
    whole = s4.shapes.add_group_shape()
    solid_shape(whole.shapes, MSO_SHAPE.RECTANGLE, 6, 4, 1, 1, "00FF00")
    solid_shape(whole.shapes, MSO_SHAPE.RECTANGLE, 8, 4, 1, 1, "0000FF")
    animate(s4, [effect(para.shape_id, paragraph=1), effect(gone, preset="exit"), effect(child), effect(whole.shape_id)])

    s5 = new("101010")
    ids = [textbox(s5, 0.4 * (i % 30), 0.5 + 3 * (i // 30), 0.4, 1, str(i)).shape_id for i in range(31)]
    animate(s5, [effect(i) for i in ids])

    s6 = new("202020")
    text = textbox(s6, 1, 6, 4, 1, "글").shape_id
    lone = unknown_shape(s6, 2, 2, 2, 2, "FF0000")
    left = unknown_shape(s6, 8, 2, 2, 2, "00FF00")
    right = unknown_shape(s6, 9, 2, 2, 2, "0000FF")
    animate(s6, [effect(text), effect(lone.shape_id), effect(left.shape_id), effect(right.shape_id)])

    s7 = new("101010")
    first, other, back, blink = (textbox(s7, 1, y, 4, 1, t).shape_id for y, t in ((1, "가"), (2, "나"), (3, "다"), (4, "라")))
    para = textbox(s7, 6, 1, 4, 2, "첫 줄")
    para.text_frame.add_paragraph().text = "둘째 줄"
    whole = s7.shapes.add_group_shape()
    solid_shape(whole.shapes, MSO_SHAPE.RECTANGLE, 6, 4, 1, 1, "00FF00")
    solid_shape(whole.shapes, MSO_SHAPE.RECTANGLE, 8, 4, 1, 1, "0000FF")
    animate(s7, [
        effect(first) + effect(back, preset="exit") + effect(blink) + effect(blink, "afterEffect", "exit"),
        effect(first, preset="exit") + effect(para.shape_id, preset="exit", paragraph=1),
        effect(other) + effect(back) + effect(whole.shape_id, preset="exit"),
    ])

    s8 = new("202020")
    auto_gone = textbox(s8, 1, 6, 4, 1, "자동").shape_id
    text = textbox(s8, 6, 6, 4, 1, "글").shape_id
    shape = unknown_shape(s8, 2, 2, 2, 2, "FF0000")
    animate(s8, [effect(auto_gone, "withEffect", "exit"), effect(shape.shape_id, preset="exit"), effect(text)])
    prs.save(str(path))


def visible(e, step):
    """계약: 단계 s 에서 보임 = appear ≤ s 이고 (disappear 없음 또는 s < disappear)."""
    return e.get("appear", 0) <= step and step < e.get("disappear", step + 1)


def check_exit(s7, s8):
    """사라짐: 처음 나타남 뒤 첫 사라짐만. 단계는 appear·disappear 합쳐 1..n."""
    first, other, back, para, g1, g2 = s7["elements"]  # 같은 클릭에 나타났다 사라진 '라' 는 빠진다
    assert (first.get("appear"), first.get("disappear")) == (1, 2) and other["appear"] == 3, s7["elements"]
    assert "appear" not in back and back["disappear"] == 1, back  # 처음부터 보이다 사라짐, 다시 나타남은 셈
    assert "disappear" not in para and g1["disappear"] == g2["disappear"] == 3 and s7["steps"] == 4, s7["elements"]
    assert s7["anim_lost"] == {"exit": 1, "paragraph": 1}, s7["anim_lost"]
    assert [[visible(e, s) for s in range(4)] for e in (first, other)] == [
        [False, True, False, False], [False, False, False, True]]
    assert [e["text"] for e in s8["elements"] if e["type"] == "text"] == ["글"], s8["elements"]  # 자동 시작 사라짐 = 뺌
    assert "anim_lost" not in s8, s8


def check_exit_baked(s8):
    """처음부터 보이던 떼어 낸 도형의 사라짐: 잘라 낸 그림 요소가 disappear 만(겹침 순서 자리), 배경(B 판)엔 없다."""
    text, cut = s8["elements"]
    assert cut["type"] == "image" and "appear" not in cut and cut["disappear"] == 1, s8["elements"]
    assert text["appear"] == 2 and s8["steps"] == 3, s8["elements"]
    with Image.open(s8["background_png"]) as bg:
        assert all(abs(v - 0x20) <= 6 for v in bg.getpixel((round(3 / 13.333 * 1920), round(3 / 7.5 * 1080)))[:3])


def check_anim(result):
    s1, s2, s3, s4, s5, s6, s7, s8 = result["slides"]
    assert [e.get("appear") for e in s1["elements"]] == [1, 1, 2] and s1["steps"] == 3, s1
    assert [e.get("appear") for e in s2["elements"]] == [None, 1] and s2["steps"] == 2, s2
    assert [e.get("appear") for e in s3["elements"]] == [None] and s3["steps"] == 1 and "anim_lost" not in s3, s3
    # 문단 단위 = 상자째 그 단계, 그룹 자식은 처음부터, 그룹째는 자식 모두 같은 단계. 빈 단계(그룹 자식)는 다시 매김.
    assert [e.get("appear") for e in s4["elements"]] == [1, None, None, 3, 3] and s4["steps"] == 4, s4["elements"]
    assert [e.get("disappear") for e in s4["elements"]] == [None, 2, None, None, None], s4["elements"]
    assert s4["anim_lost"] == {"paragraph": 1, "group_child": 1}, s4["anim_lost"]
    assert all("appear" not in e for e in s5["elements"]) and s5["steps"] == 1 and s5["anim_lost"] == {"too_many": 31}, s5
    assert s6["anim_lost"] == {"overlap": 2}, s6
    check_exit(s7, s8)
    return s6, s8


def check_anim_baked(s6):
    """떼어 낸 도형 애니메이션: 배경(B 판)엔 없고, 겹침 순서 자리에 그림 요소가 appear 와 함께.
    서로 겹친 둘은 한 장으로 묶이고 단계가 달라 처음부터 보인다."""
    text, lone, pair = s6["elements"]
    assert lone["type"] == "image" and lone["appear"] == 2 and text["appear"] == 1, s6["elements"]
    assert pair["type"] == "image" and "appear" not in pair and s6["steps"] == 3, s6["elements"]
    x, y, w, h = lone["rect"]
    with Image.open(lone["path"]) as crop:  # 그린 자리만(투명 바탕) — 가운데는 빨강
        assert abs(crop.width - w * 1920) <= 1 and crop.getpixel((crop.width // 2, crop.height // 2))[0] > 200
    # 도형 상자(2~4in)를 감싸고 그 둘레 그림자·흐림(상자 밖으로 그린 것)까지만 — 예전엔 상자로 잘라 그림자가 빠졌다
    assert 2 / 13.333 - 0.01 <= x <= 2 / 13.333 and 4 / 13.333 <= x + w <= 4 / 13.333 + 0.01, lone["rect"]
    assert 2 / 7.5 - 0.02 <= y <= 2 / 7.5 and 4 / 7.5 <= y + h <= 4 / 7.5 + 0.02, lone["rect"]
    px0, _, pw, _ = pair["rect"]  # 8~11in 를 감싸고 그림자까지만
    assert 8 / 13.333 - 0.01 <= px0 <= 8 / 13.333 and 11 / 13.333 <= px0 + pw <= 11 / 13.333 + 0.01, pair["rect"]
    with Image.open(s6["background_png"]) as bg:
        def px(x_in, y_in):
            return bg.getpixel((round(x_in / 13.333 * 1920), round(y_in / 7.5 * 1080)))[:3]
        assert all(abs(v - 0x20) <= 6 for v in px(3, 3)), "떼어 낸 도형이 B 판에 남았다"
        assert all(abs(v - 0x20) <= 6 for v in px(8.5, 3)), "묶어 떼어 낸 도형이 B 판에 남았다"


def by(slide, **want):
    return [e for e in slide["elements"] if all(e.get(k) == v for k, v in want.items())]


def check_main(result, tmp):
    slides = result["slides"]
    assert [s["index"] for s in slides] == [1, 2, 3, 4, 5]
    assert result["letterboxed"] is False and result["aspect"] == round(Inches(13.333) / Inches(7.5), 4)
    for s in slides:
        assert s["steps"] == 1 and "anim_lost" not in s, s  # 애니메이션 없는 슬라이드는 steps 만 더해진다
        for e in s["elements"]:
            keys = {"text": TEXT_KEYS, "shape": SHAPE_KEYS, "image": IMAGE_KEYS, "geom": GEOM_KEYS}[e["type"]]
            assert keys <= set(e) <= keys | OPTIONAL_KEYS, (e["type"], set(e) ^ keys)

    s1 = slides[0]
    title = by(s1, text="제목")[0]
    assert title["font_size"] == 44, title  # 마스터 titleStyle 4400 × 540/540
    styled = [e for e in s1["elements"] if e["text"].startswith("굵은")][0]
    assert styled["text"] == "굵은기울임\n글머리"
    assert styled["font_size"] == 30 and styled["bold"] is True and styled["color"] == "#FF0000"
    ops = json.loads(styled["rich"])
    assert ops == [
        {"insert": "굵은"},
        {"insert": "기울임", "attributes": {"bold": False, "italic": True, "size": "20"}},
        {"insert": "\n", "attributes": {"line-height": 1.2}},
        {"insert": "글머리"},
        {"insert": "\n", "attributes": {"list": "bullet", "line-height": 1.2}},
    ], ops
    x, y, w, h = styled["rect"]  # 기본 안쪽 여백(좌우 0.1in·위아래 0.05in)을 뺀 자리
    assert close(x, 1.1 / 13.333) and close(y, 2.05 / 7.5) and close(w, 5.8 / 13.333) and close(h, 1.9 / 7.5), styled["rect"]
    fit = by(s1, text="줄여 맞춤")[0]
    assert fit["font_size"] == 25 and fit["align"] == "center" and fit["valign"] == "middle", fit
    # 줄바꿈 없는 상자(wrap=none)는 가운데를 두고 30% 넓힌다: 안쪽 3.8in → 4.94in
    assert close(fit["rect"][0], (7.1 - 0.57) / 13.333) and close(fit["rect"][2], 4.94 / 13.333), fit["rect"]

    s2 = slides[1]
    rect = by(s2, shape="rect", fill="#FF0000")[0]
    assert rect["text"] == "안" and rect["stroke"] is None and rect["valign"] == "middle"
    assert close(rect["rect"][0], 1 / 13.333) and close(rect["rect"][2], 2 / 13.333)
    assert by(s2, shape="round_rect", fill="#00FF00")
    ellipse = by(s2, shape="ellipse")[0]
    assert ellipse["fill"] is None and ellipse["stroke"] == "#0000FF" and ellipse["stroke_width"] == 2
    theme = by(s2, shape="rect")[1]
    assert theme["fill"] == "#376092", theme["fill"]  # 기본 테마 accent1 4F81BD 의 밝기 75% (PowerPoint "강조 1, 25% 더 어둡게")
    line = by(s2, shape="line")[0]
    assert line["stroke"] == "#FFFFFF" and line["stroke_width"] == 3 and line["rect"][3] == 0
    arrow = by(s2, shape="arrow")[0]
    assert arrow["flip_h"] and arrow["flip_v"], arrow  # (6,5) → (3,3): 끝점이 왼쪽 위
    # 3차: 그라데이션(테마 style)·회전 도형도 요소가 된다. 표만 떼어 낼 그림.
    assert by(s2, fill_grad=by(s2, shape="rect")[2].get("fill_grad"))[0]["fill_grad"]["stops"], s2["elements"]
    turned = by(s2, fill="#FFFF00")[0]
    assert turned["rot"] == 30 and close(turned["rect"][0], 8 / 13.333), turned
    assert s2["dropped"] == {"table": 1}, s2["dropped"]  # 표 스타일 정의가 파일에 없는 표(python-pptx 기본)

    s3 = slides[2]
    group = [e for e in s3["elements"] if e["type"] == "shape"]
    assert [g["fill"] for g in group] == ["#FF00FF", "#00FFFF", "#FFFFFF", "#FFFFFF", "#123456"], group
    assert group[3]["rot"] == 45 and group[4]["rot"] == 10, group  # 회전 도형이 든 그룹도 풀린다
    # 그룹 자식 좌표계 (0,0)-(2,2)in 이 슬라이드 (2,2)-(6,6)in 으로 → 자식은 2배
    assert close(group[0]["rect"][0], 2 / 13.333) and close(group[0]["rect"][2], 2 / 13.333)
    assert close(group[1]["rect"][0], 4 / 13.333) and close(group[1]["rect"][1], 4 / 7.5)
    images = [e for e in s3["elements"] if e["type"] == "image"]
    assert len(images) == 2, images  # 회전 도형에 덮인 그림도 요소(겹침 순서는 요소 목록 순서)
    with Image.open(images[0]["path"]) as cropped:
        assert cropped.size == (50, 50) and cropped.getpixel((25, 25))[:3] == (0, 0, 255)
    assert s3["dropped"] == {}, s3["dropped"]

    assert slides[3]["hidden"] is True and slides[3]["elements"] == [] and slides[3]["background_png"] is None
    assert slides[4]["elements"] == []  # 빈 자리표시자는 버린다
    # 한글 run 은 테마 ea 글꼴 — 기본 테마는 ea 가 비어 있어 언어별 글꼴(Hang)을 쓴다
    assert result["fonts"] == ["맑은 고딕"], result["fonts"]


def check_baked(result):
    """배경 PNG: 슬라이드마다 자기 배경색(숨긴 장이 끼어도 밀리지 않음), 요소로 바꾼 도형은 지워졌다."""
    slides = result["slides"]
    colors = {1: (0x10, 0x20, 0x30), 2: (0x20, 0x30, 0x40), 3: (0x30, 0x40, 0x50), 5: (0x50, 0x60, 0x70)}
    def px(path, x_in, y_in):
        with Image.open(path) as image:
            assert image.size == (1920, 1080)
            return image.getpixel((round(x_in / 13.333 * 1920), round(y_in / 7.5 * 1080)))[:3]
    def near(a, b):
        return all(abs(i - j) <= 6 for i, j in zip(a, b))
    for index, color in colors.items():
        assert near(px(slides[index - 1]["background_png"], 0.2, 0.2), color), (index, px(slides[index - 1]["background_png"], 0.2, 0.2))
    bg2 = slides[1]["background_png"]
    assert near(px(bg2, 2, 1.5), colors[2]), "요소로 바꾼 빨간 사각형이 배경에 남았다"
    assert near(px(bg2, 9, 5.5), colors[2]), "요소로 바꾼 회전 도형이 배경에 남았다"
    # 표는 떼어 낸 그림 요소 — 배경에선 지워지고, 투명 바탕 그림이 표 자리에
    assert near(px(bg2, 11, 5.5), colors[2]), "떼어 낸 표가 배경에 남았다"
    table = [e for e in slides[1]["elements"] if e["type"] == "image"]
    assert len(table) == 1 and close(table[0]["rect"][0], 10 / 13.333, 0.01), table
    with Image.open(table[0]["path"]) as cut:
        assert cut.mode == "RGBA" and cut.getpixel((cut.width // 2, cut.height // 2))[3] == 255


def make_geom(path, picture):
    """말풍선·구름·별·자유 경로 + 요소가 못 되는 것(회전·그라데이션·모르는 프리셋) + 그룹·사진 위 말풍선."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    blank = prs.slide_layouts[6]
    s1 = prs.slides.add_slide(blank)
    solid_bg(s1, "102030")
    oval = solid_shape(s1, MSO_SHAPE.OVAL_CALLOUT, 0.5, 0.5, 4, 2.5, "EEEEEE")
    oval.adjustments[0], oval.adjustments[1] = -0.4, 0.8
    oval.text_frame.text = "말풍선 안 글"
    oval.line.color.rgb = RGBColor(0, 0, 0)
    solid_shape(s1, MSO_SHAPE.CLOUD_CALLOUT, 5, 0.5, 3.5, 2.5, "FFFFFF").text_frame.text = "구름"
    solid_shape(s1, MSO_SHAPE.STAR_5_POINT, 9.5, 0.5, 3, 3, "FFD700")
    tri = s1.shapes.build_freeform(1, 6.5, scale=Inches(1))  # 시작점도 배율 단위(인치)
    tri.add_line_segments([(1, -2), (2, 0)], close=True)
    free = tri.convert_to_shape()
    free.fill.solid()
    free.fill.fore_color.rgb = RGBColor(0, 0x80, 0)
    rotated = solid_shape(s1, MSO_SHAPE.RECTANGULAR_CALLOUT, 4, 4, 2, 1, "FF0000")
    rotated.rotation = 20
    grad = s1.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGULAR_CALLOUT, Inches(7), Inches(4), Inches(2), Inches(1))
    grad.fill.gradient()
    future = solid_shape(s1, MSO_SHAPE.RECTANGLE, 10, 4, 1, 1, "00FFFF")
    future._element.spPr.find(qn("a:prstGeom")).set("prst", "futureShape")
    # 2: 말풍선이 든 그룹, 사진 위 말풍선(예전엔 말풍선이 배경이 되며 사진까지 덮여 배경으로 갔다)
    s2 = prs.slides.add_slide(blank)
    solid_bg(s2, "203040")
    group = s2.shapes.add_group_shape()
    solid_shape(group.shapes, MSO_SHAPE.RECTANGLE, 1, 1, 1, 1, "FF00FF")
    solid_shape(group.shapes, MSO_SHAPE.RECTANGULAR_CALLOUT, 3, 1, 2, 1, "00FFFF").text_frame.text = "그룹"
    s2.shapes.add_picture(str(picture), Inches(7), Inches(1), Inches(4), Inches(3))
    solid_shape(s2, MSO_SHAPE.ROUNDED_RECTANGULAR_CALLOUT, 8, 1.5, 2, 1, "FFFFFF").text_frame.text = "사진 위"
    prs.save(str(path))


def check_geom(result):
    s1, s2 = result["slides"]
    for s in (s1, s2):
        for e in s["elements"]:
            if e["type"] == "geom":
                assert GEOM_KEYS <= set(e) <= GEOM_KEYS | OPTIONAL_KEYS, set(e) ^ GEOM_KEYS
    geoms = [e for e in s1["elements"] if e["type"] == "geom"]
    assert [e["geom"].get("preset") for e in geoms] == [
        "wedgeEllipseCallout", "cloudCallout", "star5", None, "wedgeRectCallout", "wedgeRoundRectCallout"], geoms
    oval, cloud, star, free, turned, grad = geoms
    assert turned["rot"] == 20 and grad["fill_grad"]["stops"], (turned, grad)
    assert oval["geom"]["adj"] == {"adj1": -40000, "adj2": 80000}, oval["geom"]
    assert oval["text"] == "말풍선 안 글" and oval["fill"] == "#EEEEEE" and oval["stroke"] == "#000000"
    assert cloud["text"] == "구름" and "adj" not in cloud["geom"]
    assert star["fill"] == "#FFD700" and star["text"] == ""
    custom = free["geom"]["custom"]
    assert custom["paths"][0]["cmds"][0][0] == "M" and len(custom["paths"][0]["cmds"]) == 4, custom
    assert free["fill"] == "#008000"
    assert close(oval["rect"][0], 0.5 / 13.333) and close(oval["rect"][2], 4 / 13.333)
    assert s1["dropped"] == {"geometry": 1}, s1["dropped"]
    kinds = [e["type"] for e in s2["elements"]]
    assert kinds == ["shape", "geom", "image", "geom"], kinds  # 그룹 자식 둘 → 사진 → 말풍선, 겹침 순서 그대로
    assert s2["dropped"] == {}, s2["dropped"]


def check_geom_baked(result):
    """요소가 된 말풍선(회전·그라데이션 포함)은 배경에서 지워진다."""
    s1 = result["slides"][0]
    with Image.open(s1["background_png"]) as bg:
        def px(x_in, y_in):
            return bg.getpixel((round(x_in / 13.333 * 1920), round(y_in / 7.5 * 1080)))[:3]
        for at in ((2.5, 1.75), (5, 4.5), (10.5, 4.5)):
            assert all(abs(v - w) <= 6 for v, w in zip(px(*at), (0x10, 0x20, 0x30))), ("배경에 남았다", at)
    # 가짜 프리셋(futureShape)은 LibreOffice 도 안 그려 두 판이 같다 — 떼어 낼 것이 없으면 요소를 안 만든다.
    assert not [e for e in s1["elements"] if e["type"] == "image"], s1["elements"]


def make_groups(path, picture):
    """3차 그룹: 90° 돌린 그룹(자식 둘), 좌우 뒤집은 그룹(그림·선·세로 쓰기 글 상자 = 부분 풀기)."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    solid_bg(slide, "102030")

    def place(group, x, y, w, h, rot=0, flip_h=False):
        xfrm = group._element.grpSpPr.find(qn("a:xfrm"))
        for tag, attrs in (("a:off", {"x": x, "y": y}), ("a:chOff", {"x": x, "y": y}),
                           ("a:ext", {"cx": w, "cy": h}), ("a:chExt", {"cx": w, "cy": h})):
            node = xfrm.find(qn(tag))
            for k, v in attrs.items():
                node.set(k, str(Inches(v)))
        if rot:
            xfrm.set("rot", str(rot * 60000))
        if flip_h:
            xfrm.set("flipH", "1")

    turned = slide.shapes.add_group_shape()
    solid_shape(turned.shapes, MSO_SHAPE.RECTANGLE, 4, 2, 1, 1, "FF0000")
    solid_shape(turned.shapes, MSO_SHAPE.RECTANGLE, 5, 2, 1, 1, "00FF00")
    place(turned, 4, 2, 2, 1, rot=90)

    mirrored = slide.shapes.add_group_shape()
    mirrored.shapes.add_picture(str(picture), Inches(8), Inches(4), Inches(2), Inches(1))
    line = mirrored.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Inches(8), Inches(5.5), Inches(9), Inches(6))
    line.line.color.rgb = RGBColor(0xFF, 0xFF, 0xFF)
    unknown_shape(mirrored.shapes, 11, 4, 1, 2, "0000FF")
    place(mirrored, 8, 4, 4, 2, flip_h=True)
    prs.save(str(path))


def check_groups(result, baked):
    s = result["slides"][0]
    red, green = [e for e in s["elements"] if e["type"] == "shape" and e["shape"] == "rect"]
    # 그룹 가운데 (5, 2.5)in 을 축으로 90°: 빨강 가운데 (4.5, 2.5) → (5, 2.0), 초록 (5.5, 2.5) → (5, 3.0)
    for e, (cx, cy) in ((red, (5, 2)), (green, (5, 3))):
        x, y, w, h = e["rect"]
        assert e["rot"] == 90 and close(x + w / 2, cx / 13.333) and close(y + h / 2, cy / 7.5), e
    image = [e for e in s["elements"] if e["type"] == "image"][0]
    x, y, w, h = image["rect"]  # 그룹 (8~12) 좌우 거울: 그림 (8~10) → (10~12)
    assert close(x, 10 / 13.333) and close(w, 2 / 13.333), image["rect"]
    with Image.open(image["path"]) as flipped:  # 파일도 뒤집힘: 왼쪽 파랑·오른쪽 빨강
        assert flipped.getpixel((5, 25))[:3] == (0, 0, 255) and flipped.getpixel((95, 25))[:3] == (255, 0, 0)
    line = [e for e in s["elements"] if e["type"] == "shape" and e["shape"] == "line"][0]
    # (8,5.5)→(9,6) 이 거울로 (12,5.5)→(11,6): 시작이 오른쪽이라 flip_h
    assert line["flip_h"] and not line["flip_v"] and close(line["rect"][0], 11 / 13.333), line
    assert s["dropped"] == {"vertical_text": 1}, s["dropped"]  # 그룹째 버리지 않고 그 자식만
    if baked:
        cut = [e for e in s["elements"] if e["type"] == "image" and e is not image]
        assert len(cut) == 1 and close(cut[0]["rect"][0], 8 / 13.333, 0.01), cut  # 거울 자리 (8~9)
        with Image.open(s["background_png"]) as bg:
            assert all(abs(v - w) <= 6 for v, w in zip(bg.getpixel((round(8.5 / 13.333 * 1920), 540))[:3], (0x10, 0x20, 0x30)))


def check_sizes(tmp, bake):
    # 4:3 (10x7.5in): 양옆을 비워 가운데로. 30pt → 30 × 540/540
    path = tmp / "4x3.pptx"
    make_sized(path, Inches(10), Inches(7.5), 30)
    r = pptx_layout.layout_presentation(path, tmp / "out43", bake)
    assert r["letterboxed"] is True
    text = r["slides"][0]["elements"][0]
    assert close(text["rect"][0], 0.125) and close(text["rect"][2], 0.75) and text["font_size"] == 30, text
    rect = r["slides"][0]["elements"][1]
    assert close(rect["rect"][0], 0.125) and close(rect["rect"][2], 0.075) and close(rect["rect"][1], 2 / 7.5)
    if bake:
        with Image.open(r["slides"][0]["background_png"]) as image:
            assert image.getpixel((5, 540))[:3] == (0, 0, 0)  # 왼쪽 여백
            assert all(abs(a - b) <= 6 for a, b in zip(image.getpixel((300, 900))[:3], (0x33, 0x66, 0x99)))
    # 10x5.625in 16:9: 30pt → 30 × 540/405 = 40
    path = tmp / "small.pptx"
    make_sized(path, Inches(10), Emu(5143500), 30)
    r = pptx_layout.layout_presentation(path, tmp / "out_small")
    text = r["slides"][0]["elements"][0]
    assert r["letterboxed"] is False and text["font_size"] == 40 and close(text["rect"][2], 1.0), text


def check_custom_handles():
    """custGeom 노란 손잡이(ahXY) → 앱 형식. 범위가 수식이거나 극좌표 손잡이는 뺀다."""
    from drawing_geometry import custom_geometry
    xml = (
        f'<a:custGeom xmlns:a="{A[1:-1]}"><a:avLst><a:gd name="adj" fmla="val 25000"/></a:avLst><a:gdLst/>'
        '<a:ahLst><a:ahXY gdRefX="adj" minX="0" maxX="50000"><a:pos x="adj" y="t"/></a:ahXY>'
        '<a:ahXY gdRefY="adj" minY="0" maxY="adjMax"><a:pos x="l" y="adj"/></a:ahXY>'
        '<a:ahPolar gdRefAng="adj" minAng="0" maxAng="21599999"><a:pos x="l" y="t"/></a:ahPolar></a:ahLst>'
        '<a:rect l="l" t="t" r="r" b="b"/><a:pathLst><a:path w="10" h="10"><a:moveTo><a:pt x="0" y="0"/></a:moveTo>'
        '<a:lnTo><a:pt x="10" y="10"/></a:lnTo></a:path></a:pathLst></a:custGeom>'
    )
    geom = custom_geometry(etree.fromstring(xml))
    assert geom["ah"] == [{"x": "adj", "y": "t", "adj_x": "adj", "min_x": 0, "max_x": 50000}], geom.get("ah")


def check_font_names():
    """name 테이블 읽기: 앱 내장 글꼴 파일에서 family 이름이 나온다."""
    font = Path(__file__).resolve().parent.parent / "assets" / "fonts" / "Pretendard-Regular.ttf"
    if font.exists():
        with open(font, "rb") as f:
            assert "Pretendard" in pptx_layout._font_faces(f)[0][0]
    # 굵은·기울임 파일이 먼저 나와도 보통을 고르고, 굵게는 따로(기울임 아닌 것)
    face = lambda name, weight, italic=False: (name, 0, weight, italic)
    pick = lambda *faces: [f[0] for f in pptx_layout._pick_faces(list(faces))]
    assert pick(face("bi", 700, True), face("b", 700), face("i", 400, True), face("r", 400)) == ["r", "b"]
    assert pick(face("semilight", 350), face("r", 400)) == ["r"]
    assert pick(face("b", 700)) == ["b"] and pick(face("i", 400, True)) == ["i"]


def check_decoration(tmp):
    """줄·문단 간격, 글자 간격·외곽선·번짐·그림자, 사진 테두리·그림자가 요소에 실린다."""
    picture = tmp / "deco.png"
    Image.new("RGB", (40, 40), (0, 255, 0)).save(picture)
    clear = tmp / "clear.png"
    Image.new("RGBA", (40, 40), (0, 255, 0, 90)).save(clear)
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    tf = textbox(slide, 1, 1, 8, 4, "").text_frame
    tf.text = "첫째\v이어\n둘째"
    ns = f'xmlns:a="{A[1:-1]}"'
    for para in tf.paragraphs:
        ppr = para._p.get_or_add_pPr()
        for xml in ('<a:lnSpc {}><a:spcPct val="150000"/></a:lnSpc>', '<a:spcBef {}><a:spcPct val="50000"/></a:spcBef>',
                    '<a:spcAft {}><a:spcPts val="1000"/></a:spcAft>'):
            ppr.append(etree.fromstring(xml.format(ns)))
        for run in para.runs:
            run.font.size = Pt(20)
    rpr = tf.paragraphs[1].runs[0]._r.get_or_add_rPr()
    rpr.set("spc", "300")
    for xml in ('<a:ln {} w="25400"><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill></a:ln>',
                '<a:effectLst {}><a:glow rad="88900"><a:srgbClr val="000000"><a:alpha val="50000"/></a:srgbClr></a:glow>'
                '<a:outerShdw blurRad="12700" dist="25400" dir="2700000"><a:srgbClr val="0000FF"/></a:outerShdw></a:effectLst>'):
        rpr.append(etree.fromstring(xml.format(ns)))
    plain = textbox(slide, 1, 6, 8, 1, "한 줄").text_frame.paragraphs[0].runs[0]._r.get_or_add_rPr()
    plain.append(etree.fromstring(f'<a:effectLst {ns}><a:glow><a:srgbClr val="000000"/></a:glow></a:effectLst>'))  # 반지름 없음
    for path, border in ((picture, True), (clear, False)):
        pic = slide.shapes.add_picture(str(path), Inches(9), Inches(1), Inches(2), Inches(2))
        if border:
            pic.line.color.rgb, pic.line.width = RGBColor(255, 255, 255), Pt(3)
        pic._element.spPr.append(etree.fromstring(
            f'<a:effectLst {ns}><a:outerShdw blurRad="12700" dist="25400" dir="2700000"><a:srgbClr val="000000"/></a:outerShdw></a:effectLst>'))
    prs.save(str(tmp / "deco.pptx"))
    info = pptx_layout.layout_presentation(tmp / "deco.pptx", tmp / "out_deco")["slides"][0]
    text, single, framed, glass = info["elements"]
    ops = json.loads(text["rich"])
    heights = [op["attributes"]["line-height"] for op in ops if "line-height" in op.get("attributes", {})]
    # 1.2 × 150% = 1.8. 둘째 문단 첫 줄만 + 앞 문단 뒤 10pt + 줄 높이의 50%(12pt) = 22 / 20
    assert sum(op["insert"].count("\n") for op in ops) == 3 and heights == [1.8, 1.8, 2.9], ops
    deco = next(op["attributes"] for op in ops if op["insert"] == "둘째")
    assert deco == {"spacing": 3, "outline": "#FF0000 1 2", "glow": "#000000 0.5 7", "text_shadow": "#0000FF 1 1 2 45"}, deco
    assert "rich" not in single, single
    assert (framed["stroke"], framed["stroke_width"]) == ("#FFFFFF", 3) and framed["shadow"]["dist"] == 2, framed
    assert not {"stroke", "shadow"} & glass.keys(), glass  # 비치는 그림의 네모 그림자는 안 넣고 센다
    assert info["effects_lost"] == 1, info


def check_progress(sample, tmp):
    """진행 줄: stderr 에 슬라이드마다 {"progress":"read","n","total"}, stdout 은 비어 있다(결과 JSON 자리)."""
    import contextlib
    err, out = io.StringIO(), io.StringIO()
    with contextlib.redirect_stderr(err), contextlib.redirect_stdout(out):
        pptx_layout.layout_presentation(sample, tmp / "out_progress")
    lines = [json.loads(line) for line in err.getvalue().splitlines() if line.startswith('{"progress"')]
    reads = [line for line in lines if line["progress"] == "read"]
    assert [(r["n"], r["total"]) for r in reads] == [(n, 5) for n in range(1, 6)], lines
    assert out.getvalue() == ""


def check_ranges(tmp):
    """긴 PPT 는 쪽 범위로 나눠 굽는다: 순서·장 수 그대로, percent 는 뒤로 안 가고 끝까지 오른다."""
    import contextlib
    assert ppt_tool._page_ranges(10) == [(1, 10)]
    assert ppt_tool._page_ranges(23) == [(1, 10), (11, 20), (21, 23)]
    spans = ppt_tool._page_ranges(164)
    assert len(spans) == 8 and spans[-1][1] == 164, spans
    if sys.platform != "darwin" or ppt_tool.get_libreoffice_executable() is None:
        return
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    for n in range(1, 24):  # 장마다 배경색이 달라 순서가 섞이면 드러난다
        fill = prs.slides.add_slide(prs.slide_layouts[6]).background.fill
        fill.solid()
        fill.fore_color.rgb = RGBColor(n * 10, 0, 0)
    long = tmp / "long.pptx"
    prs.save(str(long))
    err = io.StringIO()
    with contextlib.redirect_stderr(err):
        result = pptx_layout.layout_presentation(long, tmp / "out_long", ppt_tool._convert_to_pdf_for_layout)
    assert "warning" not in err.getvalue(), err.getvalue()
    for n, slide in enumerate(result["slides"], start=1):
        with Image.open(slide["background_png"]) as image:
            red = image.convert("RGB").getpixel((960, 540))[0]
        assert abs(red - n * 10) <= 2, (n, red)
    lines = [json.loads(line) for line in err.getvalue().splitlines()]
    percents = [line["percent"] for line in lines if "percent" in line]
    assert percents == sorted(percents) and percents[-1] > 90, percents
    assert len({p for p in percents if 3 < p < 3 + 94 * 0.8}) >= 2, percents  # 변환 중에도 오른다


_TREE_SCRIPT = """
import signal, subprocess, sys
sys.path.insert(0, sys.argv[1])
import ppt_tool
signal.signal(signal.SIGTERM, ppt_tool._cancel_on_sigterm)
child = [sys.executable, "-c",
         "import subprocess, sys, time; p = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)']);"
         "print(p.pid, flush=True); time.sleep(60)"]
try:
    ppt_tool._run_child(child, timeout=30)
except ppt_tool.Cancelled:
    sys.exit(130)
"""


def check_sigterm_kills_tree(tmp):
    """SIGTERM → Cancelled → 자식·손자(soffice → soffice.bin 흉내)까지 죽고 130 으로 나간다. POSIX 만."""
    import signal
    import subprocess
    import time
    if os.name != "posix":
        return
    script = tmp / "tree.py"
    script.write_text(_TREE_SCRIPT, encoding="utf-8")
    runner = subprocess.Popen([sys.executable, str(script), os.path.dirname(os.path.abspath(__file__))])
    # 손자 pid 는 자식의 stdout 으로 나오는데 _run_child 가 가져가니 ps 로 찾는다.
    grandchild = None
    for _ in range(100):
        time.sleep(0.1)
        ps = subprocess.run(["ps", "-ax", "-o", "pid=,ppid=,command="], capture_output=True, text=True).stdout
        rows = [line.split(None, 2) for line in ps.splitlines()]
        kids = {int(r[0]) for r in rows if int(r[1]) == runner.pid}
        grand = [int(r[0]) for r in rows if int(r[1]) in kids and "time.sleep(60)" in r[2]]
        if grand:
            grandchild = grand[0]
            break
    assert grandchild, "손자 프로세스가 안 떴다"
    runner.send_signal(signal.SIGTERM)
    assert runner.wait(timeout=10) == 130
    for _ in range(50):
        try:
            os.kill(grandchild, 0)
        except ProcessLookupError:
            return
        time.sleep(0.1)
    raise AssertionError("손자 프로세스가 남았다")


def fx_effect(spid, behaviors, node_type="clickEffect", preset="entr", preset_id=10, sub=0, delay=0):
    """PowerPoint 가 쓰는 꼴 그대로: 사슬 p:par(지연) > 효과 p:par > 동작들. behaviors = [(태그, 속성 글, 안쪽 글, 길이)]."""
    def bhvr(tag, attrs, inner, dur, attr=None):
        names = f'<p:attrNameLst><p:attrName>{attr}</p:attrName></p:attrNameLst>' if attr else ""
        return (f'<p:{tag} {attrs}><p:cBhvr><p:cTn id="{_next_id()}" dur="{dur}" fill="hold"/>'
                f'<p:tgtEl><p:spTgt spid="{spid}"/></p:tgtEl>{names}</p:cBhvr>{inner}</p:{tag}>')
    body = bhvr("set", "", '<p:to><p:strVal val="visible"/></p:to>', 1, "style.visibility")
    body += "".join(bhvr(*b) for b in behaviors)
    return (f'<p:par><p:cTn id="{_next_id()}" fill="hold"><p:stCondLst><p:cond delay="{delay}"/></p:stCondLst><p:childTnLst>'
            f'<p:par><p:cTn id="{_next_id()}" presetID="{preset_id}" presetClass="{preset}" presetSubtype="{sub}" fill="hold" '
            f'nodeType="{node_type}"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>{body}</p:childTnLst>'
            f'</p:cTn></p:par></p:childTnLst></p:cTn></p:par>')


_ids = iter(range(2000, 9000))


def _next_id():
    return next(_ids)


def check_word_wrap(tmp, picture_size=(40, 20)):
    """문단 defRPr 서식, 사진 회전 표시(EXIF) 지우기, 한글 낱말째 줄바꿈."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    gold = textbox(slide, 1, 0.2, 6, 1, "금색", 20)
    ppr = gold.text_frame.paragraphs[0]._p.get_or_add_pPr()
    ppr.append(etree.fromstring(f'<a:defRPr xmlns:a="{A[1:-1]}" b="1"><a:solidFill><a:srgbClr val="F5B926"/></a:solidFill></a:defRPr>'))
    # 200pt 상자(글 칸 185.6pt)에 40pt 글: 낱말 둘이 한 줄에 못 들어간다
    wrapped = textbox(slide, 1, 2, 200 / 72, 1.5, "만날수있 있을까요", 40)
    wrapped.text_frame.word_wrap = True
    wrapped.text_frame.paragraphs[0].runs[0]._r.get_or_add_rPr().append(
        etree.fromstring(f'<a:highlight xmlns:a="{A[1:-1]}"><a:srgbClr val="FFFF00"/></a:highlight>'))
    exif = Image.Exif()
    exif[0x0112] = 6
    for order in ("big", "little"):
        photo = tmp / f"photo_{order}.jpg"
        if order == "little":
            exif.endian = "<"
        Image.new("RGB", picture_size, "red").save(photo, exif=exif)
        assert Image.open(photo).getexif().get(0x0112) == 6
        slide.shapes.add_picture(str(photo), Inches(8), Inches(2), Inches(4), Inches(2)).rotation = 90
    path = tmp / "wrap.pptx"
    prs.save(path)
    elements = pptx_layout.layout_presentation(path, tmp / "out_wrap")["slides"][0]["elements"]
    assert (elements[0]["color"], elements[0]["bold"]) == ("#F5B926", True), elements[0]
    assert elements[1]["text"] == "만날수있\n있을까요", elements[1]
    assert json.loads(elements[1]["rich"])[0]["attributes"] == {"background": "#FFFF00"}, elements[1]
    for e in elements[2:]:
        with Image.open(e["path"]) as image:
            assert e["rot"] == 90 and image.size == picture_size and image.getexif().get(0x0112, 1) == 1, e
    assert len(elements) == 4


def check_effects(tmp):
    """효과 속성: 동작(나누기·밝기·떠오르기·닦아내기) → anim_in/out, 같은 클릭 안 지연·이어서, 중간 자동 묶음 합치기, 강조는 셈."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    a, b, c, d = (textbox(slide, 1, y, 4, 1, t).shape_id for y, t in ((1, "가"), (2, "나"), (3, "다"), (4, "라")))
    float_y = ('anim', 'calcmode="lin" valueType="num"',
               '<p:tavLst><p:tav tm="0"><p:val><p:strVal val="#ppt_y+.1"/></p:val></p:tav>'
               '<p:tav tm="100000"><p:val><p:strVal val="#ppt_y"/></p:val></p:tav></p:tavLst>', 1000, "ppt_y")
    emph = (f'<p:par><p:cTn id="{_next_id()}" presetID="6" presetClass="emph" fill="hold" nodeType="withEffect">'
            f'<p:childTnLst><p:animScale><p:cBhvr><p:cTn id="{_next_id()}" dur="500"/><p:tgtEl><p:spTgt spid="{a}"/>'
            f'</p:tgtEl></p:cBhvr><p:by x="150000" y="150000"/></p:animScale></p:childTnLst></p:cTn></p:par>')
    animate(slide, [
        fx_effect(a, [("animEffect", 'transition="in" filter="barn(inVertical)"', "", 500)], preset_id=16, sub=21)
        + fx_effect(b, [("animEffect", 'transition="in" filter="fade"', "", 1000)], "withEffect", delay=250),
        fx_effect(c, [("animEffect", 'transition="in" filter="fade"', "", 1000), float_y], "afterEffect", preset_id=42),
        fx_effect(d, [("animEffect", 'transition="out" filter="wipe(down)"', "", 500)], preset="exit", preset_id=22, sub=4)
        + emph,
    ])
    path = tmp / "effects.pptx"
    prs.save(str(path))
    s = pptx_layout.layout_presentation(path, tmp / "out_effects")["slides"][0]
    ea, eb, ec, ed = s["elements"]
    assert s["steps"] == 3 and [e.get("appear") for e in (ea, eb, ec)] == [1, 1, 1] and ed["disappear"] == 2, s
    assert ea["anim_in"] == {"start": 0, "dur": 500, "fx": [{"t": "clip", "shape": "barn", "dir": "inVertical"}],
                             "src": {"preset": 16, "sub": 21}}, ea
    assert eb["anim_in"]["start"] == 250 and eb["anim_in"]["fx"] == [{"t": "fade"}], eb
    # 이어서(afterEffect) 묶음 = 1번째 클릭에 합침, 앞 효과가 끝난 뒤(250 + 1000) 시작. 떠오르기 = 슬라이드 높이 0.1 아래에서.
    assert ec["anim_in"]["start"] == 1250 and ec["anim_in"]["dur"] == 1000, ec
    assert ec["anim_in"]["fx"] == [{"t": "fade"}, {"t": "move", "off": [0.0, 0.1]}], ec
    assert ed["anim_out"]["fx"] == [{"t": "clip", "shape": "wipe", "dir": "down"}] and "anim_in" not in ed, ed
    assert s["anim_lost"] == {"emph": 1}, s
    assert pptx_layout._fmla("0-#ppt_w/2", {"ppt_w": 0.4}) == -0.2 and pptx_layout._fmla("__import__('os')", {}) is None


def motion_effect(spid):
    """클릭하면 오른쪽 0.3·아래 0.1 로 가는 이동 경로."""
    return (f'<p:par><p:cTn id="{_next_id()}" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>'
            f'<p:par><p:cTn id="{_next_id()}" presetID="42" presetClass="path" presetSubtype="0" accel="50000" '
            f'decel="50000" fill="hold" nodeType="clickEffect"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>'
            f'<p:animMotion origin="layout" path="M -3.1E-6 7.4E-7 L 0.3 0.1 E" pathEditMode="relative">'
            f'<p:cBhvr><p:cTn id="{_next_id()}" dur="2000" fill="hold"/><p:tgtEl><p:spTgt spid="{spid}"/></p:tgtEl>'
            f'<p:attrNameLst><p:attrName>ppt_x</p:attrName><p:attrName>ppt_y</p:attrName></p:attrNameLst></p:cBhvr>'
            f'</p:animMotion></p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>')


def check_motion_path(tmp):
    """이동 경로(animMotion): 2번째 클릭에 오른쪽으로 0.3 — 요소가 이동 전(1~2 사이 보임)·이동 뒤(2부터, move 효과) 둘로."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    a = textbox(slide, 1, 1, 4, 1, "가").shape_id
    b = textbox(slide, 1, 3, 4, 1, "나").shape_id
    animate(slide, [fx_effect(b, [("animEffect", 'transition="in" filter="fade"', "", 500)]), motion_effect(a)])
    path = tmp / "motion.pptx"
    prs.save(str(path))
    s = pptx_layout.layout_presentation(path, tmp / "out_motion")["slides"][0]
    before, after, eb = s["elements"]
    assert s["steps"] == 3 and "anim_lost" not in s, s
    assert before["text"] == after["text"] == "가" and before["id"] != after["id"], s["elements"]
    assert "appear" not in before and before["disappear"] == 2 and after["appear"] == 2 and "disappear" not in after
    assert close(after["rect"][0] - before["rect"][0], 0.3) and close(after["rect"][1] - before["rect"][1], 0.1)
    assert after["anim_in"]["fx"] == [{"t": "move", "off": [-0.3, -0.1]}], after
    assert after["anim_in"]["dur"] == 2000 and after["anim_in"]["ease"] == [0.5, 0.5], after
    assert eb["appear"] == 1, eb


def check_group_insets(tmp):
    """그룹 배율은 자리·크기에만 — 안쪽 여백(도형 inset, 글 상자 rect, 표 칸)과 글자는 그대로."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    scales = (2, 0.25)
    for scale in scales:
        slide = prs.slides.add_slide(prs.slide_layouts[6])
        group = slide.shapes.add_group_shape()
        for x, margin in ((0, None), (3, 20)):  # 기본 여백, 직접 정한 여백(왼쪽 20pt)
            filled = solid_shape(group.shapes, MSO_SHAPE.RECTANGLE, x, 0, 2, 1, "FF0000")
            filled.text_frame.text = "안"
            box = group.shapes.add_textbox(Inches(x), Inches(1), Inches(2), Inches(1))
            box.text_frame.text = "글"
            box.text_frame.word_wrap = True
            if margin:
                filled.text_frame.margin_left = box.text_frame.margin_left = Pt(margin)
        table = add_table(slide, 1, 1, x=0, y=2)
        table.table.cell(0, 0).text = "칸"
        table.table.cell(0, 0).margin_left = Pt(20)
        cell_fill(table.table.cell(0, 0), "00FF00")
        group._element.append(table._element)
        xfrm = group._element.grpSpPr.find(qn("a:xfrm"))
        for tag, x, y in (("a:off", 0, 0), ("a:chOff", 0, 0)):
            xfrm.find(qn(tag)).set("x", str(x)), xfrm.find(qn(tag)).set("y", str(y))
        for tag, k in (("a:chExt", 1), ("a:ext", scale)):
            xfrm.find(qn(tag)).set("cx", str(int(Inches(5) * k))), xfrm.find(qn(tag)).set("cy", str(int(Inches(3) * k)))
    path = tmp / "group_insets.pptx"
    prs.save(str(path))
    for scale, s in zip(scales, pptx_layout.layout_presentation(path, tmp / "out_group_insets")["slides"]):
        plain, plain_box, own, own_box, table = s["elements"]
        assert "inset" not in plain and own["inset"] == table["cells"][0]["inset"] == [20, 3.6, 7.2, 3.6], (scale, s["elements"])
        assert close(own["rect"][2], 2 * scale / 13.333), own
        for e, x, left in ((plain_box, 0, 0.1), (own_box, 3, 20 / 72)):
            want = (x * scale + left) / 13.333, (scale + 0.05) / 7.5, (2 * scale - left - 0.1) / 13.333, (scale - 0.1) / 7.5
            assert all(close(a, b, 0.0001) for a, b in zip(e["rect"], want)), (scale, e["rect"], want)
        # 18pt 한 줄(21.6 + 7.2pt)보다 낮아진 행은 글만큼, 넉넉하면 배율만큼
        assert close(table["rect"][3] * 540, max(36 * scale, 28.8), 0.5) and close(table["rect"][2], scale / 13.333), (scale, table)


def check_video(tmp, picture):
    """내장 동영상 → 포스터는 배경(떼어 낼 자리 keep) + `video` 요소(파일을 꺼냄, 자리 = 그림 자리)."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    movie = tmp / "clip.mp4"
    movie.write_bytes(b"\x00\x00\x00\x18ftypmp42fake")
    slide.shapes.add_movie(str(movie), Inches(1), Inches(1), Inches(4), Inches(3),
                           poster_frame_image=str(picture), mime_type="video/mp4")
    path = tmp / "video.pptx"
    prs.save(str(path))
    s = pptx_layout.layout_presentation(path, tmp / "out_video")["slides"][0]
    (video,) = [e for e in s["elements"] if e["type"] == "video"]
    assert Path(video["path"]).read_bytes() == movie.read_bytes() and video["path"].endswith(".mp4"), video
    assert close(video["rect"][0], 1 / 13.333) and close(video["rect"][2], 4 / 13.333), video
    assert "appear" not in video and s["dropped"] == {"media": 1}, s


TABLE_STYLE = """<a:tblStyleLst xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" def="{T}">
<a:tblStyle styleId="{T}" styleName="t">
 <a:wholeTbl><a:tcTxStyle b="off"><a:srgbClr val="111111"/></a:tcTxStyle><a:tcStyle><a:tcBdr>
  <a:insideH><!-- 주석 --><a:ln w="12700"><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:ln></a:insideH>
 </a:tcBdr><a:fill><a:solidFill><a:srgbClr val="4F81BD"><a:tint val="20000"/></a:srgbClr></a:solidFill></a:fill></a:tcStyle></a:wholeTbl>
 <a:band1H><a:tcStyle><a:tcBdr/><a:fill><a:solidFill><a:srgbClr val="4F81BD"><a:tint val="40000"/></a:srgbClr></a:solidFill></a:fill></a:tcStyle></a:band1H>
 <a:firstCol><a:tcTxStyle b="on"/><a:tcStyle><a:tcBdr/></a:tcStyle></a:firstCol>
 <a:firstRow><a:tcTxStyle b="on"><a:schemeClr val="lt1"/></a:tcTxStyle><a:tcStyle><a:tcBdr>
  <a:bottom><a:ln w="38100"><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill></a:ln></a:bottom>
 </a:tcBdr><a:fill><a:solidFill><a:srgbClr val="000080"/></a:solidFill></a:fill></a:tcStyle></a:firstRow>
</a:tblStyle></a:tblStyleLst>"""


def add_table(slide, rows, cols, style=None, x=1, y=1, h=0.5):
    """1in 칸 표. 표 스타일은 style(없으면 직접 서식만)."""
    shape = slide.shapes.add_table(rows, cols, Inches(x), Inches(y), Inches(cols), Inches(rows * h))
    pr = shape.table._tbl.tblPr
    pr.remove(pr.find(qn("a:tableStyleId")))
    if style:
        etree.SubElement(pr, qn("a:tableStyleId")).text = style
    return shape


def cell_fill(cell, hex_):
    cell.fill.solid()
    cell.fill.fore_color.rgb = RGBColor.from_string(hex_)


def check_table(tmp, bake):
    """표 → `table` 요소: 직접 서식·합친 칸·빈 칸·테두리 합치기·행 늘리기·표 스타일·애니메이션, 못 바꾸는 표는 그림."""
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    new = lambda: prs.slides.add_slide(prs.slide_layouts[6])
    prs.part.part_related_by(pptx_layout._RT_TABLE_STYLES)._blob = TABLE_STYLE.encode()

    # 1: 직접 서식 — 겹침 순서, 합친 칸(가로 2 · 세로 2), 빈 칸, 맞닿은 테두리, 글이 넘치는 행
    s1 = new()
    solid_shape(s1, MSO_SHAPE.RECTANGLE, 0, 0, 1, 1, "123456")
    shape = add_table(s1, 3, 3)
    solid_shape(s1, MSO_SHAPE.RECTANGLE, 9, 0, 1, 1, "654321")
    table = shape.table
    table.cell(0, 0).merge(table.cell(0, 1))
    table.cell(1, 0).merge(table.cell(2, 0))
    table.cell(0, 0).text = "가로"
    cell_fill(table.cell(0, 0), "FF0000")
    table.cell(1, 0).text = "세로"
    cell_fill(table.cell(1, 0), "00FF00")
    cell_fill(table.cell(0, 2), "0000FF")  # 글 없이 채우기만
    table.cell(1, 1).text = "하나\n둘\n셋"  # 채우기 없음 = 글 상자, 세 줄이라 0.5in 행이 늘어난다
    for c in range(3):  # 첫 행 아래: 칸 셋이 같은 선 → 하나로. 아래 칸들의 '없음'보다 보이는 선이 이긴다
        for r, side in ((0, "a:lnB"), (1, "a:lnT")):
            ln = etree.SubElement(table.cell(r, c)._tc.get_or_add_tcPr(), qn(side), w="25400")
            if side == "a:lnB":
                etree.SubElement(etree.SubElement(ln, qn("a:solidFill")), qn("a:srgbClr"), val="ABCDEF")
            else:
                etree.SubElement(ln, qn("a:noFill"))

    # 2: 표 스타일 — 첫 행·첫 열·줄무늬
    styled = add_table(new(), 3, 2, "{T}").table
    styled.first_row = styled.first_col = styled.horz_banding = True
    for r in range(3):
        for c in range(2):
            styled.cell(r, c).text = f"{r}{c}"
    cell_fill(styled.cell(2, 1), "00FFFF")  # 직접 서식이 이긴다

    # 3: 그림으로 두는 표 — 정의 없는 스타일·세로 쓰기·300칸 초과·대각선·무늬 채우기·돌린 그룹 안
    s3 = new()
    add_table(s3, 1, 1, "{X}", x=0)
    add_table(s3, 1, 1, x=2).table.cell(0, 0)._tc.get_or_add_tcPr().set("vert", "vert")
    add_table(s3, 31, 10, y=3, h=0.1)
    diagonal = etree.SubElement(add_table(s3, 1, 1, x=4).table.cell(0, 0)._tc.get_or_add_tcPr(), qn("a:lnTlToBr"))
    etree.SubElement(etree.SubElement(diagonal, qn("a:solidFill")), qn("a:srgbClr"), val="FF0000")
    etree.SubElement(add_table(s3, 1, 1, x=6).table.cell(0, 0)._tc.get_or_add_tcPr(), qn("a:pattFill"), prst="pct5")

    turned = s3.shapes.add_group_shape()
    turned._element.append(add_table(s3, 1, 1, x=8)._element)
    xfrm = turned._element.grpSpPr.get_or_add_xfrm()
    xfrm.set("rot", "5400000")
    for tag, x, y in (("a:off", 8, 1), ("a:chOff", 8, 1)):
        xfrm.find(qn(tag)).set("x", str(Inches(x))), xfrm.find(qn(tag)).set("y", str(Inches(y)))
    for tag in ("a:ext", "a:chExt"):
        xfrm.find(qn(tag)).set("cx", str(Inches(1))), xfrm.find(qn(tag)).set("cy", str(Inches(0.5)))

    # 4: 표가 1번째 클릭에 흐리게 나타나 2번째에 움직이고 3번째에 사라짐 — 다른 도형처럼 표째 두 조각
    s4 = new()
    moving = add_table(s4, 1, 2)
    for c in range(2):
        cell_fill(moving.table.cell(0, c), "FF00FF")
    fade = [("animEffect", 'transition="in" filter="fade"', "", 500)]
    animate(s4, [fx_effect(moving.shape_id, fade), motion_effect(moving.shape_id), fx_effect(moving.shape_id, fade, preset="exit")])

    # 5: 자동으로 감기는 글 — 18pt 한글 5자는 안쪽 0.8in 에 두 줄, 합친 두 칸(안쪽 1.8in)엔 한 줄. 아래는 안쪽 여백이 다른 도형
    s5 = new()
    wrap = add_table(s5, 2, 2, h=0.4).table
    wrap.cell(0, 0).merge(wrap.cell(0, 1))
    for r in range(2):
        cell_fill(wrap.cell(r, 0), "FF0000")
        wrap.cell(r, 0).text = "가나다라마"
    wrap.cell(1, 0)._tc.get_or_add_tcPr().set("marL", "25400")
    wrap.cell(1, 0)._tc.get_or_add_tcPr().set("marT", "-100")
    for x, kind, text in ((5, MSO_SHAPE.RECTANGLE, "안"), (7, MSO_SHAPE.CLOUD, "안"), (9, MSO_SHAPE.RECTANGLE, "")):
        padded = solid_shape(s5, kind, x, 1, 1, 1, "00FF00")
        padded.text_frame.text = text
        padded.text_frame.margin_right = Pt(20)

    # 6: 빈 칸 글자 크기 — endParaRPr, 없으면 18pt
    blank = add_table(new(), 1, 2).table
    p = blank.cell(0, 0)._tc.find(qn("a:txBody")).find(qn("a:p"))
    etree.SubElement(p, qn("a:pPr"), algn="r")
    end = etree.SubElement(p, qn("a:endParaRPr"), sz="1400", b="1")
    etree.SubElement(etree.SubElement(end, qn("a:solidFill")), qn("a:srgbClr"), val="FF00FF")
    path = tmp / "table.pptx"
    prs.save(str(path))

    slides = pptx_layout.layout_presentation(path, tmp / "out_table", bake)["slides"]
    e1 = slides[0]["elements"]
    assert slides[0]["dropped"] == {} and [e.get("fill") for e in (e1[0], e1[-1])] == ["#123456", "#654321"], e1
    (t1,) = e1[1:-1]
    px = lambda inches: round(inches * 144)
    grown = (3 * 18 * 1.2 + 7.2) / 72  # 세 줄 18pt + 위아래 여백
    assert t1["type"] == "table" and t1["cols"] == [144] * 3, t1
    assert t1["rows"] == [72, px(1.5 + grown) - 216, px(2 + grown) - px(1.5 + grown)], t1
    assert [round(v * d) for v, d in zip(t1["rect"], (1920, 1080) * 2)] == [144, 144, 432, sum(t1["rows"])], t1
    cells = {(c["r"], c["c"]): c for c in t1["cells"]}
    assert list(cells) == [(0, 0), (0, 2), (1, 0), (1, 1), (1, 2), (2, 1), (2, 2)], t1  # 가려진 자리 없음, 빈 칸 있음
    wide, tall, text = cells[0, 0], cells[1, 0], cells[1, 1]
    assert (wide["cs"], wide["text"], wide["fill"], wide["valign"], wide["align"]) == (2, "가로", "#FF0000", "top", "left") and "rs" not in wide, wide
    assert (tall["rs"], tall["text"]) == (2, "세로") and "cs" not in tall, tall
    assert text["fill"] is None and text["text"] == "하나\n둘\n셋" and "inset" not in text, text
    assert cells[0, 2]["fill"] == "#0000FF" and cells[2, 2]["fill"] is None and not any("text" in cells[k] for k in ((0, 2), (2, 2))), t1
    assert t1["lines"] == [{"h": 1, "from": 0, "to": 3, "stroke": "#ABCDEF", "stroke_width": 2}], t1

    assert slides[1]["dropped"] == {}, slides[1]
    (t2,) = slides[1]["elements"]
    cells = t2["cells"]
    assert [e["text"] for e in cells] == ["00", "01", "10", "11", "20", "21"], t2
    assert [e["fill"] for e in cells] == ["#000080"] * 2 + ["#D0D8E8"] * 2 + ["#E9EDF4", "#00FFFF"], cells
    assert [e["color"] for e in cells] == ["#FFFFFF"] * 2 + ["#111111"] * 4, cells
    assert [e.get("bold", False) for e in cells] == [True, True, True, False, True, False], cells
    assert [(e["h"], e["stroke"], e["stroke_width"]) for e in t2["lines"]] == [(1, "#FF0000", 3), (2, "#FFFFFF", 1)], t2

    assert slides[2]["dropped"] == {"table": 6}, slides[2]["dropped"]
    assert all(e["type"] == "image" for e in slides[2]["elements"]), slides[2]["elements"]
    before, after = slides[3]["elements"]
    assert slides[3]["steps"] == 4 and "anim_lost" not in slides[3], slides[3]
    assert (before["appear"], before["disappear"], after["appear"], after["disappear"]) == (1, 2, 2, 3), slides[3]
    assert before["anim_in"]["fx"] == [{"t": "fade"}] and after["anim_in"]["fx"][0]["t"] == "move" and "anim_out" in after, slides[3]
    assert before["cells"] == after["cells"] and before["id"] != after["id"], slides[3]
    t5, *shapes = slides[4]["elements"]
    assert t5["rows"] == [58, px(1 + 0.4 + 0.65) - px(1.4)], t5  # 2줄 × 18 × 1.2 + 아래 여백 3.6pt
    # 안쪽 여백은 앱 기본(7.2·3.6)과 다를 때만(도형은 글이 있을 때만), 음수는 0
    assert [e.get("inset") for e in t5["cells"][:2] + shapes] == [None, [2, 0, 7.2, 3.6], [7.2, 3.6, 20, 3.6], [7.2, 3.6, 20, 3.6], None], slides[4]
    own, plain = slides[5]["elements"][0]["cells"]
    assert own == {"r": 0, "c": 0, "fill": None, "font_size": 14, "color": "#FF00FF", "bold": True, "align": "right",
                   "font_family": own["font_family"], "valign": "top"}, own
    assert plain["font_size"] == 18 and plain["align"] == "left", plain
    # 줄 수: 낱말째 감기, 하이픈 뒤·긴 낱말 글자에서 끊기 (Pretendard 10pt: 한글 8.6pt, 빈칸 2.5pt)
    count = lambda text, room: pptx_layout._wrapped_lines([(text, {"size": 10, "bold": False, "font": "Pretendard"})], None, room)
    assert [count("가나 다라 마바", r) for r in (100, 45, 30, 10)] == [1, 2, 3, 6]
    assert count("가나다 라마", 40) == 2 and count("010-1234", 30) == 2 and count("", 10) == 1 and count("가나 ", 18) == 1

    exact = 4 * pptx_layout._char_em("가", "Pretendard", False) * 10  # 칸 폭과 딱 같으면 넘긴다
    assert [count("가나다라", r) for r in (exact, exact + 0.1)] == [2, 1]

    # 표 스타일 파일이 깨졌으면 표를 그림으로(까닭 table), shade 도 선형 RGB(강조 1 의 50% = PowerPoint 385D8A)
    prs.part.part_related_by(pptx_layout._RT_TABLE_STYLES)._blob = b"<broken"
    prs.save(str(path))
    assert pptx_layout.layout_presentation(path, tmp / "out_broken")["slides"][1]["dropped"] == {"table": 1}
    color = etree.fromstring(f'<a:srgbClr xmlns:a="{A[1:-1]}" val="4F81BD"><a:shade val="50000"/></a:srgbClr>')
    assert pptx_layout._Colors(None, {}).resolve(color) == ("#385D8A", 1.0)
    if bake:
        assert slides[2]["elements"]  # 그림으로 둔 표는 사라지지 않는다
        with Image.open(slides[0]["background_png"]) as bg:  # 요소로 바꾼 표가 배경에 남지 않는다
            assert min(bg.convert("RGB").getpixel((round(1.2 * 144), round(1.4 * 144)))) > 250


def check_auto_number(tmp):
    """자동 번호는 PPT 에 보이던 숫자 그대로 글자로 온다(성경 절 번호가 1부터 다시 매겨지지 않게)."""
    prs = Presentation()
    slide = prs.slides.add_slide(prs.slide_layouts[6])

    def numbered(*paras):
        tf = textbox(slide, 1, 1, 8, 4, "").text_frame
        for i, (text, kind, start, level) in enumerate(paras):
            p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
            p.text, p.level = text, level
            if kind:
                num = etree.SubElement(p._p.get_or_add_pPr(), qn("a:buAutoNum"), type=kind)
                if start:
                    num.set("startAt", str(start))

    numbered(("가", "arabicPeriod", 5, 0), ("", "arabicPeriod", 5, 0), ("나", "arabicPeriod", 5, 0),
             ("하위", "alphaLcParenR", None, 1), ("다\v이어", "arabicPeriod", 5, 0),
             ("제목", None, None, 0), ("라", "arabicPeriod", 5, 0))
    numbered(("a", "arabicPlain", 16, 0), ("b", "circleNumDbPlain", 3, 0), ("c", "romanUcPeriod", 4, 0),
             ("d", "arabicParenBoth", None, 0))
    # 성경 두 절(시작 30, 내어쓰기, 흰 번호 + 주황 첫 낱말): 감긴 줄은 번호 뒤에 맞추고 번호 색은 buClr
    tf = textbox(slide, 1, 1, 8, 4, "").text_frame
    tf.word_wrap = True
    for i, text in enumerate(("의 생명과 아이의 생명이 서로 하나로 묶여 있거늘 이제 내가 주의 종", "가 아이의 없음을 보고")):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        for part, color in (("아버지", "FFC000"), (text, "FFFFFF")):
            run = p.add_run()
            run.text, run.font.size, run.font.color.rgb = part, Pt(32), RGBColor.from_string(color)
        ppr = p._p.get_or_add_pPr()
        ppr.set("marL", "514350"), ppr.set("indent", "-514350")
        etree.SubElement(etree.SubElement(ppr, qn("a:buClr")), qn("a:srgbClr"), val="FFFFFF")
        etree.SubElement(ppr, qn("a:buAutoNum"), type="arabicPeriod", startAt="30")
    # 번호 문단 안 줄바꿈(<a:br>) 뒷줄도 번호 뒤에 맞춘다. 상자보다 긴 낱말로 시작해도 빈 줄이 안 생긴다.
    for width, text in ((8, "첫 줄\v이어진 줄"), (1.2, "가\v아버지의집으로")):
        tf = textbox(slide, 1, 1, width, 4, "").text_frame
        tf.word_wrap = True
        tf.text = text
        ppr = tf.paragraphs[0]._p.get_or_add_pPr()
        ppr.set("marL", "514350"), ppr.set("indent", "-514350")
        etree.SubElement(ppr, qn("a:buAutoNum"), type="arabicPeriod", startAt="7")
    # 글을 미리 나누지 않는 곳(줄바꿈 없는 상자·말풍선·표 칸)도 뒷줄은 번호 뒤에
    unwrapped = textbox(slide, 1, 1, 8, 1, "").text_frame
    unwrapped.word_wrap = False
    callout = slide.shapes.add_shape(MSO_SHAPE.CLOUD_CALLOUT, Inches(1), Inches(1), Inches(5), Inches(3)).text_frame
    for tf in (unwrapped, callout, add_table(slide, 1, 1).table.cell(0, 0).text_frame):
        tf.text = "가\v나"
        ppr = tf.paragraphs[0]._p.get_or_add_pPr()
        ppr.set("algn", "l"), ppr.set("marL", "514350"), ppr.set("indent", "-514350")
        etree.SubElement(ppr, qn("a:buAutoNum"), type="arabicPeriod", startAt="7")
    path = tmp / "auto_number.pptx"
    prs.save(str(path))
    first, second, verses, broken, narrow, *others = pptx_layout.layout_presentation(path, tmp / "out_auto_number")["slides"][0]["elements"]
    assert first["text"] == "5. 가\n\n6. 나\na) 하위\n7. 다\n이어\n제목\n5. 라", first["text"]
    assert second["text"] == "16 a\n③ b\nIV. c\n(1) d", second["text"]
    lines = verses["text"].split("\n")
    assert lines[0].startswith("30.") and lines[-1].startswith("31."), lines
    assert len(lines) > 2 and all(line.startswith("   ") and line.strip() for line in lines[1:-1]), lines
    ops = json.loads(verses["rich"])
    assert ops[0]["insert"].startswith("30.") and "color" not in ops[0].get("attributes", {}), ops
    assert verses["color"] == "#FFFFFF" and ops[1] == {"insert": "아버지", "attributes": {"color": "#FFC000"}}, ops
    assert [e["type"] for e in others] == ["text", "geom", "table"], others
    for element in (broken, narrow, *others[:2], others[2]["cells"][0]):
        head, *rest = element["text"].split("\n")
        assert head.startswith("7.") and rest, element["text"]
        assert all(line.startswith("   ") and line.strip() for line in rest), element["text"]
    # 줄 수 재기(표 행 높이·글에 맞춘 상자)와 실제로 나눈 줄 수가 같다 — 내어쓰기만큼 좁은 폭으로 잰다
    spans = [("30. 여호와는 나의 목자시니 내게 부족함이 없으리로다 그가 나를 푸른 풀밭에", {"size": 24, "bold": False, "font": "Pretendard"})]
    for room in range(200, 600, 20):
        for bullet in (7, -7):
            assert pptx_layout._wrapped_lines(spans, bullet, room) == len(pptx_layout._keep_words([(spans, bullet, (1, None, 0))], room)), room
    assert "ordered" not in (first.get("rich") or "") + (second.get("rich") or "")


def check_big_file(tmp):
    """큰 PPT: 굽는 사본에는 지운 그림·차트·숨긴 장의 그림이 없고, 남은 배경 그림은 있다. 제한 시간은 크기·장 수만큼 는다."""
    import zipfile

    noise = tmp / "noise.png"
    Image.frombytes("RGB", (600, 600), os.urandom(600 * 600 * 3)).save(noise)  # 압축 안 되는 약 1MB
    other = tmp / "other.png"
    Image.new("RGB", (40, 40), (0, 255, 0)).save(other)
    prs = Presentation()
    prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
    for hidden in (False, True):
        slide = prs.slides.add_slide(prs.slide_layouts[6])
        slide.shapes.add_picture(str(noise), 0, 0, Inches(5), Inches(5))
        unknown_shape(slide, 6, 1, 2, 2, "FF0000")  # 떼어 낼 자리 → 두 번 굽는다
        if hidden:
            slide._element.set("show", "0")
        else:  # 배경 그림은 배경 PNG 에 필요하다 — 남아야 한다
            _, rid = slide.part.get_or_add_image_part(str(other))
            slide._element.cSld.insert(0, etree.fromstring(
                f'<p:bg {_NS_DECL} xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
                f'<p:bgPr><a:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></a:blipFill>'
                f'<a:effectLst/></p:bgPr></p:bg>'))
    big = tmp / "big.pptx"
    prs.save(str(big))
    assert big.stat().st_size > 1_000_000
    baked = []

    def fake_pdf(source, folder, _):
        import pymupdf

        with zipfile.ZipFile(source) as archive:
            baked.append([n for n in archive.namelist() if n.startswith("ppt/media/")])
        assert source.stat().st_size < 200_000, source.stat().st_size
        with pymupdf.open() as document:
            for _ in range(2):
                document.new_page(width=960, height=540)
            document.save(str(folder / "x.pdf"))
        return folder / "x.pdf"

    result = pptx_layout.layout_presentation(big, tmp / "out_big", fake_pdf)
    assert [len(names) for names in baked] == [1, 1], baked  # A·B 판 모두 배경 그림 하나만
    pic = next(e for e in result["slides"][0]["elements"] if e["type"] == "image")
    assert Path(pic["path"]).stat().st_size > 1_000_000  # 요소 그림은 그대로 꺼냈다

    assert ppt_tool._powerpoint_timeout(big) == ppt_tool.POWERPOINT_TIMEOUT_SECONDS
    many = tmp / "many.pptx"
    with zipfile.ZipFile(many, "w") as archive:
        for n in range(1, 221):
            archive.writestr(f"ppt/slides/slide{n}.xml", "")
            archive.writestr(f"ppt/slides/_rels/slide{n}.xml.rels", "")
    assert ppt_tool._powerpoint_timeout(many) == 180 + 170 * 2
    huge = tmp / "huge.ppt"
    with open(huge, "wb") as f:
        f.truncate(2_000_000_000)  # 빈 구멍 파일
    assert ppt_tool._powerpoint_timeout(huge) == ppt_tool.POWERPOINT_MAX_TIMEOUT_SECONDS
    assert [ppt_tool._powerpoint_open_timeout(f) for f in (big, huge)] == [60, 160]
    assert "__TIMEOUT__" in ppt_tool._MAC_POWERPOINT_SCRIPT


def main():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        picture = tmp / "pic.png"
        image = Image.new("RGB", (100, 50), (255, 0, 0))
        image.paste((0, 0, 255), (50, 0, 100, 50))
        image.save(picture)
        sample = tmp / "main.pptx"
        make_main(sample, picture)
        can_bake = ppt_tool.get_libreoffice_executable() is not None or ppt_tool.powerpoint_available()
        bake = ppt_tool._convert_to_pdf_for_layout if can_bake else None
        result = pptx_layout.layout_presentation(sample, tmp / "out", bake)
        check_main(result, tmp)
        geom = tmp / "geom.pptx"
        make_geom(geom, picture)
        geom_result = pptx_layout.layout_presentation(geom, tmp / "out_geom", bake)
        check_geom(geom_result)
        groups = tmp / "groups.pptx"
        make_groups(groups, picture)
        check_groups(pptx_layout.layout_presentation(groups, tmp / "out_groups", bake), bake is not None)
        check_sizes(tmp, bake)
        check_font_names()
        check_decoration(tmp)
        check_custom_handles()
        check_progress(sample, tmp)
        check_ranges(tmp)
        check_sigterm_kills_tree(tmp)
        check_big_file(tmp)
        check_effects(tmp)
        check_word_wrap(tmp)
        check_auto_number(tmp)
        check_motion_path(tmp)
        check_video(tmp, picture)
        check_table(tmp, bake)
        check_group_insets(tmp)
        anim = tmp / "anim.pptx"
        make_anim(anim)
        s6, s8 = check_anim(pptx_layout.layout_presentation(anim, tmp / "out_anim_plain"))
        # 굽지 않으면 배경 도형 애니메이션은 잘라 낼 수 없다 — 글 상자(1번째 클릭)만 남는다
        assert [e.get("appear") for e in s6["elements"]] == [1] and s6["steps"] == 2, s6["elements"]
        assert [e.get("appear") for e in s8["elements"]] == [1] and s8["steps"] == 2, s8["elements"]
        if bake:
            s6, s8 = check_anim(pptx_layout.layout_presentation(anim, tmp / "out_anim", bake))
            check_anim_baked(s6)
            check_exit_baked(s8)
            check_baked(result)
            check_geom_baked(geom_result)
            via_command = ppt_tool.layout_presentation(sample, tmp / "out_cmd")
            assert "error" not in via_command and len(via_command["slides"]) == 5
            print("ok (두 번 굽기 포함)")
        else:
            print("ok (skip: LibreOffice·PowerPoint 없음 — 두 번 굽기 안 함)")


if __name__ == "__main__":
    main()
