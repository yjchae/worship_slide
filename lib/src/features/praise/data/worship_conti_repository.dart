import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../domain/chord_lyrics.dart';
import '../domain/song_form.dart';
import '../domain/conti_tree.dart' show maxGroupDepth, songRuns;
import '../domain/page_element.dart' show pageVideoType;
import '../domain/group_style.dart';
import '../domain/page_format.dart';
import '../domain/praise_song.dart';
import '../domain/slide_background.dart';
import '../domain/slide_media.dart';
import '../domain/staging_item.dart';
import '../domain/worship_conti.dart';
import 'praise_database.dart';
import 'sync_snapshot.dart';

class LoadContiResult {
  const LoadContiResult({
    required this.items,
    required this.missingCount,
    this.notes = const {},
    this.backgrounds = const {},
    this.noSpacerUids = const {},
    this.itemGroups = const {},
    this.pageFormats = const {},
    this.songParts = const {},
    this.groupStyles = const {},
  });
  final List<({int uid, StagingItem item})> items;
  final int missingCount;
  // 발표자 보기 슬라이드 메모. 키는 '<uid>:<항목 안 페이지 번호>'.
  final Map<String, String> notes;
  // 항목별 배경 오버라이드. 키는 항목 uid. 없는 항목은 전역 배경을 쓴다.
  final Map<int, SlideBackground> backgrounds;
  // 뒤 자동 여백을 지운 항목 uid.
  final Set<int> noSpacerUids;
  // 항목 uid → 그룹 이름(정리된 값). 없는 항목은 그룹 없음.
  final Map<int, String> itemGroups;
  // 항목 uid → 페이지별 글자 서식. 서식 없는 항목은 없다.
  final Map<int, PageFormat> pageFormats;
  // 항목 uid → 곡 묶음 번호(그 묶음 첫 항목의 uid). 유효한 묶음의 조각만 있다.
  final Map<int, int> songParts;
  // 그룹 경로 → 그룹 배경·배경 음악. 지금 항목이 쓰는 경로(와 그 상위)만 남긴다.
  final Map<String, GroupStyle> groupStyles;
}

/// 저장·불러오기 공통: 키를 항목 그룹과 같은 규칙으로 정리하고 쓰이지 않는 경로는 버린다.
Map<String, GroupStyle> _usedGroupStyles(
  Map<String, GroupStyle> styles,
  Iterable<String> groupPaths,
) => pruneStyles({
  for (final e in styles.entries) ?normalizeItemGroup(e.key): e.value,
}, groupPaths);

/// 그룹 이름 정리: 앞뒤 공백 제거, 마디(글자 기준)마다 12자 초과는 자름, 빈 값 = null(그룹 없음).
/// `상위/하위` 경로(최대 [maxGroupDepth] 단, 빈 마디 없음)는 그대로 두고, 그 밖에 `/` 가 든 이름은
/// 평면 이름으로 보아 `/` 를 `／` 로 바꾼다.
String? normalizeItemGroup(String? name) {
  final t = name?.trim() ?? '';
  if (t.isEmpty) return null;
  String clip(String s) {
    final r = s.runes.toList();
    return r.length <= 12 ? s : String.fromCharCodes(r.take(12)).trim();
  }

  final segs = [for (final s in t.split('/')) s.trim()];
  if (segs.length > 1 &&
      segs.length <= maxGroupDepth &&
      segs.every((s) => s.isNotEmpty)) {
    return segs.map(clip).join('/');
  }
  return clip(t.replaceAll('/', '／'));
}

// 메모는 항목별로 {"페이지": "메모"} JSON 한 칸에 담는다.
String? encodeContiNotes(Map<String, String> notes, int uid) {
  final prefix = '$uid:';
  final forItem = <String, String>{
    for (final e in notes.entries)
      if (e.key.startsWith(prefix) && e.value.isNotEmpty)
        e.key.substring(prefix.length): e.value,
  };
  return forItem.isEmpty ? null : jsonEncode(forItem);
}

void decodeContiNotes(Object? stored, int uid, Map<String, String> out) {
  if (stored is! String || stored.isEmpty) return;
  try {
    final decoded = jsonDecode(stored);
    if (decoded is! Map) return;
    decoded.forEach((page, note) {
      if (note is String && note.isNotEmpty) out['$uid:$page'] = note;
    });
  } catch (_) {
    // 손상된 메모 때문에 콘티 자체를 못 불러오면 안 된다.
  }
}

class WorshipContiRepository {
  WorshipContiRepository({
    PraiseDatabase? database,
    Future<Directory> Function()? supportDirectory,
  }) : _db = database ?? PraiseDatabase.instance,
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final PraiseDatabase _db;

  /// 가져온 콘티의 이미지를 풀 곳의 바탕(Application Support). 테스트가 바꾼다.
  final Future<Directory> Function() _supportDirectory;

