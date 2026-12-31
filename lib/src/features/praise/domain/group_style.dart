import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'conti_tree.dart';
import 'slide_background.dart';
import 'slide_media.dart';

/// 콘티 그룹 하나의 배경 음악(로컬 파일 하나, 늘 반복). 발표 창의 음악 레이어가 튼다.
@immutable
class GroupMusic {
  GroupMusic({required this.path, double volume = 1})
    : volume = volume.isFinite ? volume.clamp(0.0, 1.0) : 1.0;

  final String path;

  /// 0~1(기본 1). 레이어 페이지가 페이드 값과 곱한 뒤 제곱해 넣는다(사람 귀 기준).
  final double volume;

  static const double fadeIn = 1.0;
  static const double fadeOut = 2.0;

  /// 발표 창이 "같은 음악"인지 가리는 값. 그룹 이름은 안 넣는다 — 같은 음악·볼륨인 이웃 그룹 사이도 이어진다.
  /// 볼륨을 바꾸면 key 가 달라져 처음부터 다시 나온다.
  String get key => 'bgm|$path|${volume.toStringAsFixed(2)}';

  /// 음악 레이어 페이지(`mediaPlayerHtml`)에 넘기는 미디어.
  SlideMedia get media => SlideMedia(
    kind: MediaKind.audio,
    source: path,
    fadeIn: fadeIn,
    fadeOut: fadeOut,
  );

  Map<String, dynamic> toJson() => {'path': path, 'volume': volume};

  static GroupMusic? fromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'];
    if (path is! String || path.isEmpty) return null;
    final volume = json['volume'];
    return GroupMusic(
      path: path,
      volume: volume is num ? volume.toDouble() : 1.0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GroupMusic && other.path == path && other.volume == volume;

  @override
  int get hashCode => Object.hash(path, volume);
}

/// 콘티 그룹(경로 `상위/하위`) 하나의 배경·배경 음악. 둘 다 따로 상위 그룹에서 물려받는다([styleFor]).
/// 배경은 색·이미지·영상·어둡기만 담는다(글자·헌금송·편집 페이지 키는 버린다).
@immutable
class GroupStyle {
  GroupStyle({SlideBackground? background, this.music})
    : background = background == null
          ? null
          : SlideBackground(
              color: background.color,
              imagePath: background.imagePath,
              videoPath: background.videoPath,
              videoDim: background.videoDim,
            );

  final SlideBackground? background;
  final GroupMusic? music;

  bool get isEmpty => background == null && music == null;

  Map<String, dynamic> toJson() => {
    if (background != null) 'background': background!.toJson(),
    if (music != null) 'music': music!.toJson(),
  };

  /// 깨졌거나 빈 값이면 null.
  static GroupStyle? fromJson(Object? json) {
    if (json is! Map) return null;
    final bg = json['background'];
    final style = GroupStyle(
      background: bg is Map
          ? SlideBackground.fromJson(bg.cast<String, dynamic>())
          : null,
      music: GroupMusic.fromJson(json['music']),
    );
    return style.isEmpty ? null : style;
  }

  @override
  bool operator ==(Object other) =>
      other is GroupStyle &&
      other.background == background &&
      other.music == music;

