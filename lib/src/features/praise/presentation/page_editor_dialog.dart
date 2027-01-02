import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../data/app_logger.dart';
import '../data/background_image_library.dart';
import '../data/page_template_store.dart';
import '../domain/export_style.dart';
import '../domain/page_clock.dart';
import '../domain/page_element.dart';
import '../domain/page_anim.dart';
import '../domain/shape_geometry.dart' show ShapeFillMode, solveHandle;
import '../domain/slide_background.dart';
import 'background_image_gallery.dart';
import 'page_anim_preview.dart';
import 'page_canvas.dart';
import 'page_clock_fields.dart';
import 'page_editor_ribbon.dart';
import 'page_rich_text.dart';
import 'page_table_ops.dart';
import 'page_template_dialog.dart';
import 'page_text_editor.dart';
import 'style_fields.dart';

/// 편집 창 결과: 페이지 이름(빈칸이면 자동 이름) + 요소 + 구운 PNG + 페이지 배경.
/// [imagePaths] = 클릭 단계마다 한 장([pageSteps], 애니메이션이 없으면 한 장). 틀 모드는 단계를 무시한 한 장(모든 요소, 썸네일).
typedef PageEditorResult = ({
  String name,
  List<PageElement> elements,
  List<String> imagePaths,
  SlideBackground background,
});

/// '글 상자 추가' 로 넣을 새 글 상자. 고른 글 상자(없으면 마지막 글 상자)의
/// 글꼴·크기·색·굵기·정렬을 이어받고, 글 상자가 없으면 기본값이다.
@visibleForTesting
PageTextElement newTextBox(
  List<PageElement> elements,
  String? selectedId, {
  String text = '',
}) {
  final texts = elements.whereType<PageTextElement>().where(
    (e) => e is! PageShapeElement,
  );
  final from =
      texts.where((e) => e.id == selectedId).firstOrNull ?? texts.lastOrNull;
  final box = PageTextElement(
    id: PageElement.newId(),
    rect: const Rect.fromLTWH(0.25, 0.4, 0.5, 0.2),
    text: text,
  );
  return from == null
      ? box
      : box.copyWith(
          fontSize: from.fontSize,
          color: from.color,
          bold: from.bold,
          align: from.align,
          fontFamily: from.fontFamily,
        );
}

/// 둥근 시계의 기본 크기: 화면에서 정사각형, 가로로 셋이 나란히 들어간다.
const _roundClockSize = Size(0.54 * 9 / 16, 0.54);

/// '시계 ▾' 로 넣을 새 시계·타이머(한 페이지에 몇 개든). 이미 있으면 마지막 시계의 모양·크기·디자인을 이어받아
/// 겹치지 않게 비켜 놓고, 없으면 가운데에 마지막 글 상자의 글꼴·색으로.
/// [analog] = 바늘 시계(정사각형 상자·초침). 바늘 시계 ↔ 디지털로 바뀌면 디자인·크기는 새로 시작한다.
@visibleForTesting
PageClockElement newClock(
  List<PageElement> elements,
  PageClockKind kind, {
  bool analog = false,
}) {
  final last = elements.whereType<PageClockElement>().lastOrNull;
  final from = elements
      .whereType<PageTextElement>()
      .where((e) => e is! PageShapeElement)
      .lastOrNull;
  // 디자인·크기를 이어받을 시계. 원판 타이머를 이어받은 시계는 바늘 시계가 되므로 바뀐 뒤 모습도 본다.
  final like =
      last != null &&
          (kind != PageClockKind.clock ||
              last.spec.isAnalog == analog &&
                  last.spec.copyWith(kind: kind).isAnalog == analog)
      ? last
      : null;
  final spec =
      like?.spec.copyWith(
        kind: kind,
        duration: PageClockSpec.defaultDuration,
        target: PageClockSpec.defaultTarget,
      ) ??
      PageClockSpec(
        kind: kind,
        showSeconds: analog,
        design: analog ? PageClockDesign.face : PageClockDesign.plain,
      );
  const look = PageClockElement.defaultLook;
  final size =
      like?.rect.size ?? (analog ? _roundClockSize : const Size(0.5, 0.24));
  final r = Rect.fromCenter(
    center: last?.rect.center ?? const Offset(0.5, 0.5),
    width: size.width,
    height: size.height,
  );
  final taken = [
    for (final e in elements)
      if (e is PageClockElement) e.rect.deflate(0.001),
  ];
  bool free(Rect box) =>
      box.top >= 0 &&
      box.bottom <= 1 &&
      box.left >= 0 &&
      box.right <= 1 &&
      !taken.any(box.overlaps);
  // 아래 → 위 → 오른쪽 → 왼쪽 → 아무 빈 자리. 다 막혔으면 복제처럼 조금 비켜서.
  final spot = last == null
      ? r
      : [
          for (final n in [1, 2, 3]) ...[
            r.translate(0, r.height * n),
            r.translate(0, -r.height * n),
            r.translate(r.width * n, 0),
            r.translate(-r.width * n, 0),
          ],
          for (var y = 0; y < 20; y++)
            for (var x = 0; x < 20; x++) Offset(x / 20, y / 20) & size,
        ].where(free).firstOrNull;
  final clock = PageClockElement(
    id: PageElement.newId(),
    rect: r,
    spec: spec,
    look:
        last?.look ??
        (from == null
            ? look
            : look.copyWith(color: from.color, fontFamily: from.fontFamily)),
  );
  return clock.copyWith(rect: spot ?? clock.fitRect(r.translate(0.03, 0.03)));
}

/// 시계 설정을 바꾼다. 둥근 디자인(링·원판)으로 처음 바꿀 때 상자가 납작하면 제자리에서 정사각형으로 키운다
/// (지름이 짧은 변이라 그대로면 너무 작다).
@visibleForTesting
PageClockElement withClockSpec(PageClockElement e, PageClockSpec spec) {
  final next = e.copyWith(spec: spec);
  if (!spec.design.isRound || e.spec.design.isRound || e.rect.height >= 0.5) {
    return next;
  }
  final Size(width: w, height: h) = _roundClockSize;
  final box = Rect.fromCenter(center: e.rect.center, width: w, height: h);
  return next.copyWith(
    rect: box.shift(
      Offset(
        box.left.clamp(0.0, 1 - w) - box.left,
        box.top.clamp(0.0, 1 - h) - box.top,
      ),
    ),
  );
}

/// '표 ▾' 로 넣을 새 표: 가운데, 슬라이드 폭 80%. 어떤 배경에서도 보이게 흰 칸·검정 글·회색 1pt 테두리.
@visibleForTesting
PageTableElement newTable(int rows, int cols) {
  const width = 0.8;
  final height = math.min(0.1 * rows, 0.8);
  const box = PageShapeElement(
    id: '',
    rect: Rect.fromLTWH(0, 0, 1, 1),
    kind: PageShapeKind.rect,
    fontSize: 24,
  );
  final table = PageTableElement(
    id: PageElement.newId(),
    rect: Rect.fromLTWH((1 - width) / 2, (1 - height) / 2, width, height),
    cols: List.filled(cols, 1),
    rows: List.filled(rows, 1),
    cells: [
      for (var r = 0; r < rows; r++)
        for (var c = 0; c < cols; c++) (r: r, c: c, rs: 1, cs: 1, box: box),
    ],
  );
  return table.copyWith(lines: table.gridLines(const Color(0xFF9E9E9E), 1));
}

/// '도형 ▾' 로 넣을 새 도형: 가운데 기본 크기(선·화살표는 가로선). 고른(없으면 마지막) 도형의
/// 채우기·테두리·글자 서식을 이어받고, 도형이 없으면 흰 채우기·테두리 없음·검정 40pt 가운데.
/// 선·화살표는 테두리가 없으면 안 보이니 흰 선으로 둔다.
@visibleForTesting
PageShapeElement newShape(
  List<PageElement> elements,
  String? selectedId,
  PageShapeKind kind,
) {
  // 선끼리·면 도형끼리만 이어받는다(선의 흰 테두리가 사각형으로 넘어가지 않게).
  final shapes = elements.whereType<PageShapeElement>().where(
    (e) => e.isOpenLine == kind.isLine, // 연결선(kind = rect)도 선 쪽
  );
  final from =
      shapes.where((e) => e.id == selectedId).firstOrNull ?? shapes.lastOrNull;
  const w = 0.2, h = w * 16 / 9; // 화면에서 정사각형
  var shape = PageShapeElement(
    id: PageElement.newId(),
    rect: kind.isLine
        ? const Rect.fromLTWH(0.35, 0.5, 0.3, 0)
        : const Rect.fromLTWH(0.5 - w / 2, 0.5 - h / 2, w, h),
    kind: kind,
  );
  if (from != null) {
    shape = shape.copyWith(
      fill: from.fill,
      fillAlpha: from.fillAlpha,
      stroke: from.stroke,
      strokeWidth: from.strokeWidth,
      fontSize: from.fontSize,
      color: from.color,
      bold: from.bold,
      align: from.align,
      fontFamily: from.fontFamily,
      valign: from.valign,
      gradient: from.gradient,
      dash: from.dash,
      shadow: from.shadow,
      headEnd: kind.isLine ? from.headEnd : null,
      tailEnd: kind.isLine && kind == from.kind ? from.tailEnd : null,
    );
  }
  return kind.isLine && shape.stroke == null
      ? shape.copyWith(stroke: Colors.white)
      : shape;
}

/// 끌어서 그린 도형: [base](기본 자리·서식)를 두 점 [from] → [to](슬라이드 비율)에 맞춘다.
/// 끌지 않았으면([dragged] false) 기본 크기 그대로 누른 자리를 가운데로. 선·연결선은 끝점이 두 점이고
/// [keepRatio] 면 45° 단위, 면 도형은 [keepRatio] 면 화면에서 정사각형.
@visibleForTesting
PageShapeElement drawnShape(
  PageShapeElement base,
  Offset from,
  Offset to, {
  required bool dragged,
  bool keepRatio = false,
}) {
  if (!dragged) {
    final r = base.rect;
    return base.copyWith(rect: base.fitRect(r.shift(from - r.center)));
  }
  const aspect = 16 / 9;
  var d = to - from;
  final line = base.kind.isLine || base.isOpenLine;
  if (keepRatio) {
    // 화면(16:9) 좌표에서 맞춘다.
    final w = d.dx * aspect, h = d.dy;
    if (line) {
      final ang =
          (math.atan2(h, w) / (math.pi / 4)).roundToDouble() * (math.pi / 4);
      final len = math.sqrt(w * w + h * h);
      d = Offset(len * math.cos(ang) / aspect, len * math.sin(ang));
    } else {
      final side = math.max(w.abs(), h.abs());
      d = Offset(side * w.sign / aspect, side * h.sign);
    }
  }
  final end = from + d;
  if (base.kind.isLine) return base.withLinePoints(from, end);
  return base.copyWith(
    rect: PageElement.clampRect(
      Rect.fromPoints(from, end),
      min: PageElement.minDragSize,
    ),
    // 연결선은 끈 방향대로(시작 = 누른 자리). 면 도형은 뒤집지 않는다.
    flipH: line ? from.dx > end.dx : base.flipH,
    flipV: line ? from.dy > end.dy : base.flipV,
  );
}

/// '도형 ▾' 의 특수 모양(말풍선·구름·별, 정의 이름 [preset]): 서식은 [newShape] 와 같은 규칙으로 이어받는다.
/// 말풍선은 글을 담으니 가로로 긴 상자(화면 30%×25%), 구름·별은 화면에서 정사각형. 꼬리 등 조절값은 정의 기본값.
@visibleForTesting
PageShapeElement newGeomShape(
  List<PageElement> elements,
  String? selectedId,
  String preset,
) {
  final geometry = PageGeometry.fromJson({'preset': preset});
  final open =
      geometry?.def?.paths.every((p) => p.fill == ShapeFillMode.none) ?? false;
  if (open) {
    // 연결선: 선처럼(선 서식을 이어받고, 채우기 없음·흰 선).
    final line = newShape(elements, selectedId, PageShapeKind.line);
    return line.copyWith(
      kind: PageShapeKind.rect,
      rect: const Rect.fromLTWH(0.35, 0.3, 0.3, 0.4),
      fill: null,
      geometry: geometry,
      tailEnd: line.effectiveTail,
    );
  }
  final base = newShape(elements, selectedId, PageShapeKind.rect);
  return base.copyWith(
    rect: preset.endsWith('Callout')
        ? const Rect.fromLTWH(0.35, 0.375, 0.3, 0.25)
        : base.rect,
    geometry: geometry,
  );
}

/// '모양 바꾸기': [tool]([PageShapeKind] 또는 정의 이름) 모양으로 바꾼다. 자리·회전·서식·글·단계는 그대로.
/// 선 ↔ 면 도형은 바꾸지 않는다(그대로 돌려준다). 조절값은 새 모양 기본값.
@visibleForTesting
PageShapeElement changeShape(PageShapeElement e, Object tool) {
  final toLine = switch (tool) {
    final PageShapeKind k => k.isLine,
    final String preset =>
      PageGeometry.fromJson({
            'preset': preset,
          })?.def?.paths.every((p) => p.fill == ShapeFillMode.none) ??
          false,
    _ => e.isOpenLine,
  };
  if (toLine != e.isOpenLine) return e;
  final changed = switch (tool) {
    // 기본 선 ↔ 연결선은 상자가 같아도 그리는 방식이 달라 자리만 이어 간다(끝점·방향 = flip).
    final PageShapeKind k => e.copyWith(kind: k, geometry: null),
    final String preset => e.copyWith(
      kind: PageShapeKind.rect, // 특수 모양은 정의가 그린다(kind 는 옛 앱용 사각형)
      geometry: PageGeometry.fromJson({'preset': preset}),
    ),
    _ => e,
  };
  // 선은 높이 0 상자·회전 없음, 연결선은 최소 크기 상자 — 새 모양 규칙으로 다시 맞춘다
  // (가로선 → 연결선이 0 높이로 안 보이거나, 회전된 연결선 → 선이 저장 뒤 튀지 않게).
  return changed.copyWith(
    rect: e.kind.isLine && !changed.kind.isLine
        ? PageElement.clampRect(changed.rect, min: PageElement.minDragSize)
        : changed.fitRect(changed.rect),
    rot: changed.kind.isLine ? 0 : null,
  );
}

/// 리본 도형 서식 하나를 도형에 적용한다. 선·화살표·연결선은 채우기·세로 맞춤이 없고 테두리를 '없음'으로 못 한다
/// (안 보이게 되니까) — 그런 값은 그대로 둔다.
/// 키: fill(Color? — 그라데이션도 끈다) · fill_alpha · stroke · stroke_width · valign · gradient('down'|'right'|'diag'|'radial'|'off')
/// · gradient_end(Color) · dash(String?) · shadow(bool) · head_end·tail_end([PageLineEnd]).
@visibleForTesting
PageShapeElement applyShapeFormat(
  PageShapeElement e,
  String key,
  Object? value,
) {
  final line = e.isOpenLine;
  if (key == 'shape') return changeShape(e, value!);
  return switch (key) {
    'fill' when !line => e.copyWith(fill: value as Color?, gradient: null),
    'fill_alpha' when !line => e.copyWith(
      fillAlpha: (value as double).clamp(0.0, 1.0),
    ),
    'stroke' when value != null || !line => e.copyWith(stroke: value as Color?),
    'stroke_width' => e.copyWith(
      strokeWidth: (value as double).clamp(
        0.0,
        PageShapeElement.maxStrokeWidth,
      ),
    ),
    'valign' when !line => e.copyWith(valign: value as PageVAlign),
    'gradient' when !line => _withGradient(e, value as String),
    'gradient_end' when !line && e.gradient != null => e.copyWith(
      gradient: PageGradient(
        stops: [e.gradient!.stops.first, (1, value as Color)],
        radial: e.gradient!.radial,
        angle: e.gradient!.angle,
      ),
    ),
    'dash' => e.copyWith(dash: value as String?),
    'shadow' => e.copyWith(shadow: value == true ? const PageShadow() : null),
    'head_end' when line => e.copyWith(headEnd: value as PageLineEnd),
    // 선은 끝 모양이 있으면 '화살표'로 둔다(옛 앱도 끝 삼각형은 그린다).
    'tail_end' when line => e.copyWith(
      tailEnd: value as PageLineEnd,
      kind: e.kind.isLine
          ? (value == PageLineEnd.none
                ? PageShapeKind.line
                : PageShapeKind.arrow)
          : null,
    ),
    _ => e,
  };
}

/// 그라데이션 켜기·방향 바꾸기. 첫 색 = 지금 채우기(없으면 흰색), 끝 색 = 지금 끝 색(없으면 첫 색을 어둡게).
PageShapeElement _withGradient(PageShapeElement e, String mode) {
  if (mode == 'off') {
    return e.copyWith(gradient: null, fill: e.gradient?.firstColor ?? e.fill);
  }
  final first =
      e.gradient?.stops.first.$2 ??
      (e.fill ?? Colors.white).withValues(alpha: e.fillAlpha);
  final last =
      e.gradient?.stops.last.$2 ??
      Color.lerp(first, const Color(0xFF000000), 0.45)!;
  final gradient = PageGradient(
    stops: [(0, first), (1, last)],
    radial: mode == 'radial',
    angle: switch (mode) {
      'right' => 0,
      'diag' => 45,
      _ => 90,
    },
  );
  return e.copyWith(
    gradient: gradient,
    fill: gradient.firstColor.withValues(alpha: 1),
  );
}

/// 빈 곳 끌기 범위([range], 슬라이드 비율)에 걸친 요소 id(모르는 요소 빼고, 목록 순서).
@visibleForTesting
List<String> pageElementsInRange(List<PageElement> elements, Rect range) => [
  for (final e in elements)
    if (e is! PageUnknownElement && e.bounds.overlaps(range)) e.id,
];

/// 고른 요소들([ids])을 맞춘 목록. 하나면 슬라이드(0~1) 기준, 여럿이면 고른 것을 모두 감싸는 범위 기준.
@visibleForTesting
List<PageElement> alignPageElements(
  List<PageElement> elements,
  Set<String> ids,
  PageAlign align,
) {
  final picked = [
    for (final e in elements)
      if (ids.contains(e.id)) e,
  ];
  if (picked.isEmpty) return elements;
  // 돌린 요소는 돌린 바깥 상자([PageElement.bounds])로 맞춘다.
  final ref = picked.length == 1
      ? const Rect.fromLTWH(0, 0, 1, 1)
      : picked.map((e) => e.bounds).reduce((a, b) => a.expandToInclude(b));
  return [
    for (final e in elements)
      if (!ids.contains(e.id))
        e
      else if (e.bounds case final b)
        e.copyWith(
          rect: e.fitRect(
            e.rect.translate(
              switch (align) {
                PageAlign.left => ref.left - b.left,
                PageAlign.center => ref.center.dx - b.center.dx,
                PageAlign.right => ref.right - b.right,
                _ => 0,
              },
              switch (align) {
                PageAlign.top => ref.top - b.top,
                PageAlign.middle => ref.center.dy - b.center.dy,
                PageAlign.bottom => ref.bottom - b.bottom,
                _ => 0,
              },
            ),
          ),
        ),
  ];
}

/// 이름 칸을 비웠을 때 쓰는 이름: 첫 글 상자(도형 안·표 칸 글 포함) 첫 줄 → 시계·타이머 종류 → '슬라이드 편집 페이지'.
String pageAutoName(List<PageElement> elements) {
  for (final e in flatElements(elements)) {
    if (e is PageTextElement) {
      final line = e.text
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      if (line.isNotEmpty) return line;
    }
  }
  if (elements.whereType<PageClockElement>().firstOrNull case final clock?) {
    return clock.spec.label;
  }
  return '슬라이드 편집 페이지';
}

/// 벡터 [v] 를 [deg]도(시계 방향, 화면 y 아래) 돌린다.
Offset rotateOffset(Offset v, double deg) {
  if (deg == 0) return v;
  final a = deg * math.pi / 180;
  final c = math.cos(a), s = math.sin(a);
  return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
}

/// 돌린 요소의 크기 손잡이 [h] 로 [start] → [next] 로 늘렸을 때, 반대쪽 손잡이가 화면에서 제자리에 있게 [next] 를 옮긴다.
/// [size] = 캔버스 픽셀(회전은 픽셀 공간). 회전이 없으면 그대로.
@visibleForTesting
Rect keepRotatedAnchor(
  Rect start,
  Rect next,
  PageHandle h,
  double rot,
  Size size,
) {
  if (rot == 0) return next;
  final opp = Offset(1 - h.anchor.dx, 1 - h.anchor.dy);
  Offset world(Rect r) {
    final p = Offset(
      (r.left + r.width * opp.dx) * size.width,
      (r.top + r.height * opp.dy) * size.height,
    );
    final c = Offset(r.center.dx * size.width, r.center.dy * size.height);
    return c + rotateOffset(p - c, rot);
  }

  final shift = world(start) - world(next);
  return next.shift(Offset(shift.dx / size.width, shift.dy / size.height));
}

