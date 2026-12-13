import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/page_anim.dart';
import '../domain/page_element.dart';
import 'page_canvas.dart';

/// 편집 창 효과 미리 보기: 한 클릭의 바탕 + 층([pageAnimTransition])을 발표 창과 같은 규칙으로 재생한다.
/// 발표 창(macOS `animScript`·Windows `PaintAnim`)과 같은 fx 해석 — 셋 중 하나를 고치면 다른 둘도 고친다.
class PageAnimPreview extends StatefulWidget {
  const PageAnimPreview({
    super.key,
    required this.base,
    required this.layers,
    required this.backgroundColor,
    this.backgroundImage,
    this.images = const {},
  });

  final List<PageElement> base;
  final List<PageAnimLayer> layers;
  final Color backgroundColor;
  final ui.Image? backgroundImage;
  final Map<String, ui.Image> images;

  @override
  State<PageAnimPreview> createState() => _PageAnimPreviewState();
}

class _PageAnimPreviewState extends State<PageAnimPreview>
    with SingleTickerProviderStateMixin {
  static const _tail = 600; // 끝난 뒤 잠깐 멈춰 보이고 다시

  late final int _total = widget.layers.fold(
    1,
    (a, l) => max(a, l.anim?.end ?? 0),
  );
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _total + _tail),
  )..repeat();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  static double _ease(List? e, double p) {
    final accel = e != null && e.length == 2 && (e[0] as num) > 0;
    final decel = e != null && e.length == 2 && (e[1] as num) > 0;
    if (accel && decel) return p * p * (3 - 2 * p);
    if (accel) return p * p;
    if (decel) return 1 - (1 - p) * (1 - p);
    return p;
  }

  Widget _layer(PageAnimLayer l, double t, Size size) {
    final canvas = PageCanvas(
      elements: l.elements,
      backgroundColor: const Color(0x00000000),
      images: widget.images,
    );
    final a = l.anim;
    if (a == null) return canvas;
    if (!l.out && t < a.start) return const SizedBox.shrink();
    if (l.out && t >= a.end && a.dur > 0) return const SizedBox.shrink();
    final p = a.dur == 0
        ? 1.0
        : _ease(a.json['ease'] as List?, ((t - a.start) / a.dur).clamp(0, 1));
    final q = l.out ? 1 - p : p; // 1 = 제자리
    final k = 1 - q;
    final b = l.element.bounds;
    final box = Rect.fromLTWH(
      b.left * size.width,
      b.top * size.height,
      b.width * size.width,
      b.height * size.height,
    );
    var opacity = 1.0;
    Path? clip;
    final m = Matrix4.identity();
    for (final f in a.fx) {
      final off = f['off'];
      switch (f['t']) {
        case 'fade':
          opacity = q;
        case 'move' when off is List && off.length == 2:
          m.translateByDouble(
            (off[0] as num) * size.width * k,
            (off[1] as num) * size.height * k,
            0,
            1,
          );
      }
    }
    for (final f in a.fx) {
      final off = f['off'];
      switch (f['t']) {
        case 'rot' when off is num:
          m
            ..translateByDouble(box.center.dx, box.center.dy, 0, 1)
            ..rotateZ(off * k * pi / 180)
            ..translateByDouble(-box.center.dx, -box.center.dy, 0, 1);
        case 'scale' when off is List && off.length == 2:
          final sx = 1 + ((off[0] as num) - 1) * k;
          final sy = 1 + ((off[1] as num) - 1) * k;
          if (sx <= 0.0001 || sy <= 0.0001) return const SizedBox.shrink();
          m
            ..translateByDouble(box.center.dx, box.center.dy, 0, 1)
            ..scaleByDouble(sx, sy, 1, 1)
            ..translateByDouble(-box.center.dx, -box.center.dy, 0, 1);
        case 'clip':
          clip ??= pageAnimClip(
            f['shape'] as String?,
            f['dir'] as String?,
            box,
            q,
          );
          if (clip == null) opacity = q;
      }
    }
    Widget child = Opacity(opacity: opacity.clamp(0, 1), child: canvas);
    if (clip != null) child = ClipPath(clipper: _PathClip(clip), child: child);
    return Transform(transform: m, child: child);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => AnimatedBuilder(
      animation: _clock,
      builder: (context, _) {
        final t = min(_clock.value * (_total + _tail), _total.toDouble());
        final size = c.biggest;
        return ClipRect(
          child: Stack(
            children: [
              Positioned.fill(
                child: PageCanvas(
                  elements: widget.base,
                  backgroundColor: widget.backgroundColor,
                  backgroundImage: widget.backgroundImage,
                  images: widget.images,
                ),
              ),
              for (final l in widget.layers)
                Positioned.fill(child: _layer(l, t, size)),
            ],
          ),
        );
      },
    ),
  );
}

class _PathClip extends CustomClipper<Path> {
  const _PathClip(this.path);

  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(_PathClip old) => old.path != path;
}
