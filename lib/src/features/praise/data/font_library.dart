import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show loadFontFromList;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 내장 무료 폰트 한 벌(같은 family 의 Regular/Bold 파일들).
class CustomFont {
  const CustomFont({
    required this.family,
    required this.displayName,
    required this.files,
  });

  /// 폰트 파일 안의 family 이름(name ID 1, 영어). Windows GDI·PowerPoint 가
  /// 이 이름으로 폰트를 찾으므로 Flutter FontLoader 이름도 이걸로 맞춘다.
  final String family;

  /// 화면에 보일 이름. 한국어 이름이 박혀 있으면 그것.
  final String displayName;
  final List<({String path, int weight})> files;
}

/// 앱에 같이 넣은 무료(OFL) 폰트(`assets/fonts/free/`) 모음.
///
/// 파일은 Application Support/fonts/ 로 복사한다. 사용자가 폰트를 직접 추가하는
/// 기능은 라이선스 책임 문제로 일부러 넣지 않았다. 렌더러 네 곳이 같은 파일을 쓴다:
/// 미리보기는 FontLoader, 발표 창·PPTX 는 style JSON 의 `font_files` 경로.
class FontLibrary {
  FontLibrary._();

  static const _extensions = ['ttf', 'otf'];
  static const _builtInPrefix = 'assets/fonts/free/';
  // 한국어 이름이 파일에 안 박힌 내장 폰트.
  static const _koreanNames = {'Jua': '주아', 'Do Hyeon': '도현'};

  static List<CustomFont> fonts = const [];
  static final Set<String> _loadedPaths = {};

  static Future<Directory> _dir() async {
    final appDir = await getApplicationSupportDirectory();
    return Directory(p.join(appDir.path, 'fonts'));
  }

