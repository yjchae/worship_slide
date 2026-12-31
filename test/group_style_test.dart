import 'dart:convert';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/group_style.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/domain/slide_media.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';

const _style = ExportStyle(
  fontSize: 30,
  bibleFontSize: 30,
  backgroundColor: Color(0xFF1B1B1B),
  textColor: Colors.white,
  bibleTextColor: Colors.white,
  textPosition: VerticalTextPosition.bottom,
  bibleTextPosition: VerticalTextPosition.middle,
  lyricsTextAlign: HorizontalPosition.center,
  bibleTextAlign: HorizontalPosition.center,
  includeEnglishLyrics: true,
  englishTextColor: Color(0xFFFFF176),
  showSongTitle: true,
  showBibleTitle: false,
  titleFontSize: 14,
  bibleTitleFontSize: 14,
  titleTextColor: Colors.white,
  bibleTitleTextColor: Colors.white,
  titleHorizontalPosition: HorizontalPosition.right,
  titleVerticalPosition: VerticalTextPosition.bottom,
  bibleTitleHorizontalPosition: HorizontalPosition.right,
  bibleTitleVerticalPosition: VerticalTextPosition.bottom,
);

/// 그룹 배경·배경 음악 순수 함수: JSON·우선순위·이름 바꾸기/풀기/삭제·bgm JSON key 규칙.
void main() {
  const red = SlideBackground(color: Color(0xFFFF0000), imagePath: '/r.png');
  const blue = SlideBackground(color: Color(0xFF0000FF));
  final music = GroupMusic(path: '/m.mp3', volume: 0.5);

  test('JSON 왕복: 볼륨 clamp, 깨진 값 null, 배경 글자 키 버림', () {
    final style = GroupStyle(
      background: const SlideBackground(
        color: Color(0xFF112233),
        imagePath: '/a.png',
        videoPath: '/v.mp4',
        videoDim: 0.5,
        fontSize: 60,
        isSermon: true,
      ),
      music: GroupMusic(path: '/m.mp3', volume: 1.5),
    );
    expect(style.music!.volume, 1);
    expect(style.background!.fontSize, isNull);
    expect(style.background!.isSermon, isFalse);
    expect(style.background!.videoPath, '/v.mp4');
    expect(style.background!.videoDim, 0.5);

    final back = decodeGroupStyles(encodeGroupStyles({'A': style}));
    expect(back, {'A': style});
    expect(GroupMusic.fromJson({'path': '/m.mp3', 'volume': -2})!.volume, 0);
    expect(GroupMusic.fromJson({'path': '', 'volume': 1}), isNull);
    expect(GroupStyle.fromJson({'music': 'x'}), isNull);
    expect(decodeGroupStyles('{깨짐'), isEmpty);
    expect(decodeGroupStyles(jsonEncode({'A': 3, 'B': {}})), isEmpty);
    expect(encodeGroupStyles({'A': GroupStyle()}), isNull);
  });

  test('우선순위: 항목 > A/B > A > 전역, 배경·음악 따로 물려받음', () {
    final styles = {
      'A': GroupStyle(background: red, music: music),
      'A/B': GroupStyle(background: blue),
    };
    final groups = {1: 'A', 2: 'A/B', 3: 'A/B/C', 4: 'X'};
    final items = {3: const SlideBackground(color: Color(0xFF00FF00))};

    expect(effectiveBackground(1, items, groups, styles), red);
    expect(effectiveBackground(2, items, groups, styles), blue);
    expect(effectiveBackground(3, items, groups, styles), items[3]);
    expect(effectiveBackground(4, items, groups, styles), isNull);
    expect(effectiveBackground(9, items, groups, styles), isNull);
    // 하위 그룹은 배경만 자기 것, 음악은 상위 것.
    expect(styleFor('A/B/C', styles).background, blue);
    expect(styleFor('A/B/C', styles).music, music);
    expect(styleFor(null, styles).isEmpty, isTrue);
  });

  test('이름 바꾸기·풀기·삭제·정리', () {
    final styles = {
      'A': GroupStyle(background: red),
      'A/B': GroupStyle(background: blue),
      'A/B/C': GroupStyle(music: music),
      'Z': GroupStyle(music: music),
    };
    expect(renameStylePaths(styles, 'A', 'Q').keys.toSet(), {
      'Q',
      'Q/B',
      'Q/B/C',
      'Z',
    });
    expect(renameStylePaths(styles, 'A/B', 'A/D').keys.toSet(), {
      'A',
      'A/D',
      'A/D/C',
      'Z',
    });
    // 풀기: 그 키는 지우고 하위는 한 단 올라온다.
    expect(renameStylePaths(styles, 'A', null).keys.toSet(), {'B', 'B/C', 'Z'});
    expect(renameStylePaths(styles, 'A/B', null).keys.toSet(), {
      'A',
      'A/C',
      'Z',
    });
    // 올라온 자리에 이미 있으면 있던 것을 둔다.
    final clash = renameStylePaths(
      {'A/B': GroupStyle(background: red), 'B': GroupStyle(background: blue)},
      'A',
      null,
    );
    expect(clash['B']!.background, blue);
    // 삭제는 하위까지.
    expect(removeStylePaths(styles, 'A').keys.toSet(), {'Z'});
    expect(pruneStyles(styles, ['A/B']).keys.toSet(), {'A', 'A/B'});
    // 뒤에 붙이기 이름 겹침: 붙는 쪽 'A' → 'A (2)'.
    expect(
      renameStylePaths(
        {'A': GroupStyle(background: red)},
        'A',
        'A (2)',
      ).keys.toSet(),
      {'A (2)'},
    );
  });

  test('슬라이드 bgm: 그룹 안 같은 key, 그룹 밖·맨 앞 빈 페이지 없음, 같은 음악 이웃 그룹 같은 key', () {
    final styles = {
      'A': GroupStyle(music: music),
      'B': GroupStyle(music: GroupMusic(path: '/m.mp3', volume: 0.5)),
      'C': GroupStyle(music: GroupMusic(path: '/m.mp3', volume: 0.6)),
    };
    final a1 = groupMusicFor('A', styles);
    final a2 = groupMusicFor('A/sub', styles);
    expect(a1!.key, a2!.key);
    expect(a1.key, 'bgm|/m.mp3|0.50');
    expect(groupMusicFor('B', styles)!.key, a1.key);
    expect(groupMusicFor('C', styles)!.key, isNot(a1.key));
    expect(groupMusicFor(null, styles), isNull);
    expect(groupMusicFor('A', styles, leadingBlank: true), isNull);
  });

  test('SlidePageData bgm JSON: 자체 미디어면 hold, 반복·볼륨 HTML', () {
    SlidePageData page({SlideMedia? media, GroupMusic? bgm}) => SlidePageData(
      mainText: '가사',
      englishText: '',
      isBible: false,
      pageIndex: 1,
      totalPages: 3,
      style: _style,
      media: media,
      bgm: bgm,
    );

    expect(page().toJson().containsKey('bgm'), isFalse);
    final plain = page(bgm: music).toJson()['bgm'] as Map;
    expect(plain['key'], music.key);
    expect(plain['hold'], isFalse);
    expect(plain['source'], '/m.mp3');
    expect(plain['fade_out'], GroupMusic.fadeOut);
    final config =
        jsonDecode(
              RegExp(
                r'var C=(\{.*?\});',
              ).firstMatch(plain['html'] as String)!.group(1)!,
            )
            as Map;
    expect(config['loop'], isTrue);
    expect(config['volume'], 0.5);
    expect(config['kind'], 'audio');

    final held =
        page(
              bgm: music,
              media: const SlideMedia(kind: MediaKind.video, source: '/v.mp4'),
            ).toJson()['bgm']
            as Map;
    expect(held['hold'], isTrue);
    expect(held['key'], plain['key']);
  });
}
