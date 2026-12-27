import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/page_clock.dart';
import '../domain/page_element.dart';
import 'page_rich_text.dart';

/// 시계·타이머 글자를 한 자씩 같은 폭 칸에 놓아 그린다(숫자가 바뀌어도 흔들리지 않게).
///
/// 앱 화면은 [paint] 로 바로 그리고, 발표 창은 [bakeAtlas] 로 구운 글자 그림을 같은 칸 폭으로 이어 붙인다 —
/// 발표 창이 글꼴을 몰라도(이 PC 글꼴·무료 글꼴) 미리보기와 똑같이 보인다. 자리 규칙은 [paint] 와
/// `slide_backdrop.dart` 의 `drawClock` 이 같아야 한다.
class PageClockGlyphs {
  PageClockGlyphs(PageClockElement e, this.scale) {
    final style = pageBaseStyle(e.look, scale);
    for (final char in e.spec.alphabet.split('')) {
      final painter = TextPainter(
        text: TextSpan(text: char, style: style),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout();
      _painters[char] = painter;
      height = math.max(height, painter.height);
    }
    final digit = [
      for (var i = 0; i < 10; i++) _painters['$i']!.width,
    ].reduce(math.max);
    for (final MapEntry(:key, :value) in _painters.entries) {
      _advance[key] = RegExp(r'\d').hasMatch(key) ? digit : value.width;
    }
  }

  /// 540pt 기준 크기 → 픽셀.
  final double scale;
  double height = 0;
  final _painters = <String, TextPainter>{};
  final _advance = <String, double>{};

  static final _digit = RegExp(r'\d');

  /// [size] 상자 안에 [spec] 디자인대로: 세로 가운데, 가로는 [align], 상자보다 크면 줄여서.
  /// [ink] = 글자 색(원판의 눈금·바늘도 이 색).
  ///
  /// **발표 창 레이어 JS `drawClock`(slide_backdrop.dart)과 자리·크기가 같아야 한다.**
  void paint(
    Canvas canvas,
    Size size,
    PageClockReading now,
    PageClockSpec spec,
    TextAlign align,
    Color ink,
  ) {
    final design = spec.design;
    final accent = spec.effectiveAccent;
    final bw = size.width, bh = size.height, h = height;
    final fill = Paint()..color = accent;
    final track = Paint()..color = accent.withValues(alpha: 0.25);
    canvas
      ..save()
      ..translate(bw / 2, bh / 2);

    if (design.isRound) {
      final d = math.min(bw, bh);
      final cx = switch (align) {
        TextAlign.left => (d - bw) / 2,
        TextAlign.right => (bw - d) / 2,
        _ => 0.0,
      };
      canvas.translate(cx, 0);
      if (design == PageClockDesign.dots) {
        const count = 24;
        for (var i = 0; i < count; i++) {
          final angle = i * 2 * math.pi / count;
          canvas.drawCircle(
            Offset(math.sin(angle), -math.cos(angle)) * (d * 0.45),
            d * 0.025,
            i < now.fraction * count ? fill : track,
          );
        }
        _paintText(canvas, now.text, d * 0.74, d * 0.6);
      } else if (design == PageClockDesign.ring) {
        final t = d * 0.07, r = (d - t) / 2;
        final circle = Rect.fromCircle(center: Offset.zero, radius: r);
        Paint stroke(Paint from) => Paint()
          ..color = from.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = t
          ..strokeCap = StrokeCap.round;
        canvas.drawCircle(Offset.zero, r, stroke(track));
        if (now.fraction > 0) {
          canvas.drawArc(
            circle,
            -math.pi / 2,
            math.pi * 2 * now.fraction,
            false,
            stroke(fill),
          );
        }
        _paintText(canvas, now.text, d * 0.74, d * 0.6);
      } else {
        _paintDial(canvas, d / 2, now, spec, ink, fill);
      }
      canvas.restore();
      return;
    }

    final cards = design == PageClockDesign.cards;
    final segmented = design == PageClockDesign.segments;
    final progress = segmented || design == PageClockDesign.bar;
    final padX = switch (design) {
      PageClockDesign.panel => h * 0.35,
      PageClockDesign.capsule => h * 0.48,
      _ => 0.0,
    };
    final chars = now.text.split('');
    double advance(String c) =>
        (_advance[c] ?? 0) +
        (!cards
            ? 0
            : _digit.hasMatch(c)
            ? h * 0.32
            : h * 0.06);
    final width = chars.fold(0.0, (w, c) => w + advance(c)) + padX * 2;
    final tall = switch (design) {
      PageClockDesign.panel => h * 1.2,
      PageClockDesign.cards => h * 1.1,
      PageClockDesign.bar => h * 1.2,
      PageClockDesign.capsule || PageClockDesign.segments => h * 1.32,
      _ => h,
    };
    var k = width <= 0 ? 1.0 : math.min(1.0, bw / width);
    if (tall > 0) k = math.min(k, bh / tall);
    final left = switch (align) {
      TextAlign.left => -bw / 2,
      TextAlign.right => bw / 2 - width * k,
      _ => -width * k / 2,
    };
    canvas
      ..save()
      ..translate(left, 0)
      ..scale(k);
    if (design == PageClockDesign.panel) {
      canvas.drawRRect(
        RRect.fromLTRBR(0, -tall / 2, width, tall / 2, Radius.circular(h / 4)),
        fill,
      );
    }
    if (design == PageClockDesign.capsule) {
      final capsule = RRect.fromLTRBR(
        0,
        -tall / 2,
        width,
        tall / 2,
        Radius.circular(math.min(width, tall) / 2),
      );
      canvas
        ..drawRRect(capsule, track)
        ..drawRRect(
          capsule.deflate(h * 0.0275),
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = h * 0.055,
        );
    }
    final top = progress ? -tall / 2 : -h / 2;
    var x = padX;
    for (final c in chars) {
      final w = advance(c);
      final card = cards && _digit.hasMatch(c);
      if (card) {
        canvas.drawRRect(
          RRect.fromLTRBR(
            x + h * 0.04,
            -tall / 2,
            x + w - h * 0.04,
            tall / 2,
            Radius.circular(h * 0.12),
          ),
          fill,
        );
      }
      _paintGlyph(canvas, c, Offset(x + (w - (_advance[c] ?? 0)) / 2, top));
      if (card) {
        // 플립 시계의 가운데 접힌 선.
        canvas.drawRect(
          Rect.fromLTRB(x + h * 0.04, -h * 0.012, x + w - h * 0.04, h * 0.012),
          Paint()..color = const Color(0x73000000),
        );
      }
      x += w;
    }
    canvas.restore();
    if (segmented) {
      const count = 12;
      final step = bw / count;
      final gap = math.min(h * 0.06 * k, step * 0.25);
      final thick = h * 0.14 * k;
      final y = tall * k / 2 - thick;
      for (var i = 0; i < count; i++) {
        final x = -bw / 2 + i * step + gap / 2;
        final segment = Rect.fromLTWH(x, y, step - gap, thick);
        final radius = Radius.circular(math.min(thick, step - gap) / 2);
        final rail = RRect.fromRectAndRadius(segment, radius);
        final amount = (now.fraction * count - i).clamp(0.0, 1.0).toDouble();
        canvas.drawRRect(rail, amount == 1 ? fill : track);
        if (amount > 0 && amount < 1) {
          canvas
            ..save()
            ..clipRRect(rail)
            ..drawRect(Rect.fromLTWH(x, y, segment.width * amount, thick), fill)
            ..restore();
        }
      }
    } else if (progress) {
      final thick = h * 0.12 * k, y = tall * k / 2 - thick;
      final round = Radius.circular(thick / 2);
      final rail = RRect.fromLTRBR(-bw / 2, y, bw / 2, y + thick, round);
      canvas.drawRRect(rail, track);
      canvas
        ..clipRRect(rail)
        ..drawRect(
          Rect.fromLTRB(-bw / 2, y, -bw / 2 + bw * now.fraction, y + thick),
          fill,
        );
    }
    canvas.restore();
  }

  /// 가운데 한 줄(링 안).
  void _paintText(
    Canvas canvas,
    String text,
    double maxWidth,
    double maxHeight,
  ) {
    final chars = text.split('');
    final width = chars.fold(0.0, (w, c) => w + (_advance[c] ?? 0));
    if (width <= 0) return;
    final k = math.min(1.0, math.min(maxWidth / width, maxHeight / height));
    canvas
      ..save()
      ..scale(k);
    var x = -width / 2;
    for (final c in chars) {
      _paintGlyph(canvas, c, Offset(x, -height / 2));
      x += _advance[c] ?? 0;
    }
    canvas.restore();
  }

  /// 원판: 시계는 바늘 시계, 타이머는 남은(흐른) 만큼 색이 찬 판.
  void _paintDial(
    Canvas canvas,
    double r,
    PageClockReading now,
    PageClockSpec spec,
    Color ink,
    Paint fill,
  ) {
    Paint line(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * width
      ..strokeCap = StrokeCap.round;
    Offset at(double turn, double length) => Offset(
      math.sin(turn * math.pi * 2) * r * length,
      -math.cos(turn * math.pi * 2) * r * length,
    );
    final isClock = spec.kind == PageClockKind.clock;
    final face = spec.design == PageClockDesign.face;
    final minimal = spec.design == PageClockDesign.minimal;
    // 숫자판은 꾸밈 색이 판이라 초침은 늘 빨강.
    final second = face
        ? (Paint()..color = PageClockDesign.dial.defaultAccent)
        : fill;
    if (face) canvas.drawCircle(Offset.zero, r * 0.97, fill);
    if (!isClock && now.fraction > 0) {
      if (now.fraction >= 1) {
        canvas.drawCircle(Offset.zero, r * 0.78, fill);
      } else {
        canvas.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: r * 0.78),
          -math.pi / 2,
          math.pi * 2 * now.fraction,
          true,
          fill,
        );
      }
    }
    if (!minimal) {
      canvas.drawCircle(Offset.zero, r * 0.97, line(ink, 0.05));
    }
    for (var i = 0; i < 12; i += minimal ? 3 : 1) {
      canvas.drawLine(
        at(i / 12, 0.88),
        at(
          i / 12,
          face
              ? 0.87
              : i % 3 == 0
              ? 0.76
              : 0.82,
        ),
        line(ink, i % 3 == 0 ? 0.045 : 0.025),
      );
    }
    if (!isClock) return;
    if (face) {
      // 숫자 높이(글꼴 줄 높이) = 반지름의 0.27.
      final k = r * 0.27 / height;
      for (var n = 1; n <= 12; n++) {
        final chars = '$n'.split('');
        final width = chars.fold(0.0, (w, c) => w + (_advance[c] ?? 0));
        final center = at(n / 12, 0.67);
        canvas
          ..save()
          ..translate(center.dx, center.dy)
          ..scale(k);
        var x = -width / 2;
        for (final c in chars) {
          _paintGlyph(canvas, c, Offset(x, -height / 2));
          x += _advance[c] ?? 0;
        }
        canvas.restore();
      }
    }
    final s = now.daySeconds;
    canvas
      ..drawLine(
        Offset.zero,
        at(s / 43200, 0.48),
        line(ink, minimal ? 0.065 : 0.08),
      )
      ..drawLine(
        Offset.zero,
        at(s ~/ 60 / 60, 0.7),
        line(ink, minimal ? 0.04 : 0.055),
      );
    if (spec.showSeconds) {
      canvas.drawLine(
        at(s / 60 + 0.5, 0.15),
        at(s / 60, 0.76),
        line(second.color, 0.025),
      );
    }
    canvas.drawCircle(Offset.zero, r * 0.06, second);
  }

