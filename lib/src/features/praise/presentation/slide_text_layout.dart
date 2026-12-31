import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/export_style.dart';
import 'slide_page_data.dart';

/// 가사 상자(본문 → 보조 → 추가 보조)의 글자 배치. 미리보기 렌더러와 넘침 측정이 같이 쓴다 —
/// 둘이 다르면 미리보기는 들어가는데 경고가 뜨거나 그 반대가 된다.
///
/// 좌표는 슬라이드 기준(13.333 x 7.5 인치, 높이 540pt)이고 [fontScale] 은 pt → 화면 px 배율.
class SlideTextLayout {
  SlideTextLayout._();

  static const double slideW = 13.333;
  static const double slideH = 7.5;
  static const double lyricsBoxT = 0.6;
  static const double lyricsBoxH = 5.4;
  static const double lyricsBoxW = slideW * 0.9;
  static const double lyricsBoxL = (slideW - lyricsBoxW) / 2;

  /// 성경은 줄이 길어 좌우를 더 쓴다(96%). 발표 창 두 곳·PPTX 도 같은 비율이다.
  static const double bibleBoxW = slideW * 0.96;
  static double boxW(bool isBible) => isBible ? bibleBoxW : lyricsBoxW;
  static double boxL(bool isBible) => (slideW - boxW(isBible)) / 2;

  static const double _mainHeight = 1.25;
  static const double _subHeight = 1.3;

  /// 가사 상자 글자. [originalOnly] 면 보조·추가 보조를 투명하게 그린다 — 자리는 그대로라
  /// 원본 위치가 관객 화면과 같다(발표 보기의 영역 확대·포인터 좌표가 어긋나지 않게).
  static TextSpan bodySpan(
    SlidePageData data, {
    double fontScale = 1,
    bool originalOnly = false,
  }) {
    final style = data.style;
    final isBible = data.isBible;
    final bodyFontSize = isBible ? style.bibleFontSize : style.fontSize;
    final bodyColor = isBible ? style.bibleTextColor : style.textColor;
    Color hideable(Color color) => originalOnly ? Colors.transparent : color;
    // 성경 낱말 보호는 [_splitNum] 이 하므로 찬양만 여기서 감싼다.
    final spacing = _lineSpacing(data);
    String words(String s) => isBible ? s : keepWords(s);
    TextStyle textStyle(Color color, double size, double height) => TextStyle(
      color: color,
      fontSize: size * fontScale,
      fontFamily: style.fontFamily,
      fontWeight: FontWeight.w700,
      height: height,
    );

    return TextSpan(
      children: [
        TextSpan(
          text: words(data.mainText),
          style: textStyle(bodyColor, bodyFontSize, _mainHeight * spacing),
        ),
        if (showsSub(data))
          TextSpan(
            text: '\n${words(data.englishText)}',
            style: textStyle(
              hideable(style.englishTextColor),
              style.subFontSizeFor(isBible: isBible),
              _subHeight * spacing,
            ),
          ),
        if (showsExtra(data))
          TextSpan(
            text: '\n${words(data.extraText)}',
            style: textStyle(
              hideable(style.extraTextColor),
              style.extraFontSizeFor(isBible: isBible),
              _subHeight * spacing,
            ),
          ),
      ],
    );
  }

  /// 줄 간격 배율. 찬양과 성경이 따로다.
  static double _lineSpacing(SlidePageData data) =>
      data.isBible ? data.style.bibleLineSpacing : data.style.songLineSpacing;

  /// [bodySpan] 을 언어 블록(원본 → 보조 → 추가 보조)마다 나눈 것. 앞의 '\n' 은 뺀다.
  static List<TextSpan> _songBlocks(
    SlidePageData data,
    double fontScale,
    bool originalOnly,
  ) {
    final spans = bodySpan(
      data,
      fontScale: fontScale,
      originalOnly: originalOnly,
    ).children!.cast<TextSpan>();
    return [
      spans.first,
      for (final s in spans.skip(1))
        TextSpan(text: s.text!.substring(1), style: s.style),
    ];
  }