/// 손잡이 8개. 이름 = 움직이는 변.
enum PageHandle {
  topLeft(movesLeft: true, movesTop: true),
  top(movesTop: true),
  topRight(movesRight: true, movesTop: true),
  right(movesRight: true),
  bottomRight(movesRight: true, movesBottom: true),
  bottom(movesBottom: true),
  bottomLeft(movesLeft: true, movesBottom: true),
  left(movesLeft: true);

  const PageHandle({
    this.movesLeft = false,
    this.movesTop = false,
    this.movesRight = false,
    this.movesBottom = false,
  });

  final bool movesLeft;
  final bool movesTop;
  final bool movesRight;
  final bool movesBottom;

  bool get isCorner => (movesLeft || movesRight) && (movesTop || movesBottom);

  /// 상자 위 자리(0~1).
  Offset get anchor => Offset(
    movesLeft ? 0 : (movesRight ? 1 : 0.5),
    movesTop ? 0 : (movesBottom ? 1 : 0.5),
  );

  MouseCursor get cursor => switch (this) {
    topLeft || bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
    topRight || bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
    left || right => SystemMouseCursors.resizeLeftRight,
    top || bottom => SystemMouseCursors.resizeUpDown,
  };
}

/// [start] 를 [handle] 로 [delta](슬라이드 비율)만큼 끈 결과. 반대쪽 변·모서리는 그대로다.
/// [keepAspect] 면(모서리일 때만) [start] 의 비율을 지킨다. 마지막에 [PageElement.clampRect].
/// 하한은 [PageElement.minDragSize], 이미 더 작으면 [start] 크기(잡는 순간 커지지 않게).
@visibleForTesting
Rect resizePageRect(
  Rect start,
  PageHandle handle,
  Offset delta, {
  bool keepAspect = false,
}) {
  final minW = math.min(PageElement.minDragSize, start.width);
  final minH = math.min(PageElement.minDragSize, start.height);
  var l = start.left, t = start.top, r = start.right, b = start.bottom;
  if (handle.movesLeft) l = math.min(l + delta.dx, r - minW);
  if (handle.movesRight) r = math.max(r + delta.dx, l + minW);
  if (handle.movesTop) t = math.min(t + delta.dy, b - minH);
  if (handle.movesBottom) b = math.max(b + delta.dy, t + minH);
  if (keepAspect && handle.isCorner && start.height > 0) {
    final ratio = start.width / start.height;
    var w = r - l, h = b - t;
    // 더 많이 바뀐 쪽을 따라간다.
    if (w / start.width >= h / start.height) {
      h = w / ratio;
    } else {
      w = h * ratio;
    }
    if (w < minW) (w, h) = (minW, minW / ratio);
    if (h < minH) (w, h) = (minH * ratio, minH);
    if (handle.movesLeft) {
      l = r - w;
    } else {
      r = l + w;
    }
    if (handle.movesTop) {
      t = b - h;
    } else {
      b = t + h;
    }
  }
  return PageElement.clampRect(Rect.fromLTRB(l, t, r, b));
}

/// 손잡이(20px) 사이에 요소를 잡아 옮길 자리가 남는 가장 짧은 길이(화면 px).
const double _handleRoom = 36;

/// 표를 [rect] 크기로. 열·행 비율은 그대로, 글자 크기도 그대로라 글보다 낮아지는 행만 글 높이에서 멈춘다.
/// [keepBottom] = 위 변을 끄는 중(아래 변 고정). 자리만 옮기면 행 높이를 건드리지 않는다.
@visibleForTesting
PageTableElement resizeTable(
  PageTableElement t,
  Rect rect, {
  bool keepBottom = false,
}) {
  final next = t.copyWith(rect: rect);
  final moved =
      (rect.width - t.rect.width).abs() < 1e-6 &&
      (rect.height - t.rect.height).abs() < 1e-6;
  return moved ? next : fitTableRows(next, keepBottom: keepBottom);
}

/// 표의 칸 경계 하나. [row] = 행 경계(위 행의 높이), 아니면 열 경계(양옆 열). [at] = 경계 번호(1부터).
typedef PageTableEdge = ({bool row, int at});

/// [p](1920x1080 px)에서 잡히는 경계. [scale] = 화면 px / 1920 px. 화면에서 경계 양쪽 4px(좁은 칸은 2px 까지),
/// 합친 칸 안쪽·맨 위·왼쪽·오른쪽 변은 안 잡힌다. 표가 아주 작으면 옮기기만 되게 경계를 끈다.
@visibleForTesting
PageTableEdge? tableEdgeAt(PageTableElement t, Offset p, double scale) {
  PageTableEdge? best;
  var nearest = double.infinity;
  // 열을 먼저 봐서 거리가 같으면 열.
  for (final row in [false, true]) {
    final edges = row ? t.ys : t.xs;
    if ((edges.last - edges.first) * scale < _handleRoom) continue;
    final v = row ? p.dy : p.dx;
    final k = row
        ? PageTableElement.indexAt(t.xs, p.dx)
        : PageTableElement.indexAt(t.ys, p.dy);
    final last = edges.length - 1;
    for (var at = 1; at <= (row ? last : last - 1); at++) {
      final d = v - edges[at];
      if (at == last && d > 0) continue;
      final side = d <= 0 ? at - 1 : at;
      final reach =
          ((edges[side + 1] - edges[side]) * scale / 4).clamp(2.0, 4.0) / scale;
      if (d.abs() > reach || d.abs() >= nearest) continue;
      if (t.insideMerged(row: row, at: at, k: k)) continue;
      nearest = d.abs();
      best = (row: row, at: at);
    }
  }
  return best;
}

/// 경계를 [delta](1920x1080 px)만큼 끈 표. 열 = 양옆 두 열만 나눠 갖고(표 폭 그대로) 좁아져 글이 넘치는 행은 늘린다.
/// 행 = 그 행과 표 높이만, 글 높이에서 멈춘다. 끄는 동안 늘 시작한 표에서 다시 계산한다.
@visibleForTesting
PageTableElement dragTableEdge(
  PageTableElement t,
  PageTableEdge edge,
  double delta,
) {
  final i = edge.at - 1;
  if (delta == 0) return t;
  if (edge.row) {
    final heights = t.rowHeights;
    var least = 1.0;
    for (final cell in t.cells) {
      if (i < cell.r || i >= cell.r + cell.rs) continue;
      final others = [
        for (var r = cell.r; r < cell.r + cell.rs; r++)
          if (r != i) heights[r],
      ].fold(0.0, (a, b) => a + b);
      least = math.max(least, tableCellNeed(t, cell) - others);
    }
    heights[i] = math.max(least, (heights[i] + delta).roundToDouble());
    return t.withSizes(heights: heights);
  }
  final widths = t.colWidths;
  const floor = PageElement.minDragSize * PageTableElement.pxWidth;
  double slack(double w) => w - math.min(w, floor.ceilToDouble());
  final d = delta
      .clamp(-slack(widths[i]), slack(widths[i + 1]))
      .roundToDouble();
  if (d == 0) return t;
  widths[i] += d;
  widths[i + 1] -= d;
  bool covers(PageTableCell cell, int c) => cell.c <= c && c < cell.c + cell.cs;
  return fitTableRows(
    t.withSizes(widths: widths),
    where: (cell) => covers(cell, i) != covers(cell, i + 1),
  );
}

/// 리본 도형 서식 하나를 표에 적용한다. [range] 가 있으면 그 칸들만(테두리는 [strokeTableRange]), 없으면 모든 칸.
/// 표 전체의 테두리 색은 있는 선만 바꾸고, 하나도 없으면 모든 경계·바깥 변에 1pt 로 만든다.
@visibleForTesting
PageTableElement applyTableFormat(
  PageTableElement t,
  String key,
  Object? value, {
  PageTableRange? range,
}) {
  PageTableLine line(PageTableLine l, {Color? stroke, double? width}) => (
    row: l.row,
    at: l.at,
    from: l.from,
    to: l.to,
    stroke: stroke ?? l.stroke,
    width: width ?? l.width,
    dash: l.dash,
  );
  switch (key) {
    case 'stroke' || 'stroke_width' when range != null:
      return strokeTableRange(t, range, key, value);
    case 'stroke' when value == null:
      return t.copyWith(lines: const []);
    case 'stroke':
      final color = value as Color;
      return t.copyWith(
        lines: t.lines.isEmpty
            ? t.gridLines(color, 1)
            : [for (final l in t.lines) line(l, stroke: color)],
      );
    case 'stroke_width':
      final width = (value as double).clamp(
        0.0,
        PageShapeElement.maxStrokeWidth,
      );
      return t.copyWith(
        lines: [for (final l in t.lines) line(l, width: width)],
      );
    case 'fill' || 'fill_alpha' || 'gradient' || 'gradient_end' || 'valign':
      return t.mapCells(
        (box) => applyShapeFormat(box, key, value),
        where: (c) =>
            inTableRange(range, c) &&
            (key != 'fill_alpha' || c.box.fill != null),
      );
    default:
      return t;
  }
}

/// 표를 칸·테두리 도형으로 나눈다(그림은 그대로). 글도 채우기도 없는 칸은 안 만든다.
/// 클릭 순서는 도형마다 옮기고 움직이는 효과는 뺀다.
@visibleForTesting
List<PageShapeElement> splitTable(PageTableElement t) => [
  for (final part in t.parts)
    if (part.kind.isLine ||
        part.fill != null ||
        part.gradient != null ||
        part.text.trim().isNotEmpty)
      part.copyWith(
        id: PageElement.newId(),
        appear: t.appear,
        disappear: t.disappear,
      ),
];

/// 새 그림 자리: 원래 비율, 슬라이드의 60% 안(키우지는 않음), 가운데에서 [index]×3% 오른쪽 아래.
@visibleForTesting
Rect newImageRect(Size pixels, int index) {
  const w = PageCanvas.width, h = PageCanvas.height;
  final scale = [
    1.0,
    0.6 * w / pixels.width,
    0.6 * h / pixels.height,
  ].reduce(math.min);
  final rw = pixels.width * scale / w, rh = pixels.height * scale / h;
  final shift = 0.03 * index;
  return PageElement.clampRect(
    Rect.fromLTWH((1 - rw) / 2 + shift, (1 - rh) / 2 + shift, rw, rh),
  );
}

/// '원래 비율로': 너비는 두고 높이를 그림 비율에 맞춘다.
@visibleForTesting
Rect originalAspectRect(Rect rect, Size pixels) => PageElement.clampRect(
  Rect.fromLTWH(
    rect.left,
    rect.top,
    rect.width,
    rect.width *
        PageCanvas.width /
        PageCanvas.height *
        pixels.height /
        pixels.width,
  ),
);

/// 편집 창 되돌리기 기록(요소 목록 통째로, 최대 [limit]개).
@visibleForTesting
class PageEditHistory {
  static const int limit = 50;
  final List<List<PageElement>> _undo = [];
  final List<List<PageElement>> _redo = [];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// 바꾸기 직전 상태를 남긴다. 다시 하기 기록은 버린다.
  void record(List<PageElement> before) {
    _undo.add(before);
    if (_undo.length > limit) _undo.removeAt(0);
    _redo.clear();
  }

  /// 마지막 기록을 버린다(시작했다가 취소한 끌기 — 되돌릴 것이 없다).
  void dropLast() {
    if (_undo.isNotEmpty) _undo.removeLast();
  }

  List<PageElement>? undo(List<PageElement> current) {
    if (_undo.isEmpty) return null;
    _redo.add(current);
    return _undo.removeLast();
  }

  List<PageElement>? redo(List<PageElement> current) {
    if (_redo.isEmpty) return null;
    _undo.add(current);
    return _redo.removeLast();
  }
}

/// 순서 바꾸기 종류(목록 뒤가 위).
enum PageOrder { toFront, forward, backward, toBack }

/// 고른 요소들([ids])의 순서를 바꾼 목록. 고른 것끼리의 순서는 지킨다.
@visibleForTesting
List<PageElement> reorderPageElements(
  List<PageElement> elements,
  Set<String> ids,
  PageOrder order,
) {
  bool picked(PageElement e) => ids.contains(e.id);
  switch (order) {
    case PageOrder.toFront:
      return [...elements.whereNot(picked), ...elements.where(picked)];
    case PageOrder.toBack:
      return [...elements.where(picked), ...elements.whereNot(picked)];
    case PageOrder.forward:
      final next = [...elements];
      for (var i = next.length - 2; i >= 0; i--) {
        if (picked(next[i]) && !picked(next[i + 1])) {
          next.insert(i + 1, next.removeAt(i));
        }
      }
      return next;
    case PageOrder.backward:
      final next = [...elements];
      for (var i = 1; i < next.length; i++) {
        if (picked(next[i]) && !picked(next[i - 1])) {
          next.insert(i - 1, next.removeAt(i));
        }
      }
      return next;
  }
}

extension<T> on Iterable<T> {
  Iterable<T> whereNot(bool Function(T) test) => where((e) => !test(e));
}

/// 슬라이드 편집 페이지 편집 창. 그림·글 상자를 끌어 옮기고 손잡이로 크기를 바꾸며,
/// 글은 캔버스 위 그 자리에서 고친다(더블클릭·Enter·F2, 위 리본 = 글자 서식).
/// [확인] 을 누르면 [compose] 로 PNG 를 굽고(실패하면 창이 남는다) 결과를 돌려준다.
class PageEditorDialog extends StatefulWidget {
  const PageEditorDialog({
    super.key,
    this.name = '',
    this.elements,
    this.background,
    required this.style,
    required this.compose,
    required this.readClipboardImage,
    this.templates = const [],
    this.templateMode = false,
    this.isNew = false,
  });

  /// 지금 페이지 이름(항목 `sourceName`). 자동 이름과 같으면 이름 칸을 비워 둔다.
  final String name;

  /// null 이면 새 페이지('제목' 글 상자 하나로 시작).
  final List<PageElement>? elements;
  final SlideBackground? background;
  final ExportStyle style;

  /// 요소를 [background] 위에 PNG 한 장으로 굽는다. 클릭 단계마다 한 번씩 부른다.
  final Future<String> Function(
    List<PageElement> elements,
    SlideBackground background,
  )
  compose;

  /// 클립보드 그림 경로(없으면 null). `PythonBridge.clipboardImage`.
  final Future<String?> Function() readClipboardImage;

  /// '페이지 배경' 패널의 '틀 배경' 칩(색·그림만 가져온다). 비면 줄째 숨긴다.
  final List<PageTemplate> templates;

  /// 페이지 틀을 고친다: 이름 칸이 '틀 이름', 틀 칩 없음, 빈 글 상자도 결과에 남긴다
  /// (광고 내용·생일자 이름 자리 — 구운 썸네일에는 안 나온다).
  final bool templateMode;

  /// [elements] 가 있어도 새 페이지로 연다(틀로 새로 넣기): 새 페이지 제목, 첫 빈 글 상자를 골라 둔다.
  final bool isNew;

  @override
  State<PageEditorDialog> createState() => _PageEditorDialogState();
}

enum _EditorPanelTab {
  properties('속성'),
  elements('요소'),
  animation('애니메이션');

  const _EditorPanelTab(this.label);
  final String label;
}

class _PageEditorDialogState extends State<PageEditorDialog> {
  static const _pageImages = BackgroundImageLibrary.pages();

  /// 페이지 배경 이미지는 리본 '공통' 탭과 같은 공통 모음에서 고른다(`page_images/` 아님).
  static const _backgroundImages = BackgroundImageLibrary();
  static const _backgroundVideos = BackgroundImageLibrary.videos();
  static const _swatches = <(Color, String)>[
    (Color(0xFFFFFFFF), '흰색'),
    (Color(0xFFEDEDED), '밝은 회색'),
    (Color(0xFF9E9E9E), '회색'),
    (Color(0xFF424242), '짙은 회색'),
    (Color(0xFF000000), '검정'),
    (Color(0xFFFFF176), '노랑'),
  ];

  late final bool _isNew = widget.isNew || widget.elements == null;
  late final List<PageElement> _initialElements =
      widget.elements ??
      [
        PageTextElement(
          id: PageElement.newId(),
          rect: const Rect.fromLTWH(0.05, 0.06, 0.9, 0.15),
          text: '제목',
          fontSize: 48,
        ),
      ];
  late List<PageElement> _elements = _initialElements;

  /// 페이지 배경(색·그림). 되돌리기에는 넣지 않는다.
  late final SlideBackground _initialBackground =
      widget.background ?? SlideBackground.fromStyle(widget.style);
  late SlideBackground _background = _initialBackground;
  late final String _initialName = widget.name == pageAutoName(_initialElements)
      ? ''
      : widget.name;
  late final _nameController = TextEditingController(text: _initialName);

  /// 캔버스 안 편집기 문서. 편집을 시작할 때 그 글 상자 글로 갈아 끼운다.
  final _quill = QuillController.basic();
  final _quillScroll = ScrollController();
  final _editorKey = GlobalKey<EditorState>();
  bool _syncingQuill = false;
  final _history = PageEditHistory();

  final _rootFocus = FocusNode(debugLabel: 'page-editor');
  final _canvasFocus = FocusNode(debugLabel: 'page-editor-canvas');
  final _textFocus = FocusNode(debugLabel: 'page-editor-text');

  Map<String, ui.Image> _images = {};
  ui.Image? _backgroundImage;

  /// 배경 그림을 다 읽었는지(읽는 중에는 '파일 없음' 안내를 띄우지 않는다).
  bool _backgroundLoaded = false;

  /// 고른 요소 id(고른 순서). 손잡이·위치 칸은 하나일 때만.
  List<String> _selection = const [];

  /// 캔버스 안에서 글을 고치는 글 상자(늘 [_selection] 의 하나뿐인 요소).
  String? _editingId;
  String? _hoverId;

  /// 끄는 요소들의 시작 자리와 누적 이동(px 이 아니라 비율).
  Map<String, Rect>? _dragStarts;
  Rect? _resizeStart;
  PageTableElement? _resizeTable;

  /// 표의 마지막으로 편집한 칸 id(Enter·F2 로 돌아갈 자리).
  String? _lastCell;

  /// 고른 칸들의 두 모서리(행, 열) — 처음 누른 칸과 마지막에 누르거나 끈 칸. null 이면 칸을 안 골랐다.
  (int, int)? _cellAnchor;
  (int, int)? _cellHead;

  /// 칸 범위를 끌어서 고르는 중(고른 칸이 있을 때 표 안 끌기).
  bool _cellDrag = false;

  /// 칸 글 편집 중에 표를 누른 칸 — 다른 칸까지 끌면 칸 고르기가 된다.
  (int, int)? _editPress;

  /// 표를 누르기 전에 이미 그 표만 골라져 있었는지 — 그때만 칸 경계를 끈다.
  bool _pressedSelected = false;

  /// 마우스가 올라간 칸 경계(고른 표)와 끄는 중인 경계(시작한 표에서 늘 다시 계산).
  PageTableEdge? _hoverEdge;
  ({PageTableEdge edge, PageTableElement start})? _edgeDrag;

  /// 회전 손잡이를 누른 때 손잡이 칸의 왼쪽 위(캔버스 좌표) — 끄는 동안 포인터 자리 = 이것 + localPosition.
  Offset? _rotateOrigin;
  Offset _dragTotal = Offset.zero;
  bool _dragging = false;

  /// 선·화살표 끝점을 끌기 시작할 때의 두 점.
  (Offset, Offset)? _lineStart;

  /// 노란 조절 손잡이를 끄는 중: 요소, 손잡이 번호, 시작 모양, 시작 손잡이 자리(상자 px), 누적 이동(px).
  ({String id, int index, PageGeometry start, Offset point})? _adjust;
  Offset _adjustTotal = Offset.zero;

  /// 빈 곳 끌기 범위(슬라이드 비율)와 그 전에 골라 둔 것(Shift/⌘·Ctrl 이면 더한다).
  /// '도형 ▾' 에서 고른 뒤 끌어서 그리기 — [PageShapeKind] 또는 정의 이름. null 이면 그리기 아님.
  Object? _drawTool;

  /// 그리는 중인 두 점(캔버스 픽셀).
  Offset? _drawFrom;
  Offset? _drawTo;

