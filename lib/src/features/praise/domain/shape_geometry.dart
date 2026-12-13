import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;

/// PowerPoint 도형 정의(앱이 직접 그린 프리셋 말풍선·구름·별 11종·자유 경로 custGeom)를 계산해 외곽선과 글 영역을 낸다.
///
/// 정의는 '수식(gd) → 경로(paths) + 글 영역(rect)'(ECMA-376 DrawingML). 프리셋은
/// `assets/shapes/preset_shapes.json`(`scripts/make_basic_shapes.py` 가 만듦), 자유 경로는 요소 JSON 에 그대로 든다.
/// 기획 `planning/ppt-element-import/`.

/// 경로 하나의 채우기 방식. lighten·darken 은 입체 도형의 명암 면이다.
enum ShapeFillMode { norm, none, lighten, lightenLess, darken, darkenLess }

/// 경로 하나: 자기 좌표계 [w]·[h](0 = 도형 크기), 명령 목록.
class ShapePathDef {
  const ShapePathDef({
    required this.w,
    required this.h,
    required this.fill,
    required this.stroke,
    required this.cmds,
  });

  final double w;
  final double h;
  final ShapeFillMode fill;
  final bool stroke;

  /// `["M", x, y]`·`["L", x, y]`·`["A", wR, hR, stAng, swAng]`·`["Q", …4]`·`["C", …6]`·`["Z"]`. 값은 숫자 글자나 수식 이름.
  final List<List<String>> cmds;
}

/// 도형 정의 하나(프리셋이든 자유 경로든 같은 모양).
class ShapeGeometryDef {
  const ShapeGeometryDef({
    required this.av,
    required this.gd,
    required this.rect,
    required this.paths,
  });

  /// 조절값 기본 수식 (이름, 수식).
  final List<(String, String)> av;
  final List<(String, String)> gd;

  /// 글 영역 l·t·r·b(수식 이름이나 숫자).
  final List<String> rect;
  final List<ShapePathDef> paths;

  /// JSON(`drawing_geometry.py` `custom_geometry` 모양) → 정의. 틀리면 null.
  static ShapeGeometryDef? fromJson(Object? raw) {
    if (raw is! Map) return null;
    List<(String, String)>? pairs(Object? v) {
      if (v == null) return const [];
      if (v is! List) return null;
      final out = <(String, String)>[];
      for (final p in v) {
        if (p is! List || p.length != 2 || p[0] is! String || p[1] is! String) {
          return null;
        }
        out.add((p[0] as String, p[1] as String));
      }
      return out;
    }

    final av = pairs(raw['av']);
    final gd = pairs(raw['gd']);
    final rect = raw['rect'];
    final paths = raw['paths'];
    if (av == null || gd == null || paths is! List || paths.isEmpty) {
      return null;
    }
    final parsed = <ShapePathDef>[];
    for (final p in paths) {
      if (p is! Map || p['cmds'] is! List) return null;
      final cmds = <List<String>>[];
      for (final c in p['cmds'] as List) {
        if (c is! List || c.isEmpty || c.any((v) => v is! String)) return null;
        final want = switch (c[0]) {
          'M' || 'L' => 3,
          'A' || 'Q' => 5,
          'C' => 7,
          'Z' => 1,
          _ => -1,
        };
        if (want != c.length) return null;
        cmds.add(c.cast<String>());
      }
      double size(Object? v) => v is num && v.isFinite && v > 0 ? v.toDouble() : 0;
      parsed.add(
        ShapePathDef(
          w: size(p['w']),
          h: size(p['h']),
          fill:
              ShapeFillMode.values.where((m) => m.name == p['fill']).firstOrNull ??
              ShapeFillMode.norm,
          stroke: p['stroke'] != false,
          cmds: cmds,
        ),
      );
    }
    return ShapeGeometryDef(
      av: av,
      gd: gd,
      rect: rect is List && rect.length == 4 && rect.every((v) => v is String)
          ? rect.cast<String>()
          : const ['l', 't', 'r', 'b'],
      paths: parsed,
    );
  }
}

/// 프리셋 정의 모음. 그리기 전에 [ensureLoaded] 를 한 번 부른다(앱 시작·굽기 전).
class PresetShapes {
  PresetShapes._();

  static const String assetPath = 'assets/shapes/preset_shapes.json';

  static Map<String, Object?>? _raw;
  static final Map<String, ShapeGeometryDef?> _defs = {};
  static Future<void>? _loading;

  static bool get isLoaded => _raw != null;

