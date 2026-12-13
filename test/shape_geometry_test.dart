// 도형 정의 수식 엔진(shape_geometry.dart): 앱이 직접 그린 프리셋(말풍선·구름·별) 계산·말풍선 꼬리·글 영역·호 각도·뒤집기·자유 경로.
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/shape_geometry.dart';

ShapeOutline outline(
  String name,
  Size size, {
  Map<String, double> adj = const {},
  bool flipH = false,
}) => evaluateShape(PresetShapes.preset(name)!, size, adj: adj, flipH: flipH)!;

/// 곡선이 실제로 지나는 범위(`getBounds` 는 베지어 조절점까지 넣는다).
Rect curveBounds(Path path) {
  Rect? r;
  for (final m in path.computeMetrics()) {
    for (var d = 0.0; d <= m.length; d += 1) {
      final p = m.getTangentForOffset(d)!.position;
      r = r == null ? Rect.fromPoints(p, p) : r.expandToInclude(Rect.fromPoints(p, p));
    }
  }
  return r!;
}

void main() {
  setUpAll(() {
    PresetShapes.loadFromString(
      File(PresetShapes.assetPath).readAsStringSync(),
    );
  });

  test('프리셋 정의를 모두 계산한다', () {
    final names = PresetShapes.names.toList();
    expect(names.toSet(), {
      'wedgeRectCallout',
      'wedgeRoundRectCallout',
      'wedgeEllipseCallout',
      'cloud',
      'cloudCallout',
      'star4',
      'star5',
      'star6',
      'star8',
      'star10',
      'star12',
    });
    final failed = [
      for (final n in names)
        if (PresetShapes.preset(n) == null ||
            evaluateShape(PresetShapes.preset(n)!, const Size(400, 250)) ==
                null)
          n,
    ];
    expect(failed, isEmpty);
  });

  test('타원 말풍선: 꼬리 끝은 조절값 자리, 몸통은 상자에 내접, 글 영역 약 71%', () {
    const size = Size(400, 250);
    final o = outline(
      'wedgeEllipseCallout',
      size,
      adj: const {'adj1': -40000, 'adj2': 80000},
    );
    final b = o.paths.single.path.getBounds();
    // 꼬리 끝 = (hc - 0.4w, vc + 0.8h) = (0.1w, 1.3h) — 상자 밖.
    expect(b.bottom, closeTo(250 * 1.3, 0.5));
    expect(b.left, closeTo(0, 1)); // 몸통 왼쪽 끝이 상자 왼쪽 변
    expect(b.right, closeTo(400, 1));
    expect(b.top, closeTo(0, 1));
    expect(o.textRect.width / size.width, closeTo(0.7071, 0.001));
    expect(o.textRect.height / size.height, closeTo(0.7071, 0.001));
    expect(o.paths.single.path.contains(const Offset(200, 125)), isTrue);
  });

  test('구름: 늘인 도형에서도 몸통이 상자 안에, 글 영역 약 63%', () {
    const size = Size(500, 260);
    final o = outline('cloud', size);
    final b = curveBounds(o.paths.first.path);
    expect(b.left, greaterThan(-2));
    expect(b.right, lessThan(502));
    expect(b.top, greaterThan(-2));
    expect(b.bottom, lessThan(262));
    expect(o.textRect.width / size.width, closeTo(0.63, 0.005));
  });

  test('둥근 사각형 말풍선: 기본 꼬리는 아래로 나간다', () {
    final o = outline('wedgeRoundRectCallout', const Size(400, 200));
    expect(o.paths.first.path.getBounds().bottom, greaterThan(200));
    expect(o.textRect.top, greaterThanOrEqualTo(0));
    expect(o.textRect.bottom, lessThanOrEqualTo(200));
  });

  test('가로 뒤집기: 꼬리가 반대편으로, 글 영역 자리도 뒤집힘', () {
    const size = Size(400, 250);
    const adj = {'adj1': -40000.0, 'adj2': 80000.0};
    final a = outline('wedgeEllipseCallout', size, adj: adj);
    final b = outline('wedgeEllipseCallout', size, adj: adj, flipH: true);
    // 꼬리 끝 (0.1w, 1.3h) = (40, 325) → 뒤집으면 (360, 325). 끝에서 몸통 가운데 쪽으로 10% 들어간 점.
    const inTail = Offset(56, 305);
    const inFlipped = Offset(344, 305);
    expect(a.paths.single.path.contains(inTail), isTrue);
    expect(a.paths.single.path.contains(inFlipped), isFalse);
    expect(b.paths.single.path.contains(inFlipped), isTrue);
    expect(b.paths.single.path.contains(inTail), isFalse);
    expect(b.textRect.left, closeTo(400 - a.textRect.right, 1e-6));
  });

  test('같은 입력은 캐시에서 같은 결과', () {
    final def = PresetShapes.preset('star5')!;
    expect(
      identical(
        evaluateShape(def, const Size(100, 100)),
        evaluateShape(def, const Size(100, 100)),
      ),
      isTrue,
    );
  });

  test('자유 경로(custGeom JSON): 삼각형, 경로 좌표계를 상자에 늘인다', () {
    final def = ShapeGeometryDef.fromJson({
      'av': [],
      'gd': [],
      'rect': ['l', 't', 'r', 'b'],
      'paths': [
        {
          'w': 100,
          'h': 100,
          'fill': 'norm',
          'stroke': true,
          'cmds': [
            ['M', '50', '0'],
            ['L', '100', '100'],
            ['L', '0', '100'],
            ['Z'],
          ],
        },
      ],
    })!;
    final o = evaluateShape(def, const Size(300, 150))!;
    expect(o.paths.single.path.getBounds(), const Rect.fromLTWH(0, 0, 300, 150));
    expect(o.paths.single.path.contains(const Offset(150, 140)), isTrue);
    expect(o.paths.single.path.contains(const Offset(10, 10)), isFalse);
  });

  test('틀린 정의는 null', () {
    expect(ShapeGeometryDef.fromJson({'paths': []}), isNull);
    expect(
      ShapeGeometryDef.fromJson({
        'paths': [
          {
            'cmds': [
              ['X', '1'],
            ],
          },
        ],
      }),
      isNull,
    );
    final bad = ShapeGeometryDef.fromJson({
      'gd': [
        ['a', 'nope 1 2'],
      ],
      'paths': [
        {
          'cmds': [
            ['M', 'a', '0'],
          ],
        },
      ],
    })!;
    expect(evaluateShape(bad, const Size(10, 10)), isNull);
  });
}
