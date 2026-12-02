"""성경 '역본 나란히' 레이아웃 self-check: python3 python/test_export_bible_panel.py

LibreOffice 없이 도는 XML 단위 테스트. bible_layout == "panel" 이면 제목·구분선·이름표·
강조색 절 번호(마침표 없음)·내어쓴 본문이 글 상자로 나오는지, classic 은 예전 그대로인지 본다.
"""
import copy
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from pptx.dml.color import RGBColor
from pptx.oxml.ns import qn
from pptx.util import Pt

_WHITE = RGBColor(0xFF, 0xFF, 0xFF)

from test_export_extra import _STYLE, _failures, check, export

_PANEL = {**_STYLE, "bible_layout": "panel", "bible_accent_color": "#D9C27A",
          "background_color": "#000000", "bible_sub_version": "ESV"}

_ITEM = {
    "type": "bible",
    "title": "새번역 이사야 19:1-2",
    "display_title": "이사야 19장 1~2절",
    "version_label": "새번역",
    "sub_label": "ESV",
    "extra_label": "",
    "lyrics": "1. 이집트를 두고 하신 엄한 경고의 말씀이다.\n2. 내가 이집트 사람들을 부추겨서",
    "english_lyrics": "1. An oracle concerning Egypt.\n2. And I will stir up",
    "extra_lyrics": "",
}


def color(run):
    return str(run.font.color.rgb)


def test_panel():
    prs = export([_ITEM], _PANEL)
    check("한 장", len(prs.slides), 1)
    shapes = list(prs.slides[0].shapes)
    texts = [s for s in shapes if s.has_text_frame]
    check("글 상자 둘(제목·본문) + 선 하나", (len(texts), len(shapes)), (2, 3))
    title, body = texts
    check("제목", title.text_frame.text, "이사야 19장 1~2절")
    check("제목 크기 = 본문 × 1.4", title.text_frame.paragraphs[0].runs[0].font.size, Pt(42))
    rule = [s for s in shapes if not s.has_text_frame][0]
    # 흰 글자 25% 를 검정 배경에 섞음 = 0x40
    check("구분선 색", str(rule.line.color.rgb), "404040")
    paras = body.text_frame.paragraphs
    check("문단 순서", [p.text for p in paras], [
        "새번역",
        "1\t이집트를 두고 하신 엄한 경고의 말씀이다.",
        "2\t내가 이집트 사람들을 부추겨서",
        "ESV",
        "1\tAn oracle concerning Egypt.",
        "2\tAnd I will stir up",
    ])
    label = paras[0].runs[0]
    check("이름표 크기·강조색", (label.font.size, color(label)), (Pt(18), "D9C27A"))
    number, verse = paras[1].runs
    check("번호 강조색 ×0.75", (color(number), number.font.size), ("D9C27A", Pt(22.5)))
    check("본문 색", color(verse), "FFFFFF")
    ppr = paras[1]._p.pPr
    check("내어쓰기 1.7em", (int(ppr.get("marL")), int(ppr.get("indent"))), (Pt(51), -Pt(51)))
    check("ESV 블록 앞 틈 = 본문 × 0.8", paras[3].space_before, Pt(24))
    check("절 사이 틈 = 블록 글자 × 0.4 (첫 절 없음)",
          [p.space_before for p in paras], [None, None, Pt(12), Pt(24), None, Pt(9.6)])
    check("굵기: 제목·번호·본문 보통, 이름표 굵게",
          [title.text_frame.paragraphs[0].runs[0].font.bold, number.font.bold, verse.font.bold,
           paras[4].runs[1].font.bold, label.font.bold, paras[3].runs[0].font.bold],
          [False, False, False, False, True, True])
    sub_verse = paras[4].runs[1]
    check("보조 크기 = 비율, 색 72%", (sub_verse.font.size, color(sub_verse)), (Pt(24), "B8B8B8"))


