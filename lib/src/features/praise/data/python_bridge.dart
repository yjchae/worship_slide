import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../bible/domain/bible_text_search.dart';
import '../../bible/domain/bible_voice_parse.dart' show composeHangul;
import '../domain/export_style.dart';
import '../domain/page_format.dart';
import '../domain/ppt_layout.dart';
import '../domain/praise_song.dart';
import '../domain/slide_background.dart';
import '../domain/staging_item.dart';
import 'app_logger.dart';
import 'background_image_library.dart';
import 'font_library.dart';

class LibreOfficeMissingException implements Exception {
  const LibreOfficeMissingException();

  @override
  String toString() => 'PPT를 이미지로 변환하려면 LibreOffice가 필요합니다. 설치 후 다시 시도해 주세요.';
}

class ClipboardEmptyException implements Exception {
  const ClipboardEmptyException();

  @override
  String toString() => Platform.isMacOS
      // ⌘⇧4 는 파일로만 저장하고 클립보드에는 넣지 않는다.
      ? '클립보드에 악보 그림이 없습니다. ⌘⇧4 는 캡처를 파일로만 저장합니다 — '
            '⌘⌃⇧4(Control 추가)로 캡처하거나, 캡처한 파일을 Finder 에서 ⌘C 로 복사한 뒤 다시 시도해 주세요.'
      : '클립보드에 악보 그림이 없습니다. 악보를 캡처하거나 복사한 뒤 다시 시도해 주세요.';
}

class TesseractMissingException implements Exception {
  const TesseractMissingException();

  @override
  String toString() => '악보에서 가사를 읽으려면 Tesseract OCR이 필요합니다. 설치 후 다시 시도해 주세요.';
}

/// 악보 한 장(또는 PDF 한 권)에서 뽑아낸 가사.
class SheetLyricsResult {
  const SheetLyricsResult({
    required this.sourceName,
    required this.lyrics,
    required this.staffCount,
  });

  final String sourceName;
  final String lyrics;

  /// 찾아낸 오선 단 수. 0이면 오선을 못 찾아 이미지 전체를 읽었다는 뜻이다.
  final int staffCount;
}

class ImportFailure {
  const ImportFailure({
    required this.fileName,
    required this.path,
    required this.error,
  });

  final String fileName;
  final String path;
  final String error;
}

class ImportResult {
  const ImportResult({
    required this.songs,
    required this.processedCount,
    required this.importedCount,
    required this.failedCount,
    required this.failures,
    required this.libreofficeMissing,
  });

  final List<PraiseSong> songs;
  final int processedCount;
  final int importedCount;
  final int failedCount;
  final List<ImportFailure> failures;
  final bool libreofficeMissing;
}

class PythonBridge {
  /// OS 내장 OCR(macOS Vision, Windows.Media.Ocr). 악보 가사 줄 이미지를 읽는다.
  static const MethodChannel _ocrChannel = MethodChannel('worship_slides/ocr');

  /// 한 번 물어본 뒤로는 기억한다 (언어 팩을 새로 깔면 앱을 다시 켜야 반영된다).
  static Future<bool>? _nativeOcrAvailable;

  Future<ImportResult> importFolder(String folderPath) async {
    final result = await _runTool(['import', folderPath]);

    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final songsJson = json['songs'] as List<dynamic>;
    final songs = songsJson
        .map((song) => PraiseSong.fromJson(song as Map<String, dynamic>))
        .toList();
    final failuresJson = (json['errors'] as List<dynamic>? ?? const []);
    final failures = failuresJson
        .map(
          (entry) => ImportFailure(
            fileName: (entry as Map<String, dynamic>)['file_name'] as String,
            path: entry['path'] as String,
            error: entry['error'] as String,
          ),
        )
        .toList();

    return ImportResult(
      songs: songs,
      processedCount:
          (json['processed_count'] as num?)?.toInt() ?? songs.length,
      importedCount: (json['imported_count'] as num?)?.toInt() ?? songs.length,
      failedCount: (json['failed_count'] as num?)?.toInt() ?? failures.length,
      failures: failures,
      libreofficeMissing: (json['libreoffice_missing'] as bool?) ?? false,
    );
  }