  /// 콘티를 저장한다. 반환값은 콘티 id.
  ///
  /// [overwriteUid] 를 주면 새로 만들지 않고 그 콘티의 이름·항목을 바꾼다(id·uid 는 그대로). 없는 uid 면
  /// [StateError]. `created_at` 은 '마지막 저장 시각'이 된다 — 시계가 앞선 PC 에서 받은 콘티도 앞으로만 간다.
  Future<int> saveConti(
    String name,
    List<({int uid, StagingItem item})> stagingItems, {
    Map<String, String> notes = const {},
    Map<int, SlideBackground> backgrounds = const {},
    Set<int> noSpacerUids = const {},
    Map<int, String> itemGroups = const {},
    Map<int, PageFormat> pageFormats = const {},
    Map<int, int> songParts = const {},
    Map<String, GroupStyle> groupStyles = const {},
    String? overwriteUid,
  }) async {
    final db = await _db.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final stylesJson = encodeGroupStyles(
      _usedGroupStyles(groupStyles, [
        for (final e in stagingItems) ?normalizeItemGroup(itemGroups[e.uid]),
      ]),
    );
    final savedId = await db.transaction((txn) async {
      final songIds = [
        for (final e in stagingItems)
          if (e.item case SongStagingItem(:final song) when song.id != null)
            song.id!,
      ];
      final songUids = <int, String>{
        if (songIds.isNotEmpty)
          for (final r in await txn.query(
            'praise_songs',
            columns: ['id', 'uid'],
            where: 'id IN (${List.filled(songIds.length, '?').join(', ')})',
            whereArgs: songIds,
          ))
            if (r['uid'] != null) r['id'] as int: r['uid'] as String,
      };
      final int contiId;
      // 이 PC 에 없는 곡은 songUids 에 없다 — 옛 항목의 uid 를 지키지 않으면 다른 PC 에서 곡에 못 잇는다.
      final oldSongUids = <String, String>{};
      if (overwriteUid == null) {
        contiId = await txn.insert('worship_contis', {
          'name': name,
          'created_at': now,
          'uid': newSongUid(),
          'group_styles': stylesJson,
        });
      } else {
        final old = await txn.query(
          'worship_contis',
          columns: ['id', 'created_at'],
          where: 'uid = ?',
          whereArgs: [overwriteUid],
        );
        if (old.isEmpty) throw StateError('덮어쓸 콘티를 찾을 수 없습니다.');
        contiId = old.first['id'] as int;
        await txn.update(
          'worship_contis',
          {
            'name': name,
            'created_at': max(now, (old.first['created_at'] as int) + 1),
            'group_styles': stylesJson,
          },
          where: 'id = ?',
          whereArgs: [contiId],
        );
        for (final r in await txn.query(
          'worship_conti_items',
          columns: ['song_title', 'song_uid'],
          where:
              'conti_id = ? AND song_title IS NOT NULL AND song_uid IS NOT NULL',
          whereArgs: [contiId],
        )) {
          oldSongUids[r['song_title'] as String] = r['song_uid'] as String;
        }
        await txn.delete(
          'worship_conti_items',
          where: 'conti_id = ?',
          whereArgs: [contiId],
        );
      }
      final songs = songRuns(
        [for (final e in stagingItems) e.uid],
        itemGroups,
        songParts,
      );
      final partNumbers = {
        for (final (i, song) in songs.indexed)
          for (final u in song.uids) u: i + 1,
      };
      for (var i = 0; i < stagingItems.length; i++) {
        final item = stagingItems[i].item;
        final Map<String, Object?> row;
        if (item is SongStagingItem) {
          row = {
            'conti_id': contiId,
            'position': i,
            'item_type': 'song',
            'song_id': item.song.id,
            'song_uid': songUids[item.song.id] ?? oldSongUids[item.song.title],
            'song_title': item.song.title,
            'bible_reference': null,
            'bible_text': null,
            'song_lyrics': item.song.lyrics,
            'song_english_lyrics': item.song.englishLyrics,
            'song_extra_lyrics': item.song.extraLyrics,
            // 코드 스냅샷(싱어·발표자 화면 전용)과 이 항목의 조 바꾸기·♯/♭ 선호.
            'song_chord_lyrics': item.song.chordLyrics,
            'song_chord_key': item.song.chordKey,
            'song_transpose': readTranspose(item.song.chordTranspose),
            'song_chord_accidental': item.song.chordAccidental.dbValue,
            // 송폼 스냅샷(싱어·발표자 화면 전용). 라이브러리 곡을 따라가지 않는다.
            'song_form': SongForm.encode(item.song.songForm),
            'song_display_title': item.song.contiTitle,
          };
        } else if (item is BibleStagingItem) {
          row = {
            'conti_id': contiId,
            'position': i,
            'item_type': 'bible',
            'song_id': null,
            'bible_reference': item.reference,
            'bible_text': item.text,
            'bible_sub_text': item.subText,
            'bible_extra_text': item.extraText,
            'bible_verse_range': item.verseRange,
          };
        } else if (item is ImageStagingItem) {
          row = {
            'conti_id': contiId,
            'position': i,
            'item_type': 'image',
            'song_id': null,
            'bible_reference': null,
            'bible_text': null,
            'image_source': item.sourceName,
            'image_paths': item.imagePaths.join('\n'),
            'image_source_path': item.sourcePath,
          };
        } else if (item is BlankStagingItem) {
          row = {
            'conti_id': contiId,
            'position': i,
            'item_type': 'blank',
            'song_id': null,
            'bible_reference': null,
            'bible_text': null,
            'blank_text': item.mainText,
            'blank_english_text': item.englishText,
            'blank_extra_text': item.extraText,
            'media': SlideMedia.encode(item.media),
          };
        } else {
          continue;
        }
        row['notes'] = encodeContiNotes(notes, stagingItems[i].uid);
        row['background'] = SlideBackground.encode(
          backgrounds[stagingItems[i].uid],
        );
        if (noSpacerUids.contains(stagingItems[i].uid)) row['no_spacer'] = 1;
        row['item_group'] = normalizeItemGroup(itemGroups[stagingItems[i].uid]);
        row['page_format'] = PageFormat.encode(
          pageFormats[stagingItems[i].uid],
        );
        row['song_part'] = partNumbers[stagingItems[i].uid];
        await txn.insert('worship_conti_items', row);
      }
      return contiId;
    });
    return savedId;
  }

