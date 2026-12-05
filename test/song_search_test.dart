import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_database.dart';
import 'package:worship_slides/src/features/praise/data/praise_repository.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';

/// 찬양 검색(searchSongs): 검색어·제목·가사 모두 띄어쓰기(줄바꿈 포함)를 빼고 비교한다.
void main() {
  setUpAll(sqfliteFfiInit);

  late PraiseRepository repo;

  setUp(() async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await createPraiseSchema(db);
    repo = PraiseRepository(database: PraiseDatabase.forTesting(db));
    for (final (title, lyrics) in [
      ('주의 은혜', '나 같은 죄인 살리신'),
      ('놀라운사랑', '주님의\n크신 사랑\r\n감사해'),
      ('100% 감사', '언제나 감사'),
      ('100 감사', '항상'),
    ]) {
      await repo.insertSong(
        PraiseSong(
          id: null,
          fileName: '$title.pptx',
          title: title,
          lyrics: lyrics,
          englishLyrics: '',
        ),
      );
    }
  });

  Future<List<String>> titles(
    String query, {
    bool title = true,
    bool lyrics = true,
  }) async => (await repo.searchSongs(
    query,
    searchInTitle: title,
    searchInLyrics: lyrics,
  )).map((s) => s.title).toList();

  test('제목 띄어쓰기가 달라도 찾는다', () async {
    expect(await titles('주의은혜'), ['주의 은혜']);
    expect(await titles('주 의 은 혜'), ['주의 은혜']);
    expect(await titles('놀라운 사랑'), ['놀라운사랑']);
  });

  test('가사 줄바꿈(\\n·\\r\\n)을 건너뛰어 찾는다', () async {
    expect(await titles('주님의크신'), ['놀라운사랑']);
    expect(await titles('사랑감사해'), ['놀라운사랑']);
  });

  test('빈 검색어·공백만 = 전체 목록(제목 순)', () async {
    final all = await titles('');
    expect(all, hasLength(4));
    expect(await titles('  \t　'), all);
  });

  test('% 는 글자 그대로', () async {
    expect(await titles('100%'), ['100% 감사']);
    expect(await titles('1_0'), isEmpty);
  });

  test('제목만·가사만 스위치', () async {
    expect(await titles('주의은혜', lyrics: false), ['주의 은혜']);
    expect(await titles('주의은혜', title: false), isEmpty);
    expect(await titles('같은죄인', title: false), ['주의 은혜']);
    expect(await titles('같은죄인', lyrics: false), isEmpty);
    expect(await titles('주의', title: false, lyrics: false), isEmpty);
  });
}