  void _paintGlyph(Canvas canvas, String char, Offset at) {
    final painter = _painters[char];
    if (painter == null) return;
    painter.paint(
      canvas,
      at.translate((_advance[char]! - painter.width) / 2, 0),
    );
  }

  static const double _maxRow = 4096;

  /// 글자마다 한 칸씩 그린 투명 그림. `cells` = 글자 → [x, y, 칸 폭, 다음 글자까지 거리],
  /// 칸은 획이 삐져나가는 글꼴을 위해 사방에 `pad` 만큼 넓다.
  Future<({ui.Image image, Map<String, List<double>> cells, double pad})>
  bakeAtlas() async {
    final pad = (height * 0.15).ceilToDouble();
    final cellHeight = height.ceilToDouble() + pad * 2;
    final cells = <String, List<double>>{};
    var x = 0.0, y = 0.0, right = 1.0;
    for (final MapEntry(key: char, value: advance) in _advance.entries) {
      final w = advance.ceilToDouble() + pad * 2;
      if (x > 0 && x + w > _maxRow) {
        x = 0;
        y += cellHeight;
      }
      cells[char] = [x, y, w, advance];
      x += w;
      right = math.max(right, x);
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final MapEntry(key: char, value: cell) in cells.entries) {
      canvas
        ..save()
        ..clipRect(Rect.fromLTWH(cell[0], cell[1], cell[2], cellHeight));
      _paintGlyph(canvas, char, Offset(cell[0] + pad, cell[1] + pad));
      canvas.restore();
    }
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        right.ceil(),
        (y + cellHeight).ceil(),
      );
      return (image: image, cells: cells, pad: pad);
    } finally {
      picture.dispose();
    }
  }

  void dispose() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
  }
}