  Offset? _marqueeFrom;
  Offset? _marqueeTo;
  List<String> _marqueeBase = const [];

  /// 누를 때 Shift/⌘·Ctrl 를 쥐고 있었는지(손을 뗄 때 여러 개 고르기를 하나로 줄이지 않게).
  bool _tapAdditive = false;

  /// 더블클릭한 자리 — 편집을 시작하면 그 자리에 커서를 놓는다.
  Offset? _doubleTapAt;

  /// 연달아 바뀌는 값(글 편집 하나, 위치 칸 등)의 되돌리기 묶음: 묶음 첫 변경에만 기록한다.
  bool _editSession = false;

  bool _pasting = false;
  bool _composing = false;
  bool _showCompactProperties = false;
  bool _showDesktopProperties = true;
  bool _showAppearanceTools = false;
  _EditorPanelTab _panelTab = _EditorPanelTab.properties;
  String? _message;
  bool _messageIsError = false;
  Timer? _messageTimer;

  @override
  void initState() {
    super.initState();
    _quill.addListener(_onQuillChanged);
    _loadImages();
    _loadBackgroundImage();
    final first =
        _initialElements
            .whereType<PageTextElement>()
            // 빈 도형(띠·자막 상자)은 '첫 빈 글 상자'가 아니다.
            .where(
              (e) =>
                  e is! PageShapeElement &&
                  e.holdsText &&
                  e.text.trim().isEmpty,
            )
            .firstOrNull ??
        _initialElements.where(_selectable).firstOrNull;
    if (_isNew && first != null) {
      _selection = [first.id];
      // 새 페이지 제목('제목')은 통째로 골라 두어 치면 바뀐다.
      if (first is PageTextElement) _startEdit(selectAll: true, inInit: true);
    }
  }

  Future<void> _loadImages() async {
    final loaded = await PageComposer.loadImages([
      for (final e in _elements)
        if (e is PageImageElement) e.path,
    ]);
    if (!mounted) {
      for (final image in loaded.values) {
        image.dispose();
      }
      return;
    }
    setState(() => _images = {..._images, ...loaded});
  }

  /// 지금 배경 그림을 읽는다. 그 사이 배경이 또 바뀌었으면 읽은 것을 버린다.
  Future<void> _loadBackgroundImage() async {
    final path = _background.imagePath;
    final image = path == null || path.isEmpty
        ? null
        : (await PageComposer.loadImages([path]))[path];
    if (!mounted || _background.imagePath != path) {
      image?.dispose();
      return;
    }
    _disposeAfterFrame(_backgroundImage);
    setState(() {
      _backgroundImage = image;
      _backgroundLoaded = true;
    });
  }

  /// 지난 프레임이 아직 그리고 있을 수 있어 다음 프레임 뒤에 놓는다.
  void _disposeAfterFrame(ui.Image? image) {
    if (image == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }

  void _setBackground(SlideBackground next) {
    final reload = next.imagePath != _background.imagePath;
    setState(() {
      _background = next;
      if (reload) {
        _disposeAfterFrame(_backgroundImage);
        _backgroundImage = null;
        _backgroundLoaded = false;
      }
    });
    if (reload) _loadBackgroundImage();
  }

  @override
  void dispose() {
    _messageTimer?.cancel();
    for (final image in {..._images.values, ?_backgroundImage}) {
      image.dispose();
    }
    _images.clear(); // 닫힌 뒤 끝나는 _addImageFiles 가 두 번 해제하지 않게
    _nameController.dispose();
    _quill.dispose();
    _quillScroll.dispose();
    _rootFocus.dispose();
    _canvasFocus.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  // ── 상태 ────────────────────────────────────────────────────────────

  /// 이 판이 모르는 요소는 고를 수 없다(그리지도 않는다).
  static bool _selectable(PageElement e) => e is! PageUnknownElement;

  /// 요소, 또는 표의 칸(편집 중인 칸은 제자리에 놓인 사각형 도형으로 — 글·서식이 도형과 같은 길을 쓴다).
  PageElement? _byId(String? id) {
    if (id == null) return null;
    for (final e in _elements) {
      if (e.id == id) return e;
      if (e is PageTableElement) {
        if (e.cellById(id) case final cell?) return e.cellShape(cell);
      }
    }
    return null;
  }

  /// 칸을 편집 중인 표.
  PageTableElement? get _editingTable => switch (_selected) {
    final PageTableElement t when _editingId != null => t,
    _ => null,
  };

  /// 고른 칸 범위. 표 하나만 골랐고 칸을 골랐을 때만(되돌리기로 표가 작아졌으면 없음).
  PageTableRange? get _cellRange {
    final a = _cellAnchor, b = _cellHead;
    final t = _selected;
    if (a == null || b == null || t is! PageTableElement) return null;
    if (math.max(a.$1, b.$1) >= t.rows.length ||
        math.max(a.$2, b.$2) >= t.cols.length) {
      return null;
    }
    return tableRange(t, a, b);
  }

  /// 서식·행·열 버튼이 다루는 칸: 고른 칸, 없으면 편집 중인 칸. null 이면 표 전체.
  PageTableRange? get _targetRange {
    if (_cellRange case final range?) return range;
    final t = _editingTable;
    final cell = t?.cellById(_editingId);
    return cell == null
        ? null
        : tableRange(t!, (cell.r, cell.c), (cell.r, cell.c));
  }

  void _pickCells((int, int)? anchor, [(int, int)? head]) => setState(() {
    _cellAnchor = anchor;
    _cellHead = head ?? anchor;
  });

  /// 표 안 자리 [p](1920x1080 px)의 칸.
  static (int, int) _cellAt(PageTableElement t, Offset p) {
    final cell = t.cellAtPoint(p);
    return (cell.r, cell.c);
  }

  /// 방향키: 고른 칸을 옆 칸으로([extend] = Shift, 범위를 늘리거나 줄인다).
  void _moveCell(PageTableElement t, int dr, int dc, {required bool extend}) {
    final (r, c) = _cellHead!;
    final cell = t.cellAt(r, c);
    int step(int v, int start, int span, int d, int n) =>
        (d > 0 ? start + span : (d < 0 ? start - 1 : v)).clamp(0, n - 1);
    final head = (
      step(r, cell.r, cell.rs, dr, t.rows.length),
      step(c, cell.c, cell.cs, dc, t.cols.length),
    );
    _pickCells(extend ? _cellAnchor : head, head);
  }

  /// 고른 칸들의 글을 지운다(서식은 남는다).
  void _clearCells(PageTableElement t, PageTableRange range) {
    if (!t.cells.any((c) => inTableRange(range, c) && c.box.text.isNotEmpty)) {
      return;
    }
    _editSession = false;
    _replace(
      t.mapCells(
        (box) => box.copyWith(text: '', rich: null),
        where: (c) => inTableRange(range, c),
      ),
    );
  }

  /// 표 모양 바꾸기(행·열·합치기) 하나 = 되돌리기 하나. 끝나면 [from]~[to] 칸을 골라 둔다.
  void _changeTable(PageTableElement next, (int, int) from, (int, int) to) {
    _exitEdit();
    _editSession = false;
    _replace(next);
    (int, int) inside((int, int) v) => (
      v.$1.clamp(0, next.rows.length - 1),
      v.$2.clamp(0, next.cols.length - 1),
    );
    _pickCells(inside(from), inside(to));
    _canvasFocus.requestFocus();
  }

  void _insertLines({required bool row, required bool after}) {
    final t = _selected, g = _targetRange;
    if (t is! PageTableElement || g == null) return;
    final next = insertTableLines(t, g, row: row, after: after);
    if (next == null) {
      _showMessage('표는 칸 $maxTableCells개까지 만들 수 있습니다.', autoClear: true);
      return;
    }
    // 새로 넣은 행·열 전체를 골라 둔다.
    if (row) {
      final at = after ? g.rEnd : g.r;
      _changeTable(next, (at, 0), (at + g.rEnd - g.r - 1, t.cols.length - 1));
    } else {
      final at = after ? g.cEnd : g.c;
      _changeTable(next, (0, at), (t.rows.length - 1, at + g.cEnd - g.c - 1));
    }
  }

  void _deleteLines({required bool row}) {
    final t = _selected, g = _targetRange;
    if (t is! PageTableElement || g == null) return;
    final next = deleteTableLines(t, g, row: row);
    if (next == null) {
      _delete(); // 모든 행·열을 지우면 표도 없다
      return;
    }
    _changeTable(next, (g.r, g.c), (g.r, g.c));
  }

  void _mergeCells({required bool split}) {
    final t = _selected, g = _targetRange;
    if (t is! PageTableElement || g == null) return;
    _changeTable(
      split ? splitTableRange(t, g) : mergeTableRange(t, g),
      (g.r, g.c),
      (g.rEnd - 1, g.cEnd - 1),
    );
  }

  String? get _selectedId => _selection.length == 1 ? _selection.single : null;

  /// 하나만 골랐을 때 그 요소.
  PageElement? get _selected => _byId(_selectedId);

  List<PageElement> get _selectedElements => [
    for (final e in _elements)
      if (_selection.contains(e.id)) e,
  ];

  bool get _dirty =>
      !listEquals(_elements, _initialElements) ||
      _background != _initialBackground ||
      _nameController.text.trim() != _initialName;

  bool get _inTextField =>
      _textFocus.hasFocus ||
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null;

  bool get _isMac => Platform.isMacOS;

  /// 요소 목록을 바꾼다. [record] 면 바꾸기 전 상태를 되돌리기에 남긴다.
  void _commit(List<PageElement> next, {bool record = true}) {
    if (record) _history.record(_elements);
    setState(() => _elements = next);
  }

  /// 요소를 바꾼다. 표의 칸([_byId] 가 준 것)이면 그 칸에 되돌려 넣고, 글이 넘치면 그 행을 늘린다.
  void _replace(PageElement element, {bool record = true}) => _commit([
    for (final e in _elements)
      if (e.id == element.id)
        element
      else if (e is PageTableElement && element is PageShapeElement)
        _withCell(e, element)
      else
        e,
  ], record: record);

  static PageTableElement _withCell(PageTableElement t, PageShapeElement part) {
    if (t.cellById(part.id) == null) return t;
    bool same(PageTableCell c) => t.cellId(c) == part.id;
    return fitTableRows(t.mapCells((_) => part, where: same), where: same);
  }

  /// 글 편집·위치 칸처럼 연달아 바뀌는 값: 묶음 첫 변경에만 기록한다.
  void _replaceInSession(PageElement element) {
    final record = !_editSession;
    _editSession = true;
    _replace(element, record: record);
  }

  void _select(Iterable<String> ids) {
    final next = ids.toList();
    if (_editingId != null && !(next.length == 1 && next[0] == _editingId)) {
      _exitEdit(focusCanvas: false);
    }
    _editSession = false;
    _cellAnchor = _cellHead = null;
    setState(() => _selection = next);
  }

  // ── 캔버스 안 글 편집 ───────────────────────────────────────────────

  /// 고른 글 상자 하나를 그 자리에서 편집한다. 커서는 [at](화면 좌표)이 있으면 그 자리, 아니면 글 끝.
  /// 표를 골랐으면 [cell](칸 id, 없으면 마지막에 편집한 칸, 그것도 없으면 첫 칸)을 편집한다.
  void _startEdit({
    String? cell,
    Offset? at,
    bool selectAll = false,
    bool inInit = false,
  }) {
    var e = _selected;
    if (e is PageTableElement) {
      final picked = e.cellById(cell) ?? e.cellById(_lastCell) ?? e.cells.first;
      _lastCell = e.cellId(picked);
      e = e.cellShape(picked);
    }
    if (e is! PageTextElement || !e.holdsText) return;
    final id = e.id;
    _cellAnchor = _cellHead = null;
    // 편집 하나(시작~끝) = 창 되돌리기 한 묶음. 편집 중 ⌘Z 는 Quill 의 글자 단위 되돌리기다.
    _editSession = false;
    _syncingQuill = true;
    try {
      // fromJson: insert 로 만들면 그 삽입이 Quill undo 기록에 남아 ⌘Z 가 글을 지운다.
      _quill.document = pageEditorDocument(e);
      // 고르기까지 묶어 막는다: 칸에서 칸으로 옮길 때 _editingId 는 아직 앞 칸이라 새 칸 글이 앞 칸에 담긴다.
      _quill.updateSelection(
        TextSelection(
          baseOffset: selectAll ? 0 : _quill.document.length - 1,
          extentOffset: _quill.document.length - 1,
        ),
        ChangeSource.local,
      );
    } finally {
      _syncingQuill = false;
    }
    if (inInit) {
      _editingId = id;
    } else {
      setState(() => _editingId = id);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _editingId != id) return;
      _textFocus.requestFocus();
      if (at != null) {
        _editorKey.currentState?.renderEditor.selectPositionAt(
          from: at,
          cause: SelectionChangedCause.tap,
        );
      }
    });
  }

  /// 칸 편집 중 Tab·Shift+Tab: 다음·이전 칸(합친 칸은 한 번만). 처음·마지막 칸에서는 그대로 있는다.
  void _tabCell(bool back) {
    final t = _editingTable;
    if (t == null) return;
    final i = t.cells.indexWhere((c) => t.cellId(c) == _editingId);
    final next = i + (back ? -1 : 1);
    if (i < 0 || next < 0 || next >= t.cells.length) return;
    _startEdit(cell: t.cellId(t.cells[next]), selectAll: true);
  }

  /// 편집을 끝낸다(상자는 고른 채).
  void _exitEdit({bool focusCanvas = true}) {
    if (_editingId == null) return;
    _editSession = false;
    setState(() => _editingId = null);
    if (focusCanvas) _canvasFocus.requestFocus();
  }

  /// 편집기에서 바뀐 글을 그 글 상자에 담는다(평문 + 서식 글).
  void _onQuillChanged() {
    if (_syncingQuill) return;
    final current = _byId(_editingId);
    if (current is! PageTextElement) return;
    _stripUnsupported();
    final r = pageRichOf(_quill.document);
    if (r.text == current.text &&
        (r.rich == current.rich ||
            r.rich == encodePageRich(pageRichLines(current)))) {
      setState(() {}); // 커서만 움직임 — 리본 값만 다시 그린다.
      return;
    }
    _replaceInSession(current.copyWith(text: r.text, rich: r.rich));
  }

  /// 굽기가 모르는 서식(Quill 단축키·붙여 넣기의 제목·코드·들여쓰기 등)을 편집기에서 바로 걷어 낸다
  /// — 편집 중 보이는 것과 구운 그림이 달라지지 않게.
  void _stripUnsupported() {
    final fixes = <(int, int, Attribute)>[];
    var offset = 0;
    for (final op in _quill.document.toDelta().toJson()) {
      final insert = op['insert'];
      final len = insert is String ? insert.length : 1;
      final a = op['attributes'];
      if (a is Map) {
        for (final MapEntry(:key, :value) in a.entries) {
          final ok =
              pageInlineKeys.contains(key) ||
              key == 'align' ||
              key == 'line-height' ||
              (key == 'list' && (value == 'bullet' || value == 'ordered'));
          if (ok) continue;
          final clear = Attribute.fromKeyValue(key as String, null);
          if (clear != null) fixes.add((offset, len, clear));
        }
      }
      offset += len;
    }
    if (fixes.isEmpty) return;
    _syncingQuill = true;
    try {
      for (final (index, len, attr) in fixes) {
        _quill.formatText(index, len, attr);
      }
    } finally {
      _syncingQuill = false;
    }
  }

  /// 편집 중 고른 글자(없으면 커서 자리)의 서식 덩어리들.
  List<Map<String, Object>> _editorRuns() {
    Map<String, Object> styleOf(Style s) => pageInlineAttrs({
      for (final MapEntry(:key, :value) in s.attributes.entries)
        key: value.value,
    });
    final sel = _quill.selection;
    final runs = <Map<String, Object>>[];
    if (!sel.isCollapsed) {
      var offset = 0;
      for (final op in _quill.document.toDelta().toJson()) {
        final insert = op['insert'];
        final len = insert is String ? insert.length : 1;
        final from = math.max(sel.start, offset);
        final to = math.min(sel.end, offset + len);
        if (insert is String &&
            from < to &&
            insert.substring(from - offset, to - offset).trim().isNotEmpty) {
          final a = op['attributes'];
          runs.add(a is Map ? pageInlineAttrs(a) : const {});
        }
        offset += len;
      }
    }
    return runs.isEmpty ? [styleOf(_quill.getSelectionStyle())] : runs;
  }

  /// 리본 줄 2 에 보일 서식. 글 상자를 안 골랐으면 null(비활성).
  PageTextFormat? get _ribbonFormat {
    final editing = _byId(_editingId);
    if (editing is PageTextElement) {
      final list = _quill.getSelectionStyle().attributes['list']?.value;
      return pageTextFormatOf(
        [for (final a in _editorRuns()) (editing, a)],
        [list is String ? list : null],
      );
    }
    final range = _cellRange;
    final boxes = flatElements([
      for (final e in _selectedElements)
        if (e is PageTableElement && range != null)
          ...e.cells.where((c) => inTableRange(range, c)).map(e.cellShape)
        else if (e is PageClockElement)
          e.look
        else
          e,
    ]).whereType<PageTextElement>().where((e) => e.holdsText);
    return boxes.isEmpty ? null : pageBoxFormat(boxes);
  }

  /// 리본 줄 2 앞의 도형 서식: 고른 것 중 도형이 있고 글 상자가 없을 때(둘 다면 글자 서식만).
  /// 표는 하나만 골랐을 때(편집 중이면 그 칸만).
  PageShapeFormat? get _shapeFormat {
    if (_selected case final PageTableElement t) {
      return _tableFormat(t, _targetRange);
    }
    final picked = _selectedElements;
    final shapes = picked.whereType<PageShapeElement>();
    if (shapes.isEmpty ||
        picked.any(
          (e) =>
              e is PageTableElement ||
              e is PageClockElement ||
              e is PageTextElement && e is! PageShapeElement,
        )) {
      return null;
    }
    final s = shapes.first;
    return (
      fill: s.fill,
      fillAlpha: s.fillAlpha,
      stroke: s.stroke,
      strokeWidth: s.strokeWidth,
      valign: s.valign,
      holdsText: shapes.any((e) => e.holdsText),
      gradient: s.gradient,
      dash: s.dash,
      shadow: s.shadow != null,
      openLine: shapes.every((e) => e.isOpenLine),
      headEnd: s.headEnd,
      tailEnd: s.effectiveTail,
      table: null,
    );
  }

  /// 표(또는 고른 칸들 [range])의 서식. 칸마다 다른 값은 `mixed` 에 담는다.
  static PageShapeFormat _tableFormat(
    PageTableElement t,
    PageTableRange? range,
  ) {
    final boxes = [
      for (final c in t.cells)
        if (inTableRange(range, c)) c.box,
    ];
    final strokes = range == null
        ? [for (final l in t.lines) (stroke: l.stroke, width: l.width)]
        : [
            for (final s in tableRangeStrokes(t, range))
              (stroke: s.stroke, width: s.width),
          ];
    final filled = boxes.where((b) => b.fill != null);
    final first = filled.firstOrNull ?? boxes.first;
    final line = strokes.firstOrNull;
    bool differ<T>(Iterable<T> values) => values.toSet().length > 1;
    return (
      fill: first.fill,
      fillAlpha: first.fillAlpha,
      stroke: line?.stroke,
      strokeWidth: line?.width ?? 1,
      valign: boxes.first.valign,
      holdsText: true,
      gradient: boxes.map((b) => b.gradient).nonNulls.firstOrNull,
      dash: null,
      shadow: false,
      openLine: false,
      headEnd: PageLineEnd.none,
      tailEnd: PageLineEnd.none,
      table: (
        cell: range != null,
        mixed: {
          if (differ(boxes.map((b) => b.fill))) 'fill',
          if (differ(filled.map((b) => b.fillAlpha))) 'fill_alpha',
          if (differ(boxes.map((b) => b.valign))) 'valign',
          if (differ(strokes.map((l) => l.stroke))) 'stroke',
          if (differ(strokes.map((l) => l.width))) 'stroke_width',
        },
      ),
    );
  }

  /// 리본 도형 서식을 고른 도형들에 적용한다. 투명도는 끄는 동안 한 묶음('begin' 에서 새 묶음).
  void _formatShape(String key, Object? value) {
    if (key == 'begin') {
      _editSession = false;
      return;
    }
    final record = key != 'fill_alpha' || !_editSession;
    _editSession = key == 'fill_alpha';
    final next = [
      for (final e in _elements)
        if (!_selection.contains(e.id))
          e
        else if (e is PageShapeElement)
          applyShapeFormat(e, key, value)
        else if (e is PageTableElement)
          applyTableFormat(e, key, value, range: _targetRange)
        else
          e,
    ];
    if (!listEquals(next, _elements)) _commit(next, record: record);
  }