  /// 외부 PPT/PPTX의 모든 페이지를 PNG로 굽고 이미지 항목으로 돌려준다.
  Future<ImageStagingItem> renderPptToImages(String filePath) async {
    final result = await _runTool(['render', filePath]);
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    if (json['error'] == 'libreoffice_missing') {
      throw const LibreOfficeMissingException();
    }
    return ImageStagingItem(
      sourceName: json['source_name'] as String,
      imagePaths: (json['image_paths'] as List<dynamic>).cast<String>(),
      sourcePath: filePath,
    );
  }

  /// PPT/PPTX 슬라이드를 편집 페이지 요소 + 배경 PNG 로 푼다(`ppt_tool layout`).
  /// 그림·배경은 [workDir] 에 생기니 받은 쪽이 `page_images/` 로 복사한 뒤 폴더를 지운다.
  ///
  /// stderr 의 진행 줄(`{"progress": …}`)은 [onProgress] 로 넘긴다. [cancel] 이 끝나면 프로세스를 끊고
  /// (macOS: SIGTERM → Python 이 soffice·osascript 를 죽이고 임시 폴더를 지운다, Windows: `taskkill /T` 로 트리째)
  /// 끝날 때까지 기다린 뒤 실패로 던진다 — 그 뒤에 [workDir] 을 지우면 남는 게 없다.
  Future<PptLayout> layout(
    String filePath,
    String workDir, {
    void Function(Map<String, dynamic> progress)? onProgress,
    Future<void>? cancel,
  }) async {
    final binary = _compiledBinaryPath;
    if (binary == null) throw Exception('ppt_tool 실행 파일을 찾을 수 없습니다.');
    final process = await Process.start(binary, ['layout', filePath, workDir]);
    final errors = <String>[];
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) {
          final progress = _progressLine(line);
          if (progress != null) {
            onProgress?.call(progress);
          } else if (line.trim().isNotEmpty) {
            errors.add(line);
          }
        });
    var cancelled = false;
    unawaited(
      cancel?.then((_) {
        cancelled = true;
        return _killTree(process);
      }),
    );
    final code = await process.exitCode;
    final out = await stdout;
    await stderr;
    if (cancelled) throw Exception('취소했습니다.');
    if (code != 0) {
      final msg = errors.isEmpty ? 'ppt_tool 실행 실패.' : errors.join('\n');
      await AppLogger.instance.error('ppt_tool 오류 (cmd: layout)', msg);
      throw Exception(msg);
    }
    final json = jsonDecode(out) as Map<String, dynamic>;
    if (json['error'] == 'libreoffice_missing') {
      throw const LibreOfficeMissingException();
    }
    return PptLayout.fromJson(json);
  }

  static Map<String, dynamic>? _progressLine(String line) {
    if (!line.startsWith('{"progress"')) return null;
    try {
      return jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // Windows 는 TerminateProcess 가 자식(soffice·powershell)을 남겨서 taskkill /T 로 트리째 끊는다(실제 실행은 미확인).
  // macOS 는 SIGTERM 을 받은 Python 이 자식을 정리하고 나간다 — 20초 안에 안 나가면 SIGKILL.
  static Future<void> _killTree(Process process) async {
    if (Platform.isWindows) {
      await Process.run('taskkill', ['/PID', '${process.pid}', '/T', '/F']);
      return;
    }
    process.kill();
    await process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }

  /// 렌더 폴더 [dir] 이 애니메이션을 단계별로 펼쳐 구운 것인지(`meta.json`). 못 읽으면 false.
  /// 외국어 PPT 연결 때 쪽 수 차이가 애니메이션 때문일 수 있다고 알리는 데만 쓴다.
  Future<bool> renderAnimated(String dir) async {
    try {
      final meta = await File(p.join(dir, 'meta.json')).readAsString();
      return (jsonDecode(meta) as Map<String, dynamic>)['animated'] == true;
    } catch (_) {
      return false;
    }
  }

  // Windows 클립보드 그림을 받을 임시 폴더(실행마다 하나).
  Directory? _clipDir;

  /// 클립보드의 그림(캡처·복사한 이미지) 또는 복사한 그림 파일의 경로. 없으면 null.
  /// 그림은 임시 PNG 라 다음 붙여넣기에 덮어써질 수 있으니 받은 쪽이 바로 복사해 둔다.
  /// macOS 는 앱이 직접 읽고(`worship_slides/ocr` `clipboardImage`), Windows 는 `ppt_tool clipboard`(Pillow).
  Future<String?> clipboardImage() async {
    String? path;
    if (Platform.isMacOS) {
      path = await _ocrChannel.invokeMethod<String>('clipboardImage');
    } else if (Platform.isWindows) {
      // 실행마다 폴더 하나만 쓴다(붙여넣기마다 새로 만들면 임시 폴더가 쌓인다).
      final dir = _clipDir ??= await Directory.systemTemp.createTemp(
        'worship_clip_',
      );
      final result = await _runTool([
        'clipboard',
        p.join(dir.path, 'clipboard.png'),
      ]);
      final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
      path = json['path'] as String?;
    }
    // macOS 채널은 TIFF·PDF 파일도 준다 — 페이지에 넣을 수 있는 그림만.
    if (path == null ||
        !BackgroundImageLibrary.pageImageExtensions.contains(
          p.extension(path).toLowerCase().replaceFirst('.', ''),
        )) {
      return null;
    }
    return path;
  }

  /// 악보(이미지·PDF)에서 오선 아래 가사만 읽어 온다.
  /// 글자가 박힌 PDF 는 OCR 없이 읽는다.
  /// [filePath] 가 null 이면 클립보드의 그림(캡처·복사한 이미지)을 읽는다.
  ///
  /// 그림은 OS 내장 OCR 이 있으면 그것으로, 없으면(macOS 12 이하, Windows 한국어 OCR 미설치)
  /// Tesseract 로 읽는다. 오선·가사 줄 찾기와 절 정리는 어느 쪽이든 Python 이 한다.
  Future<SheetLyricsResult> extractSheetLyrics(String? filePath) async {
    // macOS 는 클립보드를 앱이 읽어 파일로 넘긴다 — ppt_tool(osascript)이 읽으면
    // 붙여넣기 허용 창이 안 보인 채 멈춘다.
    if (filePath == null && Platform.isMacOS) {
      filePath = await _ocrChannel.invokeMethod<String>('clipboardImage');
      if (filePath == null) throw const ClipboardEmptyException();
    }
    SheetLyricsResult? nativeEmpty;
    if (await _hasNativeOcr()) {
      try {
        final result = await _extractWithNativeOcr(filePath);
        if (!result.unreadImages) return result.lyrics;
        // 줄 이미지에서 글자를 하나도 못 읽었다. 이미지마다 조용히 실패했을 수도(경로를 못 여는 등),
        // 가사 없는 악보일 수도 있어서 Tesseract 로 한 번 더 해 본다.
        nativeEmpty = result.lyrics;
        await AppLogger.instance.info(
          '[sheet-ocr] OS OCR 이 글자를 못 읽어 Tesseract 로 다시 읽습니다',
        );
      } on PlatformException catch (error, stack) {
        // OS OCR 이 갑자기 실패하면(언어 팩 제거 등) Tesseract 로 한 번 더 해 본다.
        await AppLogger.instance.error(
          'OS OCR 실패, Tesseract 로 읽습니다',
          error,
          stack,
        );
      }
    }
    try {
      final result = await _runTool(['sheet', filePath ?? '--clipboard']);
      return _sheetResult(result.stdout as String);
    } catch (error) {
      // OS OCR 로 이미 읽은(빈) 결과가 있으면, 다시 읽기가 어떤 이유로 실패하든(Tesseract 없음,
      // 그 사이 클립보드가 바뀜 등) 오류 대신 그 결과를 보여 준다. OS OCR 이 주 엔진이라
      // 가사 없는 악보에 'Tesseract 를 설치하라'고 하면 더 헷갈린다.
      if (nativeEmpty != null) return nativeEmpty;
      rethrow;
    }
  }

  Future<bool> _hasNativeOcr() {
    return _nativeOcrAvailable ??= () async {
      if (!Platform.isMacOS && !Platform.isWindows) return false;
      try {
        final available =
            await _ocrChannel.invokeMethod<bool>('isAvailable') ?? false;
        await AppLogger.instance.info(
          '[sheet-ocr] OS 내장 OCR 사용 가능: $available',
        );
        return available;
      } on PlatformException {
        return false;
      } on MissingPluginException {
        return false;
      }
    }();
  }

  /// Python 이 가사 줄 이미지를 잘라 두면(1단계) OS OCR 로 읽고,
  /// 그 결과를 다시 Python 에 넘겨 정리한다(2단계).
  /// `unreadImages` = 읽을 이미지가 있었는데 한 장에서도 글자를 못 찾았다.
  Future<({SheetLyricsResult lyrics, bool unreadImages})> _extractWithNativeOcr(
    String? filePath,
  ) async {
    final workDir = await Directory.systemTemp.createTemp('worship_sheet_ocr_');
    try {
      final stage1 = await _runTool([
        'sheet',
        filePath ?? '--clipboard',
        '--ocr-lines',
        workDir.path,
      ]);
      final json = jsonDecode(stage1.stdout as String) as Map<String, dynamic>;
      // 글자가 박힌 PDF 처럼 OCR 이 필요 없으면 1단계에서 바로 끝난다.
      if (json['needs_ocr'] != true) {
        return (
          lyrics: _sheetResult(stage1.stdout as String),
          unreadImages: false,
        );
      }

      final images = (json['images'] as List<dynamic>).cast<String>();
      final found = await _ocrChannel.invokeMethod<Map<Object?, Object?>>(
        'recognize',
        {'paths': images},
      );
      final anyText =
          found?.values.any((lines) => lines is List && lines.isNotEmpty) ??
          false;
      final ocrFile = File(p.join(workDir.path, 'ocr.json'));
      await ocrFile.writeAsString(jsonEncode(found ?? const {}));
      final stage2 = await _runTool([
        'sheet-finish',
        json['job'] as String,
        ocrFile.path,
      ]);
      return (
        lyrics: _sheetResult(stage2.stdout as String),
        unreadImages: !anyText,
      );
    } finally {
      try {
        await workDir.delete(recursive: true);
      } on FileSystemException {
        // 임시 폴더라 못 지워도 OS 가 언젠가 치운다.
      }
    }
  }

  SheetLyricsResult _sheetResult(String stdout) {
    final json = jsonDecode(stdout) as Map<String, dynamic>;
    if (json['error'] == 'tesseract_missing') {
      throw const TesseractMissingException();
    }
    if (json['error'] == 'clipboard_empty') {
      throw const ClipboardEmptyException();
    }
    return SheetLyricsResult(
      sourceName: json['source_name'] as String,
      lyrics: json['lyrics'] as String,
      staffCount: (json['staff_count'] as num?)?.toInt() ?? 0,
    );
  }

  /// [stagingItems] 의 `background` 는 그 항목에만 적용되는 배경 오버라이드.
  /// null 이면 [style] 의 전역 배경을 그대로 쓴다.
  Future<String> exportPresentation({
    required String outputPath,
    required List<
      ({StagingItem item, SlideBackground? background, bool noSpacer})
    >
    stagingItems,
    // stagingItems 와 같은 순서의 페이지 서식(없으면 null). 생략하면 서식 없음.
    List<PageFormat?>? pageFormats,
    required ExportStyle style,
    // 성경 참조(`역본 책 장:절`)를 풀 역본 이름 목록. 비면 성경 제목은 참조 그대로, 이름표 없음.
    List<String> bibleVersions = const [],
  }) async {
    final payload = exportPayload(
      outputPath: outputPath,
      stagingItems: stagingItems,
      pageFormats: pageFormats,
      style: style,
      bibleVersions: bibleVersions,
    );

    final result = await _runTool(['export', payload]);

    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return json['output_path'] as String;
  }

  /// 성경 '역본 나란히' 레이아웃용 제목·이름표. 참조를 못 풀면 제목 = 참조, 이름표는 모두 ''.
  static Map<String, String> _bibleLabels(
    String reference,
    String subText,
    String extraText,
    ExportStyle style,
    List<String> versions,
  ) {
    final ref = parseBibleReference(reference, versions);
    if (ref == null) {
      return {
        'display_title': reference,
        'version_label': '',
        'sub_label': '',
        'extra_label': '',
      };
    }
    return {
      'display_title': bibleDisplayTitle(ref.book, ref.chapter, ref.verses),
      'version_label': composeHangul(ref.version),
      'sub_label': subText.trim().isEmpty
          ? ''
          : composeHangul(style.bibleSubVersion),
      'extra_label': extraText.trim().isEmpty
          ? ''
          : composeHangul(style.bibleExtraVersion),
    };
  }

  /// `ppt_tool export` 에 넘길 JSON. 곡은 제목·원본·보조·추가 보조 가사만 싣는다 —
  /// 코드(`chordLyrics` 등)는 관객용 PPTX 에 나가지 않으므로 **싣지 않는다**(테스트로 못 박았다).
  static String exportPayload({
    required String outputPath,
    required List<
      ({StagingItem item, SlideBackground? background, bool noSpacer})
    >
    stagingItems,
    List<PageFormat?>? pageFormats,
    required ExportStyle style,
    List<String> bibleVersions = const [],
  }) {
    return jsonEncode({
      'output_path': outputPath,
      'songs': stagingItems.indexed.map((indexed) {
        final (itemIndex, entry) = indexed;
        final Map<String, dynamic> json = switch (entry.item) {
          SongStagingItem(:final song) => {
            'type': 'song',
            'title': song.displayTitle,
            'lyrics': song.lyrics,
            'english_lyrics': song.englishLyrics,
            'extra_lyrics': song.extraLyrics,
          },
          BibleStagingItem(
            :final slideTitle,
            :final text,
            :final subText,
            :final extraText,
          ) =>
            {
              'type': 'bible',
              'title': slideTitle,
              'lyrics': text,
              'english_lyrics': subText,
              'extra_lyrics': extraText,
              ..._bibleLabels(
                slideTitle,
                subText,
                extraText,
                style,
                bibleVersions,
              ),
            },
          BlankStagingItem(
            :final mainText,
            :final englishText,
            :final extraText,
          ) =>
            {
              'type': 'blank',
              'title': '',
              'lyrics': mainText,
              'english_lyrics': englishText,
              'extra_lyrics': extraText,
            },
          ImageStagingItem(:final sourceName, :final imagePaths) => {
            'type': 'image',
            'title': sourceName,
            'lyrics': '',
            'english_lyrics': '',
            'image_paths': imagePaths,
          },
        };
        final background = entry.background;
        json['background'] = background == null
            ? null
            : {
                ...background.toJson(),
                if (background.fontFamily != null)
                  'font_files': FontLibrary.filesFor(background.fontFamily!),
              };
        if (entry.noSpacer) json['no_spacer'] = true;
        final pageStyles = pageStylesFor(
          entry.item,
          pageFormats != null && itemIndex < pageFormats.length
              ? pageFormats[itemIndex]
              : null,
          style.withBackground(background),
        );
        if (pageStyles != null) json['page_styles'] = pageStyles;
        return json;
      }).toList(),
      'style': {
        ...style.toJson(),
        'font_files': FontLibrary.filesFor(style.fontFamily),
      },
    });
  }

  Future<ProcessResult> _runTool(List<String> arguments) async {
    final binary = _compiledBinaryPath;
    if (binary == null) {
      final msg =
          'ppt_tool 실행 파일을 찾을 수 없습니다. '
          '현재 위치: ${Directory.current.path}, 실행 파일: ${Platform.resolvedExecutable}';
      await AppLogger.instance.error(msg);
      throw Exception(msg);
    }

    final result = await Process.run(binary, arguments, runInShell: false);
    if (result.exitCode != 0) {
      final stderr = (result.stderr as String).trim();
      final msg = stderr.isEmpty ? 'ppt_tool 실행 실패.' : stderr;
      await AppLogger.instance.error(
        'ppt_tool 오류 (cmd: ${arguments.first})',
        msg,
      );
      throw Exception(msg);
    }
    return result;
  }

  // PyInstaller onefile/onedir 실행 파일 탐색
  String? get _compiledBinaryPath {
    final name = Platform.isWindows ? 'ppt_tool.exe' : 'ppt_tool';
    for (final root in _searchRoots) {
      final flatCandidate = File(p.join(root, 'python', name));
      if (flatCandidate.existsSync()) {
        return flatCandidate.path;
      }

      final oneDirCandidate = File(p.join(root, 'python', 'ppt_tool', name));
      if (oneDirCandidate.existsSync()) {
        return oneDirCandidate.path;
      }
    }
    return null;
  }

  List<String> get _searchRoots {
    final roots = <String>{};

    void addAncestorRoots(String startPath) {
      var current = Directory(startPath).absolute;
      while (true) {
        roots.add(p.normalize(current.path));
        final parent = current.parent;
        if (parent.path == current.path) {
          break;
        }
        current = parent;
      }
    }

    addAncestorRoots(Directory.current.path);
    addAncestorRoots(File(Platform.resolvedExecutable).parent.path);
    final pwd = Platform.environment['PWD'];
    if (pwd != null && pwd.isNotEmpty) {
      addAncestorRoots(pwd);
    }

    return roots.toList();
  }
}