  /// 작업 콘티 자동 저장본의 uid. 32자리 hex 가 아니라 클라우드·`.wsconti` 로 나가지 않고,
  /// [listContis](불러오기 목록·[contisByUid])에서 빠진다.
  static const autosaveUid = 'autosave';
  static const _autosaveName = '자동 저장본';

  /// 작업 콘티를 자동 저장본 하나에 덮어쓴다. 항목이 없으면 지운다.
  /// [linkedUid] = 작업 콘티가 이어진 저장본(되살린 뒤에도 '덮어쓰기'가 되게) — 이름 칸에 싣는다.
  Future<void> saveAutosave(
    List<({int uid, StagingItem item})> stagingItems, {
    Map<String, String> notes = const {},
    Map<int, SlideBackground> backgrounds = const {},
    Set<int> noSpacerUids = const {},
    Map<int, String> itemGroups = const {},
    Map<int, PageFormat> pageFormats = const {},
    Map<int, int> songParts = const {},
    Map<String, GroupStyle> groupStyles = const {},
    String? linkedUid,
  }) async {
    if (stagingItems.isEmpty) return clearAutosave();
    final db = await _db.database;
    final exists = await db.query(
      'worship_contis',
      columns: ['id'],
      where: 'uid = ?',
      whereArgs: [autosaveUid],
    );
    if (exists.isEmpty) {
      await db.insert('worship_contis', {
        'name': _autosaveName,
        'created_at': 0,
        'uid': autosaveUid,
      });
    }
    await saveConti(
      linkedUid == null ? _autosaveName : '$_autosaveName:$linkedUid',
      stagingItems,
      notes: notes,
      backgrounds: backgrounds,
      noSpacerUids: noSpacerUids,
      itemGroups: itemGroups,
      pageFormats: pageFormats,
      songParts: songParts,
      groupStyles: groupStyles,
      overwriteUid: autosaveUid,
    );
  }

  /// 자동 저장본(없거나 비었으면 null). [startUid] 는 [loadConti] 와 같다.
  Future<({LoadContiResult result, String? linkedUid, DateTime savedAt})?>
  loadAutosave(int startUid) async {
    final db = await _db.database;
    final rows = await db.query(
      'worship_contis',
      where: 'uid = ?',
      whereArgs: [autosaveUid],
    );
    if (rows.isEmpty) return null;
    final result = await loadConti(rows.first['id'] as int, startUid);
    if (result.items.isEmpty) return null;
    final name = rows.first['name'] as String;
    final colon = name.indexOf(':');
    final linked = colon < 0 ? null : name.substring(colon + 1);
    return (
      result: result,
      linkedUid: linked != null && isValidContiUid(linked) ? linked : null,
      savedAt: DateTime.fromMillisecondsSinceEpoch(
        rows.first['created_at'] as int,
      ),
    );
  }

  Future<void> clearAutosave() async {
    final db = await _db.database;
    await db.transaction((txn) async {
      for (final r in await txn.query(
        'worship_contis',
        columns: ['id'],
        where: 'uid = ?',
        whereArgs: [autosaveUid],
      )) {
        await _deleteContiRows(txn, r['id'] as int);
      }
    });
  }