  /// 찬양 본문: 언어 블록을 쌓고 사이에 발표 창과 같은 틈을 둔다.
  static Widget songBody(
    SlidePageData data, {
    double fontScale = 1,
    bool originalOnly = false,
  }) {
    final gap = data.style.fontSize * fontScale * _blockGap(data);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, span) in _songBlocks(
          data,
          fontScale,
          originalOnly,
        ).indexed) ...[
          if (i > 0) SizedBox(height: gap),
          RichText(textAlign: textAlign(data), text: span),
        ],
      ],
    );
  }

  /// 성경만: 절 번호 밑으로 줄이 감기는 내어쓰기(PPTX 와 같은 1.7em). 찬양은 [bodySpan] 그대로.
  /// 줄마다 첫 공백 앞(절 번호)을 따로 두고 나머지를 번호 폭만큼 들여 그린다.
  static List<(String, TextStyle, double)> _bibleBlocks(
    SlidePageData data,
    double fontScale,
    bool originalOnly,
  ) {
    final span = bodySpan(
      data,
      fontScale: fontScale,
      originalOnly: originalOnly,
    );
    final blocks = <(String, TextStyle, double)>[];
    for (final c in span.children!.cast<TextSpan>()) {
      final style = c.style!;
      final text = blocks.isEmpty
          ? c.text!
          : c.text!.substring(1); // 앞의 '\n' 뺀다
      blocks.add((text, style, style.fontSize! * 1.7));
    }
    return blocks;
  }

  static (String, String) _splitNum(String line) {
    final i = line.indexOf(' ');
    return i < 0
        ? ('', keepWords(line))
        : (line.substring(0, i), keepWords(line.substring(i + 1)));
  }

  /// 한글은 음절마다 줄이 나뉠 수 있어, 한글 음절 사이·한글과 ASCII 숫자·영문 사이('3천명', 'Jesus께서')에
  /// word joiner 를 넣어 낱말째 다음 줄로 보낸다. 영문끼리는 원래 안 나뉘므로 안 넣는다.
  /// 그 밖의 글자 옆엔 넣지 않는다 — 이모지 서로게이트 쌍·결합 문자·NFD 자모 사이에 끼면 글자가 깨진다.
  @visibleForTesting
  static String keepWords(String s) => s.replaceAllMapped(
    RegExp(r'(?<=[가-힣])(?=[가-힣0-9A-Za-z])|(?<=[0-9A-Za-z])(?=[가-힣])'),
    (_) => '\u2060',
  );

  static Widget bibleBody(
    SlidePageData data, {
    double fontScale = 1,
    bool originalOnly = false,
  }) {
    final align = textAlign(data);
    final blocks = _bibleBlocks(data, fontScale, originalOnly);
    final bodySize = data.style.bibleFontSize * fontScale;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var b = 0; b < blocks.length; b++) ...[
          if (b > 0) SizedBox(height: bodySize * _blockGap(data)),
          for (final line in blocks[b].$1.split('\n'))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: blocks[b].$3,
                  child: Text(
                    _splitNum(line).$1,
                    style: blocks[b].$2,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
                ),
                Expanded(
                  child: Text(
                    _splitNum(line).$2,
                    style: blocks[b].$2,
                    textAlign: align,
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }

  // ── 성경 '역본 나란히'(BibleLayout.panel) ── 인치. PPTX(`ppt_tool.py` `_PANEL_*`)와 같은 값.
  static const double panelSide = 0.6;
  static const double panelTitleTop = 0.45;
  static const double panelTitleH = 0.8;
  static const double panelRuleY = 1.35;
  static const double panelBodyTop = 1.6;
  static const double panelBodyBottom = 7.1;
  static const double panelBodyW = slideW - panelSide * 2;

  /// 제목 상자 높이(인치). 제목이 커지면 상자가 자라고 구분선·본문 시작이 그만큼 내려간다(본문 아래는 고정).
  static double panelTitleHeight(ExportStyle style) =>
      math.max(panelTitleH, style.biblePanelTitleFontSize * 1.25 / 72);

  static double panelRuleYFor(ExportStyle style) =>
      panelRuleY + (panelTitleHeight(style) - panelTitleH);

  static double panelBodyTopFor(ExportStyle style) =>
      panelBodyTop + (panelTitleHeight(style) - panelTitleH);

  static bool isPanel(SlidePageData data) =>
      data.isBible && data.style.bibleLayout == BibleLayout.panel;

  /// 절 줄 `1. 본문` → ('1', '본문'). 번호 꼴이 아니면 번호 없이 줄 전체(PPTX 와 같은 규칙).
  static final _verseLine = RegExp(r'^(\d+)\.\s*(.*)$');

  @visibleForTesting
  static (String, String) panelVerse(String line) {
    final m = _verseLine.firstMatch(line.trim());
    return m == null ? ('', line.trim()) : (m.group(1)!, m.group(2)!);
  }

  /// 역본 블록(본문 → 보조 → 추가): 이름표('' = 없음)·절 줄·글자·번호·이름표 스타일·번호 칸 폭.
  /// 글이 빈 블록은 뺀다. [fontScale] 은 이름표·번호·틈까지 같이 줄인다(제목·구분선은 안 탐).
  @visibleForTesting
  static List<
    ({
      String label,
      List<(String, String)> lines,
      TextStyle text,
      TextStyle number,
      TextStyle labelStyle,
      double numberW,
      double verseGap,
    })
  >
  panelBlocks(
    SlidePageData data, {
    double fontScale = 1,
    bool originalOnly = false,
  }) {
    final style = data.style;
    final header = data.bibleHeader;
    final body = style.bibleFontSize;
    final spacing = style.bibleLineSpacing;
    final sources = [
      (
        header?.label ?? '',
        data.mainText,
        body,
        style.bibleTextColor,
        _mainHeight,
        false,
      ),
      if (showsSub(data))
        (
          header?.subLabel ?? '',
          data.englishText,
          style.subFontSizeFor(isBible: true),
          style.effectiveBiblePanelSubColor,
          _subHeight,
          true,
        ),
      if (showsExtra(data))
        (
          header?.extraLabel ?? '',
          data.extraText,
          style.extraFontSizeFor(isBible: true),
          style.effectiveBiblePanelExtraColor,
          _subHeight,
          true,
        ),
    ];
    TextStyle ts(Color color, double size, double? height, FontWeight w) =>
        TextStyle(
          color: color,
          fontSize: size * fontScale,
          fontFamily: style.fontFamily,
          fontWeight: w,
          height: height,
        );
    return [
      for (final (label, text, size, color, height, hideable) in sources)
        if (text.trim().isNotEmpty)
          () {
            Color c(Color v) =>
                originalOnly && hideable ? Colors.transparent : v;
            return (
              label: label,
              lines: [
                for (final line in text.split('\n'))
                  if (line.trim().isNotEmpty) panelVerse(line),
              ],
              text: ts(c(color), size, height * spacing, FontWeight.w400),
              number: ts(
                c(style.bibleAccentColor),
                size * 0.75,
                height * spacing,
                FontWeight.w400,
              ),
              labelStyle: ts(
                c(style.bibleAccentColor),
                body * 0.6,
                _mainHeight,
                FontWeight.w600,
              ),
              numberW: size * 1.7 * fontScale,
              verseGap: size * _panelVerseGap * fontScale,
            );
          }(),
    ];
  }

  /// '역본 나란히' 본문 영역(이름표·번호·내어쓴 본문). 폭은 [panelBodyW], 위에서부터 쌓는다.
  static Widget panelBody(
    SlidePageData data, {
    double fontScale = 1,
    bool originalOnly = false,
  }) {
    final blocks = panelBlocks(
      data,
      fontScale: fontScale,
      originalOnly: originalOnly,
    );
    final body = data.style.bibleFontSize * fontScale;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var b = 0; b < blocks.length; b++) ...[
          if (b > 0) SizedBox(height: body * _panelBlockGap),
          if (blocks[b].label.isNotEmpty) ...[
            Text(blocks[b].label, style: blocks[b].labelStyle, softWrap: false),
            SizedBox(height: body * _panelLabelGap),
          ],
          for (final (i, (number, verse)) in blocks[b].lines.indexed) ...[
            if (_gapBefore(i, number)) SizedBox(height: blocks[b].verseGap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: blocks[b].numberW,
                  child: Text(
                    number,
                    style: blocks[b].number,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
                ),
                Expanded(
                  child: Text(
                    keepWords(verse),
                    style: blocks[b].text,
                    textAlign: TextAlign.left,
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  static const double _panelBlockGap = 0.8;
  static const double _panelLabelGap = 0.3;

  /// 한 블록 안 절 사이 틈 = 블록 글자 크기 × 이 값(PPTX space_before 와 같은 값).
  static const double _panelVerseGap = 0.4;

  /// 둘째 절부터, 번호 있는 줄 앞에만 틈을 둔다(이어진 줄·첫 절 앞은 없음).
  static bool _gapBefore(int index, String number) =>
      index > 0 && number.isNotEmpty;

  /// '역본 나란히' 본문 영역 높이 대비 글자 높이.
  static double _panelHeightRatio(SlidePageData data, double scale) {
    final blocks = panelBlocks(data, fontScale: scale);
    if (blocks.isEmpty) return 0;
    final body = data.style.bibleFontSize * scale;
    double measure(String text, TextStyle style, double maxWidth) {
      final p = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: maxWidth);
      final h = p.height;
      p.dispose();
      return h;
    }

    var height = (blocks.length - 1) * body * _panelBlockGap;
    for (final b in blocks) {
      if (b.label.isNotEmpty) {
        height +=
            measure(b.label, b.labelStyle, double.infinity) +
            body * _panelLabelGap;
      }
      for (final (i, (number, verse)) in b.lines.indexed) {
        if (_gapBefore(i, number)) height += b.verseGap;
        height += measure(
          keepWords(verse),
          b.text,
          panelBodyW * 72 - b.numberW,
        );
      }
    }
    return height / ((panelBodyBottom - panelBodyTopFor(data.style)) * 72);
  }

  // ── 미리보기에서 바로 고치기(SlideInlineEditor) ──

  /// 본문 상자(인치). 렌더러가 글을 놓는 자리와 같다.
  static Rect bodyBox(SlidePageData data) {
    final style = data.style;
    if (isPanel(data)) {
      return Rect.fromLTRB(
        panelSide,
        panelBodyTopFor(style),
        panelSide + panelBodyW,
        panelBodyBottom,
      );
    }
    return Rect.fromLTWH(
      boxL(data.isBible),
      lyricsBoxT +
          clampTextOffsetY(
            data.isBible ? style.bibleTextOffsetY : style.textOffsetY,
          ),
      boxW(data.isBible),
      lyricsBoxH,
    );
  }

  static Alignment bodyAlignment(SlidePageData data) => isPanel(data)
      ? Alignment.topLeft
      : switch (data.isBible
            ? data.style.bibleTextPosition
            : data.style.textPosition) {
          VerticalTextPosition.top => Alignment.topCenter,
          VerticalTextPosition.middle => Alignment.center,
          VerticalTextPosition.bottom => Alignment.bottomCenter,
        };

  /// 보이는 언어 블록(본문 → 보조 → 추가 보조)의 글자 모양. 본문은 비어 있어도 있다.
  static List<TextStyle> editStyles(SlidePageData data, double fontScale) {
    final probe = data.withText('가', data.englishText, data.extraText);
    return isPanel(data)
        ? [for (final b in panelBlocks(probe, fontScale: fontScale)) b.text]
        : [
            for (final s in bodySpan(probe, fontScale: fontScale).children!)
              s.style!,
          ];
  }

  /// 언어 블록 사이 틈(px).
  static double editGap(SlidePageData data, double fontScale) =>
      (data.isBible ? data.style.bibleFontSize : data.style.fontSize) *
      fontScale *
      (isPanel(data) ? _panelBlockGap : _blockGap(data));

  static bool showsSub(SlidePageData data) =>
      data.style.includeEnglishLyrics && data.englishText.isNotEmpty;

  static bool showsExtra(SlidePageData data) =>
      data.style.includeExtraLyrics && data.extraText.isNotEmpty;

  static TextAlign textAlign(SlidePageData data) => switch (data.isBible
      ? data.style.bibleTextAlign
      : data.style.lyricsTextAlign) {
    HorizontalPosition.left => TextAlign.left,
    HorizontalPosition.center => TextAlign.center,
    HorizontalPosition.right => TextAlign.right,
  };

  /// 가사 상자 높이 대비 글자 높이(1.0 초과 = 넘침). PPT 이미지·글자 없는 페이지는 0.
  /// 발표 창(HTML·GDI)·PPTX 의 실제 줄바꿈과 조금 다를 수 있어 화면엔 "약" 으로 낸다.
  static double overflowRatio(SlidePageData data) => _heightRatio(data, 1);

  /// 글자 크기를 [scale] 배로 했을 때 가사 상자 높이 대비 글자 높이.
  static double _heightRatio(SlidePageData data, double scale) {
    if (data.imagePath != null) return 0;
    if (isPanel(data)) return _panelHeightRatio(data, scale);
    if (data.mainText.isEmpty && !showsSub(data) && !showsExtra(data)) {
      return 0;
    }
    var textHeight = 0.0;
    if (data.isBible) {
      for (final b in _bibleBlocks(data, scale, false)) {
        for (final line in b.$1.split('\n')) {
          final p = TextPainter(
            text: TextSpan(text: _splitNum(line).$2, style: b.$2),
            textAlign: textAlign(data),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: boxW(true) * 72 - b.$3);
          textHeight += p.height;
          p.dispose();
        }
      }
    } else {
      for (final span in _songBlocks(data, scale, false)) {
        final p = TextPainter(
          text: span,
          textAlign: textAlign(data),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: boxW(false) * 72);
        textHeight += p.height;
        p.dispose();
      }
    }
    final blocks = (showsSub(data) ? 1 : 0) + (showsExtra(data) ? 1 : 0);
    final bodyFontSize = data.isBible
        ? data.style.bibleFontSize
        : data.style.fontSize;
    final height = textHeight + blocks * bodyFontSize * scale * _blockGap(data);
    return height / (lyricsBoxH * 72);
  }

  /// 넘치는 페이지를 상자에 넣을 글자 배율(넘치지 않으면 1). 상자째 줄이면 폭까지 줄어
  /// 좌우가 비므로(성경 두 역본에서 폭 60% 쯤) 글자만 줄여 상자 폭으로 다시 감는다.
  /// macOS 발표 창도 같은 방식(글자 줄이기)이다.
  static double fitScale(SlidePageData data) {
    if (cachedOverflowRatio(data) <= 1) return 1;
    final key = (_cacheKey(data), 'fit');
    if (_overflowCache.length > 2000) _overflowCache.clear();
    return _overflowCache[key] ??= () {
      var scale = 1.0;
      for (var i = 0; i < 60 && _heightRatio(data, scale) > 1; i++) {
        scale *= 0.97;
      }
      return scale;
    }();
  }

  /// 보조 블록 앞 틈 = 본문 글자 크기 × 이 값(발표 창·PPTX 와 같다). 성경은 고정, 찬양은 리본 '언어 간격'.
  static double _blockGap(SlidePageData data) =>
      data.isBible ? 0.4 : data.style.songBlockGap;

  static final Map<Record, double> _overflowCache = {};

  /// [overflowRatio] 를 페이지 글자·스타일로 기억해 둔다(썸네일 수백 장을 다시 재지 않게).
  static double cachedOverflowRatio(SlidePageData data) {
    if (data.imagePath != null) return 0;
    final key = _cacheKey(data);
    if (_overflowCache.length > 2000) _overflowCache.clear();
    return _overflowCache[key] ??= overflowRatio(data);
  }

  static Record _cacheKey(SlidePageData data) {
    final style = data.style;
    // 값 묶음(record)을 키로 — 긴 문자열을 새로 만들지 않고, 해시가 겹쳐도 값 비교로 가린다.
    return (
      data.isBible,
      data.mainText,
      data.englishText,
      data.extraText,
      style.fontFamily,
      style.fontSize,
      style.bibleFontSize,
      style.subFontSizeFor(isBible: data.isBible),
      style.extraFontSizeFor(isBible: data.isBible),
      style.includeEnglishLyrics,
      style.includeExtraLyrics,
      _lineSpacing(data),
      _blockGap(data),
      // '역본 나란히'만 이름표·제목 크기가 본문 높이를 바꾼다.
      isPanel(data),
      isPanel(data) ? data.bibleHeader : null,
      isPanel(data) ? style.biblePanelTitleFontSize : null,
    );
  }

  /// 넘침으로 볼 비율. 측정 오차(글꼴 대체 등)로 경계에서 깜빡이지 않게 조금 여유를 둔다.
  static const double overflowThreshold = 1.02;

  static bool overflows(SlidePageData data) =>
      cachedOverflowRatio(data) > overflowThreshold;

  /// '약 112%' 처럼 화면에 낼 값(5% 단위로 반올림).
  static String overflowLabel(double ratio) =>
      '약 ${((ratio * 100) / 5).round() * 5}%';
}
