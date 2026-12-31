import 'dart:convert';
import 'dart:io';

import '../../bible/domain/bible_text_search.dart';
import '../../bible/domain/bible_voice_parse.dart' show composeHangul;
import '../data/font_library.dart';
import '../domain/export_style.dart';
import '../domain/group_style.dart';
import '../domain/slide_media.dart';
import 'media_player_html.dart';
import 'page_clock_view.dart';
import 'slide_backdrop.dart';

/// 성경 '역본 나란히' 머리 정보: 제목(`이사야 19장 1~2절`)과 역본 이름표(본문·보조·추가, '' = 이름표 없음).
typedef BibleHeader = ({
  String title,
  String label,
  String subLabel,
  String extraLabel,
});

/// 성경 항목의 [BibleHeader]. 참조를 못 풀면 제목 = 참조 전체, 이름표는 모두 ''.
/// 보조·추가 이름표는 전역 역본([ExportStyle.bibleSubVersion]·`bibleExtraVersion`)이고 그 글이 비면 ''.
BibleHeader bibleHeaderFor({
  required String reference,
  required String subText,
  required String extraText,
  required ExportStyle style,
  required List<String> versions,
}) {
  final ref = parseBibleReference(reference, versions);
  if (ref == null) {
    return (title: reference, label: '', subLabel: '', extraLabel: '');
  }
  return (
    title: bibleDisplayTitle(ref.book, ref.chapter, ref.verses),
    label: composeHangul(ref.version),
    subLabel: subText.trim().isEmpty
        ? ''
        : composeHangul(style.bibleSubVersion),
    extraLabel: extraText.trim().isEmpty
        ? ''
        : composeHangul(style.bibleExtraVersion),
  );
}

class SlidePageData {
  const SlidePageData({
    required this.mainText,
    required this.englishText,
    this.extraText = '',
    this.title,
    required this.isBible,
    required this.pageIndex,
    required this.totalPages,
    required this.style,
    this.imagePath,
    this.media,
    this.mediaGroup,
    this.backdrop,
    this.bgm,
    this.originalOnly = false,
    this.bibleHeader,
    this.anim,
    this.clocks = const [],
  });

  /// 편집 페이지의 시계·타이머. 앱 화면은 그림 위에 바로 그리고, 발표 창에는 [SlideBackdrop.clocks] 로 간다.
  final List<PageClockEntry> clocks;

  /// 편집 페이지 단계로 한 칸 넘어갈 때만: 바탕 PNG + 움직이는 요소 층(`pageAnimJson`). 발표 창은 재생 뒤 [imagePath] 로 바꿔 끼운다.
  final Map<String, dynamic>? anim;

  final String mainText;
  final String englishText;

  /// 추가 보조 줄(관객 화면 세 번째 줄). 싱어 화면에는 보내지 않는다.
  final String extraText;
  final String? title;
  final bool isBible;

  /// 외부 PPT에서 구운 페이지 이미지. 지정되면 텍스트 대신 이 이미지만 표시된다.
  final String? imagePath;

  /// 이 페이지에서 재생할 동영상·음악·유튜브. 발표 창이 슬라이드 위 미디어 레이어로 띄운다.
  final SlideMedia? media;

  /// 미디어가 든 콘티 항목(uid). 같은 항목 안에서만 이어서 재생한다 — PPT 애니메이션 단계는
  /// 이어지고, 같은 동영상을 붙여 넣은 다음 항목은 처음부터 다시 튼다.
  final int? mediaGroup;

  /// 가사 뒤 배경 영상. 페이지 자체 미디어([media])가 있으면 쓰지 않는다.
  /// 발표 창에는 가사 PNG([SlideBackdrop.overlayPath])를 구운 뒤에만 실린다.
  final SlideBackdrop? backdrop;

  /// 그룹 배경 음악(`groupMusicFor`). 발표 창의 음악 레이어가 [media]·[backdrop] 과 따로 튼다.
  /// 이 페이지에 자체 미디어([media])가 있으면 `hold` 로 잠시 멈췄다가 다음 페이지에서 이어 간다.
  final GroupMusic? bgm;

  /// 원본만 보이기(발표 보기·설교자 화면). 보조·추가 보조 줄은 자리만 차지하고 안 보인다.
  /// 화면에 그릴 때만 쓰고 발표 창 JSON 에는 싣지 않는다.
  final bool originalOnly;

  /// 성경 '역본 나란히' 제목·이름표. 화면에 그릴 때만 쓰고 발표 창 JSON 에는 싣지 않는다(발표 창은 구운 PNG).
  final BibleHeader? bibleHeader;

  /// 발표 창에 실제로 보낼 배경 영상(가사 PNG 까지 준비된 것).
  SlideBackdrop? get _sentBackdrop =>
      media == null && backdrop?.overlayPath != null ? backdrop : null;

