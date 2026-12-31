import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'app_logger.dart';

class PraiseDatabase {
  PraiseDatabase._();

  /// 이미 열려 있는 DB(테스트의 메모리 DB 등)를 그대로 쓰는 인스턴스.
  PraiseDatabase.forTesting(Database database) : _database = database;

  static final PraiseDatabase instance = PraiseDatabase._();

  /// 지금 앱의 DB 스키마 버전. 올리면 [upgradePraiseSchema] 에 단계를 더한다.
  static const schemaVersion = 20;
  Database? _database;

  // 실행 파일 옆 폴더: macOS는 .app/Contents/MacOS/exe 이므로 3단계 위
  static String get _dbDirectory {
    final exe = File(Platform.resolvedExecutable);
    if (Platform.isMacOS) {
      return exe.parent.parent.parent.parent.path;
    }
    return exe.parent.path;
  }

  Future<Database> get database async {
    if (_database != null) {
      return _database!;
    }

    final dbPath = p.join(_dbDirectory, 'worship_slides.db');
    await backupBeforeUpgrade(dbPath, toVersion: schemaVersion);
    _database = await openDatabase(
      dbPath,
      version: schemaVersion,
      onCreate: (db, version) => createPraiseSchema(db),
      onUpgrade: (db, oldVersion, newVersion) =>
          upgradePraiseSchema(db, oldVersion),
      onOpen: (db) async {
        await ensureItemGroupColumn(db);
        await ensurePageFormatColumn(db);
        await ensureSongFormColumns(db);
        await ensureSongDisplayTitleColumn(db);
        await ensureSongPartColumn(db);
        await ensureBibleVerseRangeColumn(db);
        await ensureGroupStylesColumn(db);
      },
    );
    return _database!;
  }
}

/// DB 파일 맨 앞(SQLite 헤더)에서 스키마 버전(user_version)을 읽는다. DB 를 열지 않고 읽어야
/// 마이그레이션이 손대기 전 값을 볼 수 있다. 파일이 없거나 SQLite 파일이 아니면 null.
Future<int?> readSqliteUserVersion(String dbPath) async {
  final file = File(dbPath);
  if (!await file.exists()) return null;
  final raf = await file.open();
  try {
    final header = await raf.read(64);
    const magic = 'SQLite format 3\u0000';
    if (header.length < 64 ||
        String.fromCharCodes(header.sublist(0, 16)) != magic) {
      return null;
    }
    // 오프셋 60 의 4바이트(빅 엔디언)가 user_version.
    return ByteData.sublistView(header, 60, 64).getUint32(0);
  } finally {
    await raf.close();
  }
}

/// 앱 업데이트로 DB 스키마를 올리기 **전에** 원래 파일을 `<db>.v<옛 버전>.bak` 으로 복사해 둔다.
/// 마이그레이션이 중간에 실패하거나 새 버전에 문제가 있어 옛 앱으로 돌아가야 할 때 이 파일을
/// `worship_slides.db` 로 이름 바꿔 쓰면 된다. 새 DB·이미 최신인 DB 는 복사하지 않는다.
/// 같은 버전 사본이 이미 있으면 그대로 둔다(처음 올리기 직전 것이 가장 믿을 만하다).
/// 비정상 종료로 남은 저널(`-journal`·`-wal`)도 같이 복사한다 — 없으면 사본이 반쯤 쓴 상태다.
/// 복사에 실패해도 앱은 연다(로그만 남긴다). 반환값은 만든 사본 경로.
Future<String?> backupBeforeUpgrade(
  String dbPath, {
  required int toVersion,
}) async {
  try {
    final from = await readSqliteUserVersion(dbPath);
    if (from == null || from == 0 || from >= toVersion) return null;
    final backup = '$dbPath.v$from.bak';
    if (await File(backup).exists()) return null;
    for (final suffix in const ['-journal', '-wal']) {
      final side = File('$dbPath$suffix');
      if (await side.exists()) await _copyAtomically(side, '$backup$suffix');
    }
    await _copyAtomically(File(dbPath), backup);
    await AppLogger.instance.info(
      '[db] 스키마 v$from → v$toVersion 전에 백업: $backup',
    );
    return backup;
  } catch (error, stack) {
    await AppLogger.instance.error(
      '[db] 업그레이드 전 백업 실패 — 그대로 엽니다',
      error,
      stack,
    );
    return null;
  }
}

