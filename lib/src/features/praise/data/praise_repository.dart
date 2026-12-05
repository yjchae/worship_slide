import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../bible/domain/bible_text_search.dart';
import '../domain/chord_lyrics.dart';
import '../domain/song_form.dart';
import '../domain/praise_song.dart';
import 'praise_database.dart';
import 'sync_snapshot.dart';

class ImportSongsResult {
  const ImportSongsResult({
    required this.insertedCount,
    required this.skippedCount,
    this.updatedCount = 0,
  });

  final int insertedCount;
  final int skippedCount;

  /// 같은 곡인데 원본/보조 가사 나누기만 달라져서 기존 곡을 고친 수.
  final int updatedCount;
}

/// 원본 + 보조 가사의 줄 모음(순서·빈 줄 무시). 나누기만 다른 같은 곡이면 같다.
// 공백·줄바꿈을 뺀 글자 모음(순서 무시). 줄을 나누는 규칙이 바뀌어도
// (원본/보조 나누기, 문단 안 줄바꿈 살리기) 같은 가사면 같게 나온다.
String _allLyricLines(String lyrics, String englishLyrics) =>
    ('$lyrics$englishLyrics'.replaceAll(RegExp(r'\s'), '').split('')..sort())
        .join();

class PraiseRepository {
  PraiseRepository({PraiseDatabase? database})
    : _databaseProvider = database ?? PraiseDatabase.instance;

  final PraiseDatabase _databaseProvider;

  /// 곡·보조 가사가 바뀔 때마다 부른다. 곡 동기화가 공유 폴더에 다시 쓰는 신호.
  void Function()? onSongsChanged;

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  /// 고치거나 지운 시각. 그 곡의 지금 시각([previous])보다 늘 늦게 찍는다 — 시계가 앞선 PC 에서 온
  /// 곡을 이 PC 에서 고치거나 지웠는데 시각이 더 일러서 다음 합치기에 되돌아가지 않게.
  static int _after(Object? previous, int now) =>
      previous is int && previous >= now ? previous + 1 : now;

  /// 새로 넣는 곡의 행. 동기화용 uid 와 고친 시각을 붙인다.
  static Map<String, Object?> _newSongRow(PraiseSong song, int now) =>
      song.toMap()
        ..remove('id')
        ..['uid'] = newSongUid()
        ..['updated_at'] = now;

  static const _tombstoneColumns = [
    'uid',
    'updated_at',
    'title',
    'lyrics',
    'english_lyrics',
  ];

