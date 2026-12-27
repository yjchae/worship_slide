import 'praise_song.dart';
import 'slide_media.dart';

sealed class StagingItem {
  const StagingItem();
  String get displayTitle;
  String get previewText;
}

class SongStagingItem extends StagingItem {
  SongStagingItem(this.song);
  final PraiseSong song;

  @override
  String get displayTitle => song.displayTitle;

  @override
  String get previewText =>
      song.pages.isEmpty ? '' : song.pages.first.replaceAll('\n', ' ');
}

class BibleStagingItem extends StagingItem {
  BibleStagingItem({
    required this.reference,
    required this.text,
    this.subText = '',
    this.extraText = '',
    this.verseRange = '',
  });

  /// 이 페이지의 절만 가리키는 참조(`개역개정 창세기 1:1-2`). 역본 바꾸기가 다시 푸는 값이다.
  final String reference;
  final String text;

  /// 여러 페이지로 나눠 담았을 때 함께 고른 절 전체(`1-10`). 한 페이지뿐이거나 옛 콘티면 ''.
  final String verseRange;

  /// 발표 화면·PPTX 제목. 나눠 담았으면 모든 페이지가 고른 범위 전체를 보인다(`개역개정 창세기 1:1-10`).
  String get slideTitle => verseRange.isEmpty
      ? reference
      : reference.replaceFirst(RegExp(r':[\d,-]+$'), ':$verseRange');

  BibleStagingItem copyWith({
    String? reference,
    String? text,
    String? subText,
    String? extraText,
  }) => BibleStagingItem(
    reference: reference ?? this.reference,
    text: text ?? this.text,
    subText: subText ?? this.subText,
    extraText: extraText ?? this.extraText,
    verseRange: verseRange,
  );

  /// 보조 역본 본문. 담을 때 확정되어 스냅샷처럼 남는다 (곡 가사와 같은 방식).
  final String subText;

  /// 추가 역본 본문(관객 화면 세 번째 줄). [subText] 와 같은 방식이다.
  final String extraText;

  @override
  String get displayTitle => reference;

  @override
  String get previewText =>
      text.length > 60 ? '${text.substring(0, 60)}…' : text;
}

/// 외부 PPT를 페이지별 이미지로 구워 넣은 항목. 디자인 설정을 타지 않고 원본 그대로 표시된다.
/// '이미지 페이지'(그림 파일을 `page_images/` 에 복사해 넣은 것)도 이 항목이다 — [sourceName] = 페이지 제목.
class ImageStagingItem extends StagingItem {
  const ImageStagingItem({
    required this.sourceName,
    required this.imagePaths,
    this.sourcePath,
  });

  final String sourceName;
  final List<String> imagePaths;

  /// 구운 원본 PPT/PDF 파일 경로. 원본을 열어 고친 뒤 다시 굽는 데 쓴다.
  /// 원본의 일부 페이지만 담은 항목(나누기·복사)은 다시 구우면 페이지가 어긋나므로 null.
  final String? sourcePath;

  @override
  String get displayTitle => sourceName;

  @override
  String get previewText => '${imagePaths.length}장';
}

/// 빈 페이지. [media] 가 있으면 동영상·음악·유튜브 페이지다 — 발표 창이 이 페이지
/// 위에 미디어를 띄운다(음악은 소리만이라 문구·배경이 그대로 보인다).
class BlankStagingItem extends StagingItem {
  const BlankStagingItem({
    this.mainText = '',
    this.englishText = '',
    this.extraText = '',
    this.media,
  });

  final String mainText;
  final String englishText;

  /// 추가 보조 줄(관객 화면 세 번째 줄).
  final String extraText;
  final SlideMedia? media;

  @override
  String get displayTitle => media?.label ?? '[ 빈 페이지 ]';

  @override
  String get previewText => mainText.replaceAll('\n', ' ');
}