  /// 발표 창이 "같은 미디어"인지 가리는 값(같으면 이어서 재생). 미디어가 없으면 null.
  /// 배경 영상은 항목을 따지지 않는다 — 곡을 둘로 나눠도, 같은 영상 곡이 이어져도 이어서 튼다.
  String? get mediaKey =>
      media != null ? '${mediaGroup ?? ''}|${media!.key}' : _sentBackdrop?.key;
  final int pageIndex;
  final int totalPages;
  final ExportStyle style;

  /// 글만 바꾼 같은 페이지(미리보기 바로 고치기가 배경만 그리거나 크기를 잴 때).
  SlidePageData withText(String main, String sub, String extra) =>
      SlidePageData(
        mainText: main,
        englishText: sub,
        extraText: extra,
        title: title,
        isBible: isBible,
        pageIndex: pageIndex,
        totalPages: totalPages,
        style: style,
        backdrop: backdrop,
        bibleHeader: bibleHeader,
        clocks: clocks,
      );

  Map<String, dynamic> toJson() => {
    'main_text': mainText,
    'english_text': englishText,
    'extra_text': extraText,
    'title': title,
    'is_bible': isBible,
    'page_index': pageIndex,
    'total_pages': totalPages,
    'style': {
      ...style.toJson(),
      // 발표 창은 비율을 모른다 — 이 페이지의 보조·추가 보조 글자 크기(pt)를 계산해 싣는다.
      'english_font_size': style.subFontSizeFor(isBible: isBible),
      'extra_font_size': style.extraFontSizeFor(isBible: isBible),
      'font_files': FontLibrary.filesFor(style.fontFamily),
    },
    'image_path': imagePath,
    'media': media != null
        ? {
            ...media!.toJson(),
            'key': mediaKey,
            'html': mediaPlayerHtml(media!, windows: Platform.isWindows),
          }
        : _sentBackdrop?.toPageJson(style, windows: Platform.isWindows),
    'anim': ?anim,
    if (bgm != null) 'bgm': bgmJson(bgm!, hold: media != null),
  };

  /// 발표 창 `bgm` 칸. 네이티브는 key 가 같으면 그대로 두고 `hold` 가 바뀔 때만 `setBlack(hold)` 을 부른다.
  /// `kind`·`source` 는 Windows 가 음악 폴더를 가상 호스트로 잇는 데 쓴다.
  static Map<String, dynamic> bgmJson(GroupMusic bgm, {required bool hold}) => {
    'key': bgm.key,
    'kind': 'audio',
    'source': bgm.path,
    'fade_out': GroupMusic.fadeOut,
    'hold': hold,
    'html': mediaPlayerHtml(
      bgm.media,
      windows: Platform.isWindows,
      loop: true,
      volume: bgm.volume,
    ),
  };

  factory SlidePageData.fromJson(Map<String, dynamic> json) {
    return SlidePageData(
      mainText: (json['main_text'] as String?) ?? '',
      englishText: (json['english_text'] as String?) ?? '',
      extraText: (json['extra_text'] as String?) ?? '',
      title: json['title'] as String?,
      isBible: (json['is_bible'] as bool?) ?? false,
      pageIndex: (json['page_index'] as int?) ?? 0,
      totalPages: (json['total_pages'] as int?) ?? 0,
      style: ExportStyle.fromJson(json['style'] as Map<String, dynamic>),
      imagePath: json['image_path'] as String?,
      media: SlideMedia.fromJson(json['media']),
    );
  }

  String toJsonString() => jsonEncode(toJson());

  /// 같은 페이지에 배경 영상만 바꿔 끼운 것(가사 PNG 를 구운 뒤 발표 창에 보낼 때).
  SlidePageData withBackdrop(SlideBackdrop? value) =>
      _copy(imagePath: imagePath, backdrop: value);

  /// 같은 페이지를 구운 그림 [path] 로 보낼 때('역본 나란히' 성경 → 발표 창). 발표 창에 보내는 사본에만 쓴다.
  SlidePageData withImage(String path) =>
      _copy(imagePath: path, backdrop: backdrop);

  /// 발표 창에 보내는 사본에 효과([anim])를 싣는다.
  SlidePageData withAnim(Map<String, dynamic> value) =>
      _copy(imagePath: imagePath, backdrop: backdrop, anim: value);

  SlidePageData _copy({
    String? imagePath,
    SlideBackdrop? backdrop,
    Map<String, dynamic>? anim,
  }) => SlidePageData(
    mainText: mainText,
    englishText: englishText,
    extraText: extraText,
    title: title,
    isBible: isBible,
    pageIndex: pageIndex,
    totalPages: totalPages,
    style: style,
    imagePath: imagePath,
    media: media,
    mediaGroup: mediaGroup,
    backdrop: backdrop,
    bgm: bgm,
    originalOnly: originalOnly,
    bibleHeader: bibleHeader,
    anim: anim,
    clocks: clocks,
  );
}
