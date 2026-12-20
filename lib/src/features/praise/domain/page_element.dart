import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'export_style.dart';
import 'shape_geometry.dart';

/// 글의 세로 맞춤(상자 안 위·가운데·아래). JSON 은 이름 그대로.
enum PageVAlign { top, middle, bottom }

/// PPT 에서 가져온 특수 모양(말풍선·구름·별 등 프리셋, 또는 자유 경로 custGeom). JSON `geom` 칸.
///
/// 읽은 JSON 을 [raw] 그대로 들고 있다가 되돌려 쓴다 — 이 판이 모르는 프리셋 이름(새 판·새 정의)도 지워지지 않는다.
/// 모양 계산은 [def] → `evaluateShape`(shape_geometry.dart). 기획 `planning/ppt-element-import/`.
@immutable
class PageGeometry {
  const PageGeometry._(this.raw, this.adj, this._custom);

  /// `{"preset": 이름, "adj": {이름: 값}}` 또는 `{"custom": 정의 JSON}`.
  final Map<String, dynamic> raw;

  /// 원본이 바꾼 조절값(나머지는 정의 기본값).
  final Map<String, double> adj;
  final ShapeGeometryDef? _custom;

  String? get preset =>
      raw['preset'] is String ? raw['preset'] as String : null;

  /// 계산할 정의(프리셋이 아직 안 읽혔거나 모르는 이름이면 null — 그때는 모양을 안 그린다).
  ShapeGeometryDef? get def =>
      _custom ?? (preset == null ? null : PresetShapes.preset(preset!));

  /// 편집 창에 보일 이름.
  String get label =>
      _custom != null ? '자유형 도형' : (presetLabels[preset] ?? '특수 도형');

  static const presetLabels = {
    'wedgeRectCallout': '사각형 말풍선',
    'wedgeRoundRectCallout': '둥근 사각형 말풍선',
    'wedgeEllipseCallout': '타원 말풍선',
    'cloudCallout': '구름 말풍선',
    'cloud': '구름',
    'star4': '별 4각',
    'star5': '별 5각',
    'star6': '별 6각',
    'star8': '별 8각',
    'star10': '별 10각',
    'star12': '별 12각',
    'star16': '별 16각',
    'star24': '별 24각',
    'star32': '별 32각',
    'triangle': '삼각형',
    'rtTriangle': '직각 삼각형',
    'diamond': '마름모',
    'pentagon': '오각형',
    'hexagon': '육각형',
    'octagon': '팔각형',
    'heart': '하트',
    'rightArrow': '오른쪽 화살표',
    'leftArrow': '왼쪽 화살표',
    'upArrow': '위쪽 화살표',
    'downArrow': '아래쪽 화살표',
    'chevron': '갈매기형',
    'homePlate': '오각형 화살표',
    'flowChartProcess': '순서도 처리',
    'flowChartAlternateProcess': '순서도 대체 처리',
    'flowChartDecision': '순서도 판단',
    'flowChartTerminator': '순서도 단말',
    'flowChartDocument': '순서도 문서',
    'flowChartPredefinedProcess': '순서도 정의된 처리',
    'flowChartConnector': '순서도 연결자',
    'flowChartInputOutput': '순서도 데이터',
    'flowChartManualInput': '순서도 수동 입력',
    'flowChartPreparation': '순서도 준비',
    'parallelogram': '평행 사변형',
    'trapezoid': '사다리꼴',
    'plus': '십자형',
    'frame': '액자',
    'cube': '정육면체',
    'lightningBolt': '번개',
    'leftRightArrow': '양방향 화살표',
    'upDownArrow': '위아래 화살표',
    'bentConnector2': '꺾인 연결선',
    'bentConnector3': '꺾인 연결선',
    'bentConnector4': '꺾인 연결선',
    'bentConnector5': '꺾인 연결선',
    'curvedConnector2': '곡선 연결선',
    'curvedConnector3': '곡선 연결선',
    'curvedConnector4': '곡선 연결선',
    'curvedConnector5': '곡선 연결선',
    'snip1Rect': '모서리 잘린 사각형',
    'round1Rect': '한쪽 둥근 사각형',
    'round2SameRect': '위쪽 둥근 사각형',
    'plaque': '명판',
    'can': '원통',
    'donut': '도넛',
    'sun': '해',
    'moon': '달',
  };

  /// 노란 조절 손잡이(프리셋 정의 또는 자유 경로의 `ah`, 모르는 프리셋은 없음).
  List<ShapeHandleDef> get handles => def?.handles ?? const [];