  /// 에셋을 읽어 둔다(여러 번 불러도 한 번만). 못 읽으면 빈 모음 — 특수 도형은 상자만 보인다.
  static Future<void> ensureLoaded() async {
    if (isLoaded) return;
    await (_loading ??= _load());
  }

  static Future<void> _load() async {
    try {
      loadFromString(await rootBundle.loadString(assetPath));
    } catch (_) {
      _raw = const {};
    }
  }

  /// 테스트·도구용: JSON 글로 채운다.
  static void loadFromString(String json) {
    final decoded = jsonDecode(json);
    _raw = decoded is Map ? decoded.cast<String, Object?>() : const {};
    _defs.clear();
  }

  static Iterable<String> get names => _raw?.keys ?? const [];

  static bool contains(String name) => _raw?.containsKey(name) ?? false;

  /// 이름의 정의(없거나 틀리면 null).
  static ShapeGeometryDef? preset(String name) => _defs.putIfAbsent(
    name,
    () => ShapeGeometryDef.fromJson(_raw?[name]),
  );
}

/// 계산 결과: [size] 좌표의 경로들과 글 영역.
class ShapeOutline {
  const ShapeOutline({required this.paths, required this.textRect});

  final List<ShapeOutlinePath> paths;

  /// 글을 놓을 자리(도형 상자 좌표, 상자 밖일 수도 있다).
  final Rect textRect;
}

class ShapeOutlinePath {
  const ShapeOutlinePath(this.path, this.fill, this.stroke);

  final Path path;
  final ShapeFillMode fill;
  final bool stroke;
}

/// 각도 단위: 60000 = 1°.
const double _angleUnit = 60000;

/// [def] 를 [size] 상자로 계산한다. [adj] = 원본이 바꾼 조절값(이름 → 값, 없으면 정의 기본값).
/// [flipH]·[flipV] 는 경로와 글 영역 자리를 뒤집는다(글자는 안 뒤집는다 — PowerPoint 와 같다).
/// 같은 입력은 캐시에서 같은 결과를 돌려준다. 수식이 틀리면 null.
ShapeOutline? evaluateShape(
  ShapeGeometryDef def,
  Size size, {
  Map<String, double> adj = const {},
  bool flipH = false,
  bool flipV = false,
}) {
  final key = (
    def,
    size.width,
    size.height,
    _adjKey(adj),
    flipH,
    flipV,
  );
  if (_cache.containsKey(key)) {
    // 맨 뒤로 옮겨 최근에 쓴 것으로 둔다.
    final cached = _cache.remove(key);
    _cache[key] = cached;
    return cached;
  }
  ShapeOutline? result;
  try {
    result = _evaluate(def, size, adj, flipH, flipV);
  } catch (_) {
    result = null;
  }
  _cache[key] = result;
  if (_cache.length > 256) _cache.remove(_cache.keys.first);
  return result;
}

String _adjKey(Map<String, double> adj) =>
    (adj.keys.toList()..sort()).map((k) => '$k=${adj[k]}').join(',');

final LinkedHashMap<Object, ShapeOutline?> _cache = LinkedHashMap();

