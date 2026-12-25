import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_database.dart';
import 'package:worship_slides/src/features/praise/data/worship_conti_repository.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';

/// 콘티 항목 그룹(item_group): 저장·불러오기·.wsconti 왕복·옛 DB 열기·옛 앱 호환.
void main() {
  setUpAll(sqfliteFfiInit);

  Future<Database> freshDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    await createPraiseSchema(db);
    return db;
  }

  WorshipContiRepository repoOn(Database db) => WorshipContiRepository(
    database: PraiseDatabase.forTesting(db),
    supportDirectory: () async => Directory.systemTemp,
  );

  List<({int uid, StagingItem item})> items() => [
    (uid: 1, item: BibleStagingItem(reference: '요 3:16', text: 'a')),
    (uid: 2, item: BibleStagingItem(reference: '요 3:17', text: 'b')),
    (uid: 3, item: BibleStagingItem(reference: '요 3:18', text: 'c')),
  ];

  test('저장·덮어쓰기·불러오기: 이름 정리(trim·12자·빈 값)', () async {
    final repo = repoOn(await freshDb());
    final id = await repo.saveConti(
      'c',
      items(),
      itemGroups: {1: '  시작곡 ', 2: '가나다라마바사아자차카타파하', 3: '   '},
    );
    var loaded = await repo.loadConti(id, 10);
    expect(loaded.itemGroups.length, 2);
    expect(loaded.itemGroups[loaded.items[0].uid], '시작곡');
    expect(loaded.itemGroups[loaded.items[1].uid], '가나다라마바사아자차카타');

    final uid = (await repo.listContis()).single.uid;
    await repo.saveConti('c', items(), overwriteUid: uid);
    loaded = await repo.loadConti(id, 10);
    expect(loaded.itemGroups, isEmpty);
  });

  test('.wsconti 왕복에서 그룹이 유지되고 키 없는 옛 파일은 그룹 없음', () async {
    final tmp = await Directory.systemTemp.createTemp('conti_group');
    addTearDown(() => tmp.delete(recursive: true));
    final src = repoOn(await freshDb());
    final id = await src.saveConti('c', items(), itemGroups: {2: '말씀'});
    final file = p.join(tmp.path, 'o.wsconti');
    await src.exportContiFile(id, file);

    final dst = repoOn(await freshDb());
    final newId = await dst.importContiFile(
      file,
      filesDir: Directory(p.join(tmp.path, 'imp')),
    );
    final loaded = await dst.loadConti(newId, 10);
    expect(loaded.itemGroups, {loaded.items[1].uid: '말씀'});

    // 그룹 없는 콘티를 내보내면 키는 null → 그룹 없음.
    final id2 = await src.saveConti('d', items());
    final file2 = p.join(tmp.path, 'p.wsconti');
    await src.exportContiFile(id2, file2);
    final id3 = await dst.importContiFile(
      file2,
      filesDir: Directory(p.join(tmp.path, 'imp2')),
    );
    expect((await dst.loadConti(id3, 10)).itemGroups, isEmpty);
  });

  test('컬럼 없는 같은 버전 DB 를 열면 멱등하게 추가되고, 옛 방식 쿼리도 동작', () async {
    final db = await freshDb();
    // 그룹 칸이 생기기 전 모양을 흉내: 칸 지우기(SQLite 3.35+).
    await db.execute('ALTER TABLE worship_conti_items DROP COLUMN item_group');
    Future<bool> has() async => (await db.rawQuery(
      'PRAGMA table_info(worship_conti_items)',
    )).any((c) => c['name'] == 'item_group');
    expect(await has(), isFalse);
    await ensureItemGroupColumn(db);
    await ensureItemGroupColumn(db);
    expect(await has(), isTrue);

    // 옛 앱: 모르는 칸을 이름 없이 건너뛰고 insert/select 한다.
    final cid = await db.insert('worship_contis', {
      'name': 'x',
      'created_at': 1,
    });
    await db.insert('worship_conti_items', {
      'conti_id': cid,
      'position': 0,
      'item_type': 'blank',
      'blank_text': 'hi',
    });
    final rows = await db.rawQuery(
      'SELECT item_type, blank_text FROM worship_conti_items WHERE conti_id = ?',
      [cid],
    );
    expect(rows.single['blank_text'], 'hi');
    // 새 코드가 그룹 없는 옛 행을 읽는다.
    final loaded = await repoOn(db).loadConti(cid, 10);
    expect(loaded.itemGroups, isEmpty);
  });

  test('하위 그룹 경로: 정리 규칙과 저장·.wsconti 왕복', () async {
    expect(normalizeItemGroup('상위 / 하위'), '상위/하위');
    expect(normalizeItemGroup('가나다라마바사아자차카타파/b'), '가나다라마바사아자차카타/b');
    expect(normalizeItemGroup('a/b/c/d'), 'a／b／c／d'); // 4단은 평면 이름
    expect(normalizeItemGroup('a//b'), 'a／／b');
    expect(normalizeItemGroup('/a'), '／a');
    expect(normalizeItemGroup('a/'), 'a／');
    expect(normalizeItemGroup(normalizeItemGroup('a/b/c/d')), 'a／b／c／d');

    final tmp = await Directory.systemTemp.createTemp('conti_group_path');
    addTearDown(() => tmp.delete(recursive: true));
    final src = repoOn(await freshDb());
    final id = await src.saveConti(
      'c',
      items(),
      itemGroups: {1: '찬양', 2: '찬양/특송', 3: '찬양/특송/솔로'},
    );
    var loaded = await src.loadConti(id, 10);
    expect(
      {for (final u in loaded.items) u.uid: loaded.itemGroups[u.uid]},
      {10: '찬양', 11: '찬양/특송', 12: '찬양/특송/솔로'},
    );
    final file = p.join(tmp.path, 'o.wsconti');
    await src.exportContiFile(id, file);
    final dst = repoOn(await freshDb());
    final newId = await dst.importContiFile(
      file,
      filesDir: Directory(p.join(tmp.path, 'imp')),
    );
    loaded = await dst.loadConti(newId, 10);
    expect(loaded.itemGroups.values.toList(), ['찬양', '찬양/특송', '찬양/특송/솔로']);
  });

  test('곡 묶음: 저장·덮어쓰기·불러오기, 유효한 구간만 1부터', () async {
    final db = await freshDb();
    final repo = repoOn(db);
    Future<List<Object?>> stored(int id) async => [
      for (final r in await db.query(
        'worship_conti_items',
        where: 'conti_id = ?',
        whereArgs: [id],
        orderBy: 'position',
      ))
        r['song_part'],
    ];
    final id = await repo.saveConti('c', items(), songParts: {2: -7, 3: -7});
    expect(await stored(id), [null, 1, 1]);
    expect((await repo.loadConti(id, 10)).songParts, {11: 11, 12: 11});
    // 두 번 뒤에 붙여도 번호가 안 겹친다.
    expect((await repo.loadConti(id, 13)).songParts, {14: 14, 15: 14});

    final uid = (await repo.listContis()).single.uid;
    // 떨어진 것·그룹이 갈린 것은 저장하지 않는다.
    await repo.saveConti('c', items(), songParts: {1: 1, 3: 1}, overwriteUid: uid);
    expect(await stored(id), [null, null, null]);
    await repo.saveConti(
      'c',
      items(),
      itemGroups: {2: 'a'},
      songParts: {1: 1, 2: 1},
      overwriteUid: uid,
    );
    expect(await stored(id), [null, null, null]);
  });

  test('곡 묶음: 깨진 값이 있어도 열리고 묶음만 없다', () async {
    final db = await freshDb();
    final repo = repoOn(db);
    final id = await repo.saveConti('c', items());
    Future<Map<int, int>> with3(List<Object?> parts) async {
      for (final (i, v) in parts.indexed) {
        await db.update(
          'worship_conti_items',
          {'song_part': v},
          where: 'conti_id = ? AND position = ?',
          whereArgs: [id, i],
        );
      }
      final loaded = await repo.loadConti(id, 10);
      expect(loaded.items, hasLength(3));
      return loaded.songParts;
    }

    expect(await with3(['글자', '글자', '글자']), isEmpty);
    expect(await with3([0, 0, 0]), isEmpty);
    expect(await with3([-1, -1, -1]), isEmpty);
    expect(await with3([1.5, 1.5, 1.5]), isEmpty);
    expect(await with3([1, null, 1]), isEmpty); // 떨어짐
    expect(await with3([9, 9, 1]), {10: 10, 11: 10});
  });

  test('곡 묶음: .wsconti 왕복·깨진 값·키 없는 옛 파일', () async {
    final tmp = await Directory.systemTemp.createTemp('conti_song_part');
    addTearDown(() => tmp.delete(recursive: true));
    final src = repoOn(await freshDb());
    final id = await src.saveConti('c', items(), songParts: {1: 1, 2: 1});
    final file = p.join(tmp.path, 'o.wsconti');
    await src.exportContiFile(id, file);

    final db = await freshDb();
    final dst = repoOn(db);
    var n = 0;
    Future<Map<int, int>> import(void Function(Map item)? edit) async {
      final json = jsonDecode(await File(file).readAsString()) as Map;
      if (edit != null) (json['items'] as List).cast<Map>().forEach(edit);
      final f = File(p.join(tmp.path, 'e${n++}.wsconti'));
      await f.writeAsString(jsonEncode(json));
      final newId = await dst.importContiFile(
        f.path,
        filesDir: Directory(p.join(tmp.path, 'imp$n')),
      );
      final loaded = await dst.loadConti(newId, 10);
      expect(loaded.items, hasLength(3));
      return loaded.songParts;
    }

    expect(await import(null), {10: 10, 11: 10});
    expect(await import((e) => e.remove('song_part')), isEmpty);
    for (final bad in ['1', 0, -3, 1.5, true, [1]]) {
      expect(await import((e) => e['song_part'] = bad), isEmpty);
    }
    // 틀린 값은 DB 에도 안 남는다(맨 처음 가져온 콘티의 두 행만).
    expect(
      await db.query('worship_conti_items', where: 'song_part IS NOT NULL'),
      hasLength(2),
    );
  });

  test('곡 묶음 칸 없는 같은 버전 DB 도 멱등하게 추가된다', () async {
    final db = await freshDb();
    final repo = repoOn(db);
    final id = await repo.saveConti('c', items());
    await db.execute('ALTER TABLE worship_conti_items DROP COLUMN song_part');
    await ensureSongPartColumn(db);
    await ensureSongPartColumn(db);
    final loaded = await repo.loadConti(id, 10);
    expect(loaded.items, hasLength(3));
    expect(loaded.songParts, isEmpty);
    expect(PraiseDatabase.schemaVersion, 20);
  });
}