def test_panel_without_labels_or_sub():
    item = {**_ITEM, "version_label": "", "sub_label": "", "english_lyrics": ""}
    prs = export([item], _PANEL)
    body = [s for s in prs.slides[0].shapes if s.has_text_frame][1]
    check("이름표 없고 보조 없으면 절만",
          [p.text for p in body.text_frame.paragraphs],
          ["1\t이집트를 두고 하신 엄한 경고의 말씀이다.", "2\t내가 이집트 사람들을 부추겨서"])
    wrapped = export([{**item, "lyrics": "1. 첫 절\n이어진 줄\n2. 둘째 절",
                       "page_styles": [{"bible_font_size": 40}]}], _PANEL)
    body = [s for s in wrapped.slides[0].shapes if s.has_text_frame][1]
    check("이어진 줄엔 틈 없음, 페이지 서식 크기 기준",
          [p.space_before for p in body.text_frame.paragraphs], [None, None, Pt(16)])
    # panel 본문은 splitlines 로 줄을 먼저 나눠 a:br 이 안 생기지만, 도우미가 굵기를 a:br 까지 넘기는지 본다.
    from pptx import Presentation
    from ppt_tool import _add_text_run
    para = Presentation().slides.add_slide(Presentation().slide_layouts[6]).shapes.add_textbox(
        0, 0, 100, 100).text_frame.paragraphs[0]
    _add_text_run(para, "a\nb", Pt(30), _WHITE, bold=False)
    check("줄바꿈 a:br 도 보통", [br.find(qn("a:rPr")).get("b") for br in para._p.findall(qn("a:br"))], ["0"])
    spaced = export([item], {**_PANEL, "bible_line_spacing": 1.5})
    body = [s for s in spaced.slides[0].shapes if s.has_text_frame][1]
    check("줄 간격", body.text_frame.paragraphs[0].line_spacing, 1.5)


def test_panel_title_size():
    from pptx.util import Inches

    def parts(size):
        shapes = list(export([_ITEM], {**_PANEL, "bible_panel_title_font_size": size}).slides[0].shapes)
        title, body = [s for s in shapes if s.has_text_frame]
        rule = [s for s in shapes if not s.has_text_frame][0]
        return title, body, rule

    title, body, rule = parts(36)
    check("제목 크기 따로", title.text_frame.paragraphs[0].runs[0].font.size, Pt(36))
    check("작은 제목은 배치 그대로", (title.height, rule.begin_y, body.top),
          (Inches(0.8), Inches(1.35), Inches(1.6)))
    title, body, rule = parts(72)  # 72 × 1.25 = 90pt = 1.25in → 0.45in 아래로
    check("큰 제목 크기", title.text_frame.paragraphs[0].runs[0].font.size, Pt(72))
    check("큰 제목은 상자·구분선·본문을 민다", (title.height, rule.begin_y, body.top),
          (Inches(1.25), Inches(1.8), Inches(2.05)))
    check("본문 끝은 7.1in 그대로(EMU 반올림 1 허용)",
          abs(body.top + body.height - Inches(7.1)) <= 1, True)


def test_panel_title_color():
    def title_run(extra):
        shapes = list(export([_ITEM], {**_PANEL, **extra}).slides[0].shapes)
        return [s for s in shapes if s.has_text_frame][0].text_frame.paragraphs[0].runs[0]

    check("제목 색 없으면 본문 색", color(title_run({"bible_text_color": "#AABBCC"})), "AABBCC")
    check("제목 색 따로", color(title_run({"bible_panel_title_text_color": "#FF8800"})), "FF8800")


def test_panel_block_colors():
    item = {**_ITEM, "extra_label": "KJV", "extra_lyrics": "1. The burden of Egypt."}

    def verse_colors(extra):
        body = [s for s in export([item], {**_PANEL, **extra}).slides[0].shapes if s.has_text_frame][1]
        return [color(p.runs[1]) for p in body.text_frame.paragraphs if len(p.runs) == 2]

    check("보조·추가 색 없으면 72%", verse_colors({}), ["FFFFFF", "FFFFFF", "B8B8B8", "B8B8B8", "B8B8B8"])
    check("보조·추가 색 따로", verse_colors({"bible_panel_sub_text_color": "#FF8800",
                                       "bible_panel_extra_text_color": "#00AA00"}),
          ["FFFFFF", "FFFFFF", "FF8800", "FF8800", "00AA00"])


def test_classic_untouched():
    item = copy.deepcopy(_ITEM)
    prs = export([item], {**_STYLE, "bible_layout": "classic"})
    shapes = list(prs.slides[0].shapes)
    check("classic 은 글 상자 하나", len(shapes), 1)
    check("classic 은 번호 그대로", shapes[0].text_frame.paragraphs[0].text,
          "1. 이집트를 두고 하신 엄한 경고의 말씀이다.")


if __name__ == "__main__":
    test_panel()
    test_panel_without_labels_or_sub()
    test_panel_title_size()
    test_panel_title_color()
    test_panel_block_colors()
    test_classic_untouched()
    if _failures:
        print(f"\n{len(_failures)}개 실패")
        sys.exit(1)
    print("\n모두 통과")