/// 임시 이름으로 복사한 뒤 이름을 바꾼다 — 복사 도중 꺼져도 반쪽 사본이 '있는 백업'으로 남지 않게.
Future<void> _copyAtomically(File source, String target) async {
  final temp = '$target.${newSongUid()}.tmp';
  try {
    await source.copy(temp);
    await File(temp).rename(target);
  } catch (_) {
    await File(temp).delete().catchError((_) => File(temp));
    rethrow;
  }
}

/// 새 DB에 테이블을 만든다. 마이그레이션과 함께 테스트에서 직접 부를 수 있도록
/// 최상위 함수로 뺐다 (openDatabase 콜백 안에 있으면 검증할 방법이 없다).
Future<void> createPraiseSchema(DatabaseExecutor db) async {
  await db.execute('''
  CREATE TABLE praise_songs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    file_name TEXT NOT NULL,
    title TEXT NOT NULL,
    lyrics TEXT NOT NULL,
    english_lyrics TEXT NOT NULL DEFAULT '',
    uid TEXT,
    updated_at INTEGER NOT NULL DEFAULT 0,
    chord_lyrics TEXT,
    chord_key TEXT,
    chord_updated_at INTEGER NOT NULL DEFAULT 0,
    song_form TEXT,
    song_form_updated_at INTEGER NOT NULL DEFAULT 0
  )
''');
  await db.execute(_createSongUidIndex);
  await db.execute(_createSongTombstones);
  await db.execute(_createSongUidAliases);
  await db.execute('''
  CREATE TABLE bible_verses (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    bible_version TEXT NOT NULL DEFAULT '기본',
    book_name TEXT NOT NULL,
    chapter INTEGER NOT NULL,
    verse INTEGER NOT NULL,
    text TEXT NOT NULL
  )
''');
  await db.execute(
    'CREATE INDEX idx_bible_version ON bible_verses(bible_version)',
  );
  await db.execute(
    'CREATE INDEX idx_bible_book ON bible_verses(bible_version, book_name)',
  );
  await db.execute(
    'CREATE INDEX idx_bible_ch ON bible_verses(bible_version, book_name, chapter)',
  );
  await db.execute('''
  CREATE TABLE worship_contis (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    name       TEXT    NOT NULL,
    created_at INTEGER NOT NULL,
    uid        TEXT,
    group_styles TEXT
  )
''');
  await db.execute('''
  CREATE TABLE worship_conti_items (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    conti_id        INTEGER NOT NULL REFERENCES worship_contis(id) ON DELETE CASCADE,
    position        INTEGER NOT NULL,
    item_type       TEXT    NOT NULL,
    song_id         INTEGER,
    bible_reference TEXT,
    bible_text      TEXT,
    song_lyrics     TEXT,
    song_english_lyrics TEXT,
    blank_text      TEXT,
    blank_english_text TEXT,
    image_source    TEXT,
    image_paths     TEXT,
    notes           TEXT,
    background      TEXT,
    bible_sub_text  TEXT,
    song_title      TEXT,
    no_spacer       INTEGER,
    image_source_path TEXT,
    media           TEXT,
    song_uid        TEXT,
    song_extra_lyrics TEXT,
    bible_extra_text TEXT,
    blank_extra_text TEXT,
    song_chord_lyrics TEXT,
    song_chord_key TEXT,
    song_transpose INTEGER,
    song_chord_accidental TEXT,
    item_group TEXT,
    page_format TEXT,
    song_form TEXT,
    song_display_title TEXT,
    song_part INTEGER,
    bible_verse_range TEXT
  )
''');
  await db.execute(_createSongTranslations);
  await db.execute(_createTranslationTombstones);
}

