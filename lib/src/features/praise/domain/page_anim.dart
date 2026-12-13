import 'dart:convert';
import 'dart:math';

import 'package:flutter/painting.dart';

import 'page_element.dart';

/// 편집 창 효과 목록(이름 → fx). 나타날 때·사라질 때 같은 목록이고 발표 창이 사라질 때는 거꾸로 재생한다.
const Map<String, List<Map<String, Object>>> pageEffectPresets = {
  '밝기 변화': [
    {'t': 'fade'},
  ],
  '닦아내기 (위에서)': [
    {'t': 'clip', 'shape': 'wipe', 'dir': 'down'},
  ],
  '닦아내기 (아래에서)': [
    {'t': 'clip', 'shape': 'wipe', 'dir': 'up'},
  ],
  '닦아내기 (왼쪽에서)': [
    {'t': 'clip', 'shape': 'wipe', 'dir': 'right'},
  ],
  '닦아내기 (오른쪽에서)': [
    {'t': 'clip', 'shape': 'wipe', 'dir': 'left'},
  ],
  '나누기 (세로)': [
    {'t': 'clip', 'shape': 'barn', 'dir': 'outVertical'},
  ],
  '나누기 (가로)': [
    {'t': 'clip', 'shape': 'barn', 'dir': 'outHorizontal'},
  ],
  '상자': [
    {'t': 'clip', 'shape': 'box', 'dir': 'out'},
  ],
  '원': [
    {'t': 'clip', 'shape': 'circle', 'dir': 'out'},
  ],
  '다이아몬드': [
    {'t': 'clip', 'shape': 'diamond', 'dir': 'out'},
  ],
  '확대': [
    {'t': 'fade'},
    {
      't': 'scale',
      'off': [0.0, 0.0],
    },
  ],
  '떠오르기': [
    {'t': 'fade'},
    {
      't': 'move',
      'off': [0.0, 0.1],
    },
  ],
  '날아오기 (아래에서)': [
    {
      't': 'move',
      'off': [0.0, 1.0],
    },
  ],
  '날아오기 (위에서)': [
    {
      't': 'move',
      'off': [0.0, -1.0],
    },
  ],
  '날아오기 (왼쪽에서)': [
    {
      't': 'move',
      'off': [-1.0, 0.0],
    },
  ],
  '날아오기 (오른쪽에서)': [
    {
      't': 'move',
      'off': [1.0, 0.0],
    },
  ],
};

/// [anim] 의 fx 가 [pageEffectPresets] 중 하나와 같으면 그 이름, 아니면 null(가져온 효과).
String? pageEffectName(PageAnim anim) {
  final fx = jsonEncode(anim.fx);
  for (final MapEntry(:key, :value) in pageEffectPresets.entries) {
    if (jsonEncode(value) == fx) return key;
  }
  return null;
}

/// 넘어가는 순간 바탕 위에 겹침 순서대로 그리는 층 하나: 움직이는 요소 하나([anim] 있음) 또는
/// 그 사이에 끼인 안 움직이는 요소 묶음([anim] null — 움직이는 요소보다 위에 있던 것을 겹침 순서대로 덮으려고).
class PageAnimLayer {
  const PageAnimLayer(this.elements, this.anim, {this.out = false});

  final List<PageElement> elements;
  final PageAnim? anim;

  /// true = 사라지는 효과([PageElement.animOut]).
  final bool out;

  PageElement get element => elements.first;
}

/// 편집 페이지가 단계 [level]([pageStepLevels] 값)로 넘어가는 순간의 그림 나누기 — 기획 `planning/ppt-animation/plan.md` 4절.
/// base = 처음 움직이는 요소보다 아래의 안 움직이는 요소, layers = 그 위를 겹침 순서대로(움직이는 요소 하나씩, 사이의 안 움직이는 것은 묶어서).
/// 효과가 하나도 없으면 null. 효과 없이 사라지는 요소는 바로 빠지고, 효과 없이 나타나는 요소는 바로 보인다.
({List<PageElement> base, List<PageAnimLayer> layers})? pageAnimTransition(
  List<PageElement> elements,
  int level,
) {
  final base = <PageElement>[], layers = <PageAnimLayer>[];
  var still = <PageElement>[];
  void flush() {
    if (still.isEmpty) return;
    layers.add(PageAnimLayer(still, null));
    still = [];
  }

  for (final e in elements) {
    final PageAnimLayer? moving = e.appear == level && e.animIn != null
        ? PageAnimLayer([e], e.animIn!)
        : level > 0 && e.disappear == level && e.animOut != null
        ? PageAnimLayer([e], e.animOut!, out: true)
        : null;
    if (moving != null) {
      flush();
      layers.add(moving);
    } else if (e.visibleAt(level)) {
      (layers.isEmpty ? base : still).add(e);
    }
  }
  if (layers.isEmpty) return null;
  flush();
  return (base: base, layers: layers);
}

