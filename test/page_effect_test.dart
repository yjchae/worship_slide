import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/page_anim.dart';
import 'package:worship_slides/src/features/praise/domain/page_element.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';

// 편집 페이지 효과(anim_in·anim_out, 기획 planning/ppt-animation/plan.md): JSON 왕복·지우기·넘어가는 순간 나누기·이름·발표 JSON.
void main() {
  const fade = PageAnim({
    'start': 0,
    'dur': 500,
    'fx': [
      {'t': 'fade'},
    ],
  });
  PageTextElement box(
    String id,
    int appear, {
    int disappear = 0,
    PageAnim? animIn,
    PageAnim? animOut,
  }) => PageTextElement(
    id: id,
    rect: const Rect.fromLTWH(0.1, 0.1, 0.3, 0.2),
    text: id,
    appear: appear,
    disappear: disappear,
    animIn: animIn,
    animOut: animOut,
  );

  test('anim 왕복: 없으면 키 없음, 모르는 fx·키 보존, 틀린 값은 버리거나 범위 안으로', () {
    expect(box('a', 1).toJson().containsKey('anim_in'), isFalse);
    final raw = {
      'type': 'image',
      'id': 'i',
      'rect': [0, 0, 0.5, 0.5],
      'path': '/x.png',
      'appear': 1,
      'anim_in': {
        'start': -5,
        'dur': 999999,
        'fx': [
          {'t': 'sparkle', 'n': 3},
          'junk',
        ],
        'src': {'preset': 99},
      },
      'anim_out': 'junk',
    };
    final e = PageElement.fromJson(raw)!;
    expect(e.animIn!.start, 0);
    expect(e.animIn!.dur, 60000);
    expect(e.animIn!.fx, [
      {'t': 'sparkle', 'n': 3},
    ]);
    expect(e.animOut, isNull);
    final again = PageElement.fromJson(jsonDecode(jsonEncode(e.toJson())))!;
    expect(again, e);
    expect(again.toJson()['anim_in']['src'], {'preset': 99});
    // 빈 효과(fx 없음·지연 없음)는 없는 것과 같다.
    expect(PageAnim.fromJson({'dur': 500, 'fx': []}), isNull);
  });

  test('copyWith: null 은 그대로, PageAnim.none 은 지움, 도형도 이어받음', () {
    final a = box('a', 1, animIn: fade);
    expect(a.copyWith(appear: 2).animIn, fade);
    expect(a.copyWith(animIn: PageAnim.none).animIn, isNull);
    final shape = PageShapeElement.withText(a, kind: PageShapeKind.rect);
    expect(shape.animIn, fade);
    expect(shape.copyWith(rot: 10).animIn, fade);
  });

  test('pageAnimTransition: 바탕 = 안 움직이는 것, 층 = 이번에 나타나는·사라지는 효과', () {
    final elements = <PageElement>[
      box('stay', 0),
      box('in', 2, animIn: fade),
      box('pop', 2),
      box('out', 1, disappear: 2, animOut: fade),
      box('gone', 1, disappear: 2),
      box('later', 3, animIn: fade),
    ];
    final t = pageAnimTransition(elements, 2)!;
    // 겹침 순서: stay(바탕) < in(움직임) < pop(가만히, in 위) < out(움직임). gone·later 는 안 보인다.
    expect(t.base.map((e) => e.id), ['stay']);
    expect(
      t.layers.map(
        (l) => (l.elements.map((e) => e.id).join(), l.anim != null, l.out),
      ),
      [('in', true, false), ('pop', false, false), ('out', true, true)],
    );
    expect(pageAnimTransition(elements, 1), isNull);
    // 첫 단계(0) 자동 시작 효과.
    final auto = pageAnimTransition([box('x', 0, animIn: fade)], 0)!;
    expect(auto.base, isEmpty);
    final json = pageAnimJson('/b.png', t.layers, [
      '/1.png',
      '/s.png',
      '/2.png',
    ]);
    expect((json['layers'] as List)[1].containsKey('in'), isFalse);
    expect((json['layers'] as List)[1]['rect'], [0.0, 0.0, 1.0, 1.0]);
    expect(json['base'], '/b.png');
    expect((json['layers'] as List).first['in'], fade.json);
    expect((json['layers'] as List).last['out'], fade.json);
    final rect = (json['layers'] as List).first['rect'] as List<double>;
    for (final (i, v) in [0.1, 0.1, 0.3, 0.2].indexed) {
      expect(rect[i], closeTo(v, 1e-9));
    }
  });

  test('pageEffectName: 목록 효과는 이름, 가져온 다른 효과는 null', () {
    expect(pageEffectName(fade), '밝기 변화');
    expect(
      pageEffectName(
        const PageAnim({
          'fx': [
            {'t': 'clip', 'shape': 'barn', 'dir': 'inVertical'},
          ],
        }),
      ),
      isNull,
    );
  });

  test('SlidePageData: anim 은 실었을 때만 JSON 에', () {
    final page = SlidePageData(
      mainText: '',
      englishText: '',
      isBible: false,
      pageIndex: 0,
      totalPages: 1,
      style: ExportStyle.fromJson(const {
        'font_size': 20,
        'bible_font_size': 20,
      }),
      imagePath: '/s.png',
    );
    expect(page.toJson().containsKey('anim'), isFalse);
    final sent = page.withAnim({'base': '/b.png', 'layers': []});
    expect(sent.toJson()['anim'], {'base': '/b.png', 'layers': []});
    expect(sent.toJson()['image_path'], '/s.png');
  });

  test('pageEffectsEnd·pageAnimClip: 이전 효과 끝, 닦아내기 절반·나누기(안쪽) 가장자리부터', () {
    expect(pageEffectsEnd([box('a', 1, animIn: fade), box('b', 2, animIn: fade)], 1), 500);
    const r = Rect.fromLTWH(0, 0, 100, 50);
    expect(pageAnimClip('wipe', 'down', r, 0.5)!.getBounds(), const Rect.fromLTWH(0, 0, 100, 25));
    final barn = pageAnimClip('barn', 'inVertical', r, 0.5)!;
    expect(barn.contains(const Offset(5, 25)), isTrue);
    expect(barn.contains(const Offset(50, 25)), isFalse);
    final out = pageAnimClip('barn', 'outVertical', r, 0.5)!;
    expect(out.contains(const Offset(50, 25)), isTrue);
    expect(out.contains(const Offset(5, 25)), isFalse);
    expect(pageAnimClip('sparkle', null, r, 0.5), isNull);
  });
}