/// 곡의 보조 언어 가사. 곡 id 가 아니라 **제목**을 키로 쓴다 —
/// `replaceAllSongs` 가 전체 삭제 후 재삽입이라 id 는 임포트마다 바뀐다.
/// '영어'는 `praise_songs.english_lyrics` 가 그대로 맡으므로 여기 없다.
const _createSongTranslations = '''
  CREATE TABLE IF NOT EXISTS song_translations (
    song_title TEXT NOT NULL,
    language   TEXT NOT NULL,
    lyrics     TEXT NOT NULL,
    updated_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (song_title, language)
  )
''';

/// 지운 보조 가사. 보조 가사는 곡이 아니라 (제목, 언어)에 묶여 있으므로 따로 동기화한다.
const _createTranslationTombstones = '''
  CREATE TABLE IF NOT EXISTS translation_tombstones (
    song_title TEXT NOT NULL,
    language   TEXT NOT NULL,
    deleted_at INTEGER NOT NULL,
    PRIMARY KEY (song_title, language)
  )
''';

// ── 곡 동기화 (공유 드라이브) ─────────────────────────────────────────
//
// 곡 id 는 PC 마다 다르고 임포트마다 바뀌므로, PC 사이에서 같은 곡을 가리키는
// 데는 `uid`(무작위 32자 hex)를 쓴다. `updated_at`(ms) 이 큰 쪽이 이긴다.

const _createSongUidIndex =
    'CREATE INDEX IF NOT EXISTS idx_praise_songs_uid ON praise_songs(uid)';

/// 지운 곡. 다른 PC 에 "이 곡은 지웠다"를 알려야 하므로 행을 지워도 uid 는 남긴다.
/// `content_hash`(제목·가사 해시)는 다른 PC 가 따로 가져온 같은 곡을 알아보는 데 쓴다 —
/// 동기화를 켜기 전에 지운 곡이 다른 PC 의 같은 곡으로 되살아나지 않게.
const _createSongTombstones = '''
  CREATE TABLE IF NOT EXISTS song_tombstones (
    uid          TEXT PRIMARY KEY,
    deleted_at   INTEGER NOT NULL,
    content_hash TEXT
  )
''';

/// 두 PC 가 따로 가져온 같은 곡(제목·가사가 똑같음)은 작은 uid 하나로 합친다.
/// 큰 쪽 uid → 작은 쪽 uid. 다른 PC 의 파일에 옛 uid 가 아직 남아 있어도 따라가게.
const _createSongUidAliases = '''
  CREATE TABLE IF NOT EXISTS song_uid_aliases (
    alias TEXT PRIMARY KEY,
    uid   TEXT NOT NULL
  )
''';

final _uidRandom = Random.secure();