ShapeOutline _evaluate(
  ShapeGeometryDef def,
  Size size,
  Map<String, double> adj,
  bool flipH,
  bool flipV,
) {
  final w = size.width, h = size.height;
  final ss = math.min(w, h), ls = math.max(w, h);
  final v = <String, double>{
    'w': w,
    'h': h,
    'l': 0,
    't': 0,
    'r': w,
    'b': h,
    'hc': w / 2,
    'vc': h / 2,
    'ss': ss,
    'ls': ls,
    'cd2': 10800000,
    'cd4': 5400000,
    'cd8': 2700000,
    '3cd4': 16200000,
    '3cd8': 8100000,
    '5cd8': 13500000,
    '7cd8': 18900000,
    for (final n in const [2, 3, 4, 5, 6, 8, 10, 12, 16, 32]) ...{
      'wd$n': w / n,
      'hd$n': h / n,
      'ssd$n': ss / n,
    },
  };
  double val(String s) =>
      double.tryParse(s) ?? v[s] ?? (throw FormatException('모르는 이름 $s'));
  double rad(double a) => a / _angleUnit * math.pi / 180;
  double angle(double r) => r * 180 / math.pi * _angleUnit;

  void run(String name, String fmla) {
    final parts = fmla.trim().split(RegExp(r'\s+'));
    final a = [for (final p in parts.skip(1)) val(p)];
    v[name] = switch (parts.first) {
      'val' => a[0],
      '*/' => a[0] * a[1] / a[2],
      '+-' => a[0] + a[1] - a[2],
      '+/' => (a[0] + a[1]) / a[2],
      '?:' => a[0] > 0 ? a[1] : a[2],
      'abs' => a[0].abs(),
      'at2' => angle(math.atan2(a[1], a[0])),
      'cat2' => a[0] * math.cos(math.atan2(a[2], a[1])),
      'sat2' => a[0] * math.sin(math.atan2(a[2], a[1])),
      'cos' => a[0] * math.cos(rad(a[1])),
      'sin' => a[0] * math.sin(rad(a[1])),
      'tan' => a[0] * math.tan(rad(a[1])),
      'max' => math.max(a[0], a[1]),
      'min' => math.min(a[0], a[1]),
      'mod' => math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]),
      'pin' => a[1] < a[0] ? a[0] : (a[1] > a[2] ? a[2] : a[1]),
      'sqrt' => math.sqrt(a[0]),
      final op => throw FormatException('모르는 연산 $op'),
    };
  }

  for (final (name, fmla) in def.av) {
    final given = adj[name];
    if (given != null) {
      v[name] = given;
    } else {
      run(name, fmla);
    }
  }
  for (final (name, fmla) in def.gd) {
    run(name, fmla);
  }

  // 뒤집기: 상자 안에서 거울상.
  Offset place(double x, double y) =>
      Offset(flipH ? w - x : x, flipV ? h - y : y);

  final out = <ShapeOutlinePath>[];
  for (final p in def.paths) {
    final sx = p.w > 0 ? w / p.w : 1.0;
    final sy = p.h > 0 ? h / p.h : 1.0;
    final path = Path();
    var cur = Offset.zero; // 경로 자기 좌표(늘이기 전)
    var start = Offset.zero;
    Offset pt(String x, String y) => Offset(val(x), val(y));
    Offset scaled(Offset o) => place(o.dx * sx, o.dy * sy);
    for (final c in p.cmds) {
      switch (c[0]) {
        case 'M':
          cur = start = pt(c[1], c[2]);
          final s = scaled(cur);
          path.moveTo(s.dx, s.dy);
        case 'L':
          cur = pt(c[1], c[2]);
          final s = scaled(cur);
          path.lineTo(s.dx, s.dy);
        case 'Q':
          final a = scaled(pt(c[1], c[2]));
          cur = pt(c[3], c[4]);
          final b = scaled(cur);
          path.quadraticBezierTo(a.dx, a.dy, b.dx, b.dy);
        case 'C':
          final a = scaled(pt(c[1], c[2]));
          final b = scaled(pt(c[3], c[4]));
          cur = pt(c[5], c[6]);
          final d = scaled(cur);
          path.cubicTo(a.dx, a.dy, b.dx, b.dy, d.dx, d.dy);
        case 'A':
          // 각도는 '보이는 각도'(경로 자기 좌표에서) → 타원 매개변수 각으로 바꾼 뒤 점을 찍는다.
          // 늘인 뒤 각을 바꾸면 늘인 타원(구름·타원 말풍선)이 어긋난다.
          final wr = val(c[1]), hr = val(c[2]);
          final st = val(c[3]) / _angleUnit, sw = val(c[4]) / _angleUnit;
          double par(double deg) {
            final t = deg * math.pi / 180;
            return math.atan2(wr * math.sin(t), hr * math.cos(t));
          }

          final t0 = par(st);
          final center = cur - Offset(wr * math.cos(t0), hr * math.sin(t0));
          final steps = math.max(4, (sw.abs() / 6).ceil());
          // 매개변수 각은 [par] 가 -π~π 로 접으므로 앞 점과 이어지게 2π 를 더하거나 뺀다.
          var last = t0;
          for (var i = 1; i <= steps; i++) {
            var t = par(st + sw * i / steps);
            while (sw >= 0 && t < last - 1e-9) {
              t += 2 * math.pi;
            }
            while (sw < 0 && t > last + 1e-9) {
              t -= 2 * math.pi;
            }
            last = t;
            cur = center + Offset(wr * math.cos(t), hr * math.sin(t));
            final s = scaled(cur);
            path.lineTo(s.dx, s.dy);
          }
        case 'Z':
          path.close();
          cur = start;
      }
    }
    out.add(ShapeOutlinePath(path, p.fill, p.stroke));
  }

  final r = def.rect;
  final a = place(val(r[0]), val(r[1]));
  final b = place(val(r[2]), val(r[3]));
  return ShapeOutline(paths: out, textRect: Rect.fromPoints(a, b));
}