  @override
  int get hashCode => Object.hash(background, music);
}

/// DB 한 칸(`worship_contis.group_styles`)에 담는 JSON `{경로: GroupStyle}`. 비면 null.
String? encodeGroupStyles(Map<String, GroupStyle> styles) {
  final json = {
    for (final e in styles.entries)
      if (!e.value.isEmpty) e.key: e.value.toJson(),
  };
  return json.isEmpty ? null : jsonEncode(json);
}

/// [encodeGroupStyles] 의 역변환. 깨진 값·항목은 버린다(콘티 전체를 못 불러오면 안 된다).
Map<String, GroupStyle> decodeGroupStyles(Object? stored) {
  if (stored is! String || stored.isEmpty) return {};
  try {
    final json = jsonDecode(stored);
    if (json is! Map) return {};
    return {
      for (final e in json.entries)
        if (e.key is String && GroupStyle.fromJson(e.value) != null)
          e.key as String: GroupStyle.fromJson(e.value)!,
    };
  } on FormatException {
    return {};
  }
}

/// 그룹 [path] 에 실제로 쓰이는 스타일: 가장 깊은 경로부터 위로, 배경·음악을 따로 물려받는다.
/// 그룹 밖(null)이거나 아무것도 없으면 빈 스타일.
GroupStyle styleFor(String? path, Map<String, GroupStyle> styles) {
  SlideBackground? background;
  GroupMusic? music;
  for (var n = path == null ? 0 : groupDepth(path); n >= 1; n--) {
    final s = styles[pathPrefix(path, n)];
    background ??= s?.background;
    music ??= s?.music;
  }
  return GroupStyle(background: background, music: music);
}

/// 항목 [uid] 의 배경: 항목 배경 > 하위 그룹 > 상위 그룹. null = 전역 배경.
/// 자동 여백은 앞 항목 uid 를 넘긴다(항목 배경과 같은 규칙).
SlideBackground? effectiveBackground(
  int uid,
  Map<int, SlideBackground> itemBackgrounds,
  Map<int, String> itemGroups,
  Map<String, GroupStyle> styles,
) => itemBackgrounds[uid] ?? styleFor(itemGroups[uid], styles).background;

/// 슬라이드 한 장의 배경 음악. [group] = 그 슬라이드 항목의 그룹 경로(자동 여백은 앞 항목의 것).
/// 맨 앞 빈 페이지는 음악 없음. 자체 미디어 페이지여도 음악은 그대로 돌려준다 — `SlidePageData` 가
/// `hold`(잠시 멈춤)를 실어 보낸다.
GroupMusic? groupMusicFor(
  String? group,
  Map<String, GroupStyle> styles, {
  bool leadingBlank = false,
}) => leadingBlank ? null : styleFor(group, styles).music;

/// 그룹 [from] 의 이름을 바꾸거나 옮겨 경로가 [to] 가 됐을 때(하위 키도 따라간다).
/// [to] 가 null 이면 그룹 풀기: [from] 키는 지우고 하위 키는 한 단 올라온다.
/// 옮긴 키가 이미 있으면 있던 쪽을 둔다.
Map<String, GroupStyle> renameStylePaths(
  Map<String, GroupStyle> styles,
  String from,
  String? to,
) {
  final parent = groupParent(from);
  String? moved(String key) {
    final rest = key.substring(from.length); // '' 또는 '/하위…'
    if (to != null) return '$to$rest';
    if (rest.isEmpty) return null;
    return parent == null ? rest.substring(1) : '$parent$rest';
  }

  final out = {
    for (final e in styles.entries)
      if (!isUnder(e.key, from)) e.key: e.value,
  };
  for (final e in styles.entries) {
    if (!isUnder(e.key, from)) continue;
    final key = moved(e.key);
    if (key != null) out.putIfAbsent(key, () => e.value);
  }
  return out;
}

/// 그룹 [path] 와 그 하위 그룹의 스타일을 지운다(그룹과 항목 삭제).
Map<String, GroupStyle> removeStylePaths(
  Map<String, GroupStyle> styles,
  String path,
) => {
  for (final e in styles.entries)
    if (!isUnder(e.key, path)) e.key: e.value,
};

/// 지금 쓰이는 그룹 경로([groupPaths], 항목 uid → 경로의 값들과 빈 그룹)와 그 상위에 없는 키·빈 스타일을 버린다.
Map<String, GroupStyle> pruneStyles(
  Map<String, GroupStyle> styles,
  Iterable<String> groupPaths,
) {
  final used = {
    for (final g in groupPaths)
      for (var n = 1; n <= groupDepth(g); n++) pathPrefix(g, n)!,
  };
  return {
    for (final e in styles.entries)
      if (used.contains(e.key) && !e.value.isEmpty) e.key: e.value,
  };
}
