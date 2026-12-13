// 도형 정의 수식 엔진(shape_geometry.dart): 앱이 직접 그린 프리셋(말풍선·구름·별) 계산·노란 손잡이 자리·손잡이 값 풀기·말풍선 꼬리·글 영역·호 각도·뒤집기·자유 경로.
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_ribbon.dart';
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
      r = r == null
          ? Rect.fromPoints(p, p)
          : r.expandToInclude(Rect.fromPoints(p, p));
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
    // 1·2차 11종 + 3차(기본 도형·블록 화살표·순서도·연결선·별 16·24·32). 리본 '도형 ▾' 이름은 모두 정의가 있다.
    expect(names, hasLength(61));
    for (final n in [
      ...pageCalloutPresets,
      ...pageCloudStarPresets,
      ...pageBasicPresets,
      ...pageArrowPresets,
      ...pageFlowPresets,
      ...pageConnectorPresets,
      'bentConnector2',
      'curvedConnector5',
    ]) {
      expect(names, contains(n));
    }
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
    expect(
      o.paths.single.path.getBounds(),
      const Rect.fromLTWH(0, 0, 300, 150),
    );
    expect(o.paths.single.path.contains(const Offset(150, 140)), isTrue);
    expect(o.paths.single.path.contains(const Offset(10, 10)), isFalse);
  });

  group('노란 조절 손잡이', () {
    test('정의마다 손잡이 수: 말풍선 1, 둥근 사각형 말풍선 2, 별 1, 구름 0', () {
      int count(String n) => PresetShapes.preset(n)!.handles.length;
      expect(count('wedgeEllipseCallout'), 1);
      expect(count('wedgeRectCallout'), 1);
      expect(count('cloudCallout'), 1);
      expect(count('wedgeRoundRectCallout'), 2);
      expect(count('star5'), 1);
      expect(count('cloud'), 0);
    });

    test('틀린 손잡이는 버리고 모양은 쓴다', () {
      final def = ShapeGeometryDef.fromJson({
        'paths': [
          {
            'cmds': [
              ['M', '0', '0'],
              ['L', 'w', 'h'],
            ],
          },
        ],
        'ah': [
          {'x': 'w', 'y': 'h', 'adj_x': 'a'}, // 범위 없음
        ],
      });
      expect(def, isNotNull);
      expect(def!.handles, isEmpty);
    });

    test('꼬리 끝 손잡이 = 꼬리 끝, 가로 뒤집기도 따라간다', () {
      const size = Size(400, 250);
      const adj = {'adj1': -40000.0, 'adj2': 80000.0};
      expect(
        outline('wedgeEllipseCallout', size, adj: adj).handlePoints.single,
        const Offset(40, 325),
      );
      expect(
        outline(
          'wedgeEllipseCallout',
          size,
          adj: adj,
          flipH: true,
        ).handlePoints.single,
        const Offset(360, 325),
      );
    });

    test('손잡이 값 풀기: 모든 손잡이가 목표 자리로 온다(뒤집기 포함)', () {
      const size = Size(400, 250);
      final targets = <String, Map<String, double>>{
        'wedgeRectCallout': {'adj1': 30000, 'adj2': -70000},
        'wedgeRoundRectCallout': {'adj1': 60000, 'adj2': 20000, 'adj3': 30000},
        'wedgeEllipseCallout': {'adj1': -55000, 'adj2': -65000},
        'cloudCallout': {'adj1': 70000, 'adj2': 55000},
        for (final n in [4, 5, 6, 8, 10, 12]) 'star$n': {'adj': 31000},
      };
      for (final MapEntry(key: name, value: goal) in targets.entries) {
        final def = PresetShapes.preset(name)!;
        for (final flipH in [false, true]) {
          final want = evaluateShape(def, size, adj: goal, flipH: flipH)!;
          var adj = <String, double>{};
          for (var i = 0; i < def.handles.length; i++) {
            adj = {
              ...adj,
              ...solveHandle(
                def,
                size,
                adj,
                i,
                want.handlePoints[i],
                flipH: flipH,
              ),
            };
          }
          final got = evaluateShape(def, size, adj: adj, flipH: flipH)!;
          for (var i = 0; i < def.handles.length; i++) {
            expect(
              (got.handlePoints[i] - want.handlePoints[i]).distance,
              lessThan(0.5),
              reason: '$name 손잡이 $i flipH=$flipH',
            );
          }
          // 정수로 반올림해 JSON 이 깔끔하다.
          expect(adj.values.every((v) => v == v.roundToDouble()), isTrue);
        }
      }
    });

    test('범위 밖 목표는 끝값(별 뾰족함 0~50000)', () {
      final def = PresetShapes.preset('star5')!;
      const size = Size(200, 200);
      expect(solveHandle(def, size, const {}, 0, const Offset(100, -500)), {
        'adj': 50000.0,
      });
      expect(solveHandle(def, size, const {}, 0, const Offset(100, 900)), {
        'adj': 0.0,
      });
    });

    test('구름 말풍선: 꼬리가 짧아도 거품이 겹치지 않을 만큼 작아진다', () {
      const size = Size(400, 250);
      Rect bubble(Map<String, double> adj, int i) =>
          outline('cloudCallout', size, adj: adj).paths[1].path
              .computeMetrics()
              .elementAt(i)
              .extractPath(0, double.infinity)
              .getBounds();
      // 기본(짧은 꼬리)에서 두 큰 거품이 겹치지 않는다.
      final b0 = bubble(const {}, 0), b1 = bubble(const {}, 1);
      expect(b0.overlaps(b1), isFalse);
      // 긴 꼬리에서는 첫 거품이 원래 크기(상자 폭 7% 반지름).
      expect(
        bubble(const {'adj1': 150000, 'adj2': 150000}, 0).width,
        closeTo(400 * 0.07 * 2, 1),
      );
    });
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
