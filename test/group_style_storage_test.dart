import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_database.dart';
import 'package:worship_slides/src/features/praise/data/worship_conti_repository.dart';
import 'package:worship_slides/src/features/praise/domain/group_style.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';

/// 그룹 스타일 저장(`worship_contis.group_styles`): 저장·덮어쓰기·자동 저장 왕복, 옛 DB 칸 추가, .wsconti 왕복.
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
  const groups = {1: '찬양', 2: '찬양/특송', 3: '말씀'};

  final styles = {
    '찬양': GroupStyle(
      background: const SlideBackground(
        color: Color(0xFF102030),
        videoPath: '/v.mp4',
      ),
      music: GroupMusic(path: '/m.mp3', volume: 0.7),
    ),
    '찬양/특송': GroupStyle(
      background: const SlideBackground(color: Color(0xFF0000FF)),
    ),
    '없는 그룹': GroupStyle(music: GroupMusic(path: '/x.mp3')),
  };
  final used = Map.of(styles)..remove('없는 그룹');

  test('saveConti/loadConti 왕복: 새로 저장·덮어쓰기·자동 저장, 안 쓰는 경로는 버림', () async {
    final repo = repoOn(await freshDb());
    final id = await repo.saveConti(
      'c',
      items(),
      itemGroups: groups,
      groupStyles: styles,
    );
    expect((await repo.loadConti(id, 10)).groupStyles, used);

    final uid = (await repo.listContis()).single.uid;
    await repo.saveConti(
      'c',
      items(),
      itemGroups: groups,
      groupStyles: {'말씀': styles['찬양/특송']!},
      overwriteUid: uid,
    );
    expect((await repo.loadConti(id, 10)).groupStyles, {'말씀': styles['찬양/특송']});

    await repo.saveConti('c', items(), itemGroups: groups, overwriteUid: uid);
    expect((await repo.loadConti(id, 10)).groupStyles, isEmpty);

    await repo.saveAutosave(items(), itemGroups: groups, groupStyles: styles);
    expect((await repo.loadAutosave(10))!.result.groupStyles, used);
  });

  test('옛 DB(칸 없음)를 열면 칸이 생기고 두 번 열어도 된다', () async {
    final db = await freshDb();
    await db.execute('ALTER TABLE worship_contis DROP COLUMN group_styles');
    Future<bool> has() async => (await db.rawQuery(
      'PRAGMA table_info(worship_contis)',
    )).any((c) => c['name'] == 'group_styles');
    expect(await has(), isFalse);
    await ensureGroupStylesColumn(db);
    await ensureGroupStylesColumn(db);
    expect(await has(), isTrue);
    // 옛 앱이 칸 없이 넣은 행도 읽힌다.
    final cid = await db.insert('worship_contis', {
      'name': 'x',
      'created_at': 1,
    });
    expect((await repoOn(db).loadConti(cid, 10)).groupStyles, isEmpty);
  });

  test('.wsconti 왕복: 배경 이미지는 새 경로로, 영상·음악은 빠짐', () async {
    final tmp = await Directory.systemTemp.createTemp('group_style');
    addTearDown(() => tmp.delete(recursive: true));
    final image = File(p.join(tmp.path, 'bg.png'))..writeAsBytesSync([1, 2, 3]);
    final src = repoOn(await freshDb());
    final id = await src.saveConti(
      'c',
      items(),
      itemGroups: groups,
      groupStyles: {
        '찬양': GroupStyle(
          background: SlideBackground(
            color: const Color(0xFF102030),
            imagePath: image.path,
            videoPath: '/v.mp4',
          ),
          music: GroupMusic(path: '/m.mp3'),
        ),
        '말씀': GroupStyle(music: GroupMusic(path: '/m.mp3')),
      },
    );
    final file = p.join(tmp.path, 'o.wsconti');
    await src.exportContiFile(id, file);

    final dst = repoOn(await freshDb());
    final newId = await dst.importContiFile(
      file,
      filesDir: Directory(p.join(tmp.path, 'imp')),
    );
    final loaded = (await dst.loadConti(newId, 10)).groupStyles;
    expect(loaded.keys, ['찬양']); // 음악만 있던 '말씀' 은 사라진다
    final bg = loaded['찬양']!.background!;
    expect(loaded['찬양']!.music, isNull);
    expect(bg.videoPath, isNull);
    expect(bg.color, const Color(0xFF102030));
    expect(bg.imagePath, isNot(image.path));
    expect(p.isWithin(p.join(tmp.path, 'imp'), bg.imagePath!), isTrue);
    expect(File(bg.imagePath!).readAsBytesSync(), [1, 2, 3]);
  });
}
