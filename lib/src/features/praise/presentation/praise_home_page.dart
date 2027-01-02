import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show AppExitResponse;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, mapEquals, setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';

// 가사 페이지 형식 함수는 lyrics_page_grid.dart 로 옮겼다. 예전처럼 이 파일에서도 보이게 둔다.
export 'lyrics_page_grid.dart'
    show encodePages, lyricsToEditText, normalizeEditableLyrics;

import '../../../app_colors.dart';
import '../../../app_theme.dart';
import '../../../features/bible/data/bible_repository.dart';
import '../../../features/bible/domain/bible_text_search.dart';
import '../../../features/bible/domain/bible_voice_parse.dart';
import '../../../features/bible/domain/bible_verse.dart';
import '../../../features/update/update_service.dart';
import '../data/app_logger.dart';
import '../data/export_style_store.dart';
import '../data/font_library.dart';
import '../data/offering_background_composer.dart';
import '../data/offering_design_store.dart';
import '../data/page_template_store.dart';
import '../data/sermon_design_store.dart';
import '../data/background_image_library.dart';
import '../data/libreoffice_installer.dart';
import '../data/obs_overlay_server.dart';
import '../data/obs_overlay_store.dart';
import '../data/praise_repository.dart';
import '../data/presenter_pin_store.dart';
import '../data/python_bridge.dart';
import '../data/screen_choice_store.dart';
import '../data/singer_web_server.dart';
import '../data/sync_service.dart';
import '../data/sync_store.dart';
import '../data/source_file_watcher.dart';
import '../data/speech_listener.dart';
import '../data/worship_conti_repository.dart';
import '../domain/chord_lyrics.dart';
import '../domain/conti_tree.dart';
import '../domain/worship_conti.dart';
import '../domain/export_style.dart';
import '../domain/group_style.dart';
import '../domain/obs_caption.dart';
import '../domain/offering_design.dart';
import '../domain/page_element.dart';
import '../domain/page_anim.dart';
import '../domain/page_clock.dart';
import '../domain/page_format.dart';
import '../domain/ppt_layout.dart';
import '../domain/praise_song.dart';
import '../domain/song_form.dart';
import '../domain/slide_background.dart';
import '../domain/slide_media.dart';
import '../domain/staging_item.dart';
import 'chord_key_controls.dart';
import 'chord_sheet_view.dart';
import 'background_image_gallery.dart';
import 'libreoffice_install_dialog.dart';
import 'lyrics_editor_dialog.dart';
import 'lyrics_overlay_renderer.dart';
import 'lyrics_page_grid.dart';
import 'obs_overlay_dialog.dart';
import 'offering_dialog.dart';
import 'offering_overlay_painter.dart';
import 'page_canvas.dart';
import 'page_clock_view.dart';
import 'page_to_free.dart';
import 'page_editor_dialog.dart';
import 'page_format_editor.dart';
import 'page_template_dialog.dart';
import 'page_timer_bar.dart';
import 'presenter_pin_dialog.dart';
import 'page_rich_text.dart' show pageFontFamilies;
import 'ppt_layout_dialog.dart';
import 'auto_advance_box.dart';
import 'auto_advance_timer.dart';
import 'presentation_timer.dart';
import 'singer_view_data.dart';
import 'slide_backdrop.dart';
import 'conti_group_widgets.dart';
import 'conti_insert_target.dart';
import 'conti_song_row.dart';
import 'conti_tree_widgets.dart';
import 'slide_group.dart';
import 'slide_inline_editor.dart';
import 'slide_page_data.dart';
import 'thumb_select.dart';
import 'preview_size.dart';
import 'slide_render_view.dart';
import 'style_fields.dart';
import 'slide_text_layout.dart';
import 'song_form_widgets.dart';
import 'cloud_conti_dialog.dart';
import 'conti_text_import_dialog.dart';
import 'sync_dialog.dart';
import 'heard_bubble.dart';

part 'canvas_workspace.dart';

// 곡(불변)마다 한 번만 계산한다 — 콘티 목록이 다시 그려질 때마다 페이지를 짝짓지 않게.
final _formSummaryCache = Expando<String>();

String _formSummary(PraiseSong song) => song.songForm == null
    ? ''
    : _formSummaryCache[song] ??= formOrderText([
        for (final p in song.pairedPages) p.labels,
      ]);

class PraiseHomePage extends StatefulWidget {
  const PraiseHomePage({super.key});

  @override
  State<PraiseHomePage> createState() => _PraiseHomePageState();
}

// 슬라이드 한 페이지 정보 (스테이징 아이템에서 펼쳐진 단위)
class _SlideInfo {
  const _SlideInfo({
    required this.stagingUid,
    required this.mainText,
    required this.englishText,
    this.extraText = '',
    required this.title,
    required this.isBible,
    required this.pageIndexInItem,
    this.isBlank = false,
    this.isAutoSpacer = false,
    this.imagePath,
    this.background,
    this.media,
    this.chordText = '',
    this.chordSong,
    this.pageFormat,
    this.formText = '',
    this.bibleHeader,
    this.pageReference = '',
    this.clocks = const [],
  });
  // 성경 페이지에 실제로 든 절의 참조. 제목([title])은 고른 범위 전체라 '제목' 찾기에서 같이 본다.
  final String pageReference;
  // 슬라이드 편집 페이지의 이 단계에 보이는 시계·타이머.
  final List<PageClockEntry> clocks;
  final int stagingUid;
  final String mainText;
  final String englishText;
  // 추가 보조 줄(관객 화면 세 번째 줄).
  final String extraText;
  final String? title;
  final bool isBible;
  final int pageIndexInItem; // 해당 아이템(곡/성경) 내의 페이지 인덱스
  final bool isBlank;
  // 곡/말씀 사이에 자동으로 삽입되는 여백 페이지. 별도 항목이 아니라
  // 앞 항목의 stagingUid를 그대로 빌려 쓰므로 수정 시 원본을 덮어쓰게 되어 편집 불가.
  final bool isAutoSpacer;
  // 외부 PPT에서 구운 페이지 이미지 경로. 있으면 텍스트 대신 이미지가 표시된다.
  final String? imagePath;
  // 이 슬라이드에만 적용되는 배경. null 이면 전역 디자인의 배경을 쓴다.
  final SlideBackground? background;
  // 동영상·음악·유튜브 페이지, 또는 동영상이 든 PPT 페이지.
  final SlideMedia? media;
  // 이 페이지 코드 글(조 바꾸기를 적용한 뒤), '' = 없음. 싱어·발표 보기 코드 악보만 쓴다 —
  // 관객 쪽 SlidePageData 로는 넘기지 않는다.
  final String chordText;
  // 코드 있는 곡 항목의 곡(조 묶음·조 배지용). 코드가 없으면 null.
  final PraiseSong? chordSong;
  // 이 페이지 글자 서식(색·크기). 관객 화면·미리보기·썸네일만 쓴다 — 싱어·휴대폰은 무시.
  final PageEntry? pageFormat;
  // 이 페이지 송폼 라벨 글(`V2,PC`). 발표 보기·싱어만 쓴다 — 관객 쪽 SlidePageData 로는 안 간다.
  final String formText;
  // 성경 '역본 나란히' 제목·이름표. 관객 화면·미리보기만 쓴다.
  final BibleHeader? bibleHeader;
  List<SectionLabel> get formLabels => labelsFromText(formText);

  /// 전역 [base] 위에 항목 배경과 이 페이지 서식을 입힌 스타일.
  ExportStyle styleOn(ExportStyle base, {bool formatted = true}) {
    final s = base.withBackground(background);
    return formatted ? s.withPageFormat(pageFormat, isBible: isBible) : s;
  }
}

/// 콘티 목록의 한 줄: 행 번호([ContiRow]) + 페이지 줄이면 슬라이드 번호와 쪽 번호.
typedef _ContiLine = ({int row, int? slide, int page});

/// 발표 보기에서 복사·옮기는 콘티 항목 하나: 새 항목 + 배경 + 이 항목에 담긴 원래 페이지들.
typedef _SlidePiece = ({
  StagingItem item,
  SlideBackground? background,
  PageFormat? format,
  List<_SlideInfo> pages,
  _SongSource? song,
});

/// 조각이 나온 곡: 그 곡(묶음이면 조각 전부)의 항목 uid 와, 보이는 페이지를 전부 담았는지. 곡이 아니면 null.
typedef _SongSource = ({List<int> uids, bool whole});

/// 발표 보기에서 방금 넣은 페이지 강조. [uids] 항목의 페이지(자동 여백 제외)에 [badge] 를 달고
/// 머리줄에 [label] 을 띄운다. [seq] 가 바뀌면 콘솔이 첫 강조 페이지로 스크롤한다.
class _InsertFlash {
  const _InsertFlash({
    required this.uids,
    required this.label,
    required this.badge,
    required this.icon,
    required this.seq,
  });
  final Set<int> uids;
  final String label;
  final String badge;
  final IconData icon;
  final int seq;
}

/// 발표 보기 성경 음성 검색 상태 줄에 보일 것.
class _VoiceState {
  const _VoiceState({
    required this.version,
    this.heard = '',
    this.message = '',
    this.isError = false,
    this.insertedUids = const [],
    this.label = '',
  });

  /// 지금 찾는 역본.
  final String version;

  /// 지금 들리는 말(중간 결과).
  final String heard;

  /// 마지막으로 한 일(넣음·못 찾음).
  final String message;
  final bool isError;

  /// 마지막으로 넣은 항목들(띄우기·되돌리기 대상)과 그 구절.
  final List<int> insertedUids;
  final String label;

  _VoiceState copyWith({String? heard}) => _VoiceState(
    version: version,
    heard: heard ?? this.heard,
    message: message,
    isError: isError,
    insertedUids: insertedUids,
    label: label,
  );
}

/// 저장한 콘티를 불러오는 방식: 작업 콘티 뒤에 붙이기 / 통째로 교체.
enum _ContiLoadMode { append, replace }

/// 음성 넣기 직전(또는 직후) 콘티 상태. `_insertItemsAfterSlide` 가 곡·PPT 를 나누며 바꾸는 것만 담는다.
class _VoiceUndo {
  _VoiceUndo.capture(_PraiseHomePageState s)
    : items = List.of(s._stagingItems),
      noSpacer = Set.of(s._noSpacerUids),
      itemGroups = Map.of(s._itemGroups),
      songParts = Map.of(s._songParts),
      emptyGroups = List.of(s._emptyGroups),
      backgrounds = Map.of(s._itemBackgrounds),
      groupStyles = Map.of(s._groupStyles),
      formats = Map.of(s._itemFormats),
      notes = Map.of(s._slideNotes),
      deleted = Set.of(s._deletedSlideKeys),
      mediaGroups = Map.of(s._mediaGroups);

  final List<({int uid, StagingItem item})> items;
  final Set<int> noSpacer;
  final Map<int, String> itemGroups;
  final Map<int, int> songParts;
  final List<String> emptyGroups;
  final Map<int, SlideBackground> backgrounds;
  final Map<String, GroupStyle> groupStyles;
  final Map<int, PageFormat> formats;
  final Map<String, String> notes;
  final Set<String> deleted;
  final Map<int, int> mediaGroups;

  /// 넣을 때 기준이 된 페이지(그 바로 뒤에 넣었다). 되돌린 뒤 관객 화면이 돌아갈 곳.
  int slideIndex = 0;

  /// 넣은 직후 상태. 지금이 이것과 하나라도 다르면(그 사이 메모·지우기·배경 등을 고침) 통째로 되돌리지 않는다.
  _VoiceUndo? after;

  bool _sameAs(_VoiceUndo o) {
    if (items.length != o.items.length) return false;
    for (var i = 0; i < items.length; i++) {
      if (items[i].uid != o.items[i].uid ||
          !identical(items[i].item, o.items[i].item)) {
        return false;
      }
    }
    return setEquals(noSpacer, o.noSpacer) &&
        mapEquals(itemGroups, o.itemGroups) &&
        mapEquals(songParts, o.songParts) &&
        listEquals(emptyGroups, o.emptyGroups) &&
        mapEquals(backgrounds, o.backgrounds) &&
        mapEquals(groupStyles, o.groupStyles) &&
        mapEquals(formats, o.formats) &&
        mapEquals(notes, o.notes) &&
        setEquals(deleted, o.deleted) &&
        mapEquals(mediaGroups, o.mediaGroups);
  }

  /// 되돌렸으면 true. setState 안에서 부른다.
  bool restore(_PraiseHomePageState s) {
    final expected = after;
    if (expected == null || !_VoiceUndo.capture(s)._sameAs(expected)) {
      return false;
    }
    s._stagingItems
      ..clear()
      ..addAll(items);
    s._noSpacerUids
      ..clear()
      ..addAll(noSpacer);
    s._itemGroups
      ..clear()
      ..addAll(itemGroups);
    s._songParts
      ..clear()
      ..addAll(songParts);
    s._pruneExpandedSongs();
    s._emptyGroups
      ..clear()
      ..addAll(emptyGroups);
    s._itemBackgrounds
      ..clear()
      ..addAll(backgrounds);
    s._groupStyles = Map.of(groupStyles);
    s._missingBgm = _PraiseHomePageState._missingMusicOf(s._groupStyles);
    s._itemFormats
      ..clear()
      ..addAll(formats);
    s._slideNotes
      ..clear()
      ..addAll(notes);
    s._deletedSlideKeys
      ..clear()
      ..addAll(deleted);
    s._mediaGroups
      ..clear()
      ..addAll(mediaGroups);
    return true;
  }
}

// 자동 저장 비교용 작업 콘티 원래 상태.
typedef _AutosaveState = ({
  List<({int uid, StagingItem item})> items,
  Set<String> deleted,
  Map<String, String> notes,
  Map<int, SlideBackground> backgrounds,
  Set<int> noSpacer,
  Map<int, String> groups,
  Map<int, int> songParts,
  Map<String, GroupStyle> groupStyles,
  Map<int, PageFormat> formats,
  String? linkedUid,
});

class _PraiseHomePageState extends State<PraiseHomePage>
    with TickerProviderStateMixin {
  static const MethodChannel _savePanelChannel = MethodChannel(
    'worship_slides/save_panel',
  );
  static const MethodChannel _presentationChannel = MethodChannel(
    'worship_slides/presentation',
  );
  static const MethodChannel _mainPresentationChannel = MethodChannel(
    'worship_slides/presentation_main',
  );
  static const ExportStyle _defaultStyle = ExportStyle(
    fontSize: 30,
    bibleFontSize: 30,
    backgroundColor: Color(0xFF1B1B1B),
    textColor: Colors.white,
    bibleTextColor: Colors.white,
    textPosition: VerticalTextPosition.middle,
    bibleTextPosition: VerticalTextPosition.middle,
    lyricsTextAlign: HorizontalPosition.center,
    bibleTextAlign: HorizontalPosition.center,
    includeEnglishLyrics: true,
    englishTextColor: Color(0xFFFFF176),
    showSongTitle: false,
    showBibleTitle: false,
    titleFontSize: 14,
    bibleTitleFontSize: 14,
    titleTextColor: Color(0xB3FFFFFF),
    bibleTitleTextColor: Color(0xB3FFFFFF),
    titleHorizontalPosition: HorizontalPosition.right,
    titleVerticalPosition: VerticalTextPosition.bottom,
    bibleTitleHorizontalPosition: HorizontalPosition.right,
    bibleTitleVerticalPosition: VerticalTextPosition.bottom,
  );

  final PraiseRepository _repository = PraiseRepository();
  // 구글 드라이브(관리자가 건넨 접속 키)로 여러 PC 의 찬양을 맞추고 콘티를 주고받는다(모두 손으로).
  final SyncService _sync = SyncService();
  final PythonBridge _pythonBridge = PythonBridge();
  final ExportStyleStore _styleStore = ExportStyleStore();
  final OfferingDesignStore _offeringStore = OfferingDesignStore();
  final ScreenChoiceStore _screenStore = ScreenChoiceStore();
  // 관객·싱어 창을 띄울 모니터. null = 자동.
  ScreenChoice? _audienceScreen;
  ScreenChoice? _singerScreen;
  final OfferingBackgroundComposer _offeringComposer =
      OfferingBackgroundComposer();
  final BackgroundImageLibrary _backgroundImages = BackgroundImageLibrary();
  final BackgroundImageLibrary _backgroundVideos =
      const BackgroundImageLibrary.videos();
  // 배경 영상 위에 얹을 가사 PNG.
  final LyricsOverlayRenderer _lyricsOverlays = LyricsOverlayRenderer();
  final BibleRepository _bibleRepository = BibleRepository();

  // 발표 보기 성경 음성 검색. null = 꺼짐. 켜 두는 동안 계속 듣는다.
  final SpeechListener _speech = SpeechListener();
  final ValueNotifier<_VoiceState?> _voice = ValueNotifier(null);
  // 들린 말 말풍선(성경 음성 검색과 따로 켠다, 마이크는 같이 쓴다). 2차(싱어 전송)도 이 값을 읽는다.
  final ValueNotifier<HeardBubble?> _bubble = ValueNotifier(null);
  bool _bubbleOn = false;
  bool _micOpen = false;
  Future<String?>? _micStart;
  int _bubbleSeq = 0;
  Timer? _bubbleTimer;
  List<String> _voiceVersions = const [];
  // 이어 말하기("17절")·역본은 켤 때마다 새로 시작한다.
  String _voiceVersion = '';
  int? _voiceBook;
  int? _voiceChapter;
  // 같은 구절을 여러 번 말해도 한 번만 넣는다(구절 → 넣은 시각).
  final Map<String, DateTime> _voiceRecent = {};
  // 역본마다 책 이름(말할 때마다 3만여 절을 다시 훑지 않게).
  final Map<String, List<String>> _voiceBooks = {};
  // 들은 마디를 하나씩 차례로 처리한다(빨리 연달아 와도 순서·중복 검사가 꼬이지 않게).
  Future<void> _voiceQueue = Future.value();
  // 마지막으로 음성으로 넣은 항목과 그때 보던 페이지. 페이지를 안 넘기고 또 말하면 그 뒤에 잇는다
  // (안 그러면 둘째 구절이 첫째 앞에 들어가 순서가 뒤집힌다).
  ({String currentKey, int lastUid})? _voiceChain;
  // 마지막 넣기 직전 콘티 상태. 되돌리기 때 곡을 나눈 것까지 되돌린다.
  _VoiceUndo? _voiceUndo;
  // 마지막 끌어 옮기기 직전 콘티(되돌리기용). 옮기기 직후 상태(after)와 지금이 같을 때만 통째로 되돌린다.
  _VoiceUndo? _moveUndo;
  // 옮기기 직전 관객 화면이 보던 페이지 키. 되돌린 뒤 돌아갈 곳.
  String? _moveUndoSlideKey;
  String _moveUndoDoneText = '페이지 옮기기를 되돌렸습니다.';
  // 발표 보기에서 방금 붙여 넣거나 옮기거나 음성으로 넣은 페이지(8초 강조). seq 가 바뀌면 그 자리로 스크롤한다.
  _InsertFlash? _insertFlash;
  Timer? _insertFlashTimer;
  // 편집 탭에서 끌어 놓아 방금 담은 항목(잠깐 강조).
  Set<int> _contiFlashUids = const {};
  Timer? _contiFlashTimer;
  int _insertFlashSeq = 0;
  final WorshipContiRepository _contiRepository = WorshipContiRepository();
  final TextEditingController _searchController = TextEditingController();
  final UpdateService _updateService = UpdateService();
  final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  UpdateInfo? _pendingUpdate;
  bool _isDownloadingUpdate = false;
  double _updateProgress = 0.0;
  bool _isCheckingUpdate = false;

  List<PraiseSong> _songs = const [];
  bool _searchInTitle = true;
  bool _searchInLyrics = true;
  final List<({int uid, StagingItem item})> _stagingItems = [];
  int _nextUid = 0;
  int? _previewStagingUid;
  // 콘티 목록 다중 선택(⌘/Ctrl·Shift+클릭). 미리보기 항목([_previewStagingUid])이 안에 있을 때만 쓴다.
  final Set<int> _stagingSelected = {};
  int? _stagingAnchor;
  bool _showResources = false;
  bool _showWorkspaceInspector = false;
  bool _showCompactConti = false;
  late final TabController _resourceTabController;
  PraiseSong? _resourceSong;
  BibleVerse? _resourceVerse;
  ({int uid, int page})? _workspacePage;
  bool _isRibbonCollapsed = true;
  final _designRibbonKey = GlobalKey<_DesignRibbonState>();
  bool _isStagingCollapsed = false;
  // 최상위 탭: 0 편집(콘티·검색·디자인), 1 발표 보기
  late final TabController _mainTabController;

  /// 발표 중 준비 화면을 한 번이라도 눌렀는지 — 그때부터 ←/→ 는 관객 화면이 아니라 미리보기를 옮긴다.
  /// 탭을 옮기면 풀린다.
  bool _preparationFocused = false;
  final Map<String, String> _slideNotes = {};
  // 발표자 휴대폰(리모컨)에 띄운 메시지. 페이지와 무관하고 콘티에 저장하지 않는다.
  // 알림처럼 보낸 지 60초 뒤 비운다(_messageTimer). id 는 보낼 때마다 올려 같은 글도 다시 뜨게 한다.
  String _presenterMessage = '';
  int _presenterMessageId = 0;
  Timer? _messageTimer;
  // 콘티 항목별 배경 오버라이드. 키는 항목 uid. 없는 항목은 전역 배경을 쓴다.
  // (헌금송만 다른 배경으로 띄우는 등 "일부만 다르게" 하기 위한 것)
  final Map<int, SlideBackground> _itemBackgrounds = {};
  // 그룹 경로 → 그룹 배경·배경 음악(group_style.dart). 항목 배경이 없는 항목은 그룹(하위 > 상위) 배경을 쓴다.
  // 경로가 바뀌는 곳(이름 바꾸기·풀기·삭제·그룹째 옮기기·뒤에 붙이기)에서 키를 따라 바꾼다.
  Map<String, GroupStyle> _groupStyles = {};
  // 지금 그룹 스타일 중 파일이 없는 배경 음악 경로. 창을 닫을 때·콘티를 불러올 때 한 번 본다(머리줄·발표 보기 칩 표시용).
  Set<String> _missingBgm = {};
  // 발표 보기 '배경 음악' 칩: 사용자가 멈췄는지. 발표 창에 보낸 음악(key)이 바뀌면 풀린다.
  bool _bgmPaused = false;
  String? _sentBgmKey;
  final Set<String> _bgmMissingLogged = {};
  // 콘티 항목별 페이지 글자 서식(색·크기, 키 = 페이지 글 해시). 저장·불러오기·PPTX 대상.
  final Map<int, PageFormat> _itemFormats = {};
  // 뒤 자동 여백을 뺀 항목 uid(곡 중간 붙여 넣기, 여백 페이지 삭제). 저장·PPTX 에도 실린다.
  final Set<int> _noSpacerUids = {};
  // 항목 uid → 그룹 이름(시작곡·말씀 …). 같은 이름이 이어진 항목이 한 그룹이다. 저장·불러오기 대상.
  final Map<int, String> _itemGroups = {};
  // 항목 uid → 곡 묶음 번호(나뉜 곡을 한 곡으로 본다). 떨어져 나간 조각의 번호도 남으므로 늘 songRuns 로 본다.
  final Map<int, int> _songParts = {};
  // 콘티 목록에서 조각까지 펼친 묶음 번호. 이 실행 동안만.
  final Set<int> _expandedSongs = {};
  // 콘티 목록에서 페이지까지 펼친 항목 uid. 이 실행 동안만.
  final Set<int> _expandedItems = {};
  // 콘티 목록에서 고른 페이지(슬라이드 키)와 Shift 범위의 기준. 늘 [_selectedPages] 로 본다.
  final Set<String> _markedPages = {};
  String? _pageAnchor;
  // 묶기·풀기 뒤 포커스를 옮길 줄(그 곡 줄의 화살표 또는 풀린 첫 줄).
  final FocusNode _songFocus = FocusNode();
  int? _songFocusUid;
  // 콘티 폴더 트리: 아직 항목이 없는 그룹 이름(저장하면 사라진다)과 접힌 그룹 키(groupKey). 둘 다 이 실행 동안만.
  final List<String> _emptyGroups = [];
  final Set<String> _collapsedGroups = {};
  // 이름을 그 자리에서 고치는 중인 그룹 키(없으면 null). _editingNew = 방금 만든 그룹.
  String? _editingGroupKey;
  bool _editingNew = false;
  // 헌금송 기본 디자인(배경·은행·계좌). 항목에 적용할 때 여기서 시작해 높낮이만 곡마다 맞춘다.
  OfferingDesign _offeringDesign = const OfferingDesign();
  // offering_design.json 이 있으면(한 번이라도 등록했으면) true. 배경·계좌 없이 등록해도 된다.
  bool _offeringRegistered = false;
  // 설교 제목 페이지 기본 디자인. 마지막으로 쓴 디자인을 다음 설교 페이지가 이어받는다.
  final SermonDesignStore _sermonStore = SermonDesignStore();
  SlideBackground? _sermonDesign;
  // 페이지 틀(예배 시작·광고·생일자). '새 페이지 추가'·틀 배경 칩이 쓴다. 넣을 때 복사한다.
  final PageTemplateStore _templateStore = PageTemplateStore();
  List<PageTemplate> _pageTemplates = const [];
  // 틀 파일이 깨져 기본 틀로 시작했는지(관리 창이 알린다, 저장하면 풀린다).
  bool _templatesBroken = false;
  PresenterPointerMode _pointerMode = PresenterPointerMode.off;
  double _pointerSize = 100;
  // 관객 화면 확대. 확대 영역은 슬라이드와 같은 비율이라 크기 하나(가로 비율)면 된다.
  bool _isZoomOn = false;
  double _zoomScale = 0.45; // 영역 폭 / 슬라이드 폭 → 실제 배율은 1/이 값
  Offset _zoomCenter = const Offset(0.5, 0.5);
  // 콘솔이 트리에서 빠져도 남아야 하는 값들 (경과 시간, 분할 비율 등)
  final PresenterViewState _presenterView = PresenterViewState();
  double? _workspaceContiWidth;
  String _slideJumpBuffer = '';

  String? _selectedFolder;
  bool _isImporting = false;
  bool _isBibleImporting = false;
  bool _isExporting = false;
  int _storedCount = 0;
  int _bibleVerseCount = 0;
  int _bibleDataRevision = 0;
  // 다국어 선택지. 곡 임포트·성경 임포트 때 다시 읽는다.
  List<String> _subLanguages = const [PraiseRepository.defaultSubLanguage];
  List<String> _bibleVersions = const [];
  // 역본 → 책 수. 66권인 역본만 발표 보기에서 본문 역본으로 바꿀 수 있다(mapBookName 이 같은 순서를 가정).
  Map<String, int> _bibleBookCounts = const {};
  bool _switchingBible = false;
  int _importTotalCount = 0;
  int _importSavedCount = 0;
  String? _importStatusText;
  ExportStyle _style = _defaultStyle;
  // 작업 중인 콘티가 이어진 저장본(불러온·저장한 시점의 스냅샷). id 는 다시 받으면 바뀌므로 uid 로만 찾는다.
  WorshipConti? _linkedConti;
  // 불러올 때 빠진 항목 수. 덮어쓰면 저장본에서도 사라지므로 저장 창이 경고한다.
  int _linkedMissing = 0;
  // 작업 콘티 자동 저장: 화면이 바뀌면(setState) 첫 변경 3초 뒤 한 번. 켤 때 되살리기를 묻기 전엔 쓰지 않는다
  // (빈 작업 콘티가 지난 자동 저장본을 지우지 않게).
  bool _autosaveReady = false;
  Timer? _autosaveTimer;
  Future<void> _autosaveRun = Future.value();
  // 마지막으로 쓴 상태(같으면 다시 안 쓴다).
  _AutosaveState? _autosaveLast;
  // 저장 스낵바에서 시작한 올리기가 도는 중(겹쳐 시작하지 않게).
  bool _isUploadingSaved = false;

  // 발표 모드
  int _currentSlideIndex = 0;
  bool _isPresentationOpen = false;
  bool _isBlackout = false;
  // 싱어용 화면(현재 + 다음 페이지). 발표 창과 따로 뜨는 두 번째 네이티브 창이다.
  bool _isSingerOpen = false;
  // 같은 망 휴대폰용 싱어 화면(웹). 발표를 끝내면 같이 끈다.
  final SingerWebServer _singerWeb = SingerWebServer();
  // OBS '브라우저' 소스용 자막 서버. 싱어 서버와 달리 포트·키가 고정이고 앱이 켜져 있는 동안 상시.
  final ObsOverlayServer _obs = ObsOverlayServer();
  final ObsOverlayStore _obsStore = ObsOverlayStore();
  ObsOverlayConfig _obsConfig = const ObsOverlayConfig();
  // 'OBS 자막 잠시 숨기기'(실행 동안만, 저장 안 함).
  final ValueNotifier<bool> _obsHidden = ValueNotifier(false);
  bool _obsSyncScheduled = false;
  Timer? _obsSaveTimer;
  final _presenterPinStore = PresenterPinStore();
  // 창을 닫아 앱이 끝날 때는 dispose 가 불리지 않는다. 그대로 두면 cloudflared 터널 프로세스가
  // 앱 밖에 남으므로 종료 요청 때 끈다. 이 신호가 안 오는 경우(강제 종료, Windows 에서 발표 창이
  // 열린 채 닫기 등)는 다음 시작 때 [SingerWebServer.killLeftoverTunnel] 이 치운다.
  late final AppLifecycleListener _exitListener;

  // '원본 열어 수정' 으로 연 PPT 가 저장되면 다시 굽는다.
  late final SourceFileWatcher _sourceWatcher = SourceFileWatcher(
    onChanged: (path) => unawaited(_reloadImageSource(path, automatic: true)),
  );
  // 같은 파일을 겹쳐 굽지 않게 지금 굽고 있는 원본 경로.
  final Set<String> _reloadingSources = {};
  // 굽는 동안 또 저장된 원본. 끝나면 한 번 더 굽는다.
  final Set<String> _reloadAgainSources = {};
  final Set<String> _deletedSlideKeys = {};
  // 발표 보기에서 복사한 페이지. 복사하는 순간의 내용을 콘티 항목으로 떠 둔다.
  List<_SlidePiece> _slideClipboard = const [];
  // 옮기거나 나누느라 새 uid 를 받은 항목 → 원래 미디어 묶음. 발표 창의 미디어 키가 같게 남아
  // 재생 중인 동영상을 처음부터 다시 틀지 않는다. 없으면 uid 자신이 묶음이다.
  final Map<int, int> _mediaGroups = {};

  final List<Color> _swatches = const [
    Color(0xFF1B1B1B),
    Color(0xFF121212),
    Color(0xFF0F4C5C),
    Color(0xFF0B132B),
    Color(0xFF5F0F40),
    Color(0xFF2D1E2F),
    Color(0xFF445D48),
    Color(0xFFF4F1EA),
    Color(0xFFFFFFFF),
  ];

  final List<Color> _textSwatches = const [
    Colors.white,
    Colors.black,
    Color(0xFFE3F2FD),
    Color(0xFFFFF176),
    Color(0xFFFFCDD2),
    Color(0xFFFFF8E1),
    Color(0xFFC8E6C9),
    Color(0xFFD1C4E9),
  ];

  // 발표 단축키를 받는 노드. autofocus 로 뺏지 않고, 단축키가 눌렸는데 포커스가 밖에 있으면
  // 그때 가져온다([_pullFocusToPresenter]).
  // Focus 가 아니라 FocusScope 인 이유: 검색창에서 포커스가 빠지면(다른 곳 클릭 등)
  // 포커스가 "가장 가까운 상위 스코프"로 돌아오는데, 그게 이 노드여야 단축키가 계속 먹는다.
  final FocusScopeNode _presentationFocusNode = FocusScopeNode(
    debugLabel: 'presentation-shortcuts',
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    // 말풍선(토크백)은 기본 꺼짐 — 시작하자마자 음성 인식 권한을 묻지 않도록 버튼을 눌러야 켜진다.
    // 일시정지·리셋·목표를 바꾸면 싱어 화면(네이티브·휴대폰)도 바로 맞춘다.
    _presenterView.timer.addListener(_sendSingerView);
    _presenterView.autoAdvance.onElapsed = _autoAdvanceSlide;
    _singerWeb.running.addListener(_clearMessageIfServerOff);
    _exitListener = AppLifecycleListener(
      onExitRequested: () async {
        // 무슨 일이 있어도 앱은 닫혀야 한다.
        await Future.wait([
          // 바뀐 게 없으면 진행 중인 쓰기(_autosaveRun)를 돌려주므로 그것도 기다린다.
          if (_autosaveReady) _autosaveNow(),
          _singerWeb.stop(),
          _obs.stop(),
          if (_obsSaveTimer?.isActive ?? false) _obsStore.save(_obsConfig),
        ]).timeout(const Duration(seconds: 3)).catchError((_) => <void>[]);
        return AppExitResponse.exit;
      },
    );
    unawaited(SingerWebServer.killLeftoverTunnel());
    _singerWeb.onControl = _handleRemoteControl;
    _singerWeb.thumbnailer = _phoneThumbnail;
    _obsHidden.addListener(_syncObs);
    unawaited(_initObs());
    // 탭 전환에 애니메이션을 쓰지 않는다. TabBarView(PageView) 의 전환 애니메이션이
    // 중간에 멈추면(발표 창이 뜨면서 메인 창이 가려지는 등으로 프레임이 끊길 때)
    // 내부 카운터가 0으로 안 돌아와 탭이 영영 안 넘어간다.
    _mainTabController = TabController(
      length: 2,
      vsync: this,
      animationDuration: Duration.zero,
    )..addListener(_onMainTabChanged);
    _resourceTabController = TabController(
      length: 2,
      vsync: this,
      animationDuration: Duration.zero,
    )..addListener(_onResourceTabChanged);
    _loadSongs();
    _repository.onSongsChanged = _sync.markLocalChanged;
    // 자동으로 하는 건 켤 때 한 번 서버를 보는 것뿐이다.
    // 지난 작업 콘티 되살리기를 먼저 묻는다(동기화 알림 창과 겹치지 않게).
    final restored = _offerAutosaveRestore();
    _sync.load().then((_) => restored).then((_) => _checkServerOnStartup());
    // 기본 틀 배경 = 전역 배경이라 스타일을 읽은 뒤에.
    _loadSavedStyle().whenComplete(() async {
      ({List<PageTemplate> templates, bool broken}) loaded;
      try {
        loaded = await _templateStore.load(_style);
      } catch (e, st) {
        await AppLogger.instance.error('[template] 틀 읽기 실패', e, st);
        loaded = (templates: defaultPageTemplates(_style), broken: true);
      }
      if (!mounted) return;
      setState(() {
        _pageTemplates = loaded.templates;
        _templatesBroken = loaded.broken;
      });
    });
    _loadOfferingDesign();
    _sermonStore.load().then((v) {
      if (mounted && v != null) setState(() => _sermonDesign = v);
    });
    _screenStore.load().then((v) {
      if (!mounted) return;
      setState(() {
        _audienceScreen = v.$1;
        _singerScreen = v.$2;
      });
    });
    _loadBibleCount();
    _loadSubLanguages();
    _searchController.addListener(_loadSongs);
    _checkForUpdates(isStartup: true);
    HardwareKeyboard.instance.addHandler(_handleStartKey);
    HardwareKeyboard.instance.addHandler(_pullFocusToPresenter);
    HardwareKeyboard.instance.addHandler(_handleContiDeleteKey);
    HardwareKeyboard.instance.addHandler(_handleUndoKey);
    _mainPresentationChannel.setMethodCallHandler((call) async {
      if (!mounted) return null;
      switch (call.method) {
        case 'presentationClosed':
          // 발표가 끝나면 싱어 화면도 같이 닫는다.
          await _closeSingerWindow();
          if (mounted) setState(_resetPresentationState);
        case 'singerClosed':
          setState(() => _isSingerOpen = false);
        case 'mediaState':
          _mediaPlayback.value = MediaPlayback.tryParse(call.arguments);
        case 'singerKey':
          // 싱어 화면을 클릭해 포커스가 그쪽에 가 있어도 넘기기는 되게 한다.
          if (call.arguments == 'next') {
            await _nextSlide();
          } else if (call.arguments == 'prev') {
            await _prevSlide();
          }
      }
      return null;
    });
  }

  void _onMainTabChanged() {
    _preparationFocused = false;
    // 성경 음성 검색은 발표 보기에서만 쓴다.
    if (_mainTabController.index != 1 && _voice.value != null) _stopVoice();
    // 발표 전 번호 입력은 발표 보기에서만 보이므로 탭을 떠나면 버린다.
    if (!_isPresentationOpen) _slideJumpBuffer = '';
    if (mounted) setState(() {});
  }

  // 이 화면의 상태는 모두 setState 를 지나므로 여기서 자동 저장을 건다.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // 첫 변경 3초 뒤 그때 상태를 쓴다(계속 바뀌어도 밀리지 않게 다시 잡지 않는다).
    if (!_autosaveReady || (_autosaveTimer?.isActive ?? false)) return;
    _autosaveTimer = Timer(const Duration(seconds: 3), _autosaveNow);
  }

  _AutosaveState _autosaveState() => (
    items: List.of(_stagingItems),
    deleted: Set.of(_deletedSlideKeys),
    notes: Map.of(_slideNotes),
    backgrounds: Map.of(_itemBackgrounds),
    noSpacer: Set.of(_noSpacerUids),
    groups: Map.of(_itemGroups),
    songParts: Map.of(_songParts),
    groupStyles: Map.of(_groupStyles),
    formats: Map.of(_itemFormats),
    linkedUid: _linkedConti?.uid,
  );

  /// 작업 콘티를 자동 저장본에 쓴다. 겹치지 않게 차례로, 실패해도 조용히(로그만).
  Future<void> _autosaveNow() {
    _autosaveTimer?.cancel();
    // 콘티와 상관없는 화면 변화(검색·탭·마우스 올림)면 쓰지 않는다. 원래 상태로 비교한다 —
    // 항목은 바뀔 때 새 객체가 되고, 저장용 값(_effectiveStagingItems)은 부를 때마다 새로 만들어질 수 있다.
    final raw = _autosaveState();
    final last = _autosaveLast;
    if (last != null &&
        listEquals(last.items, raw.items) &&
        setEquals(last.deleted, raw.deleted) &&
        mapEquals(last.notes, raw.notes) &&
        mapEquals(last.backgrounds, raw.backgrounds) &&
        setEquals(last.noSpacer, raw.noSpacer) &&
        mapEquals(last.groups, raw.groups) &&
        mapEquals(last.songParts, raw.songParts) &&
        mapEquals(last.groupStyles, raw.groupStyles) &&
        mapEquals(last.formats, raw.formats) &&
        last.linkedUid == raw.linkedUid) {
      return _autosaveRun;
    }
    _autosaveLast = raw;
    final items = _effectiveStagingItems;
    final notes = _effectiveSlideNotes;
    final backgrounds = savedBackgrounds(
      _stagingItems,
      _itemBackgrounds,
      _deletedSlideKeys,
    );
    final noSpacer = raw.noSpacer;
    final groups = raw.groups;
    final songParts = raw.songParts;
    final groupStyles = raw.groupStyles;
    final formats = _liveFormats(items);
    final linkedUid = raw.linkedUid;
    return _autosaveRun = _autosaveRun.then((_) async {
      try {
        await _contiRepository.saveAutosave(
          items,
          notes: notes,
          backgrounds: backgrounds,
          noSpacerUids: noSpacer,
          itemGroups: groups,
          songParts: songParts,
          groupStyles: groupStyles,
          pageFormats: formats,
          linkedUid: linkedUid,
        );
      } catch (e, st) {
        _autosaveLast = null; // 다음 변경 때 다시 쓴다
        await AppLogger.instance.error('[autosave] 작업 콘티 자동 저장 실패', e, st);
      }
    });
  }

  /// 켤 때: 자동 저장본이 있으면 되살릴지 묻는다(정상 종료여도 — 저장 안 하고 끈 콘티도 살린다).
  Future<void> _offerAutosaveRestore() async {
    // 위젯 테스트는 실행 파일 옆 DB 하나를 같이 써서, 켜 두면 앞 테스트 콘티가 다음 테스트에 되살아난다.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final saved = await _contiRepository.loadAutosave(_nextUid);
      if (saved == null || !mounted) return;
      final t = saved.savedAt;
      final when =
          '${t.month}/${t.day} ${t.hour < 12 ? '오전' : '오후'} '
          '${(t.hour % 12 == 0 ? 12 : t.hour % 12)}:${t.minute.toString().padLeft(2, '0')}';
      final count =
          contiNumbers(
            [for (final e in saved.result.items) e.uid],
            saved.result.itemGroups,
            saved.result.songParts,
          ).lastOrNull ??
          0;
      final restore = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('지난번 작업하던 콘티가 있습니다'),
          content: Text(
            '항목 $count개 · 마지막 저장 $when\n'
            '되살리지 않으면 이 작업 내용은 지워집니다. 저장한 콘티는 그대로 남습니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('버리기'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('되살리기'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (restore != true) {
        await _contiRepository.clearAutosave();
        return;
      }
      // 묻는 사이 손으로 담은 게 있으면 덮지 않는다.
      if (_stagingItems.isNotEmpty) return;
      final linked = saved.linkedUid == null
          ? null
          : (await _contiRepository.contisByUid())[saved.linkedUid];
      if (!mounted) return;
      final r = saved.result;
      _replaceConti(
        r.items,
        noSpacerUids: r.noSpacerUids,
        itemGroups: r.itemGroups,
        songParts: r.songParts,
        groupStyles: r.groupStyles,
        notes: r.notes,
        backgrounds: r.backgrounds,
        formats: r.pageFormats,
        linked: linked,
        missing: r.missingCount,
      );
      unawaited(_restoreOfferingBackgrounds());
      unawaited(_restoreFreePages());
    } catch (e, st) {
      await AppLogger.instance.error('[autosave] 자동 저장본 되살리기 실패', e, st);
    } finally {
      // 지금 상태를 기준으로 둔다 — 실제로 바뀌어야 쓴다. 되살리기가 실패해도 빈 작업 콘티가
      // 첫 화면 변화에 저장본을 지우지 않고, 되살린 직후 같은 내용을 다시 쓰지도 않는다.
      _autosaveLast = _autosaveState();
      _autosaveReady = true;
    }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _insertFlashTimer?.cancel();
    _contiFlashTimer?.cancel();
    _bubbleTimer?.cancel();
    _speech.stop();
    _bubble.dispose();
    _voice.dispose();
    _presenterView.timer.removeListener(_sendSingerView);
    _singerWeb.running.removeListener(_clearMessageIfServerOff);
    _presenterView.timer.dispose();
    _presenterView.autoAdvance.dispose();
    _exitListener.dispose();
    _mediaPlayback.dispose();
    _pageTimers.dispose();
    _remoteSyncTimer?.cancel();
    _messageTimer?.cancel();
    _singerWeb.stop();
    if (_obsSaveTimer?.isActive ?? false) {
      _obsSaveTimer!.cancel();
      _obsStore.save(_obsConfig);
    }
    _obs.stop();
    _obsHidden.removeListener(_syncObs);
    _sourceWatcher.dispose();
    _repository.onSongsChanged = null;
    _sync.dispose();
    HardwareKeyboard.instance.removeHandler(_handleStartKey);
    HardwareKeyboard.instance.removeHandler(_pullFocusToPresenter);
    HardwareKeyboard.instance.removeHandler(_handleContiDeleteKey);
    HardwareKeyboard.instance.removeHandler(_handleUndoKey);
    _mainTabController
      ..removeListener(_onMainTabChanged)
      ..dispose();
    _resourceTabController.dispose();
    _presentationFocusNode.dispose();
    _songFocus.dispose();
    _searchController
      ..removeListener(_loadSongs)
      ..dispose();
    super.dispose();
  }

  // ── 계산된 프로퍼티 ───────────────────────────────────────────────────

  static String _slideKey(int stagingUid, int pageIndexInItem) =>
      '$stagingUid:$pageIndexInItem';

  // 콘티가 하나라도 있으면 발표 맨 앞에 무조건 삽입되는 빈 페이지.
  // 실제 스테이징 항목이 아니므로 uid는 절대 겹치지 않는 -1로 고정.
  static const int _leadingBlankUid = -1;

  /// 슬라이드 하나를 가리키는 키(`uid:페이지:자동여백`). 넣기·옮기기 뒤 보던 페이지를 다시 찾는다.
  static String _slideInfoKey(_SlideInfo s) =>
      '${_slideKey(s.stagingUid, s.pageIndexInItem)}:${s.isAutoSpacer}';

  /// 항목이 만드는 페이지 수(자동 여백 제외).
  static int _pageCount(StagingItem item) => switch (item) {
    SongStagingItem(:final song) => song.pairedPages.length,
    ImageStagingItem(:final imagePaths) => imagePaths.length,
    _ => 1,
  };

  /// 삭제된 슬라이드와 수정된 가사를 반영한 실제 내보내기용 스테이징 아이템 목록.
  List<({int uid, StagingItem item})> get _effectiveStagingItems {
    final result = <({int uid, StagingItem item})>[];
    for (final entry in _stagingItems) {
      final uid = entry.uid;
      final item = entry.item;
      if (item is SongStagingItem) {
        final song = item.song;
        final pairs = song.pairedPages;
        final kept = [
          for (var j = 0; j < pairs.length; j++)
            if (!_deletedSlideKeys.contains(_slideKey(uid, j))) pairs[j],
        ];
        if (kept.isEmpty) continue;
        result.add(
          kept.length == pairs.length
              ? entry
              : (uid: uid, item: SongStagingItem(_songWithPages(song, kept))),
        );
      } else if (item is ImageStagingItem) {
        final kept = [
          for (var j = 0; j < item.imagePaths.length; j++)
            if (!_deletedSlideKeys.contains(_slideKey(uid, j)))
              item.imagePaths[j],
        ];
        if (kept.isEmpty) continue;
        result.add(
          kept.length == item.imagePaths.length
              ? entry
              : (
                  uid: uid,
                  // 지운 페이지만 빠졌을 뿐 원본 파일 그대로라 다시 굽기는 남긴다.
                  item: ImageStagingItem(
                    sourceName: item.sourceName,
                    imagePaths: kept,
                    sourcePath: item.sourcePath,
                  ),
                ),
        );
      } else if (item is BibleStagingItem) {
        if (!_deletedSlideKeys.contains(_slideKey(uid, 0))) result.add(entry);
      } else if (item is BlankStagingItem) {
        // 발표 화면(_allSlides)에서 지운 빈 페이지는 저장·내보내기에서도 뺀다.
        if (!_deletedSlideKeys.contains(_slideKey(uid, 0))) result.add(entry);
      }
    }
    return result;
  }

  // 저장되는 항목은 삭제한 슬라이드가 빠진 상태(_effectiveStagingItems)라
  // 메모가 달린 페이지 번호도 그만큼 당겨서 맞춰 준다.
  Map<String, String> get _effectiveSlideNotes {
    if (_slideNotes.isEmpty) return const {};
    final out = <String, String>{};
    for (final entry in _stagingItems) {
      final uid = entry.uid;
      final item = entry.item;
      final total = _pageCount(item);
      var newIndex = 0;
      for (var j = 0; j < total; j++) {
        if (_deletedSlideKeys.contains(_slideKey(uid, j))) continue;
        final note = _slideNotes[_slideKey(uid, j)];
        if (note != null && note.isNotEmpty) {
          out[_slideKey(uid, newIndex)] = note;
        }
        newIndex++;
      }
    }
    return out;
  }

  // ── 데이터 로딩 ──────────────────────────────────────────────────────

  Future<void> _loadSongs() async {
    if (_searchController.value.composing != TextRange.empty) return;
    final songs = await _repository.searchSongs(
      _searchController.text,
      searchInTitle: _searchInTitle,
      searchInLyrics: _searchInLyrics,
    );
    final storedCount = await _repository.countSongs();
    if (!mounted) return;
    if (_searchController.value.composing != TextRange.empty) return;
    setState(() {
      _songs = songs;
      _storedCount = storedCount;
    });
  }

  Future<void> _loadSavedStyle() async {
    final savedStyle = await _styleStore.load();
    if (!mounted || savedStyle == null) return;
    setState(() => _style = savedStyle);
  }

  Future<void> _loadOfferingDesign() async {
    final saved = await _offeringStore.load();
    if (!mounted || saved == null) return;
    setState(() {
      _offeringDesign = saved;
      _offeringRegistered = true;
    });
  }

  Future<void> _updateStyle(ExportStyle style) async {
    // 추가 보조가 보조와 같은 언어면 추가 보조는 없는 것(_extraLyricsFor)이라 그 값으로 비교한다 —
    // 보조만 바꿔도 추가 보조가 비거나 다시 채워질 수 있다.
    String effectiveExtra(ExportStyle s) =>
        s.extraLanguage == s.subLanguage ? '' : s.extraLanguage;
    final subChanged = style.subLanguage != _style.subLanguage;
    final extraChanged = effectiveExtra(style) != effectiveExtra(_style);
    // 성경도 같다 — 추가 역본이 보조 역본과 같으면 없는 것(_bibleItemsFor).
    String effectiveBibleExtra(ExportStyle s) =>
        s.bibleExtraVersion == s.bibleSubVersion ? '' : s.bibleExtraVersion;
    final bibleSubChanged = style.bibleSubVersion != _style.bibleSubVersion;
    final bibleExtraChanged =
        effectiveBibleExtra(style) != effectiveBibleExtra(_style);
    setState(() => _style = style);
    await _styleStore.save(style);
    if (subChanged || extraChanged) {
      await _reapplySubLanguage(
        subChanged: subChanged,
        extraChanged: extraChanged,
      );
    }
    if (bibleSubChanged || bibleExtraChanged) {
      await _reapplyBibleVersions(
        subChanged: bibleSubChanged,
        extraChanged: bibleExtraChanged,
      );
    }
    await _sendCurrentSlide();
  }

  // ── 보조 언어 ────────────────────────────────────────────────────────
  //
  // 곡을 콘티에 담는 순간 선택한 언어의 가사를 englishLyrics 슬롯에 확정해 넣는다
  // (가사 스냅샷과 같은 방식). 그래서 슬라이드·미리보기·내보내기·발표 창은
  // 다국어를 전혀 몰라도 된다 — 원래 영어가 오던 자리에 그 언어가 올 뿐이다.

  Future<PraiseSong> _withSubLyrics(PraiseSong song) async {
    final sub = await _repository.subLyricsFor(song, _style.subLanguage);
    final extra = await _extraLyricsFor(song);
    if (sub == song.englishLyrics && extra == song.extraLyrics) return song;
    return song.copyWith(englishLyrics: sub, extraLyrics: extra);
  }

  /// 추가 보조 언어 가사. 언어를 안 골랐거나 보조와 같은 언어면 빈 문자열.
  Future<String> _extraLyricsFor(PraiseSong song) async {
    final language = _style.extraLanguage;
    if (language.isEmpty || language == _style.subLanguage) return '';
    return _repository.subLyricsFor(song, language);
  }

  /// 언어를 바꿨을 때 이미 담아 둔 곡들의 보조 가사를 다시 입힌다.
  /// 본문(한글) 가사는 슬라이드에서 고쳤을 수 있으므로 그대로 둔다.
  /// 바뀐 언어 칸에서 원본 페이지를 못 찾은 페이지(이 콘티에서 고친 페이지)는 비운다 —
  /// 옛 언어 글이 남지 않게. 바뀌지 않은 칸은 그대로 둔다(콘티에서 고친 번역 보존).
  Future<void> _reapplySubLanguage({
    required bool subChanged,
    required bool extraChanged,
  }) async {
    final updated = <(int, StagingItem)>[];
    // 기준 곡은 검색 결과(_songs)가 아니라 DB 에서 id 로 읽는다 — 검색어에 따라 다시 입히는 곡이 달라지면 안 된다.
    final library = await _repository.songsByIds([
      for (final e in _stagingItems)
        if (e.item case SongStagingItem(:final song) when song.id != null)
          song.id!,
    ]);
    for (var i = 0; i < _stagingItems.length; i++) {
      final item = _stagingItems[i].item;
      if (item is! SongStagingItem) continue;
      final base = library[item.song.id];
      if (base == null) continue;
      // 바뀐 언어만 읽는다(안 바뀐 칸은 아래에서 지금 값을 그대로 쓴다).
      final sub = subChanged
          ? await _repository.subLyricsFor(base, _style.subLanguage)
          : item.song.englishLyrics;
      final extra = extraChanged
          ? await _extraLyricsFor(base)
          : item.song.extraLyrics;
      final full = base
          .copyWith(englishLyrics: sub, extraLyrics: extra)
          .pairedPages;
      final mine = item.song.pairedPages;
      // 곡을 나누거나 일부만 복사한 항목은 같은 가사 페이지를 찾아 그 번역만 입힌다.
      final byMain = {for (final f in full) f.korean: f};
      // 추가 보조가 원본보다 길면 장 수만으로는 통째인지 모르므로 원본 가사도 본다.
      final whole =
          item.song.lyrics == base.lyrics || mine.length == full.length;
      final newSub = !subChanged
          ? item.song.englishLyrics
          : whole
          ? sub
          : encodePages(mine.map((m) => byMain[m.korean]?.english ?? ''));
      final newExtra = !extraChanged
          ? item.song.extraLyrics
          : whole
          ? extra
          : encodePages(mine.map((m) => byMain[m.korean]?.extra ?? ''));
      if (newSub == item.song.englishLyrics &&
          newExtra == item.song.extraLyrics) {
        continue;
      }
      updated.add((
        i,
        SongStagingItem(
          item.song.copyWith(englishLyrics: newSub, extraLyrics: newExtra),
        ),
      ));
    }
    if (updated.isEmpty || !mounted) return;
    // 보던 슬라이드는 번호가 아니라 (항목, 페이지)로 다시 찾는다 — 앞 곡 장 수가 바뀌어도 관객 화면이 안 넘어가게.
    final slides = _allSlides;
    final current = _currentSlideIndex < slides.length
        ? slides[_currentSlideIndex]
        : null;
    setState(() {
      for (final (index, item) in updated) {
        final entry = _stagingItems[index];
        // 번역이 원본보다 길면 장 수가 바뀐다. 앞 페이지 번호는 그대로라 지운 표시·메모는 두고
        // 자동 여백 것만 새 끝으로 옮긴다.
        remapTrailingPages(
          uid: entry.uid,
          oldCount: _pageCount(entry.item),
          newCount: _pageCount(item),
          deletedKeys: _deletedSlideKeys,
          notes: _slideNotes,
        );
        _stagingItems[index] = (uid: entry.uid, item: item);
      }
      if (current != null) {
        final found = _allSlides.indexWhere(
          (s) =>
              s.stagingUid == current.stagingUid &&
              s.isAutoSpacer == current.isAutoSpacer &&
              (current.isAutoSpacer ||
                  s.pageIndexInItem == current.pageIndexInItem),
        );
        if (found >= 0) _currentSlideIndex = found;
      }
      _clampCurrentSlideIndex();
    });
  }

  /// 항목의 본문 역본(참조 앞 단어). 성경 항목이 아니거나 못 풀면 null.
  String? _bibleVersionOfItem(int uid) {
    final item = _stagingItems.where((e) => e.uid == uid).firstOrNull?.item;
    if (item is! BibleStagingItem) return null;
    return parseBibleReference(item.reference, _bibleVersions)?.version;
  }

  /// 발표 보기: 성경 항목 하나의 본문 역본을 [newVersion] 으로 바꾼다. 참조·본문은 새 역본으로 다시 만들고
  /// (손으로 고친 글은 사라진다 — '되돌리기'로 돌린다) 보조·추가 칸은 전역 보조·추가 역본 기준으로 다시 읽는다
  /// (새 본문 역본과 같으면 비운다). uid·배경·메모·그룹·위치는 그대로다. 못 풀면 아무것도 안 바꾸고 알린다.
  Future<void> _changeBibleVersion(int uid, String newVersion) async {
    if (_switchingBible) return;
    final entry = _stagingItems.where((e) => e.uid == uid).firstOrNull;
    final item = entry?.item;
    if (item is! BibleStagingItem) return;
    void say(String m) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(m), duration: const Duration(seconds: 6)),
        );
    }

    final ref = parseBibleReference(item.reference, _bibleVersions);
    if (ref == null) {
      say(
        "성경 참조('${item.reference}')를 읽을 수 없어 역본을 바꾸지 못했습니다. 성경 검색에서 다시 담아 주세요.",
      );
      return;
    }
    if (ref.version == newVersion) return;
    setState(() => _switchingBible = true);
    try {
      final book = await _bibleRepository.mapBookName(
        bookName: ref.book,
        fromVersion: ref.version,
        inVersion: newVersion,
      );
      if (book == null) {
        say("'$newVersion' 에서 '${ref.book}'을 찾지 못해 바꾸지 못했습니다.");
        return;
      }
      final rows = await _bibleRepository.getVerses(
        version: newVersion,
        bookName: book,
        chapter: ref.chapter,
      );
      final switched = switchBibleVersion(ref, newVersion, book, {
        for (final v in rows) v.verse: v.text,
      });
      if (switched == null) {
        say(
          "'$newVersion' 에 ${ref.chapter}장 ${ref.verses.first}절이 없어 바꾸지 못했습니다. (역본마다 절 번호가 다를 수 있습니다.)",
        );
        return;
      }
      final subVersion = _style.bibleSubVersion;
      final extraVersion = _style.bibleExtraVersion == subVersion
          ? ''
          : _style.bibleExtraVersion;
      Future<String> other(String v) async => verseNumbersText(
        ref.verses.where((n) => !switched.missing.contains(n)).toList(),
        await _loadOtherVersionVerses(
          _bibleRepository,
          v,
          newVersion,
          book,
          ref.chapter,
        ),
      );
      final sub = await other(subVersion);
      final extra = await other(extraVersion);
      if (!mounted) return;
      final i = _stagingItems.indexWhere((e) => e.uid == uid);
      if (i < 0 || !identical(_stagingItems[i].item, item)) {
        say('읽는 동안 이 페이지가 수정되어 바꾸지 않았습니다.');
        return;
      }
      final slides = _allSlides;
      final nowKey = slides.isEmpty
          ? null
          : _slideInfoKey(
              slides[_currentSlideIndex.clamp(0, slides.length - 1)],
            );
      final undo = _VoiceUndo.capture(this);
      setState(() {
        final newItem = item.copyWith(
          reference: switched.reference,
          text: switched.text,
          subText: sub,
          extraText: extra,
        );
        _stagingItems[i] = (uid: uid, item: newItem);
        // 본문이 새 역본 글로 바뀌어 키가 달라지므로 페이지 색·크기(보조·추가 줄 포함)를 새 키로 옮긴다.
        _carryPageFormat(
          uid,
          item.text,
          switched.text,
          newItem,
          _itemFormats[uid]?.forText(item.text),
        );
        final result = _allSlides;
        final found = result.indexWhere((s) => _slideInfoKey(s) == nowKey);
        if (found >= 0) _currentSlideIndex = found;
        _clampCurrentSlideIndex();
        // ⌘/Ctrl+Z 스택(_undoSeq)에 같이 올려 엉뚱한 삭제·옮기기가 먼저 되돌아가지 않게 한다.
        _moveUndo = undo..after = _VoiceUndo.capture(this);
        _moveUndoSlideKey = nowKey;
        _moveUndoSeq = ++_undoSeq;
        _moveUndoDoneText = '성경 역본 바꾸기를 되돌렸습니다.';
      });
      _sendCurrentSlide();
      final missing = switched.missing.isEmpty
          ? ''
          : ' ${ref.chapter}:${switched.missing.join(',')} 은 이 역본에 없어 뺐습니다.';
      if (!mounted || missing.isEmpty) return;
      _showSnack("'$newVersion'으로 바꿨습니다.$missing");
    } finally {
      if (mounted) setState(() => _switchingBible = false);
    }
  }

  /// 보조·추가 역본을 바꿨을 때 이미 담아 둔 성경 항목에도 다시 입힌다 (찬양의 [_reapplySubLanguage] 와 같은 일).
  /// 역본·책·장·절은 항목 참조(`역본 책 장:절`)에서 다시 푼다. 바뀐 칸만 고치므로 안 바뀐 칸에서 손으로
  /// 고친 글은 남는다. 참조를 못 풀거나 그 역본에 짝 책이 없으면 그 칸을 비운다(옛 역본 글이 남지 않게).
  /// 성경 항목은 늘 한 장이라 장 수·보던 슬라이드는 그대로다.
  Future<void> _reapplyBibleVersions({
    required bool subChanged,
    required bool extraChanged,
  }) async {
    final subVersion = _style.bibleSubVersion;
    final extraVersion = _style.bibleExtraVersion == subVersion
        ? ''
        : _style.bibleExtraVersion;
    final chapters = <(String, String, String, int), Map<int, String>?>{};
    Future<String> textIn(String other, BibleReference? ref) async {
      if (ref == null) return '';
      final key = (other, ref.version, ref.book, ref.chapter);
      if (!chapters.containsKey(key)) {
        chapters[key] = await _loadOtherVersionVerses(
          _bibleRepository,
          other,
          ref.version,
          ref.book,
          ref.chapter,
        );
      }
      return verseNumbersText(ref.verses, chapters[key]);
    }

    final updated = <int, (BibleStagingItem, BibleStagingItem)>{};
    for (final entry in List.of(_stagingItems)) {
      final item = entry.item;
      if (item is! BibleStagingItem) continue;
      final ref = parseBibleReference(item.reference, _bibleVersions);
      final sub = subChanged ? await textIn(subVersion, ref) : item.subText;
      final extra = extraChanged
          ? await textIn(extraVersion, ref)
          : item.extraText;
      if (sub == item.subText && extra == item.extraText) continue;
      updated[entry.uid] = (
        item,
        item.copyWith(subText: sub, extraText: extra),
      );
    }
    if (updated.isEmpty || !mounted) return;
    setState(() {
      for (var i = 0; i < _stagingItems.length; i++) {
        final entry = _stagingItems[i];
        final change = updated[entry.uid];
        // 읽는 사이 그 항목을 고쳤으면(가사 수정 등) 고친 쪽을 둔다.
        if (change == null || !identical(entry.item, change.$1)) continue;
        _stagingItems[i] = (uid: entry.uid, item: change.$2);
      }
    });
  }

  // ── 발표 모드 ────────────────────────────────────────────────────────────

  List<_SlideInfo> get _allSlides {
    final slides = <_SlideInfo>[];

    void tryAdd(_SlideInfo info) {
      if (!_deletedSlideKeys.contains(
        _slideKey(info.stagingUid, info.pageIndexInItem),
      )) {
        slides.add(info);
      }
    }

    if (_stagingItems.isNotEmpty) {
      slides.add(
        const _SlideInfo(
          stagingUid: _leadingBlankUid,
          mainText: '',
          englishText: '',
          title: null,
          isBible: false,
          pageIndexInItem: 0,
          isBlank: true,
          isAutoSpacer: true,
        ),
      );
    }

    for (var i = 0; i < _stagingItems.length; i++) {
      final entry = _stagingItems[i];
      final item = entry.item;
      final isLast = i == _stagingItems.length - 1;
      // 다음이 직접 넣은 빈 페이지여도 자동 여백은 그대로 둔다 — 빈 페이지를
      // 추가하면 실제로 한 장이 늘어나야 한다(ppt_tool.py export 와 같은 규칙).
      // 항목에 배경 오버라이드가 걸려 있으면 그 항목이 만드는 모든 페이지가
      // (뒤에 자동으로 붙는 여백까지) 같은 배경을 쓴다.
      // 항목 배경이 없으면 그룹 배경(하위 > 상위)을 같은 규칙으로 쓴다.
      final background = effectiveBackground(
        entry.uid,
        _itemBackgrounds,
        _itemGroups,
        _groupStyles,
      );
      final format = _itemFormats[entry.uid];

      if (item is BlankStagingItem) {
        tryAdd(
          _SlideInfo(
            stagingUid: entry.uid,
            mainText: item.mainText,
            englishText: item.englishText,
            extraText: item.extraText,
            title: null,
            isBible: false,
            pageIndexInItem: 0,
            isBlank: true,
            background: background,
            media: item.media,
          ),
        );
      } else if (item is SongStagingItem) {
        final song = item.song;
        final pairs = song.pairedPages;
        final chordSong = song.hasChords ? song : null;
        final chordKey = song.effectiveChordKey;
        for (var j = 0; j < pairs.length; j++) {
          final chord = pairs[j].chord;
          tryAdd(
            _SlideInfo(
              stagingUid: entry.uid,
              mainText: pairs[j].korean,
              englishText: pairs[j].english,
              extraText: pairs[j].extra,
              title: song.displayTitle,
              isBible: false,
              pageIndexInItem: j,
              background: background,
              pageFormat: format?.forText(pairs[j].korean),
              chordText: chord.isEmpty
                  ? ''
                  : transposeChordText(
                      chord,
                      song.chordTranspose,
                      accidental: song.chordAccidental,
                      originalKey: chordKey,
                    ),
              chordSong: chordSong,
              formText: pairs[j].form,
            ),
          );
        }
        if (!isLast && !_noSpacerUids.contains(entry.uid)) {
          tryAdd(
            _SlideInfo(
              stagingUid: entry.uid,
              mainText: '',
              englishText: '',
              title: null,
              isBible: false,
              pageIndexInItem: pairs.length,
              isBlank: true,
              isAutoSpacer: true,
              background: background,
            ),
          );
        }
      } else if (item is ImageStagingItem) {
        final clocks = _clocksByStep(
          entry.uid,
          background,
          item.imagePaths.length,
        );
        for (var j = 0; j < item.imagePaths.length; j++) {
          tryAdd(
            _SlideInfo(
              clocks: clocks[j],
              stagingUid: entry.uid,
              mainText: '',
              englishText: '',
              title: null,
              isBible: false,
              pageIndexInItem: j,
              imagePath: item.imagePaths[j],
              background: background,
              media:
                  _freePageVideo(background) ?? _pptMedia(item.imagePaths[j]),
            ),
          );
        }
        if (!isLast && !_noSpacerUids.contains(entry.uid)) {
          tryAdd(
            _SlideInfo(
              stagingUid: entry.uid,
              mainText: '',
              englishText: '',
              title: null,
              isBible: false,
              pageIndexInItem: item.imagePaths.length,
              isBlank: true,
              isAutoSpacer: true,
              background: background,
            ),
          );
        }
      } else if (item is BibleStagingItem) {
        tryAdd(
          _SlideInfo(
            stagingUid: entry.uid,
            mainText: item.text,
            englishText: item.subText,
            extraText: item.extraText,
            title: item.slideTitle,
            pageReference: item.reference,
            isBible: true,
            pageIndexInItem: 0,
            background: background,
            pageFormat: format?.forText(item.text),
            bibleHeader: bibleHeaderFor(
              reference: item.slideTitle,
              subText: item.subText,
              extraText: item.extraText,
              style: _style,
              versions: _bibleVersions,
            ),
          ),
        );
        // 말씀 다음이 말씀이면 빈 페이지 삽입 안 함
        if (!isLast &&
            !_noSpacerUids.contains(entry.uid) &&
            _stagingItems[i + 1].item is! BibleStagingItem) {
          tryAdd(
            _SlideInfo(
              stagingUid: entry.uid,
              mainText: '',
              englishText: '',
              title: null,
              isBible: false,
              pageIndexInItem: 1,
              isBlank: true,
              isAutoSpacer: true,
              background: background,
            ),
          );
        }
      }
    }
    return slides;
  }

  /// 항목 uid → 가사 상자를 넘는 페이지 수(콘티 목록의 '넘침 N'). 재는 값은 기억해 두므로
  /// 다시 그릴 때마다 TextPainter 를 돌리지 않는다.
  Map<int, int> _overflowCounts() {
    // 다시 그릴 때마다 모든 페이지를 재지 않게, 넘침에 영향을 주는 것이 그대로면 지난 값을 쓴다.
    // 항목·배경은 바뀔 때 새 객체로 갈아 끼우므로 identity 로 충분하다.
    final signature = Object.hash(
      identityHashCode(_style),
      identityHashCode(_bibleVersions), // '역본 나란히' 이름표
      Object.hashAll([
        for (final e in _stagingItems) ...[e.uid, identityHashCode(e.item)],
      ]),
      Object.hashAllUnordered([
        for (final e in _itemBackgrounds.entries)
          Object.hash(e.key, identityHashCode(e.value)),
      ]),
      Object.hashAllUnordered([
        for (final e in _itemFormats.entries)
          Object.hash(e.key, identityHashCode(e.value)),
      ]),
      Object.hashAllUnordered(_deletedSlideKeys),
      Object.hashAllUnordered(_noSpacerUids),
    );
    if (signature == _overflowSignature) return _overflowCountsMemo;
    _overflowSignature = signature;
    return _overflowCountsMemo = _measureOverflowCounts();
  }

  int? _overflowSignature;
  Map<int, int> _overflowCountsMemo = const {};

  Map<int, int> _measureOverflowCounts() {
    final slides = _allSlides;
    final counts = <int, int>{};
    for (var i = 0; i < slides.length; i++) {
      final slide = slides[i];
      final page = SlidePageData(
        mainText: slide.mainText,
        englishText: slide.englishText,
        extraText: slide.extraText,
        isBible: slide.isBible,
        pageIndex: i,
        totalPages: slides.length,
        style: slide.styleOn(_style),
        imagePath: slide.imagePath,
        bibleHeader: slide.bibleHeader,
      );
      if (SlideTextLayout.overflows(page)) {
        counts.update(slides[i].stagingUid, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  void _clampCurrentSlideIndex() {
    final total = _allSlides.length;
    if (total == 0) {
      _currentSlideIndex = 0;
    } else if (_currentSlideIndex >= total) {
      _currentSlideIndex = total - 1;
    }
  }

  /// 발표 중 페이지 타이머(카운트다운·스톱워치) 상태.
  final PageTimers _pageTimers = PageTimers();

  /// 편집 페이지 [uid] 의 단계(PNG)마다 보이는 시계·타이머. 없거나 장 수가 단계와 안 맞으면 빈 목록들.
  List<List<PageClockEntry>> _clocksByStep(
    int uid,
    SlideBackground? background,
    int pages,
  ) {
    final all = [...?background?.pageElements?.whereType<PageClockElement>()];
    if (all.isEmpty) return List.filled(pages, const []);
    final levels = pageStepLevels(background!.pageElements!);
    if (levels.length != pages) return List.filled(pages, const []);
    final group = _mediaGroupOf(uid);
    return [
      for (final level in levels)
        [
          for (final e in all)
            if (e.visibleAt(level))
              (element: e, key: '$group/${e.id}', timers: _pageTimers),
        ],
    ];
  }

  int _findFirstSlideForStaging(int stagingUid) {
    final slides = _allSlides;
    for (var i = 0; i < slides.length; i++) {
      if (slides[i].stagingUid == stagingUid) return i;
    }
    return _currentSlideIndex;
  }

  int _mediaGroupOf(int stagingUid) => _mediaGroups[stagingUid] ?? stagingUid;

  SlidePageData _buildSlidePageData(
    int index, [
    List<_SlideInfo>? allSlides,
    bool formatted = true,
  ]) {
    final slides = allSlides ?? _allSlides;
    final slide = index < slides.length ? slides[index] : null;
    return SlidePageData(
      mainText: slide?.mainText ?? '',
      englishText: slide?.englishText ?? '',
      extraText: slide?.extraText ?? '',
      title: slide?.title,
      isBible: slide?.isBible ?? false,
      pageIndex: index,
      totalPages: slides.length,
      style: switch (slide) {
        null => _style,
        // 편집 페이지는 구운 PNG 에 배경이 이미 들어 있다. 배경 그림을 또 보내면 화면 비율이 16:9 가 아닐 때
        // 남는 위아래 여백에 그 그림이 cover 로 크게 깔려 띠처럼 삐져나온다(동영상 포스터) — 색만 깐다.
        // 배경 영상 페이지는 투명 PNG 라 배경 그림이 있어야 한다.
        _
            when slide.background?.isFreePage == true &&
                slide.background?.hasVideo != true =>
          slide
              .styleOn(_style, formatted: formatted)
              .copyWith(backgroundImagePath: null),
        _ => slide.styleOn(_style, formatted: formatted),
      },
      imagePath: slide?.imagePath,
      media: slide?.media,
      mediaGroup: slide == null ? null : _mediaGroupOf(slide.stagingUid),
      backdrop: _backdropFor(slide, checkFile: true),
      bgm: _bgmFor(slide, checkFile: true),
      bibleHeader: slide?.bibleHeader,
      clocks: slide?.clocks ?? const [],
    );
  }

  /// 슬라이드 [slide] 의 그룹 배경 음악(자동 여백은 앞 항목 그룹, 맨 앞 빈 페이지는 없음).
  /// [checkFile] 이면 파일이 없을 때 null 을 주고 한 번만 `app.log [bgm]` 에 남긴다(발표 창에 보낼 때만).
  GroupMusic? _bgmFor(_SlideInfo? slide, {bool checkFile = false}) {
    if (slide == null) return null;
    final music = groupMusicFor(
      _itemGroups[slide.stagingUid],
      _groupStyles,
      leadingBlank: slide.stagingUid == _leadingBlankUid,
    );
    if (music == null || !checkFile || File(music.path).existsSync()) {
      return music;
    }
    if (_bgmMissingLogged.add(music.path)) {
      unawaited(AppLogger.instance.info('[bgm] 그룹 배경 음악 파일 없음: ${music.path}'));
    }
    return null;
  }

  /// 발표 보기 '배경 음악' 칩 값: 발표 중이고 지금 페이지에 그룹 음악이 있을 때만.
  ({String name, bool hold, bool missing})? _currentBgmChip(
    List<_SlideInfo> slides,
  ) {
    if (!_isPresentationOpen || slides.isEmpty) return null;
    final slide = slides[_currentSlideIndex.clamp(0, slides.length - 1)];
    final music = _bgmFor(slide);
    if (music == null) return null;
    return (
      name: p.basenameWithoutExtension(music.path),
      hold: slide.media != null,
      missing: _missingBgm.contains(music.path),
    );
  }

  /// [styles] 의 배경 음악 중 파일이 없는 경로.
  static Set<String> _missingMusicOf(Map<String, GroupStyle> styles) => {
    for (final s in styles.values)
      if (s.music case final m? when !File(m.path).existsSync()) m.path,
  };

  /// 발표 보기 '배경 음악' 칩: 발표 창 음악 레이어 멈춤/재생(자체 미디어 페이지에서는 네이티브가 무시).
  Future<void> _toggleBgm() async {
    if (!_isPresentationOpen) return;
    try {
      await _presentationChannel.invokeMethod('bgmToggle');
    } catch (_) {
      return;
    }
    if (mounted) setState(() => _bgmPaused = !_bgmPaused);
  }

  /// 발표 창에 보낼 페이지. 배경 영상이 걸린 페이지면 가사 PNG 를 구워 싣는다
  /// (못 구우면 평소 슬라이드). 다음 페이지 것도 미리 굽기 시작한다 — 넘길 때 기다리지 않게.
  /// 성경 '역본 나란히' 페이지도 같은 PNG(투명 바탕)로 구워 그림 페이지로 보낸다 — 발표 창은 이 모양을
  /// 모르고, 그림 페이지는 배경 색·그림 위에 얹힌다. 못 구우면 기본 모양 글 페이지.
  ///
  /// 시계·타이머가 있는 편집 페이지는 구운 그림을 레이어에 올리고 그 위에서 매초 다시 그린다.
  /// 처음 나가는 타이머는 여기서 흐르기 시작한다.
  ///
  /// [isStale] 이 있으면 아직 안 구운 페이지는 잠깐 기다렸다가, 그 사이 더 새 요청이 왔으면
  /// 굽지 않고 null — 디자인 슬라이더를 끄는 동안 값마다 1920x1080 PNG 를 굽지 않게.
  Future<SlidePageData?> _presentablePage(
    int index,
    List<_SlideInfo> slides, {
    bool Function()? isStale,
  }) async {
    final page = _buildSlidePageData(index, slides);
    final backdrop = page.backdrop;
    bool baked(SlidePageData p) =>
        p.backdrop != null || _hasClocks(p) || SlideTextLayout.isPanel(p);
    if (!baked(page)) return page;
    if (isStale != null && !_lyricsOverlays.isCached(page)) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (isStale()) return null;
    }
    final overlay = await _overlayFor(page);
    if (index + 1 < slides.length) {
      final next = _buildSlidePageData(index + 1, slides);
      if (baked(next)) unawaited(_overlayFor(next));
    }
    if (_hasClocks(page) && overlay != null) {
      if (isStale?.call() ?? false) return null;
      _pageTimers.ensureStarted([
        for (final c in page.clocks)
          if (c.element.spec.kind.isTimer) c.key,
      ]);
      return page.withBackdrop(
        (backdrop ?? const SlideBackdrop(videoPath: null, dim: 0)).withOverlay(
          overlay,
          clocks: await _lyricsOverlays.clocks(page.clocks),
        ),
      );
    }
    if (_hasClocks(page) && backdrop == null) return page;
    if (backdrop == null) {
      if (overlay == null) {
        unawaited(
          AppLogger.instance.info('[overlay] 성경 역본 나란히 PNG 없음 — 기본 모양으로 보냄'),
        );
      }
      return overlay == null ? page : page.withImage(overlay);
    }
    return page.withBackdrop(
      overlay == null ? null : backdrop.withOverlay(overlay),
    );
  }

  /// 발표 창 레이어가 시계를 그릴 페이지인지. 페이지 자체 동영상(PPT 에서 가져온 것)이 레이어를 쓰면 못 그린다.
  static bool _hasClocks(SlidePageData page) =>
      page.clocks.isNotEmpty && page.media == null;

  /// 영상 위에 얹을 투명 PNG. 편집 페이지는 이미 투명하게 구운 페이지 그림을 가사 PNG 폴더로
  /// 복사해 쓴다(Windows 레이어는 그 폴더 하나만 읽는다 — 같은 영상 곡에서 넘어와도 이어 튼다).
  Future<String?> _overlayFor(SlidePageData page) async {
    final image = page.imagePath;
    if (page.backdrop != null && image != null) {
      return _lyricsOverlays.adopt(image);
    }
    if (_hasClocks(page) && image != null) {
      return _lyricsOverlays.adopt(await clockPageImage(page));
    }
    return _lyricsOverlays.render(page);
  }

  // PPT 페이지 이미지 옆 `.media.json`(ppt_tool render 가 동영상을 꺼내 둔 것). 페이지를
  // 나누거나 복사해도 경로가 따라가므로 콘티 모델은 이걸 모른다. _allSlides 가 자주 불리니
  // 한 번 읽은 결과를 기억한다 — 렌더 캐시는 굽고 나면 바뀌지 않는다.
  final Map<String, SlideMedia?> _pptMediaCache = {};

  /// PPT 에서 가져온 편집 페이지의 동영상([pageVideoOf]) — 포스터(배경 그림) 위 제자리에서 튼다.
  /// 같은 항목의 모든 클릭 단계가 같은 key 라 넘겨도 끊기지 않는다. 파일이 없으면(다른 PC·지움) null.
  final Map<String, bool> _videoExists = {};

  SlideMedia? _freePageVideo(SlideBackground? background) {
    if (background == null || !background.isFreePage) return null;
    final video = pageVideoOf(background.pageElements!);
    if (video == null) return null;
    if (!_videoExists.putIfAbsent(
      video.path,
      () => File(video.path).existsSync(),
    )) {
      return null;
    }
    return SlideMedia(
      kind: MediaKind.video,
      source: video.path,
      rect: video.rect,
      fadeIn: _style.mediaFadeIn,
      fadeOut: _style.mediaFadeOut,
    );
  }

  SlideMedia? _pptMedia(String imagePath) {
    final base = _pptMediaCache.putIfAbsent(imagePath, () {
      final file = File(p.setExtension(imagePath, '.media.json'));
      try {
        if (!file.existsSync()) return null;
        final json = jsonDecode(file.readAsStringSync()) as Map;
        final video = p.join(p.dirname(imagePath), json['file'] as String);
        return SlideMedia.fromJson({
          'kind': 'video',
          'source': video,
          'rect': json['rect'],
        });
      } catch (_) {
        return null;
      }
    });
    return base?.copyWith(
      fadeIn: _style.mediaFadeIn,
      fadeOut: _style.mediaFadeOut,
    );
  }

  Future<void> _openPresentation() async {
    final slides = _allSlides;
    if (slides.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('표시할 슬라이드가 없습니다. 찬양이나 성경 본문을 먼저 선택해 주세요.'),
        ),
      );
      return;
    }
    // 미리보기에서 고치던 글(SlideInlineEditor)은 포커스를 잃으면 담긴다 — 고친 글로 시작하게 먼저 놓는다.
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    try {
      _pageTimers.clear();
      final pageData = (await _presentablePage(
        _currentSlideIndex,
        _allSlides,
      ))!;
      _noteSentMedia(pageData);
      await _presentationChannel.invokeMethod('openWindow', {
        ...pageData.toJson(),
        'screen': await _screenIndex(_audienceScreen),
      });
      if (!mounted) return;
      // 검색창에 커서가 있어도 발표 시작 시엔 단축키가 먹어야 한다.
      FocusManager.instance.primaryFocus?.unfocus();
      _presentationFocusNode.requestFocus();
      setState(() {
        _isPresentationOpen = true;
        // 발표 전에 치다 만 번호가 시작 뒤 Enter 로 관객 화면을 옮기지 않게.
        _slideJumpBuffer = '';
      });
      _scheduleObsSync();
      _presenterView.timer.start();
      // 발표를 시작하면 발표 보기 탭으로. 편집 탭은 그대로 살아 있다.
      _mainTabController.index = 1;
      // 발표 전에 잡아둔 확대 영역을 새 창에 그대로 반영한다.
      await _sendZoom();
      // 지난 발표에서 휴대폰 화면을 켜 뒀으면 다시 켠다. 주소가 늘 같아서(키 없음)
      // 휴대폰은 다시 찍지 않아도 저절로 다시 붙는다.
      if (_mobileWebWanted) unawaited(_restartMobileWeb());
    } catch (e) {
      _pageTimers.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('발표 화면 열기 실패: $e')));
    }
  }

  void _resetPresentationState() {
    if (_isPresentationOpen) {
      _presenterView.timer.stop();
      // 준비 화면도 마지막으로 나간 페이지를 보인다 — 다시 시작하면 보이는 그 페이지부터 나가게.
      final slide = _allSlides.elementAtOrNull(_currentSlideIndex);
      if (slide != null) _previewStagingUid = slide.stagingUid;
    }
    // 발표가 끝나면 자동 넘기기도 멈춘다(다음 발표에서 저절로 넘어가지 않게).
    _presenterView.autoAdvance.stop();
    _pageTimers.clear();
    _isPresentationOpen = false;
    _slideJumpBuffer = '';
    _isBlackout = false;
    // 발표 창을 닫으면 네이티브 쪽 확대 상태도 함께 사라진다(macOS 는 컨트롤러를
    // 통째로 버린다). Dart 쪽만 켜져 있으면 다음 발표에서 어긋나므로 같이 끈다.
    _isZoomOn = false;
    _sentMediaKey = null;
    _sentBgmKey = null;
    _bgmPaused = false;
    _mediaPlayback.value = null;
    _singerWeb.stop();
    _scheduleObsSync();
  }

  Future<void> _closePresentation() async {
    await _closeSingerWindow();
    try {
      await _presentationChannel.invokeMethod('closeWindow');
    } catch (_) {}
    if (mounted) setState(_resetPresentationState);
  }

  Future<void> _toggleBlackout() async {
    if (!_isPresentationOpen) return;
    // 네이티브 'blackout' 은 토글이다. 값을 먼저 바꿔 둬야 응답을 기다리는 사이 온 리모컨 요청
    // (on=1 두 번 등)이 옛 값을 보고 한 번 더 토글하지 않는다.
    setState(() => _isBlackout = !_isBlackout);
    _scheduleObsSync();
    try {
      await _presentationChannel.invokeMethod('blackout');
    } catch (_) {
      // 그 사이 발표가 끝났으면 _resetPresentationState 가 이미 false 로 돌려 두었다.
      if (mounted && _isPresentationOpen) {
        setState(() => _isBlackout = !_isBlackout);
      }
      return;
    }
    // 싱어 화면은 가사를 계속 보여 주고 "관객 화면 꺼짐" 표시만 바꾼다.
    await _sendSingerView();
  }

  // ── 싱어 화면 ───────────────────────────────────────────────────────────

  /// [originalOnly] = 휴대폰(싱어·리모컨)용: 보조 가사를 빼고 원본만. 설교 부제는 내용이라 둔다.
  /// 휴대폰용은 코드를 늘 싣고(휴대폰 버튼이 정한다), 네이티브 싱어 창은 '싱어 코드'가 켜져 있을 때만.
  SingerViewData _buildSingerViewData([
    List<_SlideInfo>? allSlides,
    bool originalOnly = false,
  ]) {
    final withChords = originalOnly || _nativeSingerChords;
    final slides = allSlides ?? _allSlides;
    final index = slides.isEmpty
        ? 0
        : _currentSlideIndex.clamp(0, slides.length - 1);
    SingerPage? pageAt(int i) {
      if (i < 0 || i >= slides.length) return null;
      final slide = slides[i];
      return SingerPage(
        mainText: slide.mainText,
        // 디자인에서 보조 언어를 꺼 두면 싱어 화면에서도 뺀다(관객 화면과 같게).
        // 설교 부제는 이 스위치와 상관없이 보이므로 그 페이지 style 로 본다.
        englishText:
            (originalOnly && !(slide.background?.isSermon ?? false)) ||
                !_style.withBackground(slide.background).includeEnglishLyrics
            ? ''
            : slide.englishText,
        title: slide.title,
        imagePath: slide.imagePath,
        chordLines: withChords && slide.chordText.isNotEmpty
            ? parseChordPage(slide.chordText)
            : null,
        keyLabel: withChords ? chordKeyLabelOf(slide.chordSong) : '',
        // 송폼은 스위치 없이 늘 싣는다(관객 화면용 JSON 에는 칸이 없다).
        formLabels: [for (final l in slide.formLabels) l.abbr],
      );
    }

    return SingerViewData(
      current: pageAt(index) ?? const SingerPage(mainText: ''),
      next: pageAt(index + 1),
      pageNumber: slides.isEmpty ? 0 : index + 1,
      totalPages: slides.length,
      isBlackout: _isBlackout,
      clock: _presenterView.timer.toSingerJson(),
    );
  }

  /// 콘티 항목 곡의 조 값·♯/♭ 표기를 바꾼다(라이브러리 곡은 그대로). 관객 화면엔 다시 보내지 않고
  /// 싱어·휴대폰만 다시 보낸다 — 페이지가 그대로여도 코드가 바뀌어야 해서 직접 부른다.
  void _setChordTranspose(
    int uid, {
    int? transpose,
    ChordAccidental? accidental,
  }) {
    setState(
      () => _updateSameSong(
        uid,
        (song) => song.copyWith(
          chordTranspose: transpose == null ? null : wrapTranspose(transpose),
          chordAccidental: accidental,
        ),
      ),
    );
    _sendSingerView();
  }

  /// 곡 항목 [uid] 와 한 묶음에 든 같은 곡 조각 모두를 [change] 로 바꾼다(끼어든 다른 곡은 그대로).
  /// 묶음이 아니면 그 항목 하나. setState 안에서 부른다.
  void _updateSameSong(int uid, PraiseSong Function(PraiseSong) change) {
    final song = _songItem(uid);
    if (song == null) return;
    final uids = _songOf(uid)?.uids ?? [uid];
    for (var i = 0; i < _stagingItems.length; i++) {
      final e = _stagingItems[i];
      final item = e.item;
      if (item is SongStagingItem &&
          uids.contains(e.uid) &&
          _isSameSong(item.song, song)) {
        _stagingItems[i] = (
          uid: e.uid,
          item: SongStagingItem(change(item.song)),
        );
      }
    }
  }

  PraiseSong? _songItem(int uid) =>
      switch (_stagingItems.where((e) => e.uid == uid).firstOrNull?.item) {
        SongStagingItem(:final song) => song,
        _ => null,
      };

  /// 네이티브 싱어 창에 코드를 보낼지. Windows 싱어 창은 2차라 macOS 만.
  bool get _nativeSingerChords =>
      Platform.isMacOS && _presenterView.singerChords;

  Future<void> _toggleSingerWindow() async {
    if (_isSingerOpen) {
      await _closeSingerWindow();
      return;
    }
    if (!_isPresentationOpen) return;
    try {
      final json = _buildSingerViewData().toJson();
      await _presentationChannel.invokeMethod('openSingerWindow', {
        ...json,
        'screen': await _screenIndex(_singerScreen, singer: true),
      });
      _lastSingerJson = _singerDedupeKey(json);
      if (mounted) setState(() => _isSingerOpen = true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('싱어 화면 열기 실패: $e')));
    }
  }

  // ── 휴대폰 화면(싱어창·발표자 모드) ──────────────────────────────────────

  /// 켜져 있지 않으면 켜고, 휴대폰에서 열 주소를 보여 준다. 다이얼로그에서 끌 수 있다.
  bool _isMobileSingerBusy = false; // 두 번 눌러 다이얼로그가 둘 뜨지 않게

  /// 사용자가 휴대폰 화면을 켰고 '끄기'를 누르지 않았다. 발표를 끝내면 서버는 꺼지지만
  /// 다음 발표를 시작할 때 저절로 다시 켠다(앱 실행 동안만).
  bool _mobileWebWanted = false;

  /// 발표자 PIN 을 서버에 넣는다(처음 한 번 파일에서 읽고, 없으면 새로 만든다).
  Future<void> _ensurePresenterPin() async {
    if (_singerWeb.presenterPin.isNotEmpty) return;
    _singerWeb.presenterPin = await _presenterPinStore.load();
  }

  Future<void> _restartMobileWeb() async {
    try {
      await _ensurePresenterPin();
      await _singerWeb.start();
    } catch (e) {
      await AppLogger.instance.error('[singer-web] 다시 켜기 실패', e);
      _showSnack('휴대폰 화면을 다시 켜지 못했습니다. 발표 보기의 휴대폰 버튼으로 다시 켜 주세요.');
      return;
    }
    if (!mounted) return;
    setState(() {});
    await _sendSingerView();
  }

  Future<void> _showMobileSinger() async {
    if (_isMobileSingerBusy) return;
    _isMobileSingerBusy = true;
    try {
      await _showMobileSingerDialog();
    } finally {
      _isMobileSingerBusy = false;
    }
  }

  Future<void> _showMobileSingerDialog() async {
    try {
      await _ensurePresenterPin();
      // 앞서 걸어 둔 stop(발표 종료) 이 있으면 그 뒤에 켜진다.
      await _singerWeb.start();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('휴대폰 화면 켜기 실패: $e')));
      return;
    }
    _mobileWebWanted = true;
    if (!mounted) return;
    setState(() {});
    await _sendSingerView();
    final addresses = await SingerWebServer.lanAddresses();
    if (!mounted) return;
    // 싱어창(보기만, `/`) / 발표자 모드(넘기기·페이지 고르기·블랙아웃, `/presenter`). 경로가 달라 QR 도 다르다.
    var remote = false;
    // 주소 줄과 QR 을 왼쪽에 맞춘다(주소 길이가 달라도 QR 이 같은 자리에).
    Widget qr(String url) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SelectableText(
                url,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 4),
            // 단톡방 등에 붙여 넣기 쉽게.
            _CopyTextButton(text: url),
          ],
        ),
        const SizedBox(height: 8),
        // 휴대폰 카메라가 어두운 테마에서도 읽게 늘 흰 바탕.
        // QrImageView 는 안에 LayoutBuilder 가 있어 AlertDialog 의 크기 재기
        // (intrinsic/dry layout)에서 터진다. 그래서 QrPainter 를 직접 그린다.
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(10),
          child: CustomPaint(
            size: const Size.square(180),
            painter: QrPainter(data: url, version: QrVersions.auto),
          ),
        ),
      ],
    );
    final stop = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final urls = [
            for (final a in addresses) _singerWeb.urlFor(a, remote: remote),
          ];
          return AlertDialog(
            // QR 이 두 줄(바깥 망 + 같은 망)이라 작은 화면에서 넘치지 않게.
            scrollable: true,
            title: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('휴대폰 화면 연결'),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('싱어창')),
                    ButtonSegment(value: true, label: Text('발표자 모드')),
                  ],
                  selected: {remote},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) =>
                      setDialogState(() => remote = v.first),
                ),
              ],
            ),
            // 발표가 끝나 서버가 꺼지면 QR 대신 꺼졌다고 보여 준다(찍어도 접속이 안 되므로).
            content: ValueListenableBuilder<bool>(
              valueListenable: _singerWeb.running,
              builder: (context, running, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!running)
                    const Text(
                      '휴대폰 화면이 꺼졌습니다. 발표를 다시 시작하면 같은 주소로 다시 켜지고, '
                      '열어 둔 휴대폰은 저절로 다시 연결됩니다.',
                    )
                  else ...[
                    // 다른 망(LTE·다른 와이파이)용 공개 주소. 터널은 몇 초 걸려서 따로 듣는다.
                    ValueListenableBuilder<TunnelState>(
                      valueListenable: _singerWeb.tunnel,
                      builder: (context, state, _) => switch (state) {
                        TunnelState.ready => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '어느 망에서든(LTE 포함) 이 QR 이나 주소로 열 수 있습니다.\n'
                              '이 주소는 발표를 다시 시작하면 바뀌므로 그때는 새 QR 로 여세요.',
                            ),
                            const SizedBox(height: 8),
                            qr(_singerWeb.publicUrl(remote: remote)!),
                            const SizedBox(height: 16),
                          ],
                        ),
                        TunnelState.connecting => const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: Text('바깥 망 주소를 만드는 중...'),
                        ),
                        TunnelState.failed => const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: Text(
                            '바깥 망 연결이 안 됩니다. 자동으로 다시 시도하는 중입니다.\n'
                            '인터넷 연결을 확인해 주세요. 같은 와이파이 주소는 그대로 쓸 수 있습니다.',
                          ),
                        ),
                        TunnelState.missing => Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '다른 망(LTE 등)에서도 보려면 cloudflared 가 필요합니다.',
                              ),
                              const SizedBox(height: 8),
                              _CloudflaredInstallButton(
                                onInstalled: _singerWeb.retryTunnel,
                                onOpenDownloadPage: () => _openUrl(
                                  'https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/',
                                ),
                              ),
                            ],
                          ),
                        ),
                        TunnelState.off => const SizedBox.shrink(),
                      },
                    ),
                    if (remote) ...[
                      PresenterPinRow(
                        pin: _singerWeb.presenterPin,
                        onChange: () async {
                          final pin = await _askPresenterPin();
                          if (pin == null) return;
                          // 서버에는 바로 넣는다(저장에 실패해도 이번 실행 동안은 새 PIN).
                          _singerWeb.presenterPin = pin;
                          await _presenterPinStore.save(pin);
                          if (context.mounted) setDialogState(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '발표자 휴대폰에서 이 주소를 열고 PIN 을 넣으면 들어옵니다. 한 번 넣은 휴대폰은 같은 와이파이 주소로 열 때 다음부터 묻지 않습니다'
                        '(바깥 망 주소는 발표마다 바뀌어 그때마다 PIN 을 넣습니다).\n'
                        '관객 화면이 PC 화면을 복제하고 있으면 PIN 이 관객에게 보일 수 있으니 이 창은 발표 전에 여세요.\n'
                        'PIN 을 바꾸면 들어와 있던 휴대폰도 다시 PIN 을 물어봅니다.\n'
                        '맨 위 ◀ 이전 · 다음 ▶ 이나 아래 \'모든 페이지\'에서 페이지를 눌러 관객 화면을 옮깁니다. '
                        '\'싱어창\'으로 바꾸면 밀어서 넘기기·두 손가락 확대·발표자 메모를 쓸 수 있고, '
                        '\'화면 끄기\' 길게 누르기 = 블랙아웃.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                    ] else ...[
                      const Text(
                        '가사만 보는 화면입니다. PIN 없이 누구나 열 수 있고, 페이지는 넘길 수 없습니다.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    const Text(
                      '같은 와이파이에 연결된 휴대폰 카메라로 QR 을 찍거나 브라우저에서 주소를 여세요.',
                    ),
                    const SizedBox(height: 12),
                    if (urls.isEmpty)
                      const Text('네트워크 주소를 찾지 못했습니다. 와이파이 연결을 확인해 주세요.')
                    else
                      // 다이얼로그를 열 때마다 지금 주소로 새로 만든다(IP 가 바뀌어도 맞게).
                      // 와이파이·유선처럼 주소가 여럿이면 주소마다 QR 을 붙인다(와이파이·유선이 앞).
                      Wrap(
                        spacing: 20,
                        runSpacing: 16,
                        children: [for (final url in urls) qr(url)],
                      ),
                    const SizedBox(height: 12),
                    Text(
                      '처음 켤 때 방화벽이 "들어오는 연결 허용"을 물으면 허용해 주세요.\n'
                      '같은 와이파이 주소는 늘 같아서(포트 ${SingerWebServer.preferredPort}) 즐겨찾기에 넣어 두면 다음에도 그대로 열립니다. '
                      '발표를 끝냈다 다시 시작해도 열어 둔 휴대폰은 저절로 다시 연결됩니다.\n'
                      '단, PC 의 IP 가 바뀌거나 다른 프로그램이 포트 ${SingerWebServer.preferredPort} 을 쓰고 있으면 주소가 바뀝니다(위 주소를 확인하세요).\n'
                      '같은 와이파이 주소로 열면 휴대폰 화면 꺼짐 방지가 안 되니 휴대폰 자동 잠금을 꺼 두세요.\n'
                      '발표를 끝내면 잠시 꺼졌다가 다음 발표를 시작하면 다시 켜집니다. 완전히 끄려면 \'끄기\'를 누르세요.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('끄기'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('닫기'),
              ),
            ],
          );
        },
      ),
    );
    if (stop == true) {
      _mobileWebWanted = false;
      await _singerWeb.stop();
      if (mounted) setState(() {});
    }
  }

  /// 새 발표자 PIN(숫자 4자리)을 묻는다. 취소하면 null.
  Future<String?> _askPresenterPin() => showDialog<String>(
    context: context,
    builder: (_) => PresenterPinDialog(initial: _singerWeb.presenterPin),
  );

  // ── 모니터 선택 ─────────────────────────────────────────────────────────

  Future<List<ScreenInfo>> _getScreens() async {
    try {
      final list = await _presentationChannel.invokeMethod<List<dynamic>>(
        'getScreens',
      );
      return [
        for (final (i, s) in (list ?? const []).indexed)
          ScreenInfo.fromJson(i, s as Map),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// 네이티브에 넘길 모니터 번호. -1 = 자동. 고른 모니터가 지금 없거나, 메인 창이 그쪽으로
  /// 옮겨 갔거나, 싱어가 관객과 같은 모니터면 자동으로 연다(조작 화면·관객 화면을 덮지 않게).
  Future<int> _screenIndex(ScreenChoice? choice, {bool singer = false}) async {
    if (choice == null) return -1;
    final screens = await _getScreens();
    final index = ScreenChoice.resolve(choice, screens);
    if (index < 0 || screens[index].isMain) return -1;
    if (singer && index == ScreenChoice.resolve(_audienceScreen, screens)) {
      return -1;
    }
    return index;
  }

  Future<void> _showScreenMenu(BuildContext anchor) async {
    final screens = await _getScreens();
    if (!mounted || !anchor.mounted) return;
    final box = anchor.findRenderObject() as RenderBox;
    final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(box.size.bottomLeft(Offset.zero), ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final audienceIndex = ScreenChoice.resolve(_audienceScreen, screens);
    final singerIndex = ScreenChoice.resolve(_singerScreen, screens);

    // 메인 창 모니터와 다른 쪽 창이 고른 모니터는 고를 수 없다(전체화면이 서로를 덮는다).
    List<PopupMenuEntry<(bool, ScreenInfo?)>> group(
      String title,
      bool singer,
      int selected,
      int taken,
    ) => [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
      CheckedPopupMenuItem(
        value: (singer, null),
        checked: selected < 0,
        child: const Text('자동'),
      ),
      for (final s in screens)
        CheckedPopupMenuItem(
          value: (singer, s),
          checked: selected == s.index,
          enabled: !s.isMain && s.index != taken,
          child: Text(
            s.index == taken
                ? '${s.label} · ${singer ? '관객' : '싱어'} 화면'
                : s.label,
          ),
        ),
    ];

    final picked = await showMenu<(bool, ScreenInfo?)>(
      context: context,
      position: position,
      items: [
        ...group('관객 화면', false, audienceIndex, singerIndex),
        const PopupMenuDivider(),
        ...group('싱어 화면', true, singerIndex, audienceIndex),
        const PopupMenuDivider(),
        PopupMenuItem(
          onTap: _openObsDialog,
          child: const Text('OBS 자막 (방송 브라우저 소스)…'),
        ),
      ],
    );
    if (picked == null || !mounted) return;
    final (singer, screen) = picked;
    final choice = screen == null
        ? null
        : ScreenChoice(screen.index, screen.name);
    setState(() {
      if (singer) {
        _singerScreen = choice;
      } else {
        _audienceScreen = choice;
      }
    });
    await _screenStore.save(_audienceScreen, _singerScreen);
    // 이미 떠 있으면 고른 모니터로 바로 옮긴다('자동'은 다음에 열 때부터).
    if (screen == null) return;
    try {
      if (singer && _isSingerOpen) {
        final json = _buildSingerViewData().toJson();
        await _presentationChannel.invokeMethod('openSingerWindow', {
          ...json,
          'screen': screen.index,
        });
        _lastSingerJson = _singerDedupeKey(json);
      } else if (!singer && _isPresentationOpen) {
        final pageData = (await _presentablePage(
          _currentSlideIndex,
          _allSlides,
        ))!;
        await _presentationChannel.invokeMethod('openWindow', {
          ...pageData.toJson(),
          'screen': screen.index,
        });
      }
    } catch (_) {}
  }

  Future<void> _closeSingerWindow() async {
    if (!_isSingerOpen) return;
    try {
      await _presentationChannel.invokeMethod('closeSingerWindow');
    } catch (_) {}
    if (mounted) setState(() => _isSingerOpen = false);
  }

  // 경과 시간은 흐르는 동안 매번 달라서 빼고 비교한다. 시계 쪽이 바뀌면 rev 가 바뀐다.
  static String _singerDedupeKey(Map<String, dynamic> json) => jsonEncode({
    ...json,
    'clock': {...?(json['clock'] as Map?)}..remove('elapsed_ms'),
  });

  // 마지막으로 싱어 창에 보낸 JSON. 싱어 화면은 스타일을 안 쓰므로 디자인 슬라이더를
  // 끌 때처럼 내용이 그대로면 다시 보내지 않는다(macOS 는 보낼 때마다 HTML 을 통째로 다시 읽는다).
  String? _lastSingerJson;

  /// 관객 화면 미디어 레이어가 0.25초마다 보내는 재생 위치. 발표 보기 재생바만 다시 그린다
  /// (이 큰 화면 전체를 setState 하지 않게). 미디어가 바뀌면 새 레이어가 보낼 때까지 null.
  final ValueNotifier<MediaPlayback?> _mediaPlayback = ValueNotifier(null);
  String? _sentMediaKey;

  void _noteSentMedia(SlidePageData page) {
    // 음악이 바뀌거나 그룹 밖으로 나가면 발표 창이 새로 틀므로 '멈춤' 표시도 푼다.
    final bgmKey = page.bgm?.key;
    if (bgmKey != _sentBgmKey) {
      _sentBgmKey = bgmKey;
      if (_bgmPaused && mounted) setState(() => _bgmPaused = false);
    }
    if (page.mediaKey == _sentMediaKey) return;
    _sentMediaKey = page.mediaKey;
    _mediaPlayback.value = null;
  }

  Future<void> _seekMedia(double seconds) async {
    if (!_isPresentationOpen) return;
    try {
      await _presentationChannel.invokeMethod('mediaSeek', {'t': seconds});
    } catch (_) {}
  }

  Future<void> _sendSingerView([List<_SlideInfo>? slides]) async {
    if (!_isSingerOpen && !_singerWeb.isRunning) return;
    slides ??= _allSlides; // getter 가 매번 목록을 새로 만들므로 한 번만
    final json = _buildSingerViewData(slides).toJson();
    if (_singerWeb.isRunning) {
      _singerWeb.update({
        ..._buildSingerViewData(slides, true).toJson(),
        // 리모컨에만 간다(SingerWebServer.remoteOnlyKeys).
        'note': _slideNotes[_currentNoteKey(slides)] ?? '',
        'zoom': _zoomJson,
        'message': _presenterMessage,
        'message_id': _presenterMessageId,
        // 발표자 모드 '모든 페이지'. 서버가 판 값(pages_rev)만 JSON 에 싣고 목록은 /pages 로 준다.
        'pages': phonePageList([
          for (final s in slides)
            (
              stagingUid: s.stagingUid,
              pageIndexInItem: s.pageIndexInItem,
              isAutoSpacer: s.isAutoSpacer,
              mainText: s.mainText,
              title: s.title,
              imagePath: s.imagePath,
            ),
        ]),
      });
    }
    if (!_isSingerOpen) return;
    final encoded = _singerDedupeKey(json);
    if (encoded == _lastSingerJson) return;
    try {
      await _presentationChannel.invokeMethod('updateSinger', json);
      // 보낸 게 확인된 뒤에만 기록한다. 실패하면 다음 갱신 때 다시 보낸다.
      _lastSingerJson = encoded;
    } catch (_) {}
  }

  /// 메시지 보내기('' = 지우기). 휴대폰은 알림처럼 띄우고, 60초 뒤 여기서 비워 다시 보낸다
  /// (기준 시계는 PC 하나 — 새로 보내면 다시 센다).
  void _setPresenterMessage(String message) {
    _messageTimer?.cancel();
    _messageTimer = message.isEmpty
        ? null
        : Timer(const Duration(seconds: 60), () {
            _messageTimer = null;
            if (mounted) _setPresenterMessage('');
          });
    setState(() {
      _presenterMessage = message;
      if (message.isNotEmpty) _presenterMessageId++;
    });
    _sendSingerView();
  }

  // 발표를 끝내면 서버도 꺼지므로 여기 한 곳에서 비운다. 발표 중에 서버만 꺼도 받을 곳이 없어 같이 비운다.
  void _clearMessageIfServerOff() {
    if (_singerWeb.running.value) return;
    _messageTimer?.cancel();
    _messageTimer = null;
    if (_presenterMessage.isNotEmpty) setState(() => _presenterMessage = '');
  }

  /// 발표자 모드 썸네일용으로 그림 페이지를 폭 320 PNG 로 줄인다([SingerWebServer.thumbnailer]).
  /// 사진형 페이지는 320 이어도 100KB 를 넘을 수 있어 넘으면 240 → 160 으로 한 번씩 더 줄인다.
  /// 서버가 하나씩 차례로 부른다. 못 읽으면 null(서버가 원본을 보낸다).
  static Future<List<int>?> _phoneThumbnail(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      Uint8List? png;
      for (final width in const [320, 240, 160]) {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        final codec = await ui.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: (w, h) => w <= width
              ? ui.TargetImageSize(width: w, height: h)
              : ui.TargetImageSize(
                  width: width,
                  height: (h * width / w).round().clamp(1, 1 << 14),
                ),
        );
        final frame = await codec.getNextFrame();
        codec.dispose();
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        frame.image.dispose();
        png = data?.buffer.asUint8List();
        // ponytail: 160 이 최소 — 그래도 100KB 를 넘으면 그대로 보낸다.
        if (png == null || png.length < 100 * 1024) break;
      }
      return png;
    } catch (_) {
      return null;
    }
  }

  // 확대 영역 판을 PC 를 끄는 동안(마우스 움직임마다)·메모를 칠 때(글자마다) 리모컨 갱신을 묶어서 보낸다.
  // 그때마다 _allSlides 를 새로 만들고 이미지 파일을 stat 하면 끌기·입력이 버벅인다.
  Timer? _remoteSyncTimer;

  void _scheduleRemoteSync() {
    if (!_singerWeb.isRunning || _remoteSyncTimer != null) return;
    _remoteSyncTimer = Timer(const Duration(milliseconds: 100), () {
      _remoteSyncTimer = null;
      if (mounted) _sendSingerView();
    });
  }

  // 관객 화면 확대 명령과 휴대폰 리모컨이 같은 값을 쓴다(x·y = 왼쪽 위).
  Map<String, Object> get _zoomJson => {
    'on': _isZoomOn,
    'x': _zoomCenter.dx - _zoomScale / 2,
    'y': _zoomCenter.dy - _zoomScale / 2,
    'size': _zoomScale,
  };

  // 발표 보기 메모칸과 같은 키(_PresenterConsoleState._keyAt). 자동 여백·맨 앞 빈 페이지는 메모가 없다.
  String _currentNoteKey(List<_SlideInfo> slides) {
    if (slides.isEmpty) return '';
    // _buildSingerViewData 와 같게 자른다(페이지를 지워 번호가 끝을 넘었을 때).
    final info = slides[_currentSlideIndex.clamp(0, slides.length - 1)];
    if (info.isAutoSpacer || info.stagingUid == _leadingBlankUid) return '';
    return _slideKey(info.stagingUid, info.pageIndexInItem);
  }

  /// 휴대폰 발표자 주소 요청([SingerWebServer.onControl]) — 발표자 모드·싱어창 공통.
  Future<void> _handleRemoteControl(
    String action,
    Map<String, String> params,
  ) async {
    // 발표를 끝낸 뒤 늦게 온 요청은 버린다(다음 발표가 확대된 채 시작하는 등).
    if (!mounted || !_isPresentationOpen) return;
    double num(String key, double fallback) {
      final v = double.tryParse(params[key] ?? '');
      return v == null || !v.isFinite ? fallback : v; // NaN 은 clamp 를 그냥 지나간다
    }

    switch (action) {
      case 'next' || 'prev':
        // 휴대폰이 보던 쪽에서만 넘긴다. 늦게 온 요청·리모컨 두 대·PC 에서 먼저 넘긴 경우
        // 두 장씩 넘어가지 않게.
        if (int.tryParse(params['from'] ?? '') != _currentSlideIndex + 1) {
          return;
        }
        await (action == 'next' ? _nextSlide() : _prevSlide());
      case 'goto':
        // 발표자 모드 썸네일. 번호가 아니라 슬라이드 키라 그 사이 콘티가 바뀌어도 엉뚱한 쪽으로 안 간다.
        // 없어진 페이지면 무시한다(휴대폰이 2초 뒤 목록을 다시 받는다).
        final slides = _allSlides;
        final index = slides.indexWhere(
          (s) => _slideInfoKey(s) == params['id'],
        );
        if (index >= 0 && index != _currentSlideIndex) await _goToSlide(index);
      case 'blackout':
        if ((params['on'] == '1') != _isBlackout) await _toggleBlackout();
      case 'zoom':
        final on = params['on'] == '1';
        final size = num(
          'size',
          _zoomScale,
        ).clamp(_ZoomRegionOverlay._minScale, _ZoomRegionOverlay._maxScale);
        final x = num('x', 0).clamp(0.0, 1 - size);
        final y = num('y', 0).clamp(0.0, 1 - size);
        setState(() {
          _isZoomOn = on;
          if (on) {
            _zoomScale = size;
            _zoomCenter = Offset(x + size / 2, y + size / 2);
          }
        });
        await _sendZoom();
        // _sendZoom 의 리모컨 갱신은 묶어서 늦게 가므로, 응답에 새 확대가 실리게 바로 보낸다.
        await _sendSingerView();
    }
  }

  // ── OBS 자막 ────────────────────────────────────────────────────────

  Future<void> _initObs() async {
    final config = await _obsStore.load();
    if (!mounted) return;
    setState(() => _obsConfig = config);
    if (config.enabled) await _startObs();
  }

  Future<void> _startObs() async {
    await _obs.start(
      port: _obsConfig.port,
      key: _obsConfig.key,
      allowLan: _obsConfig.allowLan,
    );
    _syncObs();
  }

  String get _obsFamily =>
      _obsConfig.fontFamily.isEmpty ? _style.fontFamily : _obsConfig.fontFamily;

  /// 설정 창에서 값이 바뀔 때마다. 연결 칸(켜기·포트·키·망)이 바뀌었을 때만 서버를 다시 켠다.
  Future<void> _applyObsConfig(ObsOverlayConfig next) async {
    final old = _obsConfig;
    final restart =
        old.enabled != next.enabled ||
        old.port != next.port ||
        old.key != next.key ||
        old.allowLan != next.allowLan;
    // 디자인만 바뀌면(슬라이더를 끄는 동안 틱마다) 큰 화면을 다시 그리지 않는다. 앱 바 점은 켜기만 본다.
    if (old.enabled != next.enabled) {
      setState(() => _obsConfig = next);
    } else {
      _obsConfig = next;
    }
    // 저장은 0.3초 멈췄을 때 한 번(동시에 여러 번 쓰다 늦게 끝난 옛 값이 이기지 않게).
    _obsSaveTimer?.cancel();
    _obsSaveTimer = Timer(
      const Duration(milliseconds: 300),
      () => _obsStore.save(_obsConfig),
    );
    if (!restart) {
      _syncObs();
      return;
    }
    if (next.enabled) {
      await _startObs();
    } else {
      await _obs.stop();
    }
  }

  /// 지금 하는 일(setState 블록·build)이 끝난 바로 뒤에 한 번 맞춘다. 프레임을 기다리지 않는다 —
  /// 메인 창을 가리거나 최소화해 다시 그리지 않아도(휴대폰으로 블랙아웃 등) OBS 는 바뀌어야 한다.
  void _scheduleObsSync() {
    if (!_obs.isRunning || _obsSyncScheduled) return;
    _obsSyncScheduled = true;
    scheduleMicrotask(() {
      _obsSyncScheduled = false;
      if (mounted) _syncObs();
    });
  }

  /// 발표 화면 쪽 슬라이드 → OBS 자막에 필요한 칸만.
  ObsSlide? _obsSlideAt(List<_SlideInfo> slides, int index) {
    if (slides.isEmpty) return null;
    final s = slides[index.clamp(0, slides.length - 1)];
    return ObsSlide(
      mainText: s.mainText,
      subText: s.englishText,
      extraText: s.extraText,
      title: s.title,
      isBible: s.isBible,
      isSermon: s.background?.isSermon ?? false,
      hasImage: s.imagePath != null,
      hasMedia: s.media != null,
    );
  }

  /// 지금 페이지를 OBS 자막으로 보낸다(관객 화면 따라가기: 발표 중에만, 블랙아웃이면 투명).
  void _syncObs([List<_SlideInfo>? slides]) {
    if (!_obs.isRunning) return;
    final family = _obsFamily;
    _obs.setFonts(obsFontSources(family));
    _obs.update(
      obsCaptionFor(
        slide: _obsSlideAt(slides ?? _allSlides, _currentSlideIndex),
        presenting: _isPresentationOpen,
        blackout: _isBlackout,
        hidden: _obsHidden.value,
        config: _obsConfig,
      ),
      _obsConfig,
      family,
    );
  }

  Future<void> _openObsDialog() async {
    final slides = _allSlides;
    await showDialog<void>(
      context: context,
      builder: (context) => ObsOverlayDialog(
        config: _obsConfig,
        server: _obs,
        hidden: _obsHidden,
        audienceFont: _style.fontFamily,
        currentSlide: _obsSlideAt(slides, _currentSlideIndex),
        onChanged: _applyObsConfig,
      ),
    );
  }

  int _pageSendSeq = 0;

  /// 다음 [_sendCurrentSlide] 가 '한 칸 앞으로'([_nextSlide])인지 — 그때만 편집 페이지 효과를 싣는다.
  bool _forwardSend = false;

  /// 편집 페이지 단계 [index] 로 한 칸 앞으로 넘어갈 때의 효과(`SlidePageData.anim`). 바로 앞 슬라이드가 같은 항목의
  /// 앞 단계일 때만, 첫 단계(자동 시작 효과)는 다른 항목에서 들어올 때만. 효과가 없거나 모르면 null.
  /// 바탕·층 PNG 는 굽기 캐시(`PageComposer`)라 두 번째부터는 바로 나온다.
  Future<Map<String, dynamic>?> _pageAnimFor(
    int index,
    List<_SlideInfo> slides,
  ) async {
    if (index <= 0 || index >= slides.length) return null;
    final info = slides[index], prev = slides[index - 1];
    final bg = _itemBackgrounds[info.stagingUid];
    final elements = bg?.pageElements;
    final image = info.imagePath;
    if (bg == null || elements == null || image == null || info.isAutoSpacer) {
      return null;
    }
    if (!elements.any((e) => e.animIn != null || e.animOut != null)) {
      return null;
    }
    final item = _stagingItems
        .where((s) => s.uid == info.stagingUid)
        .firstOrNull
        ?.item;
    final levels = pageStepLevels(elements);
    if (item is! ImageStagingItem || item.imagePaths.length != levels.length) {
      return null;
    }
    // 시계만 나타나는 단계는 앞 장과 PNG 가 같아 경로로는 못 찾는다.
    final step = info.pageIndexInItem;
    if (step >= item.imagePaths.length || item.imagePaths[step] != image) {
      return null;
    }
    final sameItem = prev.stagingUid == info.stagingUid && !prev.isAutoSpacer;
    if (step == 0
        ? sameItem
        : !sameItem || prev.imagePath != item.imagePaths[step - 1]) {
      return null;
    }
    final t = pageAnimTransition(elements, levels[step]);
    if (t == null) return null;
    final base = await _composeFreeStep(bg, t.base);
    final layers = [
      for (final l in t.layers)
        await const PageComposer().compose(
          elements: l.elements,
          style: _style,
          transparent: true,
        ),
    ];
    return pageAnimJson(base, t.layers, layers);
  }

  Future<void> _sendCurrentSlide() async {
    // 페이지가 바뀌는 모든 곳(넘기기·점프·편집·디자인 변경)이 이 함수를 거치므로
    // 싱어 화면도 여기서 함께 갱신한다. 관객 화면을 먼저 보내 싱어 갱신을 기다리지 않게 한다.
    final slides = _allSlides;
    final seq = ++_pageSendSeq;
    final forward = _forwardSend;
    _forwardSend = false;
    // OBS 자막은 관객 창 응답·가사 PNG 굽기를 기다리지 않고 먼저(글자뿐이라 바로).
    _syncObs(slides);
    if (_isPresentationOpen) {
      try {
        final pageData = await _presentablePage(
          _currentSlideIndex,
          slides,
          isStale: () => seq != _pageSendSeq,
        );
        // 가사 PNG 를 굽는 사이 다음 페이지로 넘어갔으면 그쪽이 보낸다(옛 페이지가 늦게 덮지 않게).
        if (pageData == null || seq != _pageSendSeq || !_isPresentationOpen) {
          return;
        }
        var sent = pageData;
        if (forward && pageData.media == null && pageData.backdrop == null) {
          // 처음 넘길 때 층을 굽느라 늦으면 효과 없이 바로 보인다(다음 단계는 미리 굽는다).
          final anim = await _pageAnimFor(_currentSlideIndex, slides)
              .timeout(const Duration(milliseconds: 400), onTimeout: () => null)
              .catchError((Object _) => null);
          if (seq != _pageSendSeq || !_isPresentationOpen) return;
          if (anim != null) sent = pageData.withAnim(anim);
        }
        unawaited(
          _pageAnimFor(_currentSlideIndex + 1, slides).catchError((Object _) {
            return null;
          }),
        );
        _noteSentMedia(sent);
        await _presentationChannel.invokeMethod('updatePage', sent.toJson());
      } catch (_) {
        await _closeSingerWindow();
        await _singerWeb.stop();
        if (mounted) setState(() => _isPresentationOpen = false);
        return;
      }
    }
    await _sendSingerView(slides);
  }

  // 발표자 보기에서 현재 슬라이드 위 좌표(0~1)를 관객 화면에 그대로 넘긴다.
  Offset? _lastPointerPos;

  Future<void> _sendPointer(Offset? position) async {
    _lastPointerPos = position;
    if (!_isPresentationOpen) return;
    try {
      await _presentationChannel.invokeMethod('pointer', {
        'mode': position == null ? 'off' : _pointerMode.name,
        'x': position?.dx ?? 0.0,
        'y': position?.dy ?? 0.0,
        'size': _pointerSize,
      });
    } catch (_) {}
  }

  Future<void> _sendZoom() async {
    if (!_isPresentationOpen) return;
    try {
      await _presentationChannel.invokeMethod('zoom', _zoomJson);
    } catch (_) {}
    // 휴대폰 리모컨도 지금 확대 영역을 따라 그린다.
    _scheduleRemoteSync();
  }

  Future<void> _prevSlide() async {
    final slides = _allSlides;
    if (slides.isEmpty || _currentSlideIndex <= 0) return;
    setState(() {
      _currentSlideIndex--;
      if (!_isPresentationOpen) {
        _previewStagingUid = slides[_currentSlideIndex].stagingUid;
      }
    });
    await _sendCurrentSlide();
  }

  Future<void> _nextSlide() async {
    final slides = _allSlides;
    if (slides.isEmpty || _currentSlideIndex >= slides.length - 1) return;
    setState(() {
      _currentSlideIndex++;
      if (!_isPresentationOpen) {
        _previewStagingUid = slides[_currentSlideIndex].stagingUid;
      }
    });
    _forwardSend = true;
    await _sendCurrentSlide();
  }

  // 자동 넘기기 타이머가 시간이 찼을 때. 발표 중이 아니거나 마지막 페이지면 멈춘다.
  Future<void> _autoAdvanceSlide() async {
    final timer = _presenterView.autoAdvance;
    if (!mounted || !_isPresentationOpen) {
      timer.stop();
      return;
    }
    // 횟수가 찬 마지막 넘김이면 타이머는 이미 멈춰 있다(`_fire` 가 먼저 멈춘다).
    final countDone =
        !timer.isRunning && timer.maxCount != null && timer.repeat;
    await _nextSlide();
    if (mounted && countDone) {
      _showSnack('정한 ${timer.maxCount}회를 넘겨 자동 넘기기를 멈췄습니다.');
    }
    // 마지막 페이지에 닿았으면(이미 끝이었어도) 더 넘길 곳이 없으니 여기서 멈춘다.
    if (mounted &&
        _currentSlideIndex >= _allSlides.length - 1 &&
        timer.isRunning) {
      timer.stop();
      _showSnack('마지막 페이지라 자동 넘기기를 멈췄습니다.');
    }
  }

  Future<void> _editSlide(int slideIndex) async {
    final slides = _allSlides;
    if (slideIndex >= slides.length) return;
    final info = slides[slideIndex];
    if (info.imagePath != null &&
        !info.isAutoSpacer &&
        _isFreePage(info.stagingUid)) {
      return _editFreePage(info.stagingUid);
    }
    if (info.imagePath != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('가져온 PPT 슬라이드는 내용을 수정할 수 없습니다.')),
      );
      return;
    }
    if (info.isAutoSpacer) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('여백 페이지는 수정할 수 없습니다. "빈 페이지 추가"로 만든 페이지만 수정할 수 있어요.'),
        ),
      );
      return;
    }

    // 글자 모양은 찬양·성경 글 페이지만(빈 페이지는 서식을 안 둔다).
    final canFormat = !info.isBlank && info.mainText.trim().isNotEmpty;
    final result = await showDialog<(String, String, String, PageEntry?)?>(
      context: context,
      builder: (_) => _SlideQuickEditDialog(
        formatStyle: canFormat ? info.styleOn(_style, formatted: false) : null,
        format: info.pageFormat,
        swatches: _textSwatches,
        mainText: info.mainText,
        englishText: info.englishText,
        extraText: info.extraText,
        isBible: info.isBible,
        title: info.title,
        subLabel: _subFieldLabel(info.isBible),
        extraLabel: _extraFieldLabel(info.isBible),
        onConvert: canFormat ? () => _convertPageToFreePage(info) : null,
      ),
    );
    if (result == null || !mounted) return;
    final (newMain, newEnglish, newExtra, newFormat) = result;
    await _applySlideEdit(
      info,
      newMain,
      newEnglish,
      newExtra,
      slideIndex,
      newFormat: canFormat ? newFormat : info.pageFormat,
    );
  }

  /// 찬양·성경 글 페이지 한 장을 슬라이드 편집 페이지(그림)로 바꿔 일부 글자만 서식을 줄 수 있게 한다.
  /// 대가: 그 페이지는 역본 바꾸기·보조 언어 다시 입히기·가사 검색·코드에서 빠진다.
  /// 곡이면 앞/편집/뒤로 나뉜다. 편집 창을 취소하면 아무것도 안 바뀐다.
  Future<void> _convertPageToFreePage(_SlideInfo info) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('자유 편집 페이지로 바꾸기'),
        content: const Text(
          '이 페이지는 그림 페이지가 되어 역본 바꾸기·보조 언어 다시 입히기·가사 검색·코드 기능이 '
          '이 페이지에서는 사라지고, 헌금송 띠·배경 영상도 이 페이지에서는 빠집니다. '
          '수정 창에 입력 중이던 글·글자 모양은 반영되지 않고 저장된 원래 글로 바뀝니다. '
          '다른 편집을 하기 전까지 ⌘/Ctrl+Z 로 되돌릴 수 있습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('바꾸기'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final style = info.styleOn(_style);
    final result = await _showPageEditor(
      name: info.title ?? '',
      background: SlideBackground(
        color: style.backgroundColor,
        imagePath: style.backgroundImagePath,
        pageElements: freePageElements(
          style,
          main: info.mainText,
          sub: info.englishText,
          extra: info.extraText,
          isBible: info.isBible,
          title: info.title,
          header: info.bibleHeader,
        ),
      ),
    );
    if (result == null || !mounted) return;
    _trackedEdit('페이지를 자유 편집 페이지로 바꿨습니다.', '자유 편집 페이지 변환을 되돌렸습니다.', () {
      _replacePageWithFree(
        info.stagingUid,
        info.pageIndexInItem,
        ImageStagingItem(
          sourceName: result.name,
          imagePaths: result.imagePaths,
        ),
        result.background.copyWith(pageElements: result.elements),
      );
    });
  }

  /// 곡·성경 항목 [uid] 의 [page] 장만 [item](편집 페이지 그림)으로 바꾼다. 곡이면 앞/편집/뒤로 나누고
  /// 사이에 자동 여백이 끼지 않게 잇는다. 글자 서식은 그림이 되었으므로 새 항목에 옮기지 않는다.
  /// setState 안에서 부른다.
  void _replacePageWithFree(
    int uid,
    int page,
    ImageStagingItem item,
    SlideBackground background,
  ) {
    var index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return;
    final old = _stagingItems[index].item;
    final total = _pageCount(old);
    var pageUid = uid;
    if (total > 1) {
      final parts = [
        [for (var j = 0; j < page; j++) j],
        [page],
        [for (var j = page + 1; j < total; j++) j],
      ].where((p) => p.isNotEmpty).toList();
      final uids = _rebuildItem(index, parts, {});
      pageUid = uids[page == 0 ? 0 : 1].first;
      // 마지막 조각 말고는 뒤와 여백 없이 잇는다(원래 한 곡이었다).
      _noSpacerUids.addAll(uids.expand((u) => u).toList()..removeLast());
      index = _stagingItems.indexWhere((e) => e.uid == pageUid);
    } else if (old is BibleStagingItem) {
      // 말씀 → 말씀은 여백이 없었다. 그림이 되어도 장 수가 늘지 않게 이어 둔다.
      if (index + 1 < _stagingItems.length &&
          _stagingItems[index + 1].item is BibleStagingItem) {
        _noSpacerUids.add(uid);
      }
      if (index > 0 && _stagingItems[index - 1].item is BibleStagingItem) {
        _noSpacerUids.add(_stagingItems[index - 1].uid);
      }
    }
    _stagingItems[index] = (uid: pageUid, item: item);
    _itemFormats.remove(pageUid);
    _itemBackgrounds[pageUid] = background;
    _previewStagingUid = pageUid;
  }

  /// 한 장 고치기의 보조·추가 보조 칸 이름. 지금 고른 언어·역본 이름을 붙인다.
  String _subFieldLabel(bool isBible) => isBible
      ? '보조 역본${_style.bibleSubVersion.isEmpty ? '' : ' · ${_style.bibleSubVersion}'} (비워도 됩니다)'
      : '보조 · ${_style.subLanguage} 가사 (비워도 됩니다)';

  String _extraFieldLabel(bool isBible) {
    final name = isBible ? _style.bibleExtraVersion : _style.extraLanguage;
    final kind = isBible ? '추가 역본' : '추가 보조';
    return name.isEmpty ? '$kind (비워도 됩니다)' : '$kind · $name (비워도 됩니다)';
  }

  /// 미리보기에서 바로 고친 글을 담는다. 바뀐 게 없으면 아무것도 안 한다.
  void _applyInlineEdit(
    int slideIndex,
    _SlideInfo info,
    String main,
    String sub,
    String extra,
  ) {
    if (main == info.mainText &&
        sub == info.englishText &&
        extra == info.extraText) {
      return;
    }
    // 찬양에서 빈 줄은 페이지 나눔이라, 엔터 두 번에 페이지·보조 가사 짝이 밀리지 않게 뺀다.
    String tidy(String text) => info.isBible || info.isBlank
        ? text
        : text.replaceAll(RegExp(r'\n([ \t]*\n)+'), '\n').trim();
    _applySlideEdit(
      info,
      tidy(main),
      tidy(sub),
      tidy(extra),
      slideIndex,
      newFormat: info.pageFormat,
    );
  }

  Future<void> _applySlideEdit(
    _SlideInfo info,
    String newMain,
    String newEnglish,
    String newExtra,
    int slideIndex, {
    PageEntry? newFormat,
  }) async {
    if (info.isAutoSpacer) return;

    final stagingIndex = _stagingItems.indexWhere(
      (e) => e.uid == info.stagingUid,
    );
    if (stagingIndex == -1) return;

    final entry = _stagingItems[stagingIndex];
    final item = entry.item;

    StagingItem newItem;
    if (item is SongStagingItem) {
      final song = item.song;
      final pairs = List.of(song.pairedPages);

      if (info.pageIndexInItem < pairs.length) {
        final old = pairs[info.pageIndexInItem];
        pairs[info.pageIndexInItem] = (
          korean: newMain,
          english: newEnglish,
          extra: newExtra,
          // 원본 가사를 고쳤으면 그 페이지 코드는 짝이 안 맞으니 뺀다(다시 맞추지 않는다, §3-7).
          chord: newMain == old.korean ? old.chord : '',
          form: old.form,
        );
      }

      newItem = SongStagingItem(_songWithPages(song, pairs));
    } else if (item is BibleStagingItem) {
      newItem = item.copyWith(
        text: newMain,
        subText: newEnglish,
        extraText: newExtra,
      );
    } else if (item is BlankStagingItem) {
      newItem = BlankStagingItem(
        mainText: newMain,
        englishText: newEnglish,
        extraText: newExtra,
        media: item.media,
      );
    } else {
      return;
    }

    _trackedEdit('페이지를 수정했습니다.', '페이지 수정을 되돌렸습니다.', () {
      _stagingItems[stagingIndex] = (uid: entry.uid, item: newItem);
      _carryPageFormat(entry.uid, info.mainText, newMain, newItem, newFormat);
    });
  }

  /// 페이지 글을 [oldMain] → [newMain] 으로 고친 항목 [uid] 의 서식을 새 글 키로 옮긴다.
  /// 옛 키는 같은 글이 다른 페이지에 남아 있지 않을 때만 지운다. setState 안에서 부른다.
  void _carryPageFormat(
    int uid,
    String oldMain,
    String newMain,
    StagingItem newItem,
    PageEntry? entry,
  ) {
    final newKey = pageKey(newMain);
    final oldKey = pageKey(oldMain);
    var f = _itemFormats[uid] ?? const PageFormat({});
    // 글을 고쳤는데 서식이 없으면 이미 그 글에 걸린 서식(다른 페이지의 같은 글)을 지우지 않는다.
    if (newKey != null && (entry != null || newKey == oldKey)) {
      f = f.withEntry(newKey, entry);
    }
    if (oldKey != null &&
        oldKey != newKey &&
        !livePageKeys(newItem).contains(oldKey)) {
      f = f.withEntry(oldKey, null);
    }
    if (f.isEmpty) {
      _itemFormats.remove(uid);
    } else {
      _itemFormats[uid] = f;
    }
  }

  /// 콘티에 담긴 항목의 본문을 통째로 고친다. 이 콘티에서만 유효하고
  /// 저장된 곡(DB)은 건드리지 않는다 — 담을 때 만든 스냅샷만 바뀐다.
  Future<void> _editStagingItemText(int uid) async {
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index == -1) return;
    final item = _stagingItems[index].item;
    if (item is ImageStagingItem) {
      if (_isFreePage(uid)) await _editFreePage(uid);
      return;
    }
    if (item is BlankStagingItem && item.media != null) {
      return _editMediaPage(uid, item);
    }
    if (item is SongStagingItem) return _editStagedSongLyrics(uid, item.song);

    final (mainText, subText, extraText, isBible) = switch (item) {
      SongStagingItem(:final song) => (
        song.lyrics,
        song.englishLyrics,
        song.extraLyrics,
        false,
      ),
      BibleStagingItem(:final text, :final subText, :final extraText) => (
        text,
        subText,
        extraText,
        true,
      ),
      BlankStagingItem(:final mainText, :final englishText, :final extraText) =>
        (mainText, englishText, extraText, false),
      _ => ('', '', '', false),
    };

    final result = await showDialog<(String, String, String, PageEntry?)?>(
      context: context,
      builder: (_) => _SlideQuickEditDialog(
        mainText: mainText,
        englishText: subText,
        extraText: extraText,
        extraLabel: _extraFieldLabel(isBible),
        isBible: isBible,
        title: item.displayTitle,
        heading: '이 콘티에서만 수정',
        helper: '빈 줄 1개 = 페이지 구분. 저장된 곡은 그대로 두고 이번 콘티에만 적용됩니다.',
        // 콘티에 담을 때 언어가 이미 확정되므로 여기서 언어를 고르지는 않는다.
        // 대신 지금 어느 언어 칸인지 이름으로 보여 준다 (바꾸려면 디자인 탭 '보조 언어').
        subLabel: isBible
            ? '보조 역본 본문 (비워도 됩니다)'
            : '${_style.subLanguage} 가사 (비워도 됩니다)',
        mainMaxLines: 12,
      ),
    );
    if (result == null || !mounted) return;
    final (newMain, newSub, newExtra, _) = result;

    final StagingItem newItem = switch (item) {
      SongStagingItem(:final song) => SongStagingItem(
        song.copyWith(
          lyrics: normalizeEditableLyrics(newMain),
          englishLyrics: normalizeEditableLyrics(newSub),
          extraLyrics: normalizeEditableLyrics(newExtra),
        ),
      ),
      BibleStagingItem() => item.copyWith(
        text: newMain,
        subText: newSub,
        extraText: newExtra,
      ),
      BlankStagingItem(:final media) => BlankStagingItem(
        mainText: newMain,
        englishText: newSub,
        extraText: newExtra,
        media: media,
      ),
      _ => item,
    };

    setState(() {
      _stagingItems[index] = (uid: uid, item: newItem);
      // 페이지 수가 달라지면 "발표 중 삭제" 표시가 엉뚱한 페이지를 가리킨다.
      _deletedSlideKeys.removeWhere((k) => k.startsWith('$uid:'));
      _clampCurrentSlideIndex();
    });
    if (_isPresentationOpen) await _sendCurrentSlide();
  }

  /// 곡은 가사 수정 창(페이지 표)으로 고친다. 언어는 담을 때 확정된 것이라 이름만 보여 준다.
  Future<void> _editStagedSongLyrics(int uid, PraiseSong song) async {
    final extra =
        _style.extraLanguage.isNotEmpty &&
            _style.extraLanguage != _style.subLanguage
        ? _style.extraLanguage
        : (song.extraLyrics.isNotEmpty ? '추가 보조' : '');
    final result = await showDialog<SongEditResult>(
      context: context,
      builder: (_) => LyricsEditorDialog(
        song: song,
        subLanguage: _style.subLanguage,
        extraLanguage: extra,
        style: _style,
        contiOnly: true,
      ),
    );
    if (result == null || !mounted) return;
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index == -1) return;
    final newItem = SongStagingItem(result.$1);
    // 글이 바뀐 페이지의 글자 모양은 버린다(키가 글이라 어차피 안 맞는다).
    final oldFormat = _itemFormats[uid];
    final keptFormat = oldFormat?.pruneTo(livePageKeys(newItem));
    final lost =
        (oldFormat?.pages.length ?? 0) - (keptFormat?.pages.length ?? 0);
    setState(() {
      _stagingItems[index] = (uid: uid, item: newItem);
      // 표시 제목·원래 조는 곡 하나의 값이라 한 묶음의 같은 곡 조각에 모두 적용한다.
      if (result.$1.contiTitle != song.contiTitle) {
        _updateSameSong(
          uid,
          (s) => s.copyWith(contiTitle: result.$1.contiTitle),
        );
      }
      if (result.$1.chordKey != song.chordKey) {
        _updateSameSong(uid, (s) => s.copyWith(chordKey: result.$1.chordKey));
      }
      if (keptFormat != null) {
        keptFormat.isEmpty
            ? _itemFormats.remove(uid)
            : _itemFormats[uid] = keptFormat;
      }
      // 페이지 수가 달라지면 "발표 중 삭제" 표시가 엉뚱한 페이지를 가리킨다.
      _deletedSlideKeys.removeWhere((k) => k.startsWith('$uid:'));
      _clampCurrentSlideIndex();
    });
    if (lost > 0) _showSnack('글이 바뀐 $lost페이지의 글자 모양(색·크기)은 지워졌습니다.');
    if (_isPresentationOpen) await _sendCurrentSlide();
  }

  Future<void> _goToSlide(int index) async {
    final slides = _allSlides;
    if (index < 0 || index >= slides.length) return;
    setState(() {
      _currentSlideIndex = index;
      if (!_isPresentationOpen) _previewStagingUid = slides[index].stagingUid;
    });
    await _sendCurrentSlide();
  }

  void _deleteSlide(int slideIndex) => _deleteSlides([slideIndex]);

  // 발표 보기에서 지운 페이지 되돌리기(⌘/Ctrl+Z). 지울 때 새로 더한 표시만 적어 두고 되돌릴 때 그것만 뺀다 —
  // 그 사이 다른 걸 고쳤어도(붙여 넣기·메모 등) 그대로 두고 지운 페이지만 다시 보인다.
  final List<({Set<String> keys, Set<int> spacers, int seq})> _deleteUndo = [];
  // ⌘/Ctrl+Z 가 옮기기·삭제 중 나중에 한 것을 되돌리도록 순서를 센다.
  int _undoSeq = 0;
  int _moveUndoSeq = 0;

  /// 발표 보기에서 여러 장을 골라 Delete 로 지울 때도 같은 길을 탄다.
  /// 잘못 눌러 지우는 일이 많아 한 번 더 묻는다.
  Future<void> _deleteSlides(List<int> slideIndexes) async {
    var slides = _allSlides;
    // 묻는 사이 페이지 번호가 바뀔 수 있어(원본 PPT 다시 굽기 등) 키로 들고 있다가 다시 찾는다.
    final wanted = {
      for (final i in slideIndexes)
        if (i >= 0 &&
            i < slides.length &&
            slides[i].stagingUid != _leadingBlankUid)
          _slideInfoKey(slides[i]),
    };
    if (wanted.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('페이지 삭제'),
        content: Text(
          wanted.length == 1
              ? '이 페이지를 삭제할까요?'
              : '고른 페이지 ${wanted.length}장을 삭제할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    slides = _allSlides;
    final targets = [
      for (var i = 0; i < slides.length; i++)
        if (wanted.contains(_slideInfoKey(slides[i]))) i,
    ];
    if (targets.isEmpty) return;
    // 현재 페이지보다 앞이 지워진 만큼 당겨야 관객 화면이 엉뚱한 장으로 안 바뀐다.
    final shift = targets.where((i) => i < _currentSlideIndex).length;
    final addedKeys = <String>{};
    final addedSpacers = <int>{};
    setState(() {
      for (final i in targets) {
        if (slides[i].isAutoSpacer) {
          if (_noSpacerUids.add(slides[i].stagingUid)) {
            addedSpacers.add(slides[i].stagingUid);
          }
        } else {
          final key = _slideKey(
            slides[i].stagingUid,
            slides[i].pageIndexInItem,
          );
          if (_deletedSlideKeys.add(key)) addedKeys.add(key);
        }
      }
      if (addedKeys.isNotEmpty || addedSpacers.isNotEmpty) {
        _deleteUndo.add((
          keys: addedKeys,
          spacers: addedSpacers,
          seq: ++_undoSeq,
        ));
        if (_deleteUndo.length > 30) _deleteUndo.removeAt(0);
      }
      _currentSlideIndex -= shift;
      _clampCurrentSlideIndex();
    });
    _sendCurrentSlide();
  }

  /// ⌘/Ctrl+Z: 끌어 옮기기·페이지 삭제 중 더 나중에 한 것을 되돌린다. 되돌릴 게 없으면 false.
  bool get _canUndo => _moveUndo != null || _deleteUndo.isNotEmpty;

  /// ⌘/Ctrl+Z (Shift 없이): 편집·발표 보기 어느 탭에서든 마지막 편집 한 단계를 되돌린다.
  /// 다이얼로그가 떠 있거나 글 입력칸에 커서가 있으면 그 칸 글자 되돌리기로 둔다.
  bool _handleUndoKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyZ ||
        !(keyboard.isControlPressed || keyboard.isMetaPressed) ||
        keyboard.isShiftPressed ||
        ModalRoute.of(context)?.isCurrent == false ||
        _isTextFieldFocused) {
      return false;
    }
    return _undoLastSlideEdit();
  }

  bool _undoLastSlideEdit() {
    final deleteSeq = _deleteUndo.isEmpty ? -1 : _deleteUndo.last.seq;
    if (_moveUndo != null && _moveUndoSeq > deleteSeq) return _undoMoveSlides();
    return _undoDeleteSlides();
  }

  /// 마지막으로 지운 페이지를 되살린다. 되돌릴 게 없으면 false.
  bool _undoDeleteSlides() {
    if (_deleteUndo.isEmpty || !mounted) return false;
    final entry = _deleteUndo.removeLast();
    final slides = _allSlides;
    final current = _currentSlideIndex < slides.length
        ? slides[_currentSlideIndex]
        : null;
    setState(() {
      _deletedSlideKeys.removeAll(entry.keys);
      _noSpacerUids.removeAll(entry.spacers);
      // 관객 화면은 보던 페이지 그대로(되살린 페이지가 앞에 끼어도 넘어가지 않게).
      if (current != null) {
        final key = _slideInfoKey(current);
        final found = _allSlides.indexWhere((s) => _slideInfoKey(s) == key);
        if (found >= 0) _currentSlideIndex = found;
        _clampCurrentSlideIndex();
      }
    });
    _sendCurrentSlide();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    _showSnack('삭제한 페이지를 되돌렸습니다');
    return true;
  }

  static final _digitKeys = <LogicalKeyboardKey, String>{
    LogicalKeyboardKey.digit0: '0',
    LogicalKeyboardKey.digit1: '1',
    LogicalKeyboardKey.digit2: '2',
    LogicalKeyboardKey.digit3: '3',
    LogicalKeyboardKey.digit4: '4',
    LogicalKeyboardKey.digit5: '5',
    LogicalKeyboardKey.digit6: '6',
    LogicalKeyboardKey.digit7: '7',
    LogicalKeyboardKey.digit8: '8',
    LogicalKeyboardKey.digit9: '9',
    LogicalKeyboardKey.numpad0: '0',
    LogicalKeyboardKey.numpad1: '1',
    LogicalKeyboardKey.numpad2: '2',
    LogicalKeyboardKey.numpad3: '3',
    LogicalKeyboardKey.numpad4: '4',
    LogicalKeyboardKey.numpad5: '5',
    LogicalKeyboardKey.numpad6: '6',
    LogicalKeyboardKey.numpad7: '7',
    LogicalKeyboardKey.numpad8: '8',
    LogicalKeyboardKey.numpad9: '9',
  };

  /// 검색창 등 텍스트 입력 중이면 발표 단축키가 글자를 가로채면 안 된다.
  bool get _isTextFieldFocused {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// F5 = 발표 시작 (PowerPoint 와 같다). 발표 전에는 포커스가 발표 FocusScope 밖
  /// (검색창·리본 등)에 있을 수 있어 FocusScope 가 아니라 전역 키 핸들러로 받는다.
  /// 다이얼로그가 떠 있을 땐 무시한다.
  bool _handleStartKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.f5 ||
        _isPresentationOpen ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    _openPresentation();
    return true;
  }

  /// 발표 단축키가 쓰는 키.
  static final Set<LogicalKeyboardKey> _presenterKeys = {
    ..._digitKeys.keys,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.keyB,
    LogicalKeyboardKey.f4,
  };

  /// 준비 화면에서 고른 항목의 페이지를 옮기는 키([_handlePreviewKey]).
  static final Set<LogicalKeyboardKey> _previewKeys = {
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  bool get _presenterKeysActive => presenterKeysActive(
    isCurrentRoute: ModalRoute.of(context)?.isCurrent != false,
    isPresentationOpen: _isPresentationOpen,
    isPresenterTab: _mainTabController.index == 1,
  );

  /// 발표 단축키가 눌렸는데 포커스가 발표 FocusScope 밖이면 먼저 가져온다. 키는 여기서 처리하지
  /// 않는다 — 전역 핸들러의 true 는 앱 기본 Shortcuts(방향키 포커스 이동, Space·Enter 버튼
  /// 누르기)를 막지 못한다. Flutter 는 전역 핸들러를 다 부른 뒤 포커스 쪽에 키를 보내므로
  /// 여기서 맞추면 같은 키가 바로 [_handleKeyEvent] 로 간다. 찾기 입력칸 등에 남은 포커스로
  /// 돌아가지 않게 스코프 자체에 준다(requestScopeFocus).
  bool _pullFocusToPresenter(KeyEvent event) {
    if (event is! KeyUpEvent &&
        !_presentationFocusNode.hasFocus &&
        !_isTextFieldFocused &&
        (_presenterKeys.contains(event.logicalKey) && _presenterKeysActive ||
            _previewKeys.contains(event.logicalKey) && _previewKeysActive ||
            _closesResources(event))) {
      _presentationFocusNode.requestScopeFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
    }
    return false;
  }

  /// ESC = 찬양·말씀 추가 창 닫기(검색 칸에 커서가 있어도). 발표 중 번호를 누르던 참이면 번호 취소가 먼저다.
  bool _closesResources(KeyEvent event) =>
      event is KeyDownEvent &&
      event.logicalKey == LogicalKeyboardKey.escape &&
      _showResources &&
      _mainTabController.index == 0 &&
      _slideJumpBuffer.isEmpty &&
      ModalRoute.of(context)?.isCurrent != false;

  /// 넘기기·번호 이동·B·발표 종료. 발표 FocusScope 에 걸려 있어 handled 가 앱 기본 Shortcuts 를
  /// 막는다.
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (_closesResources(event)) {
      _closeResources();
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent ||
        !_presenterKeysActive ||
        _preparationFocused && _previewKeys.contains(event.logicalKey)) {
      return _handlePreviewKey(event);
    }

    final key = event.logicalKey;

    // 누르고 있어도 한 번만 동작하되, 반복 키가 기본 Shortcuts 로 가 포커스를 옮기지 않게 삼킨다.
    if (event is KeyRepeatEvent) {
      return _presenterKeys.contains(key) && !_isTextFieldFocused
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    // 발표 종료는 Ctrl+F4 만(macOS 는 ⌃F4 를 시스템이 가져가므로 ⌘F4 도). ESC 는 잘못 눌러
    // 발표가 꺼지는 일이 잦아서 번호 입력 취소만 한다. 글자를 안 쓰는 키라 입력칸에 있어도 받는다.
    final keyboard = HardwareKeyboard.instance;
    if (_isPresentationOpen &&
        key == LogicalKeyboardKey.f4 &&
        (keyboard.isControlPressed ||
            (Platform.isMacOS && keyboard.isMetaPressed))) {
      _closePresentation();
      return KeyEventResult.handled;
    }

    if (_isTextFieldFocused) return KeyEventResult.ignored;

    final digit = _digitKeys[key];
    if (digit != null) {
      setState(() => _slideJumpBuffer += digit);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_slideJumpBuffer.isNotEmpty) {
        final target = int.tryParse(_slideJumpBuffer) ?? 0;
        setState(() => _slideJumpBuffer = '');
        final last = _allSlides.length - 1;
        if (target >= 1 && last >= 0) _goToSlide((target - 1).clamp(0, last));
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.escape) {
      if (_slideJumpBuffer.isEmpty) return KeyEventResult.ignored;
      setState(() => _slideJumpBuffer = '');
      return KeyEventResult.handled;
    }

    if (_slideJumpBuffer.isNotEmpty) {
      setState(() => _slideJumpBuffer = '');
    }

    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.space) {
      _nextSlide();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _prevSlide();
      return KeyEventResult.handled;
    }
    if (_isPresentationOpen && key == LogicalKeyboardKey.keyB) {
      _toggleBlackout();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── 업데이트 ─────────────────────────────────────────────────────────

  Future<void> _checkForUpdates({bool isStartup = false}) async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    final info = await _updateService.checkForUpdates(
      maxAttempts: isStartup ? 3 : 1,
    );
    if (!mounted) return;
    setState(() {
      _isCheckingUpdate = false;
      if (info != null) _pendingUpdate = info;
    });
  }

  Future<void> _startUpdate() async {
    if (_pendingUpdate == null) return;
    setState(() {
      _isDownloadingUpdate = true;
      _updateProgress = 0.0;
    });
    try {
      await _updateService.downloadAndInstall(
        _pendingUpdate!,
        onProgress: (p) {
          if (mounted) setState(() => _updateProgress = p);
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isDownloadingUpdate = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('업데이트 실패: $e')));
    }
  }

  // ── 스테이징 조작 ────────────────────────────────────────────────────

  /// 찬양 검색 목록에서 더블클릭·끌어 놓기로 곡을 콘티 맨 끝에 담는다.
  /// 이미 담긴 곡도 다시 담는다(같은 곡 재창).
  Future<void> _addSongToStaging(PraiseSong song) async {
    final staged = await _withSubLyrics(song);
    if (!mounted) return;
    setState(() {
      _stagingItems.add((uid: _nextUid++, item: SongStagingItem(staged)));
    });
  }

  /// '콘티 한번에 넣기': 콘티 글을 붙여 넣어 줄마다 찾은 곡을 콘티 맨 끝에 순서대로 담는다.
  Future<void> _importContiText() async {
    final picks = await ContiTextImportDialog.show(
      context,
      loadSongs: () => _repository.searchSongs(''),
    );
    if (picks == null || picks.isEmpty) return;
    // 보조 언어를 다 입힌 뒤 한 번에 넣는다 — 중간에 그리면 순서대로 하나씩 늘어나 보인다.
    // 보조 가사를 못 읽은 곡(DB 잠김 등)도 원본 가사로는 담는다. 고른 곡을 통째로 잃지 않게.
    // 글에 적힌 조는 담은 뒤에 얹는다(_withSubLyrics 는 조 값을 모른다).
    final staged = <PraiseSong>[];
    var noSubLyrics = 0;
    for (final pick in picks) {
      final song = pick.song;
      PraiseSong withSub;
      try {
        withSub = await _withSubLyrics(song);
      } catch (e, st) {
        AppLogger.instance.error(
          '[conti-text] 보조 가사 읽기 실패: ${song.title}',
          e,
          st,
        );
        withSub = song;
        noSubLyrics++;
      }
      staged.add(withSub.copyWith(chordTranspose: pick.transpose));
    }
    if (!mounted) return;
    setState(() {
      for (final song in staged) {
        _stagingItems.add((uid: _nextUid++, item: SongStagingItem(song)));
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          noSubLyrics == 0
              ? '${staged.length}곡을 콘티에 담았습니다.'
              : '${staged.length}곡을 콘티에 담았습니다. '
                    '$noSubLyrics곡은 보조 가사를 읽지 못해 원본 가사만 담았습니다.',
        ),
      ),
    );
  }

  void _onResourceTabChanged() => setState(() {});

  void _openResources(int tab) {
    _resourceTabController.index = tab;
    setState(() {
      _showResources = true;
      _showCompactConti = false;
      _isStagingCollapsed = false;
    });
  }

  void _closeResources() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _showResources = false;
      _showWorkspaceInspector = false;
    });
  }

  Future<void> _stageResourceSong(PraiseSong song) async {
    final staged = await _withSubLyrics(song);
    if (!mounted) return;
    _stageResources([SongStagingItem(staged)]);
  }

  void _stageResources(List<StagingItem> items) {
    if (items.isEmpty || !mounted) return;
    final at = _indexAfterSelectedItem();
    _insertItemsAt(items, at, _groupInside(at));
    _closeResources();
    setState(() {
      _previewStagingUid = _stagingItems[at].uid;
      _workspacePage = null;
      _stagingSelected.clear();
      _stagingAnchor = null;
      if (!_isPresentationOpen) {
        _currentSlideIndex = _findFirstSlideForStaging(_previewStagingUid!);
      }
    });
  }

  String get _resourceInsertLabel {
    final at = _indexAfterSelectedItem();
    if (at == 0 ||
        !_stagingItems.any((entry) => entry.uid == _previewStagingUid)) {
      return _appendLabel;
    }
    return '${_stagingItems[at - 1].item.displayTitle} 다음에 추가';
  }

  /// 콘티 행에 끌어 놓은 찬양·성경 절을 [spot] (번호 앞 + 그룹)에 담는다.
  /// 보조 가사·역본을 읽는 사이 콘티가 바뀔 수 있어 자리는 읽은 뒤에 기준 항목 uid 로 다시 찾는다
  /// (없으면 맨 끝). 그룹은 그 자리가 아직 그 그룹에 닿아 있을 때만 쓴다.
  Future<void> _dropOnConti(Object data, ContiSpot spot) async {
    final anchorUid = spot.index < _stagingItems.length
        ? _stagingItems[spot.index].uid
        : null;
    final List<StagingItem> items;
    if (data is PraiseSong) {
      items = [SongStagingItem(await _withSubLyrics(data))];
    } else if (data is BibleVerseDrag) {
      items = await data.build();
    } else {
      return;
    }
    if (!mounted || items.isEmpty) return;
    final uids = [for (final e in _stagingItems) e.uid];
    final at = insertIndexFor(uids, anchorUid, false);
    _insertItemsAt(
      items,
      at,
      validGroupAt(uids, _itemGroups, at, spot.group, _emptyGroups),
    );
    if (data is BibleVerseDrag) _showSnack('${items.length}페이지 추가됨');
  }

  /// [items] 를 (목록 번호) [at] 앞에 새 콘티 항목으로 넣고 [group] 에 둔다. 여백은 예전 순서 바꾸기처럼 앞 항목과 사이에 둔다.
  /// 발표 중이어도 관객 화면은 보던 슬라이드 그대로다(키로 다시 찾는다).
  void _insertItemsAt(List<StagingItem> items, int at, String? group) {
    final slides = _allSlides;
    final current = slides.isEmpty
        ? null
        : slides[_currentSlideIndex.clamp(0, slides.length - 1)];
    final uids = <int>[];
    // 곡 묶음 가운데면 그 곡에 든다(그룹도 그 곡 것이라야 곡이 안 갈라진다).
    final part = _songPartInside(at);
    if (part != null) group = _itemGroups[_stagingItems[at].uid];
    setState(() {
      // 끝에 넣을 땐 예전처럼 앞 항목을 건드리지 않는다.
      if (at > 0 && at < _stagingItems.length) {
        _noSpacerUids.remove(_stagingItems[at - 1].uid);
      }
      var i = at;
      for (final item in items) {
        final uid = _nextUid++;
        uids.add(uid);
        if (group != null) _itemGroups[uid] = group;
        if (part != null) _songParts[uid] = part;
        _stagingItems.insert(i++, (uid: uid, item: item));
      }
      if (group != null) _setEmptyGroups(_emptyGroups);
      if (current != null) {
        final key = _slideInfoKey(current);
        final found = _allSlides.indexWhere((s) => _slideInfoKey(s) == key);
        if (found >= 0) _currentSlideIndex = found;
      }
      _clampCurrentSlideIndex();
    });
    _flashConti(uids.toSet());
    // 다음 페이지가 바뀌었을 수 있다(싱어 화면의 '다음').
    if (_isPresentationOpen) _sendCurrentSlide();
  }

  void _flashConti(Set<int> uids) {
    setState(() => _contiFlashUids = uids);
    _contiFlashTimer?.cancel();
    _contiFlashTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _contiFlashUids = const {});
    });
  }

  /// 편집 탭 '새 페이지'가 들어갈 자리: 고른 항목 뒤, 없으면 맨 끝. 곡 줄을 골랐으면(접힌 묶음이거나
  /// 조각을 모두 고름) 곡 전체 뒤, 펼친 조각 하나를 골랐으면 그 조각 뒤.
  int _indexAfterSelectedItem() {
    final song = _songOf(_previewStagingUid);
    if (song != null &&
        (!_expandedSongs.contains(song.part) ||
            _selectedUids.containsAll(song.uids))) {
      return song.end;
    }
    final selectedIndex = _stagingItems.indexWhere(
      (e) => e.uid == _previewStagingUid,
    );
    return selectedIndex >= 0 ? selectedIndex + 1 : _stagingItems.length;
  }

  /// 발표 보기 '새 페이지'가 들어갈 자리: 현재 슬라이드가 속한 항목 바로 뒤.
  /// 맨 앞 자동 빈 페이지(또는 빈 콘티)면 맨 앞.
  int _indexAfterCurrentSlide() {
    final slides = _allSlides;
    final currentUid = slides.isEmpty
        ? null
        : slides[_currentSlideIndex.clamp(0, slides.length - 1)].stagingUid;
    return _stagingItems.indexWhere((e) => e.uid == currentUid) + 1;
  }

  /// 목록 번호 [at] 에 끼워 넣는 새 항목이 들 그룹: 앞뒤 항목이 같은 그룹 안일 때만 그 그룹
  /// (그렇지 않으면 그룹 구간이 갈라진다). 끝이나 그룹 경계에서는 그룹 밖.
  String? _groupInside(int at) {
    if (at <= 0 || at >= _stagingItems.length) return null;
    return commonGroupPath(
      _itemGroups[_stagingItems[at - 1].uid],
      _itemGroups[_stagingItems[at].uid],
    );
  }

  /// 목록 번호 [at] 의 앞뒤가 같은 곡 묶음 안이면 그 번호(끼워 넣는 항목이 그 곡에 든다).
  int? _songPartInside(int at) => songPartBetween(
    [for (final e in _stagingItems) e.uid],
    _itemGroups,
    _songParts,
    at,
  );

  /// 새 항목을 [at] 에 끼워 넣는다. 앞뒤가 같은 그룹·같은 곡 안이면 거기에 든다. setState 안에서 부른다.
  void _insertNewItem(int at, int uid, StagingItem item) {
    final group = _groupInside(at);
    final part = _songPartInside(at);
    _stagingItems.insert(at, (uid: uid, item: item));
    if (group != null) _itemGroups[uid] = group;
    if (part != null) _songParts[uid] = part;
  }

  /// [_insertNewItem] 을 새 uid 로 하고 그 uid 를 돌려준다. setState 안에서 부른다.
  int _placeNewItem(int at, StagingItem item) {
    final uid = _nextUid++;
    _insertNewItem(at, uid, item);
    return uid;
  }

  /// 방금 넣거나 고친 항목을 미리보기에 띄운다. 준비 화면에서는 발표를 시작할 페이지도 그 항목으로 맞춘다
  /// (이미 그 항목의 페이지면 그대로). 발표 보기의 현재 위치는 안 옮긴다. setState 안에서 항목을 바꾼 뒤 부른다.
  void _showInPreview(int uid) {
    _previewStagingUid = uid;
    if (_isPresentationOpen || _mainTabController.index != 0) return;
    if (_allSlides.elementAtOrNull(_currentSlideIndex)?.stagingUid == uid) {
      return;
    }
    _currentSlideIndex = _findFirstSlideForStaging(uid);
  }

  void _addBlankItem() {
    setState(() {
      final uid = _nextUid++;
      _insertNewItem(_indexAfterSelectedItem(), uid, const BlankStagingItem());
      _showInPreview(uid);
    });
  }

  /// 발표 보기 '새 페이지': 현재 슬라이드가 속한 항목 바로 뒤에 빈 페이지를 넣고 바로 편집한다.
  /// 곡 중간 페이지를 보고 있어도 곡을 쪼갤 수는 없으니 그 곡 뒤에 들어간다.
  /// 현재 슬라이드보다 뒤에 들어가므로 관객 화면과 현재 위치는 그대로다.
  Future<void> _addBlankAfterCurrentSlide() async {
    final uid = _nextUid++;
    setState(
      () => _insertNewItem(
        _indexAfterCurrentSlide(),
        uid,
        const BlankStagingItem(),
      ),
    );
    final index = _allSlides.indexWhere((s) => s.stagingUid == uid);
    if (index >= 0) await _editSlide(index);
  }

  /// 썸네일 우클릭 '이 다음에 새 페이지 추가': 툴바와 달리 항목 뒤가 아니라 그 페이지 바로 뒤에
  /// 넣는다(곡·PPT 중간이면 붙여 넣기처럼 나눈다). 편집 창을 띄운 사이 번호가 바뀔 수 있어 키로 다시 찾는다.
  Future<void> _addPageAfterSlide(_AddPage choice, int slideIndex) async {
    final before = _allSlides;
    if (slideIndex < 0 || slideIndex >= before.length) return;
    final key = _slideInfoKey(before[slideIndex]);
    int place(StagingItem item) {
      final slides = _allSlides;
      final found = slides.indexWhere((s) => _slideInfoKey(s) == key);
      return _insertKeepingCurrent(
        slides,
        found >= 0 ? found : _currentSlideIndex,
        [
          (
            item: item,
            background: null,
            format: null,
            pages: const [],
            song: null,
          ),
        ],
      ).single;
    }

    await _addPage(
      choice,
      place,
      onBlank: () async {
        late final int uid;
        setState(() => uid = place(const BlankStagingItem()));
        // 다음 페이지가 바뀌었을 수 있다(싱어 화면의 '다음').
        _sendCurrentSlide();
        final index = _allSlides.indexWhere((s) => s.stagingUid == uid);
        if (index >= 0) await _editSlide(index);
      },
    );
  }

  // ── 설교 제목 페이지 ──────────────────────────────────────────────────
  //
  // 문구를 넣은 빈 페이지 + 항목별 배경 오버라이드(글꼴·크기·색까지 담은 것)다.
  // 헌금송처럼 렌더러 네 곳은 따로 아는 게 없다 — withBackground 가 만든 style 을 받을 뿐이다.

  Future<_SermonPageResult?> _showSermonDialog({
    String title = '',
    String subtitle = '',
    String extraText = '',
    SlideBackground? design,
  }) {
    var initial =
        design ?? _sermonDesign ?? SlideBackground.sermonDefault(_style);
    // 배경 모음에서 지운 이미지면 색만 남긴다(지난번 디자인이 가리키던 파일일 수 있다).
    if (initial.hasImage && !File(initial.imagePath!).existsSync()) {
      initial = initial.copyWith(imagePath: null);
    }
    return showDialog<_SermonPageResult>(
      context: context,
      builder: (_) => _SermonPageDialog(
        initialTitle: title,
        initialSubtitle: subtitle,
        extraText: extraText,
        initialDesign: initial,
        canRevert: design != null,
        globalStyle: _style,
        swatches: _swatches,
        imageLibrary: _backgroundImages,
      ),
    );
  }

  Future<void> _editSermonPage(int uid) async {
    final entry = _stagingItems.where((e) => e.uid == uid).firstOrNull;
    final item = entry?.item;
    if (item is! BlankStagingItem) return;
    final result = await _showSermonDialog(
      title: item.mainText,
      subtitle: item.englishText,
      extraText: item.extraText,
      design: _itemBackgrounds[uid],
    );
    if (result == null || !mounted) return;
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return;
    setState(() {
      final design = result.design;
      _stagingItems[index] = (
        uid: uid,
        // 일반 빈 페이지로 되돌리면 부제는 본문 아래 줄로 합친다. 보조 줄에 두면
        // 보조 언어 스위치를 따라 안내 없이 사라지거나 영어 가사 모양으로 나온다.
        item: design == null
            ? BlankStagingItem(
                mainText: [
                  result.title,
                  result.subtitle,
                ].where((t) => t.isNotEmpty).join('\n'),
                extraText: item.extraText,
              )
            : BlankStagingItem(
                mainText: result.title,
                englishText: result.subtitle,
                extraText: item.extraText,
              ),
      );
      if (design == null) {
        _itemBackgrounds.remove(uid); // 일반 빈 페이지로 되돌림
      } else {
        _itemBackgrounds[uid] = design;
      }
      _showInPreview(uid);
    });
    if (result.design != null) await _rememberSermonDesign(result.design!);
    await _sendCurrentSlide();
  }

  // ── 동영상·음악·유튜브 페이지 ─────────────────────────────────────────
  //
  // 빈 페이지 + SlideMedia 다. 발표 창은 페이지를 평소처럼 그리고 그 위 미디어 레이어에서
  // 재생한다(음악은 소리만이라 문구·배경이 보인다). 저장·복사·나누기는 빈 페이지와 같다.

  Future<void> _addPage(
    _AddPage choice,
    _PlacePage place, {
    required FutureOr<void> Function() onBlank,
  }) async {
    final kind = choice.kind;
    final media = kind.media;
    if (kind == _AddPageKind.blank) {
      await onBlank();
    } else if (kind == _AddPageKind.free || kind == _AddPageKind.template) {
      await _addFreePage(place, template: choice.template);
    } else if (kind == _AddPageKind.manageTemplates) {
      await _managePageTemplates();
    } else if (kind == _AddPageKind.importPresentation) {
      await _addPptImages();
    } else if (kind == _AddPageKind.sermon) {
      final result = await _showSermonDialog();
      if (result == null || result.design == null || !mounted) return;
      setState(() {
        final uid = place(
          BlankStagingItem(
            mainText: result.title,
            englishText: result.subtitle,
          ),
        );
        _itemBackgrounds[uid] = result.design!;
        _showInPreview(uid);
      });
      await _rememberSermonDesign(result.design!);
      await _sendCurrentSlide();
    } else if (media != null) {
      final result = await _showMediaDialog(kind: media);
      if (result == null || !mounted) return;
      setState(() {
        _showInPreview(
          place(BlankStagingItem(mainText: result.text, media: result.media)),
        );
      });
      await _sendCurrentSlide();
    }
  }

  // ── 슬라이드 편집 페이지 ──────────────────────────────────────────────
  //
  // 그림·글 상자 목록(SlideBackground.pageElements)을 PageComposer 가 클릭 단계마다 PNG 한 장씩 구워
  // (애니메이션이 없으면 한 장) ImageStagingItem 으로 넣는다(sourceName = 페이지 이름).
  // 화면·PPTX·저장은 PPT 이미지 길 그대로.

  bool _isFreePage(int uid) => _itemBackgrounds[uid]?.isFreePage == true;

  /// [elements] 를 [background] 위에 PNG 한 장으로 굽는다(편집 창은 단계마다 이걸 부른다).
  /// 배경 영상을 걸었으면 요소만 투명 바탕에 굽는다 — 발표 창은 영상 위에 얹고, 미리보기·PPTX 는
  /// 그림 페이지처럼 항목 배경(색·그림) 위에 얹어 평소와 같게 보인다.
  Future<String> _composeFreeStep(
    SlideBackground background,
    List<PageElement> elements,
  ) async {
    await FontLibrary.ensureFamilies(pageFontFamilies(elements));
    return const PageComposer().compose(
      elements: elements,
      background: background,
      style: _style,
      transparent: background.hasVideo,
    );
  }

  /// 편집 페이지의 클릭 단계마다 한 장([pageSteps]).
  Future<List<String>> _composeFreePage(SlideBackground background) async => [
    for (final step in pageSteps(background.pageElements!))
      await _composeFreeStep(background, step),
  ];

  Future<PageEditorResult?> _showPageEditor({
    String name = '',
    required SlideBackground background,
    bool templateMode = false,
    bool isNew = false,
  }) async {
    // PPT 에서 가져온 '이 PC 글꼴'은 실행 동안만 올라가 있어 다시 켠 뒤엔 이름으로 다시 찾아 올린다.
    await FontLibrary.ensureFamilies(
      pageFontFamilies(background.pageElements ?? const []),
    );
    if (!mounted) return null;
    return showDialog<PageEditorResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PageEditorDialog(
        name: name,
        elements: background.pageElements,
        background: background,
        style: _style,
        compose: (elements, bg) => _composeFreeStep(bg, elements),
        readClipboardImage: _pythonBridge.clipboardImage,
        templates: _pageTemplates,
        templateMode: templateMode,
        isNew: isNew,
      ),
    );
  }

  /// [template] 이 있으면 그 배경·요소를 복사해 편집 창을 채운다(틀과 이어지지 않는다).
  Future<void> _addFreePage(_PlacePage place, {PageTemplate? template}) async {
    final background = template == null
        ? SlideBackground.fromStyle(_style)
        : usableTemplateDesign(template.design);
    final result = await _showPageEditor(
      name: template?.name ?? '',
      background: background,
      isNew: true,
    );
    if (result == null || !mounted) return;
    setState(() {
      final uid = place(
        ImageStagingItem(
          sourceName: result.name,
          imagePaths: result.imagePaths,
        ),
      );
      _itemBackgrounds[uid] = result.background.copyWith(
        pageElements: result.elements,
      );
      _showInPreview(uid);
    });
    await _sendCurrentSlide();
  }

  // ── 페이지 틀 ─────────────────────────────────────────────────────────

  Future<void> _managePageTemplates() => showDialog<void>(
    context: context,
    builder: (_) => PageTemplateDialog(
      templates: _pageTemplates,
      broken: _templatesBroken,
      edit: _editPageTemplate,
      save: _savePageTemplates,
    ),
  );

  /// 틀 편집 창(null = 새 틀: 전역 배경 + '제목' 글 상자). 구운 PNG 는 관리 창 썸네일이 된다.
  Future<PageTemplate?> _editPageTemplate(PageTemplate? template) async {
    final result = await _showPageEditor(
      name: template?.name ?? '',
      background: template == null
          ? SlideBackground.fromStyle(_style)
          : usableTemplateDesign(template.design),
      templateMode: true,
    );
    if (result == null) return null;
    return (
      id: template?.id ?? newPageTemplateId(),
      name: result.name,
      design: templateDesign(
        result.background.copyWith(pageElements: result.elements),
      ),
      previewPath: result.imagePaths.last,
    );
  }

  Future<bool> _savePageTemplates(List<PageTemplate> templates) async {
    try {
      await _templateStore.save(templates);
    } catch (e, st) {
      await AppLogger.instance.error('[template] 틀 저장 실패', e, st);
      _showSnack('틀을 저장하지 못했습니다. 다시 시도해 주세요.');
      return false;
    }
    if (mounted) {
      setState(() {
        _pageTemplates = templates;
        _templatesBroken = false;
      });
    }
    return true;
  }

  /// 편집 페이지를 다시 연다. uid 는 그대로라 메모·여백 설정이 남는다. 장 수는 클릭 단계 수를 따른다.
  Future<void> _editFreePage(int uid) async {
    final item = _stagingItems.where((e) => e.uid == uid).firstOrNull?.item;
    final background = _itemBackgrounds[uid];
    if (item is! ImageStagingItem || background?.isFreePage != true) return;
    final result = await _showPageEditor(
      name: item.sourceName,
      background: background!,
    );
    if (result == null || !mounted) return;
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return;
    var restoredPages = false;
    setState(() {
      restoredPages = _setFreePageImages(
        uid,
        result.imagePaths,
        name: result.name,
      );
      _itemBackgrounds[uid] = result.background.copyWith(
        pageElements: result.elements,
      );
      _showInPreview(uid);
    });
    await _sendCurrentSlide();
    if (restoredPages) {
      _showSnack(
        '편집 페이지를 바꿨습니다 (${result.imagePaths.length}장). 장 수가 바뀌어 지웠던 페이지가 다시 보입니다.',
      );
    }
  }

  /// 편집 페이지 [uid] 의 PNG(클릭 단계마다 한 장)를 바꾼다(uid 그대로, [name] 이 없으면 이름도 그대로).
  /// 장 수가 바뀌면 지운 표시·메모를 맞추고(범위 밖 메모만 버림) 보던 슬라이드는 (항목, 페이지)로 다시 찾는다.
  /// setState 안에서 부른다. 지운 표시가 풀렸으면 true.
  bool _setFreePageImages(int uid, List<String> paths, {String? name}) {
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    final item = index < 0 ? null : _stagingItems[index].item;
    if (item is! ImageStagingItem) return false;
    final slides = _allSlides;
    final current = slides.isEmpty
        ? null
        : slides[_currentSlideIndex.clamp(0, slides.length - 1)];
    final restored = remapReloadedPages(
      uid: uid,
      oldCount: item.imagePaths.length,
      newCount: paths.length,
      deletedKeys: _deletedSlideKeys,
      notes: _slideNotes,
    );
    _stagingItems[index] = (
      uid: uid,
      item: ImageStagingItem(
        sourceName: name ?? item.sourceName,
        imagePaths: paths,
      ),
    );
    if (current != null) {
      _currentSlideIndex = _findSlideAfterReload(
        current,
        paths.length,
        reloaded: current.stagingUid == uid,
      );
    }
    _clampCurrentSlideIndex();
    return restored;
  }

  /// 불러온 콘티의 편집 페이지 PNG 가 하나라도 없거나(지웠거나 다른 PC) 장 수가 클릭 단계 수와 다르면
  /// 요소 목록으로 모든 단계를 다시 굽는다. 글꼴은 main 에서 FontLibrary.load 로 이미 올라와 있다.
  Future<void> _restoreFreePages() async {
    // 시계 글꼴은 굽지 않고 화면에 바로 그리므로, 다시 구울 게 없어도 이 PC 글꼴을 올려 둔다.
    final clockFonts = {
      for (final b in _itemBackgrounds.values)
        ...?b.pageElements?.whereType<PageClockElement>().map(
          (e) => e.look.fontFamily,
        ),
    };
    if (clockFonts.isNotEmpty) {
      await FontLibrary.ensureFamilies(clockFonts);
      if (!mounted) return;
    }
    final missing = [
      for (final entry in _stagingItems)
        if (entry.item case ImageStagingItem(:final imagePaths)
            when _isFreePage(entry.uid) &&
                (imagePaths.length !=
                        pageStepCount(
                          _itemBackgrounds[entry.uid]!.pageElements!,
                        ) ||
                    imagePaths.any((path) => !File(path).existsSync())))
          entry.uid,
    ];
    if (missing.isEmpty) return;
    final restored = <int, (SlideBackground, List<String>)>{};
    for (final uid in missing) {
      final background = _itemBackgrounds[uid];
      if (background == null) continue;
      try {
        restored[uid] = (background, await _composeFreePage(background));
      } catch (e, st) {
        await AppLogger.instance.error('[page] 편집 페이지 다시 굽기 실패', e, st);
      }
    }
    // 굽는 사이 고쳤거나(배경이 새 객체) 지운 항목은 옛 그림으로 덮지 않는다.
    // 항목이 없으면 _setFreePageImages 가 건너뛴다.
    restored.removeWhere(
      (uid, value) => !identical(_itemBackgrounds[uid], value.$1),
    );
    if (!mounted || restored.isEmpty) return;
    setState(
      () => restored.forEach((uid, value) => _setFreePageImages(uid, value.$2)),
    );
    await _sendCurrentSlide();
  }

  Future<({SlideMedia media, String text})?> _showMediaDialog({
    required MediaKind kind,
    SlideMedia? initial,
    String text = '',
  }) {
    return showDialog(
      context: context,
      builder: (_) => _MediaPageDialog(
        kind: kind,
        videoLibrary: _backgroundVideos,
        initial:
            initial ??
            SlideMedia(
              kind: kind,
              source: '',
              fadeIn: _style.mediaFadeIn,
              fadeOut: _style.mediaFadeOut,
            ),
        initialText: text,
      ),
    );
  }

  Future<void> _editMediaPage(int uid, BlankStagingItem item) async {
    final media = item.media!;
    final result = await _showMediaDialog(
      kind: media.kind,
      initial: media,
      text: item.mainText,
    );
    if (result == null || !mounted) return;
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return;
    setState(() {
      _stagingItems[index] = (
        uid: uid,
        item: BlankStagingItem(
          mainText: result.text,
          englishText: item.englishText,
          extraText: item.extraText,
          media: result.media,
        ),
      );
    });
    await _sendCurrentSlide();
  }

  /// 발표 보기 미디어 버튼: 재생 중이면 페이드 아웃 후 멈춤, 멈춰 있으면 페이드 인.
  Future<void> _toggleMedia() async {
    if (!_isPresentationOpen) return;
    try {
      await _presentationChannel.invokeMethod('mediaToggle');
    } catch (_) {}
  }

  /// 리본 '글자·위치 기본값': 찬양·말씀·제목의 글꼴·크기·정렬·세로 위치·미세 조정과
  /// 설교 제목·헌금송 기본 디자인의 글꼴·크기·위치를 처음 값으로 되돌린다.
  /// 색·배경·제목 표시·보조 언어 같은 설정은 그대로 둔다.
  Future<void> _resetTextLayout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('글자 크기·위치를 기본값으로'),
        content: const Text(
          '찬양·말씀·제목의 글꼴, 글자 크기, 정렬, 위치와\n'
          '설교 제목·헌금송 기본 디자인의 글꼴·크기·위치를 처음 설정으로 되돌립니다.\n\n'
          '색·배경·제목 표시·보조 언어 설정은 그대로입니다.\n'
          '이미 콘티에 넣은 설교 제목·헌금송 페이지는 바뀌지 않습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('되돌리기'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    const d = _defaultStyle;
    final style = _style.copyWith(
      fontFamily: d.fontFamily,
      fontSize: d.fontSize,
      bibleFontSize: d.bibleFontSize,
      textPosition: d.textPosition,
      bibleTextPosition: d.bibleTextPosition,
      textOffsetY: d.textOffsetY,
      bibleTextOffsetY: d.bibleTextOffsetY,
      lyricsTextAlign: d.lyricsTextAlign,
      bibleTextAlign: d.bibleTextAlign,
      titleFontSize: d.titleFontSize,
      bibleTitleFontSize: d.bibleTitleFontSize,
      titleHorizontalPosition: d.titleHorizontalPosition,
      titleVerticalPosition: d.titleVerticalPosition,
      bibleTitleHorizontalPosition: d.bibleTitleHorizontalPosition,
      bibleTitleVerticalPosition: d.bibleTitleVerticalPosition,
      titleOffsetY: d.titleOffsetY,
      bibleTitleOffsetY: d.bibleTitleOffsetY,
    );

    final sermon = _sermonDesign;
    if (sermon != null) {
      await _rememberSermonDesign(
        sermon.withSermonDefaultText(style, includeColors: false),
      );
    }

    if (_offeringRegistered) {
      const od = OfferingDesign();
      final offering = _offeringDesign.copyWith(
        fontFamily: od.fontFamily,
        labelFontSize: od.labelFontSize,
        accountFontSize: od.accountFontSize,
        bandCenterY: od.bandCenterY,
        lyricsGap: od.lyricsGap,
      );
      if (offering != _offeringDesign) {
        setState(() => _offeringDesign = offering);
        await _offeringStore.save(offering);
      }
    }

    await _updateStyle(style);
  }

  Future<void> _rememberSermonDesign(SlideBackground design) async {
    _sermonDesign = design;
    await _sermonStore.save(design);
  }

  /// 발표 보기 ⌘/Ctrl+C. 고른 페이지를 콘티 항목으로 떠 둔다.
  void _copySlides(List<int> slideIndexes) {
    final slides = _allSlides;
    final picked = [
      for (final i in _pickMovableSlides(slides, slideIndexes)) slides[i],
    ];
    // 원본은 그대로라 '나눠 일반 그림 페이지가 됐다' 안내는 안 띄운다.
    final copied = _slidesToPieces(picked, notice: false);
    if (copied.isEmpty) return;
    _slideClipboard = copied;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${picked.length}장을 복사했습니다. 붙여 넣을 자리를 ⌘/Ctrl+클릭으로 고르면 그 뒤에, '
          '아니면 현재 페이지 뒤에 ⌘/Ctrl+V 로 붙습니다.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// 복사·옮기기 대상이 될 수 있는 페이지 번호만 순서대로 고른다(맨 앞 빈 페이지·자동 여백 제외).
  List<int> _pickMovableSlides(
    List<_SlideInfo> slides,
    List<int> slideIndexes,
  ) => [
    for (final i in slideIndexes.toSet().toList()..sort())
      if (i >= 0 &&
          i < slides.length &&
          !slides[i].isAutoSpacer &&
          slides[i].stagingUid != _leadingBlankUid)
        i,
  ];

  /// 고른 페이지를 콘티 항목 조각으로 만든다. 같은 항목의 페이지는 한 항목으로 묶는다 —
  /// 곡 페이지를 한 장씩 따로 만들면 사이사이에 자동 여백이 끼기 때문이다.
  List<_SlidePiece> _slidesToPieces(
    List<_SlideInfo> picked, {
    bool notice = true,
  }) {
    final groups = <List<_SlideInfo>>[];
    for (final info in picked) {
      if (groups.isNotEmpty &&
          groups.last.first.stagingUid == info.stagingUid) {
        groups.last.add(info);
      } else {
        groups.add([info]);
      }
    }
    final result = <_SlidePiece>[];
    final visible = _allSlides.where((s) => !s.isAutoSpacer).toList();
    final sources = <int, _SongSource>{}; // 곡 첫 항목 uid → 출처(조각들이 같은 값을 갖게)
    _SongSource? sourceOf(int uid, StagingItem item) {
      final uids =
          _songOf(uid)?.uids ?? (item is SongStagingItem ? [uid] : null);
      return uids == null
          ? null
          : sources[uids.first] ??= (
              uids: uids,
              whole:
                  picked.where((s) => uids.contains(s.stagingUid)).length ==
                  visible.where((s) => uids.contains(s.stagingUid)).length,
            );
    }

    for (final group in groups) {
      final uid = group.first.stagingUid;
      final entry = _stagingItems.where((e) => e.uid == uid).firstOrNull;
      if (entry == null) continue;
      final byPage = {for (final s in group) s.pageIndexInItem: s};
      final pieces = itemsFromPages(entry.item, byPage.keys.toList());
      for (var k = 0; k < pieces.length; k++) {
        result.add((
          item: pieces[k].item,
          background: _pieceBackground(
            _itemBackgrounds[uid],
            entry.item,
            pieces[k].from,
            notice: notice,
          ),
          format: _itemFormats[uid],
          pages: [for (final j in pieces[k].from) byPage[j]!],
          song: sourceOf(uid, entry.item),
        ));
      }
    }
    return result;
  }

  /// [pieceBackground] + 요소를 뺐으면 안내(같은 동작 안에서 여러 번 불려도 한 번, setState 뒤에 뜬다).
  SlideBackground? _pieceBackground(
    SlideBackground? background,
    StagingItem item,
    List<int> from, {
    bool notice = true,
  }) {
    final result = pieceBackground(background, _pageCount(item), from.length);
    if (notice && !identical(result, background) && !_animSplitNoticed) {
      _animSplitNoticed = true;
      Future.microtask(() {
        _animSplitNoticed = false;
        _showSnack('애니메이션 편집 페이지를 나눠 일반 그림 페이지가 됐습니다.', replace: false);
      });
    }
    return result;
  }

  bool _animSplitNoticed = false;

  /// 콘티 [index] 항목을 [parts](각각 원래 페이지 번호 목록)로 다시 만든다. 나누기·옮기기에서 쓴다.
  /// 첫 조각이 원래 uid 를 이어받고 나머지는 새 uid 다. 한 part 안의 조각끼리는 여백 없이 잇고,
  /// 원래 항목의 '여백 없음'은 마지막 조각이 이어받는다. part 사이 여백은 부른 쪽이 정한다.
  /// 배경·메모·지운 표시는 새 자리로 옮기고, 바뀐 슬라이드 키(`uid:페이지:자동여백`)를
  /// [renamed] 에 적는다. part 에 없는 페이지의 메모·지운 표시는 버린다.
  /// 곡이 둘 이상으로 나뉘면 그 조각들(떼어 낸 빈 페이지까지)을 한 곡으로 묶는다. 이미 곡 묶음 안이던
  /// 항목은 종류와 상관없이 그 묶음에 남는다.
  /// part 마다 그 조각들의 uid 를 돌려준다.
  List<List<int>> _rebuildItem(
    int index,
    List<List<int>> parts,
    Map<String, String> renamed,
  ) {
    final (:uid, :item) = _stagingItems[index];
    final total = _pageCount(item);
    final background = _itemBackgrounds[uid];
    final format = _itemFormats[uid];
    final group = _mediaGroupOf(uid);
    final wasJoined = _noSpacerUids.remove(uid);
    final itemGroup = _itemGroups[uid];
    final songPart =
        _songOf(uid)?.part ??
        (item is SongStagingItem
            ? _songParts[uid] ?? newSongPart(_songParts)
            : null);
    // 뒤에 자동 여백이 붙어 있던 항목인지(곡·PPT 이고, 마지막 항목이 아니고, 이어 붙이지 않았음).
    final hadSpacer = !wasJoined && index < _stagingItems.length - 1;
    final oldNotes = <int, String>{};
    final oldDeleted = <int>{};
    for (var j = 0; j <= total; j++) {
      final note = _slideNotes.remove(_slideKey(uid, j));
      if (note != null) oldNotes[j] = note;
      if (_deletedSlideKeys.remove(_slideKey(uid, j))) oldDeleted.add(j);
    }

    final partUids = <List<int>>[];
    final placed = <({int uid, StagingItem item})>[];
    for (final part in parts) {
      final uids = <int>[];
      final pieces = itemsFromPages(item, part);
      for (var k = 0; k < pieces.length; k++) {
        final pieceUid = placed.isEmpty ? uid : _nextUid++;
        placed.add((uid: pieceUid, item: pieces[k].item));
        uids.add(pieceUid);
        if (k < pieces.length - 1) _noSpacerUids.add(pieceUid);
        final pieceBackground = _pieceBackground(
          background,
          item,
          pieces[k].from,
        );
        if (pieceUid == uid && !identical(pieceBackground, background)) {
          _itemBackgrounds[uid] = pieceBackground!;
        }
        if (pieceUid != uid) {
          if (pieceBackground != null) {
            _itemBackgrounds[pieceUid] = pieceBackground;
          }
          if (format != null) _itemFormats[pieceUid] = format;
          if (itemGroup != null) _itemGroups[pieceUid] = itemGroup;
          _mediaGroups[pieceUid] = group;
        }
        final from = pieces[k].from;
        for (var p = 0; p < from.length; p++) {
          final to = _slideKey(pieceUid, p);
          final note = oldNotes[from[p]];
          if (note != null) _slideNotes[to] = note;
          if (oldDeleted.contains(from[p])) _deletedSlideKeys.add(to);
          renamed['${_slideKey(uid, from[p])}:false'] = '$to:false';
        }
      }
      partUids.add(uids);
    }
    if (placed.isEmpty) return partUids;
    // 곡 끝 빈 페이지를 떼어 빈 페이지 항목으로 끝나면 자동 여백이 안 붙는다. 여백이 있던 자리면
    // 그 자리에 빈 페이지를 하나 더 둬서 장 수를 지킨다.
    final String spacerKey;
    // 자동 여백 메모가 갈 자리. 여백이 없는 빈 페이지 항목으로 끝나면 null(그 페이지 메모를 덮지 않게).
    String? spacerNoteKey;
    if (placed.last.item is BlankStagingItem) {
      if (hadSpacer && item is! BlankStagingItem) {
        final spacerUid = _nextUid++;
        placed.add((uid: spacerUid, item: const BlankStagingItem()));
        partUids.last.add(spacerUid);
        if (background != null) _itemBackgrounds[spacerUid] = background;
        if (itemGroup != null) _itemGroups[spacerUid] = itemGroup;
        spacerNoteKey = _slideKey(spacerUid, 0);
      }
      spacerKey = '${_slideKey(placed.last.uid, 0)}:false';
    } else {
      spacerNoteKey = _slideKey(placed.last.uid, _pageCount(placed.last.item));
      spacerKey = '$spacerNoteKey:true';
    }
    final spacerNote = oldNotes[total];
    if (spacerNote != null && spacerNoteKey != null) {
      _slideNotes[spacerNoteKey] = spacerNote;
    }
    _stagingItems[index] = placed.first;
    _stagingItems.insertAll(index + 1, placed.skip(1));
    if (songPart != null && placed.length > 1) {
      for (final e in placed) {
        _songParts[e.uid] = songPart;
      }
    }

    // 뒤 자동 여백은 마지막 조각 뒤로 간다.
    if (wasJoined) _noSpacerUids.add(placed.last.uid);
    renamed['${_slideKey(uid, total)}:true'] = spacerKey;
    return partUids;
  }

  /// 발표 보기 ⌘/Ctrl+V. [afterIndex] 페이지(없으면 현재 슬라이드) 바로 뒤에 넣는다.
  /// 관객 화면은 보던 페이지 그대로다. 붙여 넣을 게 없으면 false.
  bool _pasteSlides(int? afterIndex) {
    if (_slideClipboard.isEmpty) return false;
    late final List<int> uids;
    setState(() {
      uids = _insertKeepingCurrent(
        _allSlides,
        afterIndex ?? _currentSlideIndex,
        _slideClipboard,
      );
    });
    _flashInserted(uids, '에 붙여 넣음', '붙여 넣음', Icons.content_paste_rounded);
    // 다음 페이지가 바뀌었을 수 있다(싱어 화면의 '다음').
    _sendCurrentSlide();
    return true;
  }

  /// [slides](지금 슬라이드)의 [afterIndex] 페이지 바로 뒤에 [pieces] 를 넣고 관객 화면은 보던 페이지로 둔다.
  /// setState 안에서 부른다.
  List<int> _insertKeepingCurrent(
    List<_SlideInfo> slides,
    int afterIndex,
    List<_SlidePiece> pieces,
  ) {
    final target = afterIndex.clamp(0, slides.isEmpty ? 0 : slides.length - 1);
    final current = _currentSlideIndex < slides.length
        ? slides[_currentSlideIndex]
        : null;
    final renamed = <String, String>{};
    final uids = _insertItemsAfterSlide(slides, target, pieces, renamed);
    // 보던 페이지를 키로 다시 찾는다(나눈 곡·옮겨 간 여백은 [renamed]).
    if (current != null) {
      final key = _slideInfoKey(current);
      final want = renamed[key] ?? key;
      final found = _allSlides.indexWhere((s) => _slideInfoKey(s) == want);
      if (found >= 0) {
        _currentSlideIndex = found;
      } else if (_currentSlideIndex > target) {
        // 못 찾으면 늘어난 장 수만큼 민다(넣은 자리 앞은 그대로다).
        _currentSlideIndex += _allSlides.length - slides.length;
      }
      _clampCurrentSlideIndex();
    }
    return uids;
  }

  // ── 성경 음성 검색 (발표 보기) ─────────────────────────────────────────
  //
  // 켜 두면 계속 듣다가 "다니엘 3장 1절에서 10절" 같은 말을 들으면 그 구절 페이지를
  // 현재 페이지 바로 뒤에 넣는다(붙여 넣기와 같은 자리). 관객 화면은 그대로다.
  // "개역개정" 처럼 역본을 말하면 그 뒤로는 그 역본으로 찾는다(기본 새번역).

  Future<void> _toggleVoice() async {
    if (_voice.value != null) {
      await _stopVoice();
      return;
    }
    final versions = await _bibleRepository.getVersions();
    if (!mounted) return;
    if (versions.isEmpty) {
      _showSnack('성경 데이터를 먼저 가져와 주세요.');
      return;
    }
    _voiceVersions = versions;
    // DB 이름이 자모가 풀린 꼴(NFD)일 수 있어 합쳐서 비교한다.
    _voiceVersion = versions.firstWhere(
      (v) => composeHangul(v) == '새번역',
      orElse: () => versions.first,
    );
    _voiceBook = null;
    _voiceChapter = null;
    _voiceRecent.clear();
    _voiceBooks.clear();
    _voiceChain = null;
    _voiceUndo = null;
    setState(() {
      _voice.value = _VoiceState(
        version: _voiceVersion,
        message: '구절을 말하면 다음 장에 넣습니다',
      );
    });
    final error = await _startMic(versions);
    if (error == null) return;
    if (!mounted) return;
    AppLogger.instance.info('[voice] 못 켬: $error');
    setState(() => _voice.value = null);
    _showSnack('음성 인식을 켤 수 없습니다: $error');
  }

  Future<void> _stopVoice() async {
    setState(() => _voice.value = null);
    if (!_bubbleOn) await _stopMic();
  }

  Future<void> _stopMic() async {
    _micOpen = false;
    await _speech.stop();
  }

  /// 마이크를 연다(성경 음성 검색·말풍선이 같이 쓴다). 켰으면 null, 못 켰으면 이유.
  Future<String?> _startMic(List<String> versions) {
    // 이미 열려 있으면 그대로 쓴다(콜백이 상태를 읽으므로 다시 켤 필요 없다 — 다시 켜면 그 사이 말이 끊긴다).
    if (_micOpen) return Future.value(null);
    // 켜는 중이면 같은 요청을 같이 기다린다(두 번 start 하지 않게).
    return _micStart ??= _openMic(
      versions,
    ).whenComplete(() => _micStart = null);
  }

  Future<String?> _openMic(List<String> versions) async {
    _speech
      ..onPartial = (text) {
        if (!mounted) return;
        final v = _voice.value;
        if (v != null) _voice.value = v.copyWith(heard: text);
        if (_bubbleOn && text.isNotEmpty) _showBubble(text);
      }
      ..onFinal = (text) {
        if (!mounted) return;
        if (_bubbleOn && text.isNotEmpty) _showBubble(text, isFinal: true);
        if (_voice.value == null) return;
        // 하나가 실패해도 다음 마디는 처리되게 오류를 여기서 받는다.
        _voiceQueue = _voiceQueue
            .then((_) => _onVoiceHeard(text))
            .catchError(
              (Object e, StackTrace st) =>
                  AppLogger.instance.error('[voice] 처리 실패: $text', e, st),
            );
      }
      ..onError = (message) {
        if (!mounted || (_voice.value == null && !_bubbleOn)) return;
        AppLogger.instance.info('[voice] 멈춤: $message');
        _micOpen = false;
        final voiceWasOn = _voice.value != null;
        final bubbleWasOn = _bubbleOn;
        setState(() {
          _voice.value = null;
          _bubbleOn = false;
        });
        if (bubbleWasOn) _showBubble(message, isError: true, hold: 5);
        if (voiceWasOn) _showSnack('성경 음성 검색이 꺼졌습니다: $message');
      };
    final error = await _speech.start(
      grammar: bibleVoiceGrammar(versions),
      hints: [...bibleCanonKorean, ...versions, '장', '절', '편'],
    );
    if (error != null) return error;
    _micOpen = true;
    // 권한 창이 떠 있는 사이에 다시 눌러 껐으면 켜진 마이크를 끈다.
    if ((_voice.value == null && !_bubbleOn) || !mounted) await _stopMic();
    return null;
  }

  /// 말풍선에 글을 띄우고 [hold] 초 뒤 사라지게 한다(새 글이 오면 다시 센다). 페이지 setState 없음.
  void _showBubble(
    String text, {
    bool isFinal = false,
    bool isError = false,
    int hold = 3,
  }) {
    _bubbleTimer?.cancel();
    _bubble.value = HeardBubble(
      text,
      isFinal: isFinal,
      isError: isError,
      seq: ++_bubbleSeq,
    );
    _bubbleTimer = Timer(Duration(seconds: hold), () => _bubble.value = null);
  }

  Future<void> _toggleBubble() async {
    if (_bubbleOn) {
      await _stopBubble();
      return;
    }
    setState(() => _bubbleOn = true);
    _showBubble('마이크를 켜는 중…', hold: 10);
    final seq = _bubbleSeq;
    // 성경 데이터가 없어도 켠다(문법에만 쓰인다).
    var versions = const <String>[];
    try {
      versions = await _bibleRepository.getVersions();
    } catch (e) {
      AppLogger.instance.info('[voice] 역본 목록 못 읽음(문법 없이 켬): $e');
    }
    final error = await _startMic(versions);
    if (!mounted || !_bubbleOn) return;
    if (error != null) {
      AppLogger.instance.info('[voice] 말풍선 못 켬: $error');
      setState(() => _bubbleOn = false);
      _showBubble(error, isError: true, hold: 5);
      return;
    }
    if (_bubbleSeq == seq) _showBubble('듣는 중…', hold: 2);
  }

  Future<void> _stopBubble() async {
    _bubbleTimer?.cancel();
    _bubble.value = const HeardBubble('');
    setState(() => _bubbleOn = false);
    if (_voice.value == null) await _stopMic();
  }

  void _voiceMessage(String message, {bool error = false}) {
    final v = _voice.value;
    if (v == null) return;
    _voice.value = _VoiceState(
      version: _voiceVersion,
      message: message,
      isError: error,
      // 마지막에 넣은 것은 다음에 넣거나 되돌릴 때까지 띄우기·되돌리기 버튼을 남긴다.
      insertedUids: v.insertedUids,
      label: v.label,
    );
  }

  Future<void> _onVoiceHeard(String text) async {
    if (_voice.value == null || !mounted) return;
    final command = parseBibleVoice(text, _voiceVersions);
    if (command == null) {
      _voice.value = _voice.value!.copyWith(heard: '');
      return;
    }
    AppLogger.instance.info('[voice] "$text" → $command');
    if (command.version != null) _voiceVersion = command.version!;
    if (!command.hasReference) {
      _voiceMessage('역본: $_voiceVersion');
      return;
    }
    final bookIndex = command.book ?? _voiceBook;
    final chapter = command.chapter ?? _voiceChapter;
    if (bookIndex == null || chapter == null) {
      _voiceMessage('"$text" — 어느 책인지 말해 주세요', error: true);
      return;
    }
    final version = _voiceVersion;
    final books = _voiceBooks[version] ??= await _bibleRepository
        .getBookNamesForVersion(version);
    final canonName = bibleCanonKorean[bookIndex];
    final book = books.length == bibleCanonKorean.length
        ? books[bookIndex]
        : books.where((b) => composeHangul(b) == canonName).firstOrNull;
    if (book == null) {
      _voiceMessage('$version 에 $canonName 이(가) 없습니다', error: true);
      return;
    }
    var verses = await _bibleRepository.getVerses(
      version: version,
      bookName: book,
      chapter: chapter,
    );
    final from = command.fromVerse;
    if (from != null) {
      final to = command.toVerse ?? from;
      verses = [
        for (final v in verses)
          if (v.verse >= from && v.verse <= to) v,
      ];
    }
    if (!mounted || _voice.value == null) return;
    if (verses.isEmpty) {
      _voiceMessage('"$text" — $book $chapter장에 그런 절이 없습니다', error: true);
      return;
    }
    _voiceBook = bookIndex;
    _voiceChapter = chapter;

    final label = _buildReference(version, book, chapter, [
      for (final v in verses) v.verse,
    ]);
    final last = _voiceRecent[label];
    final now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(minutes: 10)) {
      _voiceMessage('이미 넣은 구절: $label');
      return;
    }
    _voiceRecent[label] = now; // 기다리는 사이 같은 구절이 또 와도 막히게 먼저 적는다
    final items = await _bibleItemsFor(
      repository: _bibleRepository,
      version: version,
      verses: verses,
      perPage: _BibleSearchPanelState._versesPerPage,
      subVersion: _style.bibleSubVersion,
      extraVersion: _style.bibleExtraVersion,
    );
    if (!mounted || _voice.value == null || items.isEmpty) {
      _voiceRecent.remove(label);
      return;
    }
    final slides = _allSlides;
    final currentAt = _currentSlideIndex.clamp(
      0,
      slides.isEmpty ? 0 : slides.length - 1,
    );
    final currentKey = slides.isEmpty
        ? ''
        : _slideKey(
            slides[currentAt].stagingUid,
            slides[currentAt].pageIndexInItem,
          );
    // 페이지를 안 넘기고 또 말했으면 지난번에 넣은 항목의 마지막 페이지 뒤에 잇는다.
    var at = currentAt;
    final chain = _voiceChain;
    if (chain != null && chain.currentKey == currentKey) {
      final last = slides.lastIndexWhere(
        (s) => s.stagingUid == chain.lastUid && !s.isAutoSpacer,
      );
      if (last >= 0) at = last;
    }
    final undo = _VoiceUndo.capture(this);
    late final List<int> uids;
    setState(() {
      uids = _insertItemsAfterSlide(slides, at, [
        for (final item in items)
          (
            item: item,
            background: null,
            format: null,
            pages: const [],
            song: null,
          ),
      ], {});
    });
    _voiceChain = (currentKey: currentKey, lastUid: uids.last);
    _flashInserted(uids, '에 음성으로 넣음', '음성', Icons.record_voice_over_rounded);
    _voiceUndo = undo
      ..slideIndex = at
      ..after = _VoiceUndo.capture(this);
    _voice.value = _VoiceState(
      version: version,
      message:
          '다음 장에 넣음: $label${items.length > 1 ? ' (${items.length}장)' : ''}',
      insertedUids: uids,
      label: label,
    );
    // 다음 페이지가 바뀌었다(싱어 화면의 '다음').
    _sendCurrentSlide();
  }

  /// 음성으로 넣은 페이지로 넘긴다(관객 화면에 띄우기).
  void _showVoiceInsert() {
    final uids = _voice.value?.insertedUids ?? const [];
    if (uids.isEmpty) return;
    final index = _allSlides.indexWhere((s) => s.stagingUid == uids.first);
    if (index >= 0) _goToSlide(index);
  }

  /// 음성으로 넣은 페이지를 뺀다(잘못 알아들었을 때).
  void _undoVoiceInsert() {
    final v = _voice.value;
    final uids = (v?.insertedUids ?? const []).toSet();
    if (v == null || uids.isEmpty) return;
    _voiceRecent.remove(v.label);
    final undo = _voiceUndo;
    _voiceUndo = null;
    _voiceChain = null;
    _clearInsertFlash();
    final before = _allSlides;
    final first = before.indexWhere((s) => uids.contains(s.stagingUid));
    final last = before.lastIndexWhere((s) => uids.contains(s.stagingUid));
    setState(() {
      // 넣은 뒤로 아무것도 안 바뀌었으면 곡을 나눈 것까지 통째로 되돌린다.
      // 그 사이 다른 걸 고쳤으면 고친 걸 지우지 않게 넣은 항목만 뺀다.
      if (undo == null || !undo.restore(this)) {
        _removeStagingWhere((e) => uids.contains(e.uid));
      }
      // 관객 화면이 보던 페이지를 지킨다: 넣은 페이지보다 뒤였으면 빠진 장 수(곡을 나누며 생긴 여백 포함)만큼
      // 당기고, 넣은 페이지(또는 그 앞 여백)를 보고 있었으면 넣기 직전 기준 페이지로.
      final removed = before.length - _allSlides.length;
      final anchor = undo?.slideIndex ?? first - 1;
      if (first >= 0) {
        if (_currentSlideIndex > last) {
          _currentSlideIndex -= removed;
        } else if (_currentSlideIndex > anchor) {
          _currentSlideIndex = anchor;
        }
      }
      if (_currentSlideIndex < 0) _currentSlideIndex = 0;
      _clampCurrentSlideIndex();
    });
    _voice.value = _VoiceState(version: _voiceVersion, message: '되돌렸습니다');
    _sendCurrentSlide();
  }

  /// [slides] 의 [slideIndex] 페이지 바로 뒤에 [pieces] 를 새 콘티 항목으로 넣고 그 uid 들을 돌려준다.
  /// 곡·PPT 중간 페이지면 그 항목을 그 페이지에서 둘로 나눠 사이에 넣는다(외부 PPT 중간에 찬양·말씀 넣기).
  /// 나누느라 바뀐 슬라이드 키는 [renamed] 에 적는다. setState 안에서 부른다.
  /// 곡 묶음 가운데에 넣으면 모두 그 곡에 들고, 아니면 조각마다 [parts] 의 묶음 번호(옮기기)를,
  /// 없으면(붙여 넣기) [_copiedParts] 를 쓴다.
  List<int> _insertItemsAfterSlide(
    List<_SlideInfo> slides,
    int slideIndex,
    List<_SlidePiece> pieces,
    Map<String, String> renamed, {
    List<int?>? parts,
  }) {
    // 빈 콘티면 맨 앞에 넣는다.
    final current = slideIndex < slides.length ? slides[slideIndex] : null;
    final at = _stagingItems.indexWhere((e) => e.uid == current?.stagingUid);
    // 넣은 자리에는 자동 여백을 새로 두지 않는다: 앞 조각·넣은 항목끼리·뒤 항목 모두 여백 없이 잇는다.
    // 자동 여백 위에 놓았으면 그 여백 뒤에 넣고 여백은 그대로 둔다.
    final onPage = at >= 0 && !current!.isAutoSpacer;
    // 놓은 페이지 바로 뒤가 그 항목의 자동 여백인지(곡·PPT 끝). 그 여백은 넣은 것 뒤로 옮겨 간다.
    final hadSpacer =
        onPage &&
        slideIndex + 1 < slides.length &&
        slides[slideIndex + 1].isAutoSpacer &&
        slides[slideIndex + 1].stagingUid == current.stagingUid;
    final tailAt = onPage
        ? _splitStagingItem(at, current.pageIndexInItem + 1, renamed)
        : null;
    var insertAt = tailAt ?? at + 1;
    // 나눴으면 앞부분의 마지막 조각, 아니면 놓은 페이지의 항목
    final headUid = onPage ? _stagingItems[insertAt - 1].uid : null;
    if (headUid != null) _noSpacerUids.add(headUid);
    // 넣은 항목은 놓은 자리 항목의 그룹에 든다(그룹 한가운데에 넣으면 그룹이 둘로 갈리지 않게).
    // 그룹 마지막 페이지 뒤에 넣어도 앞 그룹에 든다 — 의도(그룹을 잇는 쪽이 자연스럽다).
    final insertGroup =
        _itemGroups[headUid ?? (at >= 0 ? _stagingItems[at].uid : -1)];
    final within = _songPartInside(insertAt);
    final pieceParts = within != null
        ? List<int?>.filled(pieces.length, within)
        : parts ?? _copiedParts(pieces, insertAt);
    // 바로 뒤 곡에서 나온 조각이 그 곡 앞에 붙으면 그 곡의 그룹을 따라가 한 곡으로 남는다.
    final nextUid = insertAt < _stagingItems.length
        ? _stagingItems[insertAt].uid
        : null;
    var joinsNext = pieces.length;
    while (joinsNext > 0 &&
        pieceParts[joinsNext - 1] != null &&
        pieceParts[joinsNext - 1] == _songParts[nextUid]) {
      joinsNext--;
    }
    final uids = <int>[];
    for (final (i, c) in pieces.indexed) {
      final uid = _nextUid++;
      uids.add(uid);
      final group = i < joinsNext ? insertGroup : _itemGroups[nextUid];
      if (group != null) _itemGroups[uid] = group;
      if (pieceParts[i] != null) _songParts[uid] = pieceParts[i]!;
      _stagingItems.insert(insertAt++, (uid: uid, item: c.item));
      if (c.background != null) _itemBackgrounds[uid] = c.background!;
      if (c.format != null) _itemFormats[uid] = c.format!;
      _noSpacerUids.add(uid);
    }
    // 콘티 끝에 넣었으면 마지막 항목은 표시를 푼다 — 끝 항목엔 원래 여백이 없고(화면은 그대로),
    // 나중에 편집 탭에서 뒤에 담는 곡 앞에는 평소처럼 여백이 붙어야 한다.
    if (insertAt == _stagingItems.length) _noSpacerUids.remove(uids.last);
    if (hadSpacer) {
      // 넣은 마지막 항목이 여백을 그릴 수 없으면(빈 페이지, 말씀 → 말씀) 여백은 앞 항목에 그대로 둔다.
      final last = pieces.last.item;
      final next = _stagingItems[insertAt].item;
      final carries =
          last is SongStagingItem ||
          last is ImageStagingItem ||
          (last is BibleStagingItem && next is! BibleStagingItem);
      _noSpacerUids.remove(carries ? uids.last : headUid);
      // 옮겨 간 여백의 새 키 — 관객이 그 여백을 보고 있었으면 옮겨 간 여백으로 다시 찾는다.
      if (carries) {
        final spacer = slides[slideIndex + 1];
        renamed['${_slideKey(spacer.stagingUid, spacer.pageIndexInItem)}:true'] =
            '${_slideKey(uids.last, _pageCount(last))}:true';
      }
    }
    return uids;
  }

  /// 붙여 넣는 [pieces] 마다의 곡 묶음 번호(목록 번호 [at] 앞에 넣는다, 곡 가운데가 아닐 때).
  /// 어느 곡의 일부를 그 곡 바로 옆에 넣으면(후렴 반복) 그 곡에 들고, 그 밖에는 같은 곡에서 온 조각끼리 새 묶음이다.
  List<int?> _copiedParts(List<_SlidePiece> pieces, int at) {
    final out = <int?>[];
    var fresh = newSongPart(_songParts);
    while (out.length < pieces.length) {
      final i = out.length;
      final song = pieces[i].song;
      var j = i + 1;
      while (j < pieces.length && pieces[j].song == song) {
        j++;
      }
      int? host;
      if (song != null && !song.whole) {
        final old = song.uids.map((u) => _songParts[u]).nonNulls.firstOrNull;
        host =
            [
                  if (i == 0 && at > 0) _stagingItems[at - 1].uid,
                  if (j == pieces.length && at < _stagingItems.length)
                    _stagingItems[at].uid,
                ]
                .where(
                  (u) =>
                      song.uids.contains(u) ||
                      (old != null && _songParts[u] == old),
                )
                .firstOrNull;
      }
      final part = host != null
          ? _songParts[host] ??= fresh--
          : song != null && j - i > 1
          ? fresh--
          : null;
      out.addAll(List.filled(j - i, part));
    }
    return out;
  }

  /// 발표 보기 썸네일 끌어 놓기. [slideIndexes] 페이지를 [afterIndex] 페이지 바로 뒤로 옮긴다.
  /// 외부 PPT 중간에 찬양·말씀을 끼워 넣거나 PPT 안 페이지 순서를 바꾸는 데 쓴다.
  /// 옮긴 페이지만 원래 항목에서 실제로 빼고(숨기지 않는다) 놓은 자리에 새 항목으로 넣는다.
  /// 나머지 페이지는 그대로 남는다. 메모는 따라가고, 관객 화면은 보던 페이지 그대로다.
  void _moveSlides(List<int> slideIndexes, int afterIndex) {
    final slides = _allSlides;
    if (afterIndex < 0 || afterIndex >= slides.length) return;
    final pickedIndexes = _pickMovableSlides(slides, slideIndexes);
    if (pickedIndexes.isEmpty) return;
    if (pickedIndexes.contains(afterIndex)) return;
    final picked = [for (final i in pickedIndexes) slides[i]];
    // 이어진 페이지를 바로 앞 페이지 뒤로 옮기는 건 제자리다.
    final contiguous =
        pickedIndexes.last - pickedIndexes.first == pickedIndexes.length - 1;
    if (contiguous && afterIndex == pickedIndexes.first - 1) return;
    var movedUids = const <int>[];

    const keyOf = _slideInfoKey;
    final pieces = _slidesToPieces(picked);
    final movedKeys = {for (final s in picked) keyOf(s)};
    final currentAt = _currentSlideIndex.clamp(0, slides.length - 1);
    final current = slides[currentAt];
    // 놓을 자리가 옮기느라 사라지면(통째로 옮긴 곡의 자동 여백 등) 그 앞 페이지 뒤에 넣는다.
    final anchors = [
      for (var i = afterIndex; i >= 0; i--)
        if (!movedKeys.contains(keyOf(slides[i]))) keyOf(slides[i]),
    ];
    final notes = <String, String>{
      for (final s in picked)
        keyOf(s): ?_slideNotes.remove(
          _slideKey(s.stagingUid, s.pageIndexInItem),
        ),
    };
    // 빼는 단계에서 원래 항목이 사라질 수 있으므로 미리 읽어 둔다.
    final groups = [
      for (final p in pieces) _mediaGroupOf(p.pages.first.stagingUid),
    ];
    final movedPages = <int, Set<int>>{};
    for (final s in picked) {
      (movedPages[s.stagingUid] ??= {}).add(s.pageIndexInItem);
    }
    // 노트는 위에서 이미 뺐으므로 되돌리기용 노트는 뺀 것을 다시 넣어 둔다.
    final undo = _VoiceUndo.capture(this);
    for (final s in picked) {
      final note = notes[keyOf(s)];
      if (note != null) {
        undo.notes[_slideKey(s.stagingUid, s.pageIndexInItem)] = note;
      }
    }
    final undoSlideKey = keyOf(current);

    setState(() {
      // 단계마다 바뀐 슬라이드 키. 옮긴 페이지는 [placed], 나머지는 단계를 차례로 따라간다.
      final takenOut = <String, String>{};
      final split = <String, String>{};
      final placed = <String, String>{};
      String resolve(String key) =>
          placed[key] ?? split[takenOut[key] ?? key] ?? takenOut[key] ?? key;

      // 1) 옮긴 페이지만 원래 항목에서 뺀다. 남은 페이지가 없는 항목은 항목째 뺀다(여백만 남지 않게).
      //    빈 항목을 먼저 빼야 다시 만드는 항목이 '마지막 항목인지'(자동 여백이 있었는지)를 바로 본다.
      final emptied = {
        for (final MapEntry(key: uid, value: moved) in movedPages.entries)
          if (!_keepsPages(uid, moved)) uid,
      };
      // 옮긴 페이지는 원래 곡의 번호를 지녀 그 곡 앞뒤에 놓여도 한 곡으로 남는다. 항목이 빠지기 전에 읽는다.
      final sourceParts = <int, int?>{};
      for (final uid in movedPages.keys) {
        final run = _songOf(uid);
        if (run == null && _songItem(uid) != null) {
          _songParts[uid] ??= newSongPart(_songParts);
        }
        sourceParts[uid] =
            run?.part ??
            (_songItem(uid) != null || emptied.contains(uid)
                ? _songParts[uid]
                : null);
      }
      _removeStagingWhere((e) => emptied.contains(e.uid), prune: false);
      for (final uid in emptied) {
        _itemBackgrounds.remove(uid);
        _deletedSlideKeys.removeWhere((k) => k.startsWith('$uid:'));
        _slideNotes.removeWhere((k, _) => k.startsWith('$uid:'));
      }
      for (final MapEntry(key: uid, value: moved) in movedPages.entries) {
        if (!emptied.contains(uid)) _takePagesOut(uid, moved, takenOut);
      }

      // 2) 놓을 자리 뒤에 넣는다.
      final remaining = _allSlides;
      final remainingAt = {
        for (var i = 0; i < remaining.length; i++) keyOf(remaining[i]): i,
      };
      var target = 0;
      for (final key in anchors) {
        final i = remainingAt[takenOut[key] ?? key];
        if (i != null) {
          target = i;
          break;
        }
      }
      final uids = _insertItemsAfterSlide(
        remaining,
        target,
        pieces,
        split,
        parts: [for (final p in pieces) sourceParts[p.pages.first.stagingUid]],
      );
      movedUids = uids;
      _pruneSourceWatches();

      // 3) 옮긴 페이지의 새 키·메모. 미디어 묶음도 따라가 재생 중인 동영상이 끊기지 않는다.
      for (var g = 0; g < pieces.length; g++) {
        final pages = pieces[g].pages;
        _mediaGroups[uids[g]] = groups[g];
        for (var j = 0; j < pages.length; j++) {
          final to = _slideKey(uids[g], j);
          placed[keyOf(pages[j])] = '$to:false';
          final note = notes[keyOf(pages[j])];
          if (note != null) _slideNotes[to] = note;
        }
      }

      // 4) 보던 페이지를 다시 찾는다. 없어졌으면(옮긴 곡의 자동 여백 등) 옮기지 않은
      //    앞쪽 페이지, 없으면 뒤쪽 — 앞쪽은 보통 앞 곡의 여백이라 화면이 크게 안 바뀐다.
      final result = _allSlides;
      final indexOfKey = {
        for (var i = 0; i < result.length; i++) keyOf(result[i]): i,
      };
      int find(_SlideInfo s) => indexOfKey[resolve(keyOf(s))] ?? -1;

      var found = find(current);
      for (final i in [
        for (var i = currentAt - 1; i >= 0; i--) i,
        for (var i = currentAt + 1; i < slides.length; i++) i,
      ]) {
        if (found >= 0) break;
        if (movedKeys.contains(keyOf(slides[i]))) continue;
        found = find(slides[i]);
      }
      _currentSlideIndex = found >= 0 ? found : 0;
      _clampCurrentSlideIndex();
      if (_currentSlideIndex < result.length) {
        _previewStagingUid = result[_currentSlideIndex].stagingUid;
      }
    });
    _moveUndo = undo..after = _VoiceUndo.capture(this);
    _moveUndoSlideKey = undoSlideKey;
    _moveUndoSeq = ++_undoSeq;
    _moveUndoDoneText = '페이지 옮기기를 되돌렸습니다.';
    // 번호는 옮긴 뒤 최종 슬라이드 기준이다.
    _flashInserted(movedUids, '으로 옮김', '옮김', Icons.open_with_rounded);
    _sendCurrentSlide();
  }

  /// 마지막 끌어 옮기기를 되돌린다(⌘/Ctrl+Z, 머리줄 '되돌리기'). 옮긴 뒤 콘티를 다른 식으로 고쳤으면
  /// 그 고친 것을 지우지 않게 되돌리지 않고 알린다. 관객 화면은 보던 페이지를 지킨다.
  bool _undoMoveSlides() {
    final undo = _moveUndo;
    if (undo == null) return false;
    _moveUndo = null;
    final slides = _allSlides;
    final nowKey = slides.isEmpty
        ? null
        : _slideInfoKey(slides[_currentSlideIndex.clamp(0, slides.length - 1)]);
    var restored = false;
    setState(() {
      restored = undo.restore(this);
      if (!restored) return;
      final result = _allSlides;
      var found = result.indexWhere((s) => _slideInfoKey(s) == nowKey);
      if (found < 0) {
        found = result.indexWhere((s) => _slideInfoKey(s) == _moveUndoSlideKey);
      }
      if (found >= 0) _currentSlideIndex = found;
      _clampCurrentSlideIndex();
      if (_currentSlideIndex < result.length) {
        _previewStagingUid = result[_currentSlideIndex].stagingUid;
      }
    });
    _moveUndoSlideKey = null;
    _clearInsertFlash();
    if (!restored) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('그 뒤 콘티가 바뀌어 되돌릴 수 없습니다.')));
      return true;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_moveUndoDoneText),
        duration: const Duration(seconds: 2),
      ),
    );
    _sendCurrentSlide();
    return true;
  }

  /// 방금 넣은 항목 [uids] 의 페이지(자동 여백 제외)를 8초 강조하고 머리줄에 'N~M번[verb]' 를 띄운다.
  /// 강조할 페이지가 없으면 아무것도 안 한다(기존 강조 유지).
  void _flashInserted(
    List<int> uids,
    String verb,
    String badge,
    IconData icon,
  ) {
    final set = uids.toSet();
    final slides = _allSlides;
    final first = slides.indexWhere(
      (s) => set.contains(s.stagingUid) && !s.isAutoSpacer,
    );
    if (first < 0) return;
    final last = slides.lastIndexWhere(
      (s) => set.contains(s.stagingUid) && !s.isAutoSpacer,
    );
    final range = first == last ? '${first + 1}' : '${first + 1}~${last + 1}';
    _insertFlashTimer?.cancel();
    _insertFlashTimer = Timer(const Duration(seconds: 8), _clearInsertFlash);
    setState(() {
      _insertFlash = _InsertFlash(
        uids: set,
        label: '$range번$verb',
        badge: badge,
        icon: icon,
        seq: ++_insertFlashSeq,
      );
    });
  }

  void _clearInsertFlash() {
    _insertFlashTimer?.cancel();
    _insertFlashTimer = null;
    if (_insertFlash == null || !mounted) return;
    setState(() => _insertFlash = null);
  }

  /// 항목 [uid] 에서 [moved] 페이지를 빼고 남은 페이지(전부 [moved] 아닌 쪽 번호).
  List<int> _keptPages(int uid, Set<int> moved) {
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return const [];
    return [
      for (var j = 0; j < _pageCount(_stagingItems[index].item); j++)
        if (!moved.contains(j)) j,
    ];
  }

  /// [moved] 를 빼도 지우지 않은 페이지가 남는지.
  bool _keepsPages(int uid, Set<int> moved) => _keptPages(
    uid,
    moved,
  ).any((j) => !_deletedSlideKeys.contains(_slideKey(uid, j)));

  /// 곡·PPT 항목 [uid] 에서 [moved] 페이지를 빼고 남은 페이지로 항목을 다시 만든다.
  /// 바뀐 슬라이드 키를 [renamed] 에 적는다. 남는 페이지가 있는지는 [_keepsPages] 로 먼저 본다.
  void _takePagesOut(int uid, Set<int> moved, Map<String, String> renamed) {
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return;
    _rebuildItem(index, [_keptPages(uid, moved)], renamed);
  }

  /// 항목을 콘티에서 뺀다. 앞 항목의 '여백 없음'은 빠진 항목도 뒤와 이어져 있었을 때만
  /// 남긴다 — 아니면 앞 항목이 엉뚱한 다음 곡과 여백 없이 붙는다.
  /// [prune] 이 false 면 PPT 원본 감시를 그대로 둔다(같은 항목을 곧바로 다시 넣을 때).
  void _removeStagingWhere(
    bool Function(({int uid, StagingItem item})) test, {
    bool prune = true,
  }) {
    _scheduleObsSync();
    for (var i = _stagingItems.length - 1; i >= 0; i--) {
      final e = _stagingItems[i];
      if (!test(e)) continue;
      final joined = _noSpacerUids.remove(e.uid);
      if (!joined && i > 0) _noSpacerUids.remove(_stagingItems[i - 1].uid);
      _mediaGroups.remove(e.uid);
      _itemGroups.remove(e.uid);
      _songParts.remove(e.uid);
      _itemFormats.remove(e.uid);
      _stagingItems.removeAt(i);
    }
    _pruneExpandedSongs();
    if (prune) _pruneSourceWatches();
  }

  /// 곡·PPT 항목 [index] 를 [cut] 페이지 앞에서 둘로 나누고 뒷부분이 들어간 자리를 돌려준다.
  /// 배경·메모·지운 페이지 표시도 같이 옮기고, 바뀐 슬라이드 키를 [renamed] 에 적는다.
  /// 뒤에 남은(지우지 않은) 페이지가 없으면 null.
  int? _splitStagingItem(int index, int cut, Map<String, String> renamed) {
    final entry = _stagingItems[index];
    if (entry.item is! SongStagingItem && entry.item is! ImageStagingItem) {
      return null;
    }
    final length = _pageCount(entry.item);
    final hasTail = [
      for (var j = cut; j < length; j++) _slideKey(entry.uid, j),
    ].any((k) => !_deletedSlideKeys.contains(k));
    if (!hasTail) return null;
    final parts = _rebuildItem(index, [
      [for (var j = 0; j < cut; j++) j],
      [for (var j = cut; j < length; j++) j],
    ], renamed);
    return _stagingItems.indexWhere((e) => e.uid == parts.last.first);
  }

  /// 고른 페이지만 담은 곡. 코드는 페이지마다 따라가고(코드 없는 페이지는 이스케이프한 원본으로
  /// 채워 페이지 수를 맞춘다), 원래 조·조 바꾸기·♯/♭ 은 copyWith 로 그대로 간다(§3-7).
  static PraiseSong _songWithPages(PraiseSong song, List<LyricsPage> pages) =>
      song.copyWith(
        lyrics: encodePages(pages.map((p) => p.korean)),
        englishLyrics: encodePages(pages.map((p) => p.english)),
        extraLyrics: encodePages(pages.map((p) => p.extra)),
        chordLyrics: chordLyricsForPages(pages),
        // 송폼은 페이지를 따라간다(나누기·일부 담기). 글이 바뀌어 숨은 항목은 이어 둔다.
        songForm: songFormForPages(pages, previous: song.songForm),
      );

  /// 그룹 [path](와 상위)에서 [pick] 값이 처음 나오는 것과 그 그룹 이름(가장 깊은 쪽부터). 물려받는 배경·음악 안내용.
  ({T value, String from})? _inheritedStyle<T extends Object>(
    String? path,
    T? Function(GroupStyle s) pick,
  ) {
    for (var n = path == null ? 0 : groupDepth(path); n >= 1; n--) {
      final key = pathPrefix(path, n)!;
      final style = _groupStyles[key];
      final value = style == null ? null : pick(style);
      if (value != null) return (value: value, from: groupLabel(key));
    }
    return null;
  }

  /// 그룹 ⋯ 메뉴 '배경·음악 설정…': 그룹(하위 포함)에 배경·배경 음악을 정한다. 자기 배경 항목은 그대로.
  Future<void> _editGroupStyle(String path, int startUid) async {
    final run = _runAt(path, startUid);
    if (run == null) return;
    final members = [
      for (final e in _stagingItems)
        if (_itemGroups[e.uid] case final g? when isUnder(g, path)) e,
    ];
    if (members.isEmpty) return;
    final current = _groupStyles[path];
    final parent = groupParent(path);
    final bg = _inheritedStyle(parent, (s) => s.background);
    final music = _inheritedStyle(parent, (s) => s.music);
    final result = await showDialog<_BackgroundDialogResult>(
      context: context,
      builder: (ctx) => _ItemBackgroundDialog(
        item: members.first.item,
        initial: current?.background,
        globalStyle: _style,
        swatches: _swatches,
        imageLibrary: _backgroundImages,
        videoLibrary: _backgroundVideos,
        templates: _pageTemplates,
        inherited: bg == null ? null : (background: bg.value, from: bg.from),
        group: (
          label: run.label,
          music: current?.music,
          inheritedMusic: music == null
              ? null
              : (music: music.value, from: music.from),
          ownBackgroundCount: members
              .where((e) => _itemBackgrounds.containsKey(e.uid))
              .length,
          hasMediaPages: members.any(
            (e) =>
                e.item is ImageStagingItem ||
                (e.item is BlankStagingItem &&
                    (e.item as BlankStagingItem).media != null),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final style = GroupStyle(
      background: result.background,
      music: result.music,
    );
    if (style == (current ?? GroupStyle())) return;
    _trackedEdit(
      '"${run.label}" 그룹 배경·음악을 바꿨습니다.',
      '그룹 배경·음악 바꾸기를 되돌렸습니다.',
      () {
        _groupStyles = {
          for (final e in _groupStyles.entries)
            if (e.key != path) e.key: e.value,
          if (!style.isEmpty) path: style,
        };
        _missingBgm = _missingMusicOf(_groupStyles);
      },
    );
  }

  /// 곡 줄의 배경·헌금송은 조각 모두에 같은 값을 건다. 지금 값이 섞여 있으면 먼저 묻는다.
  Future<bool> _confirmSameBackground(Set<int> uids) async =>
      {for (final u in uids) _itemBackgrounds[u]}.length < 2 ||
      await confirmMixedSong(
        context,
        title: '곡 전체 배경 바꾸기',
        message: '조각마다 배경이 달라요. 바꾸면 모두 같은 배경이 되고, 되돌리기로 돌아오지 않습니다.',
      );

  /// 곡 줄 ⋯ 메뉴의 배경: 묶음 전체에 건다. 편집 페이지·PPT 이미지·설교 제목은 그대로 두고 알린다.
  Future<void> _editSongBackground(ContiSongRun song) async {
    final uids = songBackgroundUids(song, _stagingItems, _itemBackgrounds);
    if (uids.isEmpty || !await _confirmSameBackground(uids) || !mounted) return;
    if (!await _editItemBackground(uids.first, uids: uids)) return;
    final kept = [
      for (final e in _stagingItems)
        if (song.uids.contains(e.uid) && !uids.contains(e.uid)) e,
    ];
    if (kept.isEmpty) return;
    final pages = kept.fold(0, (n, e) => n + _pageCount(e.item));
    _showSnack(
      '${kept.every((e) => _isFreePage(e.uid)) ? '편집' : '편집·PPT·설교 제목'} '
      '페이지 $pages장은 그대로 두었습니다.',
    );
  }

  /// 곡 줄 ⋯ 메뉴의 헌금송: 한 번 구운 배경을 묶음의 곡·빈 페이지 모두에 건다(높낮이는 곡 하나에 하나).
  Future<void> _applySongOffering(ContiSongRun song) async {
    final uids = songOfferingUids(song, _stagingItems, _itemBackgrounds);
    final title = _itemTitle(songTitleEntry(song, _stagingItems).item);
    if (uids.isEmpty || !await _confirmSameBackground(uids) || !mounted) return;
    await _applyOffering(
      uids.firstWhere(
        (u) => _itemBackgrounds[u]?.isOffering == true,
        orElse: () => uids.first,
      ),
      uids: uids,
      title: title,
    );
  }

  static String _itemTitle(StagingItem item) =>
      item is BlankStagingItem ? '빈 페이지' : item.displayTitle;

  /// 콘티 항목 하나의 배경만 따로 지정한다(헌금송만 다른 배경 등). [uids] 가 있으면 그 항목 모두(곡 묶음).
  /// 다이얼로그에서 "전역 배경 사용"으로 되돌리면 오버라이드가 지워진다. 바꿨으면 true.
  Future<bool> _editItemBackground(int uid, {Set<int>? uids}) async {
    if (_itemBackgrounds[uid]?.isSermon == true) {
      await _editSermonPage(uid);
      return false;
    }
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return false;
    final entry = _stagingItems[index];

    final groupBg = _inheritedStyle(_itemGroups[uid], (s) => s.background);
    final result = await showDialog<_BackgroundDialogResult>(
      context: context,
      builder: (ctx) => _ItemBackgroundDialog(
        item: entry.item,
        initial: _itemBackgrounds[uid],
        globalStyle: _style,
        swatches: _swatches,
        imageLibrary: _backgroundImages,
        videoLibrary: _backgroundVideos,
        templates: _pageTemplates,
        inherited: groupBg == null
            ? null
            : (background: groupBg.value, from: groupBg.from),
      ),
    );
    if (result == null || !mounted) return false;

    final old = _itemBackgrounds[uid];
    if (old?.isFreePage == true) {
      // 편집 페이지: 색·그림만 바꾸고 요소는 남긴 채 다시 굽는다.
      // '전역 배경 사용'이면 지금 전역 배경을 복사해 고정한다(설교 페이지와 같다).
      final background =
          (result.background ?? SlideBackground.fromStyle(_style))
              .withPageElementsOf(old);
      final List<String> paths;
      try {
        paths = await _composeFreePage(background);
      } catch (e, st) {
        await AppLogger.instance.error('[page] 편집 페이지 배경 굽기 실패', e, st);
        _showSnack('페이지 그림을 만들지 못했습니다. 다시 시도해 주세요.');
        return false;
      }
      if (!mounted) return false;
      setState(() {
        _itemBackgrounds[uid] = background;
        _setFreePageImages(uid, paths);
        _showInPreview(uid);
      });
      await _sendCurrentSlide();
      return true;
    }

    setState(() {
      _setBackground(uids ?? {uid}, result.background);
      if (uids == null) _showInPreview(uid);
    });
    await _sendCurrentSlide();
    return true;
  }

  /// [uids] 중 아직 있는 항목의 배경을 [background] 로 바꾼다(null = 전역 배경). setState 안에서 부른다.
  void _setBackground(Set<int> uids, SlideBackground? background) {
    for (final e in _stagingItems) {
      if (!uids.contains(e.uid)) continue;
      background == null
          ? _itemBackgrounds.remove(e.uid)
          : _itemBackgrounds[e.uid] = background;
    }
  }

  // ── 헌금송 ──────────────────────────────────────────────────────────

  /// 콘티 항목 [uids] 가 만드는 가사 페이지들. 헌금송 다이얼로그에서 띠와 겹쳐 본다.
  List<OfferingPreviewPage> _offeringPreviewPages(Set<int> uids) {
    return [
      for (final slide in _allSlides)
        if (uids.contains(slide.stagingUid) && !slide.isAutoSpacer)
          (
            mainText: slide.mainText,
            englishText: slide.englishText,
            extraText: slide.extraText,
            title: slide.title,
          ),
    ];
  }

  /// 헌금송 기본 디자인 등록(배경 이미지·은행·계좌·색·크기·기본 높낮이).
  Future<void> _editOfferingDesign() async {
    final result = await showDialog<({OfferingDesign? design})>(
      context: context,
      builder: (ctx) => OfferingDialog(
        mode: OfferingDialogMode.defaults,
        initial: _offeringDesign,
        globalStyle: _style,
        imageLibrary: _backgroundImages,
        previewPages: _offeringPreviewPages({?_previewStagingUid}),
      ),
    );
    final design = result?.design;
    if (design == null || !mounted) return;
    setState(() {
      _offeringDesign = design;
      _offeringRegistered = true;
    });
    await _offeringStore.save(design);
    // 배경 이미지는 한 장만 둔다. 새로 등록했으면 이전 이미지를 지운다.
  }

  /// 콘티 항목 하나를 헌금송으로 표시한다.
  ///
  /// 헌금송 디자인을 PNG 한 장으로 구워 그 항목의 배경 오버라이드로 건다. 가사는
  /// 평소처럼 그 위에 그려지므로 미리보기·발표 창·PPTX 가 모두 그대로 따라온다.
  /// [uids] 가 있으면 그 항목 모두(곡 묶음)에 같은 배경을 건다.
  Future<void> _applyOffering(int uid, {Set<int>? uids, String? title}) async {
    final targets = uids ?? {uid};
    final index = _stagingItems.indexWhere((e) => e.uid == uid);
    if (index < 0) return;
    final entry = _stagingItems[index];
    final current = _itemBackgrounds[uid]?.offering;

    // 배경·계좌는 공통 설정이다. 아직 등록 전이면 등록부터 받는다.
    if (!_offeringRegistered) {
      await _editOfferingDesign();
      if (!mounted || !_offeringRegistered) return;
    }

    // 이미 헌금송이면 그 곡의 높낮이 그대로, 아니면 기본 디자인에서 시작한다.
    // 배경·계좌 등은 늘 최신 기본값을 따르게 한다(지난주에 계좌를 바꿨을 수 있다).
    final initial = current == null
        ? _offeringDesign
        : _offeringDesign.copyWith(bandCenterY: current.bandCenterY);

    final result = await showDialog<({OfferingDesign? design})>(
      context: context,
      builder: (ctx) => OfferingDialog(
        mode: OfferingDialogMode.item,
        initial: initial,
        globalStyle: _style,
        imageLibrary: _backgroundImages,
        itemTitle: title ?? _itemTitle(entry.item),
        previewPages: _offeringPreviewPages(targets),
        canRemove: current != null,
      ),
    );
    if (result == null || !mounted) return;

    final design = result.design;
    if (design == null) {
      setState(() {
        _setBackground(targets, null);
        if (uids == null) _showInPreview(uid);
      });
      await _sendCurrentSlide();
      return;
    }

    // 높낮이는 곡마다 다르므로 기본값에는 높낮이를 빼고 나머지만 남긴다.
    final newDefaults = design.copyWith(
      bandCenterY: _offeringDesign.bandCenterY,
    );

    final String imagePath;
    try {
      imagePath = await _offeringComposer.compose(design);
    } catch (e, st) {
      await AppLogger.instance.error('헌금송 배경 생성 실패', e, st);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('헌금송 배경을 만들지 못했습니다: $e')));
      return;
    }
    if (!mounted) return;

    if (newDefaults != _offeringDesign) {
      _offeringDesign = newDefaults;
      await _offeringStore.save(newDefaults);
      if (!mounted) return;
    }

    // "가사는 띠 위쪽"이면 이 항목만 가사를 하단 기준 + 띠 윗선까지 올린 위치로 낸다.
    final placement = OfferingOverlayPainter.lyricsPlacement(design);
    setState(() {
      _setBackground(
        targets,
        SlideBackground(
          color: design.backgroundColor,
          imagePath: imagePath,
          offering: design,
          lyricsPosition: placement.position,
          lyricsOffsetY: placement.offsetY,
        ),
      );
      if (uids == null) _showInPreview(uid);
    });
    await _sendCurrentSlide();
  }

  /// 불러온 콘티의 헌금송 배경 PNG 가 사라졌으면(다른 PC·설정 폴더 정리 등) 저장된
  /// 디자인으로 다시 굽는다. 배경 이미지 원본까지 없으면 단색 위에 띠만 그려진다.
  Future<void> _restoreOfferingBackgrounds() async {
    final missing = _itemBackgrounds.entries
        .where(
          (e) =>
              e.value.isOffering &&
              !(e.value.hasImage && File(e.value.imagePath!).existsSync()),
        )
        .toList();
    if (missing.isEmpty) return;

    final restored = <int, SlideBackground>{};
    for (final entry in missing) {
      try {
        final path = await _offeringComposer.compose(entry.value.offering!);
        restored[entry.key] = entry.value.copyWith(imagePath: path);
      } catch (e, st) {
        await AppLogger.instance.error('헌금송 배경 복원 실패', e, st);
      }
    }
    if (!mounted || restored.isEmpty) return;
    setState(() => _itemBackgrounds.addAll(restored));
    await _sendCurrentSlide();
  }

  /// 'PPT · PDF 가져오기': PPT/PPTX 는 편집 페이지로([_importPptAsPages], 파일마다 결과 창),
  /// PDF 는 페이지별 이미지로 콘티에 넣는다.
  Future<void> _addPptImages() async {
    await FilePicker.skipEntitlementsChecks();
    final picked = await FilePicker.pickFiles(
      dialogTitle: '콘티에 추가할 PPT / PDF 파일 선택',
      type: FileType.custom,
      // PDF 는 LibreOffice 변환 없이 바로 페이지를 굽는다(ppt_tool.render 참고).
      allowedExtensions: ['ppt', 'pptx', 'pdf'],
      allowMultiple: true,
    );
    final paths = picked?.paths.whereType<String>().toList() ?? const [];
    if (paths.isEmpty || !mounted) return;
    bool isPdf(String path) => p.extension(path).toLowerCase() == '.pdf';
    final pdfs = paths.where(isPdf).toList();
    if (pdfs.isNotEmpty) await _insertPptImages(pdfs);
    for (final path in paths.where((path) => !isPdf(path))) {
      if (!mounted) return;
      await _importPptAsPages(path);
    }
  }

  /// [paths] 를 차례로 구워 고른 항목 뒤에 넣는다. LibreOffice 가 없어 못 구운 파일이
  /// 있으면 설치를 권하고, 설치되면 그 파일들만 다시 굽는다.
  Future<void> _insertPptImages(List<String> paths) async {
    final progress = ValueNotifier<String>('변환 중…');
    _showProgressDialog(progress);

    final items = <ImageStagingItem>[];
    String? errorMessage;
    // LibreOffice 가 없어 못 구운 파일. 뒤의 PDF 등은 그대로 계속 굽는다.
    final missing = <String>[];
    try {
      for (var i = 0; i < paths.length; i++) {
        progress.value = paths.length == 1
            ? '${p.basename(paths[i])} 변환 중…'
            : '${paths.length}개 중 ${i + 1}번째 변환 중…';
        try {
          items.add(await _pythonBridge.renderPptToImages(paths[i]));
        } on LibreOfficeMissingException {
          missing.add(paths[i]);
        }
      }
    } catch (error, stack) {
      await AppLogger.instance.error('PPT/PDF 이미지 변환 실패', error, stack);
      errorMessage = '가져오기 실패: $error';
    }

    progress.dispose();
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (items.isNotEmpty) {
      setState(() {
        var insertIndex = _indexAfterSelectedItem();
        for (final item in items) {
          final uid = _nextUid++;
          _insertNewItem(insertIndex++, uid, item);
          _showInPreview(uid);
        }
      });
    }

    if (errorMessage != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage)));
    }

    if (missing.isNotEmpty) {
      final installed = await _showLibreofficeDialog(
        reason:
            'PPT를 이미지로 바꾸려면 LibreOffice가 설치되어 있어야 합니다.\n'
            'PDF 파일은 LibreOffice 없이도 넣을 수 있습니다.',
      );
      if (installed && mounted) {
        await _insertPptImages(missing);
      }
    }
  }

  /// 'PPT 를 편집 페이지로 가져오기': `ppt_tool layout` → 결과 창(s6) → '콘티에 담기'면 슬라이드마다
  /// 편집 페이지를 구워 콘티 끝에 파일 이름 그룹으로 넣는다. [path] 는 LibreOffice 설치 뒤 다시 할 때.
  Future<void> _importPptAsPages([String? path]) async {
    if (path == null) {
      await FilePicker.skipEntitlementsChecks();
      final picked = await FilePicker.pickFiles(
        dialogTitle: '편집 페이지로 가져올 PPT 파일 선택',
        type: FileType.custom,
        allowedExtensions: ['pptx', 'ppt'],
      );
      path = picked?.paths.whereType<String>().firstOrNull;
    }
    if (path == null || !mounted) return;
    final name = p.basename(path);
    final work = await Directory.systemTemp.createTemp('ws_ppt_layout_');
    Future<void> dropWork() async {
      try {
        await work.delete(recursive: true);
      } catch (_) {}
    }

    final progress = ValueNotifier<String>("'$name' 을 읽는 중…");
    final fraction = ValueNotifier<double?>(null);
    // 취소하면 창을 닫고 ppt_tool 을 끊는다(자식 soffice·PowerPoint 변환까지). 끝나기를 기다린 뒤 작업 폴더를 지운다.
    var cancelled = false;
    final cancel = Completer<void>();
    _showProgressDialog(
      progress,
      fraction: fraction,
      onCancel: () {
        if (cancelled) return;
        cancelled = true;
        cancel.complete();
        Navigator.of(context, rootNavigator: true).pop();
      },
    );
    PptLayout? layout;
    var libreofficeMissing = false;
    try {
      layout = await _pythonBridge.layout(
        path,
        work.path,
        cancel: cancel.future,
        onProgress: (line) {
          if (pptLayoutProgressLabel(line) case final label?) {
            progress.value = "'$name' — $label";
            fraction.value = pptLayoutProgressFraction(line);
          }
        },
      );
    } on LibreOfficeMissingException {
      libreofficeMissing = true;
    } catch (e, st) {
      if (!cancelled) {
        await AppLogger.instance.error('[page] PPT 편집 페이지 가져오기 실패', e, st);
      }
    }
    progress.dispose();
    fraction.dispose();
    if (cancelled || !mounted) {
      await dropWork();
      return;
    }
    Navigator.of(context, rootNavigator: true).pop();

    if (layout == null) {
      await dropWork();
      if (libreofficeMissing) {
        final installed = await _showLibreofficeDialog(
          reason: 'PPT 를 편집 페이지로 가져오려면 PowerPoint 나 LibreOffice 가 있어야 합니다.',
        );
        if (installed && mounted) await _importPptAsPages(path);
      } else {
        _showSnack(
          'PPT 파일을 가져오지 못했습니다. 파일이 PowerPoint 에서 열리는지 확인해 주세요. '
          "자세한 까닭은 '로그 추출'에서 볼 수 있습니다.",
        );
      }
      return;
    }

    final group = pptImportGroupName(layout, _groupNames());
    final ok = await PptLayoutResultDialog.show(context, layout, group);
    if (ok != true || !mounted) {
      await dropWork();
      return;
    }

    final total = layout.editable.length;
    final making = ValueNotifier<String>('페이지를 만드는 중… (0 / $total)');
    final makingFraction = ValueNotifier<double?>(0);
    _showProgressDialog(making, fraction: makingFraction);
    final made =
        <({String name, SlideBackground background, List<String> pngs})>[];
    var failed = 0;
    var lost = (images: 0, backgrounds: 0);
    final copied = <String, String>{};
    try {
      // 이 PC 에 깔린 글꼴(앱 목록 밖)은 시스템 파일을 읽어 그 이름으로 올린다 — 편집 창·굽기가 그 글꼴로 그린다.
      for (final font in layout.fontsInstalled) {
        if (!await FontLibrary.loadSystemFont(
          font.family,
          font.path,
          index: font.index,
        )) {
          await AppLogger.instance.info(
            '[page] 이 PC 글꼴을 올리지 못했습니다: ${font.family} (${font.path})',
          );
        }
      }
      // 작업 폴더는 지우므로 그림·배경을 page_images/ 로 옮겨 두고 그 경로로 저장한다.
      const library = BackgroundImageLibrary.pages();
      for (final file in pptLayoutFiles(layout)) {
        try {
          copied[file] = await library.register(file);
        } catch (e, st) {
          await AppLogger.instance.error('[page] 가져온 그림 복사 실패', e, st);
        }
      }
      lost = pptLayoutLost(layout, copied);
      for (final page in pptLayoutPages(layout, copied)) {
        making.value = '페이지를 만드는 중… (${made.length + failed + 1} / $total)';
        makingFraction.value = (made.length + failed) / total;
        try {
          made.add((
            name: page.name,
            background: page.background,
            pngs: await _composeFreePage(page.background),
          ));
        } catch (e, st) {
          failed++;
          await AppLogger.instance.error('[page] 가져온 페이지 굽기 실패', e, st);
        }
      }
    } finally {
      await dropWork();
      making.dispose();
      makingFraction.dispose();
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    final problems = pptImportProblems(
      pagesFailed: failed,
      imagesLost: lost.images,
      backgroundsLost: lost.backgrounds,
    );
    if (problems != null) {
      await AppLogger.instance.info('[page] PPT 가져오기 ($name): $problems');
    }
    if (!mounted || made.isEmpty) {
      // 담을 페이지가 없으면 옮겨 둔 사본도 쓸 데가 없다.
      for (final copy in copied.values) {
        try {
          await File(copy).delete();
        } catch (_) {}
      }
      if (mounted) _showSnack('페이지를 만들지 못했습니다. 다시 시도해 주세요.');
      return;
    }

    final uids = <int>{};
    // 그룹 이름은 결과 창을 보는 사이 생긴 그룹과도 겹치지 않게 다시 정한다.
    final finalGroup = pptImportGroupName(layout, _groupNames());
    _trackedEdit(
      "'$finalGroup' 그룹으로 편집 페이지 ${made.length}장을 담았습니다.",
      'PPT 가져오기를 되돌렸습니다.',
      () {
        for (final page in made) {
          final uid = _nextUid++;
          uids.add(uid);
          _stagingItems.add((
            uid: uid,
            item: ImageStagingItem(
              sourceName: page.name,
              imagePaths: page.pngs,
            ),
          ));
          _itemGroups[uid] = finalGroup;
          _itemBackgrounds[uid] = page.background;
        }
        // 슬라이드 사이에 자동 여백(빈 장)을 끼우지 않는다 — 원본 PPT 장 수 그대로.
        // 마지막 장은 두어 뒤에 담는 곡 앞에 평소처럼 여백이 붙게 한다.
        _noSpacerUids.addAll(uids.take(uids.length - 1));
        _showInPreview(uids.first);
      },
      flash: uids,
    );
    if (problems != null) _showSnack("'$finalGroup' — $problems");
  }

  /// PPT 항목의 원본 파일을 기본 프로그램(PowerPoint 등)으로 열고, 저장되면 다시 굽도록 지켜본다.
  Future<void> _openImageSource(int uid) async {
    final path = _imageSourcePath(uid);
    if (path == null) return;
    String? failure;
    try {
      if (Platform.isWindows) {
        // explorer 는 경로의 쉼표를 구분자로 읽어 엉뚱한 폴더를 연다 → 네이티브 ShellExecuteW.
        final opened = await _presentationChannel.invokeMethod<bool>(
          'openFile',
          {'path': path},
        );
        if (opened != true) failure = '연결된 프로그램이 없습니다';
      } else {
        final result = await Process.run(
          Platform.isMacOS ? 'open' : 'xdg-open',
          [path],
        );
        if (result.exitCode != 0) {
          final stderr = '${result.stderr}'.trim();
          failure = stderr.isEmpty ? '종료 코드 ${result.exitCode}' : stderr;
        }
      }
      if (failure != null) {
        await AppLogger.instance.error('원본 파일 열기 실패: $path', failure);
      }
    } catch (error, stack) {
      await AppLogger.instance.error('원본 파일 열기 실패: $path', error, stack);
      failure = '$error';
    }
    if (failure != null) {
      _showSnack('원본 파일을 열지 못했습니다. 이 파일을 열 프로그램이 있는지 확인해 주세요. ($failure)');
      return;
    }
    await _sourceWatcher.watch(path);
    _showSnack('${p.basename(path)} 을(를) 열었습니다. 고친 뒤 저장하면 자동으로 다시 불러옵니다.');
  }

  /// 원본 파일 경로. 항목에 원본이 없거나 파일이 사라졌으면 알리고 null.
  String? _imageSourcePath(int uid) {
    final item = _stagingItems.where((e) => e.uid == uid).firstOrNull?.item;
    if (item is! ImageStagingItem) return null;
    final path = item.sourcePath;
    if (path == null) {
      _showSnack('원본 파일 정보가 없는 항목입니다. 파일을 다시 추가해 주세요.');
      return null;
    }
    if (!File(path).existsSync()) {
      _showSnack('원본 파일을 찾을 수 없습니다: $path');
      return null;
    }
    return path;
  }

  /// 콘티에 더는 없는 원본은 지켜보지 않는다. 남겨 두면 나중에 같은 파일을 쓰는 다른
  /// 콘티를 불러왔을 때, 그 파일을 저장하는 것만으로 항목이 멋대로 다시 구워진다.
  void _pruneSourceWatches() {
    final used = {
      for (final e in _stagingItems)
        if (e.item case ImageStagingItem(:final sourcePath?)) sourcePath,
    };
    for (final path in _sourceWatcher.watchedPaths.toList()) {
      if (!used.contains(path)) _sourceWatcher.unwatch(path);
    }
  }

  /// [path] 를 원본으로 하는 모든 PPT 항목을 다시 굽는다.
  /// [automatic] 은 저장 감지로 불린 경우 — 진행 창 없이 안내만 띄운다.
  Future<void> _reloadImageSource(
    String path, {
    required bool automatic,
  }) async {
    bool usesPath(({int uid, StagingItem item}) e) =>
        e.item is ImageStagingItem &&
        (e.item as ImageStagingItem).sourcePath == path;
    if (!_stagingItems.any(usesPath)) {
      _sourceWatcher.unwatch(path);
      return;
    }
    final name = p.basename(path);
    if (!_reloadingSources.add(path)) {
      // 굽는 중에 또 저장됐거나 버튼을 눌렀다. 끝나면 한 번 더 굽는다.
      _reloadAgainSources.add(path);
      if (!automatic) {
        _showSnack('$name 을(를) 이미 다시 불러오는 중입니다. 끝나면 한 번 더 불러옵니다.');
      }
      return;
    }

    final progress = automatic
        ? null
        : ValueNotifier<String>('$name 다시 불러오는 중…');
    if (progress != null) {
      _showProgressDialog(progress);
    } else {
      _showSnack('$name 이(가) 바뀌어 다시 불러오는 중…', replace: false);
    }

    ImageStagingItem? rendered;
    String? errorMessage;
    try {
      rendered = await _pythonBridge.renderPptToImages(path);
    } on LibreOfficeMissingException catch (error) {
      errorMessage = error.toString();
    } catch (error, stack) {
      await AppLogger.instance.error('원본 다시 불러오기 실패', error, stack);
      errorMessage = '다시 불러오기 실패: $error';
    } finally {
      _reloadingSources.remove(path);
    }

    if (progress != null) {
      progress.dispose();
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (!mounted) return;
    if (rendered == null) {
      _showSnack(errorMessage ?? '다시 불러오기 실패');
    } else {
      await _applyReloadedSource(path, rendered, automatic: automatic);
    }
    if (_reloadAgainSources.remove(path)) {
      await _reloadImageSource(path, automatic: true);
    }
  }

  /// 다시 구운 [rendered] 로 [path] 를 원본으로 하는 항목을 모두 바꾼다.
  ///
  /// 항목 uid 는 그대로라 배경·헌금송·여백 설정은 남는다. 보고 있던 슬라이드는 번호가 아니라
  /// (항목, 페이지) 로 다시 찾는다 — 앞 항목의 장 수가 바뀌어도 관객 화면이 멋대로 넘어가지 않게.
  /// 장 수가 그대로면 지운 페이지·메모를 그대로 두고, 바뀌었으면 페이지 대응을 알 수 없으므로
  /// 지운 페이지 표시는 풀고(안내한다) 범위 밖 메모만 버린다. 자동 여백의 메모는 여백을 따라간다.
  Future<void> _applyReloadedSource(
    String path,
    ImageStagingItem rendered, {
    required bool automatic,
  }) async {
    final newCount = rendered.imagePaths.length;
    final slides = _allSlides;
    final current = slides.isEmpty
        ? null
        : slides[_currentSlideIndex.clamp(0, slides.length - 1)];
    var restoredPages = false;

    setState(() {
      for (var i = 0; i < _stagingItems.length; i++) {
        final entry = _stagingItems[i];
        final item = entry.item;
        if (item is! ImageStagingItem || item.sourcePath != path) continue;
        _stagingItems[i] = (uid: entry.uid, item: rendered);
        if (remapReloadedPages(
          uid: entry.uid,
          oldCount: item.imagePaths.length,
          newCount: newCount,
          deletedKeys: _deletedSlideKeys,
          notes: _slideNotes,
        )) {
          restoredPages = true;
        }
      }

      if (current != null) {
        _currentSlideIndex = _findSlideAfterReload(
          current,
          newCount,
          reloaded: _stagingItems.any(
            (e) =>
                e.uid == current.stagingUid &&
                e.item is ImageStagingItem &&
                (e.item as ImageStagingItem).sourcePath == path,
          ),
        );
      }
      _clampCurrentSlideIndex();
    });
    await _sendCurrentSlide();
    _showSnack(
      restoredPages
          ? '${p.basename(path)} 을(를) 다시 불러왔습니다 ($newCount장). 장 수가 바뀌어 지웠던 페이지가 다시 보입니다.'
          : '${p.basename(path)} 을(를) 다시 불러왔습니다 ($newCount장).',
      replace: !automatic,
    );
  }

  /// 다시 불러오기 전에 보던 슬라이드 [before] 가 지금 몇 번째인지.
  /// 다시 구운([reloaded]) 항목 안이었으면 같은 페이지(줄었으면 마지막 페이지), 여백이었으면 여백으로 간다.
  int _findSlideAfterReload(
    _SlideInfo before,
    int newCount, {
    required bool reloaded,
  }) {
    final slides = _allSlides;
    final page = !reloaded || before.isAutoSpacer
        ? before.pageIndexInItem
        : before.pageIndexInItem.clamp(0, newCount - 1);
    int? sameItem;
    for (var i = 0; i < slides.length; i++) {
      final s = slides[i];
      if (s.stagingUid != before.stagingUid) continue;
      if (before.isAutoSpacer) {
        if (s.isAutoSpacer) return i;
        continue;
      }
      if (!s.isAutoSpacer && s.pageIndexInItem == page) return i;
      // 그 페이지를 지워 둔 경우 항목 안에서 가장 가까운 앞 페이지.
      if (!s.isAutoSpacer && s.pageIndexInItem < page) sameItem = i;
    }
    return sameItem ?? _currentSlideIndex;
  }

  /// [replace] 가 true 면 떠 있는 안내를 바로 닫고 띄운다. 저장 감지처럼 사용자가 누르지 않은
  /// 안내는 false 로 — 떠 있던 오류 안내를 읽기도 전에 지우면 안 된다.
  void _showSnack(String message, {bool replace = true}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (replace) messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  /// 닫기는 호출한 쪽에서 `Navigator.of(context, rootNavigator: true).pop()`.
  /// [fraction](0~1, null = 아직 모름)을 주면 동그라미 대신 진행 막대와 퍼센트를 보인다.
  void _showProgressDialog(
    ValueNotifier<String> progress, {
    ValueNotifier<double?>? fraction,
    VoidCallback? onCancel,
  }) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (fraction == null) ...[
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      const SizedBox(width: 16),
                    ],
                    Expanded(
                      child: ValueListenableBuilder<String>(
                        valueListenable: progress,
                        builder: (_, text, _) => Text(text),
                      ),
                    ),
                  ],
                ),
                if (fraction != null) ...[
                  const SizedBox(height: 16),
                  ValueListenableBuilder<double?>(
                    valueListenable: fraction,
                    builder: (_, value, _) => Row(
                      children: [
                        Expanded(child: LinearProgressIndicator(value: value)),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 44,
                          child: Text(
                            value == null ? '' : '${(value * 100).floor()}%',
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              if (onCancel != null)
                TextButton(onPressed: onCancel, child: const Text('취소')),
            ],
          ),
        ),
      ),
    );
  }

  // ── 악보 가사 추출 ──────────────────────────────────────────────────

  /// 악보 파일(이미지·PDF)을 골라 오선 아래 가사만 읽어 오고, 그대로 새 곡으로 만든다.
  /// [fromClipboard] 면 파일 대신 클립보드의 그림을 읽는다.
  Future<void> _importSheetMusic({bool fromClipboard = false}) async {
    // null = 클립보드
    final List<String?> paths;
    if (fromClipboard) {
      paths = const [null];
    } else {
      await FilePicker.skipEntitlementsChecks();
      final picked = await FilePicker.pickFiles(
        dialogTitle: '가사를 추출할 악보 파일 선택 (이미지 · PDF)',
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'bmp', 'tif', 'tiff', 'pdf'],
        allowMultiple: true,
      );
      paths = picked?.paths.whereType<String>().toList() ?? const [];
    }
    if (paths.isEmpty || !mounted) return;

    final progress = ValueNotifier<String>('가사 읽는 중…');
    // 취소하면 창만 닫고 결과를 버린다(돌고 있는 ppt_tool 은 끝까지 돌다 끝난다).
    var cancelled = false;
    _showProgressDialog(
      progress,
      onCancel: () {
        // 닫히는 동안 한 번 더 누르면 두 번째 pop 이 메인 화면을 닫는다.
        if (cancelled) return;
        cancelled = true;
        Navigator.of(context, rootNavigator: true).pop();
      },
    );

    final texts = <String>[];
    String? errorMessage;
    var tesseractMissing = false;
    try {
      for (var i = 0; i < paths.length && !cancelled; i++) {
        progress.value = paths.length == 1
            ? '${p.basename(paths[i] ?? '클립보드')} 읽는 중…'
            : '${paths.length}개 중 ${i + 1}번째 읽는 중…';
        final result = await _pythonBridge.extractSheetLyrics(paths[i]);
        if (result.lyrics.trim().isNotEmpty) {
          texts.add(result.lyrics.trim());
        }
      }
    } on TesseractMissingException {
      tesseractMissing = true;
    } on ClipboardEmptyException catch (error) {
      errorMessage = error.toString();
    } catch (error, stack) {
      await AppLogger.instance.error('악보 가사 추출 실패', error, stack);
      errorMessage = '가사 추출 실패: $error';
    }

    progress.dispose();
    if (cancelled || !mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (tesseractMissing) {
      await _showTesseractDialog();
      return;
    }
    if (errorMessage != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage)));
      return;
    }
    if (texts.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('악보에서 가사를 찾지 못했습니다.')));
      return;
    }

    final title = paths.first == null
        ? '붙여넣은 악보'
        : p.basenameWithoutExtension(paths.first!);
    // 악보 여러 장이면 장마다 빈 줄로 나눠 붙인다 (빈 줄 = 페이지 구분).
    final edited = await showDialog<String>(
      context: context,
      builder: (context) =>
          _SheetLyricsDialog(title: title, lyrics: texts.join('\n\n')),
    );
    if (edited == null || !mounted) return;

    await _openSongEditor(
      PraiseSong(
        id: null,
        fileName: title,
        title: title,
        lyrics: edited,
        englishLyrics: '',
      ),
    );
  }

  Future<void> _showTesseractDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tesseract OCR이 필요합니다'),
        content: const Text(
          '악보에서 가사를 읽으려면 글자 인식기(Tesseract)가 설치되어 있어야 합니다.\n\n'
          'macOS: 터미널에서 brew install tesseract tesseract-lang\n'
          'Windows: 설치 프로그램에서 한국어(Korean) 언어 데이터를 함께 선택하세요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('닫기'),
          ),
          FilledButton.icon(
            onPressed: () {
              _openUrl('https://github.com/tesseract-ocr/tesseract');
              Navigator.of(context).pop();
            },
            icon: const Icon(Icons.download_rounded),
            label: const Text('설치 안내 열기'),
          ),
        ],
      ),
    );
  }

  /// 줄 ⋯ 메뉴의 제거(확인 없음). 곡 줄이면 [uids] = 조각 전부. ⌘/Ctrl+Z 로 돌아온다.
  void _removeFromStaging(Set<int> uids) =>
      _trackedEdit('항목을 제거했습니다.', '항목 제거를 되돌렸습니다.', () => _dropItems(uids));

  /// 콘티 항목을 표시·배경까지 지운다(X·Delete·그룹 삭제 공통). setState 안에서 부른다.
  /// 미리보기 항목을 지우면 그 자리의 다음 항목(없으면 앞 항목)으로 옮긴다.
  void _dropItems(Set<int> uids) {
    final at = _stagingItems.indexWhere((e) => e.uid == _previewStagingUid);
    bool stays(({int uid, StagingItem item}) e) => !uids.contains(e.uid);
    final next =
        _stagingItems.skip(at + 1).where(stays).firstOrNull ??
        _stagingItems.where(stays).lastOrNull;
    _removeStagingWhere((e) => uids.contains(e.uid));
    for (final uid in uids) {
      _deletedSlideKeys.removeWhere((k) => k.startsWith('$uid:'));
      _itemBackgrounds.remove(uid);
    }
    if (uids.contains(_previewStagingUid)) {
      _previewStagingUid = next?.uid;
    }
  }

  // ── PPT 찬양 가져오기 ────────────────────────────────────────────────

  Future<void> _pickAndImportFolder() async {
    await FilePicker.skipEntitlementsChecks();
    final folder = await FilePicker.getDirectoryPath(
      dialogTitle: '찬양 PPT 폴더 선택',
    );
    if (folder == null) return;
    if (!mounted) return;

    // 이 폴더 PPT 의 한글이 아닌 줄을 어느 언어로 저장할지.
    final language = await showDialog<String>(
      context: context,
      builder: (context) => _TextPromptDialog(
        title: '이 폴더의 보조 언어',
        label: '언어',
        hintText: '예: 영어, 일본어, 중국어',
        initialValue: PraiseRepository.defaultSubLanguage,
      ),
    );
    if (language == null) return;
    final subLanguage = language.trim().isEmpty
        ? PraiseRepository.defaultSubLanguage
        : language.trim();

    final libreofficeMissing = await _importFolder(folder, subLanguage);
    // 설치되면 같은 폴더를 다시 가져온다. 이미 들어간 곡(.pptx)은 중복으로 건너뛰고 .ppt 만 새로 들어간다.
    if (libreofficeMissing && mounted && await _showLibreofficeDialog()) {
      if (mounted) await _importFolder(folder, subLanguage);
    }
  }

  /// 폴더를 가져와 저장한다. LibreOffice 가 없어 .ppt 를 건너뛰었으면 true.
  Future<bool> _importFolder(String folder, String subLanguage) async {
    var libreofficeMissing = false;
    setState(() {
      _selectedFolder = folder;
      _isImporting = true;
      _importTotalCount = 0;
      _importSavedCount = 0;
      _importStatusText = '폴더를 분석하는 중입니다.';
    });

    try {
      final result = await _pythonBridge.importFolder(folder);
      libreofficeMissing = result.libreofficeMissing;
      if (!mounted) return false;
      setState(() {
        _importTotalCount = result.importedCount;
        _importSavedCount = 0;
        _importStatusText = result.importedCount == 0
            ? '저장할 찬양이 없습니다.'
            : '가져온 찬양을 저장하는 중입니다.';
      });
      // 영어가 아닌 언어는 곡을 새로 만들지 않고 제목에 가사만 붙인다.
      // 같은 곡의 한글 가사가 파일마다 조금씩 달라 중복 곡이 생기는 걸 막는다.
      if (subLanguage != PraiseRepository.defaultSubLanguage) {
        await _repository.saveTranslations(subLanguage, {
          for (final song in result.songs)
            if (song.englishLyrics.trim().isNotEmpty)
              song.title: song.englishLyrics,
        });
        await _loadSubLanguages();
        final saved = await _repository.countTranslations(subLanguage);
        if (!mounted) return libreofficeMissing;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.songs.isEmpty
                  ? '가져올 PPT/PPTX 파일을 찾지 못했습니다.'
                  : '$subLanguage 가사 $saved곡을 제목 기준으로 저장했습니다.',
            ),
          ),
        );
        return libreofficeMissing;
      }
      var insertedCount = 0;
      var duplicateCount = 0;
      var updatedCount = 0;
      if (result.songs.isNotEmpty) {
        final saveResult = await _repository.addNewSongs(
          result.songs,
          onProgress: (savedCount, skippedCount) async {
            if (!mounted) return;
            insertedCount = savedCount;
            duplicateCount = skippedCount;
            setState(() {
              _importSavedCount = savedCount;
              _importStatusText = skippedCount == 0
                  ? '찬양을 저장하는 중입니다.'
                  : '찬양 저장 중입니다. 중복 $skippedCount개 건너뜀';
            });
            await Future<void>.delayed(Duration.zero);
          },
        );
        insertedCount = saveResult.insertedCount;
        duplicateCount = saveResult.skippedCount;
        updatedCount = saveResult.updatedCount;
      }
      await _loadSongs();
      if (!mounted) return libreofficeMissing;
      final message = switch ((
        insertedCount,
        duplicateCount,
        result.failedCount,
      )) {
        (0, 0, 0) => '가져올 PPT/PPTX 파일을 찾지 못했습니다.',
        (0, > 0, 0) => '이미 저장된 찬양 $duplicateCount개를 건너뛰었습니다.',
        (> 0, 0, 0) => '$insertedCount개의 찬양을 추가했습니다.',
        (> 0, > 0, 0) => '$insertedCount개 추가, 중복 $duplicateCount개 건너뜀',
        (0, 0, > 0) =>
          '처리한 ${result.processedCount}개 중 저장된 파일이 없습니다. '
              '첫 오류: ${result.failures.first.fileName}',
        _ =>
          '$insertedCount개 추가, 중복 $duplicateCount개, 실패 ${result.failedCount}개 '
              '(총 ${result.processedCount}개 검사)',
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            updatedCount == 0 ? message : '$message (가사 나누기 고침 $updatedCount개)',
          ),
        ),
      );
    } catch (error, stack) {
      await AppLogger.instance.error('찬양 폴더 가져오기 실패', error, stack);
      if (!mounted) return libreofficeMissing;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('가져오기 실패: $error')));
    } finally {
      if (mounted) {
        setState(() {
          _isImporting = false;
          _importStatusText = null;
        });
      }
    }
    return libreofficeMissing;
  }

  // ── 성경 JSON 가져오기 ───────────────────────────────────────────────

  Future<void> _loadBibleCount() async {
    final count = await _bibleRepository.countVerses();
    final versions = await _bibleRepository.getVersions();
    final counts = await _bookCounts(versions);
    if (!mounted) return;
    setState(() {
      _bibleVerseCount = count;
      _bibleVersions = versions;
      _bibleBookCounts = counts;
    });
  }

  Future<Map<String, int>> _bookCounts(List<String> versions) async => {
    for (final v in versions)
      v: (await _bibleRepository.getBookNamesForVersion(v)).length,
  };

  Future<void> _loadSubLanguages() async {
    final languages = await _repository.getSubLanguages();
    if (!mounted) return;
    setState(() => _subLanguages = languages);
  }

  // ── 곡 모음 내보내기/가져오기 (다른 PC 와 합치기) ─────────────────────

  Future<void> _exportSongBundle() async {
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    await FilePicker.skipEntitlementsChecks();
    var path = await FilePicker.saveFile(
      dialogTitle: '곡 모음 내보내기',
      fileName: '곡모음_$stamp.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (path == null) return;
    if (p.extension(path).toLowerCase() != '.json') {
      path = p.setExtension(path, '.json');
    }
    try {
      final bundle = await _repository.exportSongBundle();
      await File(path).writeAsString(jsonEncode(bundle));
      if (!mounted) return;
      final count = (bundle['songs'] as List).length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('곡 $count개를 내보냈습니다: ${p.basename(path)}')),
      );
    } catch (error, stack) {
      await AppLogger.instance.error('곡 모음 내보내기 실패', error, stack);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('내보내기 실패: $error')));
    }
  }

  /// 다른 PC 에서 내보낸 곡 모음을 합친다. 같은 제목의 곡은 새로 넣지 않는다.
  Future<void> _importSongBundle() async {
    await FilePicker.skipEntitlementsChecks();
    final picked = await FilePicker.pickFiles(
      dialogTitle: '곡 모음 가져오기 (.json)',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      final bundle = jsonDecode(await File(path).readAsString());
      if (bundle is! Map<String, Object?>) {
        throw const FormatException('곡 모음 파일이 아닙니다.');
      }
      final result = await _repository.importSongBundle(bundle);
      await _loadSongs();
      await _loadSubLanguages();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '곡 ${result.addedCount}개 추가 · 같은 제목 ${result.skippedCount}개 건너뜀'
            '${result.subLyricsAddedCount > 0 ? ' · 번역 가사 ${result.subLyricsAddedCount}개 채움' : ''}',
          ),
        ),
      );
    } catch (error, stack) {
      await AppLogger.instance.error('곡 모음 가져오기 실패', error, stack);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is FormatException
                ? '곡 모음 파일이 아닙니다. "곡 모음 내보내기"로 만든 .json 을 골라 주세요.'
                : '가져오기 실패: $error',
          ),
        ),
      );
    }
  }

  Future<void> _pickAndImportBible() async {
    await FilePicker.skipEntitlementsChecks();
    final result = await FilePicker.pickFiles(
      dialogTitle: '성경 JSON 파일 선택',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;
    final defaultVersion = _versionNameFromPath(path);
    final version = await _askBibleVersionName(defaultVersion);
    if (version == null) return;

    setState(() => _isBibleImporting = true);
    try {
      final content = await File(path).readAsString();
      final count = await _bibleRepository.importFromJson(
        content,
        version: version,
      );
      final totalCount = await _bibleRepository.countVerses();
      if (!mounted) return;
      final versions = await _bibleRepository.getVersions();
      final counts = await _bookCounts(versions);
      if (!mounted) return;
      setState(() {
        _bibleVerseCount = totalCount;
        _bibleVersions = versions;
        _bibleBookCounts = counts;
        _bibleDataRevision += 1;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$version 성경 $count절을 저장했습니다.')));
    } catch (e, stack) {
      await AppLogger.instance.error('성경 불러오기 실패', e, stack);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('성경 불러오기 실패: $e')));
    } finally {
      if (mounted) setState(() => _isBibleImporting = false);
    }
  }

  String _versionNameFromPath(String path) {
    final fileName = File(path).uri.pathSegments.last;
    final dotIndex = fileName.lastIndexOf('.');
    return dotIndex <= 0 ? fileName : fileName.substring(0, dotIndex);
  }

  Future<String?> _askBibleVersionName(String initialValue) async {
    final version = await showDialog<String>(
      context: context,
      builder: (context) => _TextPromptDialog(
        title: '성경 버전 이름',
        label: '버전',
        hintText: '예: 개역개정, 새번역, KRV',
        initialValue: initialValue,
      ),
    );
    if (version == null || version.trim().isEmpty) return null;
    return version.trim();
  }

  // ── PPTX 내보내기 ────────────────────────────────────────────────────

  Future<void> _exportPresentation() async {
    if (_stagingItems.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('먼저 찬양이나 성경 본문을 선택해 주세요.')));
      return;
    }

    final outputPath = await _pickPptxOutputPath();
    if (outputPath == null) return;
    final normalizedOutputPath = _withPptxExtension(outputPath);

    setState(() => _isExporting = true);

    try {
      final effective = _effectiveStagingItems;
      final live = _liveFormats(effective);
      final savedPath = await _pythonBridge.exportPresentation(
        outputPath: normalizedOutputPath,
        stagingItems: effective
            .map(
              (e) => (
                item: e.item,
                background: effectiveBackground(
                  e.uid,
                  _itemBackgrounds,
                  _itemGroups,
                  _groupStyles,
                ),
                noSpacer: _noSpacerUids.contains(e.uid),
              ),
            )
            .toList(),
        pageFormats: [for (final e in effective) live[e.uid]],
        style: _style,
        bibleVersions: _bibleVersions,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('PPTX 저장 완료: $savedPath')));
    } catch (error, stack) {
      await AppLogger.instance.error('PPTX 내보내기 실패', error, stack);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('PPTX 저장 실패: $error')));
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  /// 저장·내보내기용 페이지 서식: 지금 있는 페이지 글에 걸린 것만 남긴다(글이 바뀌어 안 쓰는 키는 버린다).
  Map<int, PageFormat> _liveFormats(List<({int uid, StagingItem item})> items) {
    final result = <int, PageFormat>{};
    for (final e in items) {
      final f = _itemFormats[e.uid]?.pruneTo(livePageKeys(e.item));
      if (f != null && !f.isEmpty) result[e.uid] = f;
    }
    return result;
  }

  String _withPptxExtension(String outputPath) {
    if (p.extension(outputPath).toLowerCase() == '.pptx') {
      return outputPath;
    }
    return p.setExtension(outputPath, '.pptx');
  }

  Future<String?> _pickPptxOutputPath() async {
    if (Platform.isMacOS) {
      try {
        return await _savePanelChannel.invokeMethod<String>(
          'showPptxSavePanel',
          const {'title': '저장할 PPTX 파일 선택', 'fileName': 'worship_slides.pptx'},
        );
      } on MissingPluginException {
        // Fall through to file_picker for non-standard runners.
      }
    }

    await FilePicker.skipEntitlementsChecks();
    return FilePicker.saveFile(
      dialogTitle: '저장할 PPTX 파일 선택',
      fileName: 'worship_slides.pptx',
      type: FileType.custom,
      allowedExtensions: ['pptx'],
    );
  }

  // ── 예배 콘티 저장/불러오기 ──────────────────────────────────────────

  Future<void> _saveConti() async {
    if (_effectiveStagingItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('저장할 항목이 없습니다. 찬양이나 성경 본문을 먼저 선택해 주세요.')),
      );
      return;
    }

    try {
      final linked = _linkedConti;
      final saved = linked == null
          ? null
          : (await _contiRepository.contisByUid())[linked.uid];
      if (!mounted) return;

      final now = DateTime.now();
      final defaultName =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} 예배';
      final choice = await showDialog<({String name, bool overwrite})>(
        context: context,
        builder: (ctx) => SaveContiDialog(
          initialName: saved?.name ?? linked?.name ?? defaultName,
          saved: saved,
          savedDeleted: linked != null && saved == null,
          savedChanged: saved != null && saved.createdAt != linked!.createdAt,
          missingCount: _linkedMissing,
        ),
      );
      if (choice == null || !mounted) return;

      final id = await _contiRepository.saveConti(
        choice.name,
        _effectiveStagingItems,
        notes: _effectiveSlideNotes,
        backgrounds: savedBackgrounds(
          _stagingItems,
          _itemBackgrounds,
          _deletedSlideKeys,
        ),
        noSpacerUids: _noSpacerUids,
        itemGroups: _itemGroups,
        songParts: _songParts,
        groupStyles: _groupStyles,
        pageFormats: _liveFormats(_effectiveStagingItems),
        overwriteUid: choice.overwrite ? linked!.uid : null,
      );
      final uid = await _contiRepository.contiUid(id);
      final fresh = (await _contiRepository.contisByUid())[uid];
      if (!mounted) return;
      setState(() {
        _linkedConti = fresh;
        _linkedMissing = 0;
      });

      final message = choice.overwrite
          ? '"${choice.name}" 콘티를 덮어썼습니다.'
          : saved != null
          ? '"${choice.name}" 새 콘티로 저장했습니다. 저장본은 그대로입니다.'
          : '"${choice.name}" 콘티를 저장했습니다.';
      final emptyNote = _emptyGroups.isEmpty
          ? ''
          : ' 빈 그룹·빈 하위 그룹(${_emptyGroups.length}개)은 저장되지 않아요. 항목을 넣으면 저장돼요.';
      final messenger = ScaffoldMessenger.of(context);
      // 연달아 저장해도 10초짜리 스낵바가 줄 서지 않게. 올리는 중 표시는 그대로 둔다.
      if (!_isUploadingSaved) messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        _sync.status.value.enabled
            ? SnackBar(
                content: Text('$message$emptyNote'),
                duration: const Duration(seconds: 10),
                persist: false,
                action: SnackBarAction(
                  label: '클라우드에 올리기',
                  onPressed: () => _uploadSavedConti(uid),
                ),
              )
            : SnackBar(content: Text('$message$emptyNote')),
      );
    } catch (error, stack) {
      await AppLogger.instance.error('콘티 저장 실패', error, stack);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('콘티 저장 실패: $error')));
    }
  }

  // 다른 PC 로 옮길 콘티 파일(.wsconti). 이미지까지 한 파일에 담긴다.
  Future<void> _exportContiFile(WorshipConti conti) async {
    const ext = WorshipContiRepository.contiFileExtension;
    final fileName = '${conti.name}.$ext';
    String? outPath;
    if (Platform.isMacOS) {
      try {
        outPath = await _savePanelChannel.invokeMethod<String>(
          'showPptxSavePanel',
          {'title': '콘티 내보내기', 'fileName': fileName, 'extension': ext},
        );
      } on MissingPluginException {
        outPath = null;
      }
    } else {
      await FilePicker.skipEntitlementsChecks();
      outPath = await FilePicker.saveFile(
        dialogTitle: '콘티 내보내기',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [ext],
      );
    }
    if (outPath == null || !mounted) return;
    if (p.extension(outPath).toLowerCase() != '.$ext') {
      outPath = p.setExtension(outPath, '.$ext');
    }
    try {
      await _contiRepository.exportContiFile(conti.id, outPath);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('콘티 내보내기 완료: $outPath')));
    } catch (error, stack) {
      await AppLogger.instance.error('콘티 내보내기 실패', error, stack);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('콘티 내보내기 실패: $error')));
    }
  }

  /// 콘티 파일을 이 PC 의 콘티 목록에 넣는다. 성공하면 새 목록을 돌려준다.
  Future<List<WorshipConti>?> _importContiFile() async {
    await FilePicker.skipEntitlementsChecks();
    final picked = await FilePicker.pickFiles(
      dialogTitle: '가져올 콘티 파일 선택',
      type: FileType.custom,
      allowedExtensions: [WorshipContiRepository.contiFileExtension],
    );
    final path = picked?.paths.firstOrNull;
    if (path == null || !mounted) return null;
    try {
      await _contiRepository.importContiFile(path);
      return await _contiRepository.listContis();
    } catch (error, stack) {
      await AppLogger.instance.error('콘티 가져오기 실패', error, stack);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('콘티 가져오기 실패: $error')));
      }
      return null;
    }
  }

  /// 작업 중인 콘티를 [items] 로 통째로 바꾼다. 저장한 콘티는 건드리지 않는다.
  /// [linked] 가 없으면(새 콘티) 저장본과의 연결이 끊긴다.
  void _replaceConti(
    List<({int uid, StagingItem item})> items, {
    Set<int> noSpacerUids = const {},
    Map<int, String> itemGroups = const {},
    Map<int, int> songParts = const {},
    Map<String, GroupStyle> groupStyles = const {},
    Map<String, String> notes = const {},
    Map<int, SlideBackground> backgrounds = const {},
    Map<int, PageFormat> formats = const {},
    WorshipConti? linked,
    int missing = 0,
  }) {
    _scheduleObsSync();
    // 불러온 콘티의 원본은 '원본 열어 수정' 을 누르기 전까지 지켜보지 않는다.
    _sourceWatcher.unwatchAll();
    _clearInsertFlash();
    _moveUndo = null;
    _moveUndoSlideKey = null;
    setState(() {
      _stagingItems
        ..clear()
        ..addAll(items);
      _deletedSlideKeys.clear();
      _deleteUndo.clear();
      _noSpacerUids
        ..clear()
        ..addAll(noSpacerUids);
      _itemGroups
        ..clear()
        ..addAll(itemGroups);
      _songParts
        ..clear()
        ..addAll(songParts);
      _expandedSongs.clear();
      _expandedItems.clear();
      _markedPages.clear();
      _groupStyles = Map.of(groupStyles);
      _missingBgm = _missingMusicOf(_groupStyles);
      _emptyGroups.clear();
      _collapsedGroups.clear();
      _editingGroupKey = null;
      _mediaGroups.clear();
      _slideNotes
        ..clear()
        ..addAll(notes);
      _itemBackgrounds
        ..clear()
        ..addAll(backgrounds);
      _itemFormats
        ..clear()
        ..addAll(formats);
      _nextUid += items.length;
      _previewStagingUid = items.isEmpty ? null : items.first.uid;
      _currentSlideIndex = 0;
      _linkedConti = linked;
      _linkedMissing = missing;
    });
  }

  // ── 콘티 폴더 트리 ────────────────────────────────────────────────────
  //
  // 데이터는 평면 목록 + _itemGroups 그대로다(순수 함수는 domain/conti_tree.dart). 그룹의 항목은 목록에서
  // 이어져야 하므로 끌어 넣기·빼기·그룹째 옮기기는 모두 실제로 재배치한다. 옮기기·그룹 연산은
  // ⌘/Ctrl+Z 스택(_moveUndo)에 올린다.

  ContiLayout _contiLayout() => ContiLayout(
    [for (final e in _stagingItems) e.uid],
    Map.of(_itemGroups),
    Set.of(_noSpacerUids),
    Map.of(_songParts),
  );

  /// [uid] 가 조각으로 든 곡 묶음. 아니면 null.
  ContiSongRun? _songOf(int? uid) =>
      _contiLayout().songs.where((song) => song.uids.contains(uid)).firstOrNull;

  /// 없어진 묶음의 펼침 표시를 버린다(번호가 다시 쓰일 때 저절로 펼쳐지지 않게).
  void _pruneExpandedSongs() =>
      _expandedSongs.retainWhere(_songParts.containsValue);

  /// 화면에서 세는 개수: 조각이 모두 든 곡 묶음은 1개. [uids] 가 없으면 콘티 전체.
  int _unitCount([Set<int>? uids]) {
    final all = uids ?? {for (final e in _stagingItems) e.uid};
    return _contiLayout().songs
        .where((song) => all.containsAll(song.uids))
        .fold(all.length, (n, song) => n - song.uids.length + 1);
  }

  List<ContiRow> _contiRows() => contiRows(
    [for (final e in _stagingItems) e.uid],
    _itemGroups,
    collapsed: _collapsedGroups,
    emptyGroups: _emptyGroups,
    songParts: _songParts,
    expandedSongs: _expandedSongs,
  );

  /// 줄을 누르면 고르는 항목: 곡 줄 = 조각 전부, 그 밖에는 그 항목.
  static List<int> _rowUids(ContiItemRow row) =>
      row is ContiSongRow ? row.song!.uids : [row.uid];

  /// 고르기에서 줄을 가리키는 값. 펼친 곡 줄은 첫 조각과 uid 가 같아 음수로 가른다.
  static int _rowId(ContiItemRow row) =>
      row is ContiSongRow ? -2 - row.uid : row.uid;

  /// 고른 항목(보이는 것만). 다중 선택이 미리보기 항목을 잃었으면(다른 경로로 미리보기가 바뀜) 미리보기 하나다.
  /// 접힌 곡 묶음은 조각 하나만 골라져 있어도 전부 고른 것이다.
  /// 페이지를 골라 둔 동안에는 비어 있다(항목 고르기와 섞지 않는다).
  Set<int> get _selectedUids {
    if (_selectedPages.isNotEmpty) return const {};
    final base = _stagingSelected.contains(_previewStagingUid)
        ? _stagingSelected
        : {?_previewStagingUid};
    return {
      for (final r in _contiRows())
        if (r is ContiSongRow ? !r.expanded : r is ContiItemRow)
          if (_rowUids(r as ContiItemRow) case final uids
              when uids.any(base.contains))
            ...uids,
    };
  }

  /// 항목 uid → 보이는 페이지의 슬라이드 번호(지운 페이지·자동 여백 제외).
  static Map<int, List<int>> _pagesByItem(List<_SlideInfo> slides) {
    final out = <int, List<int>>{};
    for (final (i, s) in slides.indexed) {
      if (!s.isAutoSpacer) (out[s.stagingUid] ??= []).add(i);
    }
    return out;
  }

  /// 콘티 목록에 그릴 줄: [rows] 의 줄마다 하나 + 펼친 항목(또는 펼친 묶음의 조각)이면 그 페이지들.
  /// 쪽 번호는 항목 안에서, 묶음이면 곡 전체에서 센다.
  List<_ContiLine> _contiLines(
    List<ContiRow> rows,
    Map<int, List<int>> pages,
  ) => [
    for (final (i, row) in rows.indexed) ...[
      (row: i, slide: null, page: 0),
      if (row is ContiItemRow && row is! ContiSongRow)
        if (pages[row.uid] case final own?
            when own.length > 1 &&
                (row.song != null || _expandedItems.contains(row.uid)))
          for (final (k, slide) in own.indexed)
            (
              row: i,
              slide: slide,
              page:
                  k +
                  1 +
                  [
                    for (final u
                        in row.song?.uids.takeWhile((u) => u != row.uid) ??
                            const <int>[])
                      pages[u]?.length ?? 0,
                  ].fold(0, (a, b) => a + b),
            ),
    ],
  ];

  /// 콘티 목록에 펼쳐져 보이는 페이지들(목록 순서의 슬라이드 번호).
  List<int> _visiblePages(List<_SlideInfo> slides) => [
    for (final line in _contiLines(_contiRows(), _pagesByItem(slides)))
      ?line.slide,
  ];

  /// 고른 페이지(슬라이드 번호). 안 보이게 됐거나 미리보기가 다른 항목으로 갔으면 비어 있다.
  Set<int> get _selectedPages {
    if (_markedPages.isEmpty) return const {};
    final slides = _allSlides;
    final marked = {
      for (final i in _visiblePages(slides))
        if (_markedPages.contains(_slideInfoKey(slides[i]))) i,
    };
    return marked.any((i) => slides[i].stagingUid == _previewStagingUid)
        ? marked
        : const {};
  }

  /// 콘티 목록의 페이지 줄 클릭: 그냥 = 한 장, Shift = 범위, ⌘/Ctrl = 하나씩.
  void _onContiPageTap(int index) {
    final kb = HardwareKeyboard.instance;
    final slides = _allSlides;
    final visible = _visiblePages(slides);
    final current = _selectedPages;
    final r = applyContiSelect(
      visible: visible,
      selected: current,
      anchor: current.isEmpty
          ? null
          : visible
                .where((i) => _slideInfoKey(slides[i]) == _pageAnchor)
                .firstOrNull,
      uid: index,
      shift: kb.isShiftPressed,
      toggle: kb.isControlPressed || kb.isMetaPressed,
    );
    final focus = r.selected.contains(index)
        ? index
        : visible.where(r.selected.contains).lastOrNull ?? index;
    _selectPreviewPage(focus);
    setState(() {
      _markedPages
        ..clear()
        ..addAll([for (final i in r.selected) _slideInfoKey(slides[i])]);
      _pageAnchor = r.anchor == null ? null : _slideInfoKey(slides[r.anchor!]);
    });
    if (!_isPresentationOpen) _sendCurrentSlide();
  }

  void _toggleItemPages(int uid) => setState(() {
    if (!_expandedItems.remove(uid)) _expandedItems.add(uid);
    _markedPages.clear();
  });

  /// 콘티 목록에서 고른 페이지를 지운다(확인·되돌리기는 [_deleteSlides]). 지운 뒤에는 같은 항목의 이웃 페이지를
  /// 골라 둔다 — 안 그러면 Delete 를 한 번 더 눌렀을 때 항목째 지우는 창이 뜬다.
  Future<void> _deleteSelectedPages() async {
    final before = _allSlides;
    final selected = _selectedPages;
    if (selected.isEmpty) return;
    final gone = {for (final i in selected) _slideInfoKey(before[i])};
    final last = selected.reduce((a, b) => a > b ? a : b);
    final own = _pagesByItem(before)[before[last].stagingUid]!;
    final neighbors = [
      ...own.where((i) => i > last),
      ...own.reversed.where((i) => i < last && !selected.contains(i)),
    ].map((i) => _slideInfoKey(before[i])).toList();
    await _deleteSlides(selected.toList());
    if (!mounted) return;
    final slides = _allSlides;
    final at = {for (final (i, s) in slides.indexed) _slideInfoKey(s): i};
    if (gone.any(at.containsKey)) return; // 취소
    final next = neighbors.where(at.containsKey).firstOrNull;
    setState(() {
      _markedPages.clear();
      if (next != null) _markedPages.add(_pageAnchor = next);
    });
    if (next != null) _selectPreviewPage(at[next]!);
  }

  /// 콘티 줄 클릭: 그냥 = 하나, Shift = 범위, ⌘/Ctrl = 하나씩 더하기·빼기. 곡 줄은 조각 전부가 한 몸이다.
  void _onContiItemTap(ContiItemRow row) {
    final kb = HardwareKeyboard.instance;
    final rows = _contiRows().whereType<ContiItemRow>().toList();
    final ids = [for (final r in rows) _rowId(r)];
    final own = _rowUids(row);
    final current = _selectedUids;
    final toggle = kb.isControlPressed || kb.isMetaPressed;
    // 앵커 줄이 아직 골라져 있으면 거기서, 아니면 미리보기 항목이 든 첫 줄에서 범위를 잡는다.
    final anchorRow =
        rows
            .where(
              (r) =>
                  _rowId(r) == _stagingAnchor &&
                  current.containsAll(_rowUids(r)),
            )
            .firstOrNull ??
        rows
            .where(
              (r) =>
                  _rowUids(r).contains(_previewStagingUid) &&
                  current.containsAll(_rowUids(r)),
            )
            .firstOrNull;
    final range = kb.isShiftPressed && anchorRow != null;
    final Set<int> selected;
    int? anchor = _rowId(row);
    if (toggle && !range) {
      selected = current.containsAll(own)
          ? current.difference(own.toSet())
          : {...current, ...own};
    } else {
      final r = applyContiSelect(
        visible: ids,
        selected: const {},
        anchor: anchorRow == null ? null : _rowId(anchorRow),
        uid: anchor,
        shift: range,
        toggle: false,
      );
      anchor = r.anchor;
      selected = {
        if (toggle) ...current,
        for (final e in rows)
          if (r.selected.contains(_rowId(e))) ..._rowUids(e),
      };
    }
    // 미리보기는 방금 고른 항목. 뺀 거면 남은 것 중 마지막으로.
    final focus = selected.contains(own.first)
        ? own.first
        : _stagingItems
                  .where((e) => selected.contains(e.uid))
                  .lastOrNull
                  ?.uid ??
              own.first;
    setState(() {
      _stagingSelected
        ..clear()
        ..addAll(selected);
      _stagingAnchor = anchor;
      _markedPages.clear();
      _previewStagingUid = focus;
      _workspacePage = null;
      if (!_isPresentationOpen) {
        _currentSlideIndex = _findFirstSlideForStaging(focus);
      }
    });
    if (!_isPresentationOpen) _sendCurrentSlide();
  }

  /// 묶음의 조각을 펼치거나 접는다(고른 것은 그대로).
  void _toggleSong(ContiSongRun song) => setState(() {
    if (!_expandedSongs.remove(song.part)) _expandedSongs.add(song.part);
  });

  /// '한 곡으로 묶기'를 못 하는 이유. 할 수 있으면 null.
  SongBindReject? _bindReject() => songBindReject(
    _contiLayout(),
    _selectedUids,
    (uid) => _songItem(uid) != null,
    expandedSongs: _expandedSongs,
  );

  /// 고른 줄들을 한 곡으로 묶는다. 순서·장 수·여백·배경·조는 그대로다.
  void _bindSelected() {
    if (_bindReject() != null) return;
    final layout = _contiLayout();
    final uids = withWholeSongs(layout, _selectedUids);
    _applyLayout(
      bindSongs(layout, uids),
      '한 곡으로 묶었습니다.',
      '한 곡으로 묶기를 되돌렸습니다.',
      flash: uids,
    );
    _focusSongLine(layout.uids.firstWhere(uids.contains));
  }

  /// '묶음 풀기': 묶음 번호만 지운다.
  void _unbindSong(ContiSongRun song) {
    _applyLayout(
      unbindSong(_contiLayout(), song),
      '묶음을 풀었습니다.',
      '묶음 풀기를 되돌렸습니다.',
    );
    _focusSongLine(song.uids.first);
  }

  void _focusSongLine(int uid) {
    setState(() => _songFocusUid = uid);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _songFocus.requestFocus();
    });
  }

  /// 묶음 조각마다의 쪽 표시(`1~2쪽`). 묶음 첫 페이지부터 세고 지운 페이지·자동 여백은 안 센다.
  Map<int, String> _songPageLabels() {
    final out = <int, String>{};
    final byUid = {for (final e in _stagingItems) e.uid: e.item};
    for (final song in _contiLayout().songs) {
      var n = 0;
      for (final uid in song.uids) {
        final from = n + 1;
        for (var j = 0; j < _pageCount(byUid[uid]!); j++) {
          if (!_deletedSlideKeys.contains(_slideKey(uid, j))) n++;
        }
        out[uid] = n < from
            ? '보이는 쪽 없음'
            : n == from
            ? '$n쪽'
            : '$from~$n쪽';
      }
    }
    return out;
  }

  /// Delete/Backspace: 편집 탭에서 고른 콘티 항목을 지운다(확인). 입력칸에 커서가 있으면 글자로 둔다.
  bool _handleContiDeleteKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.delete &&
            event.logicalKey != LogicalKeyboardKey.backspace) ||
        _mainTabController.index != 0 ||
        ModalRoute.of(context)?.isCurrent == false ||
        _isTextFieldFocused) {
      return false;
    }
    if (_selectedPages.isNotEmpty) {
      _deleteSelectedPages();
      return true;
    }
    if (_selectedUids.isEmpty) return false;
    _deleteSelectedItems();
    return true;
  }

  Future<void> _deleteSelectedItems() async {
    final uids = _selectedUids;
    if (uids.isEmpty) return;
    final song = _songOf(uids.first);
    final what = song != null && setEquals(uids, song.uids.toSet())
        ? "'${_itemTitle(songTitleEntry(song, _stagingItems).item)}' 곡 전체(조각 ${uids.length}개)를"
        : '고른 항목 ${_unitCount(uids)}개를';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('항목 삭제'),
        content: Text('$what 콘티에서 삭제할까요?\n저장한 콘티는 그대로 남습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 묻는 사이 콘티가 바뀌었을 수 있어 아직 있는 것만.
    final alive = {for (final e in _stagingItems) e.uid}.intersection(uids);
    if (alive.isEmpty) return;
    _trackedEdit('항목 ${alive.length}개를 삭제했습니다.', '항목 삭제를 되돌렸습니다.', () {
      _dropItems(alive);
      _stagingSelected.clear();
    });
  }

  /// 콘티를 바꾸는 한 번의 편집. 보던 슬라이드는 키로 다시 찾고(발표 중 관객 화면 유지), 되돌리기를 건다.
  void _trackedEdit(
    String message,
    String undoText,
    void Function() edit, {
    Set<int> flash = const {},
  }) {
    final slides = _allSlides;
    final nowKey = slides.isEmpty
        ? null
        : _slideInfoKey(slides[_currentSlideIndex.clamp(0, slides.length - 1)]);
    final previewBefore = _previewStagingUid;
    final undo = _VoiceUndo.capture(this);
    setState(() {
      _editingGroupKey = null;
      // 항목이 다 빠져 없어진 그룹의 스타일을 먼저 버린다 — 같은 이름으로 새로 만든 그룹이 옛 배경·음악을 물려받지 않게.
      _groupStyles = pruneStyles(_groupStyles, [
        ..._itemGroups.values,
        ..._emptyGroups,
      ]);
      edit();
      if (nowKey != null) {
        final found = _allSlides.indexWhere((s) => _slideInfoKey(s) == nowKey);
        if (found >= 0) _currentSlideIndex = found;
      }
      _clampCurrentSlideIndex();
      // 보던 항목을 지워 미리보기가 다른 항목으로 갔으면 시작할 페이지도 그리로.
      final preview = _previewStagingUid;
      if (preview != null && preview != previewBefore) _showInPreview(preview);
      _moveUndo = undo..after = _VoiceUndo.capture(this);
      _moveUndoSlideKey = nowKey;
      _moveUndoSeq = ++_undoSeq;
      _moveUndoDoneText = undoText;
    });
    if (flash.isNotEmpty) _flashConti(flash);
    if (_isPresentationOpen) _sendCurrentSlide();
    // 아래 '되돌리기' 띠는 띄우지 않는다(사용자 요청) — ⌘/Ctrl+Z·위 되돌리기 버튼으로 충분.
  }

  /// 새 배치 [l] 을 적용한다(목록 순서·그룹·여백 표시·곡 묶음). 달라진 게 없으면 false.
  /// [empties] 가 있으면 빈 그룹을 그 목록으로 바꾼다(그룹째 옮길 때 빈 하위가 따라가게). [also] 는 같은 편집 안에서 더 할 일.
  bool _applyLayout(
    ContiLayout l,
    String message,
    String undoText, {
    Set<int> flash = const {},
    List<String>? empties,
    void Function()? also,
  }) {
    final before = _contiLayout();
    if (listEquals(before.uids, l.uids) &&
        mapEquals(before.groups, l.groups) &&
        mapEquals(before.songParts, l.songParts)) {
      return false;
    }
    _trackedEdit(message, undoText, () {
      final byUid = {for (final e in _stagingItems) e.uid: e};
      _stagingItems
        ..clear()
        ..addAll([for (final u in l.uids) byUid[u]!]);
      _itemGroups
        ..clear()
        ..addAll(l.groups);
      _noSpacerUids
        ..clear()
        ..addAll(l.noSpacer);
      _songParts
        ..clear()
        ..addAll(l.songParts);
      _pruneExpandedSongs();
      _setEmptyGroups(empties ?? _emptyGroups);
      also?.call();
    }, flash: flash);
    return true;
  }

  /// 경로 [path] 로 [startUid] 항목에서 시작하는 그룹 구간.
  ContiGroupRun? _runAt(String path, int startUid) {
    final layout = _contiLayout();
    return allGroupRuns(
      layout.uids,
      layout.groups,
    ).where((r) => r.name == path && r.startUid == startUid).firstOrNull;
  }

  /// 빈 그룹 목록을 [empties] 로 바꾼다(항목이 아래에 생긴 것은 빠지고 없는 부모는 채워진다).
  void _setEmptyGroups(Iterable<String> empties) {
    final n = normalizeEmptyGroups(_itemGroups, empties);
    _emptyGroups
      ..clear()
      ..addAll(n);
  }

  static ({int uid, String name}) _splitKey(String key) {
    final i = key.indexOf('\u0000');
    return (uid: int.parse(key.substring(0, i)), name: key.substring(i + 1));
  }

  /// 그룹 경로 [from] 이 [to] 로 바뀔 때 접힘 키를 따라 바꾼다([uids] = 옮긴 구간 항목, 빈 그룹 키는 늘 따라간다).
  void _remapCollapsed(String from, String to, Set<int> uids) {
    if (from == to) return;
    final moved = <String>[];
    for (final k in _collapsedGroups.toList()) {
      final (:uid, :name) = _splitKey(k);
      if (isUnder(name, from) && (uid == -1 || uids.contains(uid))) {
        _collapsedGroups.remove(k);
        moved.add(groupKey('$to${name.substring(from.length)}', uid));
      }
    }
    _collapsedGroups.addAll(moved);
  }

  /// [dest] 그룹이 접혀 있으면 펼친다. 맨 앞에 넣으면 시작 uid 가 바뀌어 키가 어긋나므로 이름으로 모두 지운다.
  void _expandGroup(String? dest) {
    if (dest != null) {
      _collapsedGroups.removeWhere((k) => _splitKey(k).name == dest);
    }
  }

  /// 그룹 [data] 를 [rowIndex] 행 [zone] 에 놓을 때의 판정. 행이 사라졌거나 끌던 그룹을 못 찾으면 null.
  ({ContiGroupRun? run, ContiGroupDrop drop, ContiLayout layout})?
  _resolveGroupDrop(ContiGroupDrag data, int rowIndex, ContiDropZone zone) {
    final rows = _contiRows();
    if (rowIndex >= rows.length) return null;
    final empty = data.uid < 0;
    final run = empty ? null : _runAt(data.path, data.uid);
    if (!empty && run == null) return null;
    final layout = _contiLayout();
    final drop = resolveGroupDrop(
      rows,
      rowIndex,
      zone,
      run,
      layout.uids,
      layout.groups,
      emptyPath: empty ? data.path : null,
      emptyGroups: _emptyGroups,
    );
    return (run: run, drop: drop, layout: layout);
  }

  /// 놓기 전에 표시할 거절 이유(그룹 끌기만).
  ContiDropReject? _groupRejectOf(
    Object data,
    int rowIndex,
    ContiDropZone zone,
  ) => data is ContiGroupDrag
      ? _resolveGroupDrop(data, rowIndex, zone)?.drop.reject
      : null;

  /// 목록 행 [rowIndex] 의 [zone] 에 [data] 를 놓았다(항목·곡·성경은 앞/뒤, 그룹은 앞/안으로/뒤).
  void _dropOnRow(Object data, int rowIndex, ContiDropZone zone) {
    final rows = _contiRows();
    if (rowIndex >= rows.length) return;
    if (data is ContiGroupDrag) {
      _dropGroupOnRow(data, rowIndex, zone);
      return;
    }
    final spot = resolveDrop(
      rows,
      rowIndex,
      zone != ContiDropZone.before,
      _stagingItems.length,
    );
    if (data is ContiRowDrag) {
      _moveItemToSpot(data, spot);
    } else {
      _dropOnConti(data, spot);
    }
  }

  void _dropGroupOnRow(ContiGroupDrag data, int rowIndex, ContiDropZone zone) {
    final r = _resolveGroupDrop(data, rowIndex, zone);
    if (r == null) return;
    final spot = r.drop.spot;
    if (spot != null) {
      _moveGroupToSpot(data, r.run, r.layout, spot);
      return;
    }
    // 제자리(noChange)는 조용히, 거절은 이유를 알린다.
    final row = _contiRows()[rowIndex];
    final dest = row is ContiHeaderRow
        ? (row.empty || zone == ContiDropZone.into
              ? row.name
              : groupParent(row.name))
        : (row as ContiItemRow).group;
    final height = r.run == null
        ? emptyGroupHeight(data.path, _emptyGroups)
        : groupHeight(
            r.run!,
            r.layout.groups,
            uids: r.layout.uids,
            emptyGroups: _emptyGroups,
          );
    switch (r.drop.reject) {
      case ContiDropReject.self:
        _showSnack('그룹을 자기 안에는 넣을 수 없어요');
      case ContiDropReject.tooDeep:
        _showSnack(
          height > 1
              ? "3단까지만 만들 수 있어요. '${groupLeaf(data.path)}' 안에 하위 그룹이 있어 "
                    "'${groupLeaf(dest!)}' 안에는 넣을 수 없어요"
              : "3단까지만 만들 수 있어요. '${groupLeaf(dest!)}' 안에는 더 넣을 수 없어요",
        );
      default:
        break;
    }
  }

  /// 그룹(항목이 있으면 [run], 빈 그룹이면 null)을 [spot] 으로 옮긴다. 상위가 바뀌면 같은 이름은 (2) 로 비키고,
  /// 빈 하위·접힘 키가 따라가며 대상 그룹은 펼친다.
  void _moveGroupToSpot(
    ContiGroupDrag data,
    ContiGroupRun? run,
    ContiLayout layout,
    ContiSpot spot,
  ) {
    final leaf = groupLeaf(data.path);
    final reparent = spot.group != groupParent(data.path);
    final String newPath;
    final bool renamed;
    final List<String> empties;
    ContiLayout? moved;
    if (run == null) {
      final m = moveEmptyGroup(
        layout.groups,
        _emptyGroups,
        data.path,
        spot.group,
      );
      newPath = m.path;
      empties = m.empties;
      renamed = groupLeaf(m.path) != leaf;
    } else {
      final m = moveGroupToNamed(
        layout,
        run,
        spot.index,
        setParent: true,
        parent: spot.group,
        emptyGroups: _emptyGroups,
      );
      moved = m.layout;
      newPath = m.path;
      renamed = m.renamed;
      empties = moveEmpties(_emptyGroups, run.name, m.path);
    }
    final dest = spot.group == null ? null : groupLeaf(spot.group!);
    final message = !reparent
        ? "'$leaf' 그룹을 옮겼어요"
        : dest == null
        ? "'$leaf' 그룹을 맨 바깥으로 옮겼어요"
        : renamed
        ? "'$dest' 안에 같은 이름이 있어 '${groupLeaf(newPath)}'로 옮겼어요"
        : "'$leaf' 그룹을 '$dest' 안으로 옮겼어요";
    const undoText = '그룹 옮기기를 되돌렸습니다.';
    final uids = run == null
        ? <int>{}
        : {for (var k = run.start; k < run.end; k++) layout.uids[k]};
    void after() {
      _remapCollapsed(data.path, newPath, uids);
      _groupStyles = renameStylePaths(_groupStyles, data.path, newPath);
      _expandGroup(spot.group);
    }

    if (moved != null) {
      _applyLayout(
        moved,
        message,
        undoText,
        flash: uids,
        empties: empties,
        also: after,
      );
    } else if (newPath != data.path) {
      _trackedEdit(message, undoText, () {
        _setEmptyGroups(empties);
        after();
      });
    }
  }

  /// ⋯ 메뉴 '다른 그룹 안으로 이동' 목적지: 안으로 놓을 수 있는 보이는 그룹 + 맨 바깥.
  List<ContiMoveTarget> _moveTargetsFor(ContiHeaderRow h) {
    final rows = _contiRows();
    final drag = ContiGroupDrag(h.name, h.startUid);
    return [
      if (groupParent(h.name) != null)
        (label: '맨 바깥으로', pick: () => _dropOnListEnd(drag)),
      for (var i = 0; i < rows.length; i++)
        if (rows[i] case final ContiHeaderRow r)
          if (_resolveGroupDrop(drag, i, ContiDropZone.into)?.drop.spot != null)
            (
              label: groupLabel(r.name),
              pick: () => _dropOnRow(drag, i, ContiDropZone.into),
            ),
    ];
  }

  /// 목록 아래 빈 자리에 놓았다 = 맨 끝, 그룹 밖.
  void _dropOnListEnd(Object data) {
    final spot = (index: _stagingItems.length, group: null as String?);
    if (data is ContiGroupDrag) {
      final run = data.uid < 0 ? null : _runAt(data.path, data.uid);
      if (data.uid >= 0 && run == null) return;
      final layout = _contiLayout();
      final atEnd = run == null
          ? groupParent(data.path) == null
          : run.end == layout.uids.length && run.parent == null;
      if (atEnd) return;
      _moveGroupToSpot(data, run, layout, spot);
    } else if (data is ContiRowDrag) {
      _moveItemToSpot(data, spot);
    } else if (data is PraiseSong) {
      _addSongToStaging(data);
    } else {
      _dropOnConti(data, spot);
    }
  }

  void _moveItemToSpot(ContiRowDrag drag, ContiSpot spot) {
    // 여러 개를 골라 끌었으면 고른 전부(목록 순서)가 한 덩어리로 간다.
    final uids = {...?drag.uids, drag.uid};
    final old = _itemGroups[drag.uid];
    final noun = uids.length > 1 ? '항목 ${uids.length}개를' : '항목을';
    final message =
        spot.group == old && uids.every((u) => _itemGroups[u] == old)
        ? '$noun 옮겼습니다.'
        : spot.group != null
        ? '$noun "${groupLabel(spot.group!)}" 그룹에 넣었습니다.'
        : '$noun 그룹에서 뺐습니다.';
    _applyLayout(
      moveItemsTo(_contiLayout(), uids, spot),
      message,
      '항목 옮기기를 되돌렸습니다.',
      flash: uids,
    );
  }

  /// [parent] 바로 아래 그룹 이름(빈 그룹 포함). [except] 한 개는 뺀다(이름 바꿀 때 자기 이름).
  Set<String> _groupNames({String? parent, String? except}) =>
      siblingGroupNames(_itemGroups, _emptyGroups, parent)..remove(except);

  /// '그룹 만들기': 이름을 묻고, 고른 항목이 있으면 그 항목을 넣는다(체크 해제하면 빈 그룹).
  /// [parent] 가 있으면 그 그룹 아래 하위 그룹(고른 항목이 없으면 대화 없이 빈 하위 그룹을 바로 만든다).
  Future<void> _createGroup([ContiGroupRun? parent]) async {
    // 곡 묶음의 조각 하나만 골라도 곡 전체가 든다.
    final picked = withWholeSongs(_contiLayout(), _selectedUids);
    final pickedCount = _unitCount(picked);
    final pickedSong = pickedCount == 1 ? _songOf(picked.first) : null;
    final selected = _stagingItems
        .where((e) => picked.contains(e.uid))
        .toList();
    if (parent != null && selected.isEmpty) {
      _createEmptySub(parent.name, parent.startUid);
      return;
    }
    final r = await showGroupNameDialog(
      context,
      title: parent == null ? '그룹 만들기' : '"${parent.label}" 아래 하위 그룹 만들기',
      confirmLabel: '만들기',
      takenNames: _groupNames(parent: parent?.name),
      selectedTitle: selected.isEmpty
          ? null
          : pickedCount > 1
          ? '고른 항목 $pickedCount개'
          : _itemTitle(
              pickedSong == null
                  ? selected.first.item
                  : songTitleEntry(pickedSong, _stagingItems).item,
            ),
    );
    if (r == null || !mounted) return;
    if (parent != null || (r.withSelected && selected.isNotEmpty)) {
      final uids = {for (final e in selected) e.uid};
      final layout = _contiLayout();
      // 묻는 사이 콘티가 바뀌었으면 상위를 다시 찾는다.
      final p = parent == null ? null : _runAt(parent.name, parent.startUid);
      if (parent != null && p == null) return;
      _applyLayout(
        p == null
            ? createGroupWithItems(layout, uids, r.name)
            : createSubGroupWithItems(layout, p, uids, r.name),
        '"${r.name}" 그룹을 만들었습니다.',
        '그룹 만들기를 되돌렸습니다.',
        flash: uids,
      );
    } else {
      _trackedEdit(
        '"${r.name}" 그룹을 만들었습니다. 항목을 끌어 넣어 주세요 '
            '(빈 그룹은 콘티를 저장하면 사라집니다).',
        '그룹 만들기를 되돌렸습니다.',
        () => _emptyGroups.add(r.name),
      );
    }
  }

  void _toggleGroup(String key) => setState(() {
    if (!_collapsedGroups.remove(key)) _collapsedGroups.add(key);
  });

  /// 머리줄 `+`: [path] 그룹 안에 빈 하위 그룹을 바로 만들고(접혀 있으면 펼침) 이름 입력칸을 연다.
  void _createEmptySub(String path, int startUid) {
    if (groupDepth(path) >= maxGroupDepth) {
      _showSnack('3단까지만 만들 수 있어요');
      return;
    }
    final full = '$path/${uniqueGroupName('새 그룹', _groupNames(parent: path))}';
    _trackedEdit(
      "'${groupLeaf(path)}' 안에 하위 그룹을 만들었어요",
      '하위 그룹 만들기를 되돌렸습니다.',
      () {
        _setEmptyGroups([..._emptyGroups, full]);
        _expandGroup(path);
        _editingGroupKey = groupKey(full, -1);
        _editingNew = true;
      },
    );
  }

  /// ⋯ 메뉴 '이름 바꾸기': 머리줄이 그 자리에서 입력칸이 된다. [startUid] -1 = 빈 그룹.
  void _beginRename(String path, int startUid) => setState(() {
    _editingGroupKey = groupKey(path, startUid);
    _editingNew = false;
  });

  void _endGroupEdit() {
    if (_editingGroupKey != null) setState(() => _editingGroupKey = null);
  }

  /// 인라인 입력 확정. 같은 상위 아래 같은 이름이 있으면 '이름 (2)'.
  void _commitGroupName(String path, int startUid, String text) {
    _endGroupEdit();
    final typed = normalizeItemGroup(text.replaceAll('/', '／'));
    final oldLeaf = groupLeaf(path);
    if (typed == null || typed == oldLeaf) return;
    final parent = groupParent(path);
    final leaf = uniqueGroupName(
      typed,
      _groupNames(parent: parent, except: oldLeaf),
    );
    final run = startUid < 0 ? null : _runAt(path, startUid);
    if (startUid >= 0 && run == null) return;
    final newPath = parent == null ? leaf : '$parent/$leaf';
    final uids = run == null
        ? <int>{}
        : {for (var k = run.start; k < run.end; k++) _stagingItems[k].uid};
    _trackedEdit(
      leaf != typed
          ? "'$typed' 이름이 이미 있어 '$leaf'(으)로 만들었어요"
          : "그룹 이름을 '$leaf'(으)로 바꿨어요",
      '그룹 이름 바꾸기를 되돌렸습니다.',
      () {
        if (run != null) {
          final l = renameGroup(_contiLayout(), run, leaf);
          _itemGroups
            ..clear()
            ..addAll(l.groups);
        }
        _remapCollapsed(path, newPath, uids);
        _groupStyles = renameStylePaths(_groupStyles, path, newPath);
        _setEmptyGroups(renameEmpties(_emptyGroups, path, leaf));
      },
    );
  }

  /// 그룹 풀기: 항목은 그대로(상위에) 두고 그룹만 없앤다. 빈 그룹이면 그냥 지운다.
  void _ungroup(String path, int startUid) {
    final run = startUid < 0 ? null : _runAt(path, startUid);
    if (startUid >= 0 && run == null) return;
    _trackedEdit(
      '"${groupLabel(path)}" 그룹을 풀었습니다. 항목은 그대로 있습니다.',
      '그룹 풀기를 되돌렸습니다.',
      () {
        if (run != null) {
          final l = ungroup(_contiLayout(), run);
          _itemGroups
            ..clear()
            ..addAll(l.groups);
        }
        _setEmptyGroups(ungroupEmpties(_emptyGroups, path));
        _groupStyles = renameStylePaths(_groupStyles, path, null);
        _collapsedGroups.remove(groupKey(path, startUid));
      },
    );
  }

  /// 그룹과 안의 항목을 모두 삭제(확인). 저장한 콘티는 그대로다.
  Future<void> _deleteGroupWithItems(String name, int startUid) async {
    final run = _runAt(name, startUid);
    if (run == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('그룹과 항목 삭제'),
        content: Text(
          '"${groupLabel(name)}" 그룹과 안의 항목 ${_unitCount({for (var k = run.start; k < run.end; k++) _stagingItems[k].uid})}개를 콘티에서 삭제할까요?\n'
          '저장한 콘티는 그대로 남습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 묻는 사이 콘티가 바뀌었을 수 있어 다시 찾는다.
    final again = _runAt(name, startUid);
    if (again == null) return;
    final uids = {
      for (var k = again.start; k < again.end; k++) _stagingItems[k].uid,
    };
    _trackedEdit(
      '"${groupLabel(name)}" 그룹과 항목 ${uids.length}개를 삭제했습니다.',
      '그룹 삭제를 되돌렸습니다.',
      () {
        _dropItems(uids);
        _setEmptyGroups(removeEmpties(_emptyGroups, name));
        _groupStyles = removeStylePaths(_groupStyles, name);
        _collapsedGroups.remove(groupKey(name, startUid));
      },
    );
  }

  /// 빈 그룹 지우기(항목이 없으니 확인 없이).
  void _deleteEmptyGroup(String name) => _ungroup(name, -1);

  /// 그룹을 위([delta] < 0)·아래로 한 칸.
  void _moveGroupStep(String path, int startUid, int delta) {
    final run = _runAt(path, startUid);
    if (run == null) return;
    final layout = _contiLayout();
    final at = groupStepIndex(layout, run, delta);
    if (at == null) return;
    _applyLayout(
      moveGroupTo(layout, run, at),
      '"${run.label}" 그룹을 ${delta < 0 ? '위' : '아래'}로 옮겼습니다.',
      '그룹 옮기기를 되돌렸습니다.',
      flash: {for (var k = run.start; k < run.end; k++) layout.uids[k]},
    );
  }

  /// '새 콘티' 버튼: 담긴 항목을 한 번에 비운다. 관객 화면이 끊기지 않게 발표 중에는 막는다.
  Future<void> _newConti() async {
    if (_isPresentationOpen) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('발표 중에는 새 콘티를 만들 수 없습니다. 발표를 끝낸 뒤 눌러 주세요.'),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('새 콘티'),
        content: Text(
          '담긴 ${_unitCount()}개 항목을 모두 지울까요?\n'
          '저장하지 않은 내용은 사라집니다. 저장한 콘티는 그대로 남습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('새 콘티'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _replaceConti(const []);
  }

  /// [conti] 의 항목을 작업 콘티 맨 끝에 붙인다. 기존 항목의 표시·원본 감시, 보던 페이지,
  /// 저장본 연결은 그대로다(모든 키가 항목 uid 라 끝에 더하기만 하면 된다).
  Future<void> _appendConti(WorshipConti conti) async {
    // 읽는 사이 음성 넣기 등이 uid 를 쓰면 겹치므로 그때는 다시 읽는다.
    int startUid;
    LoadContiResult result;
    do {
      startUid = _nextUid;
      result = await _contiRepository.loadConti(conti.id, startUid);
    } while (startUid != _nextUid);
    if (!mounted) return;

    // 이미 있는 맨 위 그룹과 이름이 같으면 이어 붙어 한 그룹이 되므로 붙은 쪽에 '(2)' 를 단다.
    String top(String g) => pathPrefix(g, 1)!;
    final used = _groupNames();
    final taken = {...used, for (final g in result.itemGroups.values) top(g)};
    final renamed = <String, String>{};
    for (final n in {for (final g in result.itemGroups.values) top(g)}) {
      if (used.contains(n)) {
        renamed[n] = uniqueGroupName(n, taken);
        taken.add(renamed[n]!);
      }
    }
    String renameTop(String g) => renamed[top(g)] == null
        ? g
        : renamed[top(g)]! + g.substring(top(g).length);
    setState(() {
      _stagingItems.addAll(result.items);
      _noSpacerUids.addAll(result.noSpacerUids);
      _itemGroups.addAll({
        for (final e in result.itemGroups.entries) e.key: renameTop(e.value),
      });
      // 번호 = 새로 받은 uid 라 지금 콘티의 묶음과 섞이지 않는다.
      _songParts.addAll(result.songParts);
      _groupStyles = {
        ..._groupStyles,
        for (final e in result.groupStyles.entries) renameTop(e.key): e.value,
      };
      _missingBgm = _missingMusicOf(_groupStyles);
      _slideNotes.addAll(result.notes);
      _itemBackgrounds.addAll(result.backgrounds);
      _itemFormats.addAll(result.pageFormats);
      // loadConti 는 실제로 담은 항목에만 uid 를 쓴다.
      _nextUid += result.items.length;
      _linkedMissing += result.missingCount;
    });
    unawaited(_restoreOfferingBackgrounds());
    unawaited(_restoreFreePages());
    // 다음 페이지가 바뀌었을 수 있다(싱어 화면의 '다음').
    _sendCurrentSlide();

    final skipped = result.missingCount > 0
        ? ' (${result.missingCount}개 항목은 DB에서 삭제되어 제외됨)'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.items.isEmpty
              ? '"${conti.name}" 콘티에 붙일 항목이 없습니다.$skipped'
              : '"${conti.name}" 콘티를 뒤에 붙였습니다.$skipped',
        ),
      ),
    );
  }

  Future<void> _loadContiDialog() async {
    final contis = await _contiRepository.listContis();
    if (!mounted) return;

    final selected = await showDialog<WorshipConti>(
      context: context,
      builder: (ctx) => _ContiListDialog(
        contis: contis,
        onDelete: (conti) async {
          await _contiRepository.deleteConti(conti.id);
        },
        onExport: _exportContiFile,
        onImport: _importContiFile,
        onUploadToCloud: _sync.status.value.enabled
            ? _uploadContiToCloud
            : null,
        onCancelCloud: _sync.cancel,
        onOpenCloud: _sync.status.value.enabled ? _openCloudContis : null,
      ),
    );
    if (selected == null || !mounted) return;

    // 담긴 항목이 없으면 지울 것도 없으니 묻지 않고 불러온다.
    if (_stagingItems.isNotEmpty) {
      final mode = await showDialog<_ContiLoadMode>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('콘티 불러오기'),
          content: Text(
            '현재 콘티의 ${_unitCount()}개 항목 뒤에 "${selected.name}" 콘티를 붙일까요?\n'
            '교체하면 현재 항목은 지워집니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('취소'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(_ContiLoadMode.append),
              child: const Text('뒤에 붙이기'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(_ContiLoadMode.replace),
              child: const Text('교체'),
            ),
          ],
        ),
      );
      if (mode == null || !mounted) return;
      if (mode == _ContiLoadMode.append) {
        await _appendConti(selected);
        return;
      }
    }

    final result = await _contiRepository.loadConti(selected.id, _nextUid);
    // uid 가 없는 옛 행도 여기서 받아 둔다.
    final linkedUid = await _contiRepository.contiUid(selected.id);
    final linked = (await _contiRepository.contisByUid())[linkedUid];
    if (!mounted) return;

    _replaceConti(
      result.items,
      noSpacerUids: result.noSpacerUids,
      itemGroups: result.itemGroups,
      songParts: result.songParts,
      groupStyles: result.groupStyles,
      notes: result.notes,
      backgrounds: result.backgrounds,
      formats: result.pageFormats,
      linked: linked,
      missing: result.missingCount,
    );
    unawaited(_restoreOfferingBackgrounds());
    unawaited(_restoreFreePages());

    if (result.missingCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"${selected.name}" 불러오기 완료'
            ' (${result.missingCount}개 항목은 DB에서 삭제되어 제외됨)',
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('"${selected.name}" 콘티를 불러왔습니다.')));
    }
  }

  // ── 동기화 (모두 손으로) ─────────────────────────────────────────────

  void _openSyncDialog() => SyncDialog.show(
    context,
    service: _sync,
    onSyncSongs: _syncSongs,
    onOpenCloudContis: _openCloudContis,
  );

  void _openCloudContis() => CloudContiDialog.show(context, _sync);

  /// '찬양 동기화' 버튼: 다른 PC 의 새 찬양·바뀐 찬양을 받고 이 PC 찬양을 올린다.
  Future<void> _syncSongs() async {
    final result = await _sync.syncSongs();
    if (!mounted) return;
    final status = _sync.status.value;
    if (result == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status.lastError == null
                ? '찬양 동기화를 취소했습니다.'
                : '찬양 동기화 실패: ${status.lastError}',
          ),
        ),
      );
      return;
    }
    final warning = status.warning == null ? '' : '\n${status.warning}';
    if (result.changed) {
      await _loadSongs();
      await _loadSubLanguages();
      if (!mounted) return;
    }
    final parts = [
      if (result.addedCount > 0) '새 찬양 ${result.addedCount}곡',
      if (result.updatedCount > 0) '바뀐 찬양 ${result.updatedCount}곡',
      if (result.deletedCount > 0) '지운 찬양 ${result.deletedCount}곡',
      if (_sync.lastBiblesAdded > 0)
        '받은 성경 ${_sync.lastBiblesAdded}개(성경 탭을 다시 열면 보입니다)',
    ];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          parts.isEmpty
              ? '받을 새 찬양이 없습니다. 이 PC 의 찬양은 올렸습니다.$warning'
              : '찬양 동기화 완료: ${parts.join(' · ')}$warning',
        ),
      ),
    );
  }

  /// 콘티를 클라우드에 올린다. 다른 PC 가 올린 다른 판을 묻고 안 바꾸면 false.
  /// 실패하면 이유를 담아 던진다(콘티 목록 창이 보여 준다).
  /// [onUploading] 은 실제 올리기 바로 앞에 부른다 — 그 전에 누른 취소는 올리기가 시작되며 풀린다.
  Future<bool> _uploadContiToCloud(
    WorshipConti conti, {
    VoidCallback? onUploading,
  }) async {
    try {
      final cloud = await _sync.cloudConti(
        await _contiRepository.contiUid(conti.id),
      );
      if (cloud != null &&
          cloud.uploadedBy != _sync.deviceName &&
          cloud.createdAt != conti.createdAt) {
        if (!mounted) return false;
        final pc = cloud.uploadedBy.isEmpty ? '다른 PC' : cloud.uploadedBy;
        final replace = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('클라우드 판 바꾸기'),
            content: Text(
              '"${conti.name}" 의 클라우드 판은 $pc 가 '
              '${formatContiDate(cloud.uploadedAt)}에 올렸습니다.\n'
              '이 PC 판으로 바꿀까요? 클라우드의 이전 판은 남지 않습니다.'
              '${cloud.createdAt.isAfter(conti.createdAt) ? '\n\n클라우드 판이 더 새롭습니다. 바꾸면 그 PC 의 수정이 사라집니다.' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('바꾸기'),
              ),
            ],
          ),
        );
        if (replace != true) return false;
      }
      onUploading?.call();
      await _sync.uploadConti(conti);
      return true;
    } catch (error, stack) {
      await AppLogger.instance.error('콘티 올리기 실패', error, stack);
      rethrow;
    }
  }

  /// 저장 스낵바의 '클라우드에 올리기'. 누른 순간의 최신 저장본을 올린다.
  Future<void> _uploadSavedConti(String uid) async {
    if (_isUploadingSaved) {
      _showSnack('이미 올리는 중입니다.', replace: false);
      return;
    }
    _isUploadingSaved = true;
    final messenger = ScaffoldMessenger.of(context);
    void finish(SnackBar bar) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(bar);

    // 취소 버튼은 실제 올리기가 시작돼야 나온다. 스낵바를 갈아 끼우면 앞 스낵바가
    // 끝까지 안 사라져 줄이 꼬이므로 한 장을 끝까지 쓴다.
    final cancellable = ValueNotifier(false);
    try {
      final conti = (await _contiRepository.contisByUid())[uid];
      if (conti == null) {
        finish(const SnackBar(content: Text('저장본이 지워져 올리지 못했습니다.')));
        return;
      }
      // 끝날 때까지 남는 스낵바가 줄 뒤에 갇히면 영영 안 닫히므로 맨 앞에 띄운다.
      messenger
        ..clearSnackBars()
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Expanded(child: Text('"${conti.name}" 콘티를 클라우드에 올리는 중입니다.')),
                ValueListenableBuilder<bool>(
                  valueListenable: cancellable,
                  builder: (context, canCancel, _) => canCancel
                      ? TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.onInverseSurface,
                          ),
                          onPressed: _sync.cancel,
                          child: const Text('취소'),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
            persist: true,
            dismissDirection: DismissDirection.none,
          ),
        );
      final done = await _uploadContiToCloud(
        conti,
        onUploading: () => cancellable.value = true,
      );
      finish(
        SnackBar(
          content: Text(
            done ? '"${conti.name}" 콘티를 클라우드에 올렸습니다.' : '올리기를 취소했습니다.',
          ),
        ),
      );
    } catch (error) {
      if (isCancelled(error)) {
        finish(const SnackBar(content: Text('올리기를 취소했습니다.')));
      } else {
        finish(
          SnackBar(
            content: Text(
              '클라우드에 올리지 못했습니다: '
              '${error is FileSystemException ? error.message : error}',
            ),
            duration: const Duration(seconds: 10),
            persist: false,
            action: SnackBarAction(
              label: '다시 올리기',
              onPressed: () => _uploadSavedConti(uid),
            ),
          ),
        );
      }
    } finally {
      _isUploadingSaved = false;
    }
  }

  /// 켤 때 한 번: 서버에 새 찬양·바뀐 찬양·새 콘티가 있으면 알리고 고르게 한다(DB 는 그대로 본다).
  Future<void> _checkServerOnStartup() async {
    if (!_sync.status.value.enabled) return;
    final check = await _sync.checkForUpdates();
    if (check == null || !check.hasAnything || !mounted) return;
    final songs = check.songs;
    final lines = [
      if (check.localChanges) '이 PC 에서 고친 찬양을 아직 안 올렸습니다',
      if (songs.addedCount > 0) '새 찬양 ${songs.addedCount}곡',
      if (songs.updatedCount > 0) '바뀐 찬양 ${songs.updatedCount}곡',
      if (songs.deletedCount > 0) '다른 PC 에서 지운 찬양 ${songs.deletedCount}곡',
      if (check.newContis.isNotEmpty) '새 콘티 ${check.newContis.length}개',
    ];
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('서버에 새 내용이 있습니다'),
        content: Text(
          '${lines.map((l) => '· $l').join('\n')}\n\n지금 받을까요? 나중에 \'찬양·콘티 동기화\' 에서 받아도 됩니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('나중에'),
          ),
          if (check.newContis.isNotEmpty)
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop('contis'),
              child: const Text('콘티 보기'),
            ),
          if (songs.changed || check.localChanges)
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('songs'),
              child: const Text('찬양 동기화'),
            ),
        ],
      ),
    );
    // 한 번 알린 콘티는 다음에 켤 때 다시 알리지 않는다(클라우드 콘티 창에는 그대로 있다).
    await _sync.markContisSeen(check.newContis.map((c) => c.uid));
    if (!mounted) return;
    if (choice == 'songs') await _syncSongs();
    if (choice == 'contis' && mounted) _openCloudContis();
  }

  // ── 곡 관리 ──────────────────────────────────────────────────────────

  Future<void> _clearAllSongs() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('전체 초기화'),
        content: Text(
          _sync.status.value.enabled
              ? '저장된 찬양 DB를 모두 삭제합니다.\n동기화를 쓰고 있어, 다음에 \'찬양 동기화\'를 누르면 다른 PC 의 찬양도 지워집니다. 계속할까요?'
              : '저장된 찬양 DB를 모두 삭제합니다. 계속할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('전체 삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _repository.clearAllSongs();
    if (!mounted) return;
    setState(() {
      _removeStagingWhere((e) {
        final isSong = e.item is SongStagingItem;
        if (isSong) _itemBackgrounds.remove(e.uid);
        return isSong;
      });
      _deletedSlideKeys.clear();
      _deleteUndo.clear();
      _clampCurrentSlideIndex();
    });
    await _loadSongs();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('저장된 찬양을 모두 삭제했습니다.')));
  }

  /// 찬양 검색 목록의 삭제 아이콘: 그 곡 하나만 DB 에서 지운다.
  /// 콘티에 담긴 항목은 가사 스냅샷이라 그대로 둔다(그대로 발표할 수 있다).
  Future<void> _deleteSong(PraiseSong song) async {
    final id = song.id;
    if (id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('곡 삭제'),
        content: Text('「${song.displayTitle}」을 DB에서 삭제합니다. 계속할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _repository.deleteSongsByIds([id]);
    await _loadSongs();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('「${song.displayTitle}」을 삭제했습니다.')));
  }

  Future<void> _openSongEditor(PraiseSong? song) async {
    final translations = song == null
        ? const <String, String>{}
        : await _repository.translationsForTitle(song.title);
    if (!mounted) return;
    final result = await showDialog<SongEditResult>(
      context: context,
      builder: (context) => LyricsEditorDialog(
        song: song,
        translations: translations,
        languages: _subLanguages,
        subLanguage: _style.subLanguage,
        extraLanguage: _style.extraLanguage,
        style: _style,
      ),
    );
    if (result == null || !mounted) return;
    final (edited, subLyrics) = result;
    // 악보에서 만든 초안은 song 이 있어도 id 가 없다 → 새 곡으로 넣는다.
    // 가사(updateSong·insertSong)와 코드(saveChords)는 길이 따로다 — 가사만 고치는 길이 코드를 덮지 않게(§3-4).
    final int id;
    if (edited.id == null) {
      id = await _repository.insertSong(edited);
    } else {
      id = edited.id!;
      await _repository.updateSong(edited);
    }
    if (edited.chordLyrics != song?.chordLyrics ||
        edited.chordKey != song?.chordKey ||
        edited.id == null) {
      await _repository.saveChords(
        id,
        chordLyrics: edited.chordLyrics,
        chordKey: edited.chordKey,
      );
    }
    // 송폼도 길이 따로다(saveSongForm). 실패해도 가사는 이미 저장됐으니 알리기만 한다.
    if (edited.songForm != song?.songForm) {
      try {
        await _repository.saveSongForm(id, edited.songForm);
      } catch (e, st) {
        await AppLogger.instance.error('[song-form] 저장 실패', e, st);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('송폼을 저장하지 못했습니다. 다시 시도해 주세요.')),
          );
        }
      }
    }
    for (final entry in subLyrics.entries) {
      if (entry.key == PraiseRepository.defaultSubLanguage) continue;
      await _repository.saveTranslations(entry.key, {
        edited.title: entry.value,
      });
    }
    await _loadSubLanguages();
    await _loadSongs();
    // 라이브러리 곡을 고쳐도 작업 콘티에는 저절로 번지지 않는다 — 물어보고 바꾼다.
    // 실제로 바뀐 게 없으면(열었다 그냥 저장) 묻지 않는다.
    if (song != null &&
        edited.id != null &&
        mounted &&
        songEditChanged(
          before: song,
          edited: edited,
          oldTranslations: translations,
          newSubLyrics: subLyrics,
          defaultSubLanguage: PraiseRepository.defaultSubLanguage,
        )) {
      await _offerStagedSongUpdate(song, edited);
    }
  }

  /// 원본 곡을 고친 뒤, 콘티에 같은 곡이 담겨 있으면 그 항목들도 바꿀지 묻는다(기본 = 그대로 두기).
  /// 곡 전체를 담은 항목(원본 가사가 고치기 전 라이브러리 가사와 같음)만 바꾼다 —
  /// 나누거나 일부만 담은 항목, 콘티에서 가사를 고친 항목은 건너뛰고 몇 개인지 알린다.
  Future<void> _offerStagedSongUpdate(
    PraiseSong before,
    PraiseSong edited,
  ) async {
    final id = edited.id;
    if (id == null) return;
    final plan = stagedSongUpdatePlan(
      _stagingItems,
      songId: id,
      before: before,
    );
    if (plan.targets.isEmpty) return;
    final replace = await showDialog<bool>(
      context: context,
      builder: (_) => StagedSongUpdateDialog(
        count: plan.targets.length,
        skipped: plan.skipped,
      ),
    );
    if (replace != true || !mounted) return;
    final updatedSong = await _withSubLyrics(edited);
    if (!mounted) return;
    // 보던 슬라이드는 번호가 아니라 (항목, 페이지)로 다시 찾는다 — 관객 화면이 다른 장으로 넘어가지 않게.
    final slides = _allSlides;
    final current = slides.isEmpty
        ? null
        : slides[_currentSlideIndex.clamp(0, slides.length - 1)];
    // 묻는 사이 항목이 빠지거나 고쳐졌을 수 있어 대상을 다시 계산한다.
    final targets = stagedSongUpdatePlan(
      _stagingItems,
      songId: id,
      before: before,
    ).targets.where(plan.targets.contains).toSet();
    var replaced = 0;
    setState(() {
      for (var i = 0; i < _stagingItems.length; i++) {
        final entry = _stagingItems[i];
        if (!targets.contains(entry.uid)) continue;
        final old = entry.item;
        // 조 바꾸기·♯/♭ 은 항목 값이라 옛 항목에서 이어받는다(빠뜨리면 원래 조로 돌아간다).
        final newItem = SongStagingItem(
          old is SongStagingItem
              ? stagedSongReplacement(old.song, updatedSong)
              : updatedSong,
        );
        // 장 수가 같으면 지운 표시·메모를 그대로 두고, 다르면 그 항목의 지운 표시를 풀고
        // 범위 밖 메모만 버린다. 자동 여백 표시·메모는 새 끝으로 옮긴다.
        remapReloadedPages(
          uid: entry.uid,
          oldCount: _pageCount(entry.item),
          newCount: _pageCount(newItem),
          deletedKeys: _deletedSlideKeys,
          notes: _slideNotes,
        );
        _stagingItems[i] = (uid: entry.uid, item: newItem);
        replaced++;
      }
      if (current != null && replaced > 0) {
        final now = _allSlides;
        var found = now.indexWhere(
          (s) =>
              s.stagingUid == current.stagingUid &&
              s.isAutoSpacer == current.isAutoSpacer &&
              (current.isAutoSpacer ||
                  s.pageIndexInItem == current.pageIndexInItem),
        );
        // 장 수가 줄어 그 페이지가 없어졌으면 그 항목의 마지막 페이지로.
        if (found < 0) {
          found = now.lastIndexWhere(
            (s) => s.stagingUid == current.stagingUid && !s.isAutoSpacer,
          );
        }
        if (found >= 0) _currentSlideIndex = found;
      }
      if (replaced > 0) _clampCurrentSlideIndex();
    });
    if (replaced > 0 && _isPresentationOpen) await _sendCurrentSlide();
    if (!mounted) return;
    final note = plan.skipped > 0
        ? ' (라이브러리 가사와 다른 항목 ${plan.skipped}개는 그대로)'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('콘티 항목 $replaced개를 고친 가사로 바꿨습니다.$note')),
    );
  }

  void _openUrl(String url) {
    if (Platform.isMacOS) {
      Process.run('open', [url]);
    } else if (Platform.isWindows) {
      Process.run('start', [url], runInShell: true);
    } else {
      Process.run('xdg-open', [url]);
    }
  }

  /// LibreOffice 안내 + 자동 설치. 설치까지 끝나면 true — 하던 작업을 다시 시도하면 된다.
  Future<bool> _showLibreofficeDialog({
    String reason =
        '.ppt 파일을 읽으려면 LibreOffice가 설치되어 있어야 합니다.\n'
        '.pptx 파일은 LibreOffice 없이도 정상적으로 가져올 수 있습니다.',
  }) {
    return LibreOfficeInstallDialog.show(
      context,
      reason: reason,
      onOpenDownloadPage: () => _openUrl(LibreOfficeInstaller.downloadPage),
    );
  }

  // ── 로그 추출 ────────────────────────────────────────────────────────

  Future<void> _showExtractLogsDialog() async {
    final logs = await AppLogger.instance.readLogs();
    final logPath = await AppLogger.instance.logFilePath();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _LogViewerDialog(
        logs: logs,
        logFilePath: logPath,
        onOpenFolder: logPath != null
            ? () {
                final dir = File(logPath).parent.path;
                if (Platform.isMacOS) {
                  Process.run('open', [dir]);
                } else if (Platform.isWindows) {
                  Process.run('explorer', [dir]);
                } else {
                  Process.run('xdg-open', [dir]);
                }
              }
            : null,
      ),
    );
  }

  // ── 준비 화면 미리보기 ───────────────────────────────────────────────

  /// 준비 화면이 보여 주는 콘티 항목(고른 게 없으면 맨 앞).
  ({int uid, StagingItem item})? get _previewEntry =>
      _stagingItems
          .where((entry) => entry.uid == _previewStagingUid)
          .firstOrNull ??
      _stagingItems.firstOrNull;

  /// 하단 줄에 함께 보일 항목: 그룹 안의 그림(PPT) 항목이면 같은 그룹에서 이어진 그림 항목 전부, 아니면 그 항목만.
  Set<int> _previewUids() {
    final entry = _previewEntry;
    if (entry == null) return const {};
    final group = _itemGroups[entry.uid];
    if (group == null || entry.item is! ImageStagingItem) return {entry.uid};
    bool joins(({int uid, StagingItem item}) e) =>
        e.item is ImageStagingItem && _itemGroups[e.uid] == group;
    final at = _stagingItems.indexOf(entry);
    return {
      for (final e
          in _stagingItems.take(at + 1).toList().reversed.takeWhile(joins))
        e.uid,
      for (final e in _stagingItems.skip(at).takeWhile(joins)) e.uid,
    };
  }

  /// 하단 줄의 페이지들(슬라이드 번호)과 지금 고른 페이지(없으면 -1). 고른 페이지는 늘 미리보기 항목의 것이다.
  ({List<int> pages, int current}) _previewPages(List<_SlideInfo> slides) {
    final uid = _previewEntry?.uid;
    final uids = _previewUids();
    final pages = [
      for (final (index, slide) in slides.indexed)
        if (uids.contains(slide.stagingUid) && !slide.isAutoSpacer) index,
    ];
    final own = pages.where((i) => slides[i].stagingUid == uid);
    // 발표 전에는 지금 슬라이드가 곧 미리보기다(발표 보기에서 옮긴 페이지도, 발표를 시작할 페이지도 같다).
    if (!_isPresentationOpen && own.contains(_currentSlideIndex)) {
      return (pages: pages, current: _currentSlideIndex);
    }
    final page = _workspacePage;
    return (
      pages: pages,
      current: own.firstWhere(
        (index) =>
            page?.uid == uid && slides[index].pageIndexInItem == page?.page,
        orElse: () => own.firstOrNull ?? -1,
      ),
    );
  }

  void _selectPreviewPage(int globalIndex) {
    final slide = _allSlides[globalIndex];
    // 페이지를 골라 둔 채 옮기면 고르기도 따라간다(그대로 두면 Delete 가 안 보고 있는 페이지를 지운다).
    final follow = _selectedPages.isNotEmpty;
    setState(() {
      if (follow) {
        _markedPages
          ..clear()
          ..add(_pageAnchor = _slideInfoKey(slide));
      }
      if (_previewStagingUid != slide.stagingUid) {
        _stagingSelected.clear();
        _stagingAnchor = null;
      }
      _previewStagingUid = slide.stagingUid;
      _workspacePage = (uid: slide.stagingUid, page: slide.pageIndexInItem);
      if (!_isPresentationOpen) _currentSlideIndex = globalIndex;
    });
  }

  /// 준비 화면에서 ←/→ 로 고른 항목의 페이지를 옮길 수 있을 때. 발표 중에는 준비 화면을 누른 뒤부터다
  /// ([_preparationFocused], 그 전에는 관객 화면을 넘긴다).
  bool get _previewKeysActive =>
      (!_isPresentationOpen || _preparationFocused) &&
      _mainTabController.index == 0 &&
      !_showResources &&
      _stagingItems.isNotEmpty &&
      ModalRoute.of(context)?.isCurrent != false;

  /// ←/→ = 고른 항목 안에서 이전·다음 페이지(처음·끝에서 멈춤, 누르고 있으면 계속).
  KeyEventResult _handlePreviewKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        !_previewKeys.contains(event.logicalKey) ||
        !_previewKeysActive ||
        _isTextFieldFocused ||
        keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final (:pages, :current) = _previewPages(_allSlides);
    final next =
        pages.indexOf(current) +
        (event.logicalKey == LogicalKeyboardKey.arrowRight ? 1 : -1);
    if (next >= 0 && next < pages.length) _selectPreviewPage(pages[next]);
    // 끝에서도 삼킨다 — 앱 기본 방향키가 포커스를 옮기지 않게.
    return KeyEventResult.handled;
  }

  // ── 빌드 ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final previewEntry = _previewEntry;
    final previewItem = previewEntry?.item;

    final slides = _allSlides;
    // 화면이 바뀌는 모든 길(삭제·불러오기·블랙아웃·발표 종료 등)이 다시 그리기를 지나므로
    // 그린 뒤에 OBS 자막을 맞춘다. 같은 내용이면 서버가 다시 보내지 않는다.
    _scheduleObsSync();
    return FocusScope(
      node: _presentationFocusNode,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_pendingUpdate != null) ...[
                          _UpdateBanner(
                            version: _pendingUpdate!.version,
                            isDownloading: _isDownloadingUpdate,
                            progress: _updateProgress,
                            onUpdate: _startUpdate,
                            onDismiss: () =>
                                setState(() => _pendingUpdate = null),
                          ),
                          const SizedBox(height: 8),
                        ],
                        _TopBar(
                          // 탭 글자가 잘리지 않게 글자 폭대로 둔다(isScrollable).
                          documentName: _linkedConti?.name,
                          onNewConti: _stagingItems.isEmpty ? null : _newConti,
                          onSaveConti: _saveConti,
                          onLoadConti: _loadContiDialog,
                          tabs: SizedBox(
                            width: 220,
                            child: TabBar(
                              controller: _mainTabController,
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              dividerColor: Colors.transparent,
                              indicatorSize: TabBarIndicatorSize.tab,
                              indicator: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.control,
                                ),
                                color: Theme.of(
                                  context,
                                ).colorScheme.primaryContainer,
                              ),
                              tabs: const [
                                Tab(text: '콘티 준비'),
                                Tab(text: '발표 보기'),
                              ],
                            ),
                          ),
                          actions: _appBarActions(slides),
                          presentationButton: _presentationButton(slides),
                          isExporting: _isExporting,
                          onExportPresentation: _exportPresentation,
                          isImporting: _isImporting,
                          isBibleImporting: _isBibleImporting,
                          onImportPressed: _pickAndImportFolder,
                          onBibleImportPressed: _pickAndImportBible,
                          onImportPptPressed: _addPptImages,
                          onImportSheetPressed: _importSheetMusic,
                          onPasteSheetPressed: () =>
                              _importSheetMusic(fromClipboard: true),
                          onExportSongsPressed: _exportSongBundle,
                          onImportSongsPressed: _importSongBundle,
                          onSyncPressed: _openSyncDialog,
                          onExtractLogsPressed: _showExtractLogsDialog,
                          isCheckingUpdate: _isCheckingUpdate,
                          hasUpdate: _pendingUpdate != null,
                          onCheckUpdate: _checkForUpdates,
                          onUndo: _canUndo ? _undoLastSlideEdit : null,
                        ),
                        const SizedBox(height: 10),
                        Builder(
                          builder: (context) {
                            // 편집 탭에는 콘티만. 발표 제어·슬라이드 순서는 발표 보기 탭으로 갔다.
                            final contiRows = _contiRows();
                            final itemPages = _pagesByItem(slides);
                            final stagingPanel = _StagingPanel(
                              slides: slides,
                              itemPages: itemPages,
                              lines: _contiLines(contiRows, itemPages),
                              pageAt: (i) => _buildSlidePageData(i, slides),
                              previewSlide: _previewPages(slides).current,
                              selectedPages: _selectedPages,
                              expandedItems: _expandedItems,
                              onTogglePages: _toggleItemPages,
                              onSelectPage: _onContiPageTap,
                              onEditPage: _editSlide,
                              onDeletePage: _deleteSlide,
                              stagingItems: _stagingItems,
                              selectedUid: _previewStagingUid,
                              selectedUids: _selectedUids,
                              backgrounds: _itemBackgrounds,
                              onEditBackground: _editItemBackground,
                              onOffering: _applyOffering,
                              onSongBackground: _editSongBackground,
                              onSongOffering: _applySongOffering,
                              onToggleSong: _toggleSong,
                              onUnbindSong: _unbindSong,
                              bindReject: _bindReject(),
                              onBindSongs: _bindSelected,
                              unitCount: _unitCount(),
                              songs: _contiLayout().songs,
                              pageLabels: _songPageLabels(),
                              songFocus: _songFocus,
                              songFocusUid: _songFocusUid,
                              onEditText: _editStagingItemText,
                              onOpenSource: _openImageSource,
                              onReloadSource: (uid) {
                                final path = _imageSourcePath(uid);
                                if (path != null) {
                                  _reloadImageSource(path, automatic: false);
                                }
                              },
                              onTranspose: (uid, n, acc) => _setChordTranspose(
                                uid,
                                transpose: n,
                                accidental: acc,
                              ),
                              onRemove: _removeFromStaging,
                              onDropSong: _addSongToStaging,
                              rows: contiRows,
                              onRowDrop: _dropOnRow,
                              rejectOf: _groupRejectOf,
                              onEndDrop: _dropOnListEnd,
                              onCreateGroup: _createGroup,
                              onToggleGroup: _toggleGroup,
                              onRenameGroup: _beginRename,
                              onAddSubGroup: _createEmptySub,
                              moveTargetsFor: _moveTargetsFor,
                              editingGroupKey: _editingGroupKey,
                              editingNew: _editingNew,
                              onCommitName: _commitGroupName,
                              onCancelEdit: _endGroupEdit,
                              onCreateSubGroup: (path, startUid) {
                                final run = _runAt(path, startUid);
                                if (run != null) _createGroup(run);
                              },
                              onUngroup: _ungroup,
                              onDeleteGroup: (name, startUid) => startUid < 0
                                  ? _deleteEmptyGroup(name)
                                  : _deleteGroupWithItems(name, startUid),
                              onMoveGroup: _moveGroupStep,
                              onEditGroupStyle: _editGroupStyle,
                              groupStyles: _groupStyles,
                              missingBgm: _missingBgm,
                              flashUids: _contiFlashUids,
                              onImportText: _importContiText,
                              isCollapsed: _isStagingCollapsed,
                              onToggleCollapsed: () => setState(
                                () =>
                                    _isStagingCollapsed = !_isStagingCollapsed,
                              ),
                              contiName: _linkedConti?.name,
                              onNewConti: _newConti,
                              onSaveConti: _saveConti,
                              onLoadConti: _loadContiDialog,
                              pageTemplates: _pageTemplates,
                              onAddBlank: (choice) => _addPage(
                                choice,
                                (item) => _placeNewItem(
                                  _indexAfterSelectedItem(),
                                  item,
                                ),
                                onBlank: _addBlankItem,
                              ),
                              onSelect: _onContiItemTap,
                              overflowCounts: _overflowCounts(),
                            );
                            final presenterConsole = _PresenterConsole(
                              slides: slides,
                              slideGroups: [
                                for (final s in slides)
                                  _itemGroups[s.stagingUid],
                              ],
                              currentIndex: _currentSlideIndex.clamp(
                                0,
                                slides.isEmpty ? 0 : slides.length - 1,
                              ),
                              style: _style,
                              isPresentationOpen: _isPresentationOpen,
                              pageTimers: _pageTimers,
                              onPageTimersChanged: _sendCurrentSlide,
                              isBlackout: _isBlackout,
                              insertFlash: _insertFlash,
                              notes: _slideNotes,
                              onNoteChanged: (key, note) {
                                if (key.isEmpty) return;
                                setState(() {
                                  if (note.isEmpty) {
                                    _slideNotes.remove(key);
                                  } else {
                                    _slideNotes[key] = note;
                                  }
                                });
                                // 휴대폰 리모컨 메모도 바뀌게.
                                _scheduleRemoteSync();
                              },
                              presenterMessage: _presenterMessage,
                              onPresenterMessageChanged: _setPresenterMessage,
                              mobileServerRunning: _singerWeb.running,
                              onSlideSelected: _goToSlide,
                              onSlideEdit: _editSlide,
                              onSlideDelete: _deleteSlide,
                              onSlidesDelete: _deleteSlides,
                              onSlidesCopy: _copySlides,
                              onPaste: _pasteSlides,
                              canPaste: () => _slideClipboard.isNotEmpty,
                              onSlidesMove: _moveSlides,
                              bibleVersions: _bibleVersions,
                              bibleBookCounts: _bibleBookCounts,
                              bibleVersionOf: _bibleVersionOfItem,
                              switchingBible: _switchingBible,
                              onChangeBibleVersion: _changeBibleVersion,
                              bgm: _currentBgmChip(slides),
                              bgmPaused: _bgmPaused,
                              onToggleBgm: _toggleBgm,
                              pageTemplates: _pageTemplates,
                              onAddPage: (choice) => _addPage(
                                choice,
                                (item) => _placeNewItem(
                                  _indexAfterCurrentSlide(),
                                  item,
                                ),
                                onBlank: _addBlankAfterCurrentSlide,
                              ),
                              onAddPageAfter: _addPageAfterSlide,
                              onToggleMedia: _toggleMedia,
                              mediaPlayback: _mediaPlayback,
                              onSeekMedia: _seekMedia,
                              onPrev: _prevSlide,
                              onNext: _nextSlide,
                              isSingerOpen: _isSingerOpen,
                              onToggleSinger: _toggleSingerWindow,
                              isMobileSingerOn: _singerWeb.isRunning,
                              onShowMobileSinger: _showMobileSinger,
                              pointerMode: _pointerMode,
                              pointerSize: _pointerSize,
                              onPointerModeChanged: (m) {
                                setState(() => _pointerMode = m);
                                // 마지막 좌표로 바로 다시 그린다. 안 그러면 마우스를
                                // 다시 움직일 때까지 예전 모양이 남는다.
                                _sendPointer(
                                  m == PresenterPointerMode.off
                                      ? null
                                      : _lastPointerPos,
                                );
                              },
                              onPointerSizeChanged: (v) {
                                setState(() => _pointerSize = v);
                                _sendPointer(_lastPointerPos);
                              },
                              onPointerMove: _sendPointer,
                              isZoomOn: _isZoomOn,
                              zoomScale: _zoomScale,
                              zoomCenter: _zoomCenter,
                              onZoomToggled: () {
                                setState(() => _isZoomOn = !_isZoomOn);
                                _sendZoom();
                              },
                              viewState: _presenterView,
                              isActive: _mainTabController.index == 1,
                              voice: _voice,
                              onToggleVoice: _toggleVoice,
                              bubbleOn: _bubbleOn,
                              onToggleBubble: _toggleBubble,
                              onShowVoiceInsert: _showVoiceInsert,
                              onUndoVoiceInsert: _undoVoiceInsert,
                              onTransposeChanged: (uid, n) =>
                                  _setChordTranspose(uid, transpose: n),
                              onSingerChordsChanged: (on) {
                                setState(
                                  () => _presenterView.singerChords = on,
                                );
                                _sendSingerView();
                              },
                              onZoomChanged: (center, scale) {
                                setState(() {
                                  _zoomCenter = center;
                                  _zoomScale = scale;
                                });
                                _sendZoom();
                              },
                            );

                            final searchColumn = _SearchAndBiblePanel(
                              searchController: _searchController,
                              songs: _songs,
                              tabController: _resourceTabController,
                              onStageSong: _addSongToStaging,
                              onAddSongToConti: _stageResourceSong,
                              previewSong: _resourceSong,
                              onPreviewSong: (song) =>
                                  setState(() => _resourceSong = song),
                              onPreviewVerse: (verse) =>
                                  setState(() => _resourceVerse = verse),
                              insertionLabel: _resourceInsertLabel,
                              onDeleteSong: _deleteSong,
                              onClearAll: _clearAllSongs,
                              onAddSong: () => _openSongEditor(null),
                              onEditSong: _openSongEditor,
                              onImportFolder: _pickAndImportFolder,
                              bibleRepository: _bibleRepository,
                              bibleVerseCount: _bibleVerseCount,
                              bibleDataRevision: _bibleDataRevision,
                              onAddBibleItems: _stageResources,
                              bibleSubVersion: _style.bibleSubVersion,
                              bibleExtraVersion: _style.bibleExtraVersion,
                              onCollapse: _closeResources,
                              searchInTitle: _searchInTitle,
                              searchInLyrics: _searchInLyrics,
                              onSearchInTitleChanged: (v) => setState(() {
                                _searchInTitle = v;
                                _loadSongs();
                              }),
                              onSearchInLyricsChanged: (v) => setState(() {
                                _searchInLyrics = v;
                                _loadSongs();
                              }),
                            );

                            // 리본이 따라갈 항목 종류. 편집 탭은 콘티에서 고른 항목,
                            // 발표 보기는 지금 나가는 슬라이드를 기준으로 한다.
                            final isPresenterTab =
                                _mainTabController.index == 1;
                            final _RibbonTab? ribbonContext;
                            if (isPresenterTab && slides.isNotEmpty) {
                              final slide =
                                  slides[_currentSlideIndex.clamp(
                                    0,
                                    slides.length - 1,
                                  )];
                              ribbonContext =
                                  slide.imagePath != null || slide.isBlank
                                  ? null
                                  : slide.isBible
                                  ? _RibbonTab.bible
                                  : _RibbonTab.song;
                            } else {
                              ribbonContext = switch (previewItem) {
                                SongStagingItem() => _RibbonTab.song,
                                BibleStagingItem() => _RibbonTab.bible,
                                _ => null,
                              };
                            }

                            final designRibbon = _DesignRibbon(
                              key: _designRibbonKey,
                              style: _style,
                              swatches: _swatches,
                              textSwatches: _textSwatches,
                              subLanguages: _subLanguages,
                              bibleVersions: _bibleVersions,
                              onStyleChanged: _updateStyle,
                              isCollapsed: _isRibbonCollapsed,
                              onCollapsedChanged: (v) =>
                                  setState(() => _isRibbonCollapsed = v),
                              contextTab: ribbonContext,
                              offeringDesign: _offeringDesign,
                              onEditOffering: _editOfferingDesign,
                              pageTemplates: _pageTemplates,
                              onManageTemplates: _managePageTemplates,
                              imageLibrary: _backgroundImages,
                              videoLibrary: _backgroundVideos,
                              onResetTextLayout: _resetTextLayout,
                            );

                            final previewUid = previewEntry?.uid;
                            final (:pages, current: previewIndex) =
                                _previewPages(slides);
                            final canvas = _PreparationCanvas(
                              title: previewItem?.displayTitle,
                              kind: switch (previewItem) {
                                SongStagingItem() => '찬양',
                                BibleStagingItem() => '말씀',
                                ImageStagingItem() => '슬라이드',
                                BlankStagingItem() => '페이지',
                                null => null,
                              },
                              pageCount: pages.length,
                              pageAt: (index) =>
                                  _buildSlidePageData(pages[index], slides),
                              selectedPage: pages.indexOf(previewIndex),
                              onPageSelected: (index) =>
                                  _selectPreviewPage(pages[index]),
                              onAddSong: () => _openResources(0),
                              onAddBible: () => _openResources(1),
                              onEditPage: previewIndex < 0
                                  ? null
                                  : () => _editSlide(previewIndex),
                              onEditLyrics: previewItem is SongStagingItem
                                  ? () => _editStagingItemText(previewUid!)
                                  : null,
                              pageKey: (
                                previewUid,
                                previewIndex < 0
                                    ? -1
                                    : slides[previewIndex].pageIndexInItem,
                              ),
                              onTextEdited:
                                  previewIndex >= 0 &&
                                      slides[previewIndex].imagePath == null &&
                                      slides[previewIndex].media == null
                                  ? (main, sub, extra) => _applyInlineEdit(
                                      previewIndex,
                                      slides[previewIndex],
                                      main,
                                      sub,
                                      extra,
                                    )
                                  : null,
                              onSend: _isPresentationOpen && previewIndex >= 0
                                  ? () => _goToSlide(previewIndex)
                                  : null,
                            );
                            final inspector = _WorkspaceInspector(
                              showResources: _showResources,
                              item: previewItem,
                              pagePosition: pages.indexOf(previewIndex) + 1,
                              pageCount: pages.length,
                              onDesign: () => setState(() {
                                _isRibbonCollapsed = !_isRibbonCollapsed;
                              }),
                              onBackground: previewUid == null
                                  ? null
                                  : () => _editItemBackground(previewUid),
                              onEditPage: previewIndex < 0
                                  ? null
                                  : () => _editSlide(previewIndex),
                              song:
                                  _resourceTabController.index == 0 &&
                                      _songs.any(
                                        (song) => song.id == _resourceSong?.id,
                                      )
                                  ? _resourceSong
                                  : null,
                              verse: _resourceTabController.index == 1
                                  ? _resourceVerse
                                  : null,
                              style: _style,
                              bibleVersions: _bibleVersions,
                            );
                            final workspace = _CanvasWorkspace(
                              navigatorWidth: _workspaceContiWidth,
                              onNavigatorWidthChanged: (width) =>
                                  setState(() => _workspaceContiWidth = width),
                              showCompactConti: _showCompactConti,
                              toggleCompactConti: () => setState(() {
                                _showCompactConti = !_showCompactConti;
                                _showWorkspaceInspector = false;
                              }),
                              showInspector: _showWorkspaceInspector,
                              toggleInspector: () => setState(() {
                                _showWorkspaceInspector =
                                    !_showWorkspaceInspector;
                                _showCompactConti = false;
                              }),
                              navigator: _ContiNavigator(
                                onAddSong: () => _openResources(0),
                                onAddBible: () => _openResources(1),
                                resourceTab: _showResources
                                    ? _resourceTabController.index
                                    : null,
                                isCollapsed: _isStagingCollapsed,
                                staging: stagingPanel,
                              ),
                              canvas: canvas,
                              resources: searchColumn,
                              inspector: inspector,
                              showResources: _showResources,
                            );
                            return Expanded(
                              child: Column(
                                children: [
                                  designRibbon,
                                  const SizedBox(height: 8),
                                  Expanded(
                                    child: IndexedStack(
                                      index: _mainTabController.index,
                                      sizing: StackFit.expand,
                                      children: [
                                        for (final (i, child) in [
                                          Listener(
                                            onPointerDown: (_) =>
                                                _preparationFocused = true,
                                            child: workspace,
                                          ),
                                          presenterConsole,
                                        ].indexed)
                                          ExcludeFocus(
                                            excluding:
                                                i != _mainTabController.index,
                                            child: child,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 6),
                        _StatusBar(
                          storedCount: _storedCount,
                          bibleVerseCount: _bibleVerseCount,
                          selectedFolder: _selectedFolder,
                          importStatusText: _importStatusText,
                          importTotalCount: _importTotalCount,
                          importSavedCount: _importSavedCount,
                          packageInfo: _packageInfo,
                          syncStatus: _sync.status,
                          onSyncPressed: _openSyncDialog,
                        ),
                      ],
                    );
                  },
                ),
              ),
              HeardBubbleOverlay(bubble: _bubble),
            ],
          ),
        ),
      ),
    );
  }

  /// 앱 바 오른쪽: OBS 상태 · 모니터 메뉴 · 발표 진행 표시(버튼은 [_presentationButton]).
  List<Widget> _appBarActions(List<_SlideInfo> slides) {
    return [
      // 켜 두었을 때만 상태 점 버튼을 보인다(앱 바 폭이 빠듯하다). 처음 설정은 모니터 메뉴의 'OBS 자막…'.
      if (_obsConfig.enabled)
        ObsAppBarButton(
          enabled: _obsConfig.enabled,
          port: _obsConfig.port,
          server: _obs,
          hidden: _obsHidden,
          onPressed: _openObsDialog,
        ),
      Builder(
        builder: (anchor) => IconButton(
          tooltip: '화면 모니터 선택 (관객·싱어) · OBS 자막',
          icon: const Icon(Icons.desktop_windows_outlined, size: 19),
          onPressed: () => _showScreenMenu(anchor),
        ),
      ),
      const SizedBox(width: 4),
      if (_isPresentationOpen) ...[
        const Icon(Icons.circle, size: 8, color: AppColors.live),
        const SizedBox(width: 6),
        Text(
          _slideJumpBuffer.isEmpty
              ? '발표 중 ${_currentSlideIndex + 1} / ${slides.length}'
              : '이동 → $_slideJumpBuffer',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ] else if (_slideJumpBuffer.isNotEmpty)
        Text(
          '이동 → $_slideJumpBuffer',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
    ];
  }

  Future<void> _showPresentationSetup() async {
    var fromFirst = false;
    final result = await showDialog<({bool start, bool first})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          final slides = _allSlides;
          final index = fromFirst || slides.isEmpty
              ? 0
              : _currentSlideIndex.clamp(0, slides.length - 1);
          final slide = slides.elementAtOrNull(index);
          return AlertDialog(
            title: const Text('발표 설정'),
            content: SizedBox(
              width: 448,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Builder(
                      builder: (anchor) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.desktop_windows_outlined),
                        title: const Text('관객 화면'),
                        subtitle: Text(_audienceScreen?.name ?? '자동'),
                        trailing: const Icon(Icons.expand_more_rounded),
                        onTap: () async {
                          await _showScreenMenu(anchor);
                          if (anchor.mounted) update(() {});
                        },
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('첫 슬라이드부터 시작'),
                      value: fromFirst,
                      onChanged: (value) => update(() => fromFirst = value),
                    ),
                    if (slide != null) ...[
                      const SizedBox(height: 8),
                      Text('${index + 1}번 · ${slide.title ?? '슬라이드'}'),
                      const SizedBox(height: 8),
                      _WorkspaceSlide(data: _buildSlidePageData(index, slides)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('취소'),
              ),
              OutlinedButton(
                onPressed: slide == null
                    ? null
                    : () => Navigator.pop(dialogContext, (
                        start: false,
                        first: fromFirst,
                      )),
                child: const Text('송출 없이 연습'),
              ),
              FilledButton(
                onPressed: slide == null
                    ? null
                    : () => Navigator.pop(dialogContext, (
                        start: true,
                        first: fromFirst,
                      )),
                child: const Text('발표 시작'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || result == null) return;
    if (result.first) await _goToSlide(0);
    if (!mounted) return;
    if (result.start) {
      await _openPresentation();
    } else {
      _mainTabController.index = 1;
      _presentationFocusNode.requestFocus();
    }
  }

  /// 앱 바 맨 오른쪽 발표 시작/종료 버튼.
  Widget _presentationButton(List<_SlideInfo> slides) {
    final cs = Theme.of(context).colorScheme;
    return _isPresentationOpen
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: _toggleBlackout,
                icon: Icon(
                  _isBlackout
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: 18,
                ),
                tooltip: _isBlackout ? '검은 화면 해제 (B)' : '화면 끄기 (B)',
                color: _isBlackout ? cs.error : cs.onSurfaceVariant,
              ),
              FilledButton.icon(
                onPressed: _closePresentation,
                icon: const Icon(Icons.stop_rounded, size: 17),
                label: const Text('발표 종료'),
                style: FilledButton.styleFrom(
                  backgroundColor: cs.errorContainer,
                  foregroundColor: cs.onErrorContainer,
                ),
              ),
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '발표 설정',
                onPressed: slides.isEmpty ? null : _showPresentationSetup,
                icon: const Icon(Icons.settings_outlined, size: 18),
              ),
              FilledButton.icon(
                onPressed: slides.isEmpty ? null : _openPresentation,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('발표 시작'),
              ),
            ],
          );
  }
}

class _PanelResizeHandle extends StatelessWidget {
  const _PanelResizeHandle({
    required this.crossExtent,
    required this.color,
    required this.onDrag,
    this.axis = Axis.vertical,
  });

  final double crossExtent;
  final Color color;
  final ValueChanged<double> onDrag;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final isRowSplit = axis == Axis.vertical;
    return MouseRegion(
      cursor: isRowSplit
          ? SystemMouseCursors.resizeRow
          : SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: isRowSplit
            ? (details) => onDrag(details.delta.dy)
            : null,
        onHorizontalDragUpdate: isRowSplit
            ? null
            : (details) => onDrag(details.delta.dx),
        child: SizedBox(
          height: isRowSplit ? crossExtent : null,
          width: isRowSplit ? null : crossExtent,
          child: Center(
            child: Container(
              width: isRowSplit ? 72 : 4,
              height: isRowSplit ? 4 : 72,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 발표 단축키를 받을지. 다이얼로그·메뉴가 없고, 발표 중이거나 발표 보기 탭이 보일 때만 받는다.
/// 편집 탭에서는 발표 전에 키를 가로채지 않는다.
@visibleForTesting
bool presenterKeysActive({
  required bool isCurrentRoute,
  required bool isPresentationOpen,
  required bool isPresenterTab,
}) => isCurrentRoute && (isPresentationOpen || isPresenterTab);

@visibleForTesting
double clampSplitRatioForLayout({
  required double ratio,
  required double available,
  required double firstMin,
  required double secondMin,
  required double minRatioMin,
  required double minRatioMax,
  required double maxRatioMin,
  required double maxRatioMax,
}) {
  if (available <= 0) return ratio.clamp(0.0, 1.0).toDouble();
  final hasRoomForMinimums = available >= firstMin + secondMin;
  final minRatio = !hasRoomForMinimums
      ? 0.0
      : (firstMin / available).clamp(minRatioMin, minRatioMax);
  final maxRatio = !hasRoomForMinimums
      ? 1.0
      : (1 - secondMin / available).clamp(maxRatioMin, maxRatioMax);
  return ratio.clamp(minRatio, maxRatio).toDouble();
}

// ── ResizableColumnSplit ──────────────────────────────────────────────────
// 발표·콘티 열과 검색 열 사이를 가로로 드래그해 너비를 나눈다.

class _ResizableColumnSplit extends StatelessWidget {
  const _ResizableColumnSplit({
    required this.ratio,
    required this.onRatioChanged,
    required this.first,
    required this.second,
    required this.isSecondCollapsed,
    required this.collapsedSecond,
  });

  final double ratio;
  final ValueChanged<double> onRatioChanged;
  final Widget first;
  final Widget second;
  final bool isSecondCollapsed;
  final Widget collapsedSecond;

  static const double _dividerWidth = 18;
  static const double _minColumnWidth = 280;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    if (isSecondCollapsed) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: first),
          const SizedBox(width: 20),
          collapsedSecond,
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = (constraints.maxWidth - _dividerWidth)
            .clamp(0.0, double.infinity)
            .toDouble();
        final r = clampSplitRatioForLayout(
          ratio: ratio,
          available: available,
          firstMin: _minColumnWidth,
          secondMin: _minColumnWidth,
          minRatioMin: 0.2,
          minRatioMax: 0.5,
          maxRatioMin: 0.5,
          maxRatioMax: 0.8,
        );
        final firstWidth = available * r;
        final secondWidth = available - firstWidth;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: firstWidth, child: first),
            _PanelResizeHandle(
              crossExtent: _dividerWidth,
              axis: Axis.horizontal,
              color: cs.outlineVariant,
              onDrag: (delta) {
                if (available <= 0) return;
                final next = clampSplitRatioForLayout(
                  ratio: r + delta / available,
                  available: available,
                  firstMin: _minColumnWidth,
                  secondMin: _minColumnWidth,
                  minRatioMin: 0.2,
                  minRatioMax: 0.5,
                  maxRatioMin: 0.5,
                  maxRatioMax: 0.8,
                );
                onRatioChanged(next);
              },
            ),
            SizedBox(width: secondWidth, child: second),
          ],
        );
      },
    );
  }
}

/// 앱 바 한 줄: 제목 · 편집/발표 보기 탭 · 파일 메뉴 · 업데이트 · 발표 동작.
/// 보관함 정보(곡 수·폴더·진행률)는 아래 [_StatusBar] 로 내렸다.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.tabs,
    required this.documentName,
    required this.onNewConti,
    required this.onSaveConti,
    required this.onLoadConti,
    required this.actions,
    required this.presentationButton,
    required this.isExporting,
    required this.onExportPresentation,
    required this.isImporting,
    required this.isBibleImporting,
    required this.onImportPressed,
    required this.onBibleImportPressed,
    required this.onImportPptPressed,
    required this.onImportSheetPressed,
    required this.onPasteSheetPressed,
    required this.onExportSongsPressed,
    required this.onImportSongsPressed,
    required this.onSyncPressed,
    required this.onExtractLogsPressed,
    required this.isCheckingUpdate,
    required this.hasUpdate,
    required this.onCheckUpdate,
    required this.onUndo,
  });

  final Widget tabs;
  final String? documentName;
  final VoidCallback? onNewConti;
  final VoidCallback onSaveConti;
  final VoidCallback onLoadConti;
  final List<Widget> actions;

  /// 발표 시작/종료. 앱 바가 좁아도 가로 스크롤 밖 오른쪽 끝에 늘 보인다.
  final Widget presentationButton;
  final bool isExporting;
  final VoidCallback onExportPresentation;
  final bool isImporting;
  final bool isBibleImporting;
  final VoidCallback onImportPressed;
  final VoidCallback onBibleImportPressed;
  final VoidCallback onImportPptPressed;
  final VoidCallback onImportSheetPressed;
  final VoidCallback onPasteSheetPressed;
  final VoidCallback onExportSongsPressed;
  final VoidCallback onImportSongsPressed;
  final VoidCallback onSyncPressed;
  final VoidCallback onExtractLogsPressed;
  final bool isCheckingUpdate;
  final bool hasUpdate;
  final VoidCallback onCheckUpdate;

  /// 마지막 편집 되돌리기(⌘/Ctrl+Z). null = 되돌릴 것 없음.
  final bool Function()? onUndo;

  PopupMenuItem<VoidCallback> _item(
    VoidCallback action,
    IconData icon,
    String title, {
    String? subtitle,
    bool enabled = true,
  }) {
    return PopupMenuItem(
      value: action,
      enabled: enabled,
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, size: 18),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final busy = isImporting || isBibleImporting || isExporting;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Icon(Icons.slideshow_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(
                      documentName ?? '예배 슬라이드',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 20),
                  tabs,
                  const SizedBox(width: 16),
                  // 매주 쓰는 것(위)과 처음 한 번·가끔 쓰는 것(구분선 아래)을 한 메뉴로.
                  PopupMenuButton<VoidCallback>(
                    tooltip: '파일 메뉴',
                    onSelected: (action) => action(),
                    itemBuilder: (context) => [
                      _item(
                        onNewConti ?? () {},
                        Icons.note_add_outlined,
                        '새 콘티',
                        enabled: onNewConti != null,
                      ),
                      _item(onLoadConti, Icons.folder_open_outlined, '콘티 불러오기'),
                      _item(onSaveConti, Icons.save_outlined, '콘티 저장'),
                      const PopupMenuDivider(),
                      _item(
                        onImportPptPressed,
                        Icons.slideshow_rounded,
                        'PPT · PDF 가져오기',
                        subtitle: 'PPT 는 고칠 수 있는 페이지로',
                      ),
                      _item(
                        onExportPresentation,
                        Icons.file_download_outlined,
                        isExporting ? 'PPTX 생성 중' : 'PPTX 내보내기',
                        enabled: !isExporting,
                      ),
                      _item(
                        onImportSheetPressed,
                        Icons.music_note_rounded,
                        '악보에서 가사 읽기',
                      ),
                      _item(
                        onPasteSheetPressed,
                        Icons.content_paste_rounded,
                        '악보 붙여넣기',
                        subtitle: '캡처·복사한 악보 그림',
                      ),
                      const PopupMenuDivider(),
                      _item(
                        onImportPressed,
                        Icons.folder_open_rounded,
                        isImporting ? '찬양 폴더 읽는 중' : '찬양 폴더 가져오기',
                        enabled: !isImporting,
                      ),
                      _item(
                        onBibleImportPressed,
                        Icons.menu_book_rounded,
                        isBibleImporting ? '성경 저장 중' : '성경 불러오기',
                        enabled: !isBibleImporting,
                      ),
                      _item(
                        onExportSongsPressed,
                        Icons.file_upload_outlined,
                        '곡 모음 내보내기',
                      ),
                      _item(
                        onImportSongsPressed,
                        Icons.file_download_outlined,
                        '곡 모음 가져오기',
                        subtitle: '같은 제목은 건너뜁니다',
                      ),
                      _item(
                        onSyncPressed,
                        Icons.sync_rounded,
                        '찬양·콘티 동기화',
                        subtitle: '구글 드라이브로 여러 PC',
                      ),
                      const PopupMenuDivider(),
                      _item(
                        onExtractLogsPressed,
                        Icons.description_outlined,
                        '로그 추출',
                      ),
                    ],
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: cs.outline),
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (busy)
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else
                            Icon(
                              Icons.folder_open_outlined,
                              size: 18,
                              color: cs.onSurface,
                            ),
                          const SizedBox(width: 6),
                          const Text(
                            '파일',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.expand_more_rounded,
                            size: 18,
                            color: cs.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: Platform.isMacOS ? '되돌리기 (⌘Z)' : '되돌리기 (Ctrl+Z)',
                    onPressed: onUndo == null ? null : () => onUndo!(),
                    icon: const Icon(Icons.undo_rounded, size: 18),
                  ),
                  PopupMenuButton<AppThemeKind>(
                    tooltip: '테마',
                    onSelected: setThemeKind,
                    icon: Icon(
                      Icons.palette_outlined,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                    itemBuilder: (_) => [
                      for (final k in AppThemeKind.values)
                        PopupMenuItem(
                          value: k,
                          height: 36,
                          child: Row(
                            children: [
                              Container(
                                width: 20,
                                height: 20,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: k.swatch,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: cs.outline),
                                ),
                                child: Icon(
                                  Icons.circle,
                                  size: 8,
                                  color: k.accent,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: Text(k.label)),
                              if (k == appThemeKind.value)
                                Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: cs.secondary,
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  if (!hasUpdate)
                    IconButton(
                      tooltip: '업데이트 확인',
                      onPressed: isCheckingUpdate ? null : onCheckUpdate,
                      color: cs.onSurfaceVariant,
                      icon: isCheckingUpdate
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  const SizedBox(width: 8),
                  ...actions,
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          presentationButton,
        ],
      ),
    );
  }
}

/// 맨 아래 한 줄: 보관함 정보와 가져오기 진행률, 버전.
class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.storedCount,
    required this.bibleVerseCount,
    required this.selectedFolder,
    required this.importStatusText,
    required this.importTotalCount,
    required this.importSavedCount,
    required this.packageInfo,
    required this.syncStatus,
    required this.onSyncPressed,
  });

  final int storedCount;
  final int bibleVerseCount;
  final String? selectedFolder;
  final String? importStatusText;
  final int importTotalCount;
  final int importSavedCount;
  final Future<PackageInfo> packageInfo;
  final ValueListenable<SyncStatus> syncStatus;
  final VoidCallback onSyncPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);
    final status = importStatusText == null
        ? null
        : importTotalCount > 0
        ? '$importStatusText  $importSavedCount / $importTotalCount'
        : importStatusText!;
    return SizedBox(
      height: 22,
      child: Row(
        children: [
          Text('곡 $storedCount', style: style),
          const SizedBox(width: 12),
          Text('성경 $bibleVerseCount절', style: style),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              status ?? selectedFolder ?? '찬양 폴더를 아직 가져오지 않았습니다',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: status == null
                  ? style
                  : style.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
            ),
          ),
          ValueListenableBuilder<SyncStatus>(
            valueListenable: syncStatus,
            builder: (context, sync, _) {
              if (!sync.enabled) return const SizedBox.shrink();
              final failed = sync.lastError != null;
              final label = sync.syncing
                  ? '동기화 중'
                  : failed
                  ? '동기화 실패'
                  : sync.warning != null
                  ? '동기화 확인 필요'
                  : sync.hasLocalChanges
                  ? '동기화 안 한 찬양 있음'
                  : sync.lastSyncAt == null
                  ? '동기화'
                  : '동기화 ${syncAgo(sync.lastSyncAt!)}';
              final color = failed ? cs.error : cs.onSurfaceVariant;
              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Tooltip(
                  message: sync.lastError ?? sync.warning ?? sync.folder!,
                  child: InkWell(
                    onTap: onSyncPressed,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: Row(
                      children: [
                        Icon(
                          failed
                              ? Icons.sync_problem_rounded
                              : Icons.sync_rounded,
                          size: 13,
                          color: color,
                        ),
                        const SizedBox(width: 4),
                        Text(label, style: style.copyWith(color: color)),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          FutureBuilder<PackageInfo>(
            future: packageInfo,
            builder: (context, snapshot) => Text(
              snapshot.hasData ? 'v${snapshot.data!.version}' : '',
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}

/// 콘티 항목 종류(성경·빈 페이지·이미지). 찬양은 기본이라 표시하지 않는다.
class _KindTag extends StatelessWidget {
  const _KindTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: cs.outline),
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 가사 상자를 넘는 페이지가 있다는 빨간 표시('넘침 2'). 발표는 막지 않고 알리기만 한다.
class _OverflowChip extends StatelessWidget {
  const _OverflowChip(this.label, {this.tooltip});

  final String label;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chip = Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: cs.onErrorContainer,
        ),
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip!, child: chip);
  }
}

/// 발표 보기 머리줄 켜기/끄기 칩('코드 보기'·'싱어 코드'). 포커스를 안 가져간다 — 발표 단축키가 그대로 돈다.
class _ToggleChip extends StatelessWidget {
  const _ToggleChip({
    required this.label,
    required this.tooltip,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String tooltip;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: Tooltip(
        message: tooltip,
        child: FilterChip(
          label: Text(label),
          selected: value,
          showCheckmark: true,
          visualDensity: VisualDensity.compact,
          labelStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
          onSelected: onChanged,
        ),
      ),
    );
  }
}

// ── StagingPanel ──────────────────────────────────────────────────────────

class _StagingPanel extends StatelessWidget {
  const _StagingPanel({
    required this.slides,
    required this.itemPages,
    required this.lines,
    required this.pageAt,
    required this.previewSlide,
    required this.selectedPages,
    required this.expandedItems,
    required this.onTogglePages,
    required this.onSelectPage,
    required this.onEditPage,
    required this.onDeletePage,
    required this.stagingItems,
    required this.selectedUid,
    required this.selectedUids,
    required this.backgrounds,
    required this.onEditBackground,
    required this.onOffering,
    required this.onSongBackground,
    required this.onSongOffering,
    required this.onToggleSong,
    required this.onUnbindSong,
    required this.bindReject,
    required this.onBindSongs,
    required this.unitCount,
    required this.songs,
    required this.pageLabels,
    required this.songFocus,
    required this.songFocusUid,
    required this.onEditText,
    required this.onOpenSource,
    required this.onReloadSource,
    required this.onRemove,
    required this.onDropSong,
    required this.rows,
    required this.onRowDrop,
    required this.rejectOf,
    required this.onEndDrop,
    required this.onCreateGroup,
    required this.onToggleGroup,
    required this.onRenameGroup,
    required this.onAddSubGroup,
    required this.moveTargetsFor,
    required this.editingGroupKey,
    required this.editingNew,
    required this.onCommitName,
    required this.onCancelEdit,
    required this.onCreateSubGroup,
    required this.onUngroup,
    required this.onDeleteGroup,
    required this.onMoveGroup,
    required this.onEditGroupStyle,
    this.groupStyles = const {},
    this.missingBgm = const {},
    this.flashUids = const {},
    required this.onImportText,
    required this.onSelect,
    required this.isCollapsed,
    required this.onToggleCollapsed,
    required this.onNewConti,
    required this.onSaveConti,
    required this.onLoadConti,
    required this.onAddBlank,
    this.pageTemplates = const [],
    required this.onTranspose,
    this.overflowCounts = const {},
    this.contiName,
  });

  final List<({int uid, StagingItem item})> stagingItems;

  final List<_SlideInfo> slides;
  // 항목 uid → 보이는 페이지(슬라이드 번호)
  final Map<int, List<int>> itemPages;
  // 화면에 그릴 줄(행 + 펼친 항목의 페이지)
  final List<_ContiLine> lines;
  // 줄이 실제로 보일 때만 부른다
  final SlidePageData Function(int slide) pageAt;
  // 큰 미리보기에 뜬 페이지(없으면 -1)와 고른 페이지들
  final int previewSlide;
  final Set<int> selectedPages;
  final Set<int> expandedItems;
  final ValueChanged<int> onTogglePages;
  final ValueChanged<int> onSelectPage;
  final ValueChanged<int> onEditPage;
  final ValueChanged<int> onDeletePage;

  /// 이어진 저장본 이름. 없으면 머리줄 보조 줄이 없다.
  final String? contiName;

  /// 항목 uid → 가사 상자를 넘는 페이지 수. 0 인 항목은 없다.
  final Map<int, int> overflowCounts;
  final int? selectedUid;
  // 다중 선택된 항목(강조·끌기 한 덩어리). 하나만 골랐으면 selectedUid 하나.
  final Set<int> selectedUids;
  // 항목별 배경 오버라이드. 키가 있는 항목만 전역 배경 대신 이 배경으로 나간다.
  final Map<int, SlideBackground> backgrounds;
  final ValueChanged<int> onEditBackground;
  // 찬양(또는 빈 페이지)을 헌금송 배경으로 표시
  final ValueChanged<int> onOffering;
  // 곡 묶음 줄: 조각 모두에 배경·헌금송 걸기, 펼치기·접기, 묶음 풀기
  final ValueChanged<ContiSongRun> onSongBackground;
  final ValueChanged<ContiSongRun> onSongOffering;
  final ValueChanged<ContiSongRun> onToggleSong;
  final ValueChanged<ContiSongRun> onUnbindSong;
  // '한 곡으로 묶기'를 못 하는 이유(null = 할 수 있음)
  final SongBindReject? bindReject;
  final VoidCallback onBindSongs;
  // 화면에 보일 개수(곡 묶음 = 1)와 묶음 조각마다의 쪽 표시
  final int unitCount;
  final List<ContiSongRun> songs;
  final Map<int, String> pageLabels;
  // 묶기·풀기 뒤 포커스를 받을 줄
  final FocusNode songFocus;
  final int? songFocusUid;
  final ValueChanged<int> onEditText;
  // PPT 항목: 원본을 PowerPoint 등으로 열어 고치기 / 원본에서 다시 굽기
  final ValueChanged<int> onOpenSource;
  final ValueChanged<int> onReloadSource;
  // 코드 있는 곡 항목의 조 칩 → 조 바꾸기 팝오버.
  final void Function(int uid, int transpose, ChordAccidental accidental)
  onTranspose;
  final ValueChanged<Set<int>> onRemove;
  // 찬양 검색 목록에서 끌어 온 곡 (콘티 맨 끝에 담는다)
  final ValueChanged<PraiseSong> onDropSong;
  // 폴더 트리 행(그룹 머리 + 항목). 행마다 끌어 놓을 수 있다.
  final List<ContiRow> rows;
  // 행 [rowIndex] 의 위/아래 절반에 끌어 놓은 것(찬양·성경 절·콘티 항목·그룹째)
  final void Function(Object data, int rowIndex, ContiDropZone zone) onRowDrop;
  final ContiDropReject? Function(Object data, int rowIndex, ContiDropZone zone)
  rejectOf;
  // 목록 아래 빈 자리에 놓은 것 = 맨 끝
  final void Function(Object data) onEndDrop;
  final VoidCallback onCreateGroup;
  final ValueChanged<String> onToggleGroup;
  // 그룹 머리 ⋯ 메뉴. startUid = 그 그룹 첫 항목 uid(빈 그룹은 -1).
  final void Function(String name, int startUid) onRenameGroup;
  final void Function(String name, int startUid) onCreateSubGroup;
  // 머리줄 `+`: 빈 하위 그룹을 바로 만든다. 이름 인라인 편집 상태는 페이지가 들고 있다.
  final void Function(String name, int startUid) onAddSubGroup;
  final List<ContiMoveTarget> Function(ContiHeaderRow header) moveTargetsFor;
  final String? editingGroupKey;
  final bool editingNew;
  final void Function(String name, int startUid, String text) onCommitName;
  final VoidCallback onCancelEdit;
  final void Function(String name, int startUid) onUngroup;
  final void Function(String name, int startUid) onDeleteGroup;
  final void Function(String name, int startUid, int delta) onMoveGroup;
  // 그룹 ⋯ 메뉴 '배경·음악 설정…'
  final void Function(String name, int startUid) onEditGroupStyle;
  // 그룹 경로 → 직접 지정한 배경·음악(머리줄 아이콘). 파일 없는 음악 경로는 missingBgm.
  final Map<String, GroupStyle> groupStyles;
  final Set<String> missingBgm;
  // 방금 끌어 담은 항목(잠깐 강조)
  final Set<int> flashUids;
  // 콘티 글을 붙여 넣어 곡을 한꺼번에 담기
  final VoidCallback onImportText;
  final ValueChanged<ContiItemRow> onSelect;
  final bool isCollapsed;
  final VoidCallback onToggleCollapsed;
  final VoidCallback onNewConti;
  final VoidCallback onSaveConti;
  final VoidCallback onLoadConti;
  final ValueChanged<_AddPage> onAddBlank;
  final List<PageTemplate> pageTemplates;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 찬양 검색 목록에서 끈 곡을 받는다. 타입이 PraiseSong 이라 발표 보기 썸네일
    // 끌기(_ThumbDrag)·콘티 순서 바꾸기와 섞이지 않는다. 놓은 자리와 상관없이 맨 끝에 담는다.
    return DragTarget<PraiseSong>(
      onAcceptWithDetails: (details) => onDropSong(details.data),
      builder: (context, candidates, _) {
        final card = _buildCard(context, cs);
        if (candidates.isEmpty) return card;
        return Container(
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: cs.primary, width: 2),
            borderRadius: BorderRadius.circular(AppRadius.panel),
          ),
          child: card,
        );
      },
    );
  }

  bool _isFreePage(({int uid, StagingItem item}) e) =>
      e.item is ImageStagingItem && backgrounds[e.uid]?.isFreePage == true;

  /// 종류 태그. 곡은 null.
  String? _kindOf(({int uid, StagingItem item}) e) => switch (e.item) {
    BibleStagingItem() => '성경',
    ImageStagingItem() => _isFreePage(e) ? '편집' : '이미지',
    BlankStagingItem(:final media) => switch (media?.kind) {
      MediaKind.video => '동영상',
      MediaKind.audio => '음악',
      MediaKind.youtube => '유튜브',
      null => backgrounds[e.uid]?.isSermon == true ? '설교 제목' : '빈 페이지',
    },
    SongStagingItem() => null,
  };

  /// 태그 옆 이름. 미디어의 label 은 '[동영상] 이름' 인데 종류는 태그에 있으니 이름만.
  static String _nameOf(StagingItem item) => switch (item) {
    BlankStagingItem(media: final media?) => media.label.substring(
      media.label.indexOf('] ') + 2,
    ),
    BlankStagingItem() => '',
    _ => item.displayTitle,
  };

  /// 둘째 줄. 편집 페이지는 글 상자·도형 글, 없으면 그림·도형 수.
  String _previewOf(({int uid, StagingItem item}) e) {
    if (!_isFreePage(e)) return e.item.previewText;
    final elements = backgrounds[e.uid]!.pageElements!;
    final texts = [
      for (final e in flatElements(elements))
        if (e is PageTextElement && e.text.trim().isNotEmpty)
          e.text.trim().replaceAll('\n', ' '),
    ];
    if (texts.isNotEmpty) return texts.join(' · ');
    final shapes = elements.whereType<PageShapeElement>().length;
    final tables = elements.whereType<PageTableElement>().length;
    final clocks = elements.whereType<PageClockElement>().length;
    return [
      '그림 ${elements.whereType<PageImageElement>().length}장',
      if (shapes > 0) '도형 $shapes개',
      if (tables > 0) '표 $tables개',
      if (clocks > 0) '시계·타이머 $clocks개',
    ].join(' · ');
  }

  Widget _ordinal(ColorScheme cs, int n, int total, {required bool isSong}) =>
      Tooltip(
        message: isSong
            ? '같은 이름 항목 $total개 중 $n번째예요. 나뉜 곡이면 함께 고른 뒤 위의 '
                  "'한 곡으로 묶기'를 누르세요"
            : '같은 이름 항목 $total개 중 $n번째 (나누기·복사로 생길 수 있음)',
        child: Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            '$n/$total',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );

  Widget _overflowChip(int count) => _OverflowChip(
    '넘침 $count',
    tooltip:
        '가사 상자를 넘는 페이지가 $count장 있습니다. '
        '페이지를 나누거나 글자 크기를 줄여 주세요.',
  );

  void _openTranspose(BuildContext context, int uid, PraiseSong song) =>
      showDialog<void>(
        context: context,
        builder: (dialogContext) => ChordTransposeDialog(
          song: song,
          onEditKey: () {
            Navigator.of(dialogContext).pop();
            onEditText(uid);
          },
          onChanged: (n, acc) => onTranspose(uid, n, acc),
        ),
      );

  // 설교 제목 페이지는 헌금송 배경을 걸면 글꼴·색이 사라지므로 뺀다.
  bool _canOffer(({int uid, StagingItem item}) e) =>
      e.item is SongStagingItem ||
      (e.item is BlankStagingItem && backgrounds[e.uid]?.isSermon != true);

  /// 항목 하나의 ⋯ 메뉴. [piece] = 곡 묶음의 조각 줄(문구만 다르다).
  List<ContiSongMenuItem?> _itemMenu(
    ({int uid, StagingItem item}) e, {
    bool piece = false,
    VoidCallback? transpose,
  }) {
    final (:uid, :item) = e;
    final background = backgrounds[uid];
    final isSermon = background?.isSermon == true;
    final isFreePage = _isFreePage(e);
    return [
      if (item is ImageStagingItem && !isFreePage) ...[
        if (item.sourcePath != null) ...[
          (label: '원본 열어 수정', onTap: () => onOpenSource(uid)),
          (label: '원본에서 다시 불러오기', onTap: () => onReloadSource(uid)),
        ],
      ] else
        (
          label: isFreePage
              ? '슬라이드 편집'
              : piece && !isSermon
              ? '이 조각 내용 수정'
              : '내용 수정',
          onTap: () => onEditText(uid),
        ),
      if (transpose != null) (label: '조 바꾸기…', onTap: transpose),
      if (_canOffer(e))
        (
          label: background?.isOffering == true
              ? '헌금송 높낮이·디자인 수정'
              : piece
              ? '이 조각만 헌금송으로 표시'
              : '헌금송으로 표시',
          onTap: () => onOffering(uid),
        ),
      (
        label: isSermon
            ? '설교 제목 디자인 수정'
            : piece
            ? '이 조각만 배경 바꾸기'
            : '배경 바꾸기',
        onTap: () => onEditBackground(uid),
      ),
      null,
      (label: piece ? '이 조각만 제거' : '제거', onTap: () => onRemove({uid})),
    ];
  }

  /// 줄(항목 [own], 곡 줄이면 조각 전부)을 끌 때 실리는 것과 끌기 그림 글자. 고른 줄을 끌면 고른 전부가
  /// 간다. 단 고른 것이 그 조각의 곡 하나뿐이면 조각만 간다([song] = 조각이 든 곡).
  ({ContiRowDrag data, String title}) _dragOf(
    List<int> own,
    String title, {
    ContiSongRun? song,
  }) {
    final all =
        selectedUids.length > own.length &&
        selectedUids.containsAll(own) &&
        !(song != null && setEquals(selectedUids, song.uids.toSet()));
    if (!all) {
      return (
        data: ContiRowDrag(own.first, uids: own.length > 1 ? own : null),
        title: title,
      );
    }
    final uids = [
      for (final e in stagingItems)
        if (selectedUids.contains(e.uid)) e.uid,
    ];
    final units = songs
        .where((s) => selectedUids.containsAll(s.uids))
        .fold(uids.length, (n, s) => n - s.uids.length + 1);
    return (data: ContiRowDrag(own.first, uids: uids), title: '항목 $units개');
  }

  /// 항목들 [uids] 의 첫 페이지 미리보기. 보이는 페이지가 없으면 빈 칸.
  Widget _thumb(ColorScheme cs, Iterable<int> uids) {
    final first = uids.expand((u) => itemPages[u] ?? const <int>[]).firstOrNull;
    return first == null
        ? ColoredBox(
            color: cs.surfaceContainerHighest,
            child: Icon(
              Icons.visibility_off_outlined,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
          )
        : ConsoleSlideView(data: pageAt(first));
  }

  static const _noPages = '보이는 쪽 없음';

  /// 페이지가 아래에 펼쳐진 줄·페이지 줄에서 '뒤'는 그 페이지들 다음이라 선 대신 글로 알린다.
  static ContiSongMark _afterMark(String title) => (
    top: false,
    line: false,
    indent: 0,
    chip: '뒤에 놓기',
    message: "'$title' 뒤에 놓기",
  );

  /// 펼친 항목의 페이지 한 줄.
  Widget _pageLine(ColorScheme cs, _ContiLine line) {
    final row = rows[line.row] as ContiItemRow;
    final index = line.slide!;
    final slide = slides[index];
    final title =
        '${_PraiseHomePageState._itemTitle(stagingItems[row.index].item)} ${line.page}쪽';
    final texts = [
      for (final t in slide.mainText.split('\n'))
        if (t.trim().isNotEmpty) t.trim(),
    ];
    return contiIndent(
      cs,
      row.depth,
      Padding(
        key: ValueKey('page:${_PraiseHomePageState._slideInfoKey(slide)}'),
        padding: const EdgeInsets.only(left: 20),
        child: ContiInsertTarget(
          groupPath: row.group,
          rejectOf: (data, _) => rejectOf(data, line.row, ContiDropZone.after),
          songMark: (_, _) => _afterMark(title),
          onDrop: (data, _) => onRowDrop(data, line.row, ContiDropZone.after),
          child: ContiSongLine(
            number: line.page,
            thumb: ConsoleSlideView(data: pageAt(index)),
            current: index == previewSlide,
            head: (_) => [
              _title(
                texts.firstOrNull ??
                    (slide.imagePath != null ? '${line.page}쪽' : '빈 페이지'),
              ),
            ],
            preview: texts.skip(1).join(' '),
            title: title,
            menuTooltip: '페이지 메뉴',
            menu: [
              (label: '이 페이지 수정', onTap: () => onEditPage(index)),
              (label: '이 페이지 삭제', onTap: () => onDeletePage(index)),
            ],
            selected: selectedPages.contains(index),
            flash: false,
            onTap: () => onSelectPage(index),
            semanticLabel: title,
          ),
        ),
      ),
    );
  }

  /// 묶음이 아닌 평범한 항목 한 줄.
  Widget _itemLine(
    BuildContext context,
    ContiItemRow row,
    ValueNotifier<bool> dragging,
    ({int n, int total})? ordinal,
  ) {
    final cs = Theme.of(context).colorScheme;
    final entry = stagingItems[row.index];
    final (:uid, :item) = entry;
    final title = _PraiseHomePageState._itemTitle(item);
    final pages = itemPages[uid] ?? const [];
    final drag = _dragOf([uid], title);
    return ContiRowDraggable(
      data: drag.data,
      title: drag.title,
      dragging: dragging,
      child: ContiSongLine(
        number: row.number,
        arrow: pages.length > 1
            ? ContiSongArrow(
                title: title,
                count: pages.length,
                pages: true,
                expanded: expandedItems.contains(uid),
                onToggle: () => onTogglePages(uid),
              )
            : null,
        thumb: _thumb(cs, [uid]),
        focusNode: songFocusUid == uid ? songFocus : null,
        head: (narrow) => _itemHead(context, entry, ordinal, narrow),
        preview: pages.isEmpty ? _noPages : _previewOf(entry),
        // 송폼 요약 `Intro·V1·C ×2` — 보일 라벨이 없으면 줄도 없다.
        form: item is SongStagingItem ? _formSummary(item.song) : '',
        title: title,
        menuTooltip: '항목 메뉴',
        menu: _itemMenu(entry),
        selected: selectedUids.contains(uid),
        flash: flashUids.contains(uid),
        onTap: () => onSelect(row),
        semanticLabel: '${row.number}번, $title',
      ),
    );
  }

  /// 곡 묶음 줄([ContiSongRow]) 또는 펼친 묶음의 조각 줄.
  Widget _songRow(
    BuildContext context,
    ContiItemRow row,
    int rowIndex,
    ValueNotifier<bool> dragging,
    ({int n, int total})? ordinal,
  ) {
    final cs = Theme.of(context).colorScheme;
    final song = row.song!;
    final title = _PraiseHomePageState._itemTitle(
      songTitleEntry(song, stagingItems).item,
    );
    return contiIndent(
      cs,
      row.depth,
      ContiInsertTarget(
        key: row is ContiSongRow
            ? ValueKey('song:${row.uid}')
            : ValueKey(row.uid),
        groupPath: row.group,
        rejectOf: (data, zone) => rejectOf(data, rowIndex, zone),
        songMark: (data, zone) =>
            row is! ContiSongRow &&
                zone == ContiDropZone.after &&
                (itemPages[row.uid]?.length ?? 0) > 1
            ? _afterMark(title)
            : contiSongMark(row, data, zone, title),
        onDrop: (data, zone) => onRowDrop(data, rowIndex, zone),
        child: row is ContiSongRow
            ? _songLine(context, cs, row, title, dragging, ordinal)
            : _pieceLine(context, cs, row, title, dragging),
      ),
    );
  }

  /// 일반 항목 줄의 첫 줄(태그·배지·이름·칩).
  List<Widget> _itemHead(
    BuildContext context,
    ({int uid, StagingItem item}) entry,
    ({int n, int total})? ordinal,
    bool narrow,
  ) {
    final cs = Theme.of(context).colorScheme;
    final (:uid, :item) = entry;
    final background = backgrounds[uid];
    return [
      if (_kindOf(entry) case final kind?) _KindTag(kind),
      // 편집 페이지는 늘 배경을 갖고 있어 표시가 뜻이 없다.
      if (background != null && !_isFreePage(entry))
        _BackgroundBadge(background: background),
      ContiHeadTitle(child: _title(_nameOf(item))),
      if (ordinal case (:final n, :final total))
        _ordinal(cs, n, total, isSong: item is SongStagingItem),
      if (item is SongStagingItem && item.song.hasChords)
        ChordKeyChip(
          song: item.song,
          onTap: () => _openTranspose(context, uid, item.song),
        ),
      if (overflowCounts[uid] case final count?)
        _songOverflow(cs, count, narrow),
    ];
  }

  static const _titleStyle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );

  Text _title(String text) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: _titleStyle,
  );

  /// 넘침 표시. 좁은 줄에서는 같은 툴팁의 경고 아이콘만.
  Widget _songOverflow(ColorScheme cs, int count, bool narrow) => narrow
      ? Tooltip(
          message: '가사 상자를 넘는 페이지가 $count장 있습니다.',
          child: Icon(Icons.warning_amber_rounded, size: 16, color: cs.error),
        )
      : _overflowChip(count);

  Widget _songLine(
    BuildContext context,
    ColorScheme cs,
    ContiSongRow row,
    String title,
    ValueNotifier<bool> dragging,
    ({int n, int total})? ordinal,
  ) {
    final song = row.song!;
    final uids = song.uids;
    final pieces = stagingItems.sublist(song.start, song.end);
    final first = songTitleEntry(song, stagingItems);
    final firstSong = switch (first.item) {
      SongStagingItem(:final song) => song,
      _ => null,
    };
    final songPieces = [
      for (final e in pieces)
        if (e.item case SongStagingItem(:final song)) (uid: e.uid, song: song),
    ];
    final same = [
      for (final e in songPieces)
        if (_isSameSong(e.song, firstSong!)) e,
    ];
    final chords = same.where((e) => e.song.hasChords).firstOrNull;
    final mixedKey =
        {
          for (final e in same)
            (e.song.chordKey, e.song.chordTranspose, e.song.chordAccidental),
        }.length >
        1;
    final hidden = songPieces.fold(
      0,
      (n, e) => n + hiddenChordPageCount(e.song.chordLyrics, e.song.lyrics),
    );
    final overflow = uids.fold(0, (n, u) => n + (overflowCounts[u] ?? 0));
    // 끼운 것의 종류(둘째 줄 앞 '성경·편집 포함'). 빈 페이지는 적지 않는다.
    final kinds = firstSong == null
        ? const <String>{}
        : {
            for (final e in pieces)
              ?switch (e.item) {
                SongStagingItem(:final song) =>
                  _isSameSong(song, firstSong) ? null : '다른 곡',
                _ => _kindOf(e) == '빈 페이지' ? null : _kindOf(e),
              },
          };
    final backgroundUids = songBackgroundUids(song, stagingItems, backgrounds);
    final offeringUids = songOfferingUids(song, stagingItems, backgrounds);
    final shown = {for (final u in backgroundUids) backgrounds[u]};
    final isOffering = offeringUids.any(
      (u) => backgrounds[u]?.isOffering == true,
    );
    final drag = _dragOf(uids, title);
    final onlySong = songPieces.length == 1 ? songPieces.single.uid : null;

    Future<void> transpose() async {
      if (mixedKey &&
          !await confirmMixedSong(
            context,
            title: '곡 전체 조 바꾸기',
            message: '조각마다 조가 달라요. 바꾸면 모두 같은 조가 되고, 되돌리기로 돌아오지 않습니다.',
          )) {
        return;
      }
      if (context.mounted) _openTranspose(context, chords!.uid, chords.song);
    }

    return ContiRowDraggable(
      data: drag.data,
      title: drag.title,
      dragging: dragging,
      child: ContiSongLine(
        number: row.number,
        arrow: ContiSongArrow(
          title: title,
          count: uids.length,
          expanded: row.expanded,
          onToggle: () => onToggleSong(song),
          focusNode: songFocusUid == row.uid ? songFocus : null,
        ),
        thumb: _thumb(cs, uids),
        head: (narrow) => [
          if (firstSong == null) _KindTag(_kindOf(first)!),
          if (!narrow)
            if (shown.length > 1)
              const Padding(
                padding: EdgeInsets.only(right: 6),
                child: SongMixedChip(
                  '배경 섞임',
                  tooltip: '조각마다 배경이 달라요. 펼치면 볼 수 있어요',
                ),
              )
            else if (shown.firstOrNull case final background?)
              _BackgroundBadge(background: background),
          _title(firstSong == null ? _nameOf(first.item) : title),
          if (ordinal case (:final n, :final total))
            _ordinal(cs, n, total, isSong: firstSong != null),
          if (chords != null && !narrow)
            if (mixedKey)
              SongMixedChip(
                '조 섞임',
                tooltip: '조각마다 조가 달라요. 눌러서 하나로 맞출 수 있어요',
                onTap: transpose,
              )
            else
              // 어긋난 코드 수는 아래에서 조각을 합쳐 따로 보이므로 칩 자체에는 안 뜨게 한다.
              ChordKeyChip(
                song: chords.song.copyWith(
                  lyrics: stripChords(chords.song.chordLyrics!),
                ),
                onTap: transpose,
              ),
          if (hidden > 0 && !narrow) ChordCheckChip(count: hidden),
          if (overflow > 0) _songOverflow(cs, overflow, narrow),
        ],
        preview: [
          if (kinds.isNotEmpty) '${kinds.join('·')} 포함',
          if (_previewOf(first) case final text when text.isNotEmpty) text,
        ].join(' · '),
        form: [
          for (final e in songPieces)
            if (_formSummary(e.song) case final text when text.isNotEmpty) text,
        ].join('·'),
        title: title,
        menu: [
          (
            label: row.expanded ? '조각 접기' : '조각 펼치기',
            onTap: () => onToggleSong(song),
          ),
          if (onlySong != null)
            (label: '내용 수정', onTap: () => onEditText(onlySong)),
          if (chords != null) (label: '조 바꾸기…', onTap: transpose),
          if (offeringUids.isNotEmpty)
            (
              label: isOffering ? '헌금송 높낮이·디자인 수정' : '헌금송으로 표시',
              onTap: () => onSongOffering(song),
            ),
          if (backgroundUids.isNotEmpty)
            (label: '곡 전체 배경 바꾸기', onTap: () => onSongBackground(song)),
          null,
          (label: '묶음 풀기', onTap: () => onUnbindSong(song)),
          (label: '곡 전체 제거', onTap: () => onRemove(uids.toSet())),
        ],
        selected: selectedUids.containsAll(uids),
        flash: !row.expanded && uids.any(flashUids.contains),
        onTap: () => onSelect(row),
        semanticLabel:
            '${row.number}번, $title, 조각 ${uids.length}개로 된 곡, '
            '${row.expanded ? '펼침' : '접힘'}',
      ),
    );
  }

  Widget _pieceLine(
    BuildContext context,
    ColorScheme cs,
    ContiItemRow row,
    String title,
    ValueNotifier<bool> dragging,
  ) {
    final run = row.song!;
    final entry = stagingItems[row.index];
    final (:uid, :item) = entry;
    final label = pageLabels[uid] ?? '';
    final kind = _kindOf(entry);
    final titleSong = switch (songTitleEntry(run, stagingItems).item) {
      SongStagingItem(:final song) => song,
      _ => null,
    };
    final song = switch (item) {
      SongStagingItem(:final song) => song,
      _ => null,
    };
    final otherSong =
        song != null && !(titleSong != null && _isSameSong(song, titleSong));
    // 제목과 같은 곡이면 쪽 표시만, 아니면 종류·이름.
    final name = song != null && !otherSong ? '' : _nameOf(item);
    final hidden = song == null
        ? 0
        : hiddenChordPageCount(song.chordLyrics, song.lyrics);
    final overflow = overflowCounts[uid] ?? 0;
    final background = _isFreePage(entry) ? null : backgrounds[uid];
    final canTranspose = otherSong && song.hasChords;
    void transpose() => _openTranspose(context, uid, song!);
    final drag = _dragOf([uid], '$title $label', song: run);
    return ContiRowDraggable(
      data: drag.data,
      title: drag.title,
      dragging: dragging,
      child: ContiSongLine(
        thumb: _thumb(cs, [uid]),
        head: (narrow) => [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Tooltip(message: '이 곡 안에서 센 쪽 번호예요', child: _title(label)),
          ),
          if (kind != null) _KindTag(kind),
          if (background != null && !narrow)
            _BackgroundBadge(background: background),
          if (name.isNotEmpty) _title(name),
          if (canTranspose && !narrow)
            ChordKeyChip(song: song, onTap: transpose)
          else if (hidden > 0 && !narrow)
            ChordCheckChip(count: hidden),
          if (overflow > 0) _songOverflow(cs, overflow, narrow),
        ],
        preview: _previewOf(entry),
        title: '$title $label',
        menu: _itemMenu(
          entry,
          piece: true,
          transpose: canTranspose ? transpose : null,
        ),
        selected: selectedUids.contains(uid),
        flash: flashUids.contains(uid),
        onTap: () => onSelect(row),
        semanticLabel: [
          '$title 조각 ${row.index - run.start + 1}',
          label,
          ?kind,
          if (name.isNotEmpty) name,
        ].join(', '),
      ),
    );
  }

  /// 미리보기 페이지의 줄. 펼쳐져 있지 않으면 그 항목(접힌 곡 묶음)의 줄.
  int? _revealIndex() {
    final page = lines.indexWhere((l) => l.slide == previewSlide);
    if (page >= 0) return page;
    final item = lines.indexWhere(
      (l) => switch (rows[l.row]) {
        ContiSongRow(:final song, :final expanded) =>
          !expanded && song!.uids.contains(selectedUid),
        ContiItemRow(:final uid) => uid == selectedUid,
        _ => false,
      },
    );
    return item < 0 ? null : item;
  }

  Widget _buildCard(BuildContext context, ColorScheme cs) {
    // n/m 은 줄 단위로 센다(곡 묶음 = 한 줄, 조각에는 안 단다). 줄의 첫 항목 번호 → n/m.
    final songAt = {for (final song in songs) song.start: song};
    final unitStarts = <int>[];
    for (var i = 0; i < stagingItems.length; i = songAt[i]?.end ?? i + 1) {
      unitStarts.add(i);
    }
    final unitOrdinals = sameTitleOrdinals([
      for (final i in unitStarts)
        switch (songAt[i] == null
            ? stagingItems[i].item
            : songTitleEntry(songAt[i]!, stagingItems).item) {
          BlankStagingItem() => '',
          final item => item.displayTitle,
        },
    ]);
    final ordinals = {
      for (final (k, i) in unitStarts.indexed) i: ?unitOrdinals[k],
    };
    // 좁은 패널에서도 넘치지 않게 아이콘 버튼 기본 48px 탭 타깃을 32px로 줄인다.
    // (그러지 않으면 저장/불러오기 버튼이 오른쪽으로 잘려 사라진다)
    final compactIcon = IconButton.styleFrom(
      minimumSize: const Size(32, 32),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    if (isCollapsed) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '예배 콘티',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ),
              Text(
                '$unitCount개',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
              IconButton(
                icon: const Icon(Icons.expand_more_rounded),
                iconSize: 18,
                tooltip: '예배 콘티 펼치기',
                color: cs.onSurfaceVariant,
                visualDensity: VisualDensity.compact,
                onPressed: onToggleCollapsed,
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '콘티 순서',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    '$unitCount개',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<_AddPage>(
                    icon: const Icon(Icons.add_box_outlined, size: 18),
                    tooltip: '새 페이지 추가',
                    style: compactIcon,
                    iconColor: cs.onSurfaceVariant,
                    onSelected: onAddBlank,
                    itemBuilder: (_) =>
                        _addPageMenuItems(pageTemplates, workspace: true),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 18,
                    ),
                    tooltip: '그룹 만들기 (폴더)',
                    style: compactIcon,
                    color: cs.onSurfaceVariant,
                    onPressed: onCreateGroup,
                  ),
                  IconButton(
                    icon: const Icon(Icons.link_rounded, size: 18),
                    tooltip: switch (bindReject) {
                      null => '한 곡으로 묶기',
                      SongBindReject.tooFew =>
                        '한 곡으로 묶기: 이어진 줄을 2개 이상 골라 주세요 (Shift+클릭)',
                      SongBindReject.alreadyOne => '이미 한 곡으로 묶여 있어요',
                      SongBindReject.notAdjacent => '이어진 항목을 골라 주세요',
                      SongBindReject.differentGroup => '같은 그룹 안의 항목만 묶을 수 있어요',
                      SongBindReject.noSong => '곡이 하나 이상 있어야 해요',
                    },
                    style: compactIcon,
                    color: cs.onSurfaceVariant,
                    onPressed: bindReject == null ? onBindSongs : null,
                  ),
                  PopupMenuButton<VoidCallback>(
                    tooltip: '콘티 관리',
                    style: compactIcon,
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: cs.onSurfaceVariant,
                    ),
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: onImportText,
                        child: const ListTile(
                          dense: true,
                          leading: Icon(Icons.playlist_add_rounded),
                          title: Text('콘티 글로 한 번에 넣기'),
                        ),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: onSaveConti,
                        child: const ListTile(
                          dense: true,
                          leading: Icon(Icons.save_outlined),
                          title: Text('콘티 저장'),
                        ),
                      ),
                      PopupMenuItem(
                        value: onLoadConti,
                        child: const ListTile(
                          dense: true,
                          leading: Icon(Icons.folder_open_outlined),
                          title: Text('콘티 불러오기'),
                        ),
                      ),
                      PopupMenuItem(
                        value: onNewConti,
                        enabled: stagingItems.isNotEmpty,
                        child: const ListTile(
                          dense: true,
                          leading: Icon(Icons.note_add_outlined),
                          title: Text('새 콘티'),
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.expand_less_rounded),
                    iconSize: 18,
                    tooltip: '예배 콘티 접기',
                    style: compactIcon,
                    color: cs.onSurfaceVariant,
                    onPressed: onToggleCollapsed,
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: contiName == null
                        ? const SizedBox()
                        : Tooltip(
                            message: contiName,
                            child: Text(
                              '저장본: $contiName',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                  ),
                  if (rows.isNotEmpty)
                    PreviewSizeButtons(
                      size: contiThumbSize,
                      min: contiThumbMin,
                      max: songThumbWidth(box.maxWidth, contiThumbMax),
                      fullTooltip: '콘티 칸을 넓히면 더 크게 볼 수 있습니다',
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.queue_music_rounded,
                              size: 36,
                              color: cs.outline,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '찬양은 더블클릭하거나 여기로 끌어 놓고,\n성경 구절은 골라 담으면 순서대로 담깁니다',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: cs.onSurfaceVariant,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      )
                    : ContiTreeList(
                        itemCount: lines.length,
                        // 슬라이드 번호는 앞쪽 편집으로도 밀리므로 항목 안 쪽으로 본다.
                        revealKey: (
                          selectedUid,
                          previewSlide < 0
                              ? -1
                              : slides[previewSlide].pageIndexInItem,
                        ),
                        revealIndex: _revealIndex(),
                        onEndDrop: onEndDrop,
                        rowPath: (i) => switch (rows[lines[i].row]) {
                          ContiHeaderRow(:final name) => name,
                          ContiItemRow(:final group) => group,
                        },
                        itemBuilder: (context, lineIndex, dragging) {
                          final line = lines[lineIndex];
                          if (line.slide != null) return _pageLine(cs, line);
                          final rowIndex = line.row;
                          final row = rows[rowIndex];
                          if (row is ContiHeaderRow) {
                            final selectedIndex = stagingItems.indexWhere(
                              (e) => e.uid == selectedUid,
                            );
                            return ContiGroupHeader(
                              key: ValueKey('group:${row.key}'),
                              header: row,
                              holdsSelected:
                                  row.collapsed &&
                                  selectedIndex >= row.start &&
                                  selectedIndex < row.start + row.count,
                              canMoveUp: row.start > 0,
                              canMoveDown:
                                  row.start + row.count < stagingItems.length,
                              dragging: dragging,
                              onDrop: (data, zone) =>
                                  onRowDrop(data, rowIndex, zone),
                              rejectOf: (data, zone) =>
                                  rejectOf(data, rowIndex, zone),
                              onToggle: () => onToggleGroup(row.key),
                              onAddSub: () =>
                                  onAddSubGroup(row.name, row.startUid),
                              moveTargets: () => moveTargetsFor(row),
                              editing: editingGroupKey == row.key,
                              editIsNew: editingNew,
                              onSubmitName: (t) =>
                                  onCommitName(row.name, row.startUid, t),
                              onCancelEdit: onCancelEdit,
                              onRename: () =>
                                  onRenameGroup(row.name, row.startUid),
                              onCreateSub: () =>
                                  onCreateSubGroup(row.name, row.startUid),
                              onMove: (d) =>
                                  onMoveGroup(row.name, row.startUid, d),
                              onUngroup: () =>
                                  onUngroup(row.name, row.startUid),
                              onDelete: () =>
                                  onDeleteGroup(row.name, row.startUid),
                              onEditStyle: () =>
                                  onEditGroupStyle(row.name, row.startUid),
                              style: groupStyles[row.name],
                              musicMissing: missingBgm.contains(
                                groupStyles[row.name]?.music?.path,
                              ),
                            );
                          }
                          if ((row as ContiItemRow).song != null) {
                            return _songRow(
                              context,
                              row,
                              rowIndex,
                              dragging,
                              ordinals[row.index],
                            );
                          }
                          final target = ContiInsertTarget(
                            key: ValueKey(row.uid),
                            groupPath: row.group,
                            rejectOf: (data, zone) =>
                                rejectOf(data, rowIndex, zone),
                            songMark: (_, zone) =>
                                zone == ContiDropZone.after &&
                                    lines
                                            .elementAtOrNull(lineIndex + 1)
                                            ?.slide !=
                                        null
                                ? _afterMark(
                                    _PraiseHomePageState._itemTitle(
                                      stagingItems[row.index].item,
                                    ),
                                  )
                                : null,
                            onDrop: (data, zone) =>
                                onRowDrop(data, rowIndex, zone),
                            child: _itemLine(
                              context,
                              row,
                              dragging,
                              ordinals[row.index],
                            ),
                          );
                          // 그룹 안 항목은 단계만큼 들여쓰고 왼쪽에 세로 가이드선을 긋는다. 놓을 자리 선도 들여쓴 자리에서 시작한다.
                          return contiIndent(cs, row.depth, target);
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── SearchAndBiblePanel (탭 패널) ─────────────────────────────────────────

const _appendLabel = '콘티 끝에 추가';

class _SearchAndBiblePanel extends StatelessWidget {
  const _SearchAndBiblePanel({
    required this.searchController,
    required this.tabController,
    required this.previewSong,
    required this.onPreviewSong,
    required this.onPreviewVerse,
    required this.insertionLabel,
    required this.songs,
    required this.onStageSong,
    required this.onAddSongToConti,
    required this.onDeleteSong,
    required this.onClearAll,
    required this.onAddSong,
    required this.onEditSong,
    required this.onImportFolder,
    required this.bibleRepository,
    required this.bibleVerseCount,
    required this.bibleDataRevision,
    required this.onAddBibleItems,
    required this.bibleSubVersion,
    this.bibleExtraVersion = '',
    required this.onCollapse,
    required this.searchInTitle,
    required this.searchInLyrics,
    required this.onSearchInTitleChanged,
    required this.onSearchInLyricsChanged,
  });

  final TextEditingController searchController;
  final TabController tabController;
  final PraiseSong? previewSong;
  final ValueChanged<PraiseSong> onPreviewSong;
  final ValueChanged<BibleVerse> onPreviewVerse;
  final String insertionLabel;
  final List<PraiseSong> songs;
  final ValueChanged<PraiseSong> onStageSong;
  final ValueChanged<PraiseSong> onAddSongToConti;
  final ValueChanged<PraiseSong> onDeleteSong;
  final VoidCallback onClearAll;
  final VoidCallback onAddSong;
  final ValueChanged<PraiseSong> onEditSong;
  final VoidCallback onImportFolder;
  final BibleRepository bibleRepository;
  final int bibleVerseCount;
  final int bibleDataRevision;
  final ValueChanged<List<BibleStagingItem>> onAddBibleItems;
  final String bibleSubVersion;
  final String bibleExtraVersion;
  final VoidCallback onCollapse;
  final bool searchInTitle;
  final bool searchInLyrics;
  final ValueChanged<bool> onSearchInTitleChanged;
  final ValueChanged<bool> onSearchInLyricsChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tabBar = TabBar(
      controller: tabController,
      tabs: const [
        Tab(text: '찬양'),
        Tab(text: '성경'),
      ],
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tabController.index == 0 ? '찬양 추가' : '말씀 추가',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: '자료 추가 닫기',
                  visualDensity: VisualDensity.compact,
                  color: cs.onSurfaceVariant,
                  onPressed: onCollapse,
                ),
              ],
            ),
          ),
          SizedBox(height: 36, child: tabBar),
          Expanded(
            child: IndexedStack(
              index: tabController.index,
              sizing: StackFit.expand,
              children: [
                ExcludeFocus(
                  excluding: tabController.index != 0,
                  child: _SongSearchContent(
                    controller: searchController,
                    songs: songs,
                    previewSong: previewSong,
                    onPreview: onPreviewSong,
                    onStageSong: onStageSong,
                    onAddSongToConti: onAddSongToConti,
                    onDeleteSong: onDeleteSong,
                    onClearAll: onClearAll,
                    onAddSong: onAddSong,
                    onEditSong: onEditSong,
                    onImportFolder: onImportFolder,
                    searchInTitle: searchInTitle,
                    searchInLyrics: searchInLyrics,
                    onSearchInTitleChanged: onSearchInTitleChanged,
                    onSearchInLyricsChanged: onSearchInLyricsChanged,
                  ),
                ),
                ExcludeFocus(
                  excluding: tabController.index != 1,
                  child: _BibleSearchPanel(
                    bibleRepository: bibleRepository,
                    bibleVerseCount: bibleVerseCount,
                    bibleDataRevision: bibleDataRevision,
                    onAddItems: onAddBibleItems,
                    onPreview: onPreviewVerse,
                    subVersion: bibleSubVersion,
                    extraVersion: bibleExtraVersion,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tabController.index == 0 && insertionLabel != _appendLabel
                    ? '＋ $insertionLabel · 더블클릭은 콘티 끝에 추가'
                    : insertionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── SongSearchContent ─────────────────────────────────────────────────────

class _SongSearchContent extends StatelessWidget {
  const _SongSearchContent({
    required this.controller,
    required this.songs,
    required this.previewSong,
    required this.onPreview,
    required this.onStageSong,
    required this.onAddSongToConti,
    required this.onDeleteSong,
    required this.onClearAll,
    required this.onAddSong,
    required this.onEditSong,
    required this.onImportFolder,
    required this.searchInTitle,
    required this.searchInLyrics,
    required this.onSearchInTitleChanged,
    required this.onSearchInLyricsChanged,
  });

  final TextEditingController controller;
  final List<PraiseSong> songs;
  final PraiseSong? previewSong;
  final ValueChanged<PraiseSong> onPreview;
  // 곡 줄 더블클릭 → 콘티에 담기 (끌어 놓기는 콘티 패널의 DragTarget 이 받는다)
  final ValueChanged<PraiseSong> onStageSong;
  final ValueChanged<PraiseSong> onAddSongToConti;
  final ValueChanged<PraiseSong> onDeleteSong;
  final VoidCallback onClearAll;
  final VoidCallback onAddSong;
  final ValueChanged<PraiseSong> onEditSong;
  final VoidCallback onImportFolder;
  final bool searchInTitle;
  final bool searchInLyrics;
  final ValueChanged<bool> onSearchInTitleChanged;
  final ValueChanged<bool> onSearchInLyricsChanged;

  @override
  Widget build(BuildContext context) {
    final hintText = switch ((searchInTitle, searchInLyrics)) {
      (true, true) => '제목 또는 가사로 검색',
      (true, false) => '제목으로 검색',
      (false, true) => '가사로 검색',
      _ => '검색',
    };

    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: hintText,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                    ),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: onAddSong,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('새 곡'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _SearchFilterChip(
                label: '제목',
                value: searchInTitle,
                onChanged: onSearchInTitleChanged,
              ),
              const SizedBox(width: 6),
              _SearchFilterChip(
                label: '가사',
                value: searchInLyrics,
                onChanged: onSearchInLyricsChanged,
              ),
              const SizedBox(width: 10),
              Text(
                '${songs.length}건',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const Spacer(),
              PopupMenuButton<VoidCallback>(
                tooltip: '찬양 보관함 관리',
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: onClearAll,
                    enabled: songs.isNotEmpty,
                    child: const ListTile(
                      dense: true,
                      leading: Icon(Icons.delete_outline_rounded),
                      title: Text('찬양 보관함 초기화'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: songs.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      child: controller.text.trim().isNotEmpty
                          ? Text(
                              '검색 결과가 없습니다',
                              style: TextStyle(color: cs.onSurfaceVariant),
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '저장된 찬양이 없습니다',
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: onImportFolder,
                                  icon: const Icon(
                                    Icons.folder_open_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('찬양 폴더 가져오기'),
                                ),
                              ],
                            ),
                    ),
                  )
                : ListView.separated(
                    key: const ValueKey('workspace-song-results'),
                    itemCount: songs.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final song = songs[index];
                      // 아이콘 버튼은 GestureDetector 밖에 둔다 — 안에 두면 더블탭 인식이
                      // 첫 클릭을 붙잡아 버튼이 늦게 눌린다.
                      return Row(
                        children: [
                          Expanded(
                            child: Draggable<PraiseSong>(
                              data: song,
                              dragAnchorStrategy: pointerDragAnchorStrategy,
                              feedback: Material(
                                elevation: 4,
                                color: cs.surface,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.control,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    song.title,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onDoubleTap: () => onStageSong(song),
                                child: ListTile(
                                  selected: previewSong?.id == song.id,
                                  selectedTileColor: cs.primaryContainer,
                                  onTap: () => onPreview(song),
                                  dense: true,
                                  visualDensity: VisualDensity.compact,
                                  mouseCursor: SystemMouseCursors.grab,
                                  title: song.hasChords
                                      ? Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                song.title,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            ChordSongBadge(song: song),
                                          ],
                                        )
                                      : Text(song.title),
                                  subtitle: Text(
                                    song.pages.join(' / '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.add_rounded, size: 20),
                            tooltip: '찬양 담기',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onAddSongToConti(song),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 20),
                            tooltip: '가사 수정',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onEditSong(song),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                            ),
                            tooltip: '곡 삭제',
                            visualDensity: VisualDensity.compact,
                            color: cs.onSurfaceVariant,
                            onPressed: () => onDeleteSong(song),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ── SearchFilterChip ──────────────────────────────────────────────────────

class _SearchFilterChip extends StatelessWidget {
  const _SearchFilterChip({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.control),
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: value ? cs.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: value ? cs.secondaryContainer : cs.outlineVariant,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: value ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

// ── BibleSearchPanel ──────────────────────────────────────────────────────

/// 고른 절 → 콘티에 담을 성경 항목들(페이지마다 하나). 성경 검색 탭 담기와 발표 보기 음성 검색이 같이 쓴다.
/// 보조·추가 역본 본문은 장(章)마다 한 번씩 통째로 읽어 절 번호로 붙인다.
Future<List<BibleStagingItem>> _bibleItemsFor({
  required BibleRepository repository,
  required String version,
  required List<BibleVerse> verses,
  required int perPage,
  required String subVersion,
  required String extraVersion,
}) async {
  final items = <BibleStagingItem>[];
  final subTextsByChapter = <(String, int), Map<int, String>?>{};
  final extraTextsByChapter = <(String, int), Map<int, String>?>{};
  for (final page in bibleVersePages(verses, perPage)) {
    final first = page.first;
    final key = (first.bookName, first.chapter);
    if (!subTextsByChapter.containsKey(key)) {
      subTextsByChapter[key] = await _loadOtherVersionVerses(
        repository,
        subVersion,
        version,
        first.bookName,
        first.chapter,
      );
      extraTextsByChapter[key] = extraVersion == subVersion
          ? null
          : await _loadOtherVersionVerses(
              repository,
              extraVersion,
              version,
              first.bookName,
              first.chapter,
            );
    }
    items.add(
      BibleStagingItem(
        reference: _buildReference(
          version,
          first.bookName,
          first.chapter,
          page.map((v) => v.verse).toList(),
        ),
        text: page.map((v) => '${v.verse}. ${v.text}').join('\n'),
        subText: versesText(page, subTextsByChapter[key]),
        extraText: versesText(page, extraTextsByChapter[key]),
        verseRange: bibleVerseRange(page, verses),
      ),
    );
  }
  return items;
}

/// 다른 역본([sub], 보조·추가 역본)의 같은 장을 {절 번호: 본문} 으로.
/// 고르지 않았거나 본문과 같은 역본이거나 못 찾으면 null.
Future<Map<int, String>?> _loadOtherVersionVerses(
  BibleRepository repository,
  String sub,
  String version,
  String bookName,
  int chapter,
) async {
  if (sub.isEmpty || sub == version) return null;
  final book = await repository.mapBookName(
    bookName: bookName,
    fromVersion: version,
    inVersion: sub,
  );
  if (book == null) return null;
  final verses = await repository.getVerses(
    version: sub,
    bookName: book,
    chapter: chapter,
  );
  return {for (final v in verses) v.verse: v.text};
}

String _buildReference(
  String version,
  String book,
  int chapter,
  List<int> verses,
) => buildBibleReference(version, book, chapter, verses);

class _BibleSearchPanel extends StatefulWidget {
  const _BibleSearchPanel({
    required this.bibleRepository,
    required this.bibleVerseCount,
    required this.bibleDataRevision,
    required this.onAddItems,
    required this.onPreview,
    required this.subVersion,
    this.extraVersion = '',
  });

  final BibleRepository bibleRepository;
  final int bibleVerseCount;
  final int bibleDataRevision;
  final ValueChanged<List<BibleStagingItem>> onAddItems;
  final ValueChanged<BibleVerse> onPreview;

  /// 본문 아래 함께 담을 보조 역본. 빈 문자열이면 담지 않는다.
  final String subVersion;

  /// 보조 역본 아래 세 번째로 담을 추가 역본. 빈 문자열이면 담지 않는다.
  final String extraVersion;

  @override
  State<_BibleSearchPanel> createState() => _BibleSearchPanelState();
}

/// 성경 검색 방식: 책·장·절로 찾기 / 본문 낱말로 찾기.
enum _BibleSearchMode {
  reference('장절'),
  text('본문');

  const _BibleSearchMode(this.label);
  final String label;
}

class _BibleSearchPanelState extends State<_BibleSearchPanel>
    with AutomaticKeepAliveClientMixin {
  // 탭 전환 시 상태 유지
  @override
  bool get wantKeepAlive => true;

  // 본문 검색 결과는 앞에서부터 이만큼만 보여 준다 (흔한 낱말은 수천 절).
  static const _textResultLimit = 200;

  bool _isLoading = false;
  bool _hasData = false;
  List<String> _versionNames = [];
  String? _selectedVersion;
  List<String> _bookNames = [];
  String? _selectedBook;
  final TextEditingController _bookController = TextEditingController();
  final TextEditingController _chapterController = TextEditingController();
  final TextEditingController _verseController = TextEditingController();
  List<BibleVerse> _verses = const [];
  final Set<int> _selectedVerseIds = {};
  int? _lastSelectedVerseIndex;
  // 발표 보기 성경 음성 검색도 이 값으로 나눈다(패널은 하나뿐이라 static).
  static int _versesPerPage = 2;
  // 장절 검색 중 (본문 검색은 수십 ms 라 진행 표시 없이 옛 결과를 두었다가 바꾼다).
  bool _isSearching = false;
  // 고른 절을 콘티에 담는 중. 보조 역본을 장마다 읽느라 기다리는 사이 다시 눌러 두 번 담기지 않게.
  bool _isAddingVerses = false;
  bool _isSyncingBookController = false;
  Timer? _searchDebounce;

  _BibleSearchMode _mode = _BibleSearchMode.reference;
  final TextEditingController _textQueryController = TextEditingController();
  BibleSearchScope _scope = BibleSearchScope.all;
  String? _scopeBook;
  BibleSearchResult _textResult = BibleSearchResult.empty;
  List<String> _textTerms = const [];
  // 마지막으로 검색을 건 검색어. 커서만 움직이거나 조합 중인 값은 다시 찾지 않는다.
  String _queuedTextQuery = '';
  // 늦게 끝난 옛 검색이 새 결과·다른 화면을 덮지 않게. 올리면 진행 중인 본문 검색이 무효가 된다.
  int _textSearchSeq = 0;
  // 책 입력칸(Autocomplete)은 처음 만들 때만 글자를 받으므로, 밖에서 책을 바꾸면 새로 만든다.
  int _bookFieldRevision = 0;
  final ScrollController _verseScroll = ScrollController();
  final GlobalKey _focusVerseKey = GlobalKey();
  // '이 장 보기' 로 넘어왔을 때 보여 줄 절.
  int? _focusVerseId;

  bool get _isTextMode => _mode == _BibleSearchMode.text;

  /// 지금 목록에 보이는 절 (장절 결과 / 본문 결과).
  List<BibleVerse> get _shownVerses =>
      _isTextMode ? _textResult.verses : _verses;

  bool get _canSplitTestaments =>
      BibleSearchScope.canSplitTestaments(_bookNames);

  @override
  void initState() {
    super.initState();
    _chapterController.addListener(_onBibleInputChanged);
    _verseController.addListener(_onBibleInputChanged);
    _textQueryController.addListener(_onTextQueryChanged);
    _loadBookNames();
  }

  @override
  void didUpdateWidget(_BibleSearchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bibleVerseCount != widget.bibleVerseCount ||
        oldWidget.bibleDataRevision != widget.bibleDataRevision) {
      _loadBibleOptions();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _bookController.dispose();
    _chapterController.removeListener(_onBibleInputChanged);
    _verseController.removeListener(_onBibleInputChanged);
    _chapterController.dispose();
    _verseController.dispose();
    _textQueryController.removeListener(_onTextQueryChanged);
    _textQueryController.dispose();
    _verseScroll.dispose();
    super.dispose();
  }

  Future<void> _loadBookNames() async {
    await _loadBibleOptions();
  }

  Future<void> _loadBibleOptions() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final has = await widget.bibleRepository.hasData();
      final versions = has
          ? await widget.bibleRepository.getVersions()
          : <String>[];
      var selectedVersion = _selectedVersion;
      if (selectedVersion == null || !versions.contains(selectedVersion)) {
        selectedVersion = versions.isEmpty ? null : versions.first;
      }
      final books = selectedVersion == null
          ? <String>[]
          : await widget.bibleRepository.getBookNamesForVersion(
              selectedVersion,
            );
      final selectedBook =
          _selectedBook != null && books.contains(_selectedBook)
          ? _selectedBook
          : null;
      if (!mounted) return;
      setState(() {
        _hasData = has;
        _versionNames = versions;
        _selectedVersion = selectedVersion;
        _bookNames = books;
        _selectedBook = selectedBook;
        _fixScopeForBooks();
      });
      _setBookText(selectedBook ?? '');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
    if (_isTextMode) _searchText();
  }

  /// 역본이 바뀌어 지금 범위가 뜻이 없어졌으면 맞춘다 (setState 안에서 부른다).
  void _fixScopeForBooks() {
    if (_scopeBook != null && !_bookNames.contains(_scopeBook)) {
      _scopeBook = null;
    }
    final testament =
        _scope == BibleSearchScope.oldTestament ||
        _scope == BibleSearchScope.newTestament;
    if (testament && !_canSplitTestaments) _scope = BibleSearchScope.all;
  }

  void _onBibleInputChanged({bool isComposing = false}) {
    if (_isSyncingBookController) return;
    if (isComposing) return;
    final typedBook = _bookController.text.trim();
    final matchedBook = _matchingBook(typedBook);
    if (matchedBook != _selectedBook) {
      setState(() {
        _selectedBook = matchedBook;
        if (matchedBook == null) {
          _verses = const [];
          _selectedVerseIds.clear();
          _lastSelectedVerseIndex = null;
        }
      });
    }

    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _search(showMessages: false);
    });
  }

  // onChanged 가 아니라 listener 다: 한글 조합이 끝날 때는 글자가 그대로라 onChanged 가 다시 안 불려서,
  // '사랑' 을 치고 멈추면 마지막 글자 '랑' 이 검색되지 않았다. listener 는 조합이 끝날 때도 불린다.
  void _onTextQueryChanged() {
    final value = _textQueryController.value;
    if (_isComposing(value) || value.text == _queuedTextQuery) return;
    _queuedTextQuery = value.text;
    setState(() {}); // 지우기 버튼 보이기/숨기기
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _searchText();
    });
  }

  void _setBookText(String value) {
    if (_bookController.text == value) return;
    _isSyncingBookController = true;
    _bookController.text = value;
    _isSyncingBookController = false;
  }

  void _setBookEditingValue(TextEditingValue value) {
    _isSyncingBookController = true;
    _bookController.value = value;
    _isSyncingBookController = false;
  }

  bool _isComposing(TextEditingValue value) {
    return value.composing.isValid && !value.composing.isCollapsed;
  }

  String? _matchingBook(String value) {
    final normalized = value.toLowerCase();
    for (final book in _bookNames) {
      final label = bibleBookLabel(book, _bookNames).toLowerCase();
      // 한글 이름만 쳐도(창세기) 그 책이다: 'kejadian (창세기)' 의 괄호 안.
      if (book.toLowerCase() == normalized ||
          label == normalized ||
          label.endsWith(' ($normalized)')) {
        return book;
      }
    }
    return null;
  }

  Future<void> _search({bool showMessages = true}) async {
    _searchDebounce?.cancel();
    final version = _selectedVersion;
    final book = _selectedBook;
    final chapter = int.tryParse(_chapterController.text.trim());
    final verseText = _verseController.text.trim();
    final verse = verseText.isEmpty ? null : int.tryParse(verseText);
    if (version == null) {
      if (showMessages) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('성경 버전을 선택해 주세요.')));
      }
      return;
    }
    if (book == null) {
      if (showMessages) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('성경을 선택해 주세요.')));
      }
      return;
    }
    if (chapter == null || chapter <= 0) {
      if (showMessages) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('장 번호를 입력해 주세요.')));
      }
      return;
    }
    if (verseText.isNotEmpty && (verse == null || verse <= 0)) {
      if (showMessages) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('절 번호를 올바르게 입력해 주세요.')));
      }
      return;
    }

    setState(() {
      _isSearching = true;
      _verses = const [];
      _selectedVerseIds.clear();
      _lastSelectedVerseIndex = null;
    });

    try {
      // 절을 넣으면 그 절부터 장 끝까지(그 절만이 아니라).
      final chapterVerses = await widget.bibleRepository.getVerses(
        version: version,
        bookName: book,
        chapter: chapter,
      );
      final verses = verse == null
          ? chapterVerses
          : [
              for (final v in chapterVerses)
                if (v.verse >= verse) v,
            ];
      if (!mounted) return;
      setState(() => _verses = verses);
      if (verses.isEmpty && mounted && showMessages) {
        final reference = verse == null
            ? '$book $chapter장'
            : '$book $chapter:$verse';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$reference에 절이 없습니다.')));
      }
    } catch (e) {
      if (!mounted) return;
      if (showMessages) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('검색 실패: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  /// 본문 검색. 검색어가 짧거나 범위의 책을 아직 안 골랐으면 결과를 비운다.
  Future<void> _searchText() async {
    final seq = ++_textSearchSeq;
    final version = _selectedVersion;
    final query = _textQueryController.text;
    final books = _scope.booksOf(_bookNames, book: _scopeBook);

    void clear() => setState(() {
      _textResult = BibleSearchResult.empty;
      _textTerms = const [];
      _selectedVerseIds.clear();
      _lastSelectedVerseIndex = null;
    });

    if (version == null ||
        !isSearchableBibleQuery(query) ||
        (books != null && books.isEmpty)) {
      clear();
      return;
    }

    // 수십 ms 라 진행 표시 없이 옛 결과를 두었다가 바꾼다 (칠 때마다 목록이 깜빡이지 않게).
    try {
      final result = await widget.bibleRepository.searchVerses(
        version: version,
        query: query,
        books: books,
        limit: _textResultLimit,
      );
      if (!mounted || seq != _textSearchSeq) return;
      setState(() {
        _textResult = result;
        _textTerms = bibleSearchTerms(query);
        _selectedVerseIds.clear();
        _lastSelectedVerseIndex = null;
      });
      if (_verseScroll.hasClients) _verseScroll.jumpTo(0);
    } catch (e) {
      if (!mounted || seq != _textSearchSeq) return;
      clear();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('검색 실패: $e')));
    }
  }

  void _setMode(_BibleSearchMode mode) {
    if (mode == _mode) return;
    _searchDebounce?.cancel();
    _textSearchSeq++;
    setState(() {
      _mode = mode;
      _selectedVerseIds.clear();
      _lastSelectedVerseIndex = null;
      _focusVerseId = null;
    });
    if (mode == _BibleSearchMode.text) _searchText();
  }

  void _setScope(BibleSearchScope scope) {
    if (scope == _scope) return;
    setState(() {
      _scope = scope;
      // 책 범위로 처음 바꿀 때는 장절 검색에서 보던 책부터.
      if (scope == BibleSearchScope.book) _scopeBook ??= _selectedBook;
    });
    _searchText();
  }

  /// 본문 결과 한 절의 장 전체를 장절 검색으로 열고 그 절을 골라 둔다 (앞뒤 문맥 보기).
  Future<void> _openChapter(BibleVerse verse) async {
    _searchDebounce?.cancel();
    _textSearchSeq++;
    _isSyncingBookController = true;
    _chapterController.text = '${verse.chapter}';
    _verseController.text = '';
    _isSyncingBookController = false;
    _setBookText(verse.bookName);
    setState(() {
      _mode = _BibleSearchMode.reference;
      _selectedBook = verse.bookName;
      _bookFieldRevision++;
    });
    await _search(showMessages: false);
    if (!mounted) return;
    final index = _verses.indexWhere((v) => v.id == verse.id);
    if (index < 0) return;
    setState(() {
      _selectedVerseIds.add(verse.id);
      _lastSelectedVerseIndex = index;
      _focusVerseId = verse.id;
    });
    _scrollToFocusedVerse();
  }

  // 목록은 줄을 모두 만들어 두므로(_buildVerseList) 그 절의 줄로 바로 맞출 수 있다.
  void _scrollToFocusedVerse() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _focusVerseKey.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(target, alignment: 0.3);
    });
  }

  Future<void> _addSelected() async {
    if (_isAddingVerses) return;
    setState(() => _isAddingVerses = true);
    try {
      await _addSelectedVerses();
    } finally {
      if (mounted) setState(() => _isAddingVerses = false);
    }
  }

  Future<void> _addSelectedVerses() async {
    final version = _selectedVersion;
    if (_selectedVerseIds.isEmpty) return;
    if (version == null) return;
    final selected = _shownVerses
        .where((v) => _selectedVerseIds.contains(v.id))
        .toList();
    if (selected.isEmpty) return;

    // 본문 검색에서는 여러 책·장을 같이 고를 수 있다. 페이지는 한 장 안에서만 만든다.
    final items = await _bibleItemsFor(
      repository: widget.bibleRepository,
      version: version,
      verses: selected,
      perPage: _versesPerPage,
      subVersion: widget.subVersion,
      extraVersion: widget.extraVersion,
    );
    if (!mounted) return;
    widget.onAddItems(items);
    setState(() => _selectedVerseIds.clear());

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('${items.length}페이지 추가됨')));
  }

  int get _selectedBiblePageCount {
    if (_selectedVerseIds.isEmpty) return 0;
    final selected = _shownVerses
        .where((v) => _selectedVerseIds.contains(v.id))
        .toList();
    return bibleVersePages(selected, _versesPerPage).length;
  }

  bool get _isShiftPressed {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    return pressed.contains(LogicalKeyboardKey.shiftLeft) ||
        pressed.contains(LogicalKeyboardKey.shiftRight);
  }

  void _toggleVerseSelection(int index, bool isSelected) {
    final verses = _shownVerses;
    final lastIndex = _lastSelectedVerseIndex;
    final shouldSelectRange =
        isSelected && _isShiftPressed && lastIndex != null;
    widget.onPreview(verses[index]);

    setState(() {
      if (shouldSelectRange) {
        final start = lastIndex < index ? lastIndex : index;
        final end = lastIndex < index ? index : lastIndex;
        for (var i = start; i <= end; i++) {
          _selectedVerseIds.add(verses[i].id);
        }
      } else if (isSelected) {
        _selectedVerseIds.add(verses[index].id);
      } else {
        _selectedVerseIds.remove(verses[index].id);
      }
      _lastSelectedVerseIndex = index;
    });
  }

  /// 역본을 바꿔도 넣어 둔 검색값(책·장·절·본문 검색어·범위 책)은 그대로 두고 새 역본으로 다시 찾는다.
  /// 책 이름은 역본마다 다르므로(창세기/Genesis) 같은 자리의 책으로 옮긴다. 지우기는 [_clearSearch].
  Future<void> _selectVersion(String? version) async {
    if (version == null || version == _selectedVersion) return;
    final oldBooks = _bookNames;
    _searchDebounce?.cancel();
    _textSearchSeq++;
    setState(() {
      _selectedVersion = version;
      // 옛 역본의 절(id)이 남아 다른 역본 결과와 섞이지 않게 결과·선택만 비운다.
      _verses = const [];
      _textResult = BibleSearchResult.empty;
      _selectedVerseIds.clear();
      _lastSelectedVerseIndex = null;
      _focusVerseId = null;
    });
    final books = await widget.bibleRepository.getBookNamesForVersion(version);
    // 기다리는 사이 다른 역본을 또 골랐으면 그쪽에 맡긴다.
    if (!mounted || _selectedVersion != version) return;
    final book = _mapBook(_selectedBook, oldBooks, books);
    final scopeBook = _mapBook(_scopeBook, oldBooks, books);
    // 책을 아직 못 고른 채 치던 글자는 그대로 두고, 고른 책은 새 역본 이름으로 바꾼다.
    if (_selectedBook != null) _setBookText(book ?? '');
    setState(() {
      _bookNames = books;
      _selectedBook = book;
      _scopeBook = scopeBook;
      _bookFieldRevision++; // Autocomplete 는 처음 글자만 받으므로 새로 만든다
      _fixScopeForBooks();
    });
    if (_isTextMode) {
      _searchText();
    } else if (book != null && _chapterController.text.trim().isNotEmpty) {
      _search(showMessages: false);
    }
  }

  /// [from] 역본 책 목록의 [book] 과 같은 책을 [to] 목록에서 찾는다 (`mapBookName` 과 같은 규칙:
  /// 이름이 같으면 그대로, 아니면 정경 순서상 같은 자리, 권 수가 다르면 null).
  static String? _mapBook(String? book, List<String> from, List<String> to) {
    if (book == null) return null;
    if (to.contains(book)) return book;
    if (from.length != to.length) return null;
    final index = from.indexOf(book);
    return index < 0 ? null : to[index];
  }

  /// 검색 칸 옆 지우기 버튼: 넣어 둔 검색값과 결과를 모두 비운다 (역본·장절/본문 모드·범위는 그대로).
  void _clearSearch() {
    _searchDebounce?.cancel();
    _textSearchSeq++;
    _isSyncingBookController = true;
    _chapterController.clear();
    _verseController.clear();
    _isSyncingBookController = false;
    _setBookText('');
    _queuedTextQuery = '';
    _textQueryController.clear();
    setState(() {
      _selectedBook = null;
      _bookFieldRevision++; // Autocomplete 는 처음 글자만 받으므로 새로 만든다
      _verses = const [];
      _textResult = BibleSearchResult.empty;
      _textTerms = const [];
      _selectedVerseIds.clear();
      _lastSelectedVerseIndex = null;
      _focusVerseId = null;
    });
  }

  Widget _buildClearButton() {
    return IconButton(
      icon: const Icon(Icons.clear_all_rounded),
      tooltip: '검색 지우기',
      onPressed: _clearSearch,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin 필수

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!_hasData) {
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.menu_book_rounded,
              size: 36,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 10),
            Text(
              '성경 데이터가 없습니다\n위쪽 파일 메뉴에서 \'성경 불러오기\'를 고르세요',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, height: 1.5),
            ),
          ],
        ),
      );
    }

    final shown = _shownVerses;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _OptionSegments<_BibleSearchMode>(
                values: _BibleSearchMode.values,
                selected: _mode,
                labelOf: (mode) => mode.label,
                onSelected: _setMode,
              ),
              const Spacer(),
              if (_isTextMode && _textResult.totalCount > 0)
                Text(
                  _textResult.totalCount > _textResult.verses.length
                      ? '${_textResult.totalCount}절 중 ${_textResult.verses.length}절 표시'
                      : '${_textResult.totalCount}절',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_isTextMode) ...[
            _buildTextSearchRow(),
            const SizedBox(height: 8),
            _buildScopeRow(),
          ] else
            _buildReferenceSearchRow(),
          const SizedBox(height: 8),
          // 결과 목록
          Expanded(
            child: _isSearching && !_isTextMode
                ? const Center(child: CircularProgressIndicator())
                : shown.isEmpty
                ? Center(
                    child: Text(
                      _emptyMessage,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : _buildVerseList(shown),
          ),
          // 추가 버튼
          if (shown.isNotEmpty) ...[
            if (_threeVersions && _versesPerPage > 1) ...[
              const SizedBox(height: 8),
              _buildThreeVersionsHint(),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('페이지당'),
                const SizedBox(width: 8),
                SizedBox(
                  width: 110,
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    // '1절로 바꾸기' 로 밖에서 바꿀 때 다시 그리게.
                    key: ValueKey(_versesPerPage),
                    initialValue: _versesPerPage,
                    isDense: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    items: const [1, 2, 3, 4, 5, 10]
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text('$value절'),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _versesPerPage = value);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _selectedVerseIds.isEmpty || _isAddingVerses
                        ? null
                        : _addSelected,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(
                      _selectedVerseIds.isEmpty
                          ? '절을 선택하면 추가할 수 있습니다'
                          : '${_selectedVerseIds.length}절 $_selectedBiblePageCount페이지로 추가',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 보조·추가 역본을 둘 다 담는가(한 페이지에 역본 세 개).
  bool get _threeVersions =>
      widget.subVersion.isNotEmpty &&
      widget.extraVersion.isNotEmpty &&
      widget.extraVersion != widget.subVersion;

  /// 역본 세 개를 한 페이지에 담으면 글이 많아 가사 상자를 넘기 쉽다 — 1절씩 권한다.
  Widget _buildThreeVersionsHint() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
      decoration: BoxDecoration(
        color: cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: cs.onTertiaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '역본 3개를 함께 담아 한 페이지에 글이 많습니다. 페이지당 1절을 권장합니다.',
              style: TextStyle(fontSize: 12, color: cs.onTertiaryContainer),
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _versesPerPage = 1),
            child: const Text('1절로 바꾸기'),
          ),
        ],
      ),
    );
  }

  String get _emptyMessage {
    if (!_isTextMode) {
      return _selectedBook == null
          ? '성경과 장 번호를 입력해 주세요.'
          : '장 번호를 입력하면 절을 불러옵니다.';
    }
    if (_scope == BibleSearchScope.book && _scopeBook == null) {
      return '찾을 책을 골라 주세요.';
    }
    if (!isSearchableBibleQuery(_textQueryController.text)) {
      return '본문에서 찾을 말을 2글자 이상 입력해 주세요.\n띄어쓰기는 무시하고, 여러 낱말은 모두 들어간 절을 찾습니다.';
    }
    return '검색 결과가 없습니다.';
  }

  // 버전·검색·장·절 네 칸 높이를 같게: 세로 패딩을 통일하고 검색 아이콘이 높이를 키우지 않게 한다
  static const _inputPadding = EdgeInsets.symmetric(
    horizontal: 12,
    vertical: 14,
  );

  Widget _buildVersionDropdown() {
    return DropdownButtonFormField<String>(
      initialValue: _selectedVersion,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: '버전',
        border: OutlineInputBorder(),
        contentPadding: _inputPadding,
      ),
      items: _versionNames
          .map((v) => DropdownMenuItem(value: v, child: Text(v)))
          .toList(),
      onChanged: _selectVersion,
    );
  }

  Widget _buildReferenceSearchRow() {
    final book = Autocomplete<String>(
      key: ValueKey('$_selectedVersion/$_bookFieldRevision'),
      initialValue: TextEditingValue(text: _bookController.text),
      optionsBuilder: (textEditingValue) {
        final query = textEditingValue.text.trim().toLowerCase();
        if (query.isEmpty) return _bookNames;
        return _bookNames.where(
          (book) =>
              bibleBookLabel(book, _bookNames).toLowerCase().contains(query),
        );
      },
      displayStringForOption: (book) => bibleBookLabel(book, _bookNames),
      onSelected: (book) {
        _bookController.text = book;
        setState(() => _selectedBook = book);
        _search(showMessages: false);
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          textAlignVertical: TextAlignVertical.center,
          decoration: const InputDecoration(
            labelText: '성경 검색',
            prefixIcon: Icon(Icons.search_rounded),
            border: OutlineInputBorder(),
            prefixIconConstraints: BoxConstraints(minWidth: 40),
            contentPadding: _inputPadding,
          ),
          onChanged: (_) {
            _setBookEditingValue(controller.value);
            _onBibleInputChanged(isComposing: _isComposing(controller.value));
          },
          onSubmitted: (_) {
            _setBookEditingValue(controller.value);
            onFieldSubmitted();
            _search();
          },
        );
      },
    );
    Widget numberField(String label, TextEditingController controller) =>
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          textAlignVertical: TextAlignVertical.center,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            contentPadding: _inputPadding,
          ),
          onSubmitted: (_) => _search(),
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final versionAndBook = [
          Expanded(flex: 2, child: _buildVersionDropdown()),
          const SizedBox(width: 8),
          Expanded(flex: 3, child: book),
        ];
        final chapter = numberField('장', _chapterController);
        final verse = numberField('절', _verseController);
        if (constraints.maxWidth < 420) {
          return Column(
            children: [
              Row(children: versionAndBook),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: chapter),
                  const SizedBox(width: 8),
                  Expanded(child: verse),
                  _buildClearButton(),
                ],
              ),
            ],
          );
        }
        return Row(
          children: [
            ...versionAndBook,
            const SizedBox(width: 8),
            SizedBox(width: 96, child: chapter),
            const SizedBox(width: 8),
            SizedBox(width: 96, child: verse),
            _buildClearButton(),
          ],
        );
      },
    );
  }

  Widget _buildTextSearchRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(flex: 2, child: _buildVersionDropdown()),
        const SizedBox(width: 8),
        Expanded(
          flex: 5,
          child: TextField(
            controller: _textQueryController,
            textAlignVertical: TextAlignVertical.center,
            decoration: InputDecoration(
              labelText: '본문 검색',
              hintText: '예: 독생자 영생',
              prefixIcon: const Icon(Icons.search_rounded),
              prefixIconConstraints: const BoxConstraints(minWidth: 40),
              border: const OutlineInputBorder(),
              contentPadding: _inputPadding,
              suffixIcon: _textQueryController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      tooltip: '지우기',
                      onPressed: () {
                        _textQueryController.clear();
                        _searchDebounce?.cancel();
                        _searchText();
                      },
                    ),
            ),
            onSubmitted: (_) {
              _searchDebounce?.cancel();
              _searchText();
            },
          ),
        ),
        const SizedBox(width: 4),
        _buildClearButton(),
      ],
    );
  }

  Widget _buildScopeRow() {
    final scopes = [
      BibleSearchScope.all,
      if (_canSplitTestaments) ...[
        BibleSearchScope.oldTestament,
        BibleSearchScope.newTestament,
      ],
      BibleSearchScope.book,
    ];
    return Row(
      children: [
        Flexible(
          child: _OptionSegments<BibleSearchScope>(
            values: scopes,
            selected: _scope,
            labelOf: (scope) => scope.label,
            onSelected: _setScope,
          ),
        ),
        if (_scope == BibleSearchScope.book) ...[
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<String>(
              // initialValue 는 처음 만들 때만 읽으므로 역본이 바뀌면 새로 만든다.
              // 역본이 바뀌어 고른 책이 비워질 때도(_fixScopeForBooks) 새로 만들어야 옛 값이 안 남는다.
              key: ValueKey('scope-book/$_selectedVersion/$_scopeBook'),
              initialValue: _scopeBook,
              isExpanded: true,
              isDense: true,
              hint: const Text('책 선택'),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              items: _bookNames
                  .map(
                    (b) => DropdownMenuItem(
                      value: b,
                      child: Text(bibleBookLabel(b, _bookNames)),
                    ),
                  )
                  .toList(),
              onChanged: (book) {
                if (book == null || book == _scopeBook) return;
                setState(() => _scopeBook = book);
                _searchText();
              },
            ),
          ),
        ],
      ],
    );
  }

  /// 절 목록. ListView 처럼 보이는 줄만 만들지 않고 모두 만든다 — 그래야 '이 장 보기' 가 줄 높이를
  /// 어림하지 않고 그 절로 정확히 스크롤한다(감긴 줄이 많은 긴 장에서 어림이 크게 빗나갔다).
  /// 한 장은 많아야 176절(시 119편), 본문 결과는 200절까지라 다 만들어도 가볍다.
  Widget _buildVerseList(List<BibleVerse> verses) {
    return SingleChildScrollView(
      controller: _verseScroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < verses.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _buildVerseTile(verses[i], i),
          ],
        ],
      ),
    );
  }

  Widget _buildVerseTile(BibleVerse v, int index) {
    final cs = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: cs.primary,
    );
    const bodyStyle = TextStyle(fontSize: 13);
    final tile = CheckboxListTile(
      key: v.id == _focusVerseId ? _focusVerseKey : null,
      value: _selectedVerseIds.contains(v.id),
      onChanged: (val) => _toggleVerseSelection(index, val ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      title: RichText(
        text: TextSpan(
          style: DefaultTextStyle.of(context).style,
          children: [
            TextSpan(
              text: _isTextMode
                  ? '${v.bookName} ${v.chapter}:${v.verse}  '
                  : '${v.verse}절  ',
              style: labelStyle,
            ),
            if (_isTextMode)
              ..._highlightedSpans(v.text, bodyStyle, cs)
            else
              TextSpan(text: v.text, style: bodyStyle),
          ],
        ),
      ),
      secondary: _isTextMode
          ? IconButton(
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              tooltip: '이 장 보기',
              visualDensity: VisualDensity.compact,
              onPressed: () => _openChapter(v),
            )
          : null,
      contentPadding: EdgeInsets.zero,
      dense: true,
    );
    // 체크박스(탭 = 고르기)와 겹치지 않게 끌기는 앞의 별도 손잡이로만 한다.
    return Row(
      children: [
        Draggable<BibleVerseDrag>(
          data: BibleVerseDrag(() => _buildDragItems(v)),
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            elevation: 4,
            color: cs.surface,
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                _dragLabel(v),
                style: TextStyle(fontSize: 13, color: cs.onSurface),
              ),
            ),
          ),
          // 고른 절을 끌어 담았으면 고르기를 푼다('담기' 버튼과 같다).
          onDragCompleted: () {
            if (_selectedVerseIds.contains(v.id)) {
              setState(() => _selectedVerseIds.clear());
            }
          },
          child: Tooltip(
            message: '끌어서 콘티의 원하는 자리에 담기',
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Icon(
                  Icons.drag_indicator_rounded,
                  size: 18,
                  color: cs.outline,
                ),
              ),
            ),
          ),
        ),
        Expanded(child: tile),
      ],
    );
  }

  /// 끈 절이 고른 절 중 하나면 고른 전부, 아니면 그 절 하나.
  List<BibleVerse> _dragVerses(BibleVerse v) => _selectedVerseIds.contains(v.id)
      ? _shownVerses.where((e) => _selectedVerseIds.contains(e.id)).toList()
      : [v];

  String _dragLabel(BibleVerse v) {
    final n = _dragVerses(v).length;
    final head = _isTextMode
        ? '${v.bookName} ${v.chapter}:${v.verse}'
        : '${v.verse}절';
    return n == 1 ? head : '$head 외 ${n - 1}절';
  }

  Future<List<BibleStagingItem>> _buildDragItems(BibleVerse v) async {
    final version = _selectedVersion;
    if (version == null) return const [];
    return _bibleItemsFor(
      repository: widget.bibleRepository,
      version: version,
      verses: _dragVerses(v),
      perPage: _versesPerPage,
      subVersion: widget.subVersion,
      extraVersion: widget.extraVersion,
    );
  }

  /// 찾은 말을 굵게·강조색으로.
  List<TextSpan> _highlightedSpans(
    String text,
    TextStyle style,
    ColorScheme cs,
  ) {
    final highlight = style.copyWith(
      fontWeight: FontWeight.w700,
      color: cs.primary,
      backgroundColor: cs.primaryContainer,
    );
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final (start, end) in bibleMatchRanges(text, _textTerms)) {
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start), style: style));
      }
      spans.add(TextSpan(text: text.substring(start, end), style: highlight));
      cursor = end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: style));
    }
    return spans;
  }
}

// ── DesignPanel ───────────────────────────────────────────────────────────

/// 리본 탭. 찬양/성경은 콘티에서 고른 항목(발표 보기에서는 현재 슬라이드)에 따라
/// 자동으로 전환된다.
enum _RibbonTab {
  common('공통', Icons.wallpaper_outlined),
  song('찬양', Icons.music_note_rounded),
  bible('성경 본문', Icons.menu_book_rounded);

  const _RibbonTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// 상단 "디자인" 리본 (PowerPoint 리본처럼 접을 수 있다).
///
/// 편집·발표 보기 두 탭이 같이 쓴다. 스타일을 바꾸면 `_updateStyle` 이 발표 창에
/// 현재 페이지를 다시 보내므로 발표 중에도 바로 반영된다.
///
/// 한 묶음(`_RibbonGroup`) = 최대 3줄짜리 열 여러 개 + 아래쪽 묶음 이름.
/// 한 줄 = `_PropertyRow`(왼쪽 라벨 + 오른쪽 컨트롤).
class _DesignRibbon extends StatefulWidget {
  const _DesignRibbon({
    super.key,
    required this.style,
    required this.swatches,
    required this.textSwatches,
    required this.subLanguages,
    required this.bibleVersions,
    required this.onStyleChanged,
    required this.isCollapsed,
    required this.onCollapsedChanged,
    required this.contextTab,
    required this.offeringDesign,
    required this.onEditOffering,
    required this.pageTemplates,
    required this.onManageTemplates,
    required this.imageLibrary,
    required this.videoLibrary,
    required this.onResetTextLayout,
  });

  final ExportStyle style;
  final List<Color> swatches;
  final List<Color> textSwatches;

  /// 모든 글꼴·글자 크기·위치를 기본값으로(확인을 받는다).
  final VoidCallback onResetTextLayout;

  /// 찬양 보조 가사로 고를 수 있는 언어 / 성경 보조로 고를 수 있는 역본.
  final List<String> subLanguages;
  final List<String> bibleVersions;
  final ValueChanged<ExportStyle> onStyleChanged;

  final bool isCollapsed;
  final ValueChanged<bool> onCollapsedChanged;

  /// 지금 다루는 항목의 종류. 바뀌면 그 탭으로 넘어간다. null 이면 그대로 둔다.
  final _RibbonTab? contextTab;

  /// 등록된 헌금송 디자인(계좌 등). '공통' 탭의 헌금송 묶음에서 연다.
  final OfferingDesign offeringDesign;
  final VoidCallback onEditOffering;

  /// 페이지 틀. '공통' 탭의 페이지 틀 묶음에서 관리 창을 연다.
  final List<PageTemplate> pageTemplates;
  final VoidCallback onManageTemplates;

  /// 공통 배경 이미지 모음. '공통' 탭의 전체 배경 이미지를 여기서 고른다.
  final BackgroundImageLibrary imageLibrary;

  /// 공통 배경 영상 모음. '공통' 탭에서 등록하고 동영상 페이지에서 고른다.
  final BackgroundImageLibrary videoLibrary;

  @override
  State<_DesignRibbon> createState() => _DesignRibbonState();
}

class _DesignRibbonState extends State<_DesignRibbon> {
  // 3줄 + 줄 사이 + 묶음 이름. 리본 내용 높이가 이 값으로 고정된다.
  static const double _contentHeight = 172;
  static const double _columnWidth = 236;
  // 색 칸 셋(원본·보조·추가)이 한 줄에 들어가는 열. 칸마다 이름이 잘리지 않게 넓힌다.
  static const double _threeColorColumnWidth = 280;
  static const double _rowGap = 4;

  late _RibbonTab _tab;
  final _groupSelection = <_RibbonTab, int>{};
  final _groupScroll = ScrollController();
  final _tabsScroll = ScrollController();

  @override
  void dispose() {
    _groupScroll.dispose();
    _tabsScroll.dispose();
    super.dispose();
  }

  ExportStyle get _style => widget.style;
  void _update(ExportStyle next) => widget.onStyleChanged(next);

  @override
  void initState() {
    super.initState();
    _tab = widget.contextTab ?? _RibbonTab.song;
  }

  @override
  void didUpdateWidget(_DesignRibbon oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.contextTab;
    // '공통' 탭을 보고 있을 때는 곡/성경을 오가도 끌고 가지 않는다.
    if (next == null || next == oldWidget.contextTab) return;
    if (_tab == _RibbonTab.common) return;
    setState(() => _tab = next);
  }

  void _selectTab(_RibbonTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    if (_groupScroll.hasClients) _groupScroll.jumpTo(0);
    if (_tabsScroll.hasClients) _tabsScroll.jumpTo(0);
    // 접힌 상태에서 탭을 누르면 펼치고, 펼친 상태에서 같은 탭을 누르면 접는다.
    if (widget.isCollapsed) {
      setState(() => _tab = tab);
      widget.onCollapsedChanged(false);
    } else if (tab == _tab) {
      widget.onCollapsedChanged(true);
    } else {
      setState(() => _tab = tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 발표 중 단축키(←/→/Space)를 슬라이더가 가로채지 않도록 Tab 으로는 리본에 들어가지 않는다.
    // 글자 크기 입력칸은 눌러서만 포커스를 받고, Enter·바깥 클릭이면 놓는다.
    return FocusTraversalGroup(
      descendantsAreTraversable: false,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(cs),
            if (!widget.isCollapsed) ...[
              Divider(height: 1, color: cs.outlineVariant),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: SizedBox(height: _contentHeight, child: _content(cs)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(ColorScheme cs) {
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          // 좁은 창(Windows 는 최소 크기가 없다)에서는 탭이 가로로 스크롤된다.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    Icons.palette_outlined,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    '디자인',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 14),
                  for (final tab in _RibbonTab.values)
                    _RibbonTabButton(
                      key: ValueKey('design-tab-${tab.name}'),
                      tab: tab,
                      isSelected: !widget.isCollapsed && tab == _tab,
                      onTap: () => _selectTab(tab),
                    ),
                ],
              ),
            ),
          ),
          TextButton.icon(
            onPressed: widget.onResetTextLayout,
            icon: const Icon(Icons.restart_alt_rounded, size: 16),
            label: const Text('글자 크기·위치 기본값'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: cs.onSurfaceVariant,
              textStyle: const TextStyle(fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: widget.isCollapsed ? '리본 펼치기' : '리본 접기',
            visualDensity: VisualDensity.compact,
            color: cs.onSurfaceVariant,
            onPressed: () => widget.onCollapsedChanged(!widget.isCollapsed),
            icon: Icon(
              widget.isCollapsed
                  ? Icons.expand_more_rounded
                  : Icons.expand_less_rounded,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _content(ColorScheme cs) {
    final groups = switch (_tab) {
      _RibbonTab.common => _commonGroups(),
      _RibbonTab.song => _songGroups(),
      _RibbonTab.bible => _bibleGroups(),
    };
    final selected = (_groupSelection[_tab] ?? 0).clamp(0, groups.length - 1);
    return LayoutBuilder(
      builder: (context, constraints) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 34,
                    child: Scrollbar(
                      controller: _tabsScroll,
                      thumbVisibility: true,
                      child: ListView(
                        controller: _tabsScroll,
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (var i = 0; i < groups.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: ChoiceChip(
                                key: ValueKey('design-group-${_tab.name}-$i'),
                                label: Text(groups[i].label),
                                selected: selected == i,
                                visualDensity: VisualDensity.compact,
                                showCheckmark: false,
                                onSelected: (_) {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  FocusManager.instance
                                      .applyFocusChangesIfNeeded();
                                  setState(() => _groupSelection[_tab] = i);
                                  if (_groupScroll.hasClients) {
                                    _groupScroll.jumpTo(0);
                                  }
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Scrollbar(
                      key: const ValueKey('design-group-scrollbar'),
                      controller: _groupScroll,
                      thumbVisibility: true,
                      interactive: true,
                      child: SingleChildScrollView(
                        controller: _groupScroll,
                        scrollDirection: Axis.horizontal,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: KeyedSubtree(
                            key: ValueKey('$_tab:$selected'),
                            child: groups[selected],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// 최대 3줄짜리 설정 열. 긴 글(계좌 번호 등)을 보여 줄 열만 [width] 를 넓힌다.
  Widget _column(List<Widget> rows, {double width = _columnWidth}) {
    return SizedBox(
      width: width,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: _rowGap),
            rows[i],
          ],
        ],
      ),
    );
  }

  // ── 공통 ──

  List<_RibbonGroup> _commonGroups() {
    return [
      _RibbonGroup(
        label: '글꼴',
        columns: [
          _column([
            _PropertyRow(
              label: '폰트',
              child: FontFamilyPicker(
                selected: _style.fontFamily,
                onChanged: (family) =>
                    _update(_style.copyWith(fontFamily: family)),
              ),
            ),
          ]),
        ],
      ),
      _RibbonGroup(
        label: '배경',
        columns: [
          _column([
            _PropertyRow(
              label: '배경 색',
              child: ColorField(
                dialogTitle: '배경 색상',
                color: _style.backgroundColor,
                colors: widget.swatches,
                onSelected: (c) => _update(_style.copyWith(backgroundColor: c)),
              ),
            ),
            _PropertyRow(
              label: '배경 이미지',
              child: _BackgroundImagePicker(
                library: widget.imageLibrary,
                imagePath: _style.backgroundImagePath,
                onChanged: (path) =>
                    _update(_style.copyWith(backgroundImagePath: path)),
              ),
            ),
          ]),
        ],
      ),
      _RibbonGroup(
        label: '미디어',
        columns: [
          _column([
            _PropertyRow(
              label: '페이드 인',
              child: _ValueSlider(
                value: _style.mediaFadeIn,
                min: 0,
                max: SlideMedia.maxFade,
                divisions: (SlideMedia.maxFade * 2).round(),
                digits: 1,
                onChanged: (v) => _update(_style.copyWith(mediaFadeIn: v)),
              ),
            ),
            _PropertyRow(
              label: '페이드 아웃',
              child: _ValueSlider(
                value: _style.mediaFadeOut,
                min: 0,
                max: SlideMedia.maxFade,
                divisions: (SlideMedia.maxFade * 2).round(),
                digits: 1,
                onChanged: (v) => _update(_style.copyWith(mediaFadeOut: v)),
              ),
            ),
            _PropertyRow(
              label: '배경 영상',
              child: _BackgroundVideoButton(library: widget.videoLibrary),
            ),
          ], width: 240),
        ],
      ),
      _RibbonGroup(
        label: '헌금송',
        columns: [
          _column([
            _PropertyRow(
              label: '디자인 등록',
              child: _OfferingDesignButton(
                design: widget.offeringDesign,
                onPressed: widget.onEditOffering,
              ),
            ),
          ], width: 320),
        ],
      ),
      _RibbonGroup(
        label: '페이지 틀',
        columns: [
          _column([
            _PropertyRow(
              label: '틀 관리',
              child: PageTemplateField(
                templates: widget.pageTemplates,
                onPressed: widget.onManageTemplates,
              ),
            ),
          ], width: 320),
        ],
      ),
    ];
  }

  // ── 찬양 ──

  List<_RibbonGroup> _songGroups() {
    return [
      _RibbonGroup(
        label: '가사',
        columns: [
          _column([
            _PropertyRow(
              label: '크기',
              child: _FontSizeField(
                value: _style.fontSize,
                min: 18,
                max: 54,
                onChanged: (v) => _update(_style.copyWith(fontSize: v)),
              ),
            ),
            _PropertyRow(
              label: '색상',
              child: Row(
                children: [
                  Expanded(
                    child: ColorField(
                      caption: '원본',
                      dialogTitle: '원본 가사 색상',
                      color: _style.textColor,
                      colors: widget.textSwatches,
                      onSelected: (c) => _update(_style.copyWith(textColor: c)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ColorField(
                      caption: '보조',
                      dialogTitle: '보조 언어 가사 색상',
                      color: _style.englishTextColor,
                      colors: widget.textSwatches,
                      onSelected: (c) =>
                          _update(_style.copyWith(englishTextColor: c)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: _extraColorField()),
                ],
              ),
            ),
            _PropertyRow(
              label: '보조 언어',
              child: _subLanguageSwitchRow(
                _DenseDropdown(
                  value: widget.subLanguages.contains(_style.subLanguage)
                      ? _style.subLanguage
                      : PraiseRepository.defaultSubLanguage,
                  items: widget.subLanguages,
                  onChanged: (language) => _update(
                    _style.copyWith(
                      subLanguage:
                          language ?? PraiseRepository.defaultSubLanguage,
                    ),
                  ),
                ),
              ),
            ),
          ], width: _threeColorColumnWidth),
          ..._positionColumns(
            vertical: _style.textPosition,
            offsetY: _style.textOffsetY,
            align: _style.lyricsTextAlign,
            onVertical: (v) => _update(_style.copyWith(textPosition: v)),
            onOffsetY: (v) => _update(_style.copyWith(textOffsetY: v)),
            onAlign: (v) => _update(_style.copyWith(lyricsTextAlign: v)),
          ),
          _column([
            _PropertyRow(
              label: '추가 보조',
              child: _extraSwitchRow(
                _DenseDropdown(
                  // 보조 언어를 바꾸면 고를 수 있는 목록이 달라지므로 새로 만든다.
                  key: ValueKey(
                    'extra:${_style.subLanguage}:${_style.extraLanguage}',
                  ),
                  value:
                      widget.subLanguages.contains(_style.extraLanguage) &&
                          _style.extraLanguage != _style.subLanguage
                      ? _style.extraLanguage
                      : '',
                  items: [
                    for (final language in widget.subLanguages)
                      if (language != _style.subLanguage) language,
                  ],
                  noneLabel: '없음',
                  onChanged: (language) =>
                      _update(_style.copyWith(extraLanguage: language ?? '')),
                ),
              ),
            ),
            _ratioRow(
              '보조 크기',
              _style.subFontRatio,
              (v) => _style.copyWith(subFontRatio: v),
            ),
            _ratioRow(
              '추가 크기',
              _style.extraFontRatio,
              (v) => _style.copyWith(extraFontRatio: v),
            ),
          ]),
          _column([
            _PropertyRow(
              label: '줄 간격 %',
              child: _ValueSlider(
                value: _style.songLineSpacing * 100,
                min: 80,
                max: 200,
                divisions: 24,
                onChanged: (v) =>
                    _update(_style.copyWith(songLineSpacing: v.round() / 100)),
              ),
            ),
            _PropertyRow(
              label: '언어 간격 %',
              child: _ValueSlider(
                value: _style.songBlockGap * 100,
                min: 0,
                max: kMaxSongBlockGap * 100,
                divisions: 40,
                onChanged: (v) =>
                    _update(_style.copyWith(songBlockGap: v.round() / 100)),
              ),
            ),
            const _HintText('언어 간격 = 한글과 영어 가사 사이'),
          ]),
        ],
      ),
      _titleGroup(
        visible: _style.showSongTitle,
        fontSize: _style.titleFontSize,
        color: _style.titleTextColor,
        horizontal: _style.titleHorizontalPosition,
        vertical: _style.titleVerticalPosition,
        offsetY: _style.titleOffsetY,
        onVisible: (v) => _update(_style.copyWith(showSongTitle: v)),
        onFontSize: (v) => _update(_style.copyWith(titleFontSize: v)),
        onColor: (c) => _update(_style.copyWith(titleTextColor: c)),
        onHorizontal: (v) =>
            _update(_style.copyWith(titleHorizontalPosition: v)),
        onVertical: (v) => _update(_style.copyWith(titleVerticalPosition: v)),
        onOffsetY: (v) => _update(_style.copyWith(titleOffsetY: v)),
      ),
    ];
  }

  // ── 성경 본문 ──

  List<_RibbonGroup> _bibleGroups() {
    final panel = _style.bibleLayout == BibleLayout.panel;
    // '역본 나란히'에서 안 쓰는 칸은 숨기지 않고 흐리게 잠근다(리본이 출렁이지 않게).
    Widget panelLock(Widget child, String message) => panel
        ? Tooltip(
            message: message,
            child: IgnorePointer(child: Opacity(opacity: 0.38, child: child)),
          )
        : child;
    const unused = '역본 나란히에서는 쓰지 않습니다.';
    // 반대로 '역본 나란히'에서만 쓰는 칸(강조색)은 기본 모양에서 흐리게.
    Widget panelOnly(Widget child) => IgnorePointer(
      ignoring: !panel,
      child: Opacity(opacity: panel ? 1 : 0.38, child: child),
    );
    // 제목 크기·색 칸은 하나 — 값만 레이아웃을 따른다(역본 나란히 제목은 다른 키).
    final title = _titleGroup(
      visible: _style.showBibleTitle,
      fontSize: panel
          ? _style.biblePanelTitleFontSize
          : _style.bibleTitleFontSize,
      minFontSize: panel ? 16 : 8,
      maxFontSize: panel ? 120 : 28,
      lockOthers: panel
          ? (w) => panelLock(w, '역본 나란히에서는 제목 크기·색만 바꿀 수 있습니다.')
          : null,
      color: panel
          ? _style.effectiveBiblePanelTitleColor
          : _style.bibleTitleTextColor,
      horizontal: _style.bibleTitleHorizontalPosition,
      vertical: _style.bibleTitleVerticalPosition,
      offsetY: _style.bibleTitleOffsetY,
      onVisible: (v) => _update(_style.copyWith(showBibleTitle: v)),
      onFontSize: (v) => _update(
        panel
            ? _style.copyWith(biblePanelTitleFontSize: v)
            : _style.copyWith(bibleTitleFontSize: v),
      ),
      onColor: (c) => _update(
        panel
            ? _style.copyWith(biblePanelTitleTextColor: c)
            : _style.copyWith(bibleTitleTextColor: c),
      ),
      onHorizontal: (v) =>
          _update(_style.copyWith(bibleTitleHorizontalPosition: v)),
      onVertical: (v) =>
          _update(_style.copyWith(bibleTitleVerticalPosition: v)),
      onOffsetY: (v) => _update(_style.copyWith(bibleTitleOffsetY: v)),
    );
    return [
      _RibbonGroup(
        label: '레이아웃',
        columns: [
          _column([
            _PropertyRow(
              label: '모양',
              child: _OptionSegments<BibleLayout>(
                values: BibleLayout.values,
                selected: _style.bibleLayout,
                labelOf: (v) => switch (v) {
                  BibleLayout.classic => '기본',
                  BibleLayout.panel => '역본 나란히',
                },
                onSelected: (v) => _update(_style.copyWith(bibleLayout: v)),
              ),
            ),
            _PropertyRow(
              label: '강조색',
              child: panelOnly(
                ColorField(
                  caption: '이름표·번호',
                  dialogTitle: '강조색 (역본 이름표·절 번호)',
                  color: _style.bibleAccentColor,
                  colors: widget.textSwatches,
                  onSelected: (c) =>
                      _update(_style.copyWith(bibleAccentColor: c)),
                ),
              ),
            ),
            if (panel) const _HintText('제목은 늘 위에, 본문은 왼쪽 정렬로 고정됩니다.'),
          ]),
        ],
      ),
      _RibbonGroup(
        label: '본문',
        columns: [
          _column([
            _PropertyRow(
              label: '크기',
              child: _FontSizeField(
                value: _style.bibleFontSize,
                min: 18,
                max: 54,
                onChanged: (v) => _update(_style.copyWith(bibleFontSize: v)),
              ),
            ),
            _PropertyRow(
              label: '색상',
              child: Row(
                children: [
                  Expanded(
                    child: ColorField(
                      caption: '본문',
                      dialogTitle: '본문 색상',
                      color: _style.bibleTextColor,
                      colors: widget.textSwatches,
                      onSelected: (c) =>
                          _update(_style.copyWith(bibleTextColor: c)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // 보조·추가 색: 기본 모양은 찬양과 같은 값(렌더러가 한 키로 읽는다),
                  // '역본 나란히'는 그 모양 전용 키(없으면 본문 색 72%)를 보이고 바꾼다.
                  Expanded(
                    child: ColorField(
                      caption: '보조',
                      dialogTitle: panel
                          ? '보조 역본 색상 (역본 나란히)'
                          : '보조 역본 색상 (찬양과 공통)',
                      color: panel
                          ? _style.effectiveBiblePanelSubColor
                          : _style.englishTextColor,
                      colors: widget.textSwatches,
                      onSelected: (c) => _update(
                        panel
                            ? _style.copyWith(biblePanelSubTextColor: c)
                            : _style.copyWith(englishTextColor: c),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: panel
                        ? ColorField(
                            caption: '추가',
                            dialogTitle: '추가 역본 색상 (역본 나란히)',
                            color: _style.effectiveBiblePanelExtraColor,
                            colors: widget.textSwatches,
                            onSelected: (c) => _update(
                              _style.copyWith(biblePanelExtraTextColor: c),
                            ),
                          )
                        : _extraColorField(),
                  ),
                ],
              ),
            ),
            _PropertyRow(
              label: '보조 역본',
              child: widget.bibleVersions.isEmpty
                  ? const _HintText('성경을 먼저 가져와 주세요.')
                  : _subLanguageSwitchRow(
                      _DenseDropdown(
                        value:
                            widget.bibleVersions.contains(
                              _style.bibleSubVersion,
                            )
                            ? _style.bibleSubVersion
                            : '',
                        items: widget.bibleVersions,
                        noneLabel: '표시 안 함',
                        onChanged: (version) => _update(
                          _style.copyWith(bibleSubVersion: version ?? ''),
                        ),
                      ),
                    ),
            ),
          ], width: _threeColorColumnWidth),
          for (final c in _positionColumns(
            vertical: _style.bibleTextPosition,
            offsetY: _style.bibleTextOffsetY,
            align: _style.bibleTextAlign,
            onVertical: (v) => _update(_style.copyWith(bibleTextPosition: v)),
            onOffsetY: (v) => _update(_style.copyWith(bibleTextOffsetY: v)),
            onAlign: (v) => _update(_style.copyWith(bibleTextAlign: v)),
          ))
            panelLock(c, unused),
          _column([
            _PropertyRow(
              label: '추가 역본',
              child: widget.bibleVersions.isEmpty
                  ? const _HintText('성경을 먼저 가져와 주세요.')
                  : _extraSwitchRow(
                      _DenseDropdown(
                        key: ValueKey(
                          'bible-extra:${_style.bibleSubVersion}:'
                          '${_style.bibleExtraVersion}',
                        ),
                        value:
                            widget.bibleVersions.contains(
                                  _style.bibleExtraVersion,
                                ) &&
                                _style.bibleExtraVersion !=
                                    _style.bibleSubVersion
                            ? _style.bibleExtraVersion
                            : '',
                        items: [
                          for (final version in widget.bibleVersions)
                            if (version != _style.bibleSubVersion) version,
                        ],
                        noneLabel: '표시 안 함',
                        onChanged: (version) => _update(
                          _style.copyWith(bibleExtraVersion: version ?? ''),
                        ),
                      ),
                    ),
            ),
            _ratioRow(
              '보조 크기',
              _style.bibleSubFontRatio,
              (v) => _style.copyWith(bibleSubFontRatio: v),
            ),
            _ratioRow(
              '추가 크기',
              _style.bibleExtraFontRatio,
              (v) => _style.copyWith(bibleExtraFontRatio: v),
            ),
          ]),
          // 한 열은 최대 3줄이라 줄 간격은 따로 한 열.
          _column([
            _PropertyRow(
              label: '줄 간격 %',
              child: _ValueSlider(
                value: _style.bibleLineSpacing * 100,
                min: 80,
                max: 200,
                divisions: 24,
                onChanged: (v) =>
                    _update(_style.copyWith(bibleLineSpacing: v.round() / 100)),
              ),
            ),
          ]),
        ],
      ),
      title,
    ];
  }

  // ── 찬양/성경 공용 묶음 ──

  /// 본문 상자의 세로 기준 + 미세 조정 + 가로 정렬.
  List<Widget> _positionColumns({
    required VerticalTextPosition vertical,
    required double offsetY,
    required HorizontalPosition align,
    required ValueChanged<VerticalTextPosition> onVertical,
    required ValueChanged<double> onOffsetY,
    required ValueChanged<HorizontalPosition> onAlign,
  }) {
    return [
      _column([
        _PropertyRow(
          label: '세로 기준',
          child: _OptionSegments<VerticalTextPosition>(
            values: VerticalTextPosition.values,
            selected: vertical,
            labelOf: (v) => v.label,
            onSelected: onVertical,
          ),
        ),
        _PropertyRow(
          label: '미세 조정',
          child: _OffsetSlider(value: offsetY, onChanged: onOffsetY),
        ),
        _PropertyRow(
          label: '가로 정렬',
          child: _OptionSegments<HorizontalPosition>(
            values: HorizontalPosition.values,
            selected: align,
            labelOf: (v) => v.label,
            onSelected: onAlign,
          ),
        ),
      ]),
    ];
  }

  /// 리본 한 줄 높이에 맞춘 작은 스위치.
  Widget _compactSwitch(bool value, ValueChanged<bool> onChanged) {
    return FittedBox(
      child: Switch(
        value: value,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onChanged: onChanged,
      ),
    );
  }

  /// 보조 언어(가사 아래 둘째 줄) 표시 스위치 + 언어/역본 선택.
  /// 렌더러 네 곳이 읽는 `include_english_lyrics` 하나라 찬양·성경 탭이 같은 값을 쓴다.
  /// 끄면 담아 둔 보조 가사는 그대로 두고 화면·PPTX 에서만 숨긴다(다시 켜면 바로 돌아온다).
  Widget _subLanguageSwitchRow(Widget selector) {
    final on = _style.includeEnglishLyrics;
    return Row(
      children: [
        Tooltip(
          message: on ? '보조 언어 끄기' : '보조 언어 켜기',
          child: SizedBox(
            height: 26,
            child: _compactSwitch(
              on,
              (v) => _update(_style.copyWith(includeEnglishLyrics: v)),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: IgnorePointer(
            ignoring: !on,
            child: Opacity(opacity: on ? 1 : 0.38, child: selector),
          ),
        ),
      ],
    );
  }

  /// 추가 보조(셋째 줄) 표시 스위치 + 언어/역본 선택. `include_extra_lyrics` 하나라
  /// 찬양·성경 탭이 같은 값을 쓴다([_subLanguageSwitchRow] 와 같은 방식).
  Widget _extraSwitchRow(Widget selector) {
    final on = _style.includeExtraLyrics;
    return Row(
      children: [
        Tooltip(
          message: on ? '추가 보조 끄기' : '추가 보조 켜기',
          child: SizedBox(
            height: 26,
            child: _compactSwitch(
              on,
              (v) => _update(_style.copyWith(includeExtraLyrics: v)),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: IgnorePointer(
            ignoring: !on,
            child: Opacity(opacity: on ? 1 : 0.38, child: selector),
          ),
        ),
      ],
    );
  }

  /// 추가 보조 색(찬양·성경 공통).
  Widget _extraColorField() {
    return ColorField(
      caption: '추가',
      dialogTitle: '추가 보조 색상 (찬양·성경 공통)',
      color: _style.extraTextColor,
      colors: widget.textSwatches,
      onSelected: (c) => _update(_style.copyWith(extraTextColor: c)),
    );
  }

  /// 보조·추가 보조 글자 크기(본문 대비 %). 본문 크기를 바꾸면 같이 따라간다.
  Widget _ratioRow(
    String label,
    double ratio,
    ExportStyle Function(double ratio) apply,
  ) {
    return _PropertyRow(
      label: '$label %',
      child: _FontSizeField(
        value: ratio * 100,
        min: 40,
        max: 120,
        onChanged: (v) => _update(apply(v / 100)),
      ),
    );
  }

  /// 제목: 왼쪽 열(표시·크기·색) + 오른쪽 열(위치 셋).
  /// 제목을 끄면 나머지는 흐리게 잠근다(자리를 유지해서 리본이 출렁이지 않게).
  _RibbonGroup _titleGroup({
    required bool visible,
    required double fontSize,
    required Color color,
    required HorizontalPosition horizontal,
    required VerticalTextPosition vertical,
    required double offsetY,
    required ValueChanged<bool> onVisible,
    required ValueChanged<double> onFontSize,
    required ValueChanged<Color> onColor,
    required ValueChanged<HorizontalPosition> onHorizontal,
    required ValueChanged<VerticalTextPosition> onVertical,
    required ValueChanged<double> onOffsetY,
    double minFontSize = 8,
    double maxFontSize = 28,
    // 주면 크기·색 칸만 빼고 모든 칸을 이것으로 잠근다(성경 '역본 나란히').
    Widget Function(Widget)? lockOthers,
  }) {
    // 잠긴 칸은 한 번만 흐리게 — '역본 나란히' 잠금이 제목 표시 잠금을 대신한다.
    Widget lockable(Widget child) =>
        lockOthers?.call(child) ??
        IgnorePointer(
          ignoring: !visible,
          child: Opacity(opacity: visible ? 1 : 0.38, child: child),
        );
    // '역본 나란히' 제목은 표시 스위치와 상관없이 늘 보이므로 크기·색 칸은 안 잠근다.
    Widget styleRow(Widget child) =>
        lockOthers == null ? lockable(child) : child;
    final sizeRow = _PropertyRow(
      label: '크기',
      child: _FontSizeField(
        value: fontSize,
        min: minFontSize,
        max: maxFontSize,
        onChanged: onFontSize,
      ),
    );

    return _RibbonGroup(
      label: '제목',
      columns: [
        _column([
          (lockOthers ?? (Widget w) => w)(
            _PropertyRow(
              label: '제목 표시',
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  height: 26,
                  child: _compactSwitch(visible, onVisible),
                ),
              ),
            ),
          ),
          styleRow(sizeRow),
          styleRow(
            _PropertyRow(
              label: '색상',
              child: ColorField(
                dialogTitle: '제목 색상',
                color: color,
                colors: widget.textSwatches,
                onSelected: onColor,
              ),
            ),
          ),
        ]),
        lockable(
          _column([
            _PropertyRow(
              label: '가로 위치',
              child: _OptionSegments<HorizontalPosition>(
                values: HorizontalPosition.values,
                selected: horizontal,
                labelOf: (v) => v.label,
                onSelected: onHorizontal,
              ),
            ),
            _PropertyRow(
              label: '세로 기준',
              child: _OptionSegments<VerticalTextPosition>(
                values: VerticalTextPosition.values,
                selected: vertical,
                labelOf: (v) => v.label,
                onSelected: onVertical,
              ),
            ),
            _PropertyRow(
              label: '미세 조정',
              child: _OffsetSlider(value: offsetY, onChanged: onOffsetY),
            ),
          ]),
        ),
      ],
    );
  }
}

// ── 리본 공용 조각 ────────────────────────────────────────────────────────

/// 리본 머리의 탭 버튼. 선택되면 밑줄이 생긴다.
class _RibbonTabButton extends StatelessWidget {
  const _RibbonTabButton({
    super.key,
    required this.tab,
    required this.isSelected,
    required this.onTap,
  });

  final _RibbonTab tab;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = isSelected ? cs.onSurface : cs.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isSelected ? cs.secondary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(tab.icon, size: 15, color: color),
            const SizedBox(width: 5),
            Text(
              tab.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 리본의 한 묶음: 왼쪽 위 묶음 이름 + 설정 열들.
class _RibbonGroup extends StatelessWidget {
  const _RibbonGroup({required this.label, required this.columns});

  final String label;
  final List<Widget> columns;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < columns.length; i++) ...[
          if (i > 0) const SizedBox(width: 16),
          columns[i],
        ],
      ],
    );
  }
}

/// 왼쪽 고정 폭 라벨 + 오른쪽 컨트롤 한 줄.
class _PropertyRow extends StatelessWidget {
  const _PropertyRow({required this.label, required this.child});

  static const double labelWidth = 64;

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 30),
      child: Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// 글자 크기를 1씩 조절하거나 직접 입력한다.
class _FontSizeField extends StatefulWidget {
  const _FontSizeField({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  State<_FontSizeField> createState() => _FontSizeFieldState();
}

class _FontSizeFieldState extends State<_FontSizeField> {
  late final TextEditingController _controller;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value.round().toString());
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(_FontSizeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && oldWidget.value != widget.value) {
      _controller.text = widget.value.round().toString();
    }
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    final parsed = int.tryParse(_controller.text);
    final value = parsed == null
        ? widget.value
        : parsed.clamp(widget.min, widget.max).toDouble();
    _controller.text = value.round().toString();
    if (value != widget.value) widget.onChanged(value);
  }

  void _step(int delta) {
    final current = (int.tryParse(_controller.text) ?? widget.value.round())
        .clamp(widget.min, widget.max);
    final next = (current + delta).clamp(widget.min, widget.max).toDouble();
    _controller.text = next.round().toString();
    if (next != widget.value) widget.onChanged(next);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _NudgeButton(
          tooltip: '글자 크기 1 줄이기',
          icon: Icons.remove,
          onPressed: widget.value <= widget.min ? null : () => _step(-1),
        ),
        SizedBox(
          width: 54,
          height: 28,
          child: TextField(
            controller: _controller,
            focusNode: _focus,
            key: const ValueKey('design-font-size-input'),
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _focus.unfocus(),
          ),
        ),
        _NudgeButton(
          tooltip: '글자 크기 1 늘리기',
          icon: Icons.add,
          onPressed: widget.value >= widget.max ? null : () => _step(1),
        ),
      ],
    );
  }
}

/// 작은 슬라이더 + 현재 값.
class _ValueSlider extends StatelessWidget {
  const _ValueSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.digits = 0,
  });

  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final int digits;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _CompactSlider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        _ValueBadge(text: value.toStringAsFixed(digits)),
      ],
    );
  }
}

/// 상단/중단/하단 기준선에서 위아래로 더 밀어 주는 미세 조정.
/// 슬라이더로 크게, 위/아래 버튼으로 한 칸(0.05인치)씩 움직인다.
/// 값 배지를 누르면 0(기본)으로 되돌린다. 본문과 제목이 같은 위젯을 쓴다.
class _OffsetSlider extends StatelessWidget {
  const _OffsetSlider({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  // 0.05를 더해 나가면 0.30000000000000004 같은 값이 남는다. 눈금에 맞춰 끊는다.
  static double _snap(double raw) {
    final steps = (clampTextOffsetY(raw) / kTextOffsetYStep).round();
    return clampTextOffsetY(
      double.parse((steps * kTextOffsetYStep).toStringAsFixed(2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = clampTextOffsetY(value);
    final label = current == 0
        ? '기본'
        : '${current > 0 ? '+' : '-'}${current.abs().toStringAsFixed(2)}';

    void nudge(double delta) {
      final next = _snap(current + delta);
      if (next != current) onChanged(next);
    }

    return Row(
      children: [
        _NudgeButton(
          tooltip: '위로 조금',
          icon: Icons.keyboard_arrow_up_rounded,
          onPressed: current <= kMinTextOffsetY
              ? null
              : () => nudge(-kTextOffsetYStep),
        ),
        Expanded(
          child: _CompactSlider(
            min: kMinTextOffsetY,
            max: kMaxTextOffsetY,
            divisions: ((kMaxTextOffsetY - kMinTextOffsetY) / kTextOffsetYStep)
                .round(),
            value: current,
            onChanged: (next) => onChanged(_snap(next)),
          ),
        ),
        _NudgeButton(
          tooltip: '아래로 조금',
          icon: Icons.keyboard_arrow_down_rounded,
          onPressed: current >= kMaxTextOffsetY
              ? null
              : () => nudge(kTextOffsetYStep),
        ),
        const SizedBox(width: 2),
        _ValueBadge(
          text: label,
          tooltip: current == 0 ? null : '눌러서 기본값으로',
          onTap: current == 0 ? null : () => onChanged(0),
        ),
      ],
    );
  }
}

class _NudgeButton extends StatelessWidget {
  const _NudgeButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      iconSize: 18,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 24, height: 28),
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }
}

/// 여백을 줄인 슬라이더. 기본 Slider 는 위아래 48px 을 차지한다.
class _CompactSlider extends StatelessWidget {
  const _CompactSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      child: SizedBox(
        height: 28,
        child: Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// 슬라이더 오른쪽 현재 값 표시. [onTap] 이 있으면 눌러서 초기화한다.
class _ValueBadge extends StatelessWidget {
  const _ValueBadge({required this.text, this.tooltip, this.onTap});

  final String text;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = onTap != null;
    final badge = Material(
      color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.control),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 22,
          child: Center(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? badge : Tooltip(message: tooltip!, child: badge);
  }
}

/// 상단/중단/하단, 왼쪽/가운데/오른쪽 같은 짧은 선택지.
class _OptionSegments<T> extends StatelessWidget {
  const _OptionSegments({
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    // SegmentedButton 은 고유 너비 아래로 안 줄어든다. 패널이 좁으면
    // 오른쪽으로 넘치고 글자도 '상/단' 으로 쪼개지므로 통째로 축소한다.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: SegmentedButton<T>(
        segments: [
          for (final value in values)
            ButtonSegment<T>(value: value, label: Text(labelOf(value))),
        ],
        selected: {selected},
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 10),
          ),
          // 새 TextStyle 로 덮으면 테마 글꼴이 빠지므로 테마 스타일에서 크기만 바꾼다.
          textStyle: WidgetStatePropertyAll(
            Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12),
          ),
        ),
        onSelectionChanged: (selection) => onSelected(selection.first),
      ),
    );
  }
}

/// 보조 언어·역본 드롭다운. [noneLabel] 이 있으면 맨 위에 '' 값으로 넣는다.
class _DenseDropdown extends StatelessWidget {
  const _DenseDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.noneLabel,
  });

  final String? value;
  final List<String> items;
  final ValueChanged<String?> onChanged;
  final String? noneLabel;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty && noneLabel == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return DropdownButtonFormField<String>(
      isExpanded: true,
      isDense: true,
      initialValue: value,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontSize: 12, color: cs.onSurface),
      icon: Icon(
        Icons.expand_more_rounded,
        size: 16,
        color: cs.onSurfaceVariant,
      ),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: cs.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
      ),
      items: [
        if (noneLabel != null)
          DropdownMenuItem(value: '', child: Text(noneLabel!)),
        for (final item in items)
          DropdownMenuItem(value: item, child: Text(item)),
      ],
      onChanged: onChanged,
    );
  }
}

class _HintText extends StatelessWidget {
  const _HintText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

// ── PreviewBox ────────────────────────────────────────────────────────────

class _PreviewBox extends StatelessWidget {
  const _PreviewBox({
    required this.style,
    required this.previewItem,
    this.bibleVersions = const [],
  });

  final ExportStyle style;
  final StagingItem? previewItem;

  // 성경 '역본 나란히' 제목·이름표를 풀 역본 목록. 비면 제목 = 참조, 이름표 없음.
  final List<String> bibleVersions;

  @override
  Widget build(BuildContext context) {
    final String sampleText;
    final String sampleEnglishText;
    final String sampleExtraText;
    final String? titleText;
    final bool isBible;
    String? imagePath;

    switch (previewItem) {
      case ImageStagingItem(:final imagePaths):
        sampleText = '';
        sampleEnglishText = '';
        sampleExtraText = '';
        titleText = null;
        isBible = false;
        imagePath = imagePaths.isEmpty ? null : imagePaths.first;
      case SongStagingItem(:final song):
        final first = song.pairedPages.firstOrNull;
        sampleText = first?.korean ?? song.displayTitle;
        sampleEnglishText = first?.english ?? '';
        sampleExtraText = first?.extra ?? '';
        titleText = song.displayTitle;
        isBible = false;
      case BibleStagingItem(
        :final text,
        :final slideTitle,
        :final subText,
        :final extraText,
      ):
        sampleText = text;
        sampleEnglishText = subText;
        sampleExtraText = extraText;
        titleText = slideTitle;
        isBible = true;
      case BlankStagingItem(
        :final mainText,
        :final englishText,
        :final extraText,
      ):
        sampleText = mainText;
        sampleEnglishText = englishText;
        sampleExtraText = extraText;
        titleText = null;
        isBible = false;
      case null:
        sampleText = '선택한 항목이 여기에 미리보기로 보입니다.';
        sampleEnglishText = '';
        sampleExtraText = '';
        titleText = null;
        isBible = false;
    }

    return AspectRatio(
      aspectRatio: 13.333 / 7.5,
      // 테두리: 어두운 테마에서 검은 슬라이드가 패널에 묻히지 않게.
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(color: Theme.of(context).colorScheme.outline),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: SlideRenderView(
            data: SlidePageData(
              mainText: sampleText,
              englishText: sampleEnglishText,
              extraText: sampleExtraText,
              title: titleText,
              isBible: isBible,
              pageIndex: 0,
              totalPages: 1,
              style: style,
              imagePath: imagePath,
              bibleHeader: switch (previewItem) {
                final BibleStagingItem b => bibleHeaderFor(
                  reference: b.slideTitle,
                  subText: b.subText,
                  extraText: b.extraText,
                  style: style,
                  versions: bibleVersions,
                ),
                _ => null,
              },
            ),
          ),
        ),
      ),
    );
  }
}

// ── SongEditDialog ────────────────────────────────────────────────────────

// ── 업데이트 배너 ─────────────────────────────────────────────────────

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.version,
    required this.isDownloading,
    required this.progress,
    required this.onUpdate,
    required this.onDismiss,
  });

  final String version;
  final bool isDownloading;
  final double progress;
  final VoidCallback onUpdate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        children: [
          Icon(Icons.system_update_rounded, color: scheme.onPrimaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: isDownloading
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '업데이트 다운로드 중... ${(progress * 100).toStringAsFixed(0)}%',
                        style: TextStyle(color: scheme.onPrimaryContainer),
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: progress > 0 ? progress : null,
                      ),
                    ],
                  )
                : Text(
                    '새 버전 v$version이 출시되었습니다.',
                    style: TextStyle(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
          if (!isDownloading) ...[
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: onUpdate,
              child: const Text('지금 업데이트'),
            ),
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.close),
              color: scheme.onPrimaryContainer,
              tooltip: '닫기',
              onPressed: onDismiss,
            ),
          ],
        ],
      ),
    );
  }
}

// ── 악보 가사 추출 결과 ────────────────────────────────────────────────────

/// 악보에서 읽어 온 가사를 보여 주고 고칠 수 있게 한다.
/// '곡으로 저장'을 누르면 고친 가사를 돌려주고, 닫으면 null.
class _SheetLyricsDialog extends StatefulWidget {
  const _SheetLyricsDialog({required this.title, required this.lyrics});

  final String title;
  final String lyrics;

  @override
  State<_SheetLyricsDialog> createState() => _SheetLyricsDialogState();
}

class _SheetLyricsDialogState extends State<_SheetLyricsDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.lyrics,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: _controller.text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('가사를 복사했습니다.')));
  }

  void _saveAsSong() {
    final lyrics = _controller.text.trim();
    if (lyrics.isEmpty) return;
    Navigator.of(context).pop(lyrics);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 700),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.music_note_rounded,
                    size: 22,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '악보 가사 추출',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: TextField(
                  controller: _controller,
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration(
                    labelText: '읽어 온 가사',
                    hintText: '오선 아래 글자만 읽습니다. 잘못 읽은 곳은 고쳐서 쓰세요.',
                    helperText: '빈 줄 = 페이지 구분',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _copy,
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('복사'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('닫기'),
                  ),
                  FilledButton.icon(
                    onPressed: _saveAsSong,
                    icon: const Icon(Icons.library_add_rounded, size: 18),
                    label: const Text('곡으로 저장'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── 곡 편집 다이얼로그 ─────────────────────────────────────────────────

/// 원본 곡(라이브러리)을 고친 뒤 콘티의 같은 곡 항목 중 바꿀 대상과 건너뛸 수.
/// 대상 = 곡 전체를 담은 항목(원본 가사가 고치기 전 라이브러리 가사 [before] 와 같음).
/// 나누었거나 콘티에서 가사를 고친 항목은 [skipped] 로만 센다.
@visibleForTesting
({List<int> targets, int skipped}) stagedSongUpdatePlan(
  List<({int uid, StagingItem item})> items, {
  required int songId,
  required PraiseSong before,
}) {
  final targets = <int>[];
  var skipped = 0;
  for (final entry in items) {
    final item = entry.item;
    if (item is! SongStagingItem || item.song.id != songId) continue;
    // 콘티 쪽에서 따로 고친 코드·원래 조도 덮지 않는다(§3-9).
    if (item.song.lyrics == before.lyrics &&
        item.song.chordLyrics == before.chordLyrics &&
        item.song.chordKey == before.chordKey &&
        item.song.songForm == before.songForm) {
      targets.add(entry.uid);
    } else {
      skipped++;
    }
  }
  return (targets: targets, skipped: skipped);
}

/// '콘티도 바꿀까요' 로 바꿀 때의 새 곡. 코드·가사는 [updated], 조 바꾸기·♯/♭ 은 [old] 항목 것(§3-9).
@visibleForTesting
PraiseSong stagedSongReplacement(PraiseSong old, PraiseSong updated) =>
    updated.copyWith(
      chordTranspose: old.chordTranspose,
      chordAccidental: old.chordAccidental,
      contiTitle: old.contiTitle,
    );

/// 곡 편집 창에서 실제로 바뀐 게 있는지. 제목·원본·기본 보조(영어) 가사와,
/// 저장한 다른 언어 번역([newSubLyrics])이 기존 번역([oldTranslations])과 모두 같으면 false.
@visibleForTesting
bool songEditChanged({
  required PraiseSong before,
  required PraiseSong edited,
  required Map<String, String> oldTranslations,
  required Map<String, String> newSubLyrics,
  required String defaultSubLanguage,
}) {
  if (before.title != edited.title ||
      before.lyrics != edited.lyrics ||
      before.englishLyrics != edited.englishLyrics ||
      before.chordLyrics != edited.chordLyrics ||
      before.chordKey != edited.chordKey ||
      before.songForm != edited.songForm) {
    return true;
  }
  for (final entry in newSubLyrics.entries) {
    if (entry.key == defaultSubLanguage) continue;
    if ((oldTranslations[entry.key] ?? '') != entry.value) return true;
  }
  return false;
}

/// 원본 곡을 고친 뒤 '콘티에 담긴 같은 곡도 바꿀까요?' 창. true = 콘티도 바꾸기.
/// 기본(autofocus, Enter)은 '그대로 두기'다 — 콘티는 명시적으로만 바뀐다.
@visibleForTesting
class StagedSongUpdateDialog extends StatelessWidget {
  const StagedSongUpdateDialog({
    super.key,
    required this.count,
    this.skipped = 0,
  });

  final int count;
  final int skipped;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('콘티에 담긴 곡도 바꿀까요?'),
      content: Text(
        '콘티에 담긴 이 곡 $count개 항목도 고친 가사로 바꿀까요?\n'
        '(콘티에서만 고친 가사는 사라집니다)'
        '${skipped > 0 ? '\n\n라이브러리 가사와 다른 항목 $skipped개(나누었거나 콘티에서 고친 항목)는 그대로 둡니다.' : ''}',
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('콘티도 바꾸기'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('그대로 두기'),
        ),
      ],
    );
  }
}

/// 원본을 다시 구워 PPT 항목 [uid] 의 장 수가 [oldCount] → [newCount] 로 바뀔 때
/// 지운 페이지 표시(`uid:페이지`)와 메모를 맞춘다. 지운 페이지 표시가 풀렸으면 true.
///
/// 장 수가 같으면 페이지가 그대로 대응한다고 보고 아무것도 안 건드린다. 다르면 어느 페이지가
/// 어디로 갔는지 알 수 없으므로 지운 표시는 풀고, 메모는 남는 범위 안의 것만 둔다.
/// 자동 여백은 항목 끝(`uid:장수`)에 붙으므로 그 표시·메모는 새 끝으로 옮긴다 —
/// 안 옮기면 장 수가 늘 때 여백 메모가 실제 페이지에 붙는다.
@visibleForTesting
bool remapReloadedPages({
  required int uid,
  required int oldCount,
  required int newCount,
  required Set<String> deletedKeys,
  required Map<String, String> notes,
}) {
  if (oldCount == newCount) return false;
  String key(int page) => '$uid:$page';

  var restored = false;
  for (var j = 0; j < oldCount; j++) {
    if (deletedKeys.remove(key(j))) restored = true;
  }
  if (deletedKeys.remove(key(oldCount))) deletedKeys.add(key(newCount));

  final spacerNote = notes.remove(key(oldCount));
  for (var j = newCount; j < oldCount; j++) {
    notes.remove(key(j));
  }
  if (spacerNote != null) notes[key(newCount)] = spacerNote;
  return restored;
}

/// 번역 때문에 곡 [uid] 의 장 수가 [oldCount] → [newCount] 로 바뀔 때. 번역은 끝에만 붙거나 빠지므로
/// 앞 페이지 번호는 그대로다 — 지운 표시·메모는 두고([remapReloadedPages] 와 달리 풀지 않는다),
/// 자동 여백(`uid:장수`) 것만 새 끝으로 옮기고 줄어든 범위 밖 것은 버린다.
@visibleForTesting
void remapTrailingPages({
  required int uid,
  required int oldCount,
  required int newCount,
  required Set<String> deletedKeys,
  required Map<String, String> notes,
}) {
  if (oldCount == newCount) return;
  String key(int page) => '$uid:$page';
  final spacerDeleted = deletedKeys.remove(key(oldCount));
  final spacerNote = notes.remove(key(oldCount));
  for (var j = newCount; j < oldCount; j++) {
    deletedKeys.remove(key(j));
    notes.remove(key(j));
  }
  if (spacerDeleted) deletedKeys.add(key(newCount));
  if (spacerNote != null) notes[key(newCount)] = spacerNote;
}

/// 콘티 목록에서 같은 이름 항목(나누기·복사로 생김)을 가르는 번호. 같은 제목이 둘 이상이면
/// 위에서부터 n/total, 하나뿐이거나 빈 제목이면 null. 저장하지 않고 화면에서만 센다.
@visibleForTesting
List<({int n, int total})?> sameTitleOrdinals(List<String> titles) {
  final total = <String, int>{};
  for (final t in titles) {
    if (t.isNotEmpty) total[t] = (total[t] ?? 0) + 1;
  }
  final seen = <String, int>{};
  return [
    for (final t in titles)
      if (t.isEmpty || total[t]! < 2)
        null
      else
        (n: seen[t] = (seen[t] ?? 0) + 1, total: total[t]!),
  ];
}

/// 같은 곡인지: 곡 id 가 같거나, 하나라도 id 가 없으면 제목이 같다.
bool _isSameSong(PraiseSong a, PraiseSong b) =>
    a.id != null && b.id != null ? a.id == b.id : a.title == b.title;

/// 곡 묶음의 제목을 정하는 조각: 첫 곡, 곡이 없으면 첫 항목.
({int uid, StagingItem item}) songTitleEntry(
  ContiSongRun song,
  List<({int uid, StagingItem item})> items,
) {
  final pieces = items.where((e) => song.uids.contains(e.uid));
  return pieces.where((e) => e.item is SongStagingItem).firstOrNull ??
      pieces.first;
}

/// 곡 줄에서 배경을 걸 조각: 편집 페이지·PPT 이미지·설교 제목은 뺀다.
Set<int> songBackgroundUids(
  ContiSongRun song,
  List<({int uid, StagingItem item})> items,
  Map<int, SlideBackground> backgrounds,
) => {
  for (final e in items.where((e) => song.uids.contains(e.uid)))
    if (e.item is! ImageStagingItem && backgrounds[e.uid]?.isSermon != true)
      e.uid,
};

/// 곡 줄에서 헌금송으로 할 조각: 곡과 빈 페이지(곡 끝에서 떼어 낸 문구 없는 빈 페이지도 — 나누기 전 곡과 같게).
Set<int> songOfferingUids(
  ContiSongRun song,
  List<({int uid, StagingItem item})> items,
  Map<int, SlideBackground> backgrounds,
) => {
  for (final e in items.where((e) => song.uids.contains(e.uid)))
    if (switch (e.item) {
      SongStagingItem() => true,
      BlankStagingItem(:final media) =>
        media == null && backgrounds[e.uid]?.isSermon != true,
      _ => false,
    })
      e.uid,
};

/// 장 수 [total] 인 항목에서 [taken] 장만 떼어 낸 조각의 배경. 클릭 단계 여러 장인 편집 페이지를 일부만 떼면
/// 요소 목록이 그 장들과 안 맞으므로 요소를 빼 일반 그림 페이지로 둔다(통째면 [background] 그대로).
/// 나누기·옮기기(`_rebuildItem`)·복사(`_slidesToPieces`)가 같이 쓴다.
@visibleForTesting
SlideBackground? pieceBackground(
  SlideBackground? background,
  int total,
  int taken,
) => background?.isFreePage == true && taken < total
    ? background!.copyWith(pageElements: null)
    : background;

/// 콘티 저장용 배경. 지운 장이 있는 클릭 단계 편집 페이지는 저장되는 그림(지운 장 뺌)과 요소 목록의
/// 단계 수가 안 맞아 불러올 때 지운 장까지 다시 구워지므로 [pieceBackground] 처럼 요소를 뺀다.
/// 작업 콘티의 배경은 그대로 둔다. `.wsconti`·클라우드는 저장한 콘티에서 나가므로 같이 맞는다.
@visibleForTesting
Map<int, SlideBackground> savedBackgrounds(
  List<({int uid, StagingItem item})> items,
  Map<int, SlideBackground> backgrounds,
  Set<String> deletedKeys,
) {
  final out = Map.of(backgrounds);
  for (final (:uid, :item) in items) {
    final background = out[uid];
    if (background?.isFreePage != true) continue;
    final total = _PraiseHomePageState._pageCount(item);
    var kept = 0;
    for (var j = 0; j < total; j++) {
      if (!deletedKeys.contains(_PraiseHomePageState._slideKey(uid, j))) kept++;
    }
    out[uid] = pieceBackground(background, total, kept)!;
  }
  return out;
}

/// [item] 의 [pages](원래 페이지 번호, 오름차순)만 담은 항목들. 나누기·복사·옮기기가 같이 쓴다.
/// 곡 끝의 빈 페이지는 가사로 담으면 사라지므로 빈 페이지 항목으로 뗀다(가사가 하나도 없으면
/// 전부 빈 페이지 항목). [from] 은 각 항목에 들어간 원래 페이지 번호.
/// 페이지 전부면 원래 항목을 그대로 돌려준다(PPT 원본 경로가 남게). 원본의 일부만 담은 PPT 는
/// 다시 구우면 전 페이지가 들어오므로 원본 경로를 뺀다.
@visibleForTesting
List<({StagingItem item, List<int> from})> itemsFromPages(
  StagingItem item,
  List<int> pages,
) {
  if (pages.isEmpty) return const [];
  if (pages.length == _PraiseHomePageState._pageCount(item)) {
    return [(item: item, from: pages)];
  }
  switch (item) {
    case SongStagingItem(:final song):
      final all = song.pairedPages;
      bool isEmpty(int j) => all[j].isEmptyPage;
      var end = pages.length;
      while (end > 0 && isEmpty(pages[end - 1])) {
        end--;
      }
      return [
        if (end > 0)
          (
            item: SongStagingItem(
              _PraiseHomePageState._songWithPages(song, [
                for (final j in pages.take(end)) all[j],
              ]),
            ),
            from: pages.sublist(0, end),
          ),
        for (final j in pages.skip(end))
          (item: const BlankStagingItem(), from: [j]),
      ];
    case ImageStagingItem(:final sourceName, :final imagePaths):
      return [
        (
          item: ImageStagingItem(
            sourceName: sourceName,
            imagePaths: [for (final j in pages) imagePaths[j]],
          ),
          from: pages,
        ),
      ];
    default:
      return [(item: item, from: pages)];
  }
}

/// 발표 보기 슬라이드. 동영상·음악·유튜브 페이지에는 무엇이 나가는지 표시를 얹는다.
/// 앱 화면 전용이다 — [SlideRenderView] 는 그대로라 관객 창·PPTX 로 글자가 새지 않는다.
/// PPT 안 동영상(이미지가 있는 페이지)은 그 그림이 보이니 평소대로 그린다.
class ConsoleSlideView extends StatelessWidget {
  const ConsoleSlideView({super.key, required this.data});

  final SlidePageData data;

  @override
  Widget build(BuildContext context) {
    final media = data.imagePath == null ? data.media : null;
    if (media == null) return SlideRenderView(data: data);
    final cs = Theme.of(context).colorScheme;
    // 음악은 문구·배경이 그대로 보이고, 동영상·유튜브는 영상이 화면을 덮는다.
    final isAudio = media.kind == MediaKind.audio;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (isAudio)
          SlideRenderView(data: data)
        else
          ColoredBox(color: cs.surfaceContainerHighest),
        LayoutBuilder(
          builder: (context, constraints) {
            final fontSize = (constraints.maxHeight * 0.1).clamp(10.0, 20.0);
            return Align(
              alignment: isAudio ? Alignment.bottomCenter : Alignment.center,
              child: Container(
                margin: const EdgeInsets.all(4),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      SlideRenderView.mediaIcon(media.kind),
                      size: fontSize * 1.2,
                      color: cs.onSurface,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        media.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: fontSize,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SlideThumbnail extends StatelessWidget {
  const _SlideThumbnail({
    required this.data,
    required this.isSelected,
    required this.index,
    this.chordBadge = false,
    this.formLabels = const [],
    required this.onTap,
    this.onDoubleTap,
    required this.onMenu,
  });

  final SlidePageData data;

  /// 코드 있는 곡 항목의 첫 페이지 — 작은 ♪ 배지. 코드 자체는 썸네일에 안 그린다.
  final bool chordBadge;

  /// 송폼 라벨 — 좌하단 작은 배지(코드 ♪ 배지가 있으면 그 오른쪽). 관객 화면엔 안 나간다.
  final List<SectionLabel> formLabels;

  final bool isSelected;
  final int index;
  final VoidCallback onTap;
  // 있으면 원클릭(onTap)은 더블클릭이 아닌지 가린 뒤(약 0.3초) 불린다.
  final VoidCallback? onDoubleTap;
  // 우클릭한 자리(화면 전체 좌표).
  final ValueChanged<Offset> onMenu;

  static const double _aspectRatio = 13.333 / 7.5;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 넘친 비율. 안 넘치면 null.
    final ratio = SlideTextLayout.cachedOverflowRatio(data);
    final overflow = ratio > SlideTextLayout.overflowThreshold ? ratio : null;

    return Tooltip(
      message: onDoubleTap == null ? '' : '클릭: 선택 / 더블클릭: 이동 / 우클릭: 메뉴',
      waitDuration: const Duration(milliseconds: 1200),
      child: GestureDetector(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        onSecondaryTapUp: (d) => onMenu(d.globalPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Stack(
                children: [
                  // 선택: 진한 테두리 + 안쪽 바탕색 틈. 슬라이드가 어두워도
                  // 테두리가 슬라이드에 묻히지 않게 틈을 둔다.
                  Container(
                    padding: EdgeInsets.all(isSelected ? 2 : 0),
                    decoration: BoxDecoration(
                      color: isSelected ? cs.surface : null,
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      border: Border.all(
                        color: isSelected ? cs.primary : cs.outlineVariant,
                        width: isSelected ? 3.5 : 1,
                      ),
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: cs.primary.withValues(alpha: 0.5),
                                blurRadius: 10,
                                spreadRadius: 2,
                              ),
                            ]
                          : null,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: AspectRatio(
                        aspectRatio: _aspectRatio,
                        child: ConsoleSlideView(data: data),
                      ),
                    ),
                  ),
                  if (chordBadge)
                    Positioned(
                      bottom: 4,
                      left: 4,
                      child: Tooltip(
                        message: "코드 있는 곡 (발표 보기 '코드 보기'·싱어 화면에서 보입니다)",
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            '♪',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: chordKeyBadgeColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (formLabels.isNotEmpty)
                    Positioned(
                      bottom: 4,
                      left: chordBadge ? 26 : 4,
                      child: IgnorePointer(
                        child: FormThumbBadge(labels: formLabels),
                      ),
                    ),
                  if (overflow != null) ...[
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: cs.error, width: 2),
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 4,
                      right: 4,
                      child: Tooltip(
                        message:
                            '가사가 상자를 넘습니다 '
                            '(${SlideTextLayout.overflowLabel(overflow)})',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: cs.error,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '넘침',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: cs.onError,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: isSelected
                  ? BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(8),
                    )
                  : null,
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.3,
                  color: isSelected ? cs.onPrimary : cs.onSurfaceVariant,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── SlideQuickEditDialog ──────────────────────────────────────────────────

class _SlideQuickEditDialog extends StatefulWidget {
  const _SlideQuickEditDialog({
    required this.mainText,
    required this.englishText,
    this.extraText = '',
    required this.isBible,
    this.title,
    this.heading = '슬라이드 수정',
    this.helper,
    this.subLabel,
    this.extraLabel,
    this.mainMaxLines = 7,
    this.formatStyle,
    this.format,
    this.swatches = const [],
    this.onConvert,
  });

  /// 있으면 '자유 편집 페이지로 바꾸기' 버튼을 보인다(찬양·성경 글 페이지만).
  final VoidCallback? onConvert;

  /// 이 페이지 글자 모양(색·크기) 줄을 보일 때만 — 줄이 쓸 전역 스타일·현재 서식·색 견본.
  final ExportStyle? formatStyle;
  final PageEntry? format;
  final List<Color> swatches;

  final String mainText;
  final String englishText;

  /// 추가 보조 줄(관객 화면 셋째 줄).
  final String extraText;
  final bool isBible;
  final String? title;
  final String heading;
  final String? helper;
  // 보조 칸 라벨. 콘티 임시 수정은 어느 언어 칸인지 이름으로 알려 준다.
  final String? subLabel;
  final String? extraLabel;
  final int mainMaxLines;

  @override
  State<_SlideQuickEditDialog> createState() => _SlideQuickEditDialogState();
}

class _SlideQuickEditDialogState extends State<_SlideQuickEditDialog> {
  late final TextEditingController _mainCtrl;
  late final TextEditingController _englishCtrl;
  late final TextEditingController _extraCtrl;
  late PageEntry? _format = widget.format;

  @override
  void initState() {
    super.initState();
    // 커서를 맨 앞에 둔다. 선택이 없으면 데스크탑은 포커스 때 끝으로 보내서
    // 긴 가사가 마지막 줄까지 스크롤된 채로 열린다.
    _mainCtrl = TextEditingController.fromValue(
      TextEditingValue(
        text: widget.mainText,
        selection: const TextSelection.collapsed(offset: 0),
      ),
    );
    _englishCtrl = TextEditingController.fromValue(
      TextEditingValue(
        text: widget.englishText,
        selection: const TextSelection.collapsed(offset: 0),
      ),
    );
    _extraCtrl = TextEditingController.fromValue(
      TextEditingValue(
        text: widget.extraText,
        selection: const TextSelection.collapsed(offset: 0),
      ),
    );
  }

  @override
  void dispose() {
    _mainCtrl.dispose();
    _englishCtrl.dispose();
    _extraCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final titleLabel = widget.title != null
        ? '${widget.heading} — ${widget.title}'
        : widget.heading;
    return AlertDialog(
      title: Text(titleLabel),
      // 창이 낮으면 긴 본문 칸이 다이얼로그 높이를 넘긴다. 스크롤로 받아 준다.
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _mainCtrl,
                maxLines: widget.mainMaxLines,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '본문',
                  helperText: widget.helper,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _englishCtrl,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText:
                      widget.subLabel ??
                      (widget.isBible ? '보조 역본 본문 (선택)' : '보조 언어 가사 (선택)'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _extraCtrl,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText:
                      widget.extraLabel ??
                      (widget.isBible ? '추가 역본 본문 (선택)' : '추가 보조 가사 (선택)'),
                  border: const OutlineInputBorder(),
                ),
              ),
              if (widget.formatStyle != null) ...[
                const SizedBox(height: 12),
                PageFormatEditor(
                  entry: _format,
                  style: widget.formatStyle!,
                  isBible: widget.isBible,
                  swatches: widget.swatches,
                  onChanged: (f) => setState(() => _format = f),
                ),
              ],
              if (widget.onConvert != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onConvert!();
                    },
                    icon: const Icon(Icons.brush_outlined, size: 18),
                    label: const Text('이 페이지를 자유 편집 페이지로 바꾸기… (일부 글자만 서식)'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            _mainCtrl.text,
            _englishCtrl.text,
            _extraCtrl.text,
            _format,
          )),
          child: const Text('적용'),
        ),
      ],
    );
  }
}

// ── ContiListDialog ───────────────────────────────────────────────────────

class _ContiListDialog extends StatefulWidget {
  const _ContiListDialog({
    required this.contis,
    required this.onDelete,
    required this.onExport,
    required this.onImport,
    this.onUploadToCloud,
    this.onOpenCloud,
    this.onCancelCloud,
  });

  final List<WorshipConti> contis;
  final Future<void> Function(WorshipConti) onDelete;
  final Future<void> Function(WorshipConti) onExport;
  final Future<List<WorshipConti>?> Function() onImport;

  /// 동기화 접속 키를 넣었을 때만 — 콘티를 클라우드에 올리기 / 클라우드 콘티 목록 열기.
  final Future<bool> Function(WorshipConti)? onUploadToCloud;
  final VoidCallback? onOpenCloud;

  /// 올리는 중인 것을 끊는다(오래 걸리면 손으로).
  final VoidCallback? onCancelCloud;

  @override
  State<_ContiListDialog> createState() => _ContiListDialogState();
}

class _ContiListDialogState extends State<_ContiListDialog> {
  late final List<WorshipConti> _contis;

  /// 올리는 중(버튼을 막는다 — 오래 걸려서 여러 번 누르기 쉽다)·이번에 올린 콘티 id.
  final _uploading = <int>{};
  final _uploaded = <int>{};

  Future<void> _upload(WorshipConti conti) async {
    setState(() => _uploading.add(conti.id));
    try {
      final done = await widget.onUploadToCloud!(conti);
      if (done && mounted) setState(() => _uploaded.add(conti.id));
    } catch (error) {
      if (!mounted || isCancelled(error)) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('클라우드에 올리지 못했습니다'),
          content: Text(
            error is FileSystemException ? error.message : '$error',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('확인'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _uploading.remove(conti.id));
    }
  }

  @override
  void initState() {
    super.initState();
    _contis = List.of(widget.contis);
  }

  Future<void> _delete(WorshipConti conti) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('콘티 삭제'),
        content: Text('"${conti.name}"을(를) 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.onDelete(conti);
    if (!mounted) return;
    setState(() => _contis.removeWhere((c) => c.id == conti.id));
  }

  Future<void> _import() async {
    final contis = await widget.onImport();
    if (contis == null || !mounted) return;
    setState(
      () => _contis
        ..clear()
        ..addAll(contis),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('예배 콘티 불러오기'),
      contentPadding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
      content: SizedBox(
        width: 420,
        child: _contis.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '저장된 콘티가 없습니다',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            : ListView.separated(
                shrinkWrap: true,
                itemCount: _contis.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final conti = _contis[i];
                  final cs = Theme.of(context).colorScheme;
                  return ListTile(
                    leading: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.view_agenda_outlined,
                          size: 18,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                    title: Text(
                      conti.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${formatContiDate(conti.createdAt)}  ·  ${conti.itemCount}개',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.onUploadToCloud != null)
                          IconButton(
                            icon: _uploading.contains(conti.id)
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(
                                    _uploaded.contains(conti.id)
                                        ? Icons.cloud_done_rounded
                                        : Icons.cloud_upload_outlined,
                                    size: 20,
                                  ),
                            tooltip: _uploading.contains(conti.id)
                                ? '올리는 중 — 누르면 취소'
                                : _uploaded.contains(conti.id)
                                ? '클라우드에 올렸습니다(다시 누르면 덮어쓰기)'
                                : '클라우드에 올리기',
                            onPressed: _uploading.contains(conti.id)
                                ? widget.onCancelCloud
                                : () => _upload(conti),
                          ),
                        IconButton(
                          icon: const Icon(Icons.ios_share_rounded, size: 20),
                          tooltip: '파일로 내보내기 (다른 PC 로 옮기기)',
                          onPressed: () => widget.onExport(conti),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                          ),
                          tooltip: '삭제',
                          color: Colors.red.shade300,
                          onPressed: () => _delete(conti),
                        ),
                      ],
                    ),
                    onTap: () => Navigator.of(context).pop(conti),
                  );
                },
              ),
      ),
      actions: [
        if (widget.onOpenCloud != null)
          TextButton.icon(
            onPressed: () {
              // 받은 콘티가 목록에 보이도록 이 창은 닫고 클라우드 창을 연다.
              Navigator.of(context).pop();
              widget.onOpenCloud!();
            },
            icon: const Icon(Icons.cloud_download_outlined, size: 18),
            label: const Text('클라우드에서 내려받기'),
          ),
        TextButton.icon(
          onPressed: _import,
          icon: const Icon(Icons.file_open_outlined, size: 18),
          label: const Text('파일에서 가져오기'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
      ],
    );
  }
}

// ── LogViewerDialog ───────────────────────────────────────────────────────

class _LogViewerDialog extends StatelessWidget {
  const _LogViewerDialog({
    required this.logs,
    required this.logFilePath,
    required this.onOpenFolder,
  });

  final String logs;
  final String? logFilePath;
  final VoidCallback? onOpenFolder;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('저장된 로그'),
      content: SizedBox(
        width: 640,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (logFilePath != null)
              Text(
                logFilePath!,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E1E),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                padding: const EdgeInsets.all(12),
                child: SingleChildScrollView(
                  child: SelectableText(
                    logs,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (onOpenFolder != null)
          TextButton.icon(
            onPressed: () {
              onOpenFolder!();
              Navigator.of(context).pop();
            },
            icon: const Icon(Icons.folder_open_rounded, size: 16),
            label: const Text('로그 폴더 열기'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}

// ── _BackgroundImagePicker ────────────────────────────────────────────────

class _BackgroundImagePicker extends StatelessWidget {
  const _BackgroundImagePicker({
    required this.library,
    required this.imagePath,
    required this.onChanged,
  });

  final BackgroundImageLibrary library;
  final String? imagePath;
  final ValueChanged<String?> onChanged;

  /// 공통 배경 이미지 모음에서 고른다(헌금송·항목 배경과 같은 모음).
  Future<void> _pick(BuildContext context) async {
    final result = await showDialog<({String? path})>(
      context: context,
      builder: (ctx) {
        var selected = imagePath;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('전체 배경 이미지'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: BackgroundImageGallery(
                  library: library,
                  selected: selected,
                  onChanged: (path) => setDialogState(() => selected = path),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop((path: selected)),
                child: const Text('적용'),
              ),
            ],
          ),
        );
      },
    );
    if (result != null) onChanged(result.path);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasImage = imagePath != null;

    return FieldBox(
      onTap: () => _pick(context),
      child: Row(
        children: [
          Icon(Icons.image_outlined, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              hasImage ? p.basename(imagePath!) : '없음 (눌러서 선택)',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: hasImage ? cs.onSurface : cs.onSurfaceVariant,
                fontWeight: hasImage ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          if (hasImage)
            InkWell(
              borderRadius: BorderRadius.circular(AppRadius.control),
              onTap: () => onChanged(null),
              child: Tooltip(
                message: '배경 이미지 지우기',
                child: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 리본 '공통' 탭의 배경 영상 모음 관리. 등록해 둔 영상은 동영상 페이지에서 바로 고른다.
class _BackgroundVideoButton extends StatelessWidget {
  const _BackgroundVideoButton({required this.library});

  final BackgroundImageLibrary library;

  Future<void> _open(BuildContext context) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('배경 영상 모음'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '여기 등록한 영상은 콘티의 \'새 페이지 추가 → 동영상\'에서 바로 고를 수 있습니다.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              BackgroundImageGallery(
                library: library,
                selected: null,
                showNone: false,
                onChanged: (_) {},
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('닫기'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FieldBox(
      onTap: () => _open(context),
      child: Row(
        children: [
          Icon(Icons.movie_outlined, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            '등록 / 관리',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ── 헌금송 ───────────────────────────────────────────────────────────────

/// 리본 '공통' 탭의 "헌금송 디자인 등록" 칸. 등록된 계좌를 한 줄로 보여준다.
class _OfferingDesignButton extends StatelessWidget {
  const _OfferingDesignButton({required this.design, required this.onPressed});

  final OfferingDesign design;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final account = design.accountLine;
    return Tooltip(
      message: '헌금송 디자인 등록',
      child: FieldBox(
        onTap: onPressed,
        child: Row(
          children: [
            Icon(
              Icons.volunteer_activism_outlined,
              size: 16,
              color: cs.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                account.isEmpty ? '미등록 (눌러서 등록)' : account,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: account.isEmpty ? cs.onSurfaceVariant : cs.onSurface,
                  fontWeight: account.isEmpty ? null : FontWeight.w600,
                ),
              ),
            ),
            Icon(Icons.edit_outlined, size: 15, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

// ── 항목별 배경 ───────────────────────────────────────────────────────────

/// 콘티 목록에서 "이 항목은 배경이 다르다"를 한눈에 보여주는 작은 칩.
class _BackgroundBadge extends StatelessWidget {
  const _BackgroundBadge({required this.background});

  final SlideBackground background;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: background.color,
              shape: BoxShape.circle,
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            background.isOffering
                ? '헌금송'
                : background.hasImage
                ? '배경 이미지'
                : '배경',
            style: TextStyle(
              fontSize: 11,
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 편집 탭·발표 보기 '새 페이지 추가' 메뉴에서 고르는 페이지 종류.
enum _AddPageKind {
  blank,
  free,
  template,
  manageTemplates,
  sermon,
  importPresentation,
  video,
  audio,
  youtube;

  MediaKind? get media => switch (this) {
    video => MediaKind.video,
    audio => MediaKind.audio,
    youtube => MediaKind.youtube,
    _ => null,
  };
}

/// 메뉴 값: 종류 + (틀 항목이면) 고른 틀.
typedef _AddPage = ({_AddPageKind kind, PageTemplate? template});

/// 새 페이지 항목을 정해진 자리에 넣고 그 uid 를 돌려준다. setState 안에서 부른다.
typedef _PlacePage = int Function(StagingItem item);

/// 발표 보기 썸네일 우클릭 메뉴.
enum _ThumbMenu { edit, delete, pasteAfter, addAfter }

/// 빈 → 편집 → 틀들 → '페이지 틀 관리…' → 동영상·음악·유튜브.
List<PopupMenuEntry<_AddPage>> _addPageMenuItems(
  List<PageTemplate> templates, {
  bool workspace = false,
}) => [
  const PopupMenuItem(
    value: (kind: _AddPageKind.blank, template: null),
    child: ListTile(
      leading: Icon(Icons.crop_landscape_outlined),
      title: Text('빈 페이지'),
      subtitle: Text('찬양 디자인을 따라갑니다'),
      dense: true,
    ),
  ),
  const PopupMenuItem(
    value: (kind: _AddPageKind.free, template: null),
    child: ListTile(
      leading: Icon(Icons.dashboard_customize_outlined),
      title: Text('슬라이드 편집 페이지'),
      subtitle: Text('설교 제목·광고처럼 글 상자와 그림을 자유롭게 놓습니다'),
      dense: true,
    ),
  ),
  if (workspace) ...[
    const PopupMenuItem(
      value: (kind: _AddPageKind.sermon, template: null),
      child: ListTile(
        leading: Icon(Icons.title_rounded),
        title: Text('설교 제목'),
        dense: true,
      ),
    ),
    const PopupMenuItem(
      value: (kind: _AddPageKind.importPresentation, template: null),
      child: ListTile(
        leading: Icon(Icons.file_open_outlined),
        title: Text('PPT · PDF 가져오기'),
        dense: true,
      ),
    ),
  ],
  const PopupMenuDivider(),
  for (final t in templates)
    PopupMenuItem(
      value: (kind: _AddPageKind.template, template: t),
      child: ListTile(
        leading: const Icon(Icons.web_stories_outlined),
        title: Text(t.name, overflow: TextOverflow.ellipsis),
        dense: true,
      ),
    ),
  PopupMenuItem(
    value: (kind: _AddPageKind.manageTemplates, template: null),
    child: Builder(
      builder: (context) {
        final muted = Theme.of(context).colorScheme.onSurfaceVariant;
        return ListTile(
          leading: Icon(Icons.tune, color: muted),
          title: Text('페이지 틀 관리…', style: TextStyle(color: muted)),
          dense: true,
        );
      },
    ),
  ),
  const PopupMenuDivider(),
  const PopupMenuItem(
    value: (kind: _AddPageKind.video, template: null),
    child: ListTile(
      leading: Icon(Icons.movie_outlined),
      title: Text('동영상 페이지'),
      subtitle: Text('동영상 파일을 화면 가득 재생합니다'),
      dense: true,
    ),
  ),
  const PopupMenuItem(
    value: (kind: _AddPageKind.audio, template: null),
    child: ListTile(
      leading: Icon(Icons.music_note_outlined),
      title: Text('음악 페이지'),
      subtitle: Text('음악을 틀고 화면엔 문구·배경을 띄웁니다'),
      dense: true,
    ),
  ),
  const PopupMenuItem(
    value: (kind: _AddPageKind.youtube, template: null),
    child: ListTile(
      leading: Icon(Icons.smart_display_outlined),
      title: Text('유튜브 페이지'),
      subtitle: Text('유튜브 영상을 화면 가득 재생합니다 (인터넷 필요)'),
      dense: true,
    ),
  ),
];

/// design == null: 설교 디자인을 떼고 일반 빈 페이지로 되돌린다(고칠 때만).
typedef _SermonPageResult = ({
  String title,
  String subtitle,
  SlideBackground? design,
});

/// 설교 제목 페이지 만들기/고치기. 찬양 디자인과 따로 글꼴·위치·배경과
/// 주제·부제(본문 말씀 등) 각각의 크기·색을 정한다. 부제는 렌더러의 보조 줄 자리에 들어간다.
/// 고른 디자인은 다음 설교 페이지의 시작값으로 남는다(sermon_design.json).
class _SermonPageDialog extends StatefulWidget {
  const _SermonPageDialog({
    required this.initialTitle,
    required this.initialSubtitle,
    this.extraText = '',
    required this.initialDesign,
    required this.canRevert,
    required this.globalStyle,
    required this.swatches,
    required this.imageLibrary,
  });

  final String initialTitle;
  final String initialSubtitle;

  /// 페이지에 이미 든 추가 보조 줄. 이 창에서 고치지는 않고 미리보기에만 그린다.
  final String extraText;
  final SlideBackground initialDesign;
  final bool canRevert;
  final ExportStyle globalStyle;
  final List<Color> swatches;
  final BackgroundImageLibrary imageLibrary;

  @override
  State<_SermonPageDialog> createState() => _SermonPageDialogState();
}

class _SermonPageDialogState extends State<_SermonPageDialog> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.initialTitle,
  );
  late final TextEditingController _subtitleController = TextEditingController(
    text: widget.initialSubtitle,
  );
  late SlideBackground _design = widget.initialDesign;

  // 입력칸은 글자를 칠 때 다시 그리지 않는다 — 미리보기·적용 버튼만 이 리스너로 갱신한다.
  // 칠 때마다 다이얼로그를 통째로 다시 그리던 때 macOS 에서 한글이 자음·모음으로 갈라졌다.
  late final Listenable _texts = Listenable.merge([
    _titleController,
    _subtitleController,
  ]);

  String get _titleNow => _titleController.text.trim();
  String get _subtitleNow => _subtitleController.text.trim();

  @override
  void dispose() {
    _titleController.dispose();
    _subtitleController.dispose();
    super.dispose();
  }

  ExportStyle get _style => widget.globalStyle.withBackground(_design);

  /// 글꼴·크기·색·위치를 처음 값(SlideBackground.sermonDefault)으로. 배경은 그대로 둔다.
  void _resetText() => setState(
    () => _design = _design.withSermonDefaultText(widget.globalStyle),
  );

  Future<Color?> _pickColor(String title, Color initial) => showDialog<Color>(
    context: context,
    builder: (ctx) => HexColorDialog(
      title: title,
      initialColor: initial,
      colors: widget.swatches,
      inputFormatter: hexInputFormatter,
    ),
  );

  Widget _colorRow(String label, Color color, ValueChanged<Color> onPicked) {
    final cs = Theme.of(context).colorScheme;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ),
      onPressed: () async {
        final picked = await _pickColor(label, color);
        if (picked != null && mounted) onPicked(picked);
      },
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: cs.onSurface)),
          ),
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(AppRadius.control),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            colorToHex(color),
            style: TextStyle(
              color: cs.primary,
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    return AlertDialog(
      title: const Text('설교 제목 페이지'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).height < 700
                        ? 320
                        : 460,
                  ),
                  child: ListenableBuilder(
                    listenable: _texts,
                    builder: (_, _) => _PreviewBox(
                      style: _style,
                      previewItem: BlankStagingItem(
                        mainText: _titleNow.isEmpty ? '설교 주제' : _titleNow,
                        englishText: _subtitleNow,
                        extraText: widget.extraText,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _titleController,
                autofocus: true,
                // 예전 설교 페이지는 제목에 구절까지 여러 줄로 넣었다 — 한 줄 칸이면 둘째 줄이 안 보인다.
                // 높이가 자라는 칸(minLines)은 쓰지 않는다. 기존 입력칸처럼 높이를 고정해 둔다
                // (자라는 칸에서 macOS 한글 조합이 갈라진다는 보고가 있었다).
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '주제',
                  hintText: '예) 복음통일',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _subtitleController,
                decoration: const InputDecoration(
                  labelText: '부제 (비워도 됩니다)',
                  hintText: '예) 히브리서 11장 1절',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _resetText,
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('글자 기본값으로'),
                ),
              ),
              Text('글꼴', style: labelStyle),
              const SizedBox(height: 6),
              FontFamilyPicker(
                selected: _style.fontFamily,
                onChanged: (family) => setState(
                  () => _design = _design.copyWith(fontFamily: family),
                ),
              ),
              const SizedBox(height: 12),
              Text('주제 글자 크기 ${_style.fontSize.round()}pt', style: labelStyle),
              Slider(
                min: 20,
                max: 120,
                divisions: 100,
                value: _style.fontSize.clamp(20, 120).toDouble(),
                onChanged: (v) => setState(
                  () => _design = _design.copyWith(fontSize: v.roundToDouble()),
                ),
              ),
              Text(
                '부제 글자 크기 ${_style.effectiveEnglishFontSize.round()}pt',
                style: labelStyle,
              ),
              Slider(
                min: 14,
                max: 100,
                divisions: 86,
                value: _style.effectiveEnglishFontSize
                    .clamp(14, 100)
                    .toDouble(),
                onChanged: (v) => setState(
                  () => _design = _design.copyWith(
                    subFontSize: v.roundToDouble(),
                  ),
                ),
              ),
              Text('세로 위치', style: labelStyle),
              const SizedBox(height: 6),
              SegmentedButton<VerticalTextPosition>(
                segments: [
                  for (final v in VerticalTextPosition.values)
                    ButtonSegment(value: v, label: Text(v.label)),
                ],
                selected: {_style.textPosition},
                onSelectionChanged: (v) => setState(
                  () => _design = _design.copyWith(lyricsPosition: v.first),
                ),
              ),
              const SizedBox(height: 12),
              _colorRow(
                '주제 글자 색상',
                _style.textColor,
                (c) => setState(() => _design = _design.copyWith(textColor: c)),
              ),
              const SizedBox(height: 8),
              _colorRow(
                '부제 글자 색상',
                _style.englishTextColor,
                (c) =>
                    setState(() => _design = _design.copyWith(subTextColor: c)),
              ),
              const SizedBox(height: 8),
              _colorRow(
                '배경 색상',
                _design.color,
                (c) => setState(() => _design = _design.copyWith(color: c)),
              ),
              const SizedBox(height: 8),
              Text('배경 이미지 (공통 모음)', style: labelStyle),
              const SizedBox(height: 6),
              BackgroundImageGallery(
                library: widget.imageLibrary,
                selected: _design.imagePath,
                emptyColor: _design.color,
                onChanged: (path) =>
                    setState(() => _design = _design.copyWith(imagePath: path)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.canRevert)
          TextButton(
            onPressed: () => Navigator.of(context).pop<_SermonPageResult>((
              title: _titleNow,
              subtitle: _subtitleNow,
              design: null,
            )),
            child: const Text('일반 빈 페이지로 되돌리기'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        ListenableBuilder(
          listenable: _texts,
          builder: (_, _) => FilledButton(
            onPressed: _titleNow.isEmpty
                ? null
                : () => Navigator.of(context).pop((
                    title: _titleNow,
                    subtitle: _subtitleNow,
                    // 글꼴·크기·색·위치를 모두 박아 둔다 — 나중에 찬양 디자인을 바꿔도
                    // 설교 페이지는 그대로여야 한다.
                    design: _design.copyWith(
                      fontFamily: _style.fontFamily,
                      fontSize: _style.fontSize,
                      textColor: _style.textColor,
                      subFontSize: _style.effectiveEnglishFontSize,
                      subTextColor: _style.englishTextColor,
                      lyricsPosition: _style.textPosition,
                      lyricsOffsetY: _design.lyricsOffsetY ?? 0.0,
                      offering: null,
                      isSermon: true,
                    ),
                  )),
            child: const Text('적용'),
          ),
        ),
      ],
    );
  }
}

/// 음악 고르기 확장자(음악 페이지·그룹 배경 음악 공용).
const _audioExtensions = ['mp3', 'm4a', 'aac', 'wav'];

/// 배경 창 결과. [music] 은 그룹 모드에서만 쓴다.
typedef _BackgroundDialogResult = ({
  SlideBackground? background,
  GroupMusic? music,
});

/// 그룹 모드 배경 창에 넘기는 값.
typedef _GroupStyleArgs = ({
  String label,
  GroupMusic? music,
  ({GroupMusic music, String from})? inheritedMusic,
  int ownBackgroundCount,
  bool hasMediaPages,
});

/// 콘티 항목 하나의 배경만 따로 정하는 다이얼로그.
///
/// "전역 배경 사용"이면 오버라이드를 지우고 전역 디자인을 따른다. 끄고 색·이미지를
/// 고르면 그 항목(과 뒤에 자동으로 붙는 여백)만 다른 배경으로 나간다.
/// 결과로 `(background: null)` 을 돌려주면 "오버라이드 없음", 다이얼로그를 그냥
/// 닫으면 null 이라 아무것도 바꾸지 않는다.
///
/// [group] 이 있으면 그룹 배경·음악 창이다(색·이미지·영상·어둡기 + 배경 음악). [item] 은 그때 미리보기용 첫 항목.
/// [inherited] 는 스위치를 끈 때 쓰이는 배경(항목 = 그 그룹 배경, 그룹 = 상위 그룹 배경)과 그것을 준 그룹 이름.
class _ItemBackgroundDialog extends StatefulWidget {
  const _ItemBackgroundDialog({
    required this.item,
    required this.initial,
    required this.globalStyle,
    required this.swatches,
    required this.imageLibrary,
    required this.videoLibrary,
    this.templates = const [],
    this.inherited,
    this.group,
  });

  final StagingItem item;
  final List<PageTemplate> templates;
  final SlideBackground? initial;
  final ExportStyle globalStyle;
  final List<Color> swatches;
  final BackgroundImageLibrary imageLibrary;
  final BackgroundImageLibrary videoLibrary;
  final ({SlideBackground background, String from})? inherited;
  final _GroupStyleArgs? group;

  @override
  State<_ItemBackgroundDialog> createState() => _ItemBackgroundDialogState();
}

class _ItemBackgroundDialogState extends State<_ItemBackgroundDialog> {
  late bool _useCustom = widget.initial != null;
  late SlideBackground _background =
      widget.initial ??
      widget.inherited?.background ??
      SlideBackground.fromStyle(widget.globalStyle);
  late GroupMusic? _music = widget.group?.music;

  bool get _isGroup => widget.group != null;

  ExportStyle get _previewStyle => widget.globalStyle.withBackground(
    _useCustom ? _background : widget.inherited?.background,
  );

  Future<void> _pickMusic() async {
    await FilePicker.skipEntitlementsChecks();
    final picked = await FilePicker.pickFiles(
      dialogTitle: '음악 파일 선택',
      type: FileType.custom,
      allowedExtensions: _audioExtensions,
    );
    final path = picked?.paths.whereType<String>().firstOrNull;
    if (path != null && mounted) {
      setState(() => _music = GroupMusic(path: path));
    }
  }

  /// 그룹 모드 '배경 음악' 묶음: 파일 줄(음악 페이지 창과 같은 모양)·볼륨·안내.
  List<Widget> _musicSection(ColorScheme cs) {
    final music = _music;
    final missing = music != null && !File(music.path).existsSync();
    final inherited = widget.group!.inheritedMusic;
    final note = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);
    final percent = ((music?.volume ?? 1) * 100).round();
    return [
      const Divider(height: 24),
      const Text(
        '배경 음악',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 6),
      Row(
        children: [
          Expanded(
            child: Text(
              music == null ? '파일을 고르세요' : p.basename(music.path),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: missing ? cs.error : null),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _pickMusic,
            icon: const Icon(Icons.folder_open_outlined, size: 18),
            label: const Text('파일 선택'),
          ),
          if (music != null) ...[
            const SizedBox(width: 4),
            TextButton(
              onPressed: () => setState(() => _music = null),
              child: const Text('빼기'),
            ),
          ],
        ],
      ),
      if (missing)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '파일을 찾을 수 없습니다',
            style: TextStyle(color: cs.error, fontSize: 12),
          ),
        ),
      if (music == null && inherited != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            "상위 그룹 '${inherited.from}'의 음악을 따릅니다: "
            '${p.basename(inherited.music.path)}',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      if (music != null) ...[
        const SizedBox(height: 4),
        Row(
          children: [
            Text(
              '볼륨',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            Expanded(
              child: Slider(
                value: music.volume,
                divisions: 20,
                label: '$percent%',
                onChanged: (v) => setState(
                  () => _music = GroupMusic(path: music.path, volume: v),
                ),
              ),
            ),
            SizedBox(
              width: 40,
              child: Text(
                '$percent%',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        Text('발표 중에 볼륨을 바꾸면 음악이 처음부터 다시 나옵니다.', style: note),
      ],
      const SizedBox(height: 6),
      Text(
        '그룹 안 페이지를 발표하는 동안 반복 재생됩니다. 그룹 밖으로 나가면 줄어들며 멈추고, '
        '다시 들어오면 처음부터 재생됩니다. 동영상·음악 페이지에서는 잠시 멈췄다 이어집니다.',
        style: note,
      ),
      const SizedBox(height: 2),
      Text('콘티 파일·클라우드 콘티에는 음악이 실리지 않습니다.', style: note),
    ];
  }

  Future<void> _pickColor() async {
    final selected = await showDialog<Color>(
      context: context,
      builder: (ctx) => HexColorDialog(
        title: _isGroup ? '이 그룹의 배경 색상' : '이 항목의 배경 색상',
        initialColor: _background.color,
        colors: widget.swatches,
        inputFormatter: hexInputFormatter,
      ),
    );
    if (selected != null && mounted) {
      setState(() => _background = _background.copyWith(color: selected));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = widget.item is BlankStagingItem
        ? '빈 페이지'
        : widget.item.displayTitle;
    final group = widget.group;
    final inheritedFrom = widget.inherited?.from;
    final note = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);

    return AlertDialog(
      title: Text(
        group != null ? '그룹 배경·음악 — ${group.label}' : '항목 배경 — $title',
        overflow: TextOverflow.ellipsis,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PreviewBox(style: _previewStyle, previewItem: widget.item),
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _useCustom,
                title: Text(group != null ? '이 그룹에 배경 사용' : '이 항목만 다른 배경 사용'),
                subtitle: Text(
                  _useCustom
                      ? (group != null
                            ? '그룹 안 모든 항목에 아래 배경이 이어서 적용됩니다.'
                            : '이 항목의 모든 페이지에 아래 배경이 적용됩니다.')
                      : inheritedFrom == null
                      ? 'PPTX 디자인의 전역 배경을 그대로 씁니다.'
                      : group != null
                      ? "상위 그룹 '$inheritedFrom'의 배경을 따릅니다."
                      : "그룹 '$inheritedFrom'의 배경을 씁니다.",
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                onChanged: (value) => setState(() => _useCustom = value),
              ),
              // 스위치가 꺼져 있어도 누를 수 있게 흐려지는 묶음 밖에 둔다.
              if (widget.templates.isNotEmpty) ...[
                const SizedBox(height: 4),
                PageTemplateChips(
                  templates: widget.templates,
                  current: _useCustom ? _background : null,
                  hint: '틀의 배경 색·그림만 가져옵니다.',
                  onSelected: (t) => setState(() {
                    _useCustom = true;
                    _background = applyTemplateBackground(_background, t);
                  }),
                ),
                const SizedBox(height: 4),
              ],
              const SizedBox(height: 8),
              AnimatedOpacity(
                opacity: _useCustom ? 1 : 0.4,
                duration: const Duration(milliseconds: 150),
                child: IgnorePointer(
                  ignoring: !_useCustom,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                          ),
                        ),
                        onPressed: _pickColor,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '배경 색상',
                                style: TextStyle(color: cs.onSurface),
                              ),
                            ),
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: _background.color,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.control,
                                ),
                                border: Border.all(
                                  color: Theme.of(context).dividerColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              colorToHex(_background.color),
                              style: TextStyle(
                                color: cs.primary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '배경 이미지 (공통 모음)',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      BackgroundImageGallery(
                        library: widget.imageLibrary,
                        selected: _background.imagePath,
                        emptyColor: _background.color,
                        onChanged: (path) => setState(
                          () => _background = _background.copyWith(
                            imagePath: path,
                          ),
                        ),
                      ),
                      // PPT 이미지는 원본 그대로 나가므로 배경 영상을 깔지 않는다. 그룹은 다른 항목에 깔리므로 늘 보인다.
                      // 슬라이드 편집 페이지(생일자·광고 등)는 요소만 투명하게 구워 영상 위에 얹는다.
                      if (group != null ||
                          widget.item is! ImageStagingItem ||
                          widget.initial?.isFreePage == true) ...[
                        const SizedBox(height: 14),
                        Text(
                          '배경 영상 (공통 모음 · 발표 화면에서만 반복 재생)',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        BackgroundImageGallery(
                          library: widget.videoLibrary,
                          selected: _background.videoPath,
                          emptyColor: _background.color,
                          onChanged: (path) => setState(
                            () => _background = _background.copyWith(
                              videoPath: path,
                            ),
                          ),
                        ),
                        if (_background.hasVideo) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                '영상 어둡게',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              Expanded(
                                child: Slider(
                                  value: _background.videoDim,
                                  max: SlideBackground.maxVideoDim,
                                  divisions: 14,
                                  label:
                                      '${(_background.videoDim * 100).round()}%',
                                  onChanged: (v) => setState(
                                    () => _background = _background.copyWith(
                                      videoDim: v,
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 40,
                                child: Text(
                                  '${(_background.videoDim * 100).round()}%',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '미리보기·PPTX 에는 위 배경 이미지(없으면 색)가 쓰입니다. '
                            '콘티 파일·클라우드 콘티에는 영상이 실리지 않습니다.',
                            style: note,
                          ),
                          if (group != null && group.hasMediaPages) ...[
                            const SizedBox(height: 4),
                            Text(
                              'PPT·편집·동영상 페이지에서는 배경 영상이 잠시 내려가고, '
                              '돌아오면 처음부터 다시 재생됩니다.',
                              style: note,
                            ),
                          ],
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (group != null && group.ownBackgroundCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '이 그룹의 항목 ${group.ownBackgroundCount}개는 자기 배경이 있어 그대로 둡니다.',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
              if (group != null) ..._musicSection(cs),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            music: _music,
            background: !_useCustom
                ? null
                : _isGroup
                ? _background
                // 손대지 않았으면 헌금송 정보를 그대로 두고, 색·이미지를 바꿨으면
                // 더는 헌금송 배경이 아니므로 떼어 낸다. 배경 영상만 고친 것은 손댄 게 아니다.
                : _background.copyWith(
                        videoPath: widget.initial?.videoPath,
                        videoDim:
                            widget.initial?.videoDim ??
                            SlideBackground.defaultVideoDim,
                      ) ==
                      widget.initial
                ? _background
                : _background.copyWith(
                    offering: null,
                    lyricsPosition: null,
                    lyricsOffsetY: null,
                  ),
          )),
          child: const Text('적용'),
        ),
      ],
    );
  }
}

/// 시계만 얹는 레이어(바탕이 단색)에 깔 그림. 배경 영상 파일이 없어진 편집 페이지는 PNG 가 투명이라
/// 그대로 쓰면 배경 그림이 레이어에 가려진다 — 배경 그림까지 한 장으로 굽는다.
@visibleForTesting
Future<String> clockPageImage(SlidePageData page) async {
  final image = page.imagePath!;
  if (page.style.backgroundImagePath == null) return image;
  try {
    return await const PageComposer().compose(
      elements: [
        PageImageElement(
          id: 'page',
          rect: const Rect.fromLTWH(0, 0, 1, 1),
          path: image,
        ),
      ],
      background: SlideBackground.fromStyle(page.style),
      style: page.style,
    );
  } catch (e, st) {
    // 여기서 던지면 발표 보내기가 통째로 실패한다 — 배경 그림만 포기한다.
    await AppLogger.instance.error('[overlay] 시계 페이지 배경 굽기 실패', e, st);
    return image;
  }
}

/// 이 페이지에 깔 배경 영상(항목 배경의 영상). 페이지 자체 미디어·PPT 이미지 페이지에는 깔지 않는다
/// (슬라이드 편집 페이지는 깐다).
/// [checkFile] 이면 영상 파일이 아직 있는지도 본다(발표 창에 보낼 때만 — 썸네일마다 stat 하지 않게).
SlideBackdrop? _backdropFor(_SlideInfo? slide, {bool checkFile = false}) {
  final background = slide?.background;
  if (background == null || !background.hasVideo) return null;
  // 편집 페이지(생일자·광고 등)는 요소를 투명 PNG 로 구워 두므로 영상 위에 얹을 수 있다.
  if (slide!.media != null ||
      (slide.imagePath != null && !background.isFreePage)) {
    return null;
  }
  if (checkFile && !File(background.videoPath!).existsSync()) return null;
  return SlideBackdrop(
    videoPath: background.videoPath!,
    dim: background.videoDim,
  );
}

// 발표자 보기의 "화면을 떠나도 남아야 하는" 값들. 콘솔은 탭을 옮기거나
// 모든 페이지 보기로 바꾸면 통째로 트리에서 빠지기 때문에, State 안에 두면
// 예배 도중에 경과 시간이 00:00 으로 리셋된다.
class PresenterViewState {
  // 발표를 시작·끝낼 때 홈 화면이 start/stop 하고, 바뀌면 싱어 화면에 다시 보낸다.
  final PresentationTimer timer = PresentationTimer();
  double splitRatio = 0.68;
  // 아래 썸네일 줄 높이. 현재 슬라이드와 썸네일 사이 막대를 끌어 바꾼다.
  double stripHeight = _PresenterConsoleState._defaultStripHeight;
  bool showAllPages = false;
  double gridThumbW = 140;
  // 곡 찾기 범위. 예배 도중 탭을 오가도 고른 범위가 유지되게 여기에 둔다.
  SlideSearchScope searchScope = SlideSearchScope.title;
  // 코드 악보. 앱이 켜져 있는 동안만 기억한다(다음 실행 때 끔).
  // singerChords = macOS 싱어 창에 코드 보내기, chordView = 현재 슬라이드 칸을 코드 악보로.
  bool singerChords = false;
  bool chordView = false;
  // 자동 넘기기(정한 시간마다 다음 페이지). 홈 화면이 onElapsed 를 붙이고, 발표가 끝나면 멈춘다.
  final AutoAdvanceTimer autoAdvance = AutoAdvanceTimer();
}

/// 발표 보기 곡 찾기 범위: 제목만 / 가사(원본·보조 언어)만.
enum SlideSearchScope { title, lyrics }

// ── PresenterConsole ─────────────────────────────────────────────────────
// PPT 발표자 보기. 검색 패널의 세 번째 탭으로 들어간다(창을 새로 띄우지 않는 이유는
// 발표 중에도 같은 창에서 검색·콘티 편집을 해야 하기 때문).
// 관객 화면은 기존 네이티브 발표 창이 그대로 담당한다.

enum PresenterPointerMode { hand, dot, off }

class _PresenterConsole extends StatefulWidget {
  const _PresenterConsole({
    required this.slides,
    required this.slideGroups,
    required this.currentIndex,
    required this.style,
    required this.isPresentationOpen,
    required this.pageTimers,
    required this.onPageTimersChanged,
    required this.isBlackout,
    this.insertFlash,
    required this.notes,
    required this.onNoteChanged,
    required this.presenterMessage,
    required this.onPresenterMessageChanged,
    required this.mobileServerRunning,
    required this.onSlideSelected,
    required this.onSlideEdit,
    required this.onSlideDelete,
    required this.onSlidesDelete,
    required this.onSlidesCopy,
    required this.onPaste,
    required this.canPaste,
    required this.onSlidesMove,
    this.bibleVersions = const [],
    this.bibleBookCounts = const {},
    this.bibleVersionOf,
    this.switchingBible = false,
    this.onChangeBibleVersion,
    this.bgm,
    this.bgmPaused = false,
    this.onToggleBgm,
    required this.onAddPage,
    required this.onAddPageAfter,
    this.pageTemplates = const [],
    required this.onToggleMedia,
    required this.mediaPlayback,
    required this.onSeekMedia,
    required this.onPrev,
    required this.onNext,
    required this.isSingerOpen,
    required this.onToggleSinger,
    required this.isMobileSingerOn,
    required this.onShowMobileSinger,
    required this.pointerMode,
    required this.pointerSize,
    required this.onPointerModeChanged,
    required this.onPointerSizeChanged,
    required this.onPointerMove,
    required this.isZoomOn,
    required this.zoomScale,
    required this.zoomCenter,
    required this.onZoomToggled,
    required this.onZoomChanged,
    required this.viewState,
    required this.isActive,
    required this.voice,
    required this.onToggleVoice,
    required this.bubbleOn,
    required this.onToggleBubble,
    required this.onShowVoiceInsert,
    required this.onUndoVoiceInsert,
    required this.onTransposeChanged,
    required this.onSingerChordsChanged,
  });

  final List<_SlideInfo> slides;
  // 슬라이드마다의 그룹 이름(null = 없음). slides 와 같은 길이다. 자동 여백은 앞 항목 그룹.
  final List<String?> slideGroups;
  final int currentIndex;
  final ExportStyle style;

  /// 페이지 타이머 상태. 멈춤·처음부터를 누르면 [onPageTimersChanged] 가 관객 화면에 다시 보낸다.
  final PageTimers pageTimers;
  final VoidCallback onPageTimersChanged;
  final bool isPresentationOpen;
  final bool isBlackout;
  // 방금 붙여 넣거나 옮기거나 음성으로 넣은 페이지(8초 강조).
  final _InsertFlash? insertFlash;
  // 메모 키는 부모의 _slideKey(uid, page) 와 같은 형식이라 여기서 바로 만든다.
  // 부모 콜백을 부르면 썸네일마다 _allSlides 를 다시 계산하게 된다.
  final Map<String, String> notes;
  final void Function(String key, String note) onNoteChanged;
  final String presenterMessage;
  final ValueChanged<String> onPresenterMessageChanged;
  final ValueListenable<bool> mobileServerRunning;
  final ValueChanged<int> onSlideSelected;
  final ValueChanged<int> onSlideEdit;
  final ValueChanged<int> onSlideDelete;
  final ValueChanged<List<int>> onSlidesDelete;
  final ValueChanged<List<int>> onSlidesCopy;
  // 이 페이지(null = 현재 페이지) 바로 뒤에 붙여 넣기
  // 붙여 넣을 게 없으면 false
  final bool Function(int? afterIndex) onPaste;
  final bool Function() canPaste;
  // 썸네일 끌어 놓기: (옮길 페이지들, 이 페이지 바로 뒤로)
  final void Function(List<int> slideIndexes, int afterIndex) onSlidesMove;
  // 현재 슬라이드가 성경일 때만 보이는 본문 역본 칩. bibleVersionOf = 성경 항목 uid → 지금 본문 역본(못 풀면 null).
  final List<String> bibleVersions;
  final Map<String, int> bibleBookCounts;
  final String? Function(int uid)? bibleVersionOf;
  final bool switchingBible;
  final void Function(int uid, String version)? onChangeBibleVersion;
  // 발표 중 지금 페이지의 그룹 배경 음악(없으면 null). hold = 동영상·음악 페이지라 잠시 멈춤, missing = 파일 없음.
  final ({String name, bool hold, bool missing})? bgm;
  final bool bgmPaused;
  final VoidCallback? onToggleBgm;
  final ValueChanged<_AddPage> onAddPage;
  final void Function(_AddPage choice, int slideIndex) onAddPageAfter;
  final List<PageTemplate> pageTemplates;
  final VoidCallback onToggleMedia;
  final ValueListenable<MediaPlayback?> mediaPlayback;
  final ValueChanged<double> onSeekMedia;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final bool isSingerOpen;
  final VoidCallback onToggleSinger;
  final bool isMobileSingerOn;
  final VoidCallback onShowMobileSinger;
  final PresenterPointerMode pointerMode;
  final double pointerSize;
  final ValueChanged<PresenterPointerMode> onPointerModeChanged;
  final ValueChanged<double> onPointerSizeChanged;
  // 현재 슬라이드 미리보기 위의 좌표(0~1). null 이면 화면 밖으로 나간 것.
  final ValueChanged<Offset?> onPointerMove;
  final bool isZoomOn;
  final double zoomScale;
  final Offset zoomCenter;
  final VoidCallback onZoomToggled;
  final void Function(Offset center, double scale) onZoomChanged;
  final PresenterViewState viewState;
  // 발표 보기 탭이 보이는 중인지. 숨은 탭(IndexedStack)도 살아 있으므로
  // Ctrl+F 같은 전역 단축키는 이 값으로 거른다.
  final bool isActive;
  // 성경 음성 검색. 값이 null 이면 꺼짐.
  final ValueListenable<_VoiceState?> voice;
  final VoidCallback onToggleVoice;
  final bool bubbleOn;
  final VoidCallback onToggleBubble;
  final VoidCallback onShowVoiceInsert;
  final VoidCallback onUndoVoiceInsert;
  // 코드 있는 곡 항목의 조 값(반음)을 바꾼다. 관객 화면은 그대로, 싱어·휴대폰만 다시 보낸다.
  final void Function(int stagingUid, int transpose) onTransposeChanged;
  // '싱어 코드' 스위치(macOS 싱어 창). 값은 viewState.singerChords.
  final ValueChanged<bool> onSingerChordsChanged;

  @override
  State<_PresenterConsole> createState() => _PresenterConsoleState();
}

class _PresenterConsoleState extends State<_PresenterConsole> {
  final _noteController = TextEditingController();
  final _messageController = TextEditingController();
  final _messageFocus = FocusNode();
  final _stripScrollController = ScrollController();
  final _gridScrollController = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  // 검색으로 찾은 페이지. 썸네일에 테두리만 두르고 현재 슬라이드는 바꾸지 않는다.
  int? _foundIndex;
  // ⌘/Ctrl·Shift+클릭으로 고른 페이지(지울 대상). 현재 슬라이드는 바꾸지 않는다.
  // 인덱스라서 슬라이드 목록이 바뀌면 비운다.
  final Set<int> _marked = {};
  int? _markAnchor;
  // 썸네일을 끄는 중인지. 줄·격자 가장자리에 가면 저절로 스크롤한다.
  bool _isDragging = false;
  String _noteKey = '';
  // 마지막으로 현재 페이지를 가운데 맞춘 배치(크기·열 수). 배치가 바뀌면
  // (줄 높이를 끌거나, +/- 확대, 창 크기 변경, 화면 전환) 다시 맞춘다.
  String? _stripLayoutKey;
  String? _gridLayoutKey;
  PresenterViewState get _view => widget.viewState;

  static const double _thumbAspect = 13.333 / 7.5;
  static const double _defaultStripHeight = 104;
  static const double _minStripHeight = 80;
  // 썸네일을 키워도 현재 슬라이드 쪽에 이만큼은 남긴다.
  static const double _minStageHeight = 180;
  static const double _stripHandleHeight = 14;
  static const double _stripSpacing = 8;
  static const double _stripPadding = 8;
  static const double _gridSpacing = 8;
  static const double _gridPad = 10;

  // 마지막으로 그린 모든 페이지 격자의 열 수·칸 높이. 자동 스크롤이 쓴다.
  ({int cols, double cellH})? _gridLayout;

  // 마지막으로 그린 썸네일 줄 높이(창 크기에 맞춰 줄어든 값). 자동 스크롤이 쓴다.
  double _renderedStripHeight = _defaultStripHeight;

  // 썸네일 아래 번호 줄(26)·가로 스크롤 막대 자리(_stripBarRoom)를 뺀 높이가 슬라이드 높이다.
  static double _thumbWidthFor(double stripHeight) =>
      (stripHeight - 26 - _stripBarRoom) * _thumbAspect;
  static const double _stripBarRoom = 10;

  @override
  void initState() {
    super.initState();
    _syncNote();
    HardwareKeyboard.instance.addHandler(_handleFindKey);
    HardwareKeyboard.instance.addHandler(_handleEditKey);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollStripToCurrent(),
    );
  }

  @override
  void didUpdateWidget(_PresenterConsole oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 콘티를 재정렬하면 인덱스·개수는 그대로여도 슬라이드가 바뀐다. 키 비교는 안에서 한다.
    _syncNote();
    if (oldWidget.isPresentationOpen && !widget.isPresentationOpen) {
      _messageController.clear(); // 쓰다 만 메시지가 다음 발표에 남지 않게
    }
    if (oldWidget.slides.length != widget.slides.length) {
      _marked.clear();
      _markAnchor = null;
    }
    // 찾은 자리가 다른 슬라이드가 됐으면(개수 변화·재정렬) 다음 찾기는 처음부터 다시.
    final found = _foundIndex;
    if (found != null &&
        (found >= widget.slides.length ||
            found >= oldWidget.slides.length ||
            widget.slides[found].stagingUid !=
                oldWidget.slides[found].stagingUid ||
            widget.slides[found].pageIndexInItem !=
                oldWidget.slides[found].pageIndexInItem)) {
      _foundIndex = null;
    }
    final flash = widget.insertFlash;
    final flashFirst = flash != null && flash.seq != oldWidget.insertFlash?.seq
        ? widget.slides.indexWhere((s) => _isInserted(s, flash))
        : -1;
    if (flashFirst >= 0) {
      // 방금 넣은 자리로. 현재 페이지 스크롤이 이걸 덮지 않게 이 프레임은 그쪽을 건너뛴다.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollStripTo(flashFirst);
        _scrollGridTo(flashFirst);
      });
    } else if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.slides.length != widget.slides.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollStripToCurrent();
        _scrollGridToCurrent();
      });
    }
  }

  @override
  void dispose() {
    _noteController.dispose();
    _messageController.dispose();
    _messageFocus.dispose();
    _stripScrollController.dispose();
    _gridScrollController.dispose();
    HardwareKeyboard.instance.removeHandler(_handleFindKey);
    HardwareKeyboard.instance.removeHandler(_handleEditKey);
    _unwatchDrag();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Ctrl+F (macOS 는 ⌘F) = 곡 찾기 입력칸으로. 발표 중엔 포커스가 콘솔 바깥
  /// FocusScope 에 있어서 Shortcuts 위젯으로는 못 받으므로 전역 핸들러로 받는다.
  /// F3 = 입력된 검색어로 다음 찾기, F2(또는 Shift+F3) = 이전 찾기.
  /// 메모 등 다른 입력칸에 있을 땐 넘긴다.
  /// 발표 보기 탭이 숨어 있거나 다이얼로그가 떠 있으면 무시한다.
  bool _handleFindKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        !widget.isActive ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    if ((event.logicalKey == LogicalKeyboardKey.f3 ||
            event.logicalKey == LogicalKeyboardKey.f2) &&
        _searchController.text.trim().isNotEmpty) {
      final focus = FocusManager.instance.primaryFocus;
      if (focus != _searchFocus &&
          focus?.context?.findAncestorWidgetOfExactType<EditableText>() !=
              null) {
        return false;
      }
      _searchSlides(
        _searchController.text,
        backward:
            event.logicalKey == LogicalKeyboardKey.f2 ||
            HardwareKeyboard.instance.isShiftPressed,
      );
      return true;
    }
    if (event.logicalKey != LogicalKeyboardKey.keyF) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed && !keyboard.isMetaPressed) return false;
    _searchFocus.requestFocus();
    // 이전 검색어를 통째로 골라 두어 바로 덮어쓸 수 있게 한다.
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchController.text.length,
    );
    return true;
  }

  /// 썸네일 클릭. ⌘/Ctrl = 하나씩 골라 담기, Shift = 범위로 담기, 그냥 클릭 = 그 페이지 하나만 고르기.
  /// 관객 화면은 바꾸지 않는다 — 옮기는 것은 더블클릭([_onThumbDoubleTap])이다.
  void _onThumbTap(int i) {
    _pendingTap = null;
    // ⌘/Ctrl+V·C·Delete 가 이 클릭을 먼저 반영했으면([_flushPendingTap]) 늦게 온 탭은 버린다.
    if (_tapConsumed == i) {
      _tapConsumed = null;
      return;
    }
    _tapConsumed = null;
    _applyThumbTap(i);
  }

  void _applyThumbTap(int i) {
    final r = applyThumbSelect(
      marked: _marked,
      anchor: _markAnchor,
      currentIndex: widget.currentIndex,
      i: i,
      shift: _tapShift,
      toggle: _tapToggle,
    );
    setState(() {
      _marked
        ..clear()
        ..addAll(r.marked);
      _markAnchor = r.anchor;
    });
  }

  // onTap 은 더블클릭 대기(약 300ms)로 늦게 불려서 그때 키를 보면 일찍 뗀 키를 놓친다 — 누른 순간 적어 둔다.
  bool _tapShift = false;
  bool _tapToggle = false;
  void _recordTapMods() {
    final k = HardwareKeyboard.instance;
    _tapShift = k.isShiftPressed;
    _tapToggle = k.isMetaPressed || k.isControlPressed;
  }

  // 썸네일 클릭은 더블클릭과 가르려고 손을 뗀 뒤 약 0.3초 기다렸다가 [_onThumbTap] 이 불린다.
  // 그 사이에 ⌘/Ctrl+V 를 누르면 아직 아무것도 안 고른 것으로 보여 현재 페이지 뒤에 붙었다.
  // 그래서 누른 썸네일·손 뗀 시각을 적어 두고, 편집 단축키가 오면 그 클릭을 먼저 반영한다.
  int? _pendingTap;
  DateTime? _pendingTapUp;
  int? _tapConsumed;

  void _thumbPointerDownAt(int i, int buttons) {
    _recordTapMods();
    // 우클릭(메뉴)은 고르기가 아니다.
    _pendingTap = buttons == kPrimaryButton ? i : null;
    _pendingTapUp = null;
    _tapConsumed = null;
  }

  void _thumbPointerUpAt(int i) {
    if (_pendingTap == i) _pendingTapUp = DateTime.now();
  }

  /// 손은 뗐는데 아직 [_onThumbTap] 이 안 불린 클릭이 있으면 지금 반영한다.
  void _flushPendingTap() {
    final i = _pendingTap;
    final up = _pendingTapUp;
    _pendingTap = null;
    _pendingTapUp = null;
    if (i == null || up == null || _isDragging) return;
    if (DateTime.now().difference(up) > const Duration(milliseconds: 600)) {
      return;
    }
    if (i >= widget.slides.length) return;
    _tapConsumed = i;
    _applyThumbTap(i);
  }

  /// 썸네일 우클릭 메뉴. 고른 페이지와 상관없이 우클릭한 그 페이지에만 한다.
  /// 메뉴가 떠 있는 사이 번호가 바뀔 수 있어(원본 PPT 다시 굽기 등) 고른 뒤 키로 다시 찾는다.
  Future<void> _showThumbMenu(int i, Offset globalPosition) async {
    final slide = widget.slides[i];
    final key = _PraiseHomePageState._slideInfoKey(slide);
    int indexNow() => widget.slides.indexWhere(
      (s) => _PraiseHomePageState._slideInfoKey(s) == key,
    );
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      overlay.globalToLocal(globalPosition) & Size.zero,
      Offset.zero & overlay.size,
    );
    final error = Theme.of(context).colorScheme.error;
    PopupMenuItem<_ThumbMenu> entry(
      _ThumbMenu value,
      IconData icon,
      String label, {
      bool enabled = true,
      Color? color,
    }) => PopupMenuItem(
      value: value,
      enabled: enabled,
      child: ListTile(
        enabled: enabled,
        leading: Icon(icon, color: enabled ? color : null),
        title: Text(label),
        textColor: color,
        dense: true,
      ),
    );
    final picked = await showMenu<_ThumbMenu>(
      context: context,
      position: position,
      items: [
        entry(
          _ThumbMenu.edit,
          Icons.edit_rounded,
          '편집',
          enabled: !slide.isAutoSpacer,
        ),
        entry(
          _ThumbMenu.pasteAfter,
          Icons.content_paste_rounded,
          '이 다음에 붙여 넣기',
          enabled: widget.canPaste(),
        ),
        entry(_ThumbMenu.addAfter, Icons.note_add_outlined, '이 다음에 새 페이지 추가…'),
        const PopupMenuDivider(),
        entry(
          _ThumbMenu.delete,
          Icons.delete_outline_rounded,
          '삭제',
          // 맨 앞 빈 페이지는 지울 수 없다.
          enabled: slide.stagingUid != _PraiseHomePageState._leadingBlankUid,
          color: error,
        ),
      ],
    );
    if (picked == null || !mounted) return;
    _AddPage? page;
    if (picked == _ThumbMenu.addAfter) {
      page = await showMenu<_AddPage>(
        context: context,
        position: position,
        items: _addPageMenuItems(widget.pageTemplates),
      );
      if (page == null || !mounted) return;
    }
    final at = indexNow();
    if (at < 0) return;
    switch (picked) {
      case _ThumbMenu.edit:
        widget.onSlideEdit(at);
      case _ThumbMenu.delete:
        widget.onSlideDelete(at);
      case _ThumbMenu.pasteAfter:
        widget.onPaste(at);
      case _ThumbMenu.addAfter:
        widget.onAddPageAfter(page!, at);
    }
  }

  /// 썸네일 더블클릭 = 그 페이지로 이동(고르기는 푼다).
  void _onThumbDoubleTap(int i) {
    _pendingTap = null;
    _tapConsumed = null;
    if (_marked.isNotEmpty || _markAnchor != null) {
      setState(() {
        _marked.clear();
        _markAnchor = null;
      });
    }
    widget.onSlideSelected(i);
  }

  /// 빈 곳 클릭 = 고르기 해제.
  void _clearMarks() {
    if (_marked.isEmpty && _markAnchor == null) return;
    setState(() {
      _marked.clear();
      _markAnchor = null;
    });
  }

  /// 썸네일 편집 단축키. ⌘/Ctrl+C = 고른 페이지(없으면 현재 페이지) 복사,
  /// ⌘/Ctrl+V = 붙여 넣기, Delete/Backspace = 고른 페이지 삭제, ESC = 고르기 취소.
  /// 고른 게 없으면 Delete 는 아무것도 안 한다 — 지금 띄운 페이지가 실수로 지워지면 안 된다.
  bool _handleEditKey(KeyEvent event) {
    // 끌기 중 ESC = 끌기 취소. 포커스·탭과 상관없이 받는다(끌기가 멈춰 아무 것도 안 될 때의 탈출구).
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        (_isDragging || _dragPointer != null)) {
      return cancelDrag();
    }
    if (event is! KeyDownEvent ||
        widget.slides.isEmpty ||
        !widget.isActive ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    // 메모·찾기 입력칸에서는 글자 복사·지우기로 넘긴다.
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final withCmd = keyboard.isControlPressed || keyboard.isMetaPressed;

    // 방금 누른 썸네일이 아직 '고름'으로 확정되기 전이면 먼저 확정한다(붙여 넣을 자리·복사·삭제 대상).
    if ((withCmd &&
            (key == LogicalKeyboardKey.keyC ||
                key == LogicalKeyboardKey.keyV)) ||
        key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      _flushPendingTap();
    }

    if (withCmd && key == LogicalKeyboardKey.keyC) {
      widget.onSlidesCopy(
        _marked.isEmpty ? [widget.currentIndex] : _marked.toList(),
      );
      // 복사한 뒤엔 고르기를 푼다 — 붙여 넣을 자리를 ⌘/Ctrl+클릭으로 새로 고른다.
      setState(() {
        _marked.clear();
        _markAnchor = null;
      });
      return true;
    }
    if (withCmd && key == LogicalKeyboardKey.keyV) {
      // 고른 페이지가 있으면 그중 가장 뒤 페이지 뒤에, 없으면 현재 페이지 뒤에 넣는다.
      final after = _marked.isEmpty
          ? null
          : _marked.reduce((a, b) => a > b ? a : b);
      if (widget.onPaste(after)) {
        setState(() {
          _marked.clear();
          _markAnchor = null;
        });
      }
      return true;
    }
    if (_marked.isEmpty) return false;
    if (key == LogicalKeyboardKey.escape) {
      setState(() {
        _marked.clear();
        _markAnchor = null;
      });
      return true;
    }
    if (key != LogicalKeyboardKey.delete &&
        key != LogicalKeyboardKey.backspace) {
      return false;
    }
    final indexes = _marked.toList();
    setState(() {
      _marked.clear();
      _markAnchor = null;
    });
    widget.onSlidesDelete(indexes);
    return true;
  }

  void _endDrag() {
    _unwatchDrag();
    if (_isDragging) setState(() => _isDragging = false);
  }

  // 끄고 있는 포인터와 마지막 위치. 끌기가 멈췄을 때(손 뗌을 놓침) 취소 신호를 보내는 데 쓴다.
  PointerDownEvent? _dragPointer;
  Offset? _dragPosition;
  bool _dragWatching = false;
  bool _dragEndSeen = false;

  /// 끄는 동안 모든 포인터 이벤트를 본다. 손을 뗀 신호를 OS·창 전환 등으로 놓치면 Draggable 은
  /// 영영 끝나지 않고(그림이 마우스를 계속 따라다님) 놓기도 안 된다. 그때 다음 신호로 알아채 취소한다:
  /// 버튼 없이 움직임(hover) = 이미 손을 뗐다, 다른 포인터 누름 = 새로 클릭했다.
  void _watchDrag(PointerDownEvent? pointer) {
    _dragPointer = pointer;
    _dragPosition = pointer?.position;
    if (_dragWatching) return;
    _dragWatching = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onDragPointerEvent);
  }

  void _unwatchDrag() {
    _dragPointer = null;
    _dragPosition = null;
    if (!_dragWatching) return;
    _dragWatching = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(
      _onDragPointerEvent,
    );
  }

  void _onDragPointerEvent(PointerEvent event) {
    final p = _dragPointer;
    if (p == null) return;
    if (event.pointer == p.pointer) {
      _dragPosition = event.position;
      return;
    }
    final released =
        (event is PointerHoverEvent && event.device == p.device) ||
        event is PointerDownEvent;
    if (!released) return;
    // 라우터가 이벤트를 돌리는 도중이라 바로 새 이벤트를 넣지 않고 다음 차례에 한다.
    scheduleMicrotask(cancelDrag);
  }

  /// 끌고 있는 페이지를 놓지 않고 취소한다(ESC·멈춘 끌기). 끌고 있지 않으면 false.
  bool cancelDrag() {
    final p = _dragPointer;
    if (!_isDragging && p == null) return false;
    _unwatchDrag();
    if (p != null) {
      // Draggable 에 손 뗌 대신 '취소'를 보낸다 — 놓기 없이 끌기 그림이 사라진다.
      final cancel = PointerCancelEvent(
        viewId: p.viewId,
        timeStamp: p.timeStamp,
        pointer: p.pointer,
        kind: p.kind,
        device: p.device,
        position: _dragPosition ?? p.position,
      );
      _dragEndSeen = false;
      GestureBinding.instance.handlePointerEvent(cancel);
      // 바인딩이 이 포인터를 이미 잊었으면(누른 자리 기록이 없음) 위 이벤트는 아무 데도 안 간다.
      // 끌기 인식기에 직접 보낸다.
      if (!_dragEndSeen) GestureBinding.instance.pointerRouter.route(cancel);
    }
    if (mounted && _isDragging) setState(() => _isDragging = false);
    return true;
  }

  /// 썸네일 [i] 를 끌면 옮길 페이지들. 골라 담은 페이지를 끌면 고른 것 전부, 아니면 그 한 장.
  List<int> _dragSourcesFor(int i) =>
      _marked.contains(i) ? (_marked.toList()..sort()) : [i];

  // 끌기 시작할 때 옮길 페이지. 번호가 아니라 키로 들고 있다가 놓을 때 지금 번호를 다시 찾는다 —
  // 끄는 사이 원본 PPT 를 다시 구우면(저장 감지) 같은 번호가 다른 페이지가 된다(이미지 경로가 바뀐다).
  // 가사 글자는 키에 넣지 않는다 — 끄는 사이 보조 언어를 바꾸면 놓기가 조용히 사라진다.
  List<String> _dragKeys = const [];

  static String _dragKey(_SlideInfo s) =>
      '${s.stagingUid}:${s.pageIndexInItem}:${s.isAutoSpacer}:${s.imagePath}';

  /// 썸네일 끌어 놓기. 맨 앞 빈 페이지·자동 여백은 끌 수 없고 놓을 자리로만 쓴다.
  Widget _dragDrop(int i, ColorScheme cs, double thumbW, Widget child) {
    final slide = widget.slides[i];
    final canDrag = !slide.isAutoSpacer && slide.stagingUid >= 0;
    return _ThumbDragDrop(
      canDrag: canDrag,
      // 끌 때만 만든다(썸네일마다 미리 그리지 않게).
      feedbackBuilder: (_) => _dragFeedback(i, cs, thumbW),
      // 맨 앞 빈 페이지 앞에는 넣을 수 없다.
      allowBefore: i > 0,
      onDragStateChanged: (dragging, pointer) {
        if (dragging) {
          _pendingTap = null; // 끌기는 클릭이 아니다.
          _dragKeys = [
            for (final j in _dragSourcesFor(i)) _dragKey(widget.slides[j]),
          ];
          _watchDrag(pointer);
        } else {
          _dragEndSeen = true;
          _unwatchDrag();
        }
        if (_isDragging != dragging) setState(() => _isDragging = dragging);
      },
      onDrop: (after) {
        final afterIndex = after ? i : i - 1;
        final slides = widget.slides;
        final at = {
          for (var j = 0; j < slides.length; j++) _dragKey(slides[j]): j,
        };
        final sources = [for (final k in _dragKeys) ?at[k]];
        setState(() {
          _isDragging = false;
          _marked.clear();
          _markAnchor = null;
        });
        // 끄는 사이 페이지가 바뀌었으면(다시 굽기 등) 옮기지 않는다.
        if (sources.length != _dragKeys.length) return;
        widget.onSlidesMove(sources, afterIndex);
      },
      child: child,
    );
  }

  Widget _dragFeedback(int i, ColorScheme cs, double thumbW) {
    final count = _dragSourcesFor(i).length;
    final w = thumbW.clamp(80.0, 160.0);
    return Opacity(
      opacity: 0.85,
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(AppRadius.control),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: w,
          height: w / _thumbAspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ConsoleSlideView(data: _pageDataFor(i)),
              if (count > 1)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$count장',
                      style: TextStyle(
                        color: cs.onPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 고른 썸네일에 옅은 덮개와 좌상단 체크 배지를 얹는다(색만으로 알리지 않는다).
  /// 우상단은 hover 수정·삭제 버튼 자리라 비운다.
  Widget _markedMark(int i, ColorScheme cs, Widget child) {
    if (!_marked.contains(i)) return child;
    return Semantics(
      selected: true,
      label: '${i + 1}번 페이지, 선택됨',
      child: Stack(
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.check, size: 12, color: cs.onPrimary),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setSearchScope(SlideSearchScope scope) {
    setState(() {
      _view.searchScope = scope;
      // 범위가 바뀌면 처음부터 다시 찾는다.
      _foundIndex = null;
    });
  }

  /// [query] 가 든 다음 결과로 썸네일만 스크롤한다.
  /// - 제목: 곡 제목·성경 구절이 맞는 항목의 첫 페이지
  /// - 가사: 원본·보조 언어 가사가 맞는 바로 그 페이지
  /// 발표 화면이 바뀌면 안 되므로 현재 슬라이드(onSlideSelected)는 건드리지 않는다.
  /// 같은 검색어로 다시 누르면 그다음 결과로([backward] 면 그 앞 결과로) 넘어간다.
  void _searchSlides(String query, {bool backward = false}) {
    String norm(String v) => v.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final q = norm(query);
    // 입력칸에서 포커스를 빼야 ←/→ 발표 단축키가 다시 먹는다.
    _searchFocus.unfocus();
    if (q.isEmpty) {
      setState(() => _foundIndex = null);
      return;
    }
    final slides = widget.slides;
    bool matches(int i) {
      final slide = slides[i];
      if (slide.isAutoSpacer) return false;
      return switch (_view.searchScope) {
        // 한 곡의 여러 페이지 중 첫 페이지만 결과로 친다.
        SlideSearchScope.title =>
          slide.pageIndexInItem == 0 &&
              (norm(slide.title ?? '').contains(q) ||
                  norm(slide.pageReference).contains(q)),
        SlideSearchScope.lyrics => norm(
          '${slide.mainText} ${slide.englishText} ${slide.extraText}',
        ).contains(q),
      };
    }

    final step = backward ? -1 : 1;
    final start = _foundIndex == null
        ? (backward ? slides.length - 1 : 0)
        : _foundIndex! + step;
    int? found;
    for (var k = 0; k < slides.length; k++) {
      final i = (start + step * k) % slides.length;
      if (matches(i)) {
        found = i;
        break;
      }
    }
    setState(() => _foundIndex = found);
    if (found == null) return;
    _scrollStripTo(found);
    _scrollGridTo(found);
  }

  /// 검색으로 찾은 썸네일에 테두리를 두른다. 방금 넣은 페이지 강조([_insertedMark])는 그 바깥에 두른다.
  Widget _foundMark(int i, ColorScheme cs, Widget child) {
    if (i != _foundIndex) return _insertedMark(i, cs, child);
    return _insertedMark(
      i,
      cs,
      Stack(
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: cs.tertiary, width: 3),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static bool _isInserted(_SlideInfo s, _InsertFlash flash) =>
      !s.isAutoSpacer && flash.uids.contains(s.stagingUid);

  /// 방금 넣은 썸네일에 테두리와 위 가운데 배지('붙여 넣음' 등)를 두른다.
  Widget _insertedMark(int i, ColorScheme cs, Widget child) {
    final flash = widget.insertFlash;
    if (flash == null ||
        i >= widget.slides.length ||
        !_isInserted(widget.slides[i], flash)) {
      return child;
    }
    return Stack(
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: cs.tertiary, width: 3),
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
            ),
          ),
        ),
        Positioned(
          // 좌상단 체크 배지·그룹 라벨(높이 16) 아래로 비킨다.
          top: 22,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.tertiary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  flash.badge,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: cs.onTertiary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // 슬라이드가 바뀌면 그 슬라이드의 메모를 컨트롤러에 옮긴다.
  void _syncNote() {
    final key = _keyAt(widget.currentIndex);
    final text = widget.notes[key] ?? '';
    // 키가 같아도 콘티를 다시 불러오면 내용이 통째로 바뀐다.
    if (key == _noteKey && _noteController.text == text) return;
    _noteKey = key;
    if (_noteController.text != text) _noteController.text = text;
  }

  /// 하단 썸네일 줄에서 현재 페이지를 가운데로. 페이지를 넘길 때는 부드럽게,
  /// 배치가 바뀔 때(줄 높이 끌기·창 크기)는 그 자리에서 바로 맞춘다.
  void _scrollStripToCurrent({bool animate = true}) =>
      _scrollStripTo(widget.currentIndex, animate: animate);

  void _scrollStripTo(int index, {bool animate = true}) {
    if (!_stripScrollController.hasClients || widget.slides.isEmpty) return;
    final tw = _thumbWidthFor(_renderedStripHeight);
    final target = _stripPadding + index * (tw + _stripSpacing) + tw / 2;
    _scrollToCenter(_stripScrollController, target, animate: animate);
  }

  /// 모든 페이지 보기에서 현재 페이지가 있는 줄을 가운데로.
  // 그룹 이름이 이어진 구간. 그룹이 없으면 전체가 한 구간이라 평평한 격자와 같다.
  List<SlideGroupSection> get _sections => slideGroupSections(
    widget.slideGroups.length == widget.slides.length
        ? widget.slideGroups
        : List<String?>.filled(widget.slides.length, null),
  );

  void _scrollGridToCurrent({bool animate = true}) =>
      _scrollGridTo(widget.currentIndex, animate: animate);

  void _scrollGridTo(int index, {bool animate = true}) {
    final g = _gridLayout;
    if (!_gridScrollController.hasClients || g == null) return;
    final target =
        _gridPad +
        sectionedCenterY(
          _sections,
          index,
          cols: g.cols,
          cellH: g.cellH,
          spacing: _gridSpacing,
        );
    _scrollToCenter(_gridScrollController, target, animate: animate);
  }

  /// [center] 위치(스크롤 내용 기준)가 화면 가운데 오도록 스크롤한다. 양 끝에서는 멈춘다.
  void _scrollToCenter(
    ScrollController controller,
    double center, {
    required bool animate,
  }) {
    final position = controller.position;
    final offset = (center - position.viewportDimension / 2).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (animate) {
      controller.animateTo(
        offset,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    } else {
      controller.jumpTo(offset);
    }
  }

  SlidePageData _pageDataFor(int i, {bool formatted = true}) {
    final info = widget.slides[i];
    return SlidePageData(
      mainText: info.mainText,
      englishText: info.englishText,
      extraText: info.extraText,
      title: info.title,
      isBible: info.isBible,
      pageIndex: i,
      totalPages: widget.slides.length,
      style: info.styleOn(widget.style, formatted: formatted),
      imagePath: info.imagePath,
      media: info.media,
      backdrop: _backdropFor(info),
      bibleHeader: info.bibleHeader,
      clocks: info.clocks,
    );
  }

  String _keyAt(int index) {
    if (index < 0 || index >= widget.slides.length) return '';
    final info = widget.slides[index];
    // 자동으로 끼워 넣는 빈 페이지·여백은 콘티 항목이 아니라 메모를 저장할 곳이 없다.
    // 키를 주지 않아서 메모칸도 잠그고 썸네일 배지도 안 뜨게 한다.
    if (info.isAutoSpacer ||
        info.stagingUid == _PraiseHomePageState._leadingBlankUid) {
      return '';
    }
    return '${info.stagingUid}:${info.pageIndexInItem}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (widget.slides.isEmpty) {
      return _centerHint(
        cs,
        Icons.co_present_rounded,
        '콘티에 찬양이나 성경 본문을 담으면\n여기에서 발표자 보기를 쓸 수 있습니다.',
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: LayoutBuilder(
        builder: (context, constraints) => _consoleBody(cs, constraints),
      ),
    );
  }

  /// 발표 중 지금 페이지에서 재생 중인 미디어. 있으면 헤더 아래 재생바가 붙는다.
  SlideMedia? get _currentMedia {
    if (!widget.isPresentationOpen || widget.slides.isEmpty) return null;
    return widget
        .slides[widget.currentIndex.clamp(0, widget.slides.length - 1)]
        .media;
  }

  /// 발표 중 지금 페이지의 타이머(카운트다운·스톱워치). 있으면 헤더 아래 타이머 줄이 붙는다.
  List<PageClockEntry> get _currentTimers {
    if (!widget.isPresentationOpen || widget.slides.isEmpty) return const [];
    final slide =
        widget.slides[widget.currentIndex.clamp(0, widget.slides.length - 1)];
    if (slide.media != null) return const [];
    return [
      for (final c in slide.clocks)
        if (c.element.spec.kind.isTimer) c,
    ];
  }

  /// 썸네일 줄이 가질 수 있는 가장 큰 높이. 헤더와 현재 슬라이드 최소 높이를 뺀 나머지.
  double _maxStripHeight(BoxConstraints constraints) {
    final headerHeight =
        58.0 +
        (_currentMedia != null ? _MediaBar.height : 0) +
        (_currentTimers.isNotEmpty ? PageTimerBar.height : 0) +
        (widget.voice.value != null
            ? _VoiceBar.height
            : 0); // 헤더(+재생바·음성 줄) + 아래 여백
    final room =
        constraints.maxHeight -
        headerHeight -
        _minStageHeight -
        _stripHandleHeight;
    return room < _minStripHeight ? _minStripHeight : room;
  }

  Widget _consoleBody(ColorScheme cs, BoxConstraints constraints) {
    final maxStrip = _maxStripHeight(constraints);
    // 창을 줄이면 저장해 둔 높이가 넘칠 수 있다. 값은 두고 그릴 때만 줄인다.
    final stripHeight = _view.stripHeight.clamp(_minStripHeight, maxStrip);
    _renderedStripHeight = stripHeight;
    final media = _currentMedia;
    return Column(
      children: [
        _header(cs),
        if (media != null)
          _MediaBar(
            media: media,
            playback: widget.mediaPlayback,
            onToggle: widget.onToggleMedia,
            onSeek: widget.onSeekMedia,
          ),
        if (_currentTimers case final timers when timers.isNotEmpty)
          PageTimerBar(
            clocks: timers,
            timers: widget.pageTimers,
            onChanged: widget.onPageTimersChanged,
          ),
        if (widget.voice.value != null)
          _VoiceBar(
            voice: widget.voice,
            onShow: widget.onShowVoiceInsert,
            onUndo: widget.onUndoVoiceInsert,
          ),
        const SizedBox(height: 10),
        Expanded(
          child: _view.showAllPages
              ? _allPagesGrid(cs)
              : LayoutBuilder(
                  builder: (context, constraints) {
                    // 좁으면 옆 패널을 아래로 내린다.
                    final isWide = constraints.maxWidth >= 620;
                    final stageTheme = AppThemeKind.dark.theme;
                    final current = Theme(
                      data: stageTheme,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: stageTheme.scaffoldBackgroundColor,
                          borderRadius: BorderRadius.circular(AppRadius.panel),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: _currentStage(stageTheme.colorScheme),
                        ),
                      ),
                    );
                    final side = _sidePanel(cs);
                    return isWide
                        ? _ResizableColumnSplit(
                            ratio: _view.splitRatio,
                            onRatioChanged: (v) =>
                                setState(() => _view.splitRatio = v),
                            first: current,
                            second: side,
                            isSecondCollapsed: false,
                            collapsedSecond: const SizedBox.shrink(),
                          )
                        : Column(
                            children: [
                              Expanded(flex: 3, child: current),
                              const SizedBox(height: 12),
                              Expanded(flex: 2, child: side),
                            ],
                          );
                  },
                ),
        ),
        if (!_view.showAllPages) ...[
          // 끌어서 썸네일 줄 높이를 바꾼다(위로 끌면 커진다).
          _PanelResizeHandle(
            crossExtent: _stripHandleHeight,
            color: cs.outlineVariant,
            onDrag: (dy) {
              final next = (stripHeight - dy)
                  .clamp(_minStripHeight, maxStrip)
                  .toDouble();
              if (next == _view.stripHeight) return;
              // 가운데 맞추기는 _thumbStrip 이 배치가 바뀐 것을 보고 한다.
              setState(() => _view.stripHeight = next);
            },
          ),
          SizedBox(height: stripHeight, child: _thumbStrip(cs, stripHeight)),
        ],
      ],
    );
  }

  Widget _centerHint(ColorScheme cs, IconData icon, String text) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: cs.outline),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant, height: 1.5),
          ),
        ],
      ),
    );
  }

  static String get _findShortcutLabel => Platform.isMacOS ? '⌘F' : 'Ctrl+F';

  /// 곡 찾기 범위(제목 / 가사) 고르기.
  /// 현재 슬라이드가 성경 페이지일 때만 나오는 본문 역본 칩(자동 여백 페이지는 제외).
  List<Widget> _bibleVersionChip(ColorScheme cs) {
    if (widget.slides.isEmpty || widget.onChangeBibleVersion == null) {
      return const [];
    }
    final slide =
        widget.slides[widget.currentIndex.clamp(0, widget.slides.length - 1)];
    if (!slide.isBible || slide.isAutoSpacer) return const [];
    final current = widget.bibleVersionOf?.call(slide.stagingUid);
    if (current == null) return const [];
    final busy = widget.switchingBible;
    return [
      const SizedBox(width: 8),
      PopupMenuButton<String>(
        enabled: !busy,
        tooltip: '이 성경 페이지의 역본 바꾸기',
        onSelected: (v) => widget.onChangeBibleVersion!(slide.stagingUid, v),
        itemBuilder: (_) => [
          for (final v in widget.bibleVersions)
            PopupMenuItem<String>(
              value: v,
              enabled: v != current && widget.bibleBookCounts[v] == 66,
              child: Row(
                children: [
                  Icon(
                    Icons.check_rounded,
                    size: 16,
                    color: v == current ? cs.onSurface : Colors.transparent,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      widget.bibleBookCounts[v] == 66
                          ? (v == current ? '$v (현재)' : v)
                          : '$v · 성경 66권이 아니라 바꿀 수 없음',
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                busy ? '바꾸는 중…' : '역본 $current',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              Icon(
                Icons.arrow_drop_down_rounded,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    ];
  }

  /// 발표 중 그룹 배경 음악 페이지에서만 나오는 '배경 음악' 칩(멈춤/재생). 포커스를 안 받는다.
  List<Widget> _bgmChip(ColorScheme cs) {
    final bgm = widget.bgm;
    if (bgm == null) return const [];
    final paused = widget.bgmPaused;
    final (suffix, state) = bgm.missing
        ? (' · 파일 없음', '파일 없음')
        : bgm.hold
        ? (' · 잠시 멈춤', '잠시 멈춤')
        : paused
        ? (' · 멈춤', '멈춤')
        : ('', '재생 중');
    final tip = bgm.hold
        ? '동영상·음악 페이지가 끝나면 이어서 재생됩니다'
        : paused
        ? '배경 음악 다시 재생'
        : '배경 음악 멈춤';
    final text = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: cs.onSurfaceVariant,
    );
    return [
      const SizedBox(width: 8),
      ExcludeFocus(
        child: Semantics(
          liveRegion: true,
          label: '배경 음악 ${bgm.name}, $state',
          child: Container(
            padding: EdgeInsets.fromLTRB(10, 2, bgm.missing ? 10 : 2, 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.music_note_rounded,
                        size: 15,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          bgm.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text,
                        ),
                      ),
                      if (suffix.isNotEmpty)
                        Text(
                          suffix,
                          style: bgm.missing
                              ? text.copyWith(color: cs.error)
                              : text,
                        ),
                    ],
                  ),
                ),
                if (!bgm.missing)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    tooltip: tip,
                    onPressed: bgm.hold ? null : widget.onToggleBgm,
                    icon: Icon(
                      paused || bgm.hold
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _searchScopeToggle() {
    return SegmentedButton<SlideSearchScope>(
      segments: const [
        ButtonSegment(value: SlideSearchScope.title, label: Text('제목')),
        ButtonSegment(value: SlideSearchScope.lyrics, label: Text('가사')),
      ],
      selected: {_view.searchScope},
      showSelectedIcon: false,
      onSelectionChanged: (s) => _setSearchScope(s.first),
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
      ),
    );
  }

  Widget _header(ColorScheme cs) {
    final open = widget.isPresentationOpen;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          OutlinedButton.icon(
            onPressed: widget.onShowMobileSinger,
            icon: const Icon(Icons.qr_code_rounded, size: 18),
            label: Text(widget.isMobileSingerOn ? '모바일 연결됨' : '모바일 연결'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: widget.isMobileSingerOn ? cs.primary : null,
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: !open
                ? '발표를 시작하면 싱어 화면을 열 수 있습니다'
                : '별도 모니터의 싱어 화면을 여닫습니다',
            child: OutlinedButton.icon(
              onPressed: open ? widget.onToggleSinger : null,
              icon: Icon(
                widget.isSingerOpen
                    ? Icons.mic_rounded
                    : Icons.mic_none_rounded,
                size: 18,
              ),
              label: Text(widget.isSingerOpen ? '싱어 창 닫기' : '싱어 창 열기'),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: widget.isSingerOpen ? cs.primary : null,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: open ? cs.primaryContainer : cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  open ? Icons.cast_connected_rounded : Icons.cast_rounded,
                  size: 15,
                  color: open ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  widget.isBlackout
                      ? '검은 화면'
                      : open
                      ? '발표 중'
                      : '발표 대기',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: open ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${widget.currentIndex + 1} / ${widget.slides.length}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          ..._bibleVersionChip(cs),
          ..._bgmChip(cs),
          if (widget.insertFlash case final flash?) ...[
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Semantics(
                liveRegion: true,
                label: flash.label,
                child: ExcludeSemantics(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          flash.icon,
                          size: 15,
                          color: cs.onTertiaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            flash.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: cs.onTertiaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (_view.showAllPages) ...[
            const SizedBox(width: 16),
            _sectionLabel(cs, '모든 페이지 · ${widget.slides.length}장'),
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => _changeGridZoom(-30),
              icon: const Icon(Icons.remove_rounded, size: 18),
              tooltip: '작게',
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => _changeGridZoom(30),
              icon: const Icon(Icons.add_rounded, size: 18),
              tooltip: '크게',
            ),
          ],
          const SizedBox(width: 16),
          // 곡 찾기: Enter 를 누르면 썸네일만 그 곡으로 스크롤한다(발표 화면은 그대로).
          _searchScopeToggle(),
          const SizedBox(width: 6),
          Tooltip(
            message: '다음 찾기 F3 · 이전 찾기 F2',
            child: SizedBox(
              width: 200,
              child: CallbackShortcuts(
                // ESC 는 발표 종료가 아니라 입력칸에서 빠져나오기만.
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () =>
                      _searchFocus.unfocus(),
                },
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText:
                        '${_view.searchScope == SlideSearchScope.title ? '제목' : '가사'}'
                        ' 찾기 ($_findShortcutLabel)',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    prefixIconConstraints: const BoxConstraints(minWidth: 34),
                    border: const OutlineInputBorder(),
                  ),
                  // 검색어를 바꾸면 처음 곡부터 다시 찾는다.
                  onChanged: (_) {
                    if (_foundIndex != null) setState(() => _foundIndex = null);
                  },
                  onSubmitted: _searchSlides,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: widget.currentIndex > 0 ? widget.onPrev : null,
            icon: const Icon(Icons.chevron_left_rounded),
            tooltip: '이전 (←)',
          ),
          IconButton(
            onPressed: widget.currentIndex < widget.slides.length - 1
                ? widget.onNext
                : null,
            icon: const Icon(Icons.chevron_right_rounded),
            tooltip: '다음 (→ Space)',
          ),
          const SizedBox(width: 4),
          PopupMenuButton<_AddPage>(
            icon: const Icon(Icons.note_add_outlined),
            tooltip: '새 페이지 추가 (현재 항목 뒤)',
            onSelected: widget.onAddPage,
            itemBuilder: (_) => _addPageMenuItems(widget.pageTemplates),
          ),
          IconButton(
            onPressed: widget.onToggleVoice,
            icon: Icon(
              widget.voice.value != null
                  ? Icons.record_voice_over_rounded
                  : Icons.record_voice_over_outlined,
            ),
            tooltip: widget.voice.value != null
                ? '성경 음성 검색 끄기'
                : '성경 음성 검색 (말한 구절을 다음 장에 넣기)',
            color: widget.voice.value != null ? cs.primary : null,
          ),
          IconButton(
            onPressed: widget.onToggleBubble,
            icon: Icon(
              widget.bubbleOn
                  ? Icons.chat_bubble_rounded
                  : Icons.chat_bubble_outline_rounded,
            ),
            tooltip: widget.bubbleOn
                ? '말풍선 끄기'
                : '말풍선 켜기 (들리는 말을 화면 위에 보여 줍니다)',
            color: widget.bubbleOn ? cs.primary : null,
          ),
          IconButton(
            onPressed: () =>
                setState(() => _view.showAllPages = !_view.showAllPages),
            icon: Icon(
              _view.showAllPages
                  ? Icons.view_carousel_rounded
                  : Icons.grid_view_rounded,
            ),
            tooltip: _view.showAllPages ? '발표자 보기로' : '모든 페이지 보기',
            color: _view.showAllPages ? cs.primary : null,
          ),
          IconButton(
            // 코드 보기 중엔 칸이 관객 화면 모양이 아니라 확대 영역을 고를 수 없다.
            onPressed: _showingChordSheet ? null : widget.onZoomToggled,
            icon: Icon(
              widget.isZoomOn ? Icons.zoom_in_rounded : Icons.search_rounded,
            ),
            tooltip: _showingChordSheet
                ? '코드 보기 중에는 영역 확대를 쓸 수 없습니다'
                : widget.isZoomOn
                ? '확대 끄기'
                : '영역 확대',
            color: widget.isZoomOn ? cs.primary : null,
          ),
          // Windows 싱어 창 코드는 2차 — 스위치를 숨긴다(휴대폰·코드 보기는 된다).
          if (open && Platform.isMacOS)
            _ToggleChip(
              label: '싱어 코드',
              tooltip: _view.singerChords
                  ? '싱어 화면에서 코드 숨기기'
                  : '싱어 화면 가사 위에 코드 보이기 (관객 화면은 그대로)',
              value: _view.singerChords,
              onChanged: widget.onSingerChordsChanged,
            ),
        ],
      ),
    );
  }

  // ── 코드 악보 (D4-A) ──

  _SlideInfo? _slideAt(int i) =>
      i >= 0 && i < widget.slides.length ? widget.slides[i] : null;

  /// 코드 있는 곡 항목의 첫 페이지인지(썸네일 ♪ 배지).
  bool _isFirstChordPage(int i) {
    final slide = widget.slides[i];
    if (slide.chordSong == null || slide.isAutoSpacer) return false;
    return i == 0 || widget.slides[i - 1].stagingUid != slide.stagingUid;
  }

  bool get _anyChordSlide => widget.slides.any((s) => s.chordText.isNotEmpty);

  /// 지금 현재 칸이 코드 악보로 그려지는지. 코드 없는 페이지는 '코드 보기'를 켜도 평소 슬라이드다.
  bool get _showingChordSheet =>
      _view.chordView &&
      (_slideAt(widget.currentIndex)?.chordText.isNotEmpty ?? false);

  void _setChordView(bool on) {
    setState(() => _view.chordView = on);
    // 켜는 순간 관객 화면에 남은 포인터를 지운다(코드 악보 위 좌표는 관객 화면과 안 맞는다).
    if (on) widget.onPointerMove(null);
  }

  /// 코드 악보 한 페이지. 보조 덩어리는 관객 화면처럼 디자인의 보조 언어 스위치를 따른다.
  Widget _chordSheetFor(_SlideInfo slide, {bool dim = false}) {
    final showSub = widget.style
        .withBackground(slide.background)
        .includeEnglishLyrics;
    return ChordSheetView(
      lines: parseChordPage(slide.chordText),
      subTexts: showSub ? [slide.englishText, slide.extraText] : const [],
      dim: dim,
    );
  }

  Widget _currentStage(ColorScheme cs) {
    final current = _slideAt(widget.currentIndex);
    final keyText = chordKeyLabelOf(current?.chordSong);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // 좁으면 왼쪽 묶음이 줄을 바꾼다(오른쪽 코드 버튼은 그대로).
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _sectionLabel(cs, '현재 슬라이드'),
                  if (_marked.length == 1)
                    FilledButton.tonal(
                      onPressed: () => _onThumbDoubleTap(_marked.single),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text('${_marked.single + 1}번 띄우기'),
                    ),
                  // 송폼: 현재 라벨(채움 배지)과 다음 라벨. 라벨이 없으면 자리도 안 차지한다.
                  if (current != null && current.formLabels.isNotEmpty)
                    FormBadge(labels: current.formLabels),
                  if (_slideAt(widget.currentIndex + 1)?.formLabels
                      case final next? when next.isNotEmpty)
                    Text(
                      '다음 ${next.map((l) => l.abbr).join(' · ')}',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (_showingChordSheet && keyText.isNotEmpty) ...[
              ChordKeyBadge(keyText),
              const SizedBox(width: 8),
            ],
            if (_anyChordSlide || _view.chordView)
              _ToggleChip(
                label: '코드 보기',
                tooltip: _view.chordView
                    ? '평소 슬라이드로 돌아가기'
                    : '현재 칸을 코드 악보로 (관객 화면은 구석에 작게, 포인터·확대는 꺼짐)',
                value: _view.chordView,
                onChanged: _setChordView,
              ),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => MouseRegion(
              // 코드 보기 중엔 포인터를 관객 화면에 보내지 않는다(좌표가 관객 화면과 안 맞는다).
              onHover: (event) {
                if (_showingChordSheet) return;
                _emitPointer(constraints.biggest, event.localPosition);
              },
              onExit: (_) => widget.onPointerMove(null),
              child: Center(
                child: AspectRatio(
                  aspectRatio: _thumbAspect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: cs.outlineVariant),
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_showingChordSheet) ...[
                            _chordSheetFor(current!),
                            // 관객 화면은 구석에 작게 남긴다. 누르면 코드 보기를 끈다.
                            Align(
                              alignment: Alignment.bottomRight,
                              child: FractionallySizedBox(
                                widthFactor: 0.25,
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Tooltip(
                                    message: '관객 화면 · 눌러서 코드 보기 끄기',
                                    child: GestureDetector(
                                      onTap: () => _setChordView(false),
                                      child: AspectRatio(
                                        aspectRatio: _thumbAspect,
                                        child: DecoratedBox(
                                          position:
                                              DecorationPosition.foreground,
                                          decoration: BoxDecoration(
                                            border: Border.all(
                                              color: chordKeyBadgeColor,
                                            ),
                                          ),
                                          child: ConsoleSlideView(
                                            data: _pageDataFor(
                                              widget.currentIndex,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ] else
                            ConsoleSlideView(
                              data: _pageDataFor(widget.currentIndex),
                            ),
                          if (widget.isZoomOn && !_showingChordSheet)
                            _ZoomRegionOverlay(
                              center: widget.zoomCenter,
                              scale: widget.zoomScale,
                              onChanged: widget.onZoomChanged,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _emitPointer(Size size, Offset local) {
    if (widget.pointerMode == PresenterPointerMode.off) return;
    if (size.isEmpty) return;
    // MouseRegion 은 stage 전체를 덮지만 슬라이드는 그 안에서 비율을 유지한 채
    // 가운데 놓인다. 슬라이드 영역 기준으로 다시 계산해야 관객 화면과 맞는다.
    var w = size.width;
    var h = w / _thumbAspect;
    if (h > size.height) {
      h = size.height;
      w = h * _thumbAspect;
    }
    final left = (size.width - w) / 2;
    final top = (size.height - h) / 2;
    final x = (local.dx - left) / w;
    final y = (local.dy - top) / h;
    if (x < 0 || x > 1 || y < 0 || y > 1) {
      widget.onPointerMove(null);
      return;
    }
    widget.onPointerMove(Offset(x, y));
  }

  Widget _sidePanel(ColorScheme cs) {
    Widget group(String title, List<Widget> children) => Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sectionLabel(cs, title),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          group('다음 슬라이드', [_nextPreview(cs)]),
          if (_slideAt(widget.currentIndex)?.chordSong != null) ...[
            const SizedBox(height: 10),
            group('코드와 조', [_keyBox(cs, _slideAt(widget.currentIndex)!)]),
          ],
          const SizedBox(height: 10),
          group('시간 관리', [
            _ElapsedClock(
              isRunning: widget.isPresentationOpen,
              timer: _view.timer,
            ),
            const SizedBox(height: 12),
            AutoAdvanceBox(
              timer: _view.autoAdvance,
              presenting: widget.isPresentationOpen,
            ),
          ]),
          const SizedBox(height: 10),
          group('관객 화면', [_pointerBox(cs)]),
          const SizedBox(height: 10),
          group('발표자 메모와 메시지', [
            _sectionLabel(cs, '발표자에게 메시지'),
            const SizedBox(height: 6),
            _messageBox(cs),
            const SizedBox(height: 12),
            _sectionLabel(cs, '발표 메모'),
            const SizedBox(height: 6),
            _noteBox(cs),
          ]),
        ],
      ),
    );
  }

  Widget _nextPreview(ColorScheme cs) {
    final hasNext = widget.currentIndex < widget.slides.length - 1;
    return AspectRatio(
      aspectRatio: _thumbAspect,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          border: Border.all(color: cs.outlineVariant),
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        clipBehavior: Clip.antiAlias,
        child: hasNext
            ? (_view.chordView &&
                      widget
                          .slides[widget.currentIndex + 1]
                          .chordText
                          .isNotEmpty
                  ? _chordSheetFor(
                      widget.slides[widget.currentIndex + 1],
                      dim: true,
                    )
                  : ConsoleSlideView(
                      data: _pageDataFor(widget.currentIndex + 1),
                    ))
            : Center(
                child: Text(
                  '— 마지막 —',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
      ),
    );
  }

  /// '조' 묶음 (S4): 현재 항목이 코드 있는 곡일 때만. 버튼은 포커스를 안 가져간다(발표 단축키 유지).
  Widget _keyBox(ColorScheme cs, _SlideInfo slide) {
    final song = slide.chordSong!;
    final n = song.chordTranspose;
    final from = song.effectiveChordKey;
    final estimated = song.chordKeyEstimated ? ' (추정)' : '';
    final sign = n > 0 ? '+$n' : '$n';
    final label = from == null
        ? (n == 0 ? '원래 조' : '$sign 반음')
        : n == 0
        ? '원래 $from$estimated'
        : '원래 $from$estimated · 지금 '
              '${keyAfter(from, n, accidental: song.chordAccidental)} ($sign)';
    void set(int v) => widget.onTransposeChanged(slide.stagingUid, v);
    return ExcludeFocus(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel(cs, '조'),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: n == 0 ? FontWeight.w500 : FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              IconButton.outlined(
                visualDensity: VisualDensity.compact,
                tooltip: '반음 내리기',
                onPressed: () => set(wrapTranspose(n - 1)),
                icon: const Icon(Icons.remove_rounded, size: 18),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                visualDensity: VisualDensity.compact,
                tooltip: '반음 올리기',
                onPressed: () => set(wrapTranspose(n + 1)),
                icon: const Icon(Icons.add_rounded, size: 18),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: n == 0 ? null : () => set(0),
                child: const Text('원래대로'),
              ),
            ],
          ),
          Text(
            '싱어·휴대폰·코드 보기만 바뀝니다. 콘티를 저장하면 남습니다.',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _pointerBox(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(cs, '관객 화면 포인터'),
        const SizedBox(height: 6),
        SegmentedButton<PresenterPointerMode>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 11),
          ),
          segments: const [
            ButtonSegment(value: PresenterPointerMode.hand, label: Text('손가락')),
            ButtonSegment(value: PresenterPointerMode.dot, label: Text('레이저')),
            ButtonSegment(value: PresenterPointerMode.off, label: Text('숨김')),
          ],
          selected: {widget.pointerMode},
          onSelectionChanged: (s) => widget.onPointerModeChanged(s.first),
        ),
        if (widget.pointerMode != PresenterPointerMode.off) ...[
          Row(
            children: [
              Expanded(
                child: Slider(
                  value: widget.pointerSize,
                  min: 40,
                  max: 260,
                  onChanged: widget.onPointerSizeChanged,
                ),
              ),
              Text(
                widget.pointerSize.round().toString(),
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          Text(
            '현재 슬라이드 위에서 마우스를 움직이면\n관객 화면에 그대로 표시됩니다.',
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _noteBox(ColorScheme cs) {
    final canWrite = _noteKey.isNotEmpty;
    return TextField(
      controller: _noteController,
      maxLines: 5,
      minLines: 3,
      enabled: canWrite,
      style: const TextStyle(fontSize: 12, height: 1.5),
      decoration: InputDecoration(
        isDense: true,
        hintText: canWrite
            ? '이 슬라이드에서 할 말을 적어두세요.\n콘티를 저장하면 함께 저장됩니다.'
            : '자동으로 들어간 빈 페이지에는\n메모를 저장할 수 없습니다.',
        hintMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
      onChanged: (v) => widget.onNoteChanged(_noteKey, v),
    );
  }

  // 보낸 뒤 포커스를 빼야 ←/→ 발표 단축키가 다시 먹는다.
  void _sendMessage() {
    final text = _messageController.text.trim();
    _messageFocus.unfocus();
    if (text.isEmpty) return;
    widget.onPresenterMessageChanged(text);
    _messageController.clear();
  }

  void _clearMessage() {
    _messageFocus.unfocus();
    _messageController.clear();
    widget.onPresenterMessageChanged('');
  }

  Widget _messageBox(ColorScheme cs) {
    final sent = widget.presenterMessage;
    return ValueListenableBuilder<bool>(
      valueListenable: widget.mobileServerRunning,
      builder: (context, running, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 한글 조합 중에는 onChanged 가 안 불리므로 컨트롤러를 듣는다.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _messageController,
            builder: (context, value, _) {
              final hasDraft = value.text.trim().isNotEmpty;
              final buttonStyle = TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 34),
                textStyle: const TextStyle(fontSize: 12),
              );
              return Row(
                children: [
                  Expanded(
                    child: CallbackShortcuts(
                      // ESC 는 입력칸에서 빠져나오기만.
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.escape):
                            _messageFocus.unfocus,
                      },
                      child: TextField(
                        controller: _messageController,
                        focusNode: _messageFocus,
                        enabled: running,
                        textInputAction: TextInputAction.send,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '리모컨 휴대폰에 띄울 글',
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _sendMessage(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    style: buttonStyle,
                    onPressed: running && hasDraft ? _sendMessage : null,
                    child: const Text('보내기'),
                  ),
                  TextButton(
                    style: buttonStyle,
                    onPressed: running && (hasDraft || sent.isNotEmpty)
                        ? _clearMessage
                        : null,
                    child: const Text('지우기'),
                  ),
                ],
              );
            },
          ),
          if (!running) ...[
            const SizedBox(height: 4),
            Text(
              '휴대폰 화면이 꺼져 있습니다. 발표 중 툴바의 휴대폰 버튼으로 켜면 보낼 수 있습니다.',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ] else if (sent.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                '보냄 · 1분 뒤 사라짐\n$sent',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurface),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionLabel(ColorScheme cs, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
        color: cs.onSurfaceVariant,
      ),
    );
  }

  // 모든 페이지 보기. 기본 크기는 하단 스트립 썸네일과 비슷하게 두고,
  // 많아지면 세로로 스크롤한다. +/- 나 Ctrl(⌘)+휠로 크기를 바꾼다.
  // 장 수와 +/- 버튼은 발표 상태 머리줄(_header)에 같이 둔다.
  void _changeGridZoom(double delta) {
    setState(
      () => _view.gridThumbW = (_view.gridThumbW + delta).clamp(70.0, 460.0),
    );
  }

  // 방금 누른 곳이 썸네일인지(빈 곳 클릭과 가르는 표시).
  bool _thumbPointerDown = false;

  Widget _gridCell(int i, ColorScheme cs, double tw) => Listener(
    onPointerDown: (e) {
      _thumbPointerDown = true;
      _thumbPointerDownAt(i, e.buttons);
    },
    onPointerUp: (_) => _thumbPointerUpAt(i),
    child: _dragDrop(
      i,
      cs,
      tw,
      _foundMark(
        i,
        cs,
        _markedMark(
          i,
          cs,
          _SlideThumbnail(
            data: _pageDataFor(i),
            isSelected: i == widget.currentIndex,
            index: i,
            chordBadge: _isFirstChordPage(i),
            formLabels: widget.slides[i].formLabels,
            // 한 번 = 고르기, 두 번 = 그 페이지로 이동. 보기 전환은 버튼으로만.
            onTap: () => _onThumbTap(i),
            onDoubleTap: () => _onThumbDoubleTap(i),
            onMenu: (position) => _showThumbMenu(i, position),
          ),
        ),
      ),
    ),
  );

  /// 그룹 구간 하나의 머리 영역(구간 사이 간격 + 이름 줄).
  Widget _groupLead(
    ColorScheme cs,
    SlideGroupSection s, {
    required bool first,
  }) {
    final name = s.label ?? noGroupLabel;
    final muted = s.name == null; // 그룹 없는 구간은 흐린 라벨로 경계만 알린다.
    return SliverToBoxAdapter(
      child: SizedBox(
        height: sectionLeadHeight(s, first: first),
        child: Column(
          children: [
            if (!first) const SizedBox(height: slideGroupGap),
            Expanded(
              child: Semantics(
                header: true,
                label: muted
                    ? '그룹 없는 구간, ${s.count}장'
                    : '$name 그룹, ${s.count}장',
                excludeSemantics: true,
                child: Container(
                  alignment: Alignment.bottomLeft,
                  padding: const EdgeInsets.only(bottom: 4, left: 2),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: cs.outlineVariant),
                    ),
                  ),
                  child: Text.rich(
                    TextSpan(
                      text: name,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: muted ? FontWeight.w500 : FontWeight.w700,
                        color: muted ? cs.onSurfaceVariant : null,
                      ),
                      children: [
                        TextSpan(
                          text: '  · ${s.count}장',
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _allPagesGrid(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              _marked.isEmpty
                  ? '클릭 = 선택 · 더블클릭 = 이동'
                  : '${_marked.length}장 선택됨 · ⌘/Ctrl+V = 이 뒤에 붙여 넣기 · Delete 삭제 · 더블클릭 = 이동',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ),
        ),
        Expanded(
          child: Listener(
            // 썸네일이 아닌 곳을 누르면 고르기를 푼다(썸네일 Listener 가 먼저 불려 표시를 세운다).
            onPointerDown: (_) {
              if (!_thumbPointerDown) _clearMarks();
              _thumbPointerDown = false;
            },
            onPointerSignal: (event) {
              if (event is PointerScrollEvent &&
                  (HardwareKeyboard.instance.isControlPressed ||
                      HardwareKeyboard.instance.isMetaPressed)) {
                _changeGridZoom(-event.scrollDelta.dy * 0.6);
              }
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                const spacing = _gridSpacing;
                const labelH = 20.0;
                const pad = _gridPad;
                final avail = (constraints.maxWidth - pad * 2).clamp(
                  1.0,
                  double.infinity,
                );
                final cols = ((avail + spacing) / (_view.gridThumbW + spacing))
                    .floor()
                    .clamp(1, widget.slides.length.clamp(1, 9999));
                final tw = (avail - (cols - 1) * spacing) / cols;
                final cellH = tw / _thumbAspect + labelH;
                _gridLayout = (cols: cols, cellH: cellH);
                final sections = _sections;

                // 처음 열 때·확대/축소·창 크기·그룹 구성을 바꿀 때 현재 페이지를 가운데로.
                final layoutKey =
                    '$cols/${cellH.toStringAsFixed(1)}/${constraints.maxHeight}/'
                    '${Object.hashAll(sections)}';
                if (!_gridScrollController.hasClients) _gridLayoutKey = null;
                if (layoutKey != _gridLayoutKey) {
                  _gridLayoutKey = layoutKey;
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _scrollGridToCurrent(animate: false),
                  );
                }
                final delegate = SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: spacing,
                  childAspectRatio: (tw / cellH).clamp(0.1, 100.0),
                );

                // 그룹마다 새 줄에서 시작한다(구간마다 SliverGrid 하나). 그룹이 없으면 구간 하나라
                // 예전 평평한 격자와 같다. 빈 곳을 누르면 고르기를 푼다.
                return EdgeAutoScroll(
                  controller: _gridScrollController,
                  axis: Axis.vertical,
                  isActive: _isDragging,
                  onPointerEnd: _endDrag,
                  child: CustomScrollView(
                    controller: _gridScrollController,
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.all(pad),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            for (var k = 0; k < sections.length; k++) ...[
                              if (sectionLeadHeight(
                                    sections[k],
                                    first: k == 0,
                                  ) >
                                  0)
                                _groupLead(cs, sections[k], first: k == 0),
                              SliverGrid(
                                gridDelegate: delegate,
                                delegate: SliverChildBuilderDelegate(
                                  (context, n) =>
                                      _gridCell(sections[k].start + n, cs, tw),
                                  childCount: sections[k].count,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _thumbStrip(ColorScheme cs, double stripHeight) {
    final thumbW = _thumbWidthFor(stripHeight);
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 줄 높이를 끌어 썸네일이 커지거나, 창 크기가 바뀌거나, 모든 페이지
          // 보기에서 돌아오면 현재 페이지를 다시 가운데로 맞춘다.
          final layoutKey =
              '${stripHeight.toStringAsFixed(1)}/${constraints.maxWidth}';
          if (!_stripScrollController.hasClients) _stripLayoutKey = null;
          if (layoutKey != _stripLayoutKey) {
            _stripLayoutKey = layoutKey;
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _scrollStripToCurrent(animate: false),
            );
          }
          return _thumbList(cs, thumbW);
        },
      ),
    );
  }

  // 마우스 휠(세로)로도 썸네일 줄을 가로로 넘긴다. 트랙패드 가로 밀기는 원래 된다.
  void _wheelToStrip(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_stripScrollController.hasClients) return;
    final d = e.scrollDelta;
    if (d.dy == 0 || d.dx != 0) return;
    final pos = _stripScrollController.position;
    pos.jumpTo((pos.pixels + d.dy).clamp(0.0, pos.maxScrollExtent));
  }

  Widget _thumbList(ColorScheme cs, double thumbW) {
    return EdgeAutoScroll(
      controller: _stripScrollController,
      axis: Axis.horizontal,
      isActive: _isDragging,
      onPointerEnd: _endDrag,
      child: Listener(
        onPointerSignal: _wheelToStrip,
        child: Scrollbar(
          controller: _stripScrollController,
          thumbVisibility: true,
          interactive: true,
          thickness: 7,
          child: ScrollConfiguration(
            // 자동으로 붙는 기본 스크롤 막대와 겹치지 않게 끈다.
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: _thumbListView(cs, thumbW),
          ),
        ),
      ),
    );
  }

  Widget _thumbListView(ColorScheme cs, double thumbW) {
    return ListView.builder(
      controller: _stripScrollController,
      scrollDirection: Axis.horizontal,
      // 오른쪽 여백은 마지막 썸네일의 간격(_stripSpacing)이 대신한다.
      // 아래 여백에 가로 스크롤 막대가 놓인다.
      padding: const EdgeInsets.fromLTRB(
        _stripPadding,
        6,
        0,
        6 + _stripBarRoom,
      ),
      // 폭을 고정해야 멀리 있는 페이지까지의 스크롤 길이가 정확하다. 안 그러면
      // 아직 안 그린 썸네일 길이를 어림해서 가운데 맞추기가 중간에 멈춘다.
      itemExtent: thumbW + _stripSpacing,
      itemCount: widget.slides.length,
      itemBuilder: (context, i) {
        final hasNote = (widget.notes[_keyAt(i)] ?? '').isNotEmpty;
        // 그룹이 시작되는 썸네일에만 이름 라벨.
        final groups = widget.slideGroups;
        final groupLabel =
            i < groups.length &&
                groups[i] != null &&
                (i == 0 || groups[i - 1] != groups[i])
            ? groups[i]
            : null;
        return Padding(
          padding: const EdgeInsets.only(right: _stripSpacing),
          child: _dragDrop(
            i,
            cs,
            thumbW,
            _foundMark(
              i,
              cs,
              SizedBox(
                width: thumbW,
                child: Listener(
                  onPointerDown: (e) => _thumbPointerDownAt(i, e.buttons),
                  onPointerUp: (_) => _thumbPointerUpAt(i),
                  child: Stack(
                    children: [
                      // 편집 탭의 슬라이드 순서와 같은 썸네일. 우클릭 = 편집·삭제 메뉴.
                      _markedMark(
                        i,
                        cs,
                        _SlideThumbnail(
                          data: _pageDataFor(i),
                          isSelected: i == widget.currentIndex,
                          index: i,
                          chordBadge: _isFirstChordPage(i),
                          formLabels: widget.slides[i].formLabels,
                          onTap: () => _onThumbTap(i),
                          onDoubleTap: () => _onThumbDoubleTap(i),
                          onMenu: (position) => _showThumbMenu(i, position),
                        ),
                      ),
                      if (groupLabel != null)
                        Positioned(
                          top: 0,
                          // 왼쪽은 선택 배지 자리를 비운다.
                          left: _marked.contains(i) ? 22 : 0,
                          right: 0,
                          child: IgnorePointer(
                            child: Container(
                              height: 16,
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(AppRadius.control),
                                ),
                              ),
                              child: Text(
                                groupLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (hasNote)
                        Positioned(
                          top: _marked.contains(i)
                              ? 22
                              : (groupLabel != null ? 19 : 3),
                          left: 3,
                          child: Icon(
                            Icons.sticky_note_2_rounded,
                            size: 12,
                            color: cs.primary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 썸네일 끌기 표지. 옮길 페이지는 부모가 들고 있다.
class _ThumbDrag {
  const _ThumbDrag();
}

/// 발표 보기 썸네일 하나를 끌 수 있고, 다른 썸네일을 그 앞·뒤에 놓을 수 있게 한다.
/// 놓을 자리는 마우스가 썸네일의 왼쪽 절반이면 앞, 오른쪽 절반이면 뒤다(세로 막대로 보여 준다).
class _ThumbDragDrop extends StatefulWidget {
  const _ThumbDragDrop({
    required this.canDrag,
    required this.feedbackBuilder,
    required this.allowBefore,
    required this.onDragStateChanged,
    required this.onDrop,
    required this.child,
  });

  // false 면 끌 수 없다(놓을 자리로만 쓴다). 옮길 페이지는 끌기 시작할 때(onDragStateChanged) 부모가 정한다.
  final bool canDrag;
  final WidgetBuilder feedbackBuilder;
  final bool allowBefore;
  // 끌기 시작·끝. 시작일 때는 끄는 포인터(누른 순간)도 넘긴다 — 손 뗌을 놓쳐 끌기가 멈췄을 때 취소하려고.
  final void Function(bool dragging, PointerDownEvent? pointer)
  onDragStateChanged;
  final void Function(bool after) onDrop;
  final Widget child;

  @override
  State<_ThumbDragDrop> createState() => _ThumbDragDropState();
}

class _ThumbDragDropState extends State<_ThumbDragDrop> {
  // 끌고 있는 것이 이 썸네일 위에 있을 때 놓을 자리. null = 위에 없음.
  bool? _after;
  // 마지막으로 이 썸네일을 누른 포인터. 끌기가 시작되면 부모에 넘긴다.
  PointerDownEvent? _down;

  bool _afterFor(Offset global) {
    if (!widget.allowBefore) return true;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return true;
    return box.globalToLocal(global).dx > box.size.width / 2;
  }

  void _setAfter(bool? after) {
    if (_after != after) setState(() => _after = after);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final target = DragTarget<_ThumbDrag>(
      onMove: (d) => _setAfter(_afterFor(d.offset)),
      onLeave: (_) => _setAfter(null),
      onAcceptWithDetails: (d) {
        final after = _afterFor(d.offset);
        _setAfter(null);
        widget.onDrop(after);
      },
      builder: (context, candidates, rejected) {
        final after = _after;
        if (after == null || candidates.isEmpty) return widget.child;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            widget.child,
            Positioned(
              top: 0,
              bottom: 0,
              left: after ? null : -5,
              right: after ? -5 : null,
              child: IgnorePointer(
                child: Container(
                  width: 4,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    if (!widget.canDrag) return target;
    final draggable = Draggable<_ThumbDrag>(
      data: const _ThumbDrag(),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Transform.translate(
        offset: const Offset(-24, -24),
        child: Builder(builder: widget.feedbackBuilder),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: target),
      onDragStarted: () => widget.onDragStateChanged(true, _down),
      // 끄는 동안 자동 스크롤로 이 썸네일이 목록에서 빠지면 불리지 않는다 —
      // 그래서 목록의 EdgeAutoScroll 이 손을 뗄 때도 끈다.
      onDragEnd: (_) => widget.onDragStateChanged(false, null),
      child: target,
    );
    return Listener(onPointerDown: (e) => _down = e, child: draggable);
  }
}

// 경과 시간만 따로 뗀 이유: 1초마다 setState 를 하면 콘솔 전체(슬라이드 미리보기
// 두 장 + 썸네일 전부)가 매초 다시 그려진다. 시계만 다시 그리게 가둔다.
// 값은 [PresentationTimer] 가 들고 있다(탭을 옮겨도 계속 흘러야 한다). 이 위젯은 1초마다 다시 그리기만 한다.
class _ElapsedClock extends StatefulWidget {
  const _ElapsedClock({required this.isRunning, required this.timer});

  final bool isRunning;
  final PresentationTimer timer;

  @override
  State<_ElapsedClock> createState() => _ElapsedClockState();
}

class _ElapsedClockState extends State<_ElapsedClock> {
  Timer? _ticker;
  late final _targetController = TextEditingController(
    text: widget.timer.targetMinutes.toString(),
  );

  PresentationTimer get _timer => widget.timer;

  @override
  void initState() {
    super.initState();
    // 현재 시각도 보여 주므로 발표 중이 아니어도 돈다.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _targetController.dispose();
    super.dispose();
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final elapsed = _timer.elapsed;
    final target = _timer.target;
    final ratio = target.inSeconds == 0
        ? 0.0
        : (elapsed.inSeconds / target.inSeconds).clamp(0.0, 1.0);
    final over = elapsed > target;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '경과 시간',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
                color: cs.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Tooltip(
              message: '싱어 화면에 시계·경과 시간 표시',
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => setState(
                  () => _timer.setShowOnSinger(!_timer.showOnSinger),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.mic_external_on_rounded,
                        size: 14,
                        color: _timer.showOnSinger
                            ? cs.primary
                            : cs.onSurfaceVariant.withValues(alpha: 0.5),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _timer.showOnSinger ? '싱어 표시' : '싱어 숨김',
                        style: TextStyle(
                          fontSize: 11,
                          color: _timer.showOnSinger
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // 글자 배율이 크면 좁은 칸을 넘는다 — 줄여서 한 줄로.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _fmt(elapsed),
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  height: 1.0,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: over ? cs.error : cs.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  TimeOfDay.now().format(context),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 5,
            backgroundColor: cs.surfaceContainerHighest,
            color: over ? cs.error : cs.primary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            SizedBox(
              width: 52,
              height: 32,
              child: TextField(
                controller: _targetController,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 6),
                  border: OutlineInputBorder(),
                ),
                // 입력하는 즉시 반영한다. 엔터를 안 치고 넘어가면 목표가 옛날 값으로
                // 남아 진행 막대가 엉뚱하게 보인다.
                onChanged: (v) {
                  final n = int.tryParse(v);
                  if (n != null && n > 0) {
                    setState(() => _timer.setTargetMinutes(n));
                  }
                },
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '분',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(
                () => _timer.togglePause(presenting: widget.isRunning),
              ),
              icon: Icon(
                _timer.isPaused
                    ? Icons.play_arrow_rounded
                    : Icons.pause_rounded,
                size: 19,
              ),
              tooltip: _timer.isPaused ? '계속' : '일시정지',
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(_timer.reset),
              icon: const Icon(Icons.restart_alt_rounded, size: 19),
              tooltip: '리셋',
            ),
          ],
        ),
      ],
    );
  }
}

// 이름을 한 줄 입력받는 다이얼로그.
// 컨트롤러를 다이얼로그 자신이 들고 있는 이유: 호출한 쪽에서 `await showDialog` 직후에
// dispose 하면 퇴장 애니메이션이 도는 동안 TextField 가 다시 그려지면서
// "A TextEditingController was used after being disposed" 로 터진다.
class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    this.hintText,
  });

  final String title;
  final String label;
  final String initialValue;
  final String? hintText;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hintText,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: const Text('저장')),
      ],
    );
  }
}

/// 콘티 저장 창. 고른 이름과 덮어쓰기 여부를 돌려준다(취소면 null).
/// Enter·주 버튼은 언제나 '새 콘티로 저장'이다. [saved] 가 있으면 '덮어쓰기' 버튼으로만
/// 그 저장본을 덮어쓰고, 누르면 한 번 더 확인한다(되돌릴 수 없어서). 경고가 있으면 그 버튼을 더 낮춘다.
@visibleForTesting
class SaveContiDialog extends StatefulWidget {
  const SaveContiDialog({
    super.key,
    required this.initialName,
    this.saved,
    this.savedDeleted = false,
    this.savedChanged = false,
    this.missingCount = 0,
  });

  final String initialName;
  final WorshipConti? saved;
  final bool savedDeleted;
  final bool savedChanged;
  final int missingCount;

  @override
  State<SaveContiDialog> createState() => _SaveContiDialogState();
}

class _SaveContiDialogState extends State<SaveContiDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();

  bool get _warned =>
      widget.saved != null && (widget.savedChanged || widget.missingCount > 0);

  void _pop({required bool overwrite}) =>
      Navigator.of(context).pop((name: _name, overwrite: overwrite));

  // Enter 는 저장본이 있어도 새 콘티로 저장한다 — 덮어쓰기는 버튼을 눌렀을 때만.
  void _submit() {
    if (_name.isEmpty) return;
    _pop(overwrite: false);
  }

  Future<void> _confirmOverwrite() async {
    final saved = widget.saved;
    if (saved == null || _name.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('저장본 덮어쓰기'),
        content: Text(
          '「${saved.name}」 저장본을 지금 내용으로 바꿉니다. 되돌릴 수 없습니다.'
          '${_name != saved.name ? '\n저장본 이름도 바뀝니다 → 「$_name」' : ''}',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('덮어쓰기'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) _pop(overwrite: true);
  }

  Widget _notice(IconData icon, String text) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.tertiaryContainer,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 16, color: cs.onTertiaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(fontSize: 12, color: cs.onTertiaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.saved;
    final infoStyle = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final enabled = _name.isNotEmpty;
    return AlertDialog(
      title: const Text('예배 콘티 저장'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '콘티 이름',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              // onSubmitted 가 아니다 — 그쪽은 Enter 를 막아도 입력칸 포커스가 빠진다.
              onEditingComplete: _submit,
            ),
            if (saved != null) ...[
              const SizedBox(height: 12),
              Text(
                '저장본: "${saved.name}" · ${formatContiDate(saved.createdAt)} · '
                '${saved.itemCount}개',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: infoStyle,
              ),
              Text(
                '덮어쓰면 저장본이 지금 내용으로 바뀌고 되돌릴 수 없습니다. '
                '새 콘티로 저장하면 저장본은 그대로 남습니다.',
                style: infoStyle,
              ),
              // Enter 는 새 콘티로 저장이라, 이름이 같으면 같은 이름 콘티가 둘이 된다.
              if (_name == saved.name)
                _notice(
                  Icons.info_outline_rounded,
                  '같은 이름의 콘티가 하나 더 생깁니다. 저장본을 바꾸려면 \'덮어쓰기\'를 누르세요.',
                ),
              if (widget.savedChanged)
                _notice(
                  Icons.warning_amber_rounded,
                  '불러온 뒤 저장본이 바뀌었습니다. 덮어쓰면 그 내용이 사라집니다.',
                ),
              if (widget.missingCount > 0)
                _notice(
                  Icons.warning_amber_rounded,
                  '불러올 때 ${widget.missingCount}개 항목이 빠졌습니다. '
                  '덮어쓰면 저장본에서도 영구히 사라집니다.',
                ),
            ] else if (widget.savedDeleted)
              _notice(
                Icons.info_outline_rounded,
                '불러온 저장본이 지워져 덮어쓸 수 없습니다. 새 콘티로 저장합니다.',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        if (saved == null)
          FilledButton(
            onPressed: enabled ? () => _pop(overwrite: false) : null,
            child: const Text('저장'),
          )
        else ...[
          // 덮어쓰기는 보조 버튼이다. 경고가 있으면 테두리도 없는 버튼으로 더 낮춘다.
          if (_warned)
            TextButton(
              onPressed: enabled ? _confirmOverwrite : null,
              child: const Text('덮어쓰기'),
            )
          else
            OutlinedButton(
              onPressed: enabled ? _confirmOverwrite : null,
              child: const Text('덮어쓰기'),
            ),
          FilledButton(
            onPressed: enabled ? () => _pop(overwrite: false) : null,
            child: const Text('새 콘티로 저장'),
          ),
        ],
      ],
    );
  }
}

// 현재 슬라이드 미리보기 위에 얹는 "관객 화면에 확대해서 보여줄 영역" 상자.
// 안쪽을 끌면 위치가, 오른쪽 아래 손잡이를 끌면 크기가 바뀐다. 빈 곳을 누르면
// 그 지점이 상자 가운데로 온다. 영역 비율은 슬라이드와 같으므로 크기 값 하나로 충분하다.
class _ZoomRegionOverlay extends StatelessWidget {
  const _ZoomRegionOverlay({
    required this.center,
    required this.scale,
    required this.onChanged,
  });

  final Offset center; // 0~1
  final double scale; // 영역 폭 / 슬라이드 폭
  final void Function(Offset center, double scale) onChanged;

  static const double _minScale = 0.12;
  static const double _maxScale = 0.9;
  static const double _handle = 22;

  // 상자가 슬라이드 밖으로 나가지 않게 가운데 좌표를 가둔다.
  Offset _clampCenter(Offset c, double s) {
    final half = s / 2;
    return Offset(c.dx.clamp(half, 1 - half), c.dy.clamp(half, 1 - half));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final boxW = w * scale;
        final boxH = h * scale;
        final left = center.dx * w - boxW / 2;
        final top = center.dy * h - boxH / 2;

        void moveTo(Offset local) {
          onChanged(
            _clampCenter(Offset(local.dx / w, local.dy / h), scale),
            scale,
          );
        }

        return Stack(
          children: [
            // 상자 밖은 어둡게 — 어디가 확대되는지 한눈에 보이게.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => moveTo(d.localPosition),
                child: CustomPaint(
                  painter: _ZoomDimPainter(
                    rect: Rect.fromLTWH(left, top, boxW, boxH),
                    color: Colors.black.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: boxW,
              height: boxH,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => onChanged(
                  _clampCenter(
                    Offset(
                      center.dx + d.delta.dx / w,
                      center.dy + d.delta.dy / h,
                    ),
                    scale,
                  ),
                  scale,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.primary, width: 2),
                  ),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      color: cs.primary,
                      child: Text(
                        '${(1 / scale).toStringAsFixed(1)}x',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: cs.onPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 크기 조절 손잡이
            Positioned(
              left: left + boxW - _handle / 2,
              top: top + boxH - _handle / 2,
              width: _handle,
              height: _handle,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeUpLeftDownRight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) {
                    final next = (scale + d.delta.dx / w * 2).clamp(
                      _minScale,
                      _maxScale,
                    );
                    onChanged(_clampCenter(center, next), next);
                  },
                  child: Center(
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ZoomDimPainter extends CustomPainter {
  const _ZoomDimPainter({required this.rect, required this.color});

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRect(rect),
    );
    canvas.drawPath(outside, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ZoomDimPainter old) =>
      old.rect != rect || old.color != color;
}

/// 누르면 [text] 를 클립보드에 넣고 2초 동안 체크 표시로 바뀌는 작은 버튼.
class _CopyTextButton extends StatefulWidget {
  const _CopyTextButton({required this.text});

  final String text;

  @override
  State<_CopyTextButton> createState() => _CopyTextButtonState();
}

class _CopyTextButtonState extends State<_CopyTextButton> {
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _reset == null ? '주소 복사' : '복사됨',
    icon: Icon(_reset == null ? Icons.copy_rounded : Icons.check, size: 18),
    onPressed: () async {
      await Clipboard.setData(ClipboardData(text: widget.text));
      if (!mounted) return;
      _reset?.cancel();
      setState(() {
        _reset = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _reset = null);
        });
      });
    },
  );
}

/// 휴대폰 싱어 다이얼로그 안의 cloudflared 자동 설치. LibreOffice 와 같은 설치기(winget·Homebrew)를 쓴다.
/// 수십 MB 라 따로 다이얼로그를 띄우지 않고 그 자리에서 진행 상황만 보여 준다.
class _CloudflaredInstallButton extends StatefulWidget {
  const _CloudflaredInstallButton({
    required this.onInstalled,
    required this.onOpenDownloadPage,
  });

  final VoidCallback onInstalled;
  final VoidCallback onOpenDownloadPage;

  @override
  State<_CloudflaredInstallButton> createState() =>
      _CloudflaredInstallButtonState();
}

class _CloudflaredInstallButtonState extends State<_CloudflaredInstallButton> {
  late final _manager = LibreOfficeInstaller.findPackageManager(
    wingetId: 'Cloudflare.cloudflared',
    brewArgs: const ['install', 'cloudflared'],
  );
  // 다이얼로그를 닫았다 다시 열어도 설치를 겹쳐 돌리지 않게 진행 중인 설치는 클래스에 둔다.
  static Future<bool>? _inFlight;
  bool _installing = false;
  bool _failed = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    final running = _inFlight;
    if (running != null) {
      _installing = true;
      _status = '설치하는 중…';
      _await(running);
    }
  }

  void _install(LibreOfficePackageManager manager) {
    setState(() {
      _installing = true;
      _failed = false;
      _status = '${manager.label}로 설치를 시작합니다…';
    });
    final run = _inFlight = LibreOfficeInstaller.install(
      manager,
      tag: 'cloudflared',
      installed: () async => await SingerWebServer.findCloudflared() != null,
      onProgress: (line) {
        if (mounted) setState(() => _status = line);
      },
    );
    run.then((ok) {
      _inFlight = null;
      if (ok) widget.onInstalled(); // 다이얼로그를 닫았어도 터널은 띄운다
    });
    _await(run);
  }

  Future<void> _await(Future<bool> run) async {
    final ok = await run;
    if (mounted) {
      setState(() {
        _installing = false;
        _failed = !ok;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    if (_installing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            _status,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall,
          ),
        ],
      );
    }
    return FutureBuilder<LibreOfficePackageManager?>(
      future: _manager,
      builder: (context, snap) {
        final manager = snap.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_failed)
              Text(
                '설치를 끝내지 못했습니다. 자세한 내용은 로그에 남겼습니다.',
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              )
            else if (snap.connectionState == ConnectionState.done &&
                manager == null)
              Text(
                '이 PC에는 자동 설치 도구(${Platform.isWindows ? 'winget' : 'Homebrew'})가 없습니다. '
                '다운로드 페이지에서 직접 설치해 주세요.',
                style: textTheme.bodySmall,
              ),
            Wrap(
              spacing: 8,
              children: [
                if (manager != null)
                  FilledButton.icon(
                    onPressed: () => _install(manager),
                    icon: const Icon(Icons.download_rounded),
                    label: Text(_failed ? '다시 시도' : '자동 설치'),
                  ),
                TextButton(
                  onPressed: widget.onOpenDownloadPage,
                  child: const Text('다운로드 페이지'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// 동영상·음악·유튜브 페이지 만들기/고치기: 파일(또는 유튜브 주소) + 페이드 인/아웃 시간.
/// 음악 페이지는 재생 중 화면에 띄울 문구도 받는다(빈 페이지 본문 자리).
class _MediaPageDialog extends StatefulWidget {
  const _MediaPageDialog({
    required this.kind,
    required this.videoLibrary,
    required this.initial,
    required this.initialText,
  });

  final MediaKind kind;
  final BackgroundImageLibrary videoLibrary;
  final SlideMedia initial;
  final String initialText;

  @override
  State<_MediaPageDialog> createState() => _MediaPageDialogState();
}

class _MediaPageDialogState extends State<_MediaPageDialog> {
  late String _source = widget.initial.source;
  late double _fadeIn = widget.initial.fadeIn;
  late double _fadeOut = widget.initial.fadeOut;
  late final _urlController = TextEditingController(
    text: widget.kind == MediaKind.youtube ? widget.initial.source : '',
  );
  late final _textController = TextEditingController(text: widget.initialText);

  bool get _isYoutube => widget.kind == MediaKind.youtube;

  String? get _error {
    if (_isYoutube) {
      final url = _urlController.text.trim();
      if (url.isEmpty) return null;
      return youtubeId(url) == null ? '유튜브 영상 주소가 아닙니다' : null;
    }
    if (_source.isEmpty) return null;
    return File(_source).existsSync() ? null : '파일을 찾을 수 없습니다';
  }

  bool get _canSave =>
      _error == null &&
      (_isYoutube ? _urlController.text.trim().isNotEmpty : _source.isNotEmpty);

  @override
  void dispose() {
    _urlController.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    await FilePicker.skipEntitlementsChecks();
    final picked = await FilePicker.pickFiles(
      dialogTitle: widget.kind == MediaKind.video ? '동영상 파일 선택' : '음악 파일 선택',
      type: FileType.custom,
      allowedExtensions: widget.kind == MediaKind.video
          ? BackgroundImageLibrary.videoExtensions
          : _audioExtensions,
    );
    final path = picked?.paths.whereType<String>().firstOrNull;
    if (path != null && mounted) setState(() => _source = path);
  }

  Widget _fadeRow(String label, double value, ValueChanged<double> onChanged) {
    return Row(
      children: [
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(84),
          child: Text(label, maxLines: 1),
        ),
        Expanded(
          child: Slider(
            value: value,
            max: SlideMedia.maxFade,
            divisions: (SlideMedia.maxFade * 2).round(),
            label: '${value.toStringAsFixed(1)}초',
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(48),
          child: Text('${value.toStringAsFixed(1)}초', maxLines: 1),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = switch (widget.kind) {
      MediaKind.video => '동영상 페이지',
      MediaKind.audio => '음악 페이지',
      MediaKind.youtube => '유튜브 페이지',
    };
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isYoutube)
                TextField(
                  controller: _urlController,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: '유튜브 주소',
                    hintText: 'https://www.youtube.com/watch?v=…',
                    helperText:
                        '주소의 시작 위치(t=90)도 따릅니다. 발표 PC 가 인터넷에 연결돼 있어야 합니다.',
                    errorText: _error,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _source.isEmpty ? '파일을 고르세요' : p.basename(_source),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _error != null ? cs.error : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _pick,
                      icon: const Icon(Icons.folder_open_outlined, size: 18),
                      label: const Text('파일 선택'),
                    ),
                  ],
                ),
              if (!_isYoutube && _error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: cs.error, fontSize: 12),
                  ),
                ),
              if (widget.kind == MediaKind.video) ...[
                const SizedBox(height: 12),
                Text(
                  '배경 영상 모음',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                BackgroundImageGallery(
                  library: widget.videoLibrary,
                  selected: _source.isEmpty ? null : _source,
                  showNone: false,
                  onChanged: (path) => setState(() => _source = path ?? ''),
                ),
              ],
              const SizedBox(height: 16),
              _fadeRow('페이드 인', _fadeIn, (v) => setState(() => _fadeIn = v)),
              _fadeRow('페이드 아웃', _fadeOut, (v) => setState(() => _fadeOut = v)),
              Text(
                '페이드 아웃은 다음 페이지로 넘길 때, 끝나기 직전, 발표 보기의 미디어 버튼으로 멈출 때 걸립니다.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              if (widget.kind == MediaKind.audio) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _textController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '화면 문구 (비워도 됩니다)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _canSave
              ? () => Navigator.pop(context, (
                  media: SlideMedia(
                    kind: widget.kind,
                    source: _isYoutube ? _urlController.text.trim() : _source,
                    fadeIn: _fadeIn,
                    fadeOut: _fadeOut,
                  ),
                  text: widget.kind == MediaKind.audio
                      ? _textController.text.trim()
                      : '',
                ))
              : null,
          child: const Text('확인'),
        ),
      ],
    );
  }
}

/// 발표 보기 재생바: 멈춤/재생(페이드) · 10초 앞뒤 · 끌어서 위치 옮기기.
/// 관객 화면에는 아무것도 안 보인다 — 조작만 발표 창 미디어 레이어로 보낸다.
/// 발표 보기 성경 음성 검색 상태 줄: 듣는 중 · 들리는 말 · 마지막에 넣은 구절 + 띄우기/되돌리기.
class _VoiceBar extends StatelessWidget {
  const _VoiceBar({
    required this.voice,
    required this.onShow,
    required this.onUndo,
  });

  static const height = 36.0;

  final ValueListenable<_VoiceState?> voice;
  final VoidCallback onShow;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme.bodySmall;
    return SizedBox(
      height: height,
      child: ValueListenableBuilder<_VoiceState?>(
        valueListenable: voice,
        builder: (context, v, _) {
          if (v == null) return const SizedBox.shrink();
          return Row(
            children: [
              Icon(Icons.fiber_manual_record, size: 10, color: cs.error),
              const SizedBox(width: 6),
              Text('듣는 중 · ${v.version}', style: text),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  v.heard.isNotEmpty ? v.heard : v.message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text?.copyWith(
                    color: v.heard.isNotEmpty
                        ? cs.onSurfaceVariant
                        : v.isError
                        ? cs.error
                        : cs.onSurface,
                  ),
                ),
              ),
              if (v.insertedUids.isNotEmpty) ...[
                TextButton(onPressed: onShow, child: const Text('바로 띄우기')),
                TextButton(onPressed: onUndo, child: const Text('되돌리기')),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _MediaBar extends StatefulWidget {
  const _MediaBar({
    required this.media,
    required this.playback,
    required this.onToggle,
    required this.onSeek,
  });

  static const double height = 44;

  final SlideMedia media;
  final ValueListenable<MediaPlayback?> playback;
  final VoidCallback onToggle;
  final ValueChanged<double> onSeek;

  @override
  State<_MediaBar> createState() => _MediaBarState();
}

class _MediaBarState extends State<_MediaBar> {
  // 끄는 동안의 값. 놓을 때만 보낸다 — 끄는 중에 보내면 소리가 드드득 끊긴다.
  double? _dragging;

  static String _time(double seconds) {
    final s = seconds.isFinite ? seconds.round() : 0;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    final mmss =
        '${m.toString().padLeft(h > 0 ? 2 : 1, '0')}:'
        '${sec.toString().padLeft(2, '0')}';
    return h > 0 ? '$h:$mmss' : mmss;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 슬라이더가 포커스를 가져가면 ←/→ 가 슬라이드 대신 슬라이더를 움직인다(리본과 같은 이유).
    return ExcludeFocus(
      child: SizedBox(
        height: _MediaBar.height,
        child: ValueListenableBuilder<MediaPlayback?>(
          valueListenable: widget.playback,
          builder: (context, state, _) {
            final duration = state?.duration ?? 0;
            final canSeek = duration > 0; // 유튜브 생방송·불러오는 중엔 0
            final position = (_dragging ?? state?.position ?? 0)
                .clamp(0.0, canSeek ? duration : 0.0)
                .toDouble();
            void jump(double delta) => widget.onSeek(
              (position + delta).clamp(0.0, duration).toDouble(),
            );
            return Row(
              children: [
                Icon(
                  SlideRenderView.mediaIcon(widget.media.kind),
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
                IconButton(
                  onPressed: canSeek ? () => jump(-10) : null,
                  icon: const Icon(Icons.replay_10_rounded),
                  tooltip: '10초 뒤로',
                ),
                IconButton(
                  onPressed: state == null ? null : widget.onToggle,
                  icon: Icon(
                    state?.playing == true
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                  ),
                  tooltip: state?.playing == true
                      ? '멈춤 (페이드 아웃 ${widget.media.fadeOut}초)'
                      : '재생 (페이드 인 ${widget.media.fadeIn}초)',
                ),
                IconButton(
                  onPressed: canSeek ? () => jump(10) : null,
                  icon: const Icon(Icons.forward_10_rounded),
                  tooltip: '10초 앞으로',
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    state == null ? '--:--' : _time(position),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: position,
                    max: canSeek ? duration : 1,
                    onChanged: canSeek
                        ? (v) => setState(() => _dragging = v)
                        : null,
                    onChangeEnd: canSeek
                        ? (v) {
                            widget.onSeek(v);
                            // 레이어가 새 위치를 보내오기 전까지 놓은 자리에 둔다.
                            Future.delayed(
                              const Duration(milliseconds: 400),
                              () {
                                if (mounted) setState(() => _dragging = null);
                              },
                            );
                          }
                        : null,
                  ),
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    state == null
                        ? '재생 준비 중'
                        : canSeek
                        ? _time(duration)
                        : '--:--',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