/// 시계·타이머 하나(상자를 꽉 채운다). [elapsed] = 타이머가 흐른 시간, null 이면 시작 전 모습.
class PageClockFace extends StatefulWidget {
  const PageClockFace({
    super.key,
    required this.element,
    required this.fontScale,
    this.elapsed,
    this.sample,
  });

  final PageClockElement element;
  final double fontScale;
  final Duration Function()? elapsed;

  /// 디자인을 비교할 때는 모든 견본에 같은 시각과 진행 상태를 표시한다.
  final PageClockReading? sample;

  @override
  State<PageClockFace> createState() => _PageClockFaceState();
}

class _PageClockFaceState extends State<PageClockFace> {
  Timer? _tick;
  late PageClockGlyphs _glyphs;
  late PageClockReading _reading = _now();

  PageClockReading _now() =>
      widget.sample ??
      widget.element.spec.read(
        DateTime.now(),
        widget.elapsed?.call() ?? Duration.zero,
      );

  @override
  void initState() {
    super.initState();
    _glyphs = PageClockGlyphs(widget.element, widget.fontScale);
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
    _updateTick();
  }

  void _updateTick() {
    _tick?.cancel();
    _tick = widget.sample != null
        ? null
        : Timer.periodic(const Duration(milliseconds: 200), (_) {
            final next = _now();
            if (next != _reading) setState(() => _reading = next);
          });
  }

