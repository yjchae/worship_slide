import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_database.dart';
import 'package:worship_slides/src/features/praise/data/worship_conti_repository.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';

/// 작업 콘티 자동 저장본: 왕복·목록에서 숨김·하나만 남음·비우면 없음·저장본 연결.
void main() {
  setUpAll(sqfliteFfiInit);

  Future<WorshipContiRepository> repo() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    await createPraiseSchema(db);
    return WorshipContiRepository(
      database: PraiseDatabase.forTesting(db),
      supportDirectory: () async => Directory.systemTemp,
    );
  }

  final song = SongStagingItem(
    PraiseSong(
      id: null,
      fileName: 'a.pptx',
      title: '주 은혜',
      lyrics: '주 은혜\n\n놀라운',
      englishLyrics: 'Grace\n\nAmazing',
    ),
  );
  List<({int uid, StagingItem item})> items() => [
    (uid: 1, item: song),
    (uid: 2, item: BibleStagingItem(reference: '요 3:16', text: 'a')),
  ];

  test('영어 가사·메모·그룹까지 되살리고, 콘티 목록에는 안 보인다', () async {
    final r = await repo();
    await r.saveAutosave(
      items(),
      notes: {'1:1': '메모'},
      itemGroups: {1: '시작곡'},
    );
    expect(await r.listContis(), isEmpty);
    expect(await r.contisByUid(), isEmpty);

    final saved = (await r.loadAutosave(10))!;
    final first = saved.result.items.first;
    expect((first.item as SongStagingItem).song.englishLyrics, 'Grace\n\nAmazing');
    expect(saved.result.notes['${first.uid}:1'], '메모');
    expect(saved.result.itemGroups[first.uid], '시작곡');
    expect(saved.linkedUid, isNull);
  });

  test('덮어써도 하나만, 비우면 없음', () async {
    final r = await repo();
    await r.saveAutosave(items());
    await r.saveAutosave(items().sublist(1));
    expect((await r.loadAutosave(0))!.result.items, hasLength(1));
    await r.saveAutosave(const []);
    expect(await r.loadAutosave(0), isNull);
  });

  test('이어진 저장본 uid 가 돌아온다', () async {
    final r = await repo();
    final id = await r.saveConti('주일', items());
    final uid = await r.contiUid(id);
    await r.saveAutosave(items(), linkedUid: uid);
    expect((await r.loadAutosave(0))!.linkedUid, uid);
    expect((await r.listContis()).single.name, '주일');
  });

  test('곡 묶음이 되살아난다', () async {
    final r = await repo();
    await r.saveAutosave(items());
    expect((await r.loadAutosave(10))!.result.songParts, isEmpty);
    await r.saveAutosave(items(), songParts: {1: -1, 2: -1});
    expect((await r.loadAutosave(10))!.result.songParts, {10: 10, 11: 10});
  });
}