  /// [changed] 조절값을 합친 새 모양(나머지 키·모르는 키는 그대로). 정수면 정수로 쓴다.
  PageGeometry withAdj(Map<String, double> changed) {
    if (changed.isEmpty) return this;
    final nextAdj = {...adj, ...changed};
    final rawAdj = raw['adj'] is Map
        ? (raw['adj'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    final next = {
      ...raw,
      'adj': {
        ...rawAdj,
        for (final MapEntry(:key, :value) in changed.entries)
          key: value == value.roundToDouble() ? value.round() : value,
      },
    };
    return PageGeometry._(next, nextAdj, _custom);
  }

  /// `geom` JSON → 모양. 프리셋 이름도 자유 경로도 없거나 자유 경로가 틀리면 null.
  static PageGeometry? fromJson(Object? json) {
    if (json is! Map) return null;
    final raw = json.cast<String, dynamic>();
    final adj = <String, double>{};
    final rawAdj = raw['adj'];
    if (rawAdj is Map) {
      for (final MapEntry(:key, :value) in rawAdj.entries) {
        if (key is String && value is num && value.isFinite) {
          adj[key] = value.toDouble();
        }
      }
    }
    if (raw['custom'] != null) {
      final def = ShapeGeometryDef.fromJson(raw['custom']);
      return def == null ? null : PageGeometry._(raw, adj, def);
    }
    final preset = raw['preset'];
    if (preset is! String || preset.isEmpty) return null;
    return PageGeometry._(raw, adj, null);
  }

  /// [size](px) 상자로 계산한 외곽선·글 영역(그릴 수 없으면 null).
  ShapeOutline? outline(Size size, {bool flipH = false, bool flipV = false}) {
    final d = def;
    if (d == null || size.isEmpty) return null;
    return evaluateShape(d, size, adj: adj, flipH: flipH, flipV: flipV);
  }

  @override
  bool operator ==(Object other) =>
      other is PageGeometry && jsonEncode(other.raw) == jsonEncode(raw);

  @override
  int get hashCode => jsonEncode(raw).hashCode;
}

/// 선·열린 경로 끝 모양. JSON `head_end`·`tail_end` = 이름(PowerPoint `a:headEnd type` 과 같은 이름).
enum PageLineEnd {
  none('없음'),
  triangle('삼각형'),
  stealth('뾰족한 화살촉'),
  arrow('열린 화살촉'),
  oval('원'),
  diamond('마름모');

  const PageLineEnd(this.label);

  final String label;

  static PageLineEnd parse(Object? v) =>
      values.where((e) => e.name == v).firstOrNull ?? none;
}

/// 점선 모양: PowerPoint `a:prstDash` 이름 → (켬, 끔, …) 선 두께의 배수. 기획 plan-phase3.md.
const Map<String, List<double>> pageDashPatterns = {
  'sysDot': [1, 1],
  'sysDash': [3, 1],
  'dash': [4, 3],
  'dashDot': [4, 3, 1, 3],
  'lgDash': [8, 3],
  'lgDashDot': [8, 3, 1, 3],
  'lgDashDotDot': [8, 3, 1, 3, 1, 3],
  'sysDashDot': [3, 1, 1, 1],
  'sysDashDotDot': [3, 1, 1, 1, 1, 1],
};

/// 리본 '선 모양' 메뉴 이름.
const Map<String, String> pageDashLabels = {
  'sysDot': '둥근 점선',
  'sysDash': '사각 점선',
  'dash': '파선',
  'dashDot': '긴 파선-점',
  'lgDash': '긴 파선',
  'lgDashDot': '긴 파선-점',
  'lgDashDotDot': '긴 파선-점-점',
  'sysDashDot': '파선-점',
  'sysDashDotDot': '파선-점-점',
};

/// 그라데이션 채우기. [stops] = (자리 0~1, 색 — 알파 포함), 자리 순.
/// 선형은 [angle](도, 0 = 왼쪽 → 오른쪽, 시계 방향), 원형은 가운데에서 바깥으로.
@immutable
class PageGradient {
  const PageGradient({
    required this.stops,
    this.radial = false,
    this.angle = 0,
  });

  final List<(double, Color)> stops;
  final bool radial;
  final double angle;

  /// 첫 색(옛 앱이 보는 `fill`).
  Color get firstColor => stops.first.$2;

  static PageGradient? fromJson(Object? raw) {
    if (raw is! Map || raw['stops'] is! List) return null;
    final stops = <(double, Color)>[];
    for (final s in raw['stops'] as List) {
      if (s is! List || s.length < 2 || s[0] is! num || s[1] is! String) {
        continue;
      }
      final color = tryParseHexColor(s[1] as String);
      if (color == null) continue;
      final pos = (s[0] as num).toDouble();
      final alpha = s.length > 2 && s[2] is num
          ? (s[2] as num).toDouble().clamp(0.0, 1.0)
          : 1.0;
      if (!pos.isFinite) continue;
      stops.add((pos.clamp(0.0, 1.0), color.withValues(alpha: alpha)));
    }
    if (stops.length < 2) return null;
    stops.sort((a, b) => a.$1.compareTo(b.$1));
    final angle = raw['angle'];
    return PageGradient(
      stops: List.unmodifiable(stops),
      radial: raw['type'] == 'radial',
      angle: angle is num && angle.isFinite ? angle.toDouble() % 360 : 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'type': radial ? 'radial' : 'linear',
    'angle': angle,
    'stops': [
      for (final (pos, color) in stops)
        [pos, colorToHex(color), double.parse(color.a.toStringAsFixed(3))],
    ],
  };

  @override
  bool operator ==(Object other) =>
      other is PageGradient &&
      jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// 바깥 그림자. [blur]·[distance] 는 540pt 기준 pt, [direction] 은 도(0 = 오른쪽, 시계 방향).
@immutable
class PageShadow {
  const PageShadow({
    this.color = const Color(0x66000000),
    this.blur = 4,
    this.distance = 3,
    this.direction = 45,
  });

  /// 알파 포함.
  final Color color;
  final double blur;
  final double distance;
  final double direction;

  static PageShadow? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final color = tryParseHexColor(
      raw['color'] is String ? raw['color'] as String : null,
    );
    if (color == null) return null;
    double n(Object? v, double fallback, double max) =>
        v is num && v.isFinite ? v.toDouble().clamp(0.0, max) : fallback;
    return PageShadow(
      color: color.withValues(alpha: n(raw['alpha'], 0.4, 1)),
      blur: n(raw['blur'], 4, 100),
      distance: n(raw['dist'], 3, 200),
      direction: raw['dir'] is num && (raw['dir'] as num).isFinite
          ? (raw['dir'] as num).toDouble() % 360
          : 45,
    );
  }

  Map<String, dynamic> toJson() => {
    'color': colorToHex(color),
    'alpha': double.parse(color.a.toStringAsFixed(3)),
    'blur': blur,
    'dist': distance,
    'dir': direction,
  };

  @override
  bool operator ==(Object other) =>
      other is PageShadow &&
      other.color == color &&
      other.blur == blur &&
      other.distance == distance &&
      other.direction == direction;

  @override
  int get hashCode => Object.hash(color, blur, distance, direction);
}

/// 도형 모양. [json] = JSON `shape` 값.
enum PageShapeKind {
  rect('rect', '사각형'),
  roundRect('round_rect', '둥근 사각형'),
  ellipse('ellipse', '타원'),
  line('line', '선'),
  arrow('arrow', '화살표');

  const PageShapeKind(this.json, this.label);

  final String json;
  final String label;

  /// 선·화살표: rect 의 대각선(방향은 flip), 글 없음, 높이·너비 0 허용.
  bool get isLine => this == line || this == arrow;
}

/// 슬라이드 편집 페이지에 올린 요소 하나(그림·글 상자·도형).
///
/// [rect] 는 슬라이드 비율(0~1, x·y·w·h). 목록에서 뒤 요소가 위에 그려진다.
/// 저장은 `SlideBackground.pageElements` → 배경 JSON `page_elements`.
@immutable
sealed class PageElement {
  const PageElement({
    required this.id,
    required this.rect,
    this.appear = 0,
    this.disappear = 0,
    this.rot = 0,
    this.animIn,
    this.animOut,
  }) : assert(disappear == 0 || disappear > appear);

  final String id;

  /// 돌리기 전 상자(회전은 [rot] 로 상자 가운데를 축으로, 화면 픽셀 공간에서).
  final Rect rect;

  /// 시계 방향 회전(도, 0 이상 360 미만). JSON `rot`, 0 이면 키 없음(옛 JSON 그대로). 선·화살표는 늘 0(두 끝점으로 둔다).
  final double rot;

  /// 회전까지 넣은 바깥 상자(슬라이드 비율). 회전은 16:9 화면 픽셀 공간에서 한다.
  Rect get bounds => rot == 0 ? rect : rotatedBounds(rect, rot);

  /// 슬라이드 비율 상자 [r] 을 가운데 축으로 [rot]도 돌린 바깥 상자.
  static Rect rotatedBounds(Rect r, double rot) {
    const aspect = 16 / 9;
    final a = rot * pi / 180;
    final c = cos(a).abs(), s = sin(a).abs();
    final w = r.width * aspect, h = r.height; // 높이 단위
    return Rect.fromCenter(
      center: r.center,
      width: (w * c + h * s) / aspect,
      height: w * s + h * c,
    );
  }

  /// [rot] 를 0 이상 360 미만으로(틀린 값은 0).
  static double normalizeRot(Object? v) {
    if (v is! num || !v.isFinite) return 0;
    final r = v.toDouble() % 360;
    return (r - r.roundToDouble()).abs() < 1e-9 ? r.roundToDouble() % 360 : r;
  }

  /// 몇 번째 클릭에 나타나는지(0 = 처음부터, 1..[maxAppear]). 편집 페이지는 단계마다 PNG 한 장을 굽는다
  /// ([pageSteps]). JSON `appear`, 0 이면 키를 안 쓴다(옛 페이지 JSON·굽기 캐시 키 그대로).
  final int appear;

  /// 몇 번째 클릭에 사라지는지(0 = 끝까지 보임, 아니면 [appear] 보다 크다, 상한 [maxAppear]).
  /// 단계 s 에서 보임 = `appear ≤ s` 이고 (`disappear` 가 0 이거나 `s < disappear`). JSON `disappear`, 0 이면 키 없음.
  final int disappear;

  static const int maxAppear = 30;

  /// 나타날 때 움직임([appear] 단계로 넘어가는 순간, [appear] 0 이면 페이지가 처음 보일 때). null = 바로 나타남.
  /// JSON `anim_in`. 굽기(PNG)는 효과를 모른다 — 발표 창만 재생한다(`page_anim.dart`).
  final PageAnim? animIn;

  /// 사라질 때 움직임([disappear] 단계로 넘어가는 순간). JSON `anim_out`.
  final PageAnim? animOut;

  /// 단계 [s] 에서 보이는지.
  bool visibleAt(int s) => appear <= s && (disappear == 0 || s < disappear);

  /// 가장 작은 너비·높이(슬라이드 비율).
  static const double minSize = 0.02;

  /// 가장 큰 너비·높이. 슬라이드보다 크게 키워 일부만 보이게 하는 것까지는 둔다.
  static const double maxSize = 2.0;

  /// 밖으로 끌어도 슬라이드 안에 남는 몫.
  static const double minVisible = 0.05;

  /// w·h 를 [minSize]~[maxSize] 로, 슬라이드 안에 [minVisible] 이상 남게 x·y 를 맞춘다.
  static Rect clampRect(Rect r) {
    double fin(double v, double fallback) => v.isFinite ? v : fallback;
    final w = fin(r.width, minSize).clamp(minSize, maxSize);
    final h = fin(r.height, minSize).clamp(minSize, maxSize);
    return Rect.fromLTWH(
      fin(r.left, 0).clamp(minVisible - w, 1 - minVisible),
      fin(r.top, 0).clamp(minVisible - h, 1 - minVisible),
      w,
      h,
    );
  }

  /// 선·화살표용: 너비·높이 0 을 허용하고 긴 쪽만 [minSize] 이상.
  static Rect clampFlatRect(Rect r) {
    double fin(double v) => v.isFinite ? v : 0;
    var w = fin(r.width).clamp(0.0, maxSize);
    var h = fin(r.height).clamp(0.0, maxSize);
    if (max(w, h) < minSize) {
      if (w >= h) {
        w = minSize;
      } else {
        h = minSize;
      }
    }
    return Rect.fromLTWH(
      fin(r.left).clamp(minVisible - w, 1 - minVisible),
      fin(r.top).clamp(minVisible - h, 1 - minVisible),
      w,
      h,
    );
  }

  /// 이 요소에 맞는 규칙으로 자리를 맞춘다(선·화살표만 [clampFlatRect]).
  Rect fitRect(Rect r) => clampRect(r);

  /// 새 요소 id(16자리 hex). 한 페이지 안에서만 겹치지 않으면 된다.
  static String newId() {
    final random = Random();
    return List.generate(
      16,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
  }

  PageElement copyWith({
    String? id,
    Rect? rect,
    int? appear,
    int? disappear,
    double? rot,
    PageAnim? animIn,
    PageAnim? animOut,
  });

  Map<String, dynamic> toJson();

  List<double> get _rectJson => [rect.left, rect.top, rect.width, rect.height];

  Map<String, dynamic> get _appearJson => {
    if (rot != 0) 'rot': rot,
    if (appear > 0) 'appear': appear,
    if (disappear > 0) 'disappear': disappear,
    if (animIn != null) 'anim_in': animIn!.json,
    if (animOut != null) 'anim_out': animOut!.json,
  };

  /// copyWith 의 효과 칸: null = 그대로, 빈 효과([PageAnim.none]) = 지움.
  static PageAnim? _anim(PageAnim? given, PageAnim? current) =>
      given == null ? current : (given.isEmpty ? null : given);

  /// 모양이 틀린 요소(종류·자리·경로가 없거나 숫자가 아님)는 null. 틀린 숫자는 범위 안으로, 모르는 `shape` 는 사각형.
  /// 이 판이 모르는 종류(`type` 이 글자)는 [PageUnknownElement] 로 그대로 보존한다.
  static PageElement? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'] is String && (raw['id'] as String).isNotEmpty
        ? raw['id'] as String
        : newId();
    final type = raw['type'];
    if (type is String &&
        type.isNotEmpty &&
        type != 'image' &&
        type != 'text' &&
        type != 'shape' &&
        type != 'geom') {
      // 새 판이 정한 rect 규칙을 모르니 rect 도 날 값 그대로 둔다.
      return PageUnknownElement(
        id: id,
        rect: _parseRect(raw['rect']) ?? Rect.zero,
        raw: {...raw.cast<String, dynamic>(), 'id': id},
      );
    }
    // 특수 모양(`geom`)은 정의가 깨졌으면 모르는 요소로 보존한다.
    final geometry = type == 'geom' ? PageGeometry.fromJson(raw['geom']) : null;
    if (type == 'geom' && geometry == null) {
      return PageUnknownElement(
        id: id,
        rect: _parseRect(raw['rect']) ?? Rect.zero,
        raw: {...raw.cast<String, dynamic>(), 'id': id},
      );
    }
    final kind = type == 'geom'
        ? PageShapeKind.rect
        : type == 'shape'
        ? PageShapeKind.values
                  .where((k) => k.json == raw['shape'])
                  .firstOrNull ??
              PageShapeKind.rect
        : null;
    final rect = _parseRect(raw['rect'], flat: kind?.isLine ?? false);
    if (rect == null) return null;
    int step(Object? v) =>
        v is num && v.isFinite ? v.toInt().clamp(0, maxAppear) : 0;
    final appear = step(raw['appear']);
    final gone = step(raw['disappear']);
    final disappear = gone > appear ? gone : 0;
    final rot = kind?.isLine ?? false ? 0.0 : normalizeRot(raw['rot']);
    final animIn = PageAnim.fromJson(raw['anim_in']);
    final animOut = PageAnim.fromJson(raw['anim_out']);
    if (type == 'image') {
      final path = raw['path'];
      if (path is! String || path.isEmpty) return null;
      return PageImageElement(
        id: id,
        rect: rect,
        path: path,
        appear: appear,
        disappear: disappear,
        rot: rot,
        animIn: animIn,
        animOut: animOut,
      );
    }
    if (type != 'text' && kind == null) return null;
    double num01(Object? v, double fallback, double max) =>
        v is num && v.isFinite ? v.toDouble().clamp(0.0, max) : fallback;
    final size = raw['font_size'];
    final family = raw['font_family'];
    final text = PageTextElement(
      id: id,
      rect: rect,
      appear: appear,
      disappear: disappear,
      rot: rot,
      animIn: animIn,
      animOut: animOut,
      text: raw['text'] is String ? raw['text'] as String : '',
      fontSize: size is num && size.isFinite && size > 0
          ? size.toDouble().clamp(
              PageTextElement.minFontSize,
              PageTextElement.maxFontSize,
            )
          : PageTextElement.defaultFontSize,
      color:
          tryParseHexColor(
            raw['color'] is String ? raw['color'] as String : null,
          ) ??
          (kind == null ? Colors.white : Colors.black),
      bold: raw['bold'] == true,
      align: switch (raw['align']) {
        'left' => TextAlign.left,
        'right' => TextAlign.right,
        _ => TextAlign.center,
      },
      fontFamily: family is String && family.isNotEmpty
          ? family
          : PageTextElement.defaultFontFamily,
      rich: raw['rich'] is String && (raw['rich'] as String).isNotEmpty
          ? raw['rich'] as String
          : null,
      valign:
          PageVAlign.values.where((v) => v.name == raw['valign']).firstOrNull ??
          (kind == null ? PageVAlign.top : PageVAlign.middle),
    );
    if (kind == null) return text;
    // 키가 없거나 틀린 색 = 기본값, 명시한 null = 없음.
    Color? color(String key, Color? fallback) => !raw.containsKey(key)
        ? fallback
        : raw[key] == null
        ? null
        : tryParseHexColor(raw[key] is String ? raw[key] as String : null) ??
              fallback;
    return PageShapeElement.withText(
      text,
      kind: kind,
      fill: color('fill', Colors.white),
      fillAlpha: num01(raw['fill_alpha'], 1, 1),
      stroke: color('stroke', null),
      strokeWidth: num01(
        raw['stroke_width'],
        PageShapeElement.defaultStrokeWidth,
        PageShapeElement.maxStrokeWidth,
      ),
      radius: num01(raw['radius'], PageShapeElement.defaultRadius, 0.5),
      flipH: raw['flip_h'] == true,
      flipV: raw['flip_v'] == true,
      geometry: geometry,
      gradient: PageGradient.fromJson(raw['fill_grad']),
      dash: pageDashPatterns.containsKey(raw['dash'])
          ? raw['dash'] as String
          : null,
      shadow: PageShadow.fromJson(raw['shadow']),
      headEnd: PageLineEnd.parse(raw['head_end']),
      tailEnd: PageLineEnd.parse(raw['tail_end']),
    );
  }

  /// 목록에서 틀린 요소만 버린다. 목록이 아니면 빈 목록.
  static List<PageElement> listFromJson(Object? raw) => [
    if (raw is List)
      for (final e in raw) ?fromJson(e),
  ];

  /// [flat] = 선·화살표(너비·높이 0 허용, 음수·둘 다 0 은 틀림).
  static Rect? _parseRect(Object? raw, {bool flat = false}) {
    if (raw is! List || raw.length != 4) return null;
    final v = <double>[];
    for (final n in raw) {
      if (n is! num || !n.isFinite) return null;
      v.add(n.toDouble());
    }
    final r = Rect.fromLTWH(v[0], v[1], v[2], v[3]);
    if (flat) {
      if (v[2] < 0 || v[3] < 0 || v[2] + v[3] <= 0) return null;
      return clampFlatRect(r);
    }
    if (v[2] <= 0 || v[3] <= 0) return null;
    return clampRect(r);
  }
}

/// 그림 요소. [path] 는 `page_images/` 에 복사해 둔 원본. 상자를 꽉 채워 그린다(비율은 편집 창이 지킨다).
final class PageImageElement extends PageElement {
  const PageImageElement({
    required super.id,
    required super.rect,
    required this.path,
    super.appear,
    super.disappear,
    super.rot,
    super.animIn,
    super.animOut,
  });

  final String path;

  @override
  PageImageElement copyWith({
    String? id,
    Rect? rect,
    String? path,
    int? appear,
    int? disappear,
    double? rot,
    PageAnim? animIn,
    PageAnim? animOut,
  }) => PageImageElement(
    id: id ?? this.id,
    rect: rect ?? this.rect,
    path: path ?? this.path,
    appear: appear ?? this.appear,
    disappear: disappear ?? this.disappear,
    rot: rot ?? this.rot,
    animIn: PageElement._anim(animIn, this.animIn),
    animOut: PageElement._anim(animOut, this.animOut),
  );

  @override
  Map<String, dynamic> toJson() => {
    'type': 'image',
    'id': id,
    'rect': _rectJson,
    'path': path,
    ..._appearJson,
  };

  @override
  bool operator ==(Object other) =>
      other is PageImageElement &&
      other.id == id &&
      other.rect == rect &&
      other.path == path &&
      other.appear == appear &&
      other.disappear == disappear &&
      other.rot == rot &&
      other.animIn == animIn &&
      other.animOut == animOut;

  @override
  int get hashCode =>
      Object.hash(id, rect, path, appear, disappear, rot, animIn, animOut);
}

/// 글 상자. 글은 상자 너비에서 줄을 바꾸고 [valign] 대로 놓인다(넘치면 위아래로 삐져나온다).
/// 도형([PageShapeElement])이 이 글 칸을 물려받아 편집기·리본·굽기·넘침 측정을 같이 쓴다.
base class PageTextElement extends PageElement {
  const PageTextElement({
    required super.id,
    required super.rect,
    this.text = '',
    this.fontSize = defaultFontSize,
    this.color = Colors.white,
    this.bold = false,
    this.align = TextAlign.center,
    this.fontFamily = defaultFontFamily,
    this.rich,
    this.valign = PageVAlign.top,
    super.appear,
    super.disappear,
    super.rot,
    super.animIn,
    super.animOut,
  });

  /// 글 전체(서식 뺀 평문). 비었는지·넘침·페이지 이름은 이걸로 본다.
  final String text;

  /// 부분 서식이 든 글: flutter_quill Delta ops 의 JSON 문자열(null = 서식 없는 평문).
  /// 렌더는 `PageTextBlock`(page_rich_text.dart). [text] 는 늘 이 글의 평문과 같게 둔다.
  final String? rich;

  /// 슬라이드 높이 540pt 기준(1920x1080 에서는 ×2 px).
  final double fontSize;
  final Color color;
  final bool bold;

  /// left·center·right 만.
  final TextAlign align;
  final String fontFamily;

  /// 세로 맞춤. 글 상자 기본 top(키 없는 옛 페이지 그대로), 도형 기본 middle.
  final PageVAlign valign;

  /// 안에 글을 쓸 수 있는지(선·화살표만 아님).
  bool get holdsText => true;

  static const double defaultFontSize = 40;
  static const double minFontSize = 8;
  static const double maxFontSize = 300;
  static const String defaultFontFamily = 'Pretendard';

  @override
  PageTextElement copyWith({
    String? id,
    Rect? rect,
    String? text,
    double? fontSize,
    Color? color,
    bool? bold,
    TextAlign? align,
    String? fontFamily,
    Object? rich = _keep,
    PageVAlign? valign,
    int? appear,
    int? disappear,
    double? rot,
    PageAnim? animIn,
    PageAnim? animOut,
  }) => PageTextElement(
    id: id ?? this.id,
    rect: rect ?? this.rect,
    appear: appear ?? this.appear,
    disappear: disappear ?? this.disappear,
    rot: rot ?? this.rot,
    animIn: PageElement._anim(animIn, this.animIn),
    animOut: PageElement._anim(animOut, this.animOut),
    text: text ?? this.text,
    fontSize: fontSize ?? this.fontSize,
    color: color ?? this.color,
    bold: bold ?? this.bold,
    align: align ?? this.align,
    fontFamily: fontFamily ?? this.fontFamily,
    rich: identical(rich, _keep) ? this.rich : rich as String?,
    valign: valign ?? this.valign,
  );

  static const Object _keep = Object();

  Map<String, dynamic> get _textJson => {
    'text': text,
    'font_size': fontSize,
    'color': colorToHex(color),
    'bold': bold,
    'align': switch (align) {
      TextAlign.left || TextAlign.start => 'left',
      TextAlign.right || TextAlign.end => 'right',
      _ => 'center',
    },
    'font_family': fontFamily,
    'rich': ?rich,
  };

  @override
  Map<String, dynamic> toJson() => {
    'type': 'text',
    'id': id,
    'rect': _rectJson,
    ..._textJson,
    // top 은 안 쓴다 — 옛 페이지 JSON(굽기 캐시 키)이 그대로다.
    if (valign != PageVAlign.top) 'valign': valign.name,
    ..._appearJson,
  };

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is PageTextElement &&
      other.id == id &&
      other.rect == rect &&
      other.text == text &&
      other.fontSize == fontSize &&
      other.color == color &&
      other.bold == bold &&
      other.align == align &&
      other.fontFamily == fontFamily &&
      other.rich == rich &&
      other.valign == valign &&
      other.appear == appear &&
      other.disappear == disappear &&
      other.rot == rot &&
      other.animIn == animIn &&
      other.animOut == animOut;

  @override
  int get hashCode => Object.hash(
    id,
    rect,
    text,
    fontSize,
    color,
    bold,
    align,
    fontFamily,
    rich,
    valign,
    appear,
    disappear,
    rot,
    animIn,
    animOut,
  );
}

/// 도형(사각형·둥근 사각형·타원·선·화살표). 채우기 → 테두리 위에 글 칸(글 상자와 같은 것)을
/// 안쪽 여백([textInsetH]·[textInsetV]) 안에 [valign] 대로 놓는다. 선·화살표는 rect 의 대각선이고
/// 글이 없다 — 시작 모서리는 [flipH](오른쪽)·[flipV](아래), 화살표 머리는 끝점이다.
final class PageShapeElement extends PageTextElement {
  const PageShapeElement({
    required super.id,
    required super.rect,
    required this.kind,
    this.fill = Colors.white,
    this.fillAlpha = 1,
    this.stroke,
    this.strokeWidth = defaultStrokeWidth,
    this.radius = defaultRadius,
    this.flipH = false,
    this.flipV = false,
    this.geometry,
    this.gradient,
    this.dash,
    this.shadow,
    this.headEnd = PageLineEnd.none,
    this.tailEnd = PageLineEnd.none,
    super.text,
    super.fontSize,
    super.color = Colors.black,
    super.bold,
    super.align,
    super.fontFamily,
    super.rich,
    super.valign = PageVAlign.middle,
    super.appear,
    super.disappear,
    super.rot,
    super.animIn,
    super.animOut,
  });

  /// [t] 의 id·자리·글 칸 그대로.
  PageShapeElement.withText(
    PageTextElement t, {
    required this.kind,
    this.fill = Colors.white,
    this.fillAlpha = 1,
    this.stroke,
    this.strokeWidth = defaultStrokeWidth,
    this.radius = defaultRadius,
    this.flipH = false,
    this.flipV = false,
    this.geometry,
    this.gradient,
    this.dash,
    this.shadow,
    this.headEnd = PageLineEnd.none,
    this.tailEnd = PageLineEnd.none,
  }) : super(
         id: t.id,
         rect: t.rect,
         rot: t.rot,
         text: t.text,
         fontSize: t.fontSize,
         color: t.color,
         bold: t.bold,
         align: t.align,
         fontFamily: t.fontFamily,
         rich: t.rich,
         valign: t.valign,
         appear: t.appear,
         disappear: t.disappear,
         animIn: t.animIn,
         animOut: t.animOut,
       );

  final PageShapeKind kind;

  /// null = 채우기 없음. 색은 6자리, 투명도는 [fillAlpha](0~1, 1 = 불투명).
  final Color? fill;
  final double fillAlpha;

  /// null = 테두리 없음(선·화살표는 안 보인다).
  final Color? stroke;

  /// 540pt 기준 pt(0~[maxStrokeWidth]).
  final double strokeWidth;

  /// 둥근 사각형 모서리 반지름(짧은 변 대비 0~0.5).
  final double radius;
  final bool flipH;
  final bool flipV;

  /// PPT 에서 가져온 특수 모양(말풍선 등). 있으면 [kind]·[radius] 는 안 쓰고 JSON type 이 `geom` 이다.
  final PageGeometry? geometry;

  /// 그라데이션 채우기(있으면 [fill] 대신 이것, [fill] 은 첫 색 — 옛 앱은 단색으로 본다). JSON `fill_grad`.
  final PageGradient? gradient;

  /// 점선 모양([pageDashPatterns] 의 이름, null = 실선). JSON `dash`.
  final String? dash;

  /// 바깥 그림자(null = 없음). JSON `shadow`.
  final PageShadow? shadow;

  /// 선·열린 경로(연결선)의 시작·끝 모양. JSON `head_end`·`tail_end`.
  final PageLineEnd headEnd;
  final PageLineEnd tailEnd;

  /// 실제로 그릴 끝 모양 — 화살표(`arrow`)는 끝 모양을 안 적어도 삼각형(1·2차 JSON).
  PageLineEnd get effectiveTail =>
      kind == PageShapeKind.arrow && tailEnd == PageLineEnd.none
      ? PageLineEnd.triangle
      : tailEnd;

  /// 채우기 없이 선만 있는 모양(선·화살표·연결선 같은 열린 경로) — 선 끝 모양을 고를 수 있다.
  bool get isOpenLine =>
      kind.isLine && geometry == null ||
      (geometry?.def?.paths.every((p) => p.fill == ShapeFillMode.none) ??
          false);

  /// 편집 창에 보일 이름.
  String get shapeLabel => geometry?.label ?? kind.label;

  static const double defaultStrokeWidth = 3;
  static const double maxStrokeWidth = 40;
  static const double defaultRadius = 0.1667;

  /// 글 안쪽 여백(540pt 기준 pt) — PPTX 기본 좌우 0.1in·위아래 0.05in.
  static const double textInsetH = 7.2;
  static const double textInsetV = 3.6;

  @override
  bool get holdsText => !kind.isLine && !isOpenLine;

  @override
  Rect fitRect(Rect r) =>
      kind.isLine ? PageElement.clampFlatRect(r) : PageElement.clampRect(r);

  /// 선의 (시작, 끝) 점(슬라이드 비율).
  (Offset, Offset) get linePoints {
    final a = Offset(
      flipH ? rect.right : rect.left,
      flipV ? rect.bottom : rect.top,
    );
    final b = Offset(
      flipH ? rect.left : rect.right,
      flipV ? rect.top : rect.bottom,
    );
    return (a, b);
  }

  /// 두 점(시작 → 끝)을 잇는 선으로 자리·방향을 바꾼다.
  PageShapeElement withLinePoints(Offset a, Offset b) => copyWith(
    rect: fitRect(Rect.fromPoints(a, b)),
    flipH: a.dx > b.dx,
    flipV: a.dy > b.dy,
  );

  @override
  PageShapeElement copyWith({
    String? id,
    Rect? rect,
    String? text,
    double? fontSize,
    Color? color,
    bool? bold,
    TextAlign? align,
    String? fontFamily,
    Object? rich = PageTextElement._keep,
    PageVAlign? valign,
    int? appear,
    int? disappear,
    PageShapeKind? kind,
    Object? fill = PageTextElement._keep,
    double? fillAlpha,
    Object? stroke = PageTextElement._keep,
    double? strokeWidth,
    double? radius,
    bool? flipH,
    bool? flipV,
    Object? geometry = PageTextElement._keep,
    Object? gradient = PageTextElement._keep,
    Object? dash = PageTextElement._keep,
    Object? shadow = PageTextElement._keep,
    PageLineEnd? headEnd,
    PageLineEnd? tailEnd,
    double? rot,
    PageAnim? animIn,
    PageAnim? animOut,
  }) => PageShapeElement.withText(
    super.copyWith(
      id: id,
      rect: rect,
      rot: rot,
      text: text,
      fontSize: fontSize,
      color: color,
      bold: bold,
      align: align,
      fontFamily: fontFamily,
      rich: rich,
      valign: valign,
      appear: appear,
      disappear: disappear,
      animIn: animIn,
      animOut: animOut,
    ),
    kind: kind ?? this.kind,
    fill: identical(fill, PageTextElement._keep) ? this.fill : fill as Color?,
    fillAlpha: fillAlpha ?? this.fillAlpha,
    stroke: identical(stroke, PageTextElement._keep)
        ? this.stroke
        : stroke as Color?,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    radius: radius ?? this.radius,
    flipH: flipH ?? this.flipH,
    flipV: flipV ?? this.flipV,
    geometry: identical(geometry, PageTextElement._keep)
        ? this.geometry
        : geometry as PageGeometry?,
    gradient: identical(gradient, PageTextElement._keep)
        ? this.gradient
        : gradient as PageGradient?,
    dash: identical(dash, PageTextElement._keep) ? this.dash : dash as String?,
    shadow: identical(shadow, PageTextElement._keep)
        ? this.shadow
        : shadow as PageShadow?,
    headEnd: headEnd ?? this.headEnd,
    tailEnd: tailEnd ?? this.tailEnd,
  );

  @override
  Map<String, dynamic> toJson() => {
    'type': geometry == null ? 'shape' : 'geom',
    'id': id,
    'rect': _rectJson,
    if (geometry == null) 'shape': kind.json else 'geom': geometry!.raw,
    'fill': fill == null ? null : colorToHex(fill!),
    'fill_alpha': fillAlpha,
    'stroke': stroke == null ? null : colorToHex(stroke!),
    'stroke_width': strokeWidth,
    if (geometry == null) 'radius': radius,
    'flip_h': flipH,
    'flip_v': flipV,
    if (gradient != null) 'fill_grad': gradient!.toJson(),
    'dash': ?dash,
    if (shadow != null) 'shadow': shadow!.toJson(),
    if (headEnd != PageLineEnd.none) 'head_end': headEnd.name,
    if (tailEnd != PageLineEnd.none) 'tail_end': tailEnd.name,
    ..._textJson,
    'valign': valign.name,
    ..._appearJson,
  };

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is PageShapeElement &&
      other.kind == kind &&
      other.fill == fill &&
      other.fillAlpha == fillAlpha &&
      other.stroke == stroke &&
      other.strokeWidth == strokeWidth &&
      other.radius == radius &&
      other.flipH == flipH &&
      other.flipV == flipV &&
      other.geometry == geometry &&
      other.gradient == gradient &&
      other.dash == dash &&
      other.shadow == shadow &&
      other.headEnd == headEnd &&
      other.tailEnd == tailEnd;

  @override
  int get hashCode => Object.hash(
    super.hashCode,
    kind,
    fill,
    fillAlpha,
    stroke,
    strokeWidth,
    radius,
    flipH,
    flipV,
    geometry,
    Object.hash(gradient, dash, shadow, headEnd, tailEnd),
  );
}

/// 이 판이 모르는 종류의 요소(새 판이 만든 도형 등). 캔버스·굽기에 그리지 않고 고를 수도 없지만
/// JSON 을 [raw] 그대로 들고 있다가 저장할 때 되돌려 놓는다(옛 판에서 고쳐도 사라지지 않게).
/// PPT 에서 가져온 동영상 자리(`{type: video, id, rect, path}`). 이 판은 그리거나 고르지 않고
/// [PageUnknownElement] 로 보존만 한다 — 포스터는 배경 그림에 구워져 있고, 발표 창이 그 자리에서 튼다([pageVideoOf]).
const pageVideoType = 'video';

/// 편집 페이지 요소 중 첫 동영상 → (파일 경로, 자리 [x, y, w, h]). 없으면 null. 파일이 있는지는 부르는 쪽이 본다.
({String path, List<double> rect})? pageVideoOf(
  Iterable<PageElement> elements,
) {
  for (final e in elements) {
    if (e is PageUnknownElement &&
        e.type == pageVideoType &&
        e.raw['path'] is String) {
      final r = e.rect;
      return (
        path: e.raw['path'] as String,
        rect: [r.left, r.top, r.width, r.height],
      );
    }
  }
  return null;
}

final class PageUnknownElement extends PageElement {
  const PageUnknownElement({
    required super.id,
    required super.rect,
    required this.raw,
  });

  /// 읽은 JSON 그대로(`id` 만 채워 둠).
  final Map<String, dynamic> raw;

  String get type => raw['type'] as String;

  /// 고를 수 없으니 자리·id 를 바꿀 일이 없다 — 복제 같은 경로가 불러도 날 JSON 은 그대로 둔다.
  @override
  PageUnknownElement copyWith({
    String? id,
    Rect? rect,
    int? appear,
    int? disappear,
    double? rot,
    PageAnim? animIn,
    PageAnim? animOut,
  }) => PageUnknownElement(
    id: id ?? this.id,
    rect: rect ?? this.rect,
    raw: {...raw, 'id': id ?? this.id},
  );

  @override
  Map<String, dynamic> toJson() => raw;

  @override
  bool operator ==(Object other) =>
      other is PageUnknownElement &&
      other.id == id &&
      jsonEncode(other.raw) == jsonEncode(raw);

  @override
  int get hashCode => Object.hash(id, jsonEncode(raw));
}

/// 편집 페이지의 클릭 단계마다 보이는 요소 목록(앞 = 처음 화면).
/// 쓰인 `appear`·`disappear` 값마다 한 장이고 0단계는 늘 있다 — appear {0,1,1,3} 이면 3장(0 / 0·1·1 / 전부).
/// 사라지는 요소가 있으면 마지막 장이 '전부'가 아니다. 애니메이션이 없으면 [elements] 그대로 한 장.
List<List<PageElement>> pageSteps(List<PageElement> elements) => [
  for (final k in _stepLevels(elements)) elementsAtStep(elements, k),
];

/// [pageSteps] 각 장의 단계 값(PNG 번호 i ↔ 값 i 번째). [normalizeAppear] 뒤면 0..n.
List<int> pageStepLevels(List<PageElement> elements) => _stepLevels(elements);

/// 구울 PNG 장 수([pageSteps] 길이).
int pageStepCount(List<PageElement> elements) => _stepLevels(elements).length;

/// [k] 번째 클릭 뒤 보이는 요소([PageElement.visibleAt]). 순서는 그대로.
List<PageElement> elementsAtStep(List<PageElement> elements, int k) => [
  for (final e in elements)
    if (e.visibleAt(k)) e,
];

List<int> _stepLevels(List<PageElement> elements) => {
  0,
  for (final e in elements) ...[e.appear, e.disappear],
}.toList()..sort();

/// 쓰인 단계(appear·disappear 합쳐)만 1..n 으로 다시 매긴다(빈 단계 = 같은 그림 두 장이 생기지 않게).
/// appear {0,1,1,3} → {0,1,1,2}. disappear 0(없음)은 0 그대로.
List<PageElement> normalizeAppear(List<PageElement> elements) {
  final levels = _stepLevels(elements);
  final rank = {for (var i = 0; i < levels.length; i++) levels[i]: i};
  return [
    for (final e in elements)
      rank[e.appear] == e.appear && rank[e.disappear] == e.disappear
          ? e
          : e.copyWith(appear: rank[e.appear], disappear: rank[e.disappear]),
  ];
}

/// 클릭 단계에 붙는 움직임 효과 하나(PowerPoint 나타내기·끝내기). 계약 `planning/ppt-animation/plan.md` 6절.
/// `{start, dur, fx: [{t: fade|clip|move|scale|rot, ...}], ease?, src?}` — 읽은 JSON 을 그대로 들고 다녀 모르는 fx·키도 보존한다.
@immutable
class PageAnim {
  const PageAnim(this.json);

  /// copyWith 에 주면 효과를 지운다.
  static const PageAnim none = PageAnim({});

  final Map<String, dynamic> json;

  /// 클릭(또는 페이지가 처음 보인 때)부터 시작까지 ms.
  int get start => _ms(json['start']);

  /// 길이 ms.
  int get dur => _ms(json['dur']);

  List<Map<String, dynamic>> get fx => [
    for (final f in json['fx'] is List ? json['fx'] as List : const [])
      if (f is Map) f.cast<String, dynamic>(),
  ];

  /// 끝나는 시각 ms.
  int get end => start + dur;

  bool get isEmpty => fx.isEmpty && start == 0;

  static int _ms(Object? v) =>
      v is num && v.isFinite ? v.toInt().clamp(0, 60000) : 0;

  /// 틀린 모양·빈 효과는 null. start·dur 은 0~60000 으로, fx 는 맵만 남긴다.
  static PageAnim? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final anim = PageAnim({
      ...raw.cast<String, dynamic>(),
      'start': _ms(raw['start']),
      'dur': _ms(raw['dur']),
      'fx': [
        for (final f in raw['fx'] is List ? raw['fx'] as List : const [])
          if (f is Map) f.cast<String, dynamic>(),
      ],
    });
    return anim.isEmpty ? null : anim;
  }

  @override
  bool operator ==(Object other) =>
      other is PageAnim && jsonEncode(other.json) == jsonEncode(json);

  @override
  int get hashCode => jsonEncode(json).hashCode;
}