  Future<List<WorshipConti>> listContis() async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT wc.id, wc.name, wc.created_at, wc.uid,
             COUNT(wci.id) AS item_count
      FROM worship_contis wc
      LEFT JOIN worship_conti_items wci ON wci.conti_id = wc.id
      WHERE wc.uid IS NULL OR wc.uid != '$autosaveUid'
      GROUP BY wc.id
      ORDER BY wc.created_at DESC
    ''');
    return rows.map((row) {
      return WorshipConti.fromMap(
        row,
        itemCount: (row['item_count'] as int?) ?? 0,
      );
    }).toList();
  }

  Future<LoadContiResult> loadConti(int contiId, int startUid) async {
    final db = await _db.database;
    // 칸 이름을 적지 않는다 — onOpen 을 안 거친 옛 DB 엔 group_styles 가 없고 그러면 null(그룹 스타일 없음).
    final contiRows = await db.query(
      'worship_contis',
      where: 'id = ?',
      whereArgs: [contiId],
    );

    final itemRows = await db.query(
      'worship_conti_items',
      where: 'conti_id = ?',
      whereArgs: [contiId],
      orderBy: 'position ASC',
    );

    final songIds = itemRows
        .where((r) => r['item_type'] == 'song' && r['song_id'] != null)
        .map((r) => r['song_id'] as int)
        .toSet()
        .toList();

    final Map<int, PraiseSong> songMap = {};
    if (songIds.isNotEmpty) {
      final placeholders = List.filled(songIds.length, '?').join(', ');
      final songRows = await db.rawQuery(
        'SELECT * FROM praise_songs WHERE id IN ($placeholders)',
        songIds,
      );
      for (final row in songRows) {
        final song = PraiseSong.fromMap(row);
        if (song.id != null) songMap[song.id!] = song;
      }
    }

    var uid = startUid;
    var missingCount = 0;
    final result = <({int uid, StagingItem item})>[];
    final notes = <String, String>{};
    final backgrounds = <int, SlideBackground>{};
    final noSpacerUids = <int>{};
    final itemGroups = <int, String>{};
    final pageFormats = <int, PageFormat>{};
    final storedParts = <int, int>{};

    for (final row in itemRows) {
      final addedBefore = result.length;
      final type = row['item_type'] as String;
      if (type == 'song') {
        final songId = row['song_id'] as int?;
        final storedLyrics = row['song_lyrics'] as String?;
        final storedEnglishLyrics = row['song_english_lyrics'] as String?;
        final storedExtraLyrics = row['song_extra_lyrics'] as String? ?? '';
        final storedTitle = row['song_title'] as String? ?? '';
        PraiseSong? baseSong = songId != null ? songMap[songId] : null;
        if (baseSong == null && storedLyrics == null) {
          missingCount++;
          continue;
        }
        // 코드도 스냅샷을 쓴다(라이브러리 곡을 따라가지 않는다). v19 이전 행은 NULL = 코드 없음.
        final storedChord = _nonEmpty(row['song_chord_lyrics']);
        final storedKey = _nonEmpty(row['song_chord_key']);
        final transpose = readTranspose(row['song_transpose']);
        final accidental = ChordAccidental.fromDb(row['song_chord_accidental']);
        final storedForm = SongForm.parse(row['song_form']);
        final contiTitle = _nonEmpty(row['song_display_title']);
        final song = baseSong == null
            ? PraiseSong(
                id: songId,
                fileName: '',
                title: storedTitle,
                lyrics: storedLyrics!,
                englishLyrics: storedEnglishLyrics ?? '',
                extraLyrics: storedExtraLyrics,
                chordLyrics: storedChord,
                chordKey: storedKey,
                chordTranspose: transpose,
                chordAccidental: accidental,
                songForm: storedForm,
                contiTitle: contiTitle,
              )
            : (storedLyrics != null
                  ? PraiseSong(
                      id: baseSong.id,
                      fileName: baseSong.fileName,
                      title: storedTitle.isNotEmpty
                          ? storedTitle
                          : baseSong.title,
                      lyrics: storedLyrics,
                      englishLyrics: storedEnglishLyrics ?? '',
                      extraLyrics: storedExtraLyrics,
                      chordLyrics: storedChord,
                      chordKey: storedKey,
                      chordTranspose: transpose,
                      chordAccidental: accidental,
                      songForm: storedForm,
                      contiTitle: contiTitle,
                    )
                  : baseSong.copyWith(
                      chordTranspose: transpose,
                      chordAccidental: accidental,
                      contiTitle: contiTitle,
                    ));
        result.add((uid: uid++, item: SongStagingItem(song)));
      } else if (type == 'bible') {
        final ref = row['bible_reference'] as String?;
        final text = row['bible_text'] as String?;
        if (ref == null || text == null) continue;
        result.add((
          uid: uid++,
          item: BibleStagingItem(
            reference: ref,
            text: text,
            subText: row['bible_sub_text'] as String? ?? '',
            extraText: row['bible_extra_text'] as String? ?? '',
            verseRange: row['bible_verse_range'] as String? ?? '',
          ),
        ));
      } else if (type == 'image') {
        final paths = (row['image_paths'] as String? ?? '')
            .split('\n')
            .where((path) => path.isNotEmpty)
            .toList();
        // 이미지 캐시가 지워졌으면 항목을 통째로 건너뛴다.
        // 단 편집 페이지(배경에 page_elements)는 요소로 다시 구우므로 PNG 가 없어도 넣는다.
        final freePage =
            SlideBackground.decode(row['background'])?.isFreePage ?? false;
        if (paths.isEmpty ||
            (!freePage && paths.any((path) => !File(path).existsSync()))) {
          missingCount++;
          continue;
        }
        result.add((
          uid: uid++,
          item: ImageStagingItem(
            sourceName: row['image_source'] as String? ?? 'PPT',
            imagePaths: paths,
            sourcePath: row['image_source_path'] as String?,
          ),
        ));
      } else if (type == 'blank') {
        result.add((
          uid: uid++,
          item: BlankStagingItem(
            mainText: row['blank_text'] as String? ?? '',
            englishText: row['blank_english_text'] as String? ?? '',
            extraText: row['blank_extra_text'] as String? ?? '',
            media: SlideMedia.decode(row['media']),
          ),
        ));
      }
      if (result.length > addedBefore) {
        decodeContiNotes(row['notes'], result.last.uid, notes);
        final background = SlideBackground.decode(row['background']);
        if (background != null) backgrounds[result.last.uid] = background;
        if (row['no_spacer'] == 1) noSpacerUids.add(result.last.uid);
        final group = normalizeItemGroup(row['item_group'] as String?);
        if (group != null) itemGroups[result.last.uid] = group;
        final format = PageFormat.parse(row['page_format']);
        if (format != null) pageFormats[result.last.uid] = format;
        final part = readSongPart(row['song_part']);
        if (part != null) storedParts[result.last.uid] = part;
      }
    }
    final songs = songRuns(
      [for (final e in result) e.uid],
      itemGroups,
      storedParts,
    );

    return LoadContiResult(
      items: result,
      missingCount: missingCount,
      notes: notes,
      backgrounds: backgrounds,
      noSpacerUids: noSpacerUids,
      itemGroups: itemGroups,
      pageFormats: pageFormats,
      songParts: {
        for (final song in songs)
          for (final u in song.uids) u: song.uids.first,
      },
      groupStyles: contiRows.isEmpty
          ? const {}
          : _usedGroupStyles(
              decodeGroupStyles(contiRows.first['group_styles']),
              itemGroups.values,
            ),
    );
  }

  /// 콘티를 다른 PC 로 옮길 파일 하나(JSON)로 내보낸다.
  ///
  /// DB 행을 그대로 담고, 행이 가리키는 이미지(외부 PPT 페이지·항목 배경·헌금송 PNG와
  /// 그 원본)는 base64 로 같이 넣는다. 경로 자리에는 파일 키가 들어가고
  /// [importContiFile] 이 받는 쪽 폴더에 풀면서 경로를 되돌려 쓴다.
  /// song_id 는 받는 쪽 DB 와 안 맞으므로 빼고, 제목·가사 스냅샷만 보낸다.
  /// 이미지 읽기·base64·JSON 만들기·쓰기는 별도 isolate 에서 한다(PPT 페이지 수백 장이면
  /// 수백 MB 라 화면이 멈춘다). 없는 이미지는 키만 남아 받는 쪽에서 "유실"이 된다.
  Future<void> exportContiFile(int contiId, String outPath) async {
    final db = await _db.database;
    final contiRows = await db.query(
      'worship_contis',
      where: 'id = ?',
      whereArgs: [contiId],
    );
    if (contiRows.isEmpty) throw StateError('콘티를 찾을 수 없습니다.');
    final itemRows = await db.rawQuery(
      """
      SELECT wci.*, ps.title AS cur_title, ps.lyrics AS cur_lyrics,
             ps.english_lyrics AS cur_english_lyrics, ps.uid AS cur_song_uid,
             ps.chord_lyrics AS cur_chord_lyrics, ps.chord_key AS cur_chord_key,
             ps.song_form AS cur_song_form
      FROM worship_conti_items wci
      LEFT JOIN praise_songs ps ON ps.id = wci.song_id
      WHERE wci.conti_id = ?
      ORDER BY wci.position ASC
    """,
      [contiId],
    );

    // 경로 → 키. 파일은 여기서 읽지 않는다(아래 isolate 가 읽는다).
    final keyByPath = <String, String>{};
    String? pack(String? path) {
      if (path == null || path.isEmpty) return path;
      return keyByPath.putIfAbsent(
        path,
        () => 'file${keyByPath.length}${p.extension(path)}',
      );
    }

    final items = <Map<String, Object?>>[];
    for (final row in itemRows) {
      final item = portableItemRow(row);
      final imagePaths = row['image_paths'] as String?;
      if (imagePaths != null) {
        item['image_paths'] = imagePaths.split('\n').map(pack).join('\n');
      }
      item['background'] = mapBackgroundPaths(row['background'], pack);
      items.add(item);
    }

    final header = {
      'format': contiFileFormat,
      'version': 1,
      'name': contiRows.first['name'],
      'created_at': contiRows.first['created_at'],
      'group_styles': _portableGroupStyles(
        contiRows.first['group_styles'],
        pack,
      ),
    };
    await Isolate.run(() {
      final files = <String, String>{};
      keyByPath.forEach((path, key) {
        final file = File(path);
        if (file.existsSync()) {
          files[key] = base64Encode(file.readAsBytesSync());
        }
      });
      File(outPath).writeAsStringSync(
        jsonEncode({...header, 'items': items, 'files': files}),
      );
    });
  }

  /// [exportContiFile] 로 만든 파일을 이 PC 의 콘티 목록에 새 콘티로 넣는다.
  /// 담겨 온 이미지는 `Application Support/imported_contis/<시각>/` 에 푼다
  /// (PPT 렌더 캐시처럼 저장한 콘티가 참조하므로 Caches 가 아니다).
  /// [cloudUid] 를 주면(클라우드에서 받기) 그 uid 로 넣고, 같은 uid 의 콘티가 이미 있으면 그것을
  /// 바꾼다 — 같은 콘티를 두 번 받아도 목록에 둘이 되지 않게. 안 주면(파일 가져오기) 늘 새 콘티다.
  /// 곡 항목은 곡 uid 로 이 PC 의 곡에 다시 잇는다. 반환값은 콘티 id.
  ///
  /// 남이 만든 파일이라 **파일 안에 담겨 온 이미지만** 쓴다. 담겨 오지 않은 경로(보낸 PC 의 로컬 경로)는
  /// 버린다 — 그대로 두면 이 PC 의 같은 경로에 있는 아무 파일이나 이 콘티를 다시 내보내거나 올릴 때
  /// 함께 실려 나간다. 원본 PPT 경로도 받지 않고, 미디어는 유튜브만 받는다(동영상·음악 경로도 로컬 경로다).
  ///
  /// 파일 읽기·JSON 풀기·이미지 풀기는 별도 isolate 에서 하고, 다 푼 뒤에 DB 에 넣는다. 도중에
  /// 실패하면 푼 이미지 폴더를 지운다(반쯤 내려받은 파일을 여러 번 받아도 쓰레기가 쌓이지 않게).
  Future<int> importContiFile(
    String path, {
    Directory? filesDir,
    String? cloudUid,
  }) async {
    if (cloudUid != null && !isValidContiUid(cloudUid)) {
      throw const FormatException('콘티 파일이 아닙니다.');
    }
    final uid = cloudUid ?? newSongUid();
    final dir =
        filesDir ??
        Directory(
          p.join(
            (await _supportDirectory()).path,
            'imported_contis',
            '${DateTime.now().millisecondsSinceEpoch}',
          ),
        );
    final dirPath = dir.path;
    final unpacked = await Isolate.run(() {
      try {
        return _unpackContiFile(path, dirPath);
      } catch (_) {
        final made = Directory(dirPath);
        if (made.existsSync()) made.deleteSync(recursive: true);
        rethrow;
      }
    });

    try {
      return await _insertImported(unpacked, uid: uid, cloud: cloudUid != null);
    } catch (_) {
      if (await dir.exists()) await dir.delete(recursive: true);
      rethrow;
    }
  }

  /// isolate 안에서: 파일을 읽어 풀고, 담긴 이미지를 [dirPath] 에 쓴다.
  static _UnpackedConti _unpackContiFile(String path, String dirPath) {
    final Object? data;
    try {
      data = jsonDecode(File(path).readAsStringSync());
    } on FormatException {
      throw const FormatException('콘티 파일이 아닙니다.');
    }
    if (data is! Map || data['format'] != contiFileFormat) {
      throw const FormatException('콘티 파일이 아닙니다.');
    }
    final files = data['files'] is Map ? data['files'] as Map : const {};
    final pathByKey = <String, String>{};
    files.forEach((key, encoded) {
      if (key is! String || encoded is! String) return;
      // 키를 파일 이름으로 그대로 쓰지 않는다 — 남이 만든 파일이라 '../' 가 들어 있을 수 있다.
      final file = File(
        p.join(dirPath, '${pathByKey.length}${p.extension(key)}'),
      );
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(base64Decode(encoded));
      pathByKey[key] = file.path;
    });
    return _UnpackedConti(
      name: data['name'] is String ? data['name'] as String : '가져온 콘티',
      createdAt: data['created_at'] is int ? data['created_at'] as int : null,
      groupStyles: data['group_styles'] is String
          ? data['group_styles'] as String
          : null,
      items: [
        for (final item in data['items'] is List ? data['items'] as List : [])
          if (item is Map)
            {
              for (final e in item.entries)
                if (e.key is String) e.key as String: e.value,
            },
      ],
      pathByKey: pathByKey,
      missingPath: p.join(dirPath, '.missing'),
    );
  }

  Future<int> _insertImported(
    _UnpackedConti data, {
    required String uid,
    required bool cloud,
  }) async {
    final db = await _db.database;
    // 더 새 버전 앱이 만든 파일의 모르는 칸은 버린다.
    final columns = await receivableItemColumns(db)
      ..remove('image_source_path');
    final now = DateTime.now().millisecondsSinceEpoch;
    // 담겨 온 이미지면 푼 경로, 아니면(보낸 PC 에 없던 파일·로컬 경로) null.
    String? unpack(String? key) => key == null ? null : data.pathByKey[key];

    return db.transaction((txn) async {
      if (cloud) {
        for (final old in await txn.query(
          'worship_contis',
          columns: ['id'],
          where: 'uid = ?',
          whereArgs: [uid],
        )) {
          await _deleteContiRows(txn, old['id'] as int);
        }
      }
      final contiId = await txn.insert('worship_contis', {
        'name': data.name,
        'created_at': cloud ? (data.createdAt ?? now) : now,
        'uid': uid,
        'group_styles': _portableGroupStyles(data.groupStyles, unpack),
      });
      final songIdByUid = await _songIdsByUid(txn);
      var position = 0;
      for (final item in data.items) {
        // 글자·숫자·null 이 아닌 값(다른 버전·깨진 파일)은 버린다 — 넣다가 트랜잭션째 실패하지 않게.
        final row = <String, Object?>{
          for (final e in item.entries)
            if (columns.contains(e.key) &&
                (e.value == null || e.value is String || e.value is num))
              e.key: e.value,
        };
        final imagePaths = row['image_paths'];
        if (imagePaths is String) {
          // 이미지 자리는 지킨다(없는 파일 → 불러오기가 '유실'로 센다).
          row['image_paths'] = imagePaths
              .split('\n')
              .map((key) => unpack(key) ?? data.missingPath)
              .join('\n');
        }
        row['background'] = mapBackgroundPaths(row['background'], unpack);
        row['media'] = _youtubeOnly(row['media']);
        // 남이 만든 파일 — 조 값은 범위 안 정수만, ♯/♭ 은 아는 값만.
        if (row.containsKey('song_transpose')) {
          final t = readTranspose(row['song_transpose']);
          row['song_transpose'] = t == 0 ? null : t;
        }
        if (row.containsKey('song_chord_accidental')) {
          row['song_chord_accidental'] = ChordAccidental.fromDb(
            row['song_chord_accidental'],
          ).dbValue;
        }
        if (row.containsKey('item_group')) {
          final g = row['item_group'];
          row['item_group'] = normalizeItemGroup(g is String ? g : null);
        }
        if (row.containsKey('song_form')) {
          // 남이 만든 파일 — 모양이 틀린 라벨은 버리고 아는 라벨만 다시 쓴다.
          row['song_form'] = SongForm.encode(SongForm.parse(row['song_form']));
        }
        if (row.containsKey('page_format')) {
          row['page_format'] = PageFormat.encode(
            PageFormat.parse(row['page_format']),
          );
        }
        if (row.containsKey('song_part')) {
          row['song_part'] = readSongPart(row['song_part']);
        }
        final songUid = row['song_uid'];
        if (songUid is String) row['song_id'] = songIdByUid(songUid);
        row['conti_id'] = contiId;
        row['position'] = position++;
        await txn.insert('worship_conti_items', row);
      }
      return contiId;
    });
  }

  static Object? _youtubeOnly(Object? stored) {
    final media = SlideMedia.decode(stored);
    return media?.kind == MediaKind.youtube ? stored : null;
  }

  /// 콘티 uid 모양(32자리 hex). 클라우드 파일 이름으로 쓰므로 남이 쓴 값은 이 모양만 받는다.
  static bool isValidContiUid(String uid) =>
      RegExp(r'^[0-9a-f]{32}$').hasMatch(uid);

  /// 콘티의 uid(클라우드 파일 이름). 예전 콘티라 없으면 지금 만든다.
  Future<String> contiUid(int contiId) async {
    final db = await _db.database;
    final rows = await db.query(
      'worship_contis',
      columns: ['uid'],
      where: 'id = ?',
      whereArgs: [contiId],
    );
    if (rows.isEmpty) throw StateError('콘티를 찾을 수 없습니다.');
    final uid = rows.first['uid'] as String?;
    if (uid != null) return uid;
    // 마이그레이션·저장이 늘 uid 를 주므로 여기 올 일은 거의 없다.
    final fresh = newSongUid();
    await db.update(
      'worship_contis',
      {'uid': fresh},
      where: 'id = ?',
      whereArgs: [contiId],
    );
    return fresh;
  }

  /// 이 PC 의 콘티 uid → 콘티. 클라우드 목록에서 "이미 받은 콘티"를 가리는 데 쓴다.
  Future<Map<String, WorshipConti>> contisByUid() async {
    return {
      for (final c in await listContis())
        if (c.uid != null) c.uid!: c,
    };
  }

  /// 곡 uid → 이 PC 의 곡 id. 합쳐진 uid(동기화)도 따라간다. 없으면 null.
  static Future<int? Function(String)> _songIdsByUid(
    DatabaseExecutor txn,
  ) async {
    final ids = {
      for (final r in await txn.query(
        'praise_songs',
        columns: ['id', 'uid'],
        where: 'uid IS NOT NULL',
      ))
        r['uid'] as String: r['id'] as int,
    };
    final aliases = {
      for (final r in await txn.query('song_uid_aliases'))
        r['alias'] as String: r['uid'] as String,
    };
    return (uid) => ids[resolveSongUid(aliases, uid)];
  }

  static const contiFileFormat = 'worship_slides_conti';
  static const contiFileExtension = 'wsconti';

  // 배경 JSON 안의 두 경로(배경 이미지, 헌금송 디자인의 원본 배경)를 바꿔 쓴다.
  static Object? mapBackgroundPaths(
    Object? stored,
    String? Function(String?) map,
  ) {
    final json = _decodeBackground(stored);
    if (json == null) return stored;
    // 배경 영상은 파일에 싣지 않는다(동영상 페이지와 같다). 보낸 PC 의 경로가 남으면 받는 PC 의
    // 같은 경로에 있는 아무 파일이나 틀게 되므로 받을 때도 지운다. 영상 대신 이미지·색이 남는다.
    json
      ..remove('video_path')
      ..remove('video_dim');
    // PPT 에서 가져온 편집 페이지 동영상 요소도 같은 까닭으로 뺀다(포스터는 배경 그림에 구워져 있다).
    if (json['page_elements'] case final List elements) {
      elements.removeWhere((e) => e is Map && e['type'] == pageVideoType);
    }
    for (final slot in _backgroundPathSlots(json)) {
      slot.set(map(slot.value));
    }
    return jsonEncode(json);
  }

  /// 다른 PC 로 오가는 그룹 스타일(.wsconti 보내기·받기 공용): 배경 이미지 경로만 [map] 으로 바꾸고
  /// 배경 영상·배경 음악은 뺀다(로컬 파일이라 — 동영상 페이지와 같은 정책). 남는 게 없으면 null.
  static String? _portableGroupStyles(
    Object? stored,
    String? Function(String?) map,
  ) => encodeGroupStyles({
    for (final e in decodeGroupStyles(stored).entries)
      if (e.value.background case final bg?)
        e.key: GroupStyle(
          background: SlideBackground.decode(
            mapBackgroundPaths(SlideBackground.encode(bg), map),
          ),
        ),
  });

  static Map<dynamic, dynamic>? _decodeBackground(Object? stored) {
    if (stored is! String || stored.isEmpty) return null;
    try {
      final json = jsonDecode(stored);
      return json is Map ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// 배경 JSON 안의 경로 칸: 배경 이미지, 헌금송 디자인의 원본 배경, 편집 페이지 그림 요소.
  /// 못 실은 그림 요소는 경로가 null 이 되어 불러올 때 빠진다(`PageElement.fromJson`).
  static List<({String value, void Function(String?) set})>
  _backgroundPathSlots(Map<dynamic, dynamic> json) {
    final offering = json['offering'];
    final elements = json['page_elements'];
    return [
      if (elements is List)
        for (final e in elements)
          if (e is Map && e['type'] == 'image' && e['path'] is String)
            (value: e['path'] as String, set: (v) => e['path'] = v),
      if (json['image_path'] is String)
        (
          value: json['image_path'] as String,
          set: (v) => json['image_path'] = v,
        ),
      if (offering is Map && offering['background_image_path'] is String)
        (
          value: offering['background_image_path'] as String,
          set: (v) => offering['background_image_path'] = v,
        ),
    ];
  }

  /// 콘티 행의 조 바꾸기 값. −11..11 정수만, 그 밖(범위 밖·정수 아님·null)은 0.
  static int readTranspose(Object? value) =>
      value is int && value >= -11 && value <= 11 ? value : 0;

  /// 콘티 행의 곡 묶음 번호. 1 이상 정수만, 그 밖은 null(묶음 없음).
  static int? readSongPart(Object? value) =>
      value is int && value >= 1 ? value : null;

  static String? _nonEmpty(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  /// 다른 PC 로 보낼 항목 행(.wsconti·동기화 공용). 이 PC 에서만 뜻이 있는 칸(id·conti_id·song_id·
  /// 원본 PPT 경로)과 `cur_` 로 시작하는 곁들인 칸을 빼고, 빈 곡 스냅샷은 지금 곡(`cur_title`·
  /// `cur_lyrics`·`cur_english_lyrics`)으로 채운다 — 예전(DB version 7·13 전) 콘티는 스냅샷이 비어
  /// 있어서, 받는 PC 에 그 곡이 없으면 항목이 통째로 빠진다.
  static Map<String, Object?> portableItemRow(Map<String, Object?> row) {
    final item = Map<String, Object?>.of(row)
      ..remove('id')
      ..remove('conti_id')
      ..remove('song_id')
      // 원본 PPT 경로는 이 PC 에서만 뜻이 있다(받는 쪽은 다시 굽기만 못 한다).
      ..remove('image_source_path')
      ..removeWhere((key, _) => key.startsWith('cur_'));
    if (row['item_type'] == 'song') {
      item['song_title'] ??= row['cur_title'];
      // 가사 스냅샷을 지금 곡으로 채울 때만 코드도 지금 곡 것으로 채운다(가사와 짝이 맞게).
      // 가사 스냅샷이 있는 행의 빈 코드는 '코드 없음' 그대로다.
      if (row['song_lyrics'] == null) {
        item['song_chord_lyrics'] ??= row['cur_chord_lyrics'];
        item['song_chord_key'] ??= row['cur_chord_key'];
        item['song_form'] ??= row['cur_song_form'];
      }
      item['song_lyrics'] ??= row['cur_lyrics'];
      item['song_english_lyrics'] ??= row['cur_english_lyrics'];
      // 받는 PC 가 같은 곡(동기화로 uid 가 같은 곡)에 다시 잇는 데 쓴다.
      item['song_uid'] ??= row['cur_song_uid'];
    }
    return item;
  }

  /// 다른 PC 가 보낸 항목에서 받을 칸(.wsconti·동기화 공용). 더 새 버전 앱이 보낸 모르는 칸은
  /// 버리고, song_id 는 이 PC 의 곡으로 다시 잇는다.
  static Future<Set<String>> receivableItemColumns(DatabaseExecutor db) async =>
      {
        for (final c in await db.rawQuery(
          'PRAGMA table_info(worship_conti_items)',
        ))
          c['name'] as String,
      }..removeAll(['id', 'conti_id', 'song_id']);

  Future<void> deleteConti(int contiId) async {
    final db = await _db.database;
    await db.transaction((txn) => _deleteContiRows(txn, contiId));
  }

  static Future<void> _deleteContiRows(
    DatabaseExecutor txn,
    int contiId,
  ) async {
    await txn.delete(
      'worship_conti_items',
      where: 'conti_id = ?',
      whereArgs: [contiId],
    );
    await txn.delete('worship_contis', where: 'id = ?', whereArgs: [contiId]);
  }
}

/// isolate 가 푼 콘티 파일. DB 에 넣기 전 모양.
class _UnpackedConti {
  const _UnpackedConti({
    required this.name,
    required this.createdAt,
    required this.groupStyles,
    required this.items,
    required this.pathByKey,
    required this.missingPath,
  });

  final String name;
  final int? createdAt;

  /// 그룹 스타일 JSON(경로는 아직 파일 키).
  final String? groupStyles;
  final List<Map<String, Object?>> items;

  /// 파일 키 → 이 PC 에 푼 이미지 경로.
  final Map<String, String> pathByKey;

  /// 담겨 오지 않은 이미지 자리에 넣는 없는 파일 경로.
  final String missingPath;
}
