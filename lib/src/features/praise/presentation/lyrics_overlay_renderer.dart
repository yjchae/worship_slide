import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/app_logger.dart';
import '../data/atomic_file.dart';
import '../data/fnv_hash.dart';
import '../data/font_library.dart';
import '../domain/export_style.dart' show colorToHex;
import '../domain/page_element.dart';
import 'page_clock_view.dart';
import 'slide_page_data.dart';
import 'slide_render_view.dart';

/// 배경 영상 위에 얹을 가사 PNG 를 굽는다(배경 없이 글자만, 1920x1080 투명).
/// 성경 '역본 나란히' 페이지도 이걸로 굽는다 — 발표 창이 그림 페이지로 받아 배경 색·그림 위에 얹는다.
///
/// 미리보기와 같은 [SlideRenderView] 를 화면 밖에서 그려 찍으므로 위치·크기가 미리보기와 같다.
/// 파일 이름 = 페이지 내용·스타일의 해시라 같은 페이지는 한 번만 굽는다.
/// 발표 중에만 쓰는 파일이라 하루 지난 것은 처음 쓸 때 지운다.
class LyricsOverlayRenderer {
  LyricsOverlayRenderer({Future<Directory> Function()? directory})
    : _directory = directory ?? _defaultDirectory;

  static const int width = 1920;
  static const int height = 1080;

  /// 그리는 방식이 바뀌면 올린다(예전 파일을 다시 쓰지 않게).
  static const int _renderVersion = 2; // 2: 성경 역본 나란히 절 사이 틈·보통 굵기

  final Future<Directory> Function() _directory;
  Directory? _dir;
  final _pending = <String, Future<String?>>{};

  static Future<Directory> _defaultDirectory() async {
    final appDir = await getApplicationSupportDirectory();
    return Directory(p.join(appDir.path, 'lyrics_overlays'));
  }

  Future<Directory> _ensureDir() async {
    if (_dir != null) return _dir!;
    final dir = await _directory();
    await dir.create(recursive: true);
    // 지난 발표에서 구운 것. 지금 발표에 필요하면 다시 굽는다.
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    try {
      await for (final entity in dir.list()) {
        if (entity is File && (await entity.stat()).modified.isBefore(cutoff)) {
          await entity.delete().catchError((_) => entity);
        }
      }
    } catch (_) {}
    return _dir = dir;
  }

  // 이번 실행에서 구운(또는 이미 있던) 페이지 키 → 경로. 넘길 때마다 파일을 stat 하지 않게.
  final _done = <String, String>{};

  /// 이번 실행에서 이미 구운 페이지인지(기다리지 않고 바로 보낼 수 있는지).
  bool isCached(SlidePageData page) =>
      (page.backdrop != null || page.clocks.isNotEmpty) &&
          page.imagePath != null
      ? _adopted.containsKey(page.imagePath)
      : _done.containsKey(_keyOf(page));

  // 이번 실행에서 가져다 둔 그림 → 이 폴더 안 사본.
  final _adopted = <String, String>{};

  /// 이미 구운 투명 PNG [source](배경 영상을 건 슬라이드 편집 페이지)를 이 폴더로 복사한 경로.
  /// 발표 창 Windows 레이어는 처음 띄울 때 연결한 폴더 하나만 읽어서, 가사 PNG 와 같은 폴더에 둔다.
  /// 못 복사하면 null(발표 창은 평소 그림 페이지를 낸다).
  Future<String?> adopt(String source) async {
    final done = _adopted[source];
    if (done != null) return done;
    try {
      final from = File(source);
      if (!await from.exists()) return null;
      final dir = await _ensureDir();
      final file = File(
        p.join(dir.path, 'ov_p_${fnvHex(utf8.encode(source))}.png'),
      );
      // 같은 경로라도 다시 구워졌을 수 있다 — 편집 페이지 이름은 내용 해시라 실제로는 같다.
      if (!await file.exists()) {
        await atomicWrite(
          file,
          (temp) => from.copy(temp.path),
          overwrite: false,
        );
      }
      return _adopted[source] = file.path;
    } catch (e, st) {
      await AppLogger.instance.error('[overlay] 편집 페이지 PNG 복사 실패', e, st);
      return null;
    }
  }

  // 글자 모양 → 구운 글자 그림과 칸 정보.
  final _atlases = <String, Future<Map<String, Object>?>>{};

  /// 발표 창 레이어가 그릴 시계·타이머 [entries]. 글자 그림을 못 구운 것은 뺀다.
  Future<List<Map<String, dynamic>>> clocks(
    List<PageClockEntry> entries,
  ) async => [
    for (final c in entries)
      if (await _atlas(c.element) case final atlas?)
        {
          ...atlas,
          ...c.element.spec.toJson(),
          'accent': colorToHex(c.element.spec.effectiveAccent),
          'ink': colorToHex(c.element.look.color),
          'rect': [
            c.element.rect.left,
            c.element.rect.top,
            c.element.rect.width,
            c.element.rect.height,
          ],
          'rot': c.element.rot,
          'align': c.element.look.align.name,
          'accumulated': c.timers?[c.key]?.accumulated.inMilliseconds ?? 0,
          'since': c.timers?[c.key]?.since?.millisecondsSinceEpoch,
        },
  ];

