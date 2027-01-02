import 'dart:convert';

import 'package:flutter/painting.dart';

import '../domain/export_style.dart';
import '../domain/page_element.dart';
import 'page_rich_text.dart';
import 'slide_page_data.dart';
import 'slide_text_layout.dart';

/// 찬양·성경 글 페이지 한 장을 슬라이드 편집 페이지의 글 상자 목록으로 바꾼다.
/// [style] 은 이 페이지에 실제로 쓰이는 스타일(항목 배경·페이지 서식까지 입힌 것)이다.
///
/// 본문·보조·추가 보조는 글 상자 하나에 줄로 담고(보조 줄은 크기·색을 글자 서식으로),
/// 제목은 따로 한 상자다. 상자 자리는 가사 상자(위 0.6인치·높이 5.4인치)에서 상단/중단/하단·미세 조정을
/// 따라 글 높이를 재서 정한다.
/// ponytail: 줄 간격(본문 1.25·보조 1.3)·보조 앞 틈·성경 내어쓰기는 편집 페이지에 없어
/// 렌더러와 픽셀 단위로는 다를 수 있다.
///
/// 성경이 '역본 나란히'면 그 모양([_panelElements])으로 바꾼다. [header] = 그 제목·역본 이름표.
List<PageElement> freePageElements(
  ExportStyle style, {
  required String main,
  String sub = '',
  String extra = '',
  required bool isBible,
  String? title,
  BibleHeader? header,
}) {
  const slideW = SlideTextLayout.slideW;
  const slideH = SlideTextLayout.slideH;
  final data = SlidePageData(
    mainText: main,
    englishText: sub,
    extraText: extra,
    title: title,
    isBible: isBible,
    pageIndex: 0,
    totalPages: 1,
    style: style,
    bibleHeader: header,
  );
  if (SlideTextLayout.isPanel(data)) return _panelElements(data);
  // 넘치면 렌더러처럼 글자만 줄인다.
  final scale = SlideTextLayout.fitScale(data);
  final showSub = style.includeEnglishLyrics && sub.isNotEmpty;
  final showExtra = style.includeExtraLyrics && extra.isNotEmpty;
  final bodySize = (isBible ? style.bibleFontSize : style.fontSize) * scale;
  final align = switch (isBible
      ? style.bibleTextAlign
      : style.lyricsTextAlign) {
    HorizontalPosition.left => TextAlign.left,
    HorizontalPosition.center => TextAlign.center,
    HorizontalPosition.right => TextAlign.right,
  };

  String sizeAttr(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
  Map<String, Object> ops(String text, Color color, double size) => {
    'insert': text,
    'attributes': {'color': colorToHex(color), 'size': sizeAttr(size)},
  };

  final lines = [main, if (showSub) sub, if (showExtra) extra];
  var body = PageTextElement(
    id: PageElement.newId(),
    rect: Rect.zero,
    text: lines.join('\n'),
    fontSize: bodySize,
    color: isBible ? style.bibleTextColor : style.textColor,
    bold: true,
    align: align,
    fontFamily: style.fontFamily,
    rich: lines.length == 1
        ? null
        : jsonEncode([
            {'insert': '$main\n'},
            if (showSub)
              ops(
                sub,
                style.englishTextColor,
                style.subFontSizeFor(isBible: isBible) * scale,
              ),
            if (showSub) {'insert': '\n'},
            if (showExtra)
              ops(
                extra,
                style.extraTextColor,
                style.extraFontSizeFor(isBible: isBible) * scale,
              ),
            if (showExtra) {'insert': '\n'},
          ]),
  );

  final boxW = SlideTextLayout.boxW(isBible);
  final textH = measurePageText(body, 1, boxW * 72) / 72;
  final boxTop =
      SlideTextLayout.lyricsBoxT +
      clampTextOffsetY(isBible ? style.bibleTextOffsetY : style.textOffsetY);
  final free = (SlideTextLayout.lyricsBoxH - textH).clamp(0.0, double.infinity);
  final top =
      boxTop +
      free *
          switch (isBible ? style.bibleTextPosition : style.textPosition) {
            VerticalTextPosition.top => 0.0,
            VerticalTextPosition.middle => 0.5,
            VerticalTextPosition.bottom => 1.0,
          };
  body = body.copyWith(
    rect: PageElement.clampRect(
      Rect.fromLTWH(
        SlideTextLayout.boxL(isBible) / slideW,
        top / slideH,
        boxW / slideW,
        textH / slideH,
      ),
    ),
  );

  final showTitle = isBible ? style.showBibleTitle : style.showSongTitle;
  return [
    body,
    if (showTitle && title != null && title.isNotEmpty)
      _titleBox(style, title, isBible),
  ];
}

// slide_render_view.dart 의 제목 상자 상수와 같다(비공개라 옮겨 적었다).
const _titleBoxH = 0.55;
const _titlePad = 0.2;

PageTextElement _titleBox(ExportStyle style, String title, bool isBible) {
  const slideW = SlideTextLayout.slideW;
  const slideH = SlideTextLayout.slideH;
  final h = isBible
      ? style.bibleTitleHorizontalPosition
      : style.titleHorizontalPosition;
  final v = isBible
      ? style.bibleTitleVerticalPosition
      : style.titleVerticalPosition;
  final (left, width, align) = switch (h) {
    HorizontalPosition.left => (
      _titlePad,
      slideW - _titlePad * 2,
      TextAlign.left,
    ),
    HorizontalPosition.center => ((slideW - 10.0) / 2, 10.0, TextAlign.center),
    HorizontalPosition.right => (
      _titlePad,
      slideW - _titlePad * 2,
      TextAlign.right,
    ),
  };
  final top =
      switch (v) {
        VerticalTextPosition.top => _titlePad,
        VerticalTextPosition.middle => (slideH - _titleBoxH) / 2,
        VerticalTextPosition.bottom => slideH - _titlePad - _titleBoxH,
      } +
      clampTextOffsetY(isBible ? style.bibleTitleOffsetY : style.titleOffsetY);
  return PageTextElement(
    id: PageElement.newId(),
    rect: PageElement.clampRect(
      Rect.fromLTWH(
        left / slideW,
        top / slideH,
        width / slideW,
        _titleBoxH / slideH,
      ),
    ),
    text: title,
    fontSize: isBible ? style.bibleTitleFontSize : style.titleFontSize,
    color: isBible ? style.bibleTitleTextColor : style.titleTextColor,
    align: align,
    fontFamily: style.fontFamily,
  );
}

/// 성경 '역본 나란히' 페이지: 제목 글 상자 + 구분선 + 역본마다 이름표 글 상자·절 표(번호 | 본문).
/// 절을 표로 두면 내어쓰기와 절 사이 틈이 화면 그대로이고, 본문을 고쳐 줄이 늘면 아래 절이 밀린다.
List<PageElement> _panelElements(SlidePageData data) {
  final style = data.style;
  const side = SlideTextLayout.panelSide * 72;
  const bodyW = SlideTextLayout.panelBodyW * 72;
  // 줄바꿈은 아래에서 정해 두므로, 재는 오차로 한 번 더 감기지 않게 오른쪽만 조금 넓힌다.
  const slack = 4.0;
  // 자리는 pt(960 x 540)로 계산한다.
  Rect rect(double l, double t, double w, double h) => PageElement.clampRect(
    Rect.fromLTWH(
      l / (SlideTextLayout.slideW * 72),
      t / (SlideTextLayout.slideH * 72),
      w / (SlideTextLayout.slideW * 72),
      h / (SlideTextLayout.slideH * 72),
    ),
  );
  // 편집 페이지 글자 색엔 투명도가 없어 배경 색에 섞는다(PPTX 와 같다).
  Color solid(Color c) => Color.alphaBlend(c, style.backgroundColor);

  final elements = <PageElement>[];
  final title = data.bibleHeader?.title ?? data.title ?? '';
  if (title.isNotEmpty) {
    final painter = TextPainter(
      text: TextSpan(
        text: title,
        style: TextStyle(
          fontFamily: style.fontFamily,
          fontSize: style.biblePanelTitleFontSize,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final fit = painter.width > bodyW ? bodyW / painter.width : 1.0;
    painter.dispose();
    elements.add(
      PageTextElement(
        id: PageElement.newId(),
        rect: rect(
          side,
          SlideTextLayout.panelTitleTop * 72,
          bodyW + slack,
          SlideTextLayout.panelTitleHeight(style) * 72,
        ),
        text: title,
        fontSize: style.biblePanelTitleFontSize * fit,
        color: solid(style.effectiveBiblePanelTitleColor),
        align: TextAlign.left,
        fontFamily: style.fontFamily,
        valign: PageVAlign.middle,
      ),
    );
  }
  elements.add(
    PageShapeElement(
      id: PageElement.newId(),
      rect: rect(
        side,
        SlideTextLayout.panelRuleYFor(style) * 72 - 0.5,
        bodyW,
        1,
      ),
      kind: PageShapeKind.rect,
      fill: style.bibleTextColor.withValues(alpha: 1),
      fillAlpha: style.bibleTextColor.a * 0.25,
    ),
  );

  final scale = SlideTextLayout.fitScale(data);
  final body = style.bibleFontSize * scale;
  var y = SlideTextLayout.panelBodyTopFor(style) * 72;
  for (final (b, block) in SlideTextLayout.panelBlocks(
    data,
    fontScale: scale,
  ).indexed) {
    if (b > 0) y += body * SlideTextLayout.panelBlockGap;
    if (block.label.isNotEmpty) {
      final label = PageTextElement(
        id: PageElement.newId(),
        rect: Rect.zero,
        text: block.label,
        fontSize: block.labelStyle.fontSize!,
        color: solid(block.labelStyle.color!),
        bold: true,
        align: TextAlign.left,
        fontFamily: style.fontFamily,
        rich: encodePageRich([
          PageRichLine([
            (text: block.label, attrs: const {}),
          ], height: block.labelStyle.height),
        ]),
      );
      final h = measurePageText(label, 1, bodyW);
      elements.add(label.copyWith(rect: rect(side, y, bodyW, h)));
      y += h + body * SlideTextLayout.panelLabelGap;
    }

    final size = block.text.fontSize!;
    final verseW = bodyW - block.numberW;
    PageShapeElement cell(
      String text,
      TextStyle look,
      double gap, [
      Map<String, Object> attrs = const {},
    ]) => PageShapeElement(
      id: '',
      rect: const Rect.fromLTWH(0, 0, 1, 1),
      kind: PageShapeKind.rect,
      fill: null,
      inset: EdgeInsets.only(top: gap),
      text: text,
      // 번호 칸도 본문 크기를 기본으로 둬야 줄 높이·기준선이 본문과 맞는다(번호 크기는 글자 서식).
      fontSize: size,
      color: solid(look.color!),
      align: TextAlign.left,
      fontFamily: style.fontFamily,
      valign: PageVAlign.top,
      rich: encodePageRich([
        for (final line in text.split('\n'))
          PageRichLine([
            if (line.isNotEmpty) (text: line, attrs: attrs),
          ], height: block.text.height),
      ]),
    );

    final cells = <PageTableCell>[];
    final rows = <double>[];
    for (final (r, (number, verse)) in block.lines.indexed) {
      final gap = SlideTextLayout.panelGapBefore(r, number)
          ? block.verseGap
          : 0.0;
      final text = cell(_wrapWords(verse, block.text, verseW), block.text, gap);
      cells
        ..add((
          r: r,
          c: 0,
          rs: 1,
          cs: 1,
          box: cell(number, block.number, gap, {
            'size': block.number.fontSize!.toStringAsFixed(1),
          }),
        ))
        ..add((r: r, c: 1, rs: 1, cs: 1, box: text));
      rows.add(gap + measurePageText(text, 1, verseW + slack));
    }
    final height = rows.fold(0.0, (a, h) => a + h);
    elements.add(
      PageTableElement(
        id: PageElement.newId(),
        rect: rect(side, y, bodyW + slack, height),
        cols: [block.numberW, verseW + slack],
        rows: rows,
        cells: cells,
      ),
    );
    y += height;
  }
  return elements;
}

/// 화면과 같은 자리에서 진짜 줄바꿈으로 나눈다. 편집 페이지는 한글을 음절 사이에서 끊으므로
/// 그냥 두면 낱말이 갈라진다(PPT 가져오기 `_keep_words` 와 같은 방식).
String _wrapWords(String text, TextStyle style, double width) {
  final kept = SlideTextLayout.keepWords(text);
  final painter = TextPainter(
    text: TextSpan(text: kept, style: style),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: width);
  final lines = <String>[];
  for (var at = 0; at < kept.length;) {
    final end = painter.getLineBoundary(TextPosition(offset: at)).end;
    if (end <= at) {
      lines.add(kept.substring(at));
      break;
    }
    lines.add(kept.substring(at, end));
    at = end;
  }
  painter.dispose();
  return lines.map((l) => l.replaceAll('\u2060', '').trimRight()).join('\n');
}