/// 곡 동기화·콘티 클라우드용 uid. 무작위 128비트 hex.
String newSongUid() => List.generate(
  16,
  (_) => _uidRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// uid 가 없는 곡·콘티에 uid 를 준다(마이그레이션 + 예전 경로로 들어온 행).
/// 콘티 uid 는 클라우드에 올린 파일 이름이다(같은 콘티를 다시 올리면 덮어쓴다).
Future<void> fillMissingSyncUids(DatabaseExecutor db) async {
  for (final row in await db.query(
    'praise_songs',
    columns: ['id'],
    where: 'uid IS NULL',
  )) {
    await db.update(
      'praise_songs',
      {'uid': newSongUid()},
      where: 'id = ?',
      whereArgs: [row['id']],
    );
  }
  for (final row in await db.query(
    'worship_contis',
    columns: ['id'],
    where: 'uid IS NULL',
  )) {
    await db.update(
      'worship_contis',
      {'uid': newSongUid()},
      where: 'id = ?',
      whereArgs: [row['id']],
    );
  }
}

/// 이미 그 컬럼이 있으면 조용히 건너뛴다. `user_version`이 실제 스키마보다
/// 뒤처진 DB(예: 예전 업그레이드가 중간에 실패해 롤백된 경우)를 다시 열어도
/// "duplicate column name"으로 죽지 않고 스스로 맞춰진다.
Future<void> _addColumnIfMissing(
  DatabaseExecutor db,
  String table,
  String column,
  String ddl,
) async {
  final columns = await db.rawQuery('PRAGMA table_info($table)');
  final exists = columns.any((c) => c['name'] == column);
  if (!exists) {
    await db.execute(ddl);
  }
}

/// [oldVersion] 에서 현재 스키마까지 올린다. 각 단계는 앞 단계가 이미 돈 것을 전제한다.
Future<void> upgradePraiseSchema(DatabaseExecutor db, int oldVersion) async {
  if (oldVersion < 2) {
    await _addColumnIfMissing(
      db,
      'praise_songs',
      'english_lyrics',
      "ALTER TABLE praise_songs ADD COLUMN english_lyrics TEXT NOT NULL DEFAULT ''",
    );
  }
  if (oldVersion < 3) {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS bible_verses (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      bible_version TEXT NOT NULL DEFAULT '기본',
      book_name TEXT NOT NULL,
      chapter INTEGER NOT NULL,
      verse INTEGER NOT NULL,
      text TEXT NOT NULL
    )
  ''');
  }
  if (oldVersion < 4) {
    final columns = await db.rawQuery('PRAGMA table_info(bible_verses)');
    final hasVersion = columns.any(
      (column) => column['name'] == 'bible_version',
    );
    if (!hasVersion) {
      await db.execute(
        "ALTER TABLE bible_verses ADD COLUMN bible_version TEXT NOT NULL DEFAULT '기본'",
      );
    }
    await db.execute('DROP INDEX IF EXISTS idx_bible_book');
    await db.execute('DROP INDEX IF EXISTS idx_bible_ch');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bible_version ON bible_verses(bible_version)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bible_book ON bible_verses(bible_version, book_name)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bible_ch ON bible_verses(bible_version, book_name, chapter)',
    );
  }
  if (oldVersion < 5) {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS worship_contis (
      id         INTEGER PRIMARY KEY AUTOINCREMENT,
      name       TEXT    NOT NULL,
      created_at INTEGER NOT NULL
    )
  ''');
    await db.execute('''
    CREATE TABLE IF NOT EXISTS worship_conti_items (
      id              INTEGER PRIMARY KEY AUTOINCREMENT,
      conti_id        INTEGER NOT NULL REFERENCES worship_contis(id) ON DELETE CASCADE,
      position        INTEGER NOT NULL,
      item_type       TEXT    NOT NULL,
      song_id         INTEGER,
      bible_reference TEXT,
      bible_text      TEXT
    )
  ''');
  }
  if (oldVersion < 6) {
    // \n###\n 구분자 → \n\n 형식으로 일괄 변환
    final songs = await db.query(
      'praise_songs',
      columns: ['id', 'lyrics', 'english_lyrics'],
    );
    for (final row in songs) {
      final id = row['id'] as int;
      await db.update(
        'praise_songs',
        {
          'lyrics': _migratePageFormat(row['lyrics'] as String? ?? ''),
          'english_lyrics': _migratePageFormat(
            row['english_lyrics'] as String? ?? '',
          ),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }
  if (oldVersion < 7) {
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'song_lyrics',
      "ALTER TABLE worship_conti_items ADD COLUMN song_lyrics TEXT",
    );
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'song_english_lyrics',
      "ALTER TABLE worship_conti_items ADD COLUMN song_english_lyrics TEXT",
    );
  }
  if (oldVersion < 8) {
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'blank_text',
      "ALTER TABLE worship_conti_items ADD COLUMN blank_text TEXT",
    );
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'blank_english_text',
      "ALTER TABLE worship_conti_items ADD COLUMN blank_english_text TEXT",
    );
  }
  if (oldVersion < 9) {
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'image_source',
      "ALTER TABLE worship_conti_items ADD COLUMN image_source TEXT",
    );
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'image_paths',
      "ALTER TABLE worship_conti_items ADD COLUMN image_paths TEXT",
    );
  }
  if (oldVersion < 10) {
    // 발표자 보기의 슬라이드 메모. {"페이지번호": "메모"} JSON.
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'notes',
      "ALTER TABLE worship_conti_items ADD COLUMN notes TEXT",
    );
  }
  if (oldVersion < 11) {
    // 항목별 배경 오버라이드. {"color": "#RRGGBB", "image_path": "..."} JSON.
    // 비어 있으면 전역 디자인의 배경을 그대로 쓴다.
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'background',
      "ALTER TABLE worship_conti_items ADD COLUMN background TEXT",
    );
  }
  if (oldVersion < 12) {
    // 다국어: 곡의 보조 언어 가사 + 성경 보조 역본 본문.
    await db.execute(_createSongTranslations);
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'bible_sub_text',
      "ALTER TABLE worship_conti_items ADD COLUMN bible_sub_text TEXT",
    );
  }
  if (oldVersion < 13) {
    // 곡 제목 스냅샷. 다른 PC 로 옮긴 콘티는 song_id 가 그쪽 DB 와 안 맞아 제목을 여기서 읽는다.
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'song_title',
      "ALTER TABLE worship_conti_items ADD COLUMN song_title TEXT",
    );
  }
  if (oldVersion < 14) {
    // 1 이면 이 항목 뒤 자동 여백을 넣지 않는다(곡 중간에 붙여 넣은 페이지 등).
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'no_spacer',
      "ALTER TABLE worship_conti_items ADD COLUMN no_spacer INTEGER",
    );
  }
  if (oldVersion < 15) {
    // 외부 PPT 항목의 원본 파일 경로. 'PowerPoint 에서 수정' 후 다시 굽는 데 쓴다.
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'image_source_path',
      "ALTER TABLE worship_conti_items ADD COLUMN image_source_path TEXT",
    );
  }
  if (oldVersion < 16) {
    // 동영상·음악·유튜브 페이지(빈 페이지 + 미디어). SlideMedia JSON.
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'media',
      "ALTER TABLE worship_conti_items ADD COLUMN media TEXT",
    );
  }
  if (oldVersion < 17) {
    // 곡·콘티 동기화: PC 사이 식별자 + 고친 시각 + 지운 기록.
    await _addColumnIfMissing(
      db,
      'praise_songs',
      'uid',
      'ALTER TABLE praise_songs ADD COLUMN uid TEXT',
    );
    await _addColumnIfMissing(
      db,
      'praise_songs',
      'updated_at',
      'ALTER TABLE praise_songs ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(_createSongUidIndex);
    await db.execute(_createSongTombstones);
    await _addColumnIfMissing(
      db,
      'song_tombstones',
      'content_hash',
      'ALTER TABLE song_tombstones ADD COLUMN content_hash TEXT',
    );
    await db.execute(_createSongUidAliases);
    await _addColumnIfMissing(
      db,
      'worship_contis',
      'uid',
      'ALTER TABLE worship_contis ADD COLUMN uid TEXT',
    );
    await _addColumnIfMissing(
      db,
      'song_translations',
      'updated_at',
      'ALTER TABLE song_translations ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(_createTranslationTombstones);
    // 콘티 곡 항목의 곡 uid. 다른 PC 로 넘길 때, 그 곡이 이 PC 에서 지워졌어도 링크를 잃지 않게.
    await _addColumnIfMissing(
      db,
      'worship_conti_items',
      'song_uid',
      'ALTER TABLE worship_conti_items ADD COLUMN song_uid TEXT',
    );
    await fillMissingSyncUids(db);
  }
  if (oldVersion < 18) {
    // 추가 보조 언어(관객 화면 세 번째 줄) 스냅샷. 곡·성경·빈 페이지 항목마다.
    for (final column in const [
      'song_extra_lyrics',
      'bible_extra_text',
      'blank_extra_text',
    ]) {
      await _addColumnIfMissing(
        db,
        'worship_conti_items',
        column,
        'ALTER TABLE worship_conti_items ADD COLUMN $column TEXT',
      );
    }
  }
  if (oldVersion < 19) {
    // 스냅샷이 빈 옛 곡 항목을 지금 곡으로 굳힌다. 불러올 때 라이브러리 곡을 따라가지 않게.
    await freezeContiSongSnapshots(db);
  }
  if (oldVersion < 20) {
    // 코드 가사(싱어·발표자 화면 전용). 곡: 코드 글·원래 조·코드 시각(곡 updated_at 과 따로).
    // 콘티 항목: 코드 스냅샷·원래 조·조 바꾸기·♯/♭ 선호. 데이터 변환은 없다(NULL = 코드 없음).
    for (final (column, type) in const [
      ('chord_lyrics', 'TEXT'),
      ('chord_key', 'TEXT'),
      ('chord_updated_at', 'INTEGER NOT NULL DEFAULT 0'),
    ]) {
      await _addColumnIfMissing(
        db,
        'praise_songs',
        column,
        'ALTER TABLE praise_songs ADD COLUMN $column $type',
      );
    }
    for (final (column, type) in const [
      ('song_chord_lyrics', 'TEXT'),
      ('song_chord_key', 'TEXT'),
      ('song_transpose', 'INTEGER'),
      ('song_chord_accidental', 'TEXT'),
    ]) {
      await _addColumnIfMissing(
        db,
        'worship_conti_items',
        column,
        'ALTER TABLE worship_conti_items ADD COLUMN $column $type',
      );
    }
  }
}

/// 콘티 항목 그룹 이름 칸(`item_group`, NULL = 그룹 없음). 스키마 버전을 올리지 않으려고
/// DB 를 열 때마다 없으면 더한다 — 옛 앱은 모르는 칸을 그냥 지나가므로 새 DB 를 그대로 연다.
Future<void> ensureItemGroupColumn(DatabaseExecutor db) => _addColumnIfMissing(
  db,
  'worship_conti_items',
  'item_group',
  'ALTER TABLE worship_conti_items ADD COLUMN item_group TEXT',
);

/// 콘티 항목 페이지별 글자 서식 칸(`page_format`, JSON, NULL = 서식 없음). [ensureItemGroupColumn] 과 같은 방식.
Future<void> ensurePageFormatColumn(DatabaseExecutor db) => _addColumnIfMissing(
  db,
  'worship_conti_items',
  'page_format',
  'ALTER TABLE worship_conti_items ADD COLUMN page_format TEXT',
);

/// 콘티 곡 항목의 표시 제목 칸(`song_display_title`, NULL = 곡 제목 그대로). [ensureItemGroupColumn] 과 같은 방식.
Future<void> ensureSongDisplayTitleColumn(DatabaseExecutor db) =>
    _addColumnIfMissing(
      db,
      'worship_conti_items',
      'song_display_title',
      'ALTER TABLE worship_conti_items ADD COLUMN song_display_title TEXT',
    );

/// 나뉜 곡 묶음 칸(`song_part`, 콘티 안 묶음 번호 1부터, NULL = 묶음 없음). [ensureItemGroupColumn] 과 같은 방식.
Future<void> ensureSongPartColumn(DatabaseExecutor db) => _addColumnIfMissing(
  db,
  'worship_conti_items',
  'song_part',
  'ALTER TABLE worship_conti_items ADD COLUMN song_part INTEGER',
);

/// 성경 항목을 담을 때 함께 고른 절 전체 칸(`bible_verse_range`, 예 `1-10`). [ensureItemGroupColumn] 과 같은 방식.
Future<void> ensureBibleVerseRangeColumn(DatabaseExecutor db) =>
    _addColumnIfMissing(
      db,
      'worship_conti_items',
      'bible_verse_range',
      'ALTER TABLE worship_conti_items ADD COLUMN bible_verse_range TEXT',
    );

/// 콘티 그룹 배경·배경 음악 칸(`worship_contis.group_styles`, JSON `{경로: GroupStyle}`, NULL = 없음).
/// [ensureItemGroupColumn] 과 같은 방식.
Future<void> ensureGroupStylesColumn(DatabaseExecutor db) =>
    _addColumnIfMissing(
      db,
      'worship_contis',
      'group_styles',
      'ALTER TABLE worship_contis ADD COLUMN group_styles TEXT',
    );

/// 송폼(페이지별 구성 라벨) 칸: 곡 `song_form`(JSON)·`song_form_updated_at`, 콘티 항목 `song_form` 스냅샷.
/// 스키마 버전은 20 그대로 — [ensureItemGroupColumn] 과 같이 열 때마다 없으면 더한다.
Future<void> ensureSongFormColumns(DatabaseExecutor db) async {
  await _addColumnIfMissing(
    db,
    'praise_songs',
    'song_form',
    'ALTER TABLE praise_songs ADD COLUMN song_form TEXT',
  );
  await _addColumnIfMissing(
    db,
    'praise_songs',
    'song_form_updated_at',
    'ALTER TABLE praise_songs ADD COLUMN song_form_updated_at INTEGER NOT NULL DEFAULT 0',
  );
  await _addColumnIfMissing(
    db,
    'worship_conti_items',
    'song_form',
    'ALTER TABLE worship_conti_items ADD COLUMN song_form TEXT',
  );
}

/// 곡 항목 중 스냅샷 칸(제목·가사·영어 가사·uid)이 빈 행을 그 곡의 지금 값으로 채운다.
Future<void> freezeContiSongSnapshots(DatabaseExecutor db) async {
  final columns = {
    for (final c in await db.rawQuery('PRAGMA table_info(worship_conti_items)'))
      c['name'] as String,
  };
  if (!columns.containsAll(const ['item_type', 'song_id'])) return;
  const songExists = '''EXISTS (SELECT 1 FROM praise_songs s
                    WHERE s.id = worship_conti_items.song_id)''';
  // 영어 가사를 가사보다 먼저 본다: 가사 스냅샷이 이미 있던 행은 예전 불러오기처럼 '' 로 둔다.
  // 지금 영어 가사를 채우면 옛 원본 가사와 새 보조 가사가 섞인다.
  if (columns.containsAll(const ['song_lyrics', 'song_english_lyrics'])) {
    await db.execute('''
      UPDATE worship_conti_items
      SET song_english_lyrics = CASE
        WHEN song_lyrics IS NOT NULL THEN ''
        ELSE (SELECT s.english_lyrics FROM praise_songs s
              WHERE s.id = worship_conti_items.song_id)
      END
      WHERE item_type = 'song' AND song_english_lyrics IS NULL
        AND (song_lyrics IS NOT NULL OR (song_id IS NOT NULL AND $songExists))
    ''');
  }
  for (final (column, source) in const [
    ('song_title', 'title'),
    ('song_lyrics', 'lyrics'),
    ('song_uid', 'uid'),
  ]) {
    if (!columns.contains(column)) continue;
    await db.execute('''
      UPDATE worship_conti_items
      SET $column = (SELECT s.$source FROM praise_songs s
                     WHERE s.id = worship_conti_items.song_id)
      WHERE item_type = 'song' AND song_id IS NOT NULL AND $column IS NULL
        AND $songExists
    ''');
  }
}

// \n###\n 구분자를 \n\n 형식으로 변환 (버전 6 마이그레이션용).
String _migratePageFormat(String stored) {
  if (!stored.contains('###')) return stored;
  final pages = stored.split('###').map((p) => p.trim()).toList();
  while (pages.isNotEmpty && pages.last.isEmpty) {
    pages.removeLast();
  }
  return pages.join('\n\n');
}