  Future<Map<String, Object>?> _atlas(PageClockElement e) {
    final json = PageClockElement(
      id: '',
      rect: Rect.zero,
      look: e.look,
    ).toJson();
    final key = fnvHex(utf8.encode('1|${e.spec.alphabet}|${jsonEncode(json)}'));
    return _atlases.putIfAbsent(key, () async {
      try {
        await FontLibrary.ensureFamilies({e.look.fontFamily});
        final glyphs = PageClockGlyphs(e, height / 540);
        final (:image, :cells, :pad) = await glyphs.bakeAtlas();
        try {
          final file = File(p.join((await _ensureDir()).path, 'ov_c_$key.png'));
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await atomicWrite(
            file,
            (temp) => temp.writeAsBytes(bytes!.buffer.asUint8List()),
            overwrite: false,
          );
          return {
            'atlas': file.path,
            'cells': cells,
            'pad': pad,
            'height': glyphs.height,
          };
        } finally {
          image.dispose();
          glyphs.dispose();
        }
      } catch (e, st) {
        _atlases.remove(key); // 다음에 다시 해 본다
        await AppLogger.instance.error('[overlay] 시계 글자 굽기 실패', e, st);
        return null;
      }
    });
  }

  /// [page] 의 가사 PNG 경로. 굽지 못하면 null(발표 창은 평소 슬라이드를 낸다).
  /// 같은 페이지를 동시에 여러 번 불러도 한 번만 굽는다.
  Future<String?> render(SlidePageData page) {
    final key = _keyOf(page);
    final done = _done[key];
    if (done != null) return Future.value(done);
    return _pending.putIfAbsent(key, () async {
      try {
        final path = await _render(page, key);
        if (path != null) _done[key] = path;
        return path;
      } catch (e, st) {
        await AppLogger.instance.error('[overlay] 가사 PNG 굽기 실패', e, st);
        return null;
      } finally {
        _pending.remove(key);
      }
    });
  }

  static String _keyOf(SlidePageData page) => fnvHex(
    utf8.encode(
      jsonEncode({
        'v': _renderVersion,
        'main': page.mainText,
        'sub': page.englishText,
        'extra': page.extraText,
        'title': page.title,
        'bible': page.isBible,
        if (page.bibleHeader case final h?)
          'header': [h.title, h.label, h.subLabel, h.extraLabel],
        'style': page.style.toJson(),
      }),
    ),
  );

  Future<String?> _render(SlidePageData page, String key) async {
    final dir = await _ensureDir();
    final file = File(p.join(dir.path, 'ov_$key.png'));
    if (await file.exists()) return file.path;
    final image = await renderWidgetToImage(
      SlideRenderView(data: page, textOnly: true),
      const Size(width + 0.0, height + 0.0),
    );
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return null;
      // 같은 이름 = 같은 내용이라 다른 쪽이 먼저 썼으면 그대로 둔다.
      await atomicWrite(
        file,
        (temp) => temp.writeAsBytes(bytes.buffer.asUint8List(), flush: true),
        overwrite: false,
      );
      return file.path;
    } finally {
      image.dispose();
    }
  }
}

/// [widget] 을 화면에 띄우지 않고 [size](논리 픽셀 = 실제 픽셀) 그림으로 그린다.
/// 글자·도형만 그리는 위젯용 — 이미지처럼 나중에 읽혀 오는 것은 비어 있다.
Future<ui.Image> renderWidgetToImage(Widget widget, Size size) async {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final boundary = RenderRepaintBoundary();
  final renderView = RenderView(
    view: view,
    configuration: ViewConfiguration(
      logicalConstraints: BoxConstraints.tight(size),
      physicalConstraints: BoxConstraints.tight(size),
      devicePixelRatio: 1,
    ),
    child: RenderPositionedBox(alignment: Alignment.center, child: boundary),
  );
  final pipelineOwner = PipelineOwner()..rootNode = renderView;
  renderView.prepareInitialFrame();
  final focusManager = FocusManager();
  final buildOwner = BuildOwner(focusManager: focusManager);
  try {
    final adapter = RenderObjectToWidgetAdapter<RenderBox>(
      container: boundary,
      child: MediaQuery(
        data: MediaQueryData(size: size),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox.fromSize(size: size, child: widget),
        ),
      ),
    );
    final root = adapter.attachToRenderTree(buildOwner);
    buildOwner
      ..buildScope(root)
      ..finalizeTree();
    pipelineOwner
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final image = await boundary.toImage(pixelRatio: 1);
    // 위젯 트리를 내려 State 들을 정리한다.
    RenderObjectToWidgetAdapter<RenderBox>(
      container: boundary,
    ).attachToRenderTree(buildOwner, root);
    buildOwner.finalizeTree();
    return image;
  } finally {
    focusManager.dispose();
    pipelineOwner.rootNode = null;
    pipelineOwner.dispose();
  }
}