  /// 리본·단축키 서식. 편집 중이면 고른 글자에(Quill), 아니면 고른 글 상자 전체에.
  void _format(String key, Object? value) {
    if (_editingId != null) {
      _formatInEditor(key, value);
      return;
    }
    if (_ribbonFormat == null) return;
    _editSession = false;
    final range = _cellRange;
    _commit([
      for (final e in _elements)
        if (!_selection.contains(e.id))
          e
        else if (e is PageTextElement && e.holdsText)
          applyBoxFormat(e, key, value)
        else if (e is PageClockElement)
          e.copyWith(look: applyBoxFormat(e.look, key, value))
        else if (e is PageTableElement)
          fitTableRows(
            e.mapCells(
              (box) => applyBoxFormat(box, key, value) as PageShapeElement,
              where: (c) => inTableRange(range, c),
            ),
            where: (c) => inTableRange(range, c),
          )
        else
          e,
    ]);
  }

  /// ⌘/Ctrl+B·I·U: 지금 값을 뒤집는다.
  void _toggleFormat(String key) {
    final f = _ribbonFormat;
    if (f == null) return;
    _format(key, switch (key) {
      'bold' => !f.bold,
      'italic' => !f.italic,
      'underline' => !f.underline,
      _ => !f.strike,
    });
  }

  void _formatInEditor(String key, Object? value) {
    final e = _byId(_editingId);
    if (e is! PageTextElement) return;
    // Quill 이 모르는 키(가져온 글자 간격·번짐)는 글자 서식으로 만들어야 지워진다.
    Attribute attr(String k, Object? v) =>
        Attribute.fromKeyValue(k, v) ?? Attribute(k, AttributeScope.inline, v);
    switch (key) {
      case 'align':
        // 정렬은 상자 하나다. 편집기 줄마다에도 넣어 바로 보이게 한다(저장되는 rich 에는 안 남는다).
        final align = value as TextAlign;
        _replaceInSession(e.copyWith(align: align));
        _quill.formatText(
          0,
          _quill.document.length,
          attr('align', switch (align) {
            TextAlign.center => 'center',
            TextAlign.right => 'right',
            _ => null,
          }),
        );
      case 'list':
        _quill.formatSelection(attr('list', value));
      case 'clear':
        for (final k in pageInlineKeys) {
          _quill.formatSelection(attr(k, null));
        }
      case 'step':
        final size = _ribbonFormat?.size ?? e.fontSize;
        _formatInEditor('size', pageSizeStep(size, value as int));
      case 'size':
        final v = value as double;
        _quill.formatSelection(
          attr(
            'size',
            v == e.fontSize
                ? null
                : v == v.roundToDouble()
                ? '${v.round()}'
                : '$v',
          ),
        );
      case 'color':
        final c = value as Color;
        _quill.formatSelection(
          attr('color', c == e.color ? null : colorToHex(c)),
        );
      case 'background':
        _quill.formatSelection(
          attr('background', value is Color ? colorToHex(value) : null),
        );
      case 'font':
        _quill.formatSelection(
          attr('font', value == e.fontFamily ? null : value),
        );
      case 'bold':
        // 상자 굵기와 같으면 직접 지정을 지운다(굵은 상자 안 보통 글자 = bold:false).
        _quill.formatSelection(attr('bold', value == e.bold ? null : value));
      default: // italic · underline · strike
        _quill.formatSelection(attr(key, value == true ? true : null));
    }
    // 크기 칸·색 창에서 돌아오면 편집기로 포커스를 돌려준다.
    if (!_textFocus.hasFocus) _textFocus.requestFocus();
  }

