import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_database.dart';
import 'package:worship_slides/src/features/praise/data/worship_conti_repository.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';

/// 콘티 곡 항목의 표시 제목(contiTitle): 제목 규칙·copyWith·저장 왕복.
void main() {
  setUpAll(sqfliteFfiInit);

  const song = PraiseSong(
    id: null,
    fileName: 'a.pptx',
    title: '주 은혜 (영어가사포함)',
    lyrics: '주 은혜',
    englishLyrics: 'Grace',
  );

  test('표시 제목이 있으면 그것, 비우면 곡 제목', () {
    expect(song.displayTitle, '주 은혜');
    final renamed = song.copyWith(contiTitle: ' 은혜 ');
    expect(renamed.displayTitle, '은혜');
    expect(renamed.title, song.title); // 번역 키는 그대로
    expect(renamed.copyWith(lyrics: 'x').contiTitle, '은혜');
    expect(renamed.copyWith(contiTitle: '').displayTitle, '주 은혜');
  });

  test('콘티 저장·불러오기에서 표시 제목이 남는다', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    await createPraiseSchema(db);
    await ensureSongDisplayTitleColumn(db); // 두 번 불러도 안전
    final r = WorshipContiRepository(
      database: PraiseDatabase.forTesting(db),
      supportDirectory: () async => Directory.systemTemp,
    );
    await r.saveAutosave([
      (uid: 1, item: SongStagingItem(song.copyWith(contiTitle: '은혜'))),
      (uid: 2, item: SongStagingItem(song)),
    ]);
    final items = (await r.loadAutosave(10))!.result.items;
    String shown(int i) => (items[i].item as SongStagingItem).song.displayTitle;
    expect(shown(0), '은혜');
    expect(shown(1), '주 은혜');
  });
}