/// 발표 창에 보낼 `anim` 칸. 층 PNG 는 슬라이드 전체 크기(투명), rect = 움직이는 요소 바깥 상자(효과 기준).
/// 안 움직이는 층은 `in`·`out` 이 없다(그대로 그린다).
Map<String, dynamic> pageAnimJson(
  String basePath,
  List<PageAnimLayer> layers,
  List<String> layerPaths,
) => {
  'base': basePath,
  'layers': [
    for (var i = 0; i < layers.length; i++)
      {
        'path': layerPaths[i],
        'rect': () {
          if (layers[i].anim == null) return [0.0, 0.0, 1.0, 1.0];
          final b = layers[i].element.bounds;
          return [b.left, b.top, b.width, b.height];
        }(),
        if (layers[i].anim case final anim?)
          layers[i].out ? 'out' : 'in': anim.json,
      },
  ],
};

/// 단계 [level] 에서 [elements] 의 효과(나타남·사라짐)가 다 끝나는 시각(ms) — '이전 효과 다음에'.
int pageEffectsEnd(Iterable<PageElement> elements, int level) => elements.fold(
  0,
  (end, e) => max(
    end,
    max(
      e.appear == level ? e.animIn?.end ?? 0 : 0,
      level > 0 && e.disappear == level ? e.animOut?.end ?? 0 : 0,
    ),
  ),
);

/// 진행 [q](0 = 안 보임, 1 = 다 보임)에서 요소 상자 [r] 안 보이는 몫(`clip` fx). 모르는 모양 = null(밝기 변화로).
/// 발표 창 두 곳(macOS `__clip`, Windows `AnimClip`)과 같은 규칙.
Path? pageAnimClip(String? shape, String? dir, Rect r, double q) {
  final path = Path()..fillType = PathFillType.evenOdd;
  final c = r.center;
  Rect around(double kw, double kh) =>
      Rect.fromCenter(center: c, width: r.width * kw, height: r.height * kh);
  switch (shape) {
    case 'wipe':
      return path..addRect(switch (dir) {
        'up' => Rect.fromLTRB(
          r.left,
          r.bottom - r.height * q,
          r.right,
          r.bottom,
        ),
        'left' => Rect.fromLTRB(
          r.right - r.width * q,
          r.top,
          r.right,
          r.bottom,
        ),
        'right' => Rect.fromLTWH(r.left, r.top, r.width * q, r.height),
        _ => Rect.fromLTWH(r.left, r.top, r.width, r.height * q),
      });
    case 'barn':
      final vert = dir?.contains('Vertical') ?? false;
      if (dir?.startsWith('in') ?? false) {
        return path
          ..addRect(r)
          ..addRect(vert ? around(1 - q, 1.02) : around(1.02, 1 - q));
      }
      return path..addRect(vert ? around(q, 1) : around(1, q));
    case 'box':
      if (dir == 'in') {
        return path
          ..addRect(r)
          ..addRect(around(1 - q, 1 - q));
      }
      return path..addRect(around(q, q));
    case 'diamond' || 'circle':
      final k = dir == 'in' ? 1 - q : q;
      if (dir == 'in') path.addRect(r);
      if (shape == 'circle')
        return path..addOval(around(1.4144 * k, 1.4144 * k));
      return path..addPolygon([
        Offset(c.dx, c.dy - r.height * k),
        Offset(c.dx + r.width * k, c.dy),
        Offset(c.dx, c.dy + r.height * k),
        Offset(c.dx - r.width * k, c.dy),
      ], true);
  }
  return null;
}