  @override
  void didUpdateWidget(PageClockFace old) {
    super.didUpdateWidget(old);
    if (old.element.look != widget.element.look ||
        old.element.spec.alphabet != widget.element.spec.alphabet ||
        old.fontScale != widget.fontScale) {
      _rebuildGlyphs();
    }
    if ((old.sample == null) != (widget.sample == null)) _updateTick();
    _reading = _now();
  }

  // 글꼴이 늦게 올라오면(이 PC 글꼴·무료 글꼴) 다시 잰다.
  void _fontsChanged() => setState(_rebuildGlyphs);

  void _rebuildGlyphs() {
    _glyphs.dispose();
    _glyphs = PageClockGlyphs(widget.element, widget.fontScale);
  }

  @override
  void dispose() {
    _tick?.cancel();
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _glyphs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${widget.element.spec.label} ${_reading.text}',
    child: CustomPaint(
      size: Size.infinite,
      painter: _ClockPainter(_glyphs, _reading, widget.element),
    ),
  );
}

class _ClockPainter extends CustomPainter {
  const _ClockPainter(this.glyphs, this.reading, this.element);

  final PageClockGlyphs glyphs;
  final PageClockReading reading;
  final PageClockElement element;

  @override
  void paint(Canvas canvas, Size size) => glyphs.paint(
    canvas,
    size,
    reading,
    element.spec,
    element.look.align,
    element.look.color,
  );

  @override
  bool shouldRepaint(_ClockPainter old) =>
      old.glyphs != glyphs || old.reading != reading || old.element != element;
}

/// 슬라이드 한 장에 얹을 시계·타이머. [key] = 타이머 상태를 찾는 값([PageTimers]).
typedef PageClockEntry = ({
  PageClockElement element,
  String key,
  PageTimers? timers,
});

/// 구운 페이지 그림(16:9, contain) 위에 시계·타이머를 얹는다 — 미리보기·썸네일용.
class PageClockLayer extends StatelessWidget {
  const PageClockLayer({super.key, required this.clocks});

  final List<PageClockEntry> clocks;

  static const double _width = 1920, _height = 1080;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: FittedBox(
      child: SizedBox(
        width: _width,
        height: _height,
        child: Stack(
          children: [
            for (final c in clocks)
              Positioned(
                key: ValueKey(c.key),
                left: c.element.rect.left * _width,
                top: c.element.rect.top * _height,
                width: c.element.rect.width * _width,
                height: c.element.rect.height * _height,
                child: Transform.rotate(
                  angle: c.element.rot * math.pi / 180,
                  child: PageClockFace(
                    element: c.element,
                    fontScale: _height / 540,
                    elapsed: () => c.timers?.elapsed(c.key) ?? Duration.zero,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
