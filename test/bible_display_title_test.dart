import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/bible/domain/bible_text_search.dart';
import 'package:worship_slides/src/features/praise/data/python_bridge.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';

const _style = ExportStyle(
  fontSize: 40,
  bibleFontSize: 30,
  backgroundColor: Color(0xFF1B1B1B),
  textColor: Colors.white,
  bibleTextColor: Colors.white,
  textPosition: VerticalTextPosition.middle,
  bibleTextPosition: VerticalTextPosition.middle,
  lyricsTextAlign: HorizontalPosition.center,
  bibleTextAlign: HorizontalPosition.center,
  includeEnglishLyrics: true,
  englishTextColor: Color(0xFFFFF176),
  showSongTitle: false,
  showBibleTitle: false,
  titleFontSize: 14,
  bibleTitleFontSize: 14,
  titleTextColor: Colors.white,
  bibleTitleTextColor: Colors.white,
  titleHorizontalPosition: HorizontalPosition.right,
  titleVerticalPosition: VerticalTextPosition.bottom,
  bibleTitleHorizontalPosition: HorizontalPosition.right,
  bibleTitleVerticalPosition: VerticalTextPosition.bottom,
  bibleSubVersion: 'ESV',
);

void main() {
  test('한글 책 이름: 장·절, 범위 ~, 떨어진 절 쉼표', () {
    expect(bibleDisplayTitle('이사야', 19, [1, 2]), '이사야 19장 1~2절');
    expect(bibleDisplayTitle('이사야', 19, [16]), '이사야 19장 16절');
    expect(bibleDisplayTitle('이사야', 19, [11, 9]), '이사야 19장 9,11절');
    expect(bibleDisplayTitle('이사야', 19, [5, 1, 2, 3, 3]), '이사야 19장 1~3,5절');
  });

  test('시편은 편 (NFD 이름도 합쳐서)', () {
    expect(bibleDisplayTitle('시편', 23, [1, 2, 3]), '시편 23편 1~3절');
    expect(bibleDisplayTitle('시편', 23, [1]), '시편 23편 1절');
  });

  test('한글이 없는 책 이름: 장:절, 범위 -', () {
    expect(bibleDisplayTitle('Isaiah', 19, [1, 2]), 'Isaiah 19:1-2');
    expect(bibleDisplayTitle('1 John', 4, [9, 11]), '1 John 4:9,11');
    expect(bibleDisplayTitle('Psalms', 23, [1, 2, 3, 5]), 'Psalms 23:1-3,5');
  });

  test('bible_layout·bible_accent_color JSON 왕복, 모르는 값은 classic', () {
    final panel = _style.copyWith(
      bibleLayout: BibleLayout.panel,
      bibleAccentColor: const Color(0xFF112233),
    );
    final back = ExportStyle.fromJson(panel.toJson());
    expect(back.bibleLayout, BibleLayout.panel);
    expect(back.bibleAccentColor, const Color(0xFF112233));
    final json = _style.toJson()..['bible_layout'] = 'weird';
    json.remove('bible_accent_color');
    final fallback = ExportStyle.fromJson(json);
    expect(fallback.bibleLayout, BibleLayout.classic);
    expect(fallback.bibleAccentColor, kDefaultBibleAccentColor);
  });

  test('bible_panel_title_font_size JSON 왕복·기본 42·clamp', () {
    expect(_style.biblePanelTitleFontSize, 42);
    final big = _style.copyWith(biblePanelTitleFontSize: 64);
    expect(ExportStyle.fromJson(big.toJson()).biblePanelTitleFontSize, 64);
    final json = _style.toJson()..remove('bible_panel_title_font_size');
    expect(ExportStyle.fromJson(json).biblePanelTitleFontSize, 42);
    json['bible_panel_title_font_size'] = 500;
    expect(ExportStyle.fromJson(json).biblePanelTitleFontSize, 120);
    expect(_style.copyWith(biblePanelTitleFontSize: 3).biblePanelTitleFontSize, 16);
  });

  test('bible_panel_title_text_color: 없으면 본문 색·왕복·null 로 되돌리기', () {
    expect(_style.biblePanelTitleTextColor, isNull);
    expect(_style.effectiveBiblePanelTitleColor, _style.bibleTextColor);
    expect(_style.toJson().containsKey('bible_panel_title_text_color'), isFalse);
    final red = _style.copyWith(biblePanelTitleTextColor: const Color(0xFFFF0000));
    expect(red.effectiveBiblePanelTitleColor, const Color(0xFFFF0000));
    final back = ExportStyle.fromJson(red.toJson());
    expect(back.biblePanelTitleTextColor, const Color(0xFFFF0000));
    expect(back.copyWith(fontSize: 30).biblePanelTitleTextColor, const Color(0xFFFF0000));
    expect(back.copyWith(biblePanelTitleTextColor: null).biblePanelTitleTextColor, isNull);
  });

  test('bible_panel_sub/extra_text_color: 없으면 본문 72%·왕복·null 로 되돌리기', () {
    final dim = _style.bibleTextColor.withValues(alpha: _style.bibleTextColor.a * 0.72);
    expect(_style.effectiveBiblePanelSubColor, dim);
    expect(_style.effectiveBiblePanelExtraColor, dim);
    expect(_style.toJson().containsKey('bible_panel_sub_text_color'), isFalse);
    expect(_style.toJson().containsKey('bible_panel_extra_text_color'), isFalse);
    final set = _style.copyWith(
      biblePanelSubTextColor: const Color(0xFFFF8800),
      biblePanelExtraTextColor: const Color(0xFF00AA00),
    );
    final back = ExportStyle.fromJson(set.toJson());
    expect(back.effectiveBiblePanelSubColor, const Color(0xFFFF8800));
    expect(back.effectiveBiblePanelExtraColor, const Color(0xFF00AA00));
    expect(back.copyWith(fontSize: 30).biblePanelExtraTextColor, const Color(0xFF00AA00));
    final cleared = back.copyWith(biblePanelSubTextColor: null);
    expect(cleared.biblePanelSubTextColor, isNull);
    expect(cleared.biblePanelExtraTextColor, const Color(0xFF00AA00));
  });

  test('exportPayload: 성경 제목·이름표', () {
    Map first(BibleStagingItem item, List<String> versions) =>
        ((jsonDecode(
                          PythonBridge.exportPayload(
                            outputPath: 'o',
                            stagingItems: [
                              (item: item, background: null, noSpacer: false),
                            ],
                            style: _style,
                            bibleVersions: versions,
                          ),
                        )
                        as Map)['songs']
                    as List)
                .first
            as Map;
    final item = BibleStagingItem(
      reference: '새번역 이사야 19:1-2',
      text: '1. 가\n2. 나',
      subText: '1. A\n2. B',
    );
    final json = first(item, ['새번역', 'ESV']);
    expect(json['display_title'], '이사야 19장 1~2절');
    expect(json['version_label'], '새번역');
    expect(json['sub_label'], 'ESV');
    expect(json['extra_label'], '');
    final unparsed = first(item, const []);
    expect(unparsed['display_title'], '새번역 이사야 19:1-2');
    expect(unparsed['version_label'], '');
    expect(unparsed['sub_label'], '');
  });
}