  /// 지운 곡을 다른 PC 에 알리려고 uid 와 내용 해시를 남긴다.
  /// [rows] 에는 [_tombstoneColumns] 가 있어야 한다.
  static Future<void> _addTombstones(
    DatabaseExecutor txn,
    Iterable<Map<String, Object?>> rows,
    int now,
  ) async {
    for (final row in rows) {
      final uid = row['uid'] as String?;
      if (uid == null) continue;
      await txn.insert('song_tombstones', {
        'uid': uid,
        'deleted_at': _after(row['updated_at'], now),
        'content_hash': SyncSong.contentHashOf(
          row['title'] as String,
          row['lyrics'] as String,
          (row['english_lyrics'] as String?) ?? '',
        ),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// 같은 제목·가사의 곡은 uid 를 그대로 쓴다 — 전체 교체가 다른 PC 에서
  /// "모든 곡 삭제 + 새로 추가"로 번지지 않게.
  Future<void> replaceAllSongs(
    List<PraiseSong> songs, {
    Future<void> Function(int savedCount)? onSongSaved,
  }) async {
    final db = await _databaseProvider.database;
    final now = _now();
    await db.transaction((txn) async {
      final old = await txn.query(
        'praise_songs',
        columns: [
          'uid',
          'updated_at',
          'file_name',
          'title',
          'lyrics',
          'english_lyrics',
          'chord_lyrics',
          'chord_key',
          'chord_updated_at',
          'song_form',
          'song_form_updated_at',
        ],
      );
      String keyOf(Object? title, Object? lyrics, Object? english) =>
          SyncSong.contentKeyOf(
            title as String,
            lyrics as String,
            (english as String?) ?? '',
          );
      final reusable = <String, List<Map<String, Object?>>>{};
      for (final row in old) {
        reusable
            .putIfAbsent(
              keyOf(row['title'], row['lyrics'], row['english_lyrics']),
              () => [],
            )
            .add(row);
      }
      await txn.delete('praise_songs');
      var savedCount = 0;
      for (final song in songs) {
        final row = _newSongRow(song, now);
        final same =
            reusable[keyOf(song.title, song.lyrics, song.englishLyrics)];
        if (same != null && same.isNotEmpty) {
          final kept = same.removeLast();
          row['uid'] = kept['uid'] ?? row['uid'];
          // 코드는 곡 행에 붙어 있어 지우면 같이 사라진다 — 같은 곡이면 옮겨 준다(§3-4).
          for (final c in const [
            'chord_lyrics',
            'chord_key',
            'chord_updated_at',
            'song_form',
            'song_form_updated_at',
          ]) {
            if (kept[c] != null) row[c] = kept[c];
          }
          // 파일 이름만 바뀌었으면 고친 것으로 친다 — 옛 시각이면 다른 PC 의 옛 이름에 진다.
          if (kept['file_name'] == song.fileName) {
            row['updated_at'] = kept['updated_at'] ?? now;
          }
        }
        await txn.insert('praise_songs', row);
        savedCount += 1;
        if (onSongSaved != null) {
          await onSongSaved(savedCount);
        }
      }
      await _addTombstones(txn, reusable.values.expand((rows) => rows), now);
    });
    onSongsChanged?.call();
  }

  Future<ImportSongsResult> addNewSongs(
    List<PraiseSong> songs, {
    Future<void> Function(int savedCount, int skippedCount)? onProgress,
  }) async {
    final db = await _databaseProvider.database;
    final now = _now();
    final result = await db.transaction((txn) async {
      var insertedCount = 0;
      var skippedCount = 0;
      var updatedCount = 0;
      for (final song in songs) {
        final existing = await txn.query(
          'praise_songs',
          columns: [
            'id',
            'lyrics',
            'english_lyrics',
            'updated_at',
            'chord_lyrics',
            'chord_updated_at',
          ],
          where: 'title = ?',
          whereArgs: [song.title],
        );
        final newLines = _allLyricLines(song.lyrics, song.englishLyrics);
        // 가사 줄은 그대로인데 원본/보조로 나눈 결과만 다르면(가져오기 규칙이 바뀜)
        // 새 곡을 만들지 않고 기존 곡을 고친다.
        final resplit = existing.where(
          (row) =>
              _allLyricLines(
                row['lyrics'] as String,
                (row['english_lyrics'] as String?) ?? '',
              ) ==
              newLines,
        );
        if (existing.any(
          (row) =>
              row['lyrics'] == song.lyrics &&
              (row['english_lyrics'] ?? '') == song.englishLyrics,
        )) {
          skippedCount += 1;
        } else if (resplit.isNotEmpty) {
          final row = resplit.first;
          final values = <String, Object?>{
            'lyrics': song.lyrics,
            'english_lyrics': song.englishLyrics,
            'updated_at': _after(row['updated_at'], now),
          };
          // 코드는 확실할 때만 다시 맞춰 저장한다. 아니면 옛 글 그대로(어긋남으로 보인다, §3-5).
          final chord = row['chord_lyrics'] as String?;
          if (chord != null && chord.isNotEmpty) {
            final realigned = realignChords(chord, song.lyrics);
            if (realigned.confident && realigned.chordText != chord) {
              values['chord_lyrics'] = realigned.chordText.isEmpty
                  ? null
                  : realigned.chordText;
              values['chord_updated_at'] = _after(row['chord_updated_at'], now);
            }
          }
          await txn.update(
            'praise_songs',
            values,
            where: 'id = ?',
            whereArgs: [row['id']],
          );
          updatedCount += 1;
        } else if (existing.any((row) => row['lyrics'] == song.lyrics)) {
          skippedCount += 1;
        } else {
          await txn.insert('praise_songs', _newSongRow(song, now));
          insertedCount += 1;
        }
        if (onProgress != null) {
          await onProgress(insertedCount, skippedCount);
        }
      }
      return ImportSongsResult(
        insertedCount: insertedCount,
        skippedCount: skippedCount,
        updatedCount: updatedCount,
      );
    });
    if (result.insertedCount > 0 || result.updatedCount > 0) {
      onSongsChanged?.call();
    }
    return result;
  }

  Future<void> clearAllSongs() async {
    final db = await _databaseProvider.database;
    await db.transaction((txn) async {
      await _addTombstones(
        txn,
        await txn.query('praise_songs', columns: _tombstoneColumns),
        _now(),
      );
      await txn.delete('praise_songs');
    });
    onSongsChanged?.call();
  }

  Future<void> deleteSongsByIds(List<int> ids) async {
    if (ids.isEmpty) {
      return;
    }

    final db = await _databaseProvider.database;
    final placeholders = List.filled(ids.length, '?').join(', ');
    await db.transaction((txn) async {
      await _addTombstones(
        txn,
        await txn.query(
          'praise_songs',
          columns: _tombstoneColumns,
          where: 'id IN ($placeholders)',
          whereArgs: ids,
        ),
        _now(),
      );
      await txn.delete(
        'praise_songs',
        where: 'id IN ($placeholders)',
        whereArgs: ids,
      );
    });
    onSongsChanged?.call();
  }

  Future<List<PraiseSong>> searchSongs(
    String query, {
    bool searchInTitle = true,
    bool searchInLyrics = true,
  }) async {
    final db = await _databaseProvider.database;
    // 띄어쓰기는 무시한다: 검색어도 제목·가사도 공백(줄바꿈 포함)을 모두 빼고 비교한다.
    final compact = bibleIgnoredSpaces.fold(
      query,
      (q, s) => q.replaceAll(s, ''),
    );
    final List<Map<String, Object?>> rows;
    if (compact.isEmpty) {
      rows = await db.query('praise_songs', orderBy: 'title COLLATE NOCASE');
    } else if (!searchInTitle && !searchInLyrics) {
      return [];
    } else {
      final conditions = [
        if (searchInTitle) "${compactSqlOf('title')} LIKE ? ESCAPE '\\'",
        if (searchInLyrics) "${compactSqlOf('lyrics')} LIKE ? ESCAPE '\\'",
      ];
      final pattern = '%${escapeLike(compact)}%';
      rows = await db.query(
        'praise_songs',
        where: conditions.join(' OR '),
        whereArgs: [for (final _ in conditions) pattern],
        orderBy: 'title COLLATE NOCASE',
      );
    }

    return rows.map(PraiseSong.fromMap).toList();
  }

  /// id 로 곡을 읽는다(검색 결과와 상관없이). 없는 id 는 결과에 없다.
  Future<Map<int, PraiseSong>> songsByIds(Iterable<int> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return const {};
    final db = await _databaseProvider.database;
    final result = <int, PraiseSong>{};
    // SQLite 인자 상한(999)을 넘지 않게 나눠 읽는다.
    for (var start = 0; start < list.length; start += 500) {
      final chunk = list.sublist(start, (start + 500).clamp(0, list.length));
      final rows = await db.query(
        'praise_songs',
        where: 'id IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final row in rows) {
        final song = PraiseSong.fromMap(row);
        if (song.id != null) result[song.id!] = song;
      }
    }
    return result;
  }

  /// 새 곡을 넣고 그 id 를 돌려준다(코드는 이어서 [saveChords], 송폼은 [saveSongForm] 으로).
  Future<int> insertSong(PraiseSong song) async {
    final db = await _databaseProvider.database;
    final id = await db.insert('praise_songs', _newSongRow(song, _now()));
    onSongsChanged?.call();
    return id;
  }

  /// 곡의 코드 글·원래 조를 저장한다. **코드를 DB 에 쓰는 길은 이것 하나다**(§3-4) —
  /// [updateSong]·[insertSong] 은 코드 칸을 모른다. '' 는 null(코드 없음)로 저장한다.
  /// 바뀐 게 없으면 아무것도 안 한다. 코드 시각만 올리고 곡 `updated_at` 은 그대로다(동기화 §3-8).
  Future<void> saveChords(
    int songId, {
    required String? chordLyrics,
    required String? chordKey,
  }) async {
    final db = await _databaseProvider.database;
    final text = chordLyrics == null || chordLyrics.isEmpty
        ? null
        : chordLyrics;
    final key = chordKey == null || chordKey.isEmpty ? null : chordKey;
    final changed = await db.transaction((txn) async {
      final current = await txn.query(
        'praise_songs',
        columns: ['chord_lyrics', 'chord_key', 'chord_updated_at'],
        where: 'id = ?',
        whereArgs: [songId],
        limit: 1,
      );
      if (current.isEmpty) return false;
      final row = current.first;
      if (row['chord_lyrics'] == text && row['chord_key'] == key) return false;
      await txn.update(
        'praise_songs',
        {
          'chord_lyrics': text,
          'chord_key': key,
          'chord_updated_at': _after(row['chord_updated_at'], _now()),
        },
        where: 'id = ?',
        whereArgs: [songId],
      );
      return true;
    });
    if (changed) onSongsChanged?.call();
  }

  /// 곡의 송폼(페이지별 구성 라벨)을 저장한다. **송폼을 DB 에 쓰는 길은 이것 하나다** —
  /// [updateSong]·[insertSong] 은 송폼 칸을 모른다([saveChords] 와 같다). 라벨이 없으면 null 로 비운다.
  /// 바뀐 게 없으면 아무것도 안 한다. 송폼 시각만 올리고 곡 `updated_at` 은 그대로다.
  Future<void> saveSongForm(int songId, SongForm? form) async {
    final db = await _databaseProvider.database;
    final text = SongForm.encode(form);
    final changed = await db.transaction((txn) async {
      final current = await txn.query(
        'praise_songs',
        columns: ['song_form', 'song_form_updated_at'],
        where: 'id = ?',
        whereArgs: [songId],
        limit: 1,
      );
      if (current.isEmpty) return false;
      final row = current.first;
      if (row['song_form'] == text) return false;
      await txn.update(
        'praise_songs',
        {
          'song_form': text,
          'song_form_updated_at': _after(row['song_form_updated_at'], _now()),
        },
        where: 'id = ?',
        whereArgs: [songId],
      );
      return true;
    });
    if (changed) onSongsChanged?.call();
  }

  Future<void> updateSong(PraiseSong song) async {
    final db = await _databaseProvider.database;
    // 바뀐 게 없으면 고친 시각을 올리지 않는다 — 열었다 그냥 저장한 옛 가사가
    // 다른 PC 에서 방금 고친 가사를 "더 최신"으로 덮지 않게.
    final current = await db.query(
      'praise_songs',
      where: 'id = ?',
      whereArgs: [song.id],
      limit: 1,
    );
    // 편집 화면은 fromMap 으로 읽은 곡(제목의 '(와이드 스크린)' 을 뗀 것)을 돌려주므로 같은 방법으로 읽어 비교한다.
    final before = current.isEmpty ? null : PraiseSong.fromMap(current.first);
    final unchanged =
        before != null &&
        before.fileName == song.fileName &&
        before.title == song.title &&
        before.lyrics == song.lyrics &&
        before.englishLyrics == song.englishLyrics;
    if (unchanged) return;
    await db.update(
      'praise_songs',
      song.toMap()
        ..remove('id')
        ..['updated_at'] = _after(current.firstOrNull?['updated_at'], _now()),
      where: 'id = ?',
      whereArgs: [song.id],
    );
    onSongsChanged?.call();
  }

  /// 지운 보조 가사를 다른 PC 에 알리려고 (제목, 언어)를 남긴다.
  static Future<void> _addTranslationTombstone(
    DatabaseExecutor txn,
    String title,
    String language,
    int now,
  ) => txn.insert('translation_tombstones', {
    'song_title': title,
    'language': language,
    'deleted_at': now,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  // ── 보조 언어 가사 ──────────────────────────────────────────────────
  //
  // '영어'는 praise_songs.english_lyrics 가 그대로 맡는다 (기본 보조 언어).
  // 그 외 언어만 song_translations 에 제목으로 묶어 둔다.

  static const defaultSubLanguage = '영어';

  Future<List<String>> getSubLanguages() async {
    final db = await _databaseProvider.database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT language FROM song_translations ORDER BY language',
    );
    return [
      defaultSubLanguage,
      ...rows
          .map((r) => r['language'] as String)
          .where((l) => l != defaultSubLanguage),
    ];
  }

  /// [language] 로 본 [song] 의 보조 가사. 없으면 빈 문자열.
  Future<String> subLyricsFor(PraiseSong song, String language) async {
    if (language == defaultSubLanguage) return song.englishLyrics;
    final db = await _databaseProvider.database;
    final rows = await db.query(
      'song_translations',
      columns: ['lyrics'],
      where: 'song_title = ? AND language = ?',
      whereArgs: [song.title, language],
      limit: 1,
    );
    return rows.isEmpty ? '' : rows.first['lyrics'] as String;
  }

  /// 곡 하나의 모든 보조 가사 (편집 화면용). 키는 언어 이름.
  Future<Map<String, String>> translationsForTitle(String title) async {
    final db = await _databaseProvider.database;
    final rows = await db.query(
      'song_translations',
      columns: ['language', 'lyrics'],
      where: 'song_title = ?',
      whereArgs: [title],
    );
    return {
      for (final r in rows) r['language'] as String: r['lyrics'] as String,
    };
  }

  /// 제목 → 가사 맵을 한 언어로 통째로 저장한다. 빈 가사는 삭제.
  Future<void> saveTranslations(
    String language,
    Map<String, String> lyricsByTitle,
  ) async {
    if (language == defaultSubLanguage) {
      throw ArgumentError('영어 가사는 praise_songs.english_lyrics 에 저장한다');
    }
    final db = await _databaseProvider.database;
    final now = _now();
    var changed = false;
    await db.transaction((txn) async {
      // 바뀐 것만 고친 시각을 올린다 — 그대로 둔 가사가 다른 PC 의 수정을 덮지 않게.
      final before = {
        for (final r in await txn.query(
          'song_translations',
          where: 'language = ?',
          whereArgs: [language],
        ))
          r['song_title'] as String: r,
      };
      for (final entry in lyricsByTitle.entries) {
        final old = before[entry.key];
        final at = _after(old?['updated_at'], now);
        if (entry.value.trim().isEmpty) {
          if (old == null) continue;
          await txn.delete(
            'song_translations',
            where: 'song_title = ? AND language = ?',
            whereArgs: [entry.key, language],
          );
          await _addTranslationTombstone(txn, entry.key, language, at);
          changed = true;
          continue;
        }
        if (old?['lyrics'] == entry.value) continue;
        changed = true;
        await txn.insert('song_translations', {
          'song_title': entry.key,
          'language': language,
          'lyrics': entry.value,
          'updated_at': at,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    if (changed) onSongsChanged?.call();
  }

  Future<int> countTranslations(String language) async {
    final db = await _databaseProvider.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM song_translations WHERE language = ?',
      [language],
    );
    final v = rows.first['c'];
    return v is int ? v : (v as num).toInt();
  }

  Future<void> deleteLanguage(String language) async {
    final db = await _databaseProvider.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'song_translations',
        columns: ['song_title', 'updated_at'],
        where: 'language = ?',
        whereArgs: [language],
      );
      final now = _now();
      for (final row in rows) {
        await _addTranslationTombstone(
          txn,
          row['song_title'] as String,
          language,
          _after(row['updated_at'], now),
        );
      }
      await txn.delete(
        'song_translations',
        where: 'language = ?',
        whereArgs: [language],
      );
    });
    onSongsChanged?.call();
  }

  // ── 곡 모음 파일 (다른 PC 와 합치기) ────────────────────────────────

  static const songBundleFormat = 'worship_slides_songs';

  /// 제목 비교용. 띄어쓰기·대소문자만 다른 제목은 같은 곡으로 본다.
  static String normalizeTitle(String title) =>
      title.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  /// 모든 곡 + 보조 언어 가사를 JSON 으로 옮길 수 있는 맵으로.
  Future<Map<String, Object?>> exportSongBundle() async {
    final db = await _databaseProvider.database;
    final songs = await db.query(
      'praise_songs',
      orderBy: 'title COLLATE NOCASE',
    );
    final translations = await db.query('song_translations');
    final byTitle = <String, Map<String, String>>{};
    for (final row in translations) {
      byTitle.putIfAbsent(
        row['song_title'] as String,
        () => {},
      )[row['language'] as String] = row['lyrics'] as String;
    }
    return {
      'format': songBundleFormat,
      'version': 1,
      'songs': [
        for (final row in songs)
          {
            'title': row['title'],
            'file_name': row['file_name'],
            'lyrics': row['lyrics'],
            'english_lyrics': row['english_lyrics'] ?? '',
            if (row['chord_lyrics'] != null)
              'chord_lyrics': row['chord_lyrics'],
            if (row['chord_key'] != null) 'chord_key': row['chord_key'],
            'translations': byTitle[row['title']] ?? const {},
          },
      ],
    };
  }

  /// 곡 모음 파일을 합친다. **같은 제목(띄어쓰기·대소문자 무시)의 곡은 새로 넣지 않는다.**
  /// 대신 기존 곡에 없는 보조 가사(비어 있던 영어, 없던 언어)만 채운다.
  /// 이미 있는 가사는 덮어쓰지 않는다.
  Future<SongBundleImportResult> importSongBundle(
    Map<String, Object?> bundle,
  ) async {
    final songs = bundle['songs'];
    if (bundle['format'] != songBundleFormat || songs is! List) {
      throw const FormatException('곡 모음 파일이 아닙니다.');
    }
    final db = await _databaseProvider.database;
    final now = _now();
    final result = await db.transaction((txn) async {
      // 정규화한 제목 → (DB 에 있는 실제 제목, 영어 가사가 비었는지, 원본 가사, 코드를 단 적 없는지)
      final existing =
          <
            String,
            ({
              int id,
              String title,
              bool noEnglish,
              String lyrics,
              bool noChords,
            })
          >{};
      for (final row in await txn.query('praise_songs')) {
        final title = row['title'] as String;
        existing.putIfAbsent(
          normalizeTitle(title),
          () => (
            id: row['id'] as int,
            title: title,
            noEnglish: ((row['english_lyrics'] as String?) ?? '')
                .trim()
                .isEmpty,
            lyrics: row['lyrics'] as String,
            noChords:
                row['chord_lyrics'] == null &&
                ((row['chord_updated_at'] as int?) ?? 0) == 0,
          ),
        );
      }

      var added = 0;
      var chordsAdded = 0;
      var skipped = 0;
      var subLyricsAdded = 0;
      for (final raw in songs) {
        if (raw is! Map) continue;
        final title = (raw['title'] as String? ?? '').trim();
        final lyrics = raw['lyrics'] as String? ?? '';
        if (title.isEmpty) continue;
        final english = raw['english_lyrics'] as String? ?? '';
        final rawChord = raw['chord_lyrics'];
        final chord = rawChord is String && rawChord.isNotEmpty
            ? rawChord
            : null;
        final rawKey = raw['chord_key'];
        final chordKey = rawKey is String && isKeyName(rawKey) ? rawKey : null;
        final key = normalizeTitle(title);
        final found = existing[key];

        final String dbTitle;
        if (found == null) {
          final id = await txn.insert('praise_songs', {
            'file_name': raw['file_name'] as String? ?? '',
            'title': title,
            'lyrics': lyrics,
            'english_lyrics': english,
            'uid': newSongUid(),
            'updated_at': now,
            'chord_lyrics': ?chord,
            if (chord != null && chordKey != null) 'chord_key': chordKey,
            if (chord != null) 'chord_updated_at': now,
          });
          existing[key] = (
            id: id,
            title: title,
            noEnglish: english.trim().isEmpty,
            lyrics: lyrics,
            noChords: chord == null,
          );
          if (chord != null) chordsAdded += 1;
          dbTitle = title;
          added += 1;
        } else {
          dbTitle = found.title;
          skipped += 1;
          if (found.noEnglish && english.trim().isNotEmpty) {
            await txn.rawUpdate(
              'UPDATE praise_songs SET english_lyrics = ?, '
              'updated_at = MAX(updated_at + 1, ?) WHERE id = ?',
              [english, now, found.id],
            );
            existing[key] = (
              id: found.id,
              title: found.title,
              noEnglish: false,
              lyrics: found.lyrics,
              noChords: found.noChords,
            );
            subLyricsAdded += 1;
          }
          // 이미 있는 곡의 코드는 덮지 않는다(QA M10). 코드를 단 적 없는 곡에, 가사가 똑같을 때만 채운다.
          final now2 = existing[key]!;
          if (chord != null &&
              now2.noChords &&
              chordsMatchLyrics(chord, now2.lyrics)) {
            await txn.rawUpdate(
              'UPDATE praise_songs SET chord_lyrics = ?, chord_key = ?, '
              'chord_updated_at = MAX(chord_updated_at + 1, ?) WHERE id = ?',
              [chord, chordKey, now, found.id],
            );
            existing[key] = (
              id: now2.id,
              title: now2.title,
              noEnglish: now2.noEnglish,
              lyrics: now2.lyrics,
              noChords: false,
            );
            chordsAdded += 1;
          }
        }

        final translations = raw['translations'];
        if (translations is! Map) continue;
        for (final entry in translations.entries) {
          final language = entry.key as String;
          final text = entry.value as String? ?? '';
          if (language == defaultSubLanguage || text.trim().isEmpty) continue;
          final id = await txn.insert('song_translations', {
            'song_title': dbTitle,
            'language': language,
            'lyrics': text,
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          if (id != 0) subLyricsAdded += 1;
        }
      }
      return SongBundleImportResult(
        addedCount: added,
        skippedCount: skipped,
        subLyricsAddedCount: subLyricsAdded,
        chordsAddedCount: chordsAdded,
      );
    });
    if (result.addedCount > 0 ||
        result.subLyricsAddedCount > 0 ||
        result.chordsAddedCount > 0) {
      onSongsChanged?.call();
    }
    return result;
  }

  Future<int> countSongs() async {
    final db = await _databaseProvider.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM praise_songs',
    );
    final value = result.first['count'];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return 0;
  }
}

class SongBundleImportResult {
  const SongBundleImportResult({
    required this.addedCount,
    required this.skippedCount,
    required this.subLyricsAddedCount,
    this.chordsAddedCount = 0,
  });

  /// 코드를 실어 온 곡 수(새 곡 + 코드가 없던 기존 곡에 채운 것).
  final int chordsAddedCount;

  /// 새로 넣은 곡.
  final int addedCount;

  /// 같은 제목이 이미 있어 넣지 않은 곡.
  final int skippedCount;

  /// 기존 곡에 새로 채운 보조 가사(영어·다른 언어) 수.
  final int subLyricsAddedCount;
}