  void _showMessage(String text, {bool error = false, bool autoClear = false}) {
    _messageTimer?.cancel();
    setState(() {
      _message = text;
      _messageIsError = error;
    });
    if (autoClear) {
      _messageTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _message = null);
      });
    }
  }

  // ── 넣기 ────────────────────────────────────────────────────────────

  /// 그림 파일들을 `page_images/` 로 복사해 요소로 넣는다. 못 읽은 파일은 이름을 알린다.
  Future<void> _addImageFiles(List<String> sources) async {
    final added = <PageElement>[];
    final failed = <String>[];
    for (final source in sources) {
      try {
        final copy = await _pageImages.register(source);
        final image = (await PageComposer.loadImages([copy]))[copy];
        if (image == null) {
          failed.add(p.basename(source));
          continue;
        }
        _images[copy] = image;
        added.add(
          PageImageElement(
            id: PageElement.newId(),
            rect: newImageRect(
              Size(image.width.toDouble(), image.height.toDouble()),
              added.length,
            ),
            path: copy,
          ),
        );
      } catch (e, st) {
        await AppLogger.instance.error('[page] 그림 넣기 실패: $source', e, st);
        failed.add(p.basename(source));
      }
    }
    if (!mounted) {
      // 닫힌 뒤 넣은 그림은 dispose 가 못 봤다(그 전 것은 dispose 가 해제하고 비웠다).
      for (final e in added) {
        _images.remove((e as PageImageElement).path)?.dispose();
      }
      return;
    }
    if (added.isNotEmpty) {
      _showCompactProperties = false;
      _commit([..._elements, ...added]);
      _select([added.last.id]);
      _canvasFocus.requestFocus();
    }
    if (failed.isNotEmpty) {
      _showMessage(
        '그림을 읽지 못했습니다: ${failed.first}'
        '${failed.length > 1 ? ' 외 ${failed.length - 1}개' : ''}',
        error: true,
      );
    }
  }

  Future<void> _pickImages() async {
    await FilePicker.skipEntitlementsChecks();
    final picked = await FilePicker.pickFiles(
      dialogTitle: '그림 추가',
      type: FileType.custom,
      allowedExtensions: BackgroundImageLibrary.pageImageExtensions,
      allowMultiple: true,
    );
    final paths = picked?.paths.whereType<String>().toList() ?? const [];
    if (paths.isNotEmpty) await _addImageFiles(paths);
  }

  /// 그림이 있으면 그림, 없으면 글자를 새 글 상자로.
  Future<void> _paste() async {
    if (_pasting || _composing) return;
    setState(() => _pasting = true);
    var imageError = false;
    try {
      String? path;
      try {
        path = await widget.readClipboardImage();
      } catch (e, st) {
        // 그림을 못 읽어도 글자가 있으면 글 상자로 넣는다.
        await AppLogger.instance.error('[page] 클립보드 그림 읽기 실패', e, st);
        imageError = true;
      }
      if (path != null) {
        // macOS 는 늘 같은 임시 파일이라 바로 복사해 둔다(_addImageFiles 가 register).
        await _addImageFiles([path]);
        return;
      }
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted) return;
      if (text != null && text.trim().isNotEmpty) {
        _addTextBox(text: text.trim());
        return;
      }
      if (imageError) {
        _showMessage(
          '클립보드 그림을 읽지 못했습니다. 그림 파일로 저장한 뒤 [그림 추가]로 넣어 주세요.',
          error: true,
        );
      } else {
        _showMessage(
          '붙여 넣을 그림이 없습니다. 화면을 캡처하거나 그림을 복사한 뒤 다시 붙여 넣어 주세요.',
          autoClear: true,
        );
      }
    } finally {
      if (mounted) setState(() => _pasting = false);
    }
  }

  /// 새 글 상자를 넣고 바로 편집한다.
  void _addTextBox({String text = ''}) {
    final box = newTextBox(_elements, _selectedId ?? _editingId, text: text);
    _showCompactProperties = false;
    _commit([..._elements, box]);
    _select([box.id]);
    _startEdit();
  }

  /// 새 표를 넣고 첫 칸부터 바로 편집한다(Tab = 다음 칸).
  void _addTable(int rows, int cols) {
    final table = newTable(rows, cols);
    _showCompactProperties = false;
    _commit([..._elements, table]);
    _select([table.id]);
    _startEdit();
  }

  /// 새 시계·타이머를 가운데에 넣고 고른다(종류·시간은 오른쪽 속성에서).
  void _addClock(PageClockSpec picked) {
    if (_editingId != null) _exitEdit();
    final clock = newClock(_elements, picked.kind, analog: picked.isAnalog);
    _commit([..._elements, clock]);
    _select([clock.id]);
    setState(() {
      _panelTab = _EditorPanelTab.properties;
      _showDesktopProperties = true;
    });
    _canvasFocus.requestFocus();
  }

  /// 새 도형을 가운데에 넣고 고른다(글은 더블클릭·Enter 로).
  /// '도형 ▾' 에서 고름 → 끌어서 그리기. 끌면 그 크기로, 누르면 기본 크기로 그 자리에, Enter = 가운데, Esc = 취소.
  void _beginDraw(Object tool) {
    if (_editingId != null) _exitEdit();
    setState(() {
      _showCompactProperties = false;
      _drawTool = tool;
      _drawFrom = _drawTo = null;
    });
    _canvasFocus.requestFocus();
  }

  void _cancelDraw() => setState(() {
    _drawTool = null;
    _drawFrom = _drawTo = null;
  });

  PageShapeElement _newFromTool(Object tool) => switch (tool) {
    final PageShapeKind kind => newShape(_elements, _selectedId, kind),
    _ => newGeomShape(_elements, _selectedId, tool as String),
  };

  /// 그리기 모드에서 넣기. [from]·[to] = 캔버스 픽셀(null 이면 기본 자리 = 가운데).
  void _placeDrawn(Size size, [Offset? from, Offset? to]) {
    final tool = _drawTool;
    if (tool == null) return;
    final base = _newFromTool(tool);
    final shape = from == null || to == null
        ? base
        : drawnShape(
            base,
            Offset(from.dx / size.width, from.dy / size.height),
            Offset(to.dx / size.width, to.dy / size.height),
            dragged: (to - from).distance >= 4,
            keepRatio: HardwareKeyboard.instance.isShiftPressed,
          );
    _drawTool = null;
    _drawFrom = _drawTo = null;
    _commit([..._elements, shape]);
    _select([shape.id]);
    // 말풍선·구름은 글을 담으려는 것이라 바로 글 편집으로(글 상자 추가와 같다).
    if (tool is String && (tool.endsWith('Callout') || tool == 'cloud')) {
      _startEdit();
    } else {
      _canvasFocus.requestFocus();
    }
  }

  /// 그리기 덮개: 캔버스 전체를 덮어 누르기·끌기를 받는다(요소 고르기·범위 고르기는 그동안 쉰다).
  Widget _drawOverlay(ColorScheme cs, Size size) {
    final from = _drawFrom, to = _drawTo;
    final isLine = switch (_drawTool) {
      final PageShapeKind k => k.isLine,
      final String preset => pageConnectorPresets.contains(preset),
      _ => false,
    };
    return Positioned.fill(
      key: const ValueKey('page-draw-overlay'),
      child: MouseRegion(
        cursor: SystemMouseCursors.precise,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTapUp: (d) => _placeDrawn(size, d.localPosition, d.localPosition),
          onPanStart: (d) =>
              setState(() => _drawFrom = _drawTo = d.localPosition),
          onPanUpdate: (d) => setState(() => _drawTo = d.localPosition),
          onPanEnd: (_) => _placeDrawn(size, _drawFrom, _drawTo),
          onPanCancel: () => setState(() => _drawFrom = _drawTo = null),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (from != null && to != null)
                CustomPaint(
                  painter: _DrawPreviewPainter(
                    from,
                    to,
                    cs.secondary,
                    line: isLine,
                    square: !isLine && HardwareKeyboard.instance.isShiftPressed,
                  ),
                ),
              Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: cs.inverseSurface.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        '끌어서 그리기 · 누르면 기본 크기 · Shift = 비율 고정 · Enter = 가운데 · Esc = 취소',
                        style: TextStyle(
                          color: cs.onInverseSurface,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 편집 ────────────────────────────────────────────────────────────

  void _align(PageAlign align) {
    final next = alignPageElements(_elements, _selection.toSet(), align);
    if (!listEquals(next, _elements)) _commit(next);
  }

  void _duplicate() {
    final copies = [
      for (final e in _selectedElements)
        e.copyWith(
          id: PageElement.newId(),
          rect: e.fitRect(e.rect.shift(const Offset(0.02, 0.02))),
        ),
    ];
    if (copies.isEmpty) return;
    _commit([..._elements, ...copies]);
    _select(copies.map((e) => e.id));
  }

  void _delete() {
    if (_selection.isEmpty) return;
    final ids = _selection.toSet();
    _select(const []);
    _commit([
      for (final e in _elements)
        if (!ids.contains(e.id)) e,
    ]);
  }

  /// 고른 요소들의 순서 바꾸기(목록 뒤가 위).
  void _reorder(PageOrder order) {
    final next = reorderPageElements(_elements, _selection.toSet(), order);
    if (!listEquals(next, _elements)) _commit(next);
  }

  VoidCallback? _reorderAction(PageOrder order) =>
      _selection.isNotEmpty &&
          !listEquals(
            reorderPageElements(_elements, _selection.toSet(), order),
            _elements,
          )
      ? () => _reorder(order)
      : null;

  void _undo() {
    final prev = _history.undo(_elements);
    if (prev == null) return;
    _applyHistory(prev);
  }

  void _redo() {
    final next = _history.redo(_elements);
    if (next == null) return;
    _applyHistory(next);
  }

  void _applyHistory(List<PageElement> elements) {
    _editSession = false;
    // 손잡이를 끄는 중에 되돌리면 그 끌기는 끝낸다(남은 움직임이 되돌린 모양을 다시 덮지 않게).
    _adjust = null;
    _edgeDrag = null;
    setState(() {
      _elements = elements;
      _selection = [
        for (final id in _selection)
          if (_byId(id) != null) id,
      ];
    });
  }

  void _nudge(Offset delta, {bool resize = false}) {
    if (resize) {
      final e = _selected;
      // 선·화살표는 끝점 손잡이로만 크기를 바꾼다.
      if (e == null || (e is PageShapeElement && e.kind.isLine)) return;
      final rect = resizePageRect(e.rect, PageHandle.bottomRight, delta);
      _replace(
        e is PageTableElement ? resizeTable(e, rect) : e.copyWith(rect: rect),
      );
      return;
    }
    if (_selection.isEmpty) return;
    _commit([
      for (final e in _elements)
        _selection.contains(e.id)
            ? e.copyWith(rect: e.fitRect(e.rect.shift(delta)))
            : e,
    ]);
  }

  void _cycleSelection(bool backward) {
    final items = _elements.where(_selectable).toList();
    if (items.isEmpty) return;
    final i = items.indexWhere((e) => e.id == _selectedId);
    final n = items.length;
    _select([items[(i + (backward ? -1 : 1) + n) % n].id]);
  }

  // ── 끌기 ────────────────────────────────────────────────────────────

  void _startDrag(PageElement e) {
    if (!_selection.contains(e.id)) _select([e.id]);
    if (_editingId == null) _canvasFocus.requestFocus();
    _history.record(_elements);
    // 편집 중 상자를 옮겨도 그 뒤 치는 글은 새 묶음으로(옮기기와 따로 되돌아가게).
    _editSession = false;
    setState(() {
      _dragStarts = {for (final x in _selectedElements) x.id: x.rect};
      _dragTotal = Offset.zero;
      _dragging = true;
    });
  }

  /// [rot] = 끈 덮개의 회전 — 돌린 덮개 안의 끌기 거리는 그 요소 좌표라 화면 방향으로 되돌린다.
  void _updateDrag(DragUpdateDetails d, Size size, [double rot = 0]) {
    final starts = _dragStarts;
    if (starts == null) return;
    final delta = rotateOffset(d.delta, rot);
    _dragTotal += Offset(delta.dx / size.width, delta.dy / size.height);
    _commit([
      for (final e in _elements)
        if (starts[e.id] case final start?)
          e.copyWith(rect: e.fitRect(start.shift(_dragTotal)))
        else
          e,
    ], record: false);
  }

  /// 표 덮개 안 자리 [local] → 1920x1080 px(덮개는 작은 표에서 [_grabBox] 만큼 넓다).
  static Offset _tablePoint(PageTableElement t, Offset local, Size size) {
    final box = _grabBox(
      Rect.fromLTWH(
        t.rect.left * size.width,
        t.rect.top * size.height,
        t.rect.width * size.width,
        t.rect.height * size.height,
      ),
    );
    return (box.topLeft + local) * (PageTableElement.pxWidth / size.width);
  }

  /// 표 덮개에서 끌기 시작: 미리 골라 둔 표의 칸 경계면 열·행 조절, 아니면 옮기기.
  void _startTableDrag(PageTableElement t, Offset local, Size size) {
    final edge = _pressedSelected
        ? tableEdgeAt(
            t,
            _tablePoint(t, local, size),
            size.width / PageTableElement.pxWidth,
          )
        : null;
    if (edge == null && _cellRange != null) {
      // 칸을 고른 뒤에는 안쪽 끌기가 칸 범위 고르기다(표 옮기기는 바깥 띠로).
      _canvasFocus.requestFocus();
      _cellDrag = true;
      _pickCells(_cellAt(t, _tablePoint(t, local, size)));
      return;
    }
    if (edge == null) {
      _startDrag(t);
      return;
    }
    _canvasFocus.requestFocus();
    _history.record(_elements);
    _editSession = false;
    setState(() {
      _edgeDrag = (edge: edge, start: t);
      _dragTotal = Offset.zero;
    });
  }

  void _updateTableDrag(DragUpdateDetails d, Size size) {
    if (_cellDrag) {
      if (_selected case final PageTableElement t) {
        final head = _cellAt(t, _tablePoint(t, d.localPosition, size));
        if (head != _cellHead) _pickCells(_cellAnchor, head);
      }
      return;
    }
    final drag = _edgeDrag;
    if (drag == null) {
      _updateDrag(d, size);
      return;
    }
    _dragTotal += d.delta * (PageTableElement.pxWidth / size.width);
    _replace(
      dragTableEdge(
        drag.start,
        drag.edge,
        drag.edge.row ? _dragTotal.dy : _dragTotal.dx,
      ),
      record: false,
    );
  }

  // 칸 글 편집 중 끌기: 누른 칸에서 다른 칸까지 끌면 칸 범위 고르기로 바뀐다(손을 떼면 편집이 끝난다).
  // 편집기가 끌기를 먼저 받으므로 포인터를 그대로 본다. [at] = 캔버스 px.
  void _editPointerDown(Offset at, Size size) {
    final t = _editingTable;
    final p = at * (PageTableElement.pxWidth / size.width);
    _editPress =
        t != null &&
            Rect.fromLTRB(
              t.xs.first,
              t.ys.first,
              t.xs.last,
              t.ys.last,
            ).contains(p)
        ? _cellAt(t, p)
        : null;
  }

  void _editPointerMove(Offset at, Size size) {
    final t = _editingTable, from = _editPress;
    if (t == null || from == null) return;
    final to = _cellAt(t, at * (PageTableElement.pxWidth / size.width));
    // 다른 칸으로 나갔다가 돌아오면 그 칸 하나를 고른 것이다.
    if (to == from && _cellAnchor == null) return;
    if (_cellAnchor != from || _cellHead != to) _pickCells(from, to);
  }

  void _editPointerUp() {
    if (_editPress == null) return;
    _editPress = null;
    if (_editingTable == null || _cellAnchor == null) return;
    // Quill 이 끌기·포커스 뒤처리를 다음 프레임에 하므로(사라진 뒤면 예외) 한 프레임 살려 두고 거둔다.
    final id = _editingId;
    _canvasFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editingId == id && _cellAnchor != null) _exitEdit();
    });
    setState(() {});
  }

  void _endTableDrag() {
    if (_cellDrag) {
      _cellDrag = false;
      return;
    }
    setState(() => _edgeDrag = null);
    _endDrag();
  }

  /// 표를 칸·테두리 도형으로 나눈다(되돌리기 한 번에 표로).
  void _splitTable(PageTableElement t) {
    _exitEdit();
    final shapes = splitTable(t);
    _commit([
      for (final e in _elements)
        if (e.id == t.id) ...shapes else e,
    ]);
    _select(shapes.map((e) => e.id));
    _canvasFocus.requestFocus();
    _showMessage(
      '표를 도형 ${shapes.length}개로 나눴습니다. ${_isMac ? '⌘Z' : 'Ctrl+Z'}로 되돌릴 수 있습니다.',
      autoClear: true,
    );
  }

  void _endDrag() => setState(() {
    _dragStarts = null;
    _dragging = false;
  });

  // 빈 곳 끌기 = 범위로 고르기. [at] = 캔버스 안 비율 좌표.
  void _startMarquee(Offset at) {
    final kb = HardwareKeyboard.instance;
    final additive =
        kb.isShiftPressed || (_isMac ? kb.isMetaPressed : kb.isControlPressed);
    _marqueeBase = additive ? _selection : const [];
    _canvasFocus.requestFocus();
    setState(() => _marqueeFrom = _marqueeTo = at);
  }

  void _updateMarquee(Offset at) {
    final from = _marqueeFrom;
    if (from == null) return;
    _marqueeTo = at;
    final hit = pageElementsInRange(_elements, Rect.fromPoints(from, at));
    _select({..._marqueeBase, ...hit});
  }

  void _endMarquee() => setState(() => _marqueeFrom = _marqueeTo = null);

  // ── 키 ──────────────────────────────────────────────────────────────

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _composing) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final cmd = _isMac ? keyboard.isMetaPressed : keyboard.isControlPressed;
    final shift = keyboard.isShiftPressed;
    // 글 편집 중이면 글자·지우기·방향키·⌘A·⌘Z 는 편집기 것이다(요소를 건드리지 않는다).
    final inText = _inTextField;

    if (cmd) {
      if (key == LogicalKeyboardKey.keyV) {
        if (inText) return KeyEventResult.ignored;
        if (event is KeyDownEvent) _paste();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD) {
        if (event is KeyDownEvent && !inText) _duplicate();
        return KeyEventResult.handled;
      }
      final redo =
          (key == LogicalKeyboardKey.keyZ && shift) ||
          (!_isMac && key == LogicalKeyboardKey.keyY);
      if (key == LogicalKeyboardKey.keyZ || redo) {
        if (inText) return KeyEventResult.ignored;
        redo ? _redo() : _undo();
        return KeyEventResult.handled;
      }
      final style = switch (key) {
        LogicalKeyboardKey.keyB => 'bold',
        LogicalKeyboardKey.keyI => 'italic',
        LogicalKeyboardKey.keyU => 'underline',
        _ => null,
      };
      if (style != null) {
        if (inText) return KeyEventResult.ignored;
        if (event is KeyDownEvent) _toggleFormat(style);
        return KeyEventResult.handled;
      }
      // Shift 와 같이 누르면 글자가 `{` `}` 로 바뀌므로 자리로 본다.
      final front = event.physicalKey == PhysicalKeyboardKey.bracketRight;
      final back = event.physicalKey == PhysicalKeyboardKey.bracketLeft;
      if (front || back) {
        if (inText) return KeyEventResult.ignored;
        _reorder(switch ((front, shift)) {
          (true, true) => PageOrder.toFront,
          (true, false) => PageOrder.forward,
          (false, true) => PageOrder.toBack,
          (false, false) => PageOrder.backward,
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_drawTool != null && !inText) {
      if (key == LogicalKeyboardKey.escape) {
        if (event is KeyDownEvent) _cancelDraw();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        if (event is KeyDownEvent) _placeDrawn(Size.zero);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is! KeyDownEvent) return KeyEventResult.handled;
      if (_adjust case final adjust?) {
        // 조절 손잡이 끄는 중 Esc = 끌기 전 모양으로(기록도 버린다).
        final e = _byId(adjust.id);
        _adjust = null;
        if (e is PageShapeElement) {
          _replace(e.copyWith(geometry: adjust.start), record: false);
        }
        _history.dropLast();
      } else if (_edgeDrag case final drag?) {
        _edgeDrag = null;
        _replace(drag.start, record: false);
        _history.dropLast();
      } else if (_editingId != null) {
        _exitEdit();
      } else if (inText) {
        _canvasFocus.requestFocus();
      } else if (_cellRange != null) {
        _pickCells(null);
      } else if (_selection.isNotEmpty) {
        _select(const []);
        _canvasFocus.requestFocus();
      } else {
        _requestClose();
      }
      return KeyEventResult.handled;
    }
    if (inText || !_canvasFocus.hasPrimaryFocus) return KeyEventResult.ignored;

    // 칸을 골랐으면 지우기·방향키·Tab·Enter 는 칸 것이다(표째 지우거나 옮기지 않는다).
    final range = _cellRange;
    if (_selected case final PageTableElement t when range != null) {
      final move = switch (key) {
        LogicalKeyboardKey.arrowLeft => (0, -1),
        LogicalKeyboardKey.arrowRight => (0, 1),
        LogicalKeyboardKey.arrowUp => (-1, 0),
        LogicalKeyboardKey.arrowDown => (1, 0),
        _ => null,
      };
      if (move != null && !keyboard.isAltPressed) {
        _moveCell(t, move.$1, move.$2, extend: shift);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.delete ||
          key == LogicalKeyboardKey.backspace) {
        if (event is KeyDownEvent) _clearCells(t, range);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab) {
        final i = t.cells.indexOf(t.cellAt(range.r, range.c));
        final next =
            t.cells[(i + (shift ? -1 : 1)).clamp(0, t.cells.length - 1)];
        _pickCells((next.r, next.c));
        return KeyEventResult.handled;
      }
      // Enter·F2·글자 = 고른 첫 칸 편집.
      _lastCell = t.cellId(t.cellAt(range.r, range.c));
    }

    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (event is KeyDownEvent) _delete();
      return KeyEventResult.handled;
    }
    final step = shift ? 0.05 : 0.01;
    final arrow = switch (key) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    if (arrow != null) {
      _nudge(
        keyboard.isAltPressed ? arrow / step * 0.01 : arrow,
        resize: keyboard.isAltPressed,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && _selection.isNotEmpty) {
      if (event is KeyDownEvent) _cycleSelection(shift);
      return KeyEventResult.handled;
    }
    final selected = _selected;
    final textBox =
        selected is PageTextElement && selected.holdsText ||
        selected is PageTableElement;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.f2) {
      if (!textBox) return KeyEventResult.ignored;
      if (event is KeyDownEvent) _startEdit();
      return KeyEventResult.handled;
    }
    // 글 상자를 고른 채 글자를 치면 편집만 시작한다(커서는 글 끝). 그 글자는 넣지 않는다 —
    // 입력기에 안 붙은 캔버스가 받은 `character` 는 한글 입력기에서 'g' 같은 라틴 글자라
    // 넣으면 '한' 이 'g'+'ㅏㄴ' 으로 갈라진다. ponytail: 첫 글자를 다시 쳐야 한다 — 화면 밖 입력칸으로
    // 입력기를 붙여 두면 없앨 수 있다(qa-phase1.md 수정안 나).
    final char = event.character;
    if (textBox &&
        event is KeyDownEvent &&
        !keyboard.isAltPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        char != null &&
        char.isNotEmpty &&
        char.runes.every((r) => r >= 0x20 && r != 0x7F)) {
      _startEdit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  // ── 닫기·확인 ───────────────────────────────────────────────────────

  Future<void> _requestClose() async {
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('고친 내용을 버릴까요?'),
          content: const Text('저장하지 않은 변경이 있습니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('계속 편집'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('버리기'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    // 굽는 중에 닫아도 굽기는 끝까지 돌고 결과는 버린다.
    _composing = false;
    Navigator.of(context).pop();
  }

  Future<void> _confirm() async {
    if (_composing) return;
    // 빈 글 상자는 편집 창에서만 보이는 자리라 뺀다. 빈 단계는 당겨 같은 그림이 두 장 생기지 않게.
    final all = normalizeAppear(_elements);
    final elements = normalizeAppear([
      for (final e in _elements)
        if (e is! PageTextElement ||
            e is PageShapeElement ||
            e.text.trim().isNotEmpty)
          e,
    ]);
    setState(() {
      _composing = true;
      _message = null;
    });
    try {
      final paths = <String>[];
      // 틀은 썸네일 한 장(단계 무시 = 전부)만. 요소의 appear·disappear 는 남는다.
      for (final step
          in widget.templateMode ? [elements] : pageSteps(elements)) {
        paths.add(await widget.compose(step, _background));
        if (!mounted || !_composing) return;
      }
      Navigator.of(context).pop<PageEditorResult>((
        name: _nameController.text.trim().isEmpty
            ? pageAutoName(elements)
            : _nameController.text.trim(),
        elements: widget.templateMode ? all : elements,
        imagePaths: paths,
        background: _background,
      ));
    } catch (e, st) {
      await AppLogger.instance.error('[page] 편집 페이지 굽기 실패', e, st);
      if (!mounted) return;
      setState(() => _composing = false);
      _showMessage('페이지 그림을 만들지 못했습니다. 다시 확인을 눌러 주세요.', error: true);
    }
  }

  // ── 화면 ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width * 0.96 < 820;
    final ribbonFormat = _ribbonFormat;
    final shapeFormat = _shapeFormat;
    final appearance =
        shapeFormat != null && (_showAppearanceTools || ribbonFormat == null);
    final appearanceLabel = switch (shapeFormat?.table) {
      null => '도형 서식',
      (cell: true, mixed: _) => '칸 서식',
      _ => '표 서식',
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: Dialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: screen.width * 0.02,
          vertical: screen.height * 0.025,
        ),
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        clipBehavior: Clip.antiAlias,
        child: Focus(
          focusNode: _rootFocus,
          onKeyEvent: _onKey,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _blockWhileComposing(
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(0),
                    child: _editorHeader(cs, compact: compact),
                  ),
                ),
                const Divider(height: 1),
                _blockWhileComposing(
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(1),
                    child: PageInsertRow(
                      isMac: _isMac,
                      pasting: _pasting,
                      onPickImage: _pickImages,
                      onPaste: _paste,
                      onAddText: _addTextBox,
                      onPickShape: _beginDraw,
                      onAddTable: _addTable,
                      onAddClock: _addClock,
                      alignCount: _selection.length,
                      onAlign: _selection.isEmpty ? null : _align,
                      onDuplicate: _selection.isEmpty ? null : _duplicate,
                      onDelete: _selection.isEmpty ? null : _delete,
                      onToFront: _reorderAction(PageOrder.toFront),
                      onForward: _reorderAction(PageOrder.forward),
                      onBackward: _reorderAction(PageOrder.backward),
                      onToBack: _reorderAction(PageOrder.toBack),
                    ),
                  ),
                ),
                _blockWhileComposing(
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(2),
                    // 리본을 눌러도 캔버스의 글자 선택을 유지한다.
                    child: TextFieldTapRegion(
                      child: ColoredBox(
                        color: cs.surfaceContainerLow,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: cs.outlineVariant),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Row(
                                  children: [
                                    PageEditorTab(
                                      label: '글자 서식',
                                      selected: !appearance,
                                      onPressed:
                                          ribbonFormat == null &&
                                              shapeFormat != null
                                          ? null
                                          : () => setState(
                                              () =>
                                                  _showAppearanceTools = false,
                                            ),
                                    ),
                                    if (shapeFormat != null) ...[
                                      const SizedBox(width: 4),
                                      PageEditorTab(
                                        label: appearanceLabel,
                                        selected: appearance,
                                        onPressed: () => setState(
                                          () => _showAppearanceTools = true,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            PageFormatRow(
                              isMac: _isMac,
                              format: ribbonFormat,
                              shape: shapeFormat,
                              appearance: appearance,
                              colors: [for (final (c, _) in _swatches) c],
                              onFormat: _format,
                              onShape: _formatShape,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: _workspace(cs, compact: compact)),
                const Divider(height: 1),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(5),
                  child: _bottomBar(cs),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editorHeader(ColorScheme cs, {required bool compact}) {
    final mod = _isMac ? '⌘' : 'Ctrl+';
    final editing = _editingId != null;
    final propertiesVisible = compact
        ? _showCompactProperties
        : _showDesktopProperties;
    final toggleLabel = compact && propertiesVisible ? '캔버스' : '속성';
    final toggleTip = compact
        ? '$toggleLabel 보기'
        : propertiesVisible
        ? '속성 패널 숨기기'
        : '속성 패널 보이기';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 3, 10, 3),
      child: Row(
        children: [
          Icon(Icons.slideshow_rounded, size: 21, color: cs.secondary),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              widget.templateMode
                  ? '틀 편집'
                  : _isNew
                  ? '슬라이드 편집 페이지'
                  : '슬라이드 편집 페이지 수정',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.undo_rounded, size: 19),
            tooltip: '되돌리기 (${mod}Z)',
            onPressed: editing
                ? (_quill.hasUndo ? _quill.undo : null)
                : (_history.canUndo ? _undo : null),
          ),
          IconButton(
            icon: const Icon(Icons.redo_rounded, size: 19),
            tooltip: _isMac ? '다시 하기 (⌘⇧Z)' : '다시 하기 (Ctrl+Y)',
            onPressed: editing
                ? (_quill.hasRedo ? _quill.redo : null)
                : (_history.canRedo ? _redo : null),
          ),
          const SizedBox(width: 5),
          Tooltip(
            message: toggleTip,
            child: TextButton.icon(
              icon: Icon(
                compact && propertiesVisible
                    ? Icons.space_dashboard_outlined
                    : Icons.view_sidebar_outlined,
                size: 18,
              ),
              label: Text(toggleLabel),
              style: TextButton.styleFrom(
                foregroundColor: cs.onSurface,
                backgroundColor: propertiesVisible
                    ? cs.secondaryContainer
                    : null,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () {
                setState(() {
                  if (compact) {
                    _showCompactProperties = !propertiesVisible;
                  } else {
                    _showDesktopProperties = !propertiesVisible;
                  }
                });
                if (!compact || propertiesVisible) {
                  final focus = editing ? _textFocus : _canvasFocus;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) focus.requestFocus();
                  });
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _workspace(ColorScheme cs, {required bool compact}) {
    final canvas = _blockWhileComposing(
      FocusTraversalOrder(
        order: const NumericFocusOrder(3),
        child: _canvasArea(cs),
      ),
    );
    Widget properties() => _blockWhileComposing(
      FocusTraversalOrder(
        order: const NumericFocusOrder(4),
        child: _inspector(cs, compact: compact),
      ),
    );
    if (compact) {
      return IndexedStack(
        index: _showCompactProperties ? 1 : 0,
        sizing: StackFit.expand,
        children: [
          ExcludeFocus(excluding: _showCompactProperties, child: canvas),
          if (_showCompactProperties) properties() else const SizedBox.shrink(),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: canvas),
        if (_showDesktopProperties) ...[
          VerticalDivider(width: 1, color: cs.outlineVariant),
          SizedBox(width: 310, child: properties()),
        ],
      ],
    );
  }

  Widget _blockWhileComposing(Widget child) => IgnorePointer(
    ignoring: _composing,
    child: ExcludeFocus(excluding: _composing, child: child),
  );

  /// 캔버스 아래 상태 줄.
  String get _statusText {
    final mod = _isMac ? '⌘' : 'Ctrl+';
    ({int images, int texts, int shapes, String tables}) count(
      List<PageElement> list,
    ) => (
      images: list.whereType<PageImageElement>().length,
      shapes: list.whereType<PageShapeElement>().length,
      texts: list
          .where((e) => e is PageTextElement && e is! PageShapeElement)
          .length,
      // 표·시계는 있을 때만 보인다.
      tables: [
        for (final (name, n) in [
          ('표', list.whereType<PageTableElement>().length),
          ('시계·타이머', list.whereType<PageClockElement>().length),
        ])
          if (n > 0) ' · $name $n',
      ].join(),
    );
    if (_edgeDrag case final drag?) {
      if (_byId(drag.start.id) case final PageTableElement now) {
        final (:row, :at) = drag.edge;
        List<double> sizes(PageTableElement t) =>
            row ? t.rowHeights : t.colWidths;
        return '${row ? '행 높이' : '열 너비'} ${sizes(drag.start)[at - 1].round()}'
            ' → ${sizes(now)[at - 1].round()}   ESC: 취소';
      }
    }
    if (_cellRange case final g?) {
      final n = (_selected! as PageTableElement).cells
          .where((c) => inTableRange(g, c))
          .length;
      return '${_rangeLabel(g)} 고름 (칸 $n개)   끌기·Shift+클릭: 여러 칸 · 더블클릭·Enter: 글 고치기 · '
          'Delete: 글 지우기 · 테두리를 끌어 옮기기 · ESC: 표 고르기';
    }
    if (_editingTable case final t?) {
      return '${_cellLabel(t)} 편집 중   Tab: 다음 칸 · Shift+Tab: 이전 칸 · '
          'ESC: 편집 끝내기 · 테두리를 끌어 옮기기';
    }
    if (_editingId != null) {
      return '글 편집 중   ESC: 편집 끝내기 · 테두리를 끌어 옮기기 · 리본 서식은 고른 글자에만';
    }
    if (_selection.length > 1) {
      final picked = _selectedElements;
      final c = count(picked);
      return '요소 ${picked.length}개 고름 (글 상자 ${c.texts} · 도형 ${c.shapes} · 그림 ${c.images}${c.tables})   '
          '함께 끌어 옮기기 · Delete: 모두 지우기 · ${mod}D: 모두 복제';
    }
    if (_selected case PageShapeElement(:final kind)) {
      return kind.isLine
          ? '${kind.label} 고름   양 끝 손잡이: 방향·길이 · 방향키: 옮기기(Shift = 크게)'
          : '도형 1개 고름   더블클릭·Enter: 안에 글 쓰기 · 방향키: 옮기기(Shift = 크게)';
    }
    if (_selected case PageTableElement(:final rows, :final cols)) {
      return '표 1개 고름 (${cols.length}열 × ${rows.length}행)   '
          '한 번 더 클릭: 칸 고르기 · 더블클릭·Enter: 칸 글 고치기 · 칸 경계 끌기: 열 너비·행 높이 · 방향키: 옮기기(Shift = 크게)';
    }
    if (_selected case PageClockElement(:final spec)) {
      return '${spec.label} 고름   오른쪽 속성: 종류·시간 · 디자인 · 위 리본: 글자 서식 · 방향키: 옮기기(Shift = 크게)';
    }
    final c = count(_elements);
    return '그림 ${c.images} · 글 상자 ${c.texts} · 도형 ${c.shapes}${c.tables}   '
        '더블클릭: 글 고치기 · Shift/$mod+클릭: 여러 개 고르기 · 빈 곳 끌기: 범위로 고르기';
  }

  /// 편집 중인 칸 이름: '3행 2열', 합친 칸은 '3~4행 1열'.
  String _cellLabel(PageTableElement t) {
    final cell = t.cellById(_editingId);
    if (cell == null) return '';
    return _rangeLabel((
      r: cell.r,
      c: cell.c,
      rEnd: cell.r + cell.rs,
      cEnd: cell.c + cell.cs,
    ));
  }

  static String _rangeLabel(PageTableRange g) {
    String span(int from, int end) =>
        end - from > 1 ? '${from + 1}~$end' : '${from + 1}';
    return '${span(g.r, g.rEnd)}행 ${span(g.c, g.cEnd)}열';
  }

  Widget _canvasArea(ColorScheme cs) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: GestureDetector(
        // 틀 밖을 눌러도 선택을 푼다. onTapDown 은 요소를 누를 때도 불린다.
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _select(const []);
          _canvasFocus.requestFocus();
        },
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Center(
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _background.color,
                  boxShadow: [
                    BoxShadow(
                      color: cs.shadow.withValues(alpha: 0.2),
                      offset: const Offset(0, 4),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: LayoutBuilder(
                  builder: (context, box) => _canvas(cs, box.biggest),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _canvas(ColorScheme cs, Size size) {
    Rect px(Rect r) => Rect.fromLTWH(
      r.left * size.width,
      r.top * size.height,
      r.width * size.width,
      r.height * size.height,
    );
    final selected = _editingId == null ? _selected : null;
    final editing = _byId(_editingId);
    final picked = _selectedElements;
    Offset ratio(Offset local) =>
        Offset(local.dx / size.width, local.dy / size.height);
    final marquee = _marqueeFrom != null && _marqueeTo != null
        ? px(Rect.fromPoints(_marqueeFrom!, _marqueeTo!))
        : null;
    return Focus(
      focusNode: _canvasFocus,
      autofocus: !_isNew,
      child: ListenableBuilder(
        listenable: _canvasFocus,
        builder: (context, child) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.all(
              color: _canvasFocus.hasFocus ? cs.secondary : cs.outlineVariant,
              width: 1,
            ),
          ),
          child: child,
        ),
        child: Semantics(
          label: '슬라이드 편집 영역, 요소 ${_elements.length}개',
          container: true,
          child: Listener(
            onPointerDown: (d) => _editPointerDown(d.localPosition, size),
            onPointerMove: (d) => _editPointerMove(d.localPosition, size),
            onPointerUp: (_) => _editPointerUp(),
            onPointerCancel: (_) => _editPointerUp(),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  // 빈 곳(요소 덮개 밖) 끌기 = 범위로 고르기. 편집 중에는 글자 고르기와 겹치지 않게 끈다.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // 범위는 누른 자리부터(기본은 끌기 문턱을 넘은 자리).
                    dragStartBehavior: DragStartBehavior.down,
                    onPanStart: editing != null
                        ? null
                        : (d) => _startMarquee(ratio(d.localPosition)),
                    onPanUpdate: editing != null
                        ? null
                        : (d) => _updateMarquee(ratio(d.localPosition)),
                    onPanEnd: editing != null ? null : (_) => _endMarquee(),
                    child: PageCanvas(
                      elements: _elements,
                      backgroundColor: _background.color,
                      backgroundImage: _backgroundImage,
                      images: _images,
                      editingId: editing?.id,
                      editor: editing is PageTextElement
                          ? PageTextEditor(
                              element: editing,
                              fontScale: PageCanvas.fontScale,
                              controller: _quill,
                              focusNode: _textFocus,
                              scrollController: _quillScroll,
                              editorKey: _editorKey,
                              onExit: _exitEdit,
                              onFormat: _toggleFormat,
                              onTab: _editingTable == null ? null : _tabCell,
                            )
                          : null,
                    ),
                  ),
                ),
                if (_elements.isEmpty)
                  Center(
                    child: IgnorePointer(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 40,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(height: 8),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: cs.surface.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              child: Text(
                                '위에서 그림, 글 상자, 도형, 표 또는 시계를 추가하세요.',
                                style: TextStyle(color: cs.onSurface),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // 요소 위 누르기·끌기 자리. 뒤 요소가 위라 목록 순서대로 쌓으면 위 요소가 먼저 눌린다.
                // 편집 중인 상자는 안쪽을 비워(편집기가 받는다) 테두리 띠만 둔다.
                for (final e in _elements)
                  if (e.id == _editingId)
                    _editingFrame(cs, e, px(e.rect), size)
                  else if (e is PageTableElement && e == _editingTable)
                    ..._tableEditing(cs, e, px(e.rect), px(editing!.rect), size)
                  else if (_selectable(e)) ...[
                    _overlayFor(cs, e, px(e.rect), size),
                    // 칸을 고른 표는 안쪽 끌기가 칸 고르기라 바깥 띠로 옮긴다.
                    if (e.id == _selectedId && _cellRange != null)
                      _editingFrame(
                        cs,
                        e,
                        px(e.rect),
                        size,
                        label: '표 ${_rangeLabel(_cellRange!)} 고름',
                      ),
                  ],
                if (_cellRange case final g?)
                  if (_selected case final PageTableElement t)
                    Positioned.fromRect(
                      key: const ValueKey('page-picked-cells'),
                      rect: px(
                        Rect.fromLTRB(
                          t.xs[g.c] / PageTableElement.pxWidth,
                          t.ys[g.r] / PageTableElement.pxHeight,
                          t.xs[g.cEnd] / PageTableElement.pxWidth,
                          t.ys[g.rEnd] / PageTableElement.pxHeight,
                        ),
                      ),
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: cs.primary.withValues(alpha: 0.18),
                          child: _selectedBorder(cs),
                        ),
                      ),
                    ),
                if (picked.length > 1)
                  Positioned.fromRect(
                    rect: px(
                      picked
                          .map((e) => e.bounds)
                          .reduce((a, b) => a.expandToInclude(b)),
                    ).inflate(6),
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _DashedBorderPainter(cs.secondary),
                      ),
                    ),
                  ),
                if (selected is PageShapeElement && selected.kind.isLine)
                  ..._lineHandles(cs, selected, size)
                else if (selected != null)
                  ..._handles(cs, selected, px(selected.rect), size),
                // 노란 조절 손잡이는 크기 손잡이 위에(겹치면 노란 쪽이 잡힌다).
                if (selected is PageShapeElement && _editingId == null)
                  ..._adjustHandles(cs, selected, px(selected.rect), size),
                if (_drawTool != null) _drawOverlay(cs, size),
                if (marquee != null)
                  Positioned.fromRect(
                    rect: marquee,
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: cs.secondary.withValues(alpha: 0.08),
                        child: CustomPaint(
                          painter: _DashedBorderPainter(cs.secondary),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 칸을 편집 중인 표: 표 = 점선과 띠, 그 칸 = 실선. 다른 칸을 누르면 그 칸으로 옮긴다(칸 [cell] 안은 편집기가 받는다).
  List<Widget> _tableEditing(
    ColorScheme cs,
    PageTableElement t,
    Rect box,
    Rect cell,
    Size size,
  ) {
    final area = _grabBox(box);
    return [
      Positioned.fromRect(
        key: const ValueKey('page-table-cells'),
        rect: area,
        child: GestureDetector(
          onTapUp: (d) {
            final cell = t.cellAtPoint(_tablePoint(t, d.localPosition, size));
            final from = t.cellById(_editingId);
            if (HardwareKeyboard.instance.isShiftPressed && from != null) {
              // Shift+클릭 = 편집하던 칸부터 여기까지 고르기.
              _exitEdit();
              _pickCells((from.r, from.c), (cell.r, cell.c));
              return;
            }
            _startEdit(cell: t.cellId(cell), at: d.globalPosition);
          },
          child: CustomPaint(
            painter: _OutsideHitPainter(cell.shift(-area.topLeft)),
          ),
        ),
      ),
      _editingFrame(cs, t, box, size, label: '${_cellLabel(t)} 편집 중'),
      Positioned.fromRect(
        key: const ValueKey('page-editing-cell'),
        rect: cell,
        child: _selectedBorder(cs),
      ),
    ];
  }

  /// 고른 요소 테두리. 흰·검정 배경 모두 보이게: 바깥 surface + 안쪽 primary.
  static Widget _selectedBorder(ColorScheme cs) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: cs.surface,
          width: 3,
          strokeAlign: BorderSide.strokeAlignOutside,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: cs.primary, width: 1.5),
        ),
      ),
    ),
  );

  /// 편집 중인 글 상자: 점선 + 바깥 옅은 띠. 띠를 끌면 상자를 옮긴다(안쪽 끌기는 글자 고르기).
  Widget _editingFrame(
    ColorScheme cs,
    PageElement e,
    Rect box,
    Size size, {
    String label = '글 상자 편집 중',
  }) {
    const band = 6.0;
    Widget strip(Positioned Function(Widget child) place) => place(
      MouseRegion(
        cursor: SystemMouseCursors.move,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _startDrag(e),
          onPanUpdate: (d) => _updateDrag(d, size, e.rot),
          onPanEnd: (_) => _endDrag(),
        ),
      ),
    );
    return Positioned.fromRect(
      key: const ValueKey('page-editing-frame'),
      rect: box.inflate(band),
      child: _rotatedAbout(
        e,
        Offset.zero,
        Semantics(
          label: label,
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    // 어두운·밝은 슬라이드 모두 보이게: 옅은 surface 띠 + point(secondary) 점선.
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: cs.surface.withValues(alpha: 0.45),
                        width: band,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(band),
                      child: CustomPaint(
                        painter: _DashedBorderPainter(cs.secondary),
                      ),
                    ),
                  ),
                ),
              ),
              strip(
                (c) => Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  height: band,
                  child: c,
                ),
              ),
              strip(
                (c) => Positioned(
                  left: 0,
                  bottom: 0,
                  right: 0,
                  height: band,
                  child: c,
                ),
              ),
              strip(
                (c) => Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: band,
                  child: c,
                ),
              ),
              strip(
                (c) => Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: band,
                  child: c,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 덮개를 요소 회전만큼 돌린다. [origin] = 덮개 가운데에서 요소 상자 가운데까지(덮개를 넓혔을 때).
  /// 돌린 덮개는 누르기도 돌려 받는다(Transform).
  static Widget _rotatedAbout(PageElement e, Offset origin, Widget child) =>
      e.rot == 0
      ? child
      : Transform.rotate(
          angle: e.rot * math.pi / 180,
          origin: origin,
          child: child,
        );

  /// 요소 하나의 누르기·끌기 덮개 자리.
  /// 선은 높이 0 일 수 있어 덮개를 누를 만큼 넓힌다(누름은 선 가까이만 — _LineHitPainter). 얇은 도형·작은 그림도 같다.
  /// ponytail: 얇은 요소가 촘촘히 붙어 있으면 위 요소의 넓힌 자리가 먼저 눌린다 — 범위 고르기·Tab 으로 고른다.
  /// 특수 모양은 상자 밖으로 나간 꼬리까지 덮개를 넓히고, 누름은 상자 안 또는 모양 안만(_GeomHitPainter).
  Widget _overlayFor(ColorScheme cs, PageElement e, Rect box, Size size) {
    if (_isLine(e)) {
      return Positioned.fromRect(
        rect: _grabBox(box),
        child: _elementOverlay(cs, e, size),
      );
    }
    final outline = e is PageShapeElement
        ? e.geometry?.outline(box.size, flipH: e.flipH, flipV: e.flipV)
        : null;
    if (outline == null) {
      return Positioned.fromRect(
        rect: _grabBox(box),
        child: _rotatedAbout(e, Offset.zero, _elementOverlay(cs, e, size)),
      );
    }
    final slide = Offset.zero & size;
    var area = _grabBox(box);
    final paths = [for (final p in outline.paths) p.path.shift(box.topLeft)];
    for (final p in paths) {
      final b = p.getBounds().intersect(slide);
      if (!b.isEmpty) area = area.expandToInclude(b);
    }
    final shift = -area.topLeft;
    return Positioned.fromRect(
      rect: area,
      child: _rotatedAbout(
        e,
        box.center - area.center,
        _elementOverlay(
          cs,
          e,
          size,
          inner: _grabBox(box).shift(shift),
          hitPaths: [for (final p in paths) p.shift(shift)],
        ),
      ),
    );
  }

  /// [inner] = 덮개 안의 요소 상자(덮개를 넓혔을 때, 테두리·배지는 상자에), [hitPaths] = 누를 수 있는 모양.
  Widget _elementOverlay(
    ColorScheme cs,
    PageElement e,
    Size size, {
    Rect? inner,
    List<Path>? hitPaths,
  }) {
    final isSelected = _selection.contains(e.id);
    final missingImage = e is PageImageElement && !_images.containsKey(e.path);
    final emptyText =
        e is PageTextElement && e is! PageShapeElement && e.text.trim().isEmpty;
    final line = _isLine(e);
    final table = e is PageTableElement ? e : null;
    final scale = size.width / PageTableElement.pxWidth;
    // 경계는 표 하나만 골랐을 때만.
    final edge = table != null && _selectedId == e.id
        ? _edgeDrag?.edge ?? _hoverEdge
        : null;
    String head(String t) => t.length > 20 ? t.substring(0, 20) : t;
    final decorations = <Widget>[
      if (e is PageShapeElement && line)
        LayoutBuilder(
          builder: (context, box) => CustomPaint(
            painter: _LineHitPainter(e.flipH != e.flipV, box.biggest),
            // 고르거나 올리면 선을 따라 옅은 띠(손잡이는 양 끝).
            foregroundPainter: isSelected || _hoverId == e.id
                ? _LineHighlightPainter(e.flipH != e.flipV, cs.primary)
                : null,
          ),
        ),
      if (emptyText)
        CustomPaint(
          painter: _DashedBorderPainter(cs.outline),
          child: Center(
            child: Text(
              '글 상자',
              style: TextStyle(fontSize: 12, color: cs.outline),
            ),
          ),
        ),
      if (missingImage)
        ColoredBox(
          color: cs.surfaceContainerHigh,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
                Text(
                  '그림 없음',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      if (e.appear > 0 || e.disappear > 0)
        Positioned(
          left: 2,
          top: 2,
          child: IgnorePointer(child: _AppearBadge(e.appear, e.disappear)),
        ),
      if (line)
        const SizedBox.shrink()
      else if (isSelected)
        _selectedBorder(cs)
      else if (_hoverId == e.id)
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: cs.primary)),
          ),
        ),
      if (table != null && edge != null)
        IgnorePointer(
          child: CustomPaint(
            key: const ValueKey('page-table-edge'),
            painter: _TableEdgePainter(
              table,
              edge,
              _tablePoint(table, Offset.zero, size),
              scale,
              cs.primary,
              cs.surface,
            ),
          ),
        ),
    ];
    return Semantics(
      label: switch (e) {
        PageShapeElement(:final shapeLabel, :final text) =>
          '도형: $shapeLabel${text.trim().isEmpty ? '' : ' ${head(text)}'}',
        PageImageElement(:final path) =>
          '그림: ${BackgroundImageLibrary.displayName(path)}',
        PageTextElement(:final text) => '글 상자: ${head(text)}',
        PageTableElement(:final cols, :final rows, :final cells) => [
          '표: ${cols.length}열 ${rows.length}행',
          ...cells
              .map((c) => c.box.text.trim())
              .where((t) => t.isNotEmpty)
              .take(1)
              .map(head),
        ].join(', '),
        PageClockElement(:final spec) => '시계: ${spec.label}',
        PageUnknownElement(:final type) => '알 수 없는 요소: $type',
      },
      selected: isSelected,
      child: MouseRegion(
        hitTestBehavior: line || hitPaths != null
            ? HitTestBehavior.deferToChild
            : null,
        cursor: _dragging && isSelected
            ? SystemMouseCursors.grabbing
            : edge != null
            ? (edge.row
                  ? SystemMouseCursors.resizeRow
                  : SystemMouseCursors.resizeColumn)
            : table != null && _selectedId == e.id && _cellRange != null
            ? SystemMouseCursors.cell
            : SystemMouseCursors.move,
        onEnter: (_) => setState(() => _hoverId = e.id),
        onExit: (_) {
          if (_hoverId == e.id) {
            setState(() {
              _hoverId = null;
              _hoverEdge = null;
            });
          }
        },
        onHover: table == null
            ? null
            : (d) {
                final next = tableEdgeAt(
                  table,
                  _tablePoint(table, d.localPosition, size),
                  scale,
                );
                if (next != _hoverEdge) setState(() => _hoverEdge = next);
              },
        child: GestureDetector(
          behavior: line || hitPaths != null
              ? HitTestBehavior.deferToChild
              : HitTestBehavior.opaque,
          // 표는 누른 자리로 경계인지 가른다(기본은 끌기 문턱을 넘은 자리).
          dragStartBehavior: table != null
              ? DragStartBehavior.down
              : DragStartBehavior.start,
          onPanDown: table == null
              ? null
              : (_) => _pressedSelected = _selectedId == e.id,
          onTapDown: (d) {
            final kb = HardwareKeyboard.instance;
            _tapAdditive =
                kb.isShiftPressed ||
                (_isMac ? kb.isMetaPressed : kb.isControlPressed);
            if (table != null &&
                kb.isShiftPressed &&
                _selectedId == e.id &&
                _cellRange != null) {
              // Shift+클릭 = 먼저 고른 칸부터 여기까지.
              _pickCells(
                _cellAnchor,
                _cellAt(table, _tablePoint(table, d.localPosition, size)),
              );
            } else if (_tapAdditive) {
              _select(
                isSelected
                    ? _selection.where((id) => id != e.id)
                    : [..._selection, e.id],
              );
            } else if (!isSelected) {
              _select([e.id]);
            }
            _canvasFocus.requestFocus();
          },
          // 여러 개 고른 중 하나를 (끌지 않고) 누르면 그것만 남긴다.
          onTapUp: (d) {
            if (_tapAdditive) return;
            if (_selection.length > 1) {
              _select([e.id]);
            } else if (table != null && _pressedSelected) {
              // 이미 고른 표를 한 번 더 누르면 그 칸을 고른다.
              _pickCells(
                _cellAt(table, _tablePoint(table, d.localPosition, size)),
              );
            }
          },
          // 글을 못 담는 요소(선)는 두 번 누름 인식기를 아예 안 단다 — 달면 빠른 두 번 누름이 고르기를 푼다.
          onDoubleTapDown: table != null || e is PageTextElement && e.holdsText
              ? (d) {
                  _doubleTapAt = d.globalPosition;
                  if (table != null) {
                    _lastCell = table.cellId(
                      table.cellAtPoint(
                        _tablePoint(table, d.localPosition, size),
                      ),
                    );
                  }
                }
              : null,
          onDoubleTap: table != null || e is PageTextElement && e.holdsText
              ? () {
                  _select([e.id]);
                  _startEdit(at: _doubleTapAt);
                }
              : null,
          onPanStart: (d) => table != null
              ? _startTableDrag(table, d.localPosition, size)
              : _startDrag(e),
          onPanUpdate: (d) => table != null
              ? _updateTableDrag(d, size)
              : _updateDrag(d, size, e.rot),
          onPanEnd: (_) => table != null ? _endTableDrag() : _endDrag(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hitPaths != null)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _GeomHitPainter(inner ?? Rect.zero, hitPaths),
                  ),
                ),
              if (inner == null)
                ...decorations
              else
                Positioned.fromRect(
                  rect: inner,
                  child: Stack(fit: StackFit.expand, children: decorations),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 상자 [box] 안 자리 [p](캔버스 좌표)를 요소 회전만큼 가운데 축으로 돌린 화면 자리.
  static Offset _world(PageElement e, Rect box, Offset p) =>
      box.center + rotateOffset(p - box.center, e.rot);

  List<Widget> _handles(ColorScheme cs, PageElement e, Rect box, Size size) {
    const hit = 20.0, mark = 9.0;
    // 상자가 좁으면 변 손잡이는 모서리와 겹치니 숨긴다.
    final showEdges = box.width >= _handleRoom && box.height >= _handleRoom;
    // 아주 작은 요소는 손잡이를 바깥으로 벌려 가운데를 끌어 옮길 자리로 남긴다(값 계산은 끈 거리만 쓴다).
    if (box.longestSide < _handleRoom) box = _grabBox(box, _handleRoom);
    // 회전 손잡이: 위 변 가운데에서 24px 위(돌린 방향으로). 선·표는 돌리지 않는다.
    final rotatable = !_isLine(e) && e is! PageTableElement;
    final rotAt = _world(e, box, Offset(box.center.dx, box.top - 24));
    return [
      if (rotatable)
        Positioned(
          key: const ValueKey('page-rotate-handle'),
          left: rotAt.dx - hit / 2,
          top: rotAt.dy - hit / 2,
          width: hit,
          height: hit,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Semantics(
              label: '회전 손잡이',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanStart: (_) {
                  _history.record(_elements);
                  _rotateOrigin = Offset(
                    rotAt.dx - hit / 2,
                    rotAt.dy - hit / 2,
                  );
                },
                onPanUpdate: (d) {
                  final origin = _rotateOrigin;
                  final current = _selected;
                  if (origin == null || current == null) return;
                  final at = origin + d.localPosition;
                  final c = Offset(
                    current.rect.center.dx * size.width,
                    current.rect.center.dy * size.height,
                  );
                  final v = at - c;
                  if (v.distance < 1) return;
                  var deg = math.atan2(v.dy, v.dx) * 180 / math.pi + 90;
                  // Shift = 15° 단위(PowerPoint 와 같다).
                  if (HardwareKeyboard.instance.isShiftPressed) {
                    deg = (deg / 15).roundToDouble() * 15;
                  }
                  _replace(
                    current.copyWith(rot: PageElement.normalizeRot(deg)),
                    record: false,
                  );
                },
                onPanEnd: (_) => _rotateOrigin = null,
                onPanCancel: () => _rotateOrigin = null,
                child: Center(
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: cs.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: cs.primary, width: 1.5),
                    ),
                    child: Icon(Icons.rotate_right, size: 9, color: cs.primary),
                  ),
                ),
              ),
            ),
          ),
        ),
      for (final h in PageHandle.values)
        if (h.isCorner || showEdges)
          if (_world(
                e,
                box,
                box.topLeft +
                    Offset(box.width * h.anchor.dx, box.height * h.anchor.dy),
              )
              case final at)
            Positioned(
              // 끄는 중 변 손잡이가 생기거나 숨어도 잡은 손잡이가 바뀌지 않게.
              key: ValueKey(h),
              left: at.dx - hit / 2,
              top: at.dy - hit / 2,
              width: hit,
              height: hit,
              child: MouseRegion(
                cursor: h.cursor,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) {
                    _history.record(_elements);
                    _resizeStart = e.rect;
                    _resizeTable = e is PageTableElement ? e : null;
                    _dragTotal = Offset.zero;
                  },
                  onPanUpdate: (d) {
                    final start = _resizeStart;
                    final current = _selected;
                    if (start == null || current == null) return;
                    // 돌린 요소는 끈 거리를 요소 좌표로 되돌려 늘이고, 반대쪽 손잡이를 화면에서 제자리에 둔다.
                    final local = rotateOffset(d.delta, -current.rot);
                    _dragTotal += Offset(
                      local.dx / size.width,
                      local.dy / size.height,
                    );
                    final next = resizePageRect(
                      start,
                      h,
                      _dragTotal,
                      // 그림은 비율 고정(Shift = 풀기), 도형은 Shift = 비율 고정(PowerPoint 와 같다).
                      keepAspect:
                          (current is PageImageElement) !=
                          HardwareKeyboard.instance.isShiftPressed,
                    );
                    if (_resizeTable case final table?) {
                      _replace(
                        resizeTable(table, next, keepBottom: h.movesTop),
                        record: false,
                      );
                      return;
                    }
                    _replace(
                      current.copyWith(
                        rect: current.fitRect(
                          keepRotatedAnchor(start, next, h, current.rot, size),
                        ),
                      ),
                      record: false,
                    );
                  },
                  onPanEnd: (_) => _resizeStart = null,
                  child: Center(
                    child: Container(
                      width: mark,
                      height: mark,
                      decoration: BoxDecoration(
                        color: cs.surface,
                        border: Border.all(color: cs.primary, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ];
  }

  /// 특수 모양 하나만 골랐을 때 노란 조절 손잡이(말풍선 꼬리 끝·둥근 정도·별 뾰족함).
  /// 끌면 손잡이가 끈 자리에 오도록 조절값을 거꾸로 푼다(`solveHandle`). 끈 자리는 슬라이드 안으로 묶는다.
  List<Widget> _adjustHandles(
    ColorScheme cs,
    PageShapeElement e,
    Rect box,
    Size size,
  ) {
    final geom = e.geometry;
    final def = geom?.def;
    if (geom == null || def == null || geom.handles.isEmpty) return const [];
    if (_selection.length != 1) return const [];
    // 너무 작으면 노란 손잡이가 요소를 덮어 옮길 수 없다. 끄는 중(_adjust)에는 상자가 안 바뀐다.
    if (box.longestSide < _handleRoom) return const [];
    final outline = geom.outline(box.size, flipH: e.flipH, flipV: e.flipV);
    if (outline == null) return const [];
    const hit = 20.0, mark = 9.0;
    // 크기 손잡이 자리(모서리·변 가운데)와 겹치면 그리는 자리만 비킨다(값 계산은 실제 자리로).
    final anchors = [
      for (final h in PageHandle.values)
        _world(
          e,
          box,
          box.topLeft +
              Offset(box.width * h.anchor.dx, box.height * h.anchor.dy),
        ),
    ];
    Offset shown(Offset p) {
      for (final a in anchors) {
        final d = p - a;
        if (d.distance < 12) {
          final dir = d.distance > 1e-6
              ? d / d.distance
              : (box.center - a) / math.max((box.center - a).distance, 1e-6);
          return a + dir * 12;
        }
      }
      return p;
    }

    return [
      for (final (i, point) in outline.handlePoints.indexed)
        if (shown(_world(e, box, box.topLeft + point)) case final at)
          Positioned(
            key: ValueKey('page-adjust-$i'),
            left: at.dx - hit / 2,
            top: at.dy - hit / 2,
            width: hit,
            height: hit,
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: Semantics(
                label: '조절 손잡이 ${i + 1}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  // 누른 자리부터 센다 — 끌기 시작 문턱만큼 손잡이가 뒤처지지 않게.
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (_) {
                    _history.record(_elements);
                    _adjust = (id: e.id, index: i, start: geom, point: point);
                    _adjustTotal = Offset.zero;
                  },
                  onPanUpdate: (d) {
                    final adjust = _adjust;
                    final current = _byId(adjust?.id);
                    if (adjust == null || current is! PageShapeElement) return;
                    _adjustTotal += d.delta;
                    // 손잡이를 끄는 동안 상자는 그대로라 그린 때의 [box] 를 쓴다.
                    // 화면 자리로 끌고(슬라이드 안으로 묶음) 요소 좌표로 되돌려 푼다.
                    final target =
                        _world(e, box, box.topLeft + adjust.point) +
                        _adjustTotal;
                    final inSlide = Offset(
                      target.dx.clamp(0, size.width),
                      target.dy.clamp(0, size.height),
                    );
                    final local =
                        box.center + rotateOffset(inSlide - box.center, -e.rot);
                    final changed = solveHandle(
                      def,
                      box.size,
                      adjust.start.adj,
                      adjust.index,
                      local - box.topLeft,
                      flipH: current.flipH,
                      flipV: current.flipV,
                    );
                    _replace(
                      current.copyWith(geometry: adjust.start.withAdj(changed)),
                      record: false,
                    );
                  },
                  onPanEnd: (_) => _adjust = null,
                  onPanCancel: () => _adjust = null,
                  child: Center(
                    child: Transform.rotate(
                      angle: math.pi / 4,
                      child: Container(
                        width: mark,
                        height: mark,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFC000),
                          border: Border.all(
                            color: const Color(0xFF6B4E00),
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
    ];
  }

  static bool _isLine(PageElement e) => e is PageShapeElement && e.kind.isLine;

  /// 누르는 자리: 짧은 쪽을 화면 [min]px 까지 넓힌다(가운데 기준).
  static Rect _grabBox(Rect r, [double min = 16]) =>
      r.width >= min && r.height >= min
      ? r
      : Rect.fromCenter(
          center: r.center,
          width: math.max(r.width, min),
          height: math.max(r.height, min),
        );

  /// 선·화살표 양 끝 손잡이 2개: 끌면 그 끝점만 옮겨 방향·길이를 바꾼다.
  List<Widget> _lineHandles(ColorScheme cs, PageShapeElement e, Size size) {
    const hit = 20.0, mark = 9.0;
    final (from, to) = e.linePoints;
    var a = from.scale(size.width, size.height);
    var b = to.scale(size.width, size.height);
    // 짧은 선은 손잡이를 양쪽으로 벌려 가운데를 끌어 옮길 자리로 남긴다.
    if ((b - a).distance case final length when length < _handleRoom) {
      final out = (b - a) * ((_handleRoom / length - 1) / 2);
      a -= out;
      b += out;
    }
    return [
      for (final (end, point) in [(0, a), (1, b)])
        Positioned(
          key: ValueKey('page-line-end-$end'),
          left: point.dx - hit / 2,
          top: point.dy - hit / 2,
          width: hit,
          height: hit,
          child: MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: Semantics(
              label: end == 0 ? '선 시작점' : '선 끝점',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) {
                  _history.record(_elements);
                  _lineStart = e.linePoints;
                  _dragTotal = Offset.zero;
                },
                onPanUpdate: (d) {
                  final start = _lineStart;
                  final current = _selected;
                  if (start == null || current is! PageShapeElement) return;
                  _dragTotal += Offset(
                    d.delta.dx / size.width,
                    d.delta.dy / size.height,
                  );
                  _replace(
                    end == 0
                        ? current.withLinePoints(
                            start.$1 + _dragTotal,
                            start.$2,
                          )
                        : current.withLinePoints(
                            start.$1,
                            start.$2 + _dragTotal,
                          ),
                    record: false,
                  );
                },
                onPanEnd: (_) => _lineStart = null,
                child: Center(
                  child: Container(
                    width: mark,
                    height: mark,
                    decoration: BoxDecoration(
                      color: cs.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: cs.primary, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
  }

  Widget _inspector(ColorScheme cs, {required bool compact}) {
    final picked = _selectedElements;
    return Material(
      color: cs.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Row(
              children: [
                for (final tab in _EditorPanelTab.values)
                  Expanded(
                    child: PageEditorTab(
                      label: tab.label,
                      selected: tab == _panelTab,
                      onPressed: () => setState(() => _panelTab = tab),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: cs.outlineVariant),
          Expanded(
            child: switch (_panelTab) {
              _EditorPanelTab.properties => _propertiesPanel(cs),
              _EditorPanelTab.elements => _elementList(cs, compact: compact),
              _EditorPanelTab.animation => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: picked.isEmpty
                    ? const Text('효과를 넣을 요소를 고르세요.')
                    : _appearField(picked),
              ),
            },
          ),
        ],
      ),
    );
  }

  Widget _elementList(ColorScheme cs, {required bool compact}) {
    final elements = _elements.reversed.where(_selectable).toList();
    if (elements.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('삽입 도구로 슬라이드에 요소를 추가하세요.'),
      );
    }

    // 그리는 순서의 역순으로, 겹쳐진 요소도 맨 위에 있는 것부터 고를 수 있다.
    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: elements.length,
      separatorBuilder: (_, _) => const SizedBox(height: 3),
      itemBuilder: (context, i) {
        final e = elements[i];
        final (icon, kind, name) = switch (e) {
          PageShapeElement(:final shapeLabel, :final kind, :final text) => (
            pageShapeIcon(kind),
            shapeLabel,
            text,
          ),
          PageTextElement(:final text) => (
            Icons.text_fields_rounded,
            '글 상자',
            text,
          ),
          PageImageElement(:final path) => (
            Icons.image_outlined,
            '그림',
            BackgroundImageLibrary.displayName(path),
          ),
          PageTableElement(:final rows, :final cols) => (
            Icons.table_chart_outlined,
            '표',
            '${cols.length}열 × ${rows.length}행',
          ),
          PageClockElement(:final spec) => (
            pageClockIcon(spec),
            spec.label,
            '',
          ),
          PageUnknownElement() => (Icons.layers_outlined, '요소', ''),
        };
        final line = name.trim().split('\n').first;
        return ListTile(
          key: ValueKey('page-element-${e.id}'),
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          selected: _selection.contains(e.id),
          selectedTileColor: cs.secondaryContainer,
          selectedColor: cs.onSecondaryContainer,
          leading: Icon(icon, size: 19),
          title: Text(
            line.isEmpty ? kind : line,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: line.isEmpty ? null : Text(kind, maxLines: 1),
          onTap: () {
            _exitEdit(focusCanvas: false);
            final kb = HardwareKeyboard.instance;
            final additive =
                kb.isShiftPressed ||
                (_isMac ? kb.isMetaPressed : kb.isControlPressed);
            _select(
              !additive
                  ? [e.id]
                  : _selection.contains(e.id)
                  ? _selection.where((id) => id != e.id)
                  : [..._selection, e.id],
            );
            if (compact) {
              setState(() => _showCompactProperties = false);
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _canvasFocus.requestFocus();
            });
          },
        );
      },
    );
  }

  Widget _propertiesPanel(ColorScheme cs) {
    final e = _selected;
    final label = Theme.of(context).textTheme.labelLarge;
    final hint = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    final picked = _selectedElements;
    return SingleChildScrollView(
      key: ValueKey(_selectedId),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: picked.length > 1
            ? [
                Text('요소 ${picked.length}개를 골랐습니다', style: label),
                const SizedBox(height: 8),
                Text('함께 옮기기·복제·삭제·순서가 됩니다. 크기는 하나만 골랐을 때 바꿉니다.', style: hint),
                if (picked
                        .where(
                          (e) =>
                              e is PageTableElement ||
                              e is PageClockElement ||
                              e is PageTextElement && e.holdsText,
                        )
                        .length
                    case final n when n > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    '리본 글자 서식은 고른 것 중 글 상자·도형'
                    '${picked.any((e) => e is PageTableElement) ? '·표' : ''}${picked.any((e) => e is PageClockElement) ? '·시계' : ''} $n개에만 적용됩니다.',
                    style: hint,
                  ),
                ],
              ]
            : switch (e) {
                null || PageUnknownElement() => [
                  TextField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: widget.templateMode ? '틀 이름' : '페이지 이름',
                      hintText: pageAutoName(_elements),
                      helperText: widget.templateMode
                          ? '새 페이지 추가 메뉴에 보이는 이름입니다.'
                          : '콘티 목록에 보이는 이름입니다. 관객 화면에는 나오지 않습니다.',
                      helperMaxLines: 3,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _confirm(),
                  ),
                  if (pageStepCount(_elements) case final n when n > 1) ...[
                    const SizedBox(height: 8),
                    Text(
                      '클릭 단계 $n장 — 발표에서 넘길 때마다 번호 순서대로 나타나고 사라집니다.',
                      style: hint,
                    ),
                  ],
                  ..._backgroundProperties(cs, label),
                ],
                PageShapeElement(:final kind, :final shapeLabel) => [
                  Text(shapeLabel, style: label),
                  const SizedBox(height: 12),
                  ..._rectProperties(e, label),
                  const SizedBox(height: 12),
                  Text(
                    kind.isLine
                        ? '색·두께는 위 리본에서 바꿉니다. 양 끝 손잡이를 끌어 방향·길이를 바꿉니다.'
                        : '채우기·테두리·글자 서식은 위 리본에서 바꿉니다. 더블클릭하거나 Enter 를 누르면 안에 글을 씁니다.',
                    style: hint,
                  ),
                  if (_textOverflows(e)) ...[
                    const SizedBox(height: 12),
                    Text(
                      '글이 도형보다 깁니다. 도형을 키우거나 글자를 줄여 주세요.',
                      style: TextStyle(fontSize: 12, color: cs.error),
                    ),
                  ],
                ],
                PageTextElement() => [
                  Text('글 상자', style: label),
                  const SizedBox(height: 12),
                  ..._rectProperties(e, label),
                  const SizedBox(height: 12),
                  Text(
                    '글자 서식은 위 리본에서 바꿉니다. 글을 고칠 때 고른 글자가 없으면 다음에 칠 글자에 적용됩니다.',
                    style: hint,
                  ),
                  if (_textOverflows(e)) ...[
                    const SizedBox(height: 12),
                    Text(
                      '글이 상자보다 깁니다. 상자를 키우거나 글자를 줄여 주세요.',
                      style: TextStyle(fontSize: 12, color: cs.error),
                    ),
                  ],
                ],
                PageTableElement() => _tableProperties(cs, e, label, hint),
                PageImageElement() => _imageProperties(cs, e, label),
                PageClockElement(:final spec, :final look) => [
                  Text('시계·타이머', style: label),
                  const SizedBox(height: 12),
                  PageClockFields(
                    key: ValueKey('clock-${e.id}'),
                    spec: spec,
                    look: look,
                    onChanged: (next) {
                      if (_byId(e.id) case final PageClockElement now) {
                        _replace(withClockSpec(now, next));
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  ..._rectProperties(e, label),
                  const SizedBox(height: 12),
                  Text(
                    '글꼴·크기·색·굵게·정렬은 위 리본에서 바꿉니다. 관객 화면에서는 늘 다른 요소 위에 보이고, '
                    '내보낸 PPTX·휴대폰·싱어 화면에는 나오지 않습니다.',
                    style: hint,
                  ),
                ],
              },
      ),
    );
  }

  List<Widget> _tableProperties(
    ColorScheme cs,
    PageTableElement t,
    TextStyle? label,
    TextStyle hint,
  ) {
    final error = TextStyle(fontSize: 12, color: cs.error);
    final editing = _editingTable != null;
    final range = _targetRange;
    final buttonTextSize = MediaQuery.textScalerOf(context).scale(14);
    return [
      Text('표 (${t.cols.length}열 × ${t.rows.length}행)', style: label),
      if (range != null) ...[
        const SizedBox(height: 4),
        Text(
          editing ? '편집 중인 칸: ${_cellLabel(t)}' : '고른 칸: ${_rangeLabel(range)}',
          style: hint,
        ),
      ],
      const SizedBox(height: 12),
      Text('행·열 및 셀', style: label),
      const SizedBox(height: 6),
      GridView.count(
        crossAxisCount: buttonTextSize > 18 ? 1 : 2,
        mainAxisExtent: 36 + (buttonTextSize - 14).clamp(0, 14),
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        shrinkWrap: true,
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (final (icon, name, run) in <(IconData, String, VoidCallback?)>[
            (
              Icons.keyboard_arrow_up_rounded,
              '위에 행 삽입',
              () => _insertLines(row: true, after: false),
            ),
            (
              Icons.keyboard_arrow_down_rounded,
              '아래에 행 삽입',
              () => _insertLines(row: true, after: true),
            ),
            (
              Icons.keyboard_arrow_left_rounded,
              '왼쪽에 열 삽입',
              () => _insertLines(row: false, after: false),
            ),
            (
              Icons.keyboard_arrow_right_rounded,
              '오른쪽에 열 삽입',
              () => _insertLines(row: false, after: true),
            ),
            (
              Icons.delete_outline_rounded,
              '행 삭제',
              () => _deleteLines(row: true),
            ),
            (
              Icons.delete_outline_rounded,
              '열 삭제',
              () => _deleteLines(row: false),
            ),
            (
              Icons.call_merge_rounded,
              '칸 합치기',
              range != null && canMergeTableRange(t, range)
                  ? () => _mergeCells(split: false)
                  : null,
            ),
            (
              Icons.call_split_rounded,
              '칸 나누기',
              range != null && canSplitTableRange(t, range)
                  ? () => _mergeCells(split: true)
                  : null,
            ),
          ])
            OutlinedButton.icon(
              icon: Icon(icon, size: 18),
              label: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.centerLeft,
              ),
              onPressed: range == null ? null : run,
            ),
        ],
      ),
      if (range == null) ...[
        const SizedBox(height: 6),
        Text('표에서 칸을 고르면 행·열을 추가하거나 지울 수 있습니다.', style: hint),
      ],
      const SizedBox(height: 16),
      Divider(height: 1, color: cs.outlineVariant),
      const SizedBox(height: 14),
      ..._rectProperties(t, label),
      if (t.parts.any(_textOverflows)) ...[
        const SizedBox(height: 12),
        Text('글이 칸보다 긴 곳이 있습니다. 그 행의 아래 경계를 끌어 내리거나 글자를 줄여 주세요.', style: error),
      ],
      if (t.ys.last > PageTableElement.pxHeight) ...[
        const SizedBox(height: 12),
        Text('표가 슬라이드 아래로 나갔습니다. 표를 위로 옮기거나 글자를 줄여 주세요.', style: error),
      ],
      const SizedBox(height: 16),
      Tooltip(
        message: '칸과 테두리를 따로 옮길 수 있는 도형으로 바꿉니다',
        child: OutlinedButton.icon(
          icon: const Icon(Icons.grid_view_rounded, size: 18),
          label: const Text('도형으로 나누기'),
          onPressed: () => _splitTable(t),
        ),
      ),
      const SizedBox(height: 4),
      Text(
        '칸을 하나씩 옮길 수 있게 됩니다. 다시 표로 합칠 수는 없고, 바로 되돌리기만 됩니다.'
        '${t.animIn != null || t.animOut != null ? ' 나타나는 순서는 남고 움직이는 효과는 없어집니다.' : ''}',
        style: hint,
      ),
    ];
  }

  /// [e] 를 [r] 자리로(요소 규칙대로 맞춰). 표는 글 높이보다 낮아지지 않는다.
  static PageElement _placed(PageElement e, Rect r) => e is PageTableElement
      ? resizeTable(e, e.fitRect(r))
      : e.copyWith(rect: e.fitRect(r));

  /// 위치·크기 숫자 칸(1920x1080 기준).
  List<Widget> _rectProperties(PageElement e, TextStyle? label) => [
    Text('위치·크기 (1920×1080 기준)', style: label),
    const SizedBox(height: 8),
    PageRectFields(
      key: ValueKey('rect-${e.id}'),
      rect: e.rect,
      place: (r) => _placed(_byId(e.id) ?? e, r),
      onChanged: _replace,
      rot: _isLine(e) || e is PageTableElement ? null : e.rot,
      onRotChanged: (rot) {
        final current = _byId(e.id);
        if (current != null) _replace(current.copyWith(rot: rot));
      },
    ),
  ];

  /// '나타나는 순서'(처음부터 / k번째 클릭) + '사라지는 순서'(없음 / k번째 클릭). 번호는 지금 가장 큰 번호 + 1 까지,
  /// 사라짐은 고른 요소의 나타남보다 뒤만 고를 수 있다. 여럿이면 한꺼번에, 값이 섞이면 빈칸.
  /// 바꾸기 한 번 = 되돌리기 한 묶음.
  Widget _appearField(List<PageElement> picked) {
    // 시계는 발표 창이 직접 그려서 움직이는 효과가 없다(순서만).
    final hasEffect = !picked.any((e) => e is PageClockElement);
    final clockNote = Text(
      '시계·타이머는 순서만 정할 수 있고 움직이는 효과는 없습니다.',
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('나타내기', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 10),
        _stepField(picked, gone: false),
        const SizedBox(height: 8),
        if (hasEffect) _effectField(picked, out: false) else clockNote,
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),
        Text('사라지기', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 10),
        _stepField(picked, gone: true),
        const SizedBox(height: 8),
        if (hasEffect) _effectField(picked, out: true),
      ],
    );
  }

  /// 나타날 때·사라질 때 효과(발표 창에서만 움직인다, `pageEffectPresets`) + 길이. 사라짐이 없으면 사라질 때 칸은 잠근다.
  /// 목록에 없는 효과(PPT 에서 가져온 것)는 '가져온 효과'로 보이고 그대로 둔다. 여럿이면 한꺼번에, 섞이면 빈칸.
  Widget _effectField(List<PageElement> picked, {required bool out}) {
    PageAnim? of(PageElement e) => out ? e.animOut : e.animIn;
    String keyOf(PageAnim? a) =>
        a == null || a.fx.isEmpty ? '' : pageEffectName(a) ?? '?';
    final keys = picked.map((e) => keyOf(of(e))).toSet();
    final key = keys.length == 1 ? keys.single : null;
    final durs = picked.map((e) => of(e)?.dur).whereType<int>().toSet();
    final dur = durs.length == 1 ? durs.single : null;
    final enabled = !out || picked.every((e) => e.disappear > 0);
    void apply(PageAnim? Function(PageElement e, PageAnim? a) change) {
      final ids = {for (final e in picked) e.id};
      final next = [
        for (final e in _elements)
          if (!ids.contains(e.id))
            e
          else if (out)
            e.copyWith(animOut: change(e, e.animOut) ?? PageAnim.none)
          else
            e.copyWith(animIn: change(e, e.animIn) ?? PageAnim.none),
      ];
      if (!listEquals(next, _elements)) _commit(next);
    }

    const durations = [250, 500, 750, 1000, 1500, 2000, 3000];
    final effectRow = Row(
      children: [
        Expanded(
          flex: 3,
          child: DropdownButtonFormField<String>(
            key: ValueKey((out, picked.map((e) => e.id).join(','), key)),
            initialValue: key,
            isDense: true,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: out ? '사라질 때 효과' : '나타날 때 효과',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem(value: '', child: Text('없음 (바로)')),
              for (final name in pageEffectPresets.keys)
                DropdownMenuItem(value: name, child: Text(name)),
              if (keys.contains('?'))
                const DropdownMenuItem(value: '?', child: Text('가져온 효과')),
            ],
            onChanged: !enabled
                ? null
                : (name) {
                    if (name == null || name == '?') return;
                    apply(
                      (e, a) => name.isEmpty
                          ? (a == null || a.start == 0
                                ? null
                                : PageAnim({...a.json, 'dur': 0, 'fx': []}))
                          : PageAnim({
                              'start': a?.start ?? 0,
                              'dur': a == null || a.dur == 0 ? 500 : a.dur,
                              'fx': pageEffectPresets[name]!,
                            }),
                    );
                  },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: DropdownButtonFormField<int>(
            key: ValueKey((out, 'dur', picked.map((e) => e.id).join(','), dur)),
            initialValue: dur,
            isDense: true,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '길이',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              for (final ms in {...durations, ?dur}.toList()..sort())
                DropdownMenuItem(value: ms, child: Text('${ms / 1000}초')),
            ],
            onChanged: !enabled || key == null || key.isEmpty
                ? null
                : (ms) {
                    if (ms == null) return;
                    apply(
                      (e, a) =>
                          a == null ? null : PageAnim({...a.json, 'dur': ms}),
                    );
                  },
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        effectRow,
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _startField(picked, out: out, enabled: enabled),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: '이 클릭 효과 미리 보기',
              icon: const Icon(Icons.play_circle_outline_rounded),
              onPressed:
                  picked.length == 1 && enabled && of(picked.single) != null
                  ? () => _previewEffect(picked.single, out: out)
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  /// '시작': 클릭과 함께(0) / N초 뒤 / 이전 효과 다음에(같은 클릭의 다른 효과가 끝난 뒤). PowerPoint 의
  /// '클릭할 때·이전과 함께·이전 다음에'는 '나타나는 순서' 번호 + 이 칸으로 같게 만든다.
  Widget _startField(
    List<PageElement> picked, {
    required bool out,
    required bool enabled,
  }) {
    PageAnim? of(PageElement e) => out ? e.animOut : e.animIn;
    final starts = picked.map((e) => of(e)?.start ?? 0).toSet();
    final start = starts.length == 1 ? starts.single : null;
    const delays = [0, 250, 500, 1000, 1500, 2000, 3000];
    return DropdownButtonFormField<int>(
      key: ValueKey((out, 'start', picked.map((e) => e.id).join(','), start)),
      initialValue: start,
      isDense: true,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: out ? '사라짐 시작' : '나타남 시작',
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        for (final ms in {...delays, ?start}.toList()..sort())
          DropdownMenuItem(
            value: ms,
            child: Text(ms == 0 ? '클릭과 함께' : '클릭 ${ms / 1000}초 뒤'),
          ),
        const DropdownMenuItem(value: -1, child: Text('이전 효과 다음에')),
      ],
      onChanged: !enabled
          ? null
          : (ms) {
              if (ms == null) return;
              final ids = {for (final e in picked) e.id};
              PageElement change(PageElement e) {
                final at = ms >= 0
                    ? ms
                    : pageEffectsEnd(
                        _elements.where((o) => !ids.contains(o.id)),
                        out ? e.disappear : e.appear,
                      );
                final a = of(e);
                final anim = PageAnim({
                  ...?a?.json,
                  'start': at,
                  'dur': a?.dur ?? 0,
                  'fx': a?.fx ?? const [],
                });
                final value = anim.isEmpty ? PageAnim.none : anim;
                return out
                    ? e.copyWith(animOut: value)
                    : e.copyWith(animIn: value);
              }

              final next = [
                for (final e in _elements) ids.contains(e.id) ? change(e) : e,
              ];
              if (!listEquals(next, _elements)) _commit(next);
            },
    );
  }

  /// 고른 요소의 효과가 든 클릭(나타남 또는 사라짐 단계)을 창 안에서 재생한다.
  Future<void> _previewEffect(PageElement e, {required bool out}) async {
    final t = pageAnimTransition(_elements, out ? e.disappear : e.appear);
    if (t == null) return;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: PageAnimPreview(
                    base: t.base,
                    layers: t.layers,
                    backgroundColor: _background.color,
                    backgroundImage: _backgroundImage,
                    images: _images,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('닫기'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepField(List<PageElement> picked, {required bool gone}) {
    int of(PageElement e) => gone ? e.disappear : e.appear;
    final values = picked.map(of).toSet();
    final value = values.length == 1 ? values.single : null;
    final last = math.min(
      _elements.fold(
            0,
            (a, e) => math.max(a, math.max(e.appear, e.disappear)),
          ) +
          1,
      PageElement.maxAppear,
    );
    // 사라짐은 고른 것 중 가장 늦은 나타남 뒤부터.
    final first = gone
        ? picked.fold(0, (a, e) => math.max(a, e.appear)) + 1
        : 1;
    return DropdownButtonFormField<int>(
      // 되돌리기·다른 요소 고르기로 값이 밖에서 바뀌면 다시 그리게.
      key: ValueKey((gone, picked.map((e) => e.id).join(','), value)),
      initialValue: value,
      isDense: true,
      decoration: InputDecoration(
        labelText: gone ? '사라지는 순서' : '나타나는 순서',
        helperText: gone ? null : '발표에서 클릭(넘기기)할 때마다 번호 순서대로 나타납니다.',
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        DropdownMenuItem(value: 0, child: Text(gone ? '없음' : '처음부터')),
        for (var k = first; k <= last; k++)
          DropdownMenuItem(value: k, child: Text('$k번째 클릭')),
      ],
      onChanged: (k) {
        if (k == null) return;
        final ids = {for (final e in picked) e.id};
        final next = [
          for (final e in _elements)
            if (!ids.contains(e.id))
              e
            else if (gone)
              e.copyWith(disappear: k)
            else
              // 나타남을 사라짐과 같거나 뒤로 옮기면 사라짐을 바로 다음 클릭으로 민다(상한이면 없앤다).
              e.copyWith(
                appear: k,
                disappear: e.disappear == 0 || e.disappear > k
                    ? e.disappear
                    : (k < PageElement.maxAppear ? k + 1 : 0),
              ),
        ];
        if (!listEquals(next, _elements)) _commit(next);
      },
    );
  }

  /// 미선택 패널의 '페이지 배경': 색 + 공통 배경 이미지 모음.
  List<Widget> _backgroundProperties(ColorScheme cs, TextStyle? label) {
    final missing =
        _background.hasImage && _backgroundLoaded && _backgroundImage == null;
    return [
      const SizedBox(height: 20),
      Divider(color: cs.outlineVariant),
      Text('페이지 배경', style: label),
      const SizedBox(height: 6),
      if (!widget.templateMode && widget.templates.isNotEmpty) ...[
        PageTemplateChips(
          templates: widget.templates,
          current: _background,
          hint: '틀의 배경 색·그림만 가져옵니다. 글 상자는 그대로입니다.',
          onSelected: (t) {
            final d = usableTemplateDesign(t.design);
            _setBackground(
              _background.copyWith(color: d.color, imagePath: d.imagePath),
            );
          },
        ),
        const SizedBox(height: 12),
      ],
      Text('색', style: label),
      const SizedBox(height: 6),
      ColorField(
        dialogTitle: '배경 색',
        color: _background.color,
        colors: [for (final (c, _) in _swatches) c],
        onSelected: (color) =>
            _setBackground(_background.copyWith(color: color)),
      ),
      const SizedBox(height: 12),
      Text('배경 이미지 (공통 모음)', style: label),
      const SizedBox(height: 6),
      BackgroundImageGallery(
        library: _backgroundImages,
        selected: _background.hasImage ? _background.imagePath : null,
        emptyColor: _background.color,
        onChanged: (path) =>
            _setBackground(_background.copyWith(imagePath: path)),
      ),
      if (missing) ...[
        const SizedBox(height: 8),
        Text(
          "배경 이미지 파일을 찾지 못했습니다. 다른 이미지를 고르거나 '없음'을 눌러 주세요.",
          style: TextStyle(fontSize: 12, color: cs.error),
        ),
      ],
      const SizedBox(height: 8),
      Text(
        '이미지는 화면을 가득 채우게 잘려 들어갑니다.',
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
      // 틀에는 영상을 저장하지 않는다(templateDesign) — 틀로 넣은 페이지에서 고른다.
      if (!widget.templateMode) ..._backgroundVideoProperties(cs, label),
    ];
  }

  /// '페이지 배경'의 배경 영상: 발표 화면에서만 요소 뒤에서 반복 재생한다.
  List<Widget> _backgroundVideoProperties(ColorScheme cs, TextStyle? label) => [
    const SizedBox(height: 16),
    Text('배경 영상 (공통 모음)', style: label),
    const SizedBox(height: 6),
    BackgroundImageGallery(
      library: _backgroundVideos,
      selected: _background.videoPath,
      emptyColor: _background.color,
      onChanged: (path) =>
          _setBackground(_background.copyWith(videoPath: path)),
    ),
    if (_background.hasVideo) ...[
      const SizedBox(height: 4),
      Row(
        children: [
          Text(
            '어둡게',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          Expanded(
            child: Slider(
              value: _background.videoDim,
              max: SlideBackground.maxVideoDim,
              divisions: 14,
              label: '${(_background.videoDim * 100).round()}%',
              onChanged: (v) =>
                  _setBackground(_background.copyWith(videoDim: v)),
            ),
          ),
        ],
      ),
    ],
    const SizedBox(height: 4),
    Text(
      '영상은 발표 화면에서만 글 상자·그림 뒤에서 반복 재생됩니다. '
      '편집 창·미리보기·PPTX 에는 위 배경 색·이미지가 보입니다.',
      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
    ),
  ];

  /// 굽기와 같은 글자 배치(1920x1080)로 재서 상자(도형은 안쪽 여백 뺀, 특수 모양은 글 영역) 높이를 넘는지.
  bool _textOverflows(PageTextElement e) {
    if (e.text.isEmpty || !e.holdsText) return false;
    const k = PageCanvas.fontScale;
    var box = Size(
      e.rect.width * PageCanvas.width,
      e.rect.height * PageCanvas.height,
    );
    if (e is PageShapeElement && e.geometry != null) {
      box = e.geometry!.outline(box)?.textRect.size ?? box;
    }
    if (e is PageShapeElement) box = e.textPadding(box, k).deflateSize(box);
    return measurePageText(e, k, math.max(0, box.width)) > box.height + 0.5;
  }

  List<Widget> _imageProperties(
    ColorScheme cs,
    PageImageElement e,
    TextStyle? label,
  ) {
    final image = _images[e.path];
    return [
      Text('그림', style: label),
      const SizedBox(height: 4),
      Text(
        BackgroundImageLibrary.displayName(e.path),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        icon: const Icon(Icons.aspect_ratio_rounded, size: 18),
        label: const Text('원래 비율로'),
        onPressed: image == null
            ? null
            : () => _replace(
                e.copyWith(
                  rect: originalAspectRect(
                    e.rect,
                    Size(image.width.toDouble(), image.height.toDouble()),
                  ),
                ),
              ),
      ),
      if (image == null) ...[
        const SizedBox(height: 12),
        Text(
          '그림 파일을 찾지 못했습니다. 지우고 다시 넣어 주세요.',
          style: TextStyle(fontSize: 12, color: cs.error),
        ),
      ],
      const SizedBox(height: 16),
      ..._rectProperties(e, label),
    ];
  }

  Widget _bottomBar(ColorScheme cs) {
    final status = _composing ? '페이지를 만드는 중…' : (_message ?? _statusText);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Row(
        children: [
          Icon(
            _messageIsError && !_composing
                ? Icons.error_outline_rounded
                : Icons.info_outline_rounded,
            size: 16,
            color: _messageIsError && !_composing
                ? cs.error
                : cs.onSurfaceVariant,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Tooltip(
              message: status,
              child: Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: _messageIsError && !_composing
                      ? cs.error
                      : cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          TextButton(onPressed: _requestClose, child: const Text('취소')),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _composing ? null : _confirm,
            child: _composing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('확인'),
          ),
        ],
      ),
    );
  }
}

/// 요소 왼쪽 위 클릭 단계 번호(편집 창에서만 — 굽기엔 없다). 나타남 '1', 사라짐까지 '1→3', 사라짐만 '→3'.
class _AppearBadge extends StatelessWidget {
  const _AppearBadge(this.appear, this.disappear);

  final int appear;
  final int disappear;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = [
      if (appear > 0) '$appear번째 클릭에 나타남',
      if (disappear > 0) '$disappear번째 클릭에 사라짐',
    ].join(', ');
    // 말풍선은 안 단다 — 배지는 IgnorePointer 안이라 요소 고르기·끌기를 막지 않아야 한다.
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: cs.inverseSurface,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          [if (appear > 0) '$appear', if (disappear > 0) '→$disappear'].join(),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: cs.onInverseSurface,
          ),
        ),
      ),
    );
  }
}

/// [hole] 밖만 눌리는 투명 칠(편집 중인 칸 안은 아래 편집기가 받게).
class _OutsideHitPainter extends CustomPainter {
  const _OutsideHitPainter(this.hole);

  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool hitTest(Offset position) => !hole.contains(position);

  @override
  bool shouldRepaint(_OutsideHitPainter old) => old.hole != hole;
}

/// 잡을 수 있는 칸 경계 선. 합친 칸 안쪽 구간은 안 그린다. [origin] = 덮개 왼쪽 위(1920x1080 px).
class _TableEdgePainter extends CustomPainter {
  const _TableEdgePainter(
    this.table,
    this.edge,
    this.origin,
    this.scale,
    this.color,
    this.halo,
  );

  final PageTableElement table;
  final PageTableEdge edge;
  final Offset origin;
  final double scale;
  final Color color;
  final Color halo;

  @override
  void paint(Canvas canvas, Size size) {
    final (:row, :at) = edge;
    final along = row ? table.xs : table.ys;
    final v = (row ? table.ys : table.xs)[at];
    Offset point(double k) =>
        ((row ? Offset(k, v) : Offset(v, k)) - origin) * scale;
    // 밝은·어두운 칸 모두 보이게 선 양옆에 surface 1px.
    for (final (c, width) in [(halo, 4.0), (color, 2.0)]) {
      final paint = Paint()
        ..color = c
        ..strokeWidth = width;
      for (var k = 0; k < along.length - 1; k++) {
        if (table.insideMerged(row: row, at: at, k: k)) continue;
        canvas.drawLine(point(along[k]), point(along[k + 1]), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TableEdgePainter old) =>
      old.table != table || old.edge != edge || old.scale != scale;
}

/// 빈 글 상자 자리(편집 창에서만).
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    const dash = 5.0, gap = 4.0;
    void line(Offset a, Offset b) {
      final length = (b - a).distance;
      final dir = (b - a) / length;
      for (var d = 0.0; d < length; d += dash + gap) {
        canvas.drawLine(
          a + dir * d,
          a + dir * math.min(d + dash, length),
          paint,
        );
      }
    }

    final r = Offset.zero & size;
    line(r.topLeft, r.topRight);
    line(r.topRight, r.bottomRight);
    line(r.bottomRight, r.bottomLeft);
    line(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color;
}

/// 선 덮개의 누름 판정: 대각선(또는 가로·세로선)에서 화면 8px 안만 누른 것으로 본다.
/// [rising] = 왼쪽 아래 → 오른쪽 위 대각선(flipH 와 flipV 가 다를 때).
/// 특수 모양 덮개의 누름 판정: 요소 상자 안 또는 그린 모양 안(꼬리·생각 거품 포함). 그리지는 않는다.
class _GeomHitPainter extends CustomPainter {
  const _GeomHitPainter(this.box, this.paths);

  final Rect box;
  final List<Path> paths;

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool hitTest(Offset position) =>
      box.contains(position) || paths.any((p) => p.contains(position));

  @override
  bool shouldRepaint(_GeomHitPainter old) =>
      old.box != box || !listEquals(old.paths, paths);
}

class _LineHitPainter extends CustomPainter {
  const _LineHitPainter(this.rising, this.size);

  final bool rising;
  final Size size;

  /// 덮개는 짧은 쪽을 넓혀 둔 것이라 그 축은 가운데 줄로 본다.
  static (Offset, Offset) lineIn(Size size, bool rising) {
    if (size.height <= 16.5) {
      return (Offset(0, size.height / 2), Offset(size.width, size.height / 2));
    }
    if (size.width <= 16.5) {
      return (Offset(size.width / 2, 0), Offset(size.width / 2, size.height));
    }
    return rising
        ? (Offset(0, size.height), Offset(size.width, 0))
        : (Offset.zero, Offset(size.width, size.height));
  }

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool hitTest(Offset position) {
    final (a, b) = lineIn(size, rising);
    final ab = b - a;
    final len2 = ab.distanceSquared;
    final t = len2 == 0
        ? 0.0
        : (((position - a).dx * ab.dx + (position - a).dy * ab.dy) / len2)
              .clamp(0.0, 1.0);
    return (position - (a + ab * t)).distance <= 8;
  }

  @override
  bool shouldRepaint(_LineHitPainter old) =>
      old.rising != rising || old.size != size;
}

/// 고른·올린 선을 따라 옅은 띠.
class _LineHighlightPainter extends CustomPainter {
  const _LineHighlightPainter(this.rising, this.color);

  final bool rising;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final (a, b) = _LineHitPainter.lineIn(size, rising);
    canvas.drawLine(
      a,
      b,
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_LineHighlightPainter old) =>
      old.rising != rising || old.color != color;
}

/// 끌어서 그리는 동안 보이는 점선 상자(또는 선).
class _DrawPreviewPainter extends CustomPainter {
  const _DrawPreviewPainter(
    this.from,
    this.to,
    this.color, {
    required this.line,
    required this.square,
  });

  final Offset from;
  final Offset to;
  final Color color;
  final bool line;
  final bool square;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (line) {
      canvas.drawLine(from, to, paint);
      return;
    }
    var end = to;
    if (square) {
      final d = to - from;
      final side = math.max(d.dx.abs(), d.dy.abs());
      end = from + Offset(side * d.dx.sign, side * d.dy.sign);
    }
    final r = Rect.fromPoints(from, end);
    canvas.drawRect(r, Paint()..color = color.withValues(alpha: 0.08));
    canvas.drawRect(r, paint);
  }

  @override
  bool shouldRepaint(_DrawPreviewPainter old) =>
      old.from != from ||
      old.to != to ||
      old.color != color ||
      old.line != line ||
      old.square != square;
}