  /// 앱 시작 시 한 번. 내장 무료 폰트를 복사하고 전부 Flutter 에 올린다.
  static Future<void> load() async {
    final dir = await _dir();
    await dir.create(recursive: true);
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets = manifest.listAssets().where(
      (a) => a.startsWith(_builtInPrefix) && _isAllowed(a),
    );
    for (final asset in assets) {
      final target = File(p.join(dir.path, p.basename(asset)));
      if (await target.exists()) continue;
      final data = await rootBundle.load(asset);
      await target.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
    await _rescan();
  }

  /// 발표 창·PPTX 에 넘길 파일 목록. 내장 3종(Pretendard 등)이면 빈 목록.
  static List<Map<String, Object>> filesFor(String family) => [
    for (final font in fonts)
      if (font.family == family)
        for (final f in font.files) {'path': f.path, 'weight': f.weight},
  ];

  static Future<void> _rescan() async {
    final dir = await _dir();
    final byFamily = <String, List<({String path, int weight})>>{};
    final names = <String, String>{};
    await for (final entity in dir.list()) {
      if (entity is! File || !_isAllowed(entity.path)) continue;
      final bytes = await entity.readAsBytes();
      final info = readFontInfo(bytes);
      if (info == null) continue;
      byFamily.putIfAbsent(info.family, () => []).add((
        path: entity.path,
        weight: info.weight,
      ));
      names[info.family] = _koreanNames[info.family] ?? info.displayName;
      if (_loadedPaths.add(entity.path)) {
        await loadFontFromList(bytes, fontFamily: info.family);
      }
    }
    fonts = [
      for (final e in byFamily.entries)
        CustomFont(
          family: e.key,
          displayName: names[e.key]!,
          files: e.value..sort((a, b) => a.weight.compareTo(b.weight)),
        ),
    ]..sort((a, b) => a.displayName.compareTo(b.displayName));
  }

  // ── 이 PC 에 깔린 글꼴(PPT 가져오기) ─────────────────────────────────
  //
  // 앱 목록에 없는 PPT 글꼴이 이 PC 에 깔려 있으면 그 시스템 파일을 **읽어서** 그 이름으로 Flutter 에 올린다.
  // 복사·재배포하지 않는다(라이선스). 실행 동안만이라 다시 켜면 [ensureFamilies] 가 이름으로 다시 찾는다.

  static const bundledFamilies = {'Pretendard', 'NanumGothic', 'NanumMyeongjo'};

  /// 이번 실행에서 시스템 파일로 올린 글꼴 이름.
  static final Set<String> systemFamilies = {};
  static final Set<String> _missing = {};
  static Future<Map<String, List<FontFileRef>>>? _systemIndex;

  /// 앱 목록(내장·무료 폰트)에 있는 이름인지.
  static bool isAppFont(String family) =>
      bundledFamilies.contains(family) || fonts.any((f) => f.family == family);

  /// 시스템 글꼴 파일 [path](TTC 면 [index] 번째)를 [family] 이름으로 올린다. 실패하면 false.
  static Future<bool> loadSystemFont(
    String family,
    String path, {
    int index = 0,
  }) async {
    // 같은 이름이라도 파일마다(심은 글꼴의 보통·굵게) 올린다.
    final key = '$family|$path|$index';
    if (isAppFont(family) || _loadedPaths.contains(key)) return true;
    try {
      final bytes = singleFontBytes(await File(path).readAsBytes(), index);
      if (bytes == null) return false;
      await loadFontFromList(bytes, fontFamily: family);
      // 글꼴 바뀜 알림('fontsChange')은 한 박자 뒤에 온다. 그 전에 화면 밖 굽기(renderWidgetToImage)가
      // 글자 상자를 붙였다 떼면 '알림 대기 중 떼어짐' assert 에 걸려서 알림이 지나간 뒤에 돌아간다.
      await Future<void>.delayed(Duration.zero);
      _loadedPaths.add(key);
      systemFamilies.add(family);
      _missing.remove(family);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// [families] 중 앱 목록에도 아직 안 올린 것도 아닌 이름을 시스템 글꼴 폴더에서 찾아 올린다.
  /// 폴더 목록은 처음 한 번만 훑는다(Isolate). 못 찾은 이름은 이번 실행 동안 다시 찾지 않는다.
  static Future<void> ensureFamilies(Iterable<String> families) async {
    final wanted = {
      for (final f in families)
        if (f.isNotEmpty &&
            !isAppFont(f) &&
            !systemFamilies.contains(f) &&
            !_missing.contains(f))
          f,
    };
    if (wanted.isEmpty) return;
    final dirs = systemFontDirs();
    final index = await (_systemIndex ??= Isolate.run(
      () => indexFontFiles(dirs),
    ));
    for (final family in wanted) {
      var loaded = false;
      for (final hit in index[family] ?? const <FontFileRef>[]) {
        loaded =
            await loadSystemFont(family, hit.path, index: hit.index) || loaded;
      }
      if (loaded) continue;
      // 이 PC 에 없으면 전에 가져온 PPT 가 심어 온 글꼴(파이썬이 풀어 둔 캐시)에서 — 보통·굵게 파일을 모두.
      for (final path in await Isolate.run(() => embeddedFontFiles(family))) {
        loaded = await loadSystemFont(family, path) || loaded;
      }
      if (!loaded) _missing.add(family);
    }
  }

  static bool _isAllowed(String path) => _extensions.contains(
    p.extension(path).toLowerCase().replaceFirst('.', ''),
  );
}

/// TTF/OTF 의 name·OS/2 테이블에서 family 이름과 굵기를 읽는다. 폰트가 아니면 null.
({String family, String displayName, int weight})? readFontInfo(
  Uint8List bytes,
) {
  try {
    final d = ByteData.sublistView(bytes);
    final numTables = d.getUint16(4);
    int? nameOff, os2Off;
    for (var i = 0; i < numTables; i++) {
      final rec = 12 + i * 16;
      final tag = ascii.decode(bytes.sublist(rec, rec + 4));
      if (tag == 'name') nameOff = d.getUint32(rec + 8);
      if (tag == 'OS/2') os2Off = d.getUint32(rec + 8);
    }
    if (nameOff == null) return null;

    final count = d.getUint16(nameOff + 2);
    final strings = nameOff + d.getUint16(nameOff + 4);
    String? english, korean, mac;
    for (var i = 0; i < count; i++) {
      final r = nameOff + 6 + i * 12;
      final platform = d.getUint16(r);
      final lang = d.getUint16(r + 4);
      if (d.getUint16(r + 6) != 1) continue; // name ID 1 = family
      final start = strings + d.getUint16(r + 10);
      final raw = bytes.sublist(start, start + d.getUint16(r + 8));
      if (platform == 3) {
        final units = [
          for (var j = 0; j + 1 < raw.length; j += 2) raw[j] << 8 | raw[j + 1],
        ];
        final s = String.fromCharCodes(units);
        if (lang == 0x0409) english ??= s;
        if (lang == 0x0412) korean ??= s;
      } else if (platform == 1 && lang == 0) {
        mac ??= latin1.decode(raw);
      }
    }
    final family = english ?? mac;
    if (family == null || family.isEmpty) return null;
    final weight = os2Off == null ? 400 : d.getUint16(os2Off + 4);
    return (family: family, displayName: korean ?? family, weight: weight);
  } catch (_) {
    return null;
  }
}

/// 시스템 글꼴 폴더(pptx_layout.py `_font_dirs` 와 같은 곳). macOS 는 내려받는 글꼴(배달의민족 도현 등)이 AssetsV2 에 있다.
List<String> systemFontDirs() {
  final env = Platform.environment;
  if (Platform.isWindows) {
    return [
      p.join(env['WINDIR'] ?? r'C:\Windows', 'Fonts'),
      if (env['LOCALAPPDATA'] case final local?)
        p.join(local, 'Microsoft', 'Windows', 'Fonts'),
    ];
  }
  if (Platform.isMacOS) {
    return [
      '/System/Library/Fonts',
      '/Library/Fonts',
      if (env['HOME'] case final home?) p.join(home, 'Library', 'Fonts'),
      ...() {
        try {
          return [
            for (final d in Directory('/System/Library/AssetsV2').listSync())
              if (p.basename(d.path).startsWith('com_apple_MobileAsset_Font'))
                d.path,
          ];
        } on FileSystemException {
          return const <String>[];
        }
      }(),
      // 맑은 고딕·굴림·Calibri 는 PowerPoint 앱 안에만 있다.
      '/Applications/Microsoft PowerPoint.app/Contents/Resources/DFonts',
    ];
  }
  return const [];
}

/// PPT 에 심은 글꼴을 풀어 둔 폴더(ppt_tool.py `unpack_embedded_font` 와 같은 곳).
String? embeddedFontDir() {
  final env = Platform.environment;
  if (Platform.isWindows) {
    final local = env['LOCALAPPDATA'];
    return local == null
        ? null
        : p.join(local, 'worship_slides', 'embedded_fonts');
  }
  final home = env['HOME'];
  return home == null
      ? null
      : p.join(home, 'Library', 'Caches', 'worship_slides', 'embedded_fonts');
}

/// [dir] 에서 이름이 [family] 인 글꼴 파일 모두.
/// ponytail: PPT 마다 일부 글자만 심었을 수 있어 다시 켠 뒤엔 다른 PPT 의 글꼴이 섞일 수 있다 — 문제 되면 콘티에 파일을 적는다.
List<String> embeddedFontFiles(String family, {String? dir}) {
  final root = dir ?? embeddedFontDir();
  if (root == null || !Directory(root).existsSync()) return const [];
  final found = <String>[];
  for (final file in Directory(root).listSync().whereType<File>()) {
    if (p.extension(file.path) != '.ttf') continue;
    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      final open = raf;
      final names = fontFaceNames((offset, length) {
        open.setPositionSync(offset);
        return open.readSync(length);
      });
      if (names.containsKey(family)) found.add(file.path);
    } catch (_) {
      // 깨진 파일은 건너뛴다.
    } finally {
      raf?.closeSync();
    }
  }
  return found..sort();
}

/// [dirs] 아래 ttf·otf·ttc 를 훑어 {이름(name ID 1·4·16, 모든 언어): [보통, 굵게(있을 때)] (파일, TTC 안 번호)}.
/// 파일 전체가 아니라 머리·name·OS/2 테이블만 읽는다.
Map<String, List<FontFileRef>> indexFontFiles(List<String> dirs) {
  final found = <String, List<(FontFileRef, int, bool)>>{};
  for (final dir in dirs) {
    final d = Directory(dir);
    if (!d.existsSync()) continue;
    for (final entity in d.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final ext = p.extension(entity.path).toLowerCase();
      if (ext != '.ttf' && ext != '.otf' && ext != '.ttc') continue;
      RandomAccessFile? raf;
      try {
        raf = entity.openSync();
        final file = raf;
        Uint8List read(int offset, int length) {
          file.setPositionSync(offset);
          return file.readSync(length);
        }

        for (final f in fontFaces(read)) {
          for (final name in f.names) {
            (found[name] ??= []).add((
              (path: entity.path, index: f.face),
              f.weight,
              f.italic,
            ));
          }
        }
      } catch (_) {
        // 깨진 파일·권한 없음은 건너뛴다.
      } finally {
        raf?.closeSync();
      }
    }
  }
  return {
    for (final MapEntry(:key, :value) in found.entries)
      key: pickFontFaces(value),
  };
}

typedef FontFileRef = ({String path, int index});

/// 한 이름의 글꼴 파일들(파일, 굵기, 기울임) → [보통, 굵게(있을 때)]. 기울임은 앱이 기울여 그린다.
/// 규칙은 python/pptx_layout.py `_pick_faces` 와 같다.
List<FontFileRef> pickFontFaces(List<(FontFileRef, int, bool)> faces) {
  // 앞선 것이 비기면 이긴다.
  FontFileRef? best(
    Iterable<(FontFileRef, int, bool)> of,
    int Function((FontFileRef, int, bool)) score,
  ) {
    (FontFileRef, int, bool)? hit;
    for (final f in of) {
      if (hit == null || score(f) < score(hit)) hit = f;
    }
    return hit?.$1;
  }

  final regular = best(faces, (f) => (f.$3 ? 10000 : 0) + (f.$2 - 400).abs());
  final bold = best(
    faces.where((f) => !f.$3 && f.$2 >= 600),
    (f) => (f.$2 - 700).abs(),
  );
  return [?regular, if (bold != regular) ?bold];
}

/// TTF/OTF/TTC 의 이름들 → {이름: TTC 안 번호(아니면 0)}. 같은 이름이면 첫 글꼴.
Map<String, int> fontFaceNames(
  Uint8List Function(int offset, int length) read,
) {
  final names = <String, int>{};
  for (final f in fontFaces(read)) {
    for (final name in f.names) {
      names.putIfAbsent(name, () => f.face);
    }
  }
  return names;
}

/// TTF/OTF/TTC 의 글꼴마다 이름·굵기·기울임. 이름은 name ID 1·4·16 을 **모든 언어**로 읽는다
/// (PPT 는 '맑은 고딕'처럼 한글 이름으로 적기도 한다). [read] = (오프셋, 길이) → 바이트.
List<({int face, Set<String> names, int weight, bool italic})> fontFaces(
  Uint8List Function(int offset, int length) read,
) {
  final head = ByteData.sublistView(read(0, 12));
  var offsets = [0];
  if (head.getUint32(0) == 0x74746366) {
    // 'ttcf'
    final count = head.getUint32(8);
    final table = ByteData.sublistView(read(12, 4 * count));
    offsets = [for (var i = 0; i < count; i++) table.getUint32(4 * i)];
  }
  final faces = <({int face, Set<String> names, int weight, bool italic})>[];
  for (var face = 0; face < offsets.length; face++) {
    final base = offsets[face];
    final numTables = ByteData.sublistView(read(base + 4, 2)).getUint16(0);
    final dir = ByteData.sublistView(read(base + 12, 16 * numTables));
    final names = <String>{};
    var weight = 400;
    var italic = false;
    for (var i = 0; i < numTables; i++) {
      final tag = dir.getUint32(16 * i);
      final at = dir.getUint32(16 * i + 8), size = dir.getUint32(16 * i + 12);
      if (tag == 0x4F532F32 && size >= 64) {
        // 'OS/2'
        final d = ByteData.sublistView(read(at, 64));
        final w = d.getUint16(4), selection = d.getUint16(62);
        weight = w == 0
            ? 400
            : w < 10
            ? w * 100
            : w;
        // 굵게 표시가 있으면 굵기 값이 400 이어도 굵은 글꼴.
        if (selection & 0x20 != 0 && weight < 700) weight = 700;
        italic = selection & 0x01 != 0;
      }
      if (tag != 0x6E616D65) continue; // 'name'
      final bytes = read(at, size);
      final d = ByteData.sublistView(bytes);
      final count = d.getUint16(2);
      final strings = d.getUint16(4);
      for (var j = 0; j < count; j++) {
        final r = 6 + 12 * j;
        final platform = d.getUint16(r);
        final id = d.getUint16(r + 6);
        if (id != 1 && id != 4 && id != 16) continue;
        final start = strings + d.getUint16(r + 10);
        final end = start + d.getUint16(r + 8);
        if (end > bytes.length) continue;
        final raw = bytes.sublist(start, end);
        final String name;
        if (platform == 0 || platform == 3) {
          name = String.fromCharCodes([
            for (var k = 0; k + 1 < raw.length; k += 2)
              raw[k] << 8 | raw[k + 1],
          ]);
        } else if (platform == 1 && d.getUint16(r + 2) == 0) {
          name = latin1.decode(raw);
        } else {
          continue;
        }
        final trimmed = name.trim();
        if (trimmed.isNotEmpty) names.add(trimmed);
      }
    }
    faces.add((face: face, names: names, weight: weight, italic: italic));
  }
  return faces;
}

/// TTC 면 [index] 번째 글꼴만 떼어 낸 TTF/OTF 바이트(메모리에서만), 아니면 그대로. 못 읽으면 null.
/// `loadFontFromList` 는 글꼴 번호를 받지 않아 TTC 를 주면 어느 글꼴을 쓸지 보장이 없다(확인 못 함) — 그래서 직접 뗀다.
Uint8List? singleFontBytes(Uint8List data, int index) {
  try {
    final d = ByteData.sublistView(data);
    if (d.getUint32(0) != 0x74746366) return data;
    if (index >= d.getUint32(8)) return null;
    final base = d.getUint32(12 + 4 * index);
    final numTables = d.getUint16(base + 4);
    final headerSize = 12 + 16 * numTables;
    var size = headerSize;
    for (var i = 0; i < numTables; i++) {
      size += (d.getUint32(base + 12 + 16 * i + 12) + 3) & ~3;
    }
    final out = Uint8List(size);
    final o = ByteData.sublistView(out);
    out.setRange(0, 12, data, base);
    var offset = headerSize;
    for (var i = 0; i < numTables; i++) {
      final rec = base + 12 + 16 * i;
      final from = d.getUint32(rec + 8);
      final length = d.getUint32(rec + 12);
      out.setRange(12 + 16 * i, 12 + 16 * i + 16, data, rec);
      o.setUint32(12 + 16 * i + 8, offset);
      out.setRange(offset, offset + length, data, from);
      offset += (length + 3) & ~3;
    }
    return out;
  } catch (_) {
    return null;
  }
}
