import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/bible/domain/bible_text_search.dart';
import 'package:worship_slides/src/features/bible/domain/bible_verse.dart';
import 'package:worship_slides/src/features/praise/data/praise_database.dart';
import 'package:worship_slides/src/features/praise/data/python_bridge.dart';
import 'package:worship_slides/src/features/praise/data/worship_conti_repository.dart';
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

/// 말씀을 여러 페이지로 나눠 담으면 모든 페이지 제목이 고른 절 전체(`1:1-10`)를 보인다.
void main() {
  setUpAll(sqfliteFfiInit);

  BibleVerse verse(int chapter, int n, [String book = '창세기']) => BibleVerse(
    id: chapter * 100 + n,
    bookName: book,
    chapter: chapter,
    verse: n,
    text: '',
  );

  final item = BibleStagingItem(
    reference: '개역개정 창세기 1:1-2',
    text: '1. 가\n2. 나',
    verseRange: '1-10',
  );

  test('고른 절 전체: 같은 책·장만, 한 페이지면 비움', () {
    final selected = [
      for (var v = 1; v <= 10; v++) verse(1, v),
      verse(2, 3),
      verse(2, 4),
      verse(1, 30, '출애굽기'),
    ];
    final pages = bibleVersePages(selected, 2);
    expect(
      [for (final p in pages) bibleVerseRange(p, selected)],
      ['1-10', '1-10', '1-10', '1-10', '1-10', '', ''],
    );
    expect(compactVerses([5, 1, 2, 3, 3]), '1-3,5');
  });

  test('제목은 범위 전체, 참조는 그 페이지 절', () {
    expect(item.slideTitle, '개역개정 창세기 1:1-10');
    expect(item.displayTitle, '개역개정 창세기 1:1-2');
    // 역본을 바꾸거나 글을 고쳐도 범위가 남는다.
    expect(
      item.copyWith(reference: 'KJV Genesis 1:1-2', text: 'x').slideTitle,
      'KJV Genesis 1:1-10',
    );
    expect(
      BibleStagingItem(reference: '개역개정 창세기 1:1-2', text: '').slideTitle,
      '개역개정 창세기 1:1-2',
    );
    expect(parseBibleReference('KJV Genesis 1:1-3,5', ['KJV'])?.verses, [
      1,
      2,
      3,
      5,
    ]);
  });

  test('PPTX 제목도 범위 전체', () {
    final payload = jsonDecode(
      PythonBridge.exportPayload(
        outputPath: 'o',
        stagingItems: [(item: item, background: null, noSpacer: false)],
        style: _style,
        bibleVersions: ['개역개정'],
      ),
    );
    final song = (payload['songs'] as List).single;
    expect(song['title'], '개역개정 창세기 1:1-10');
    expect(song['display_title'], '창세기 1장 1~10절');
  });

  test('콘티 저장·불러오기에서 범위가 남고, 칸 없는 옛 DB 도 연다', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    await createPraiseSchema(db);
    await db.execute(
      'ALTER TABLE worship_conti_items DROP COLUMN bible_verse_range',
    );
    await ensureBibleVerseRangeColumn(db);
    await ensureBibleVerseRangeColumn(db); // 두 번 불러도 안전
    final r = WorshipContiRepository(
      database: PraiseDatabase.forTesting(db),
      supportDirectory: () async => Directory.systemTemp,
    );
    await r.saveAutosave([(uid: 1, item: item)]);
    final back = (await r.loadAutosave(10))!.result.items.single.item;
    expect((back as BibleStagingItem).slideTitle, item.slideTitle);
  });
}
