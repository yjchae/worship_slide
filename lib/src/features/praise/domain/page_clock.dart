import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

import 'export_style.dart' show colorToHex, tryParseHexColor;

/// 편집 페이지에 넣는 시계·타이머 종류.
enum PageClockKind {
  clock('clock', '시계'),
  countdown('countdown', '카운트다운'),
  until('until', '시각까지 남은 시간'),
  countup('countup', '스톱워치');

  const PageClockKind(this.json, this.label);

  final String json;
  final String label;

  /// 발표 보기에서 멈추고 다시 시작할 수 있는 것(그 페이지가 나갈 때부터 센다).
  bool get isTimer => this == countdown || this == countup;
}

/// 시계·타이머 디자인. 글자 모양(글꼴·색·크기)은 요소가 따로 들고, 여기는 꾸밈만 정한다.
enum PageClockDesign {
  plain('plain', '글자만', Color(0xFFFFFFFF)),
  panel('panel', '둥근 판', Color(0xFF1F2937)),
  cards('cards', '숫자 카드', Color(0xFF1F2937)),
  bar('bar', '진행 막대', Color(0xFFFFB020)),
  ring('ring', '원형 링', Color(0xFFFFB020)),
  dial('dial', '원판', Color(0xFFFF5A4F)),

  /// 1~12 숫자가 있는 바늘 시계. 시계에만 있다(타이머로 바꾸면 [dial]).
  face('face', '숫자판', Color(0xFF1F2937)),
  capsule('capsule', '테두리 캡슐', Color(0xFF38BDF8)),
  segments('segments', '분할 막대', Color(0xFF22C55E)),
  dots('dots', '점선 링', Color(0xFF38BDF8)),
  minimal('minimal', '미니멀 바늘', Color(0xFFFFB020));

  const PageClockDesign(this.json, this.label, this.defaultAccent);

  final String json;
  final String label;
  final Color defaultAccent;

  bool get clockOnly => this == face || this == minimal;

  bool get hasHands => this == dial || clockOnly;

  /// 둥근 디자인은 상자 짧은 변이 지름이라 넓적한 상자에서는 작아진다.
  bool get isRound => hasHands || this == ring || this == dots;
}

/// 어느 순간의 시계·타이머: 보일 글 + 꾸밈이 쓰는 값.
typedef PageClockReading = ({
  String text,

  /// 링·막대·원판이 찬 정도(0~1).
  double fraction,

  /// 0시부터 초(원판 시계 바늘).
  int daySeconds,
});

/// 시계·타이머가 무엇을 보일지. 모양(글꼴·색·크기)은 요소가 따로 든다.
@immutable
class PageClockSpec {
  const PageClockSpec({
    this.kind = PageClockKind.clock,
    this.showSeconds = false,
    this.hour12 = false,
    this.duration = defaultDuration,
    this.target = defaultTarget,
    this.design = PageClockDesign.plain,
    this.accent,
  });

  static const int defaultDuration = 5 * 60;
  static const int defaultTarget = 11 * 60;
  static const int maxDuration = 24 * 3600 - 1;

  final PageClockKind kind;

  /// [PageClockKind.clock] 만: 초까지 보이기 / 오전·오후 12시간제.
  final bool showSeconds;
  final bool hour12;

  /// [PageClockKind.countdown] 의 길이(초).
  final int duration;

  /// [PageClockKind.until] 의 시각(0시부터 분).
  final int target;

  final PageClockDesign design;

  /// 꾸밈 색(판·카드·막대·링·초침). null 이면 디자인 기본색.
  final Color? accent;

  /// 바늘 시계인지.
  bool get isAnalog => kind == PageClockKind.clock && design.hasHands;

  /// 목록·상태 줄에 보일 이름.
  String get label => isAnalog ? '아날로그 시계' : kind.label;

  /// 이 종류에서 [design] 을 부르는 이름.
  String get designLabel =>
      design == PageClockDesign.dial && kind == PageClockKind.clock
      ? '바늘 시계'
      : design.label;

  Color get effectiveAccent => accent ?? design.defaultAccent;

  /// 디자인을 바꾸거나 [resetAccent] 를 지정하면 디자인 기본색으로 돌아간다.
  PageClockSpec copyWith({
    PageClockKind? kind,
    bool? showSeconds,
    bool? hour12,
    int? duration,
    int? target,
    PageClockDesign? design,
    Color? accent,
    bool resetAccent = false,
  }) {
    final nextKind = kind ?? this.kind;
    var nextDesign = design ?? this.design;
    if (nextDesign.clockOnly && nextKind != PageClockKind.clock) {
      nextDesign = PageClockDesign.dial;
    }
    return PageClockSpec(
      kind: nextKind,
      showSeconds: showSeconds ?? this.showSeconds,
      hour12: hour12 ?? this.hour12,
      duration: (duration ?? this.duration).clamp(1, maxDuration),
      target: (target ?? this.target).clamp(0, 24 * 60 - 1),
      design: nextDesign,
      accent: resetAccent
          ? null
          : accent ?? (nextDesign == this.design ? this.accent : null),
    );
  }

  Map<String, dynamic> toJson() => {
    'clock': kind.json,
    if (showSeconds) 'seconds': true,
    if (hour12) 'hour12': true,
    if (kind == PageClockKind.countdown) 'duration': duration,
    if (kind == PageClockKind.until) 'target': target,
    if (design != PageClockDesign.plain) 'design': design.json,
    if (accent case final c?) 'accent': colorToHex(c),
  };

  /// 모르는 종류(새 판이 만든 것)는 null, 모르는 디자인은 글자만. 틀린 숫자는 기본값·범위 안으로.
  static PageClockSpec? fromJson(Map<Object?, Object?> raw) {
    final kind = PageClockKind.values
        .where((k) => k.json == raw['clock'])
        .firstOrNull;
    if (kind == null) return null;
    int? whole(Object? v) => v is num && v.isFinite ? v.toInt() : null;
    return const PageClockSpec().copyWith(
      kind: kind,
      showSeconds: raw['seconds'] == true,
      hour12: raw['hour12'] == true,
      duration: whole(raw['duration']),
      target: whole(raw['target']),
      design: PageClockDesign.values
          .where((d) => d.json == raw['design'])
          .firstOrNull,
      accent: raw['accent'] is String
          ? tryParseHexColor(raw['accent'] as String)
          : null,
    );
  }

  /// 지금 보일 글. [elapsed] = 타이머가 흐른 시간(시계·시각까지는 안 쓴다).
  /// **발표 창 레이어 JS `clockText`(slide_backdrop.dart)와 규칙이 같아야 한다.**
  String text(DateTime now, Duration elapsed) => switch (kind) {
    PageClockKind.clock => _clockText(now),
    PageClockKind.countdown => _span(duration * 1000 - elapsed.inMilliseconds),
    PageClockKind.countup => _span(elapsed.inMilliseconds ~/ 1000 * 1000),
    PageClockKind.until => _span(_untilMs(now)),
  };

  /// 지금 그릴 값. **레이어 JS `reading` 과 규칙이 같아야 한다.**
  PageClockReading read(DateTime now, Duration elapsed) {
    final day = (now.hour * 60 + now.minute) * 60 + now.second;
    int ceil(int ms) => ms <= 0 ? 0 : (ms / 1000).ceil();
    return (
      text: text(now, elapsed),
      fraction: switch (kind) {
        // 1분에 한 바퀴.
        PageClockKind.clock => now.second / 60,
        PageClockKind.countup => elapsed.inSeconds % 60 / 60,
        PageClockKind.countdown =>
          ceil(duration * 1000 - elapsed.inMilliseconds) / duration,
        // 마지막 한 시간 동안 줄어든다.
        PageClockKind.until => math.min(1, ceil(_untilMs(now)) / 3600),
      },
      daySeconds: day,
    );
  }

  String _clockText(DateTime now) {
    final h = hour12 ? (now.hour % 12 == 0 ? 12 : now.hour % 12) : now.hour;
    return '${hour12 ? (now.hour < 12 ? '오전 ' : '오후 ') : ''}'
        '${hour12 ? h : _two(h)}:${_two(now.minute)}'
        '${showSeconds ? ':${_two(now.second)}' : ''}';
  }

  /// 다음 [target] 까지. 12시간 넘게 남았으면 이미 지난 것으로 본다(0) —
  /// 11시 예배 페이지를 11시 5분에 띄웠을 때 23:55:00 이 나오지 않게. 자정을 넘기는 것도 된다.
  int _untilMs(DateTime now) {
    const day = 24 * 3600 * 1000;
    final at =
        ((now.hour * 60 + now.minute) * 60 + now.second) * 1000 +
        now.millisecond;
    final left = (target * 60000 - at) % day;
    return left > day ~/ 2 ? 0 : left;
  }

  /// 남은 시간은 올림(5분이면 05:00 부터 1초 동안 보이고, 00:00 이 되는 순간이 끝).
  static String _span(int ms) {
    final s = ms <= 0 ? 0 : (ms / 1000).ceil();
    final h = s ~/ 3600;
    return '${h > 0 ? '$h:' : ''}${_two(s ~/ 60 % 60)}:${_two(s % 60)}';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// 화면에 나올 수 있는 글자 전부(발표 창에 보낼 글자 그림을 굽는 데 쓴다).
  String get alphabet =>
      '0123456789:${kind == PageClockKind.clock && hour12 ? ' 오전후' : ''}';

  @override
  bool operator ==(Object other) =>
      other is PageClockSpec &&
      other.kind == kind &&
      other.showSeconds == showSeconds &&
      other.hour12 == hour12 &&
      other.duration == duration &&
      other.target == target &&
      other.design == design &&
      other.accent == accent;

  @override
  int get hashCode =>
      Object.hash(kind, showSeconds, hour12, duration, target, design, accent);
}

/// 타이머 하나가 흐른 시간: 쌓인 시간 + 다시 흐르기 시작한 시각(멈춰 있으면 null).
@immutable
class PageTimerRun {
  const PageTimerRun(this.accumulated, this.since);

  final Duration accumulated;
  final DateTime? since;

  bool get isRunning => since != null;

  Duration elapsed(DateTime now) =>
      since == null ? accumulated : accumulated + now.difference(since!);
}

/// 발표 중 페이지 타이머들의 상태. 페이지가 관객 화면에 처음 나갈 때 흐르기 시작하고,
/// 다른 페이지로 갔다 와도 이어서 흐른다(쉬는 시간 타이머가 되돌아가지 않게). 발표를 시작·끝낼 때 비운다.
class PageTimers extends ChangeNotifier {
  PageTimers({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final _runs = <String, PageTimerRun>{};

  /// 아직 안 나간 타이머는 null.
  PageTimerRun? operator [](String key) => _runs[key];

  Duration elapsed(String key) => _runs[key]?.elapsed(_now()) ?? Duration.zero;

  /// 처음 나가는 타이머만 흐르게 한다.
  void ensureStarted(Iterable<String> keys) {
    final fresh = keys.where((k) => !_runs.containsKey(k)).toList();
    if (fresh.isEmpty) return;
    final now = _now();
    for (final k in fresh) {
      _runs[k] = PageTimerRun(Duration.zero, now);
    }
    notifyListeners();
  }

  void setRunning(Iterable<String> keys, bool running) {
    final now = _now();
    for (final k in keys) {
      final run = _runs[k] ?? const PageTimerRun(Duration.zero, null);
      if (run.isRunning == running) continue;
      _runs[k] = PageTimerRun(run.elapsed(now), running ? now : null);
    }
    notifyListeners();
  }

  /// 0부터 다시. 멈춰 있던 것은 멈춘 채로.
  void restart(Iterable<String> keys) {
    final now = _now();
    for (final k in keys) {
      final running = _runs[k]?.isRunning ?? true;
      _runs[k] = PageTimerRun(Duration.zero, running ? now : null);
    }
    notifyListeners();
  }

  void clear() {
    if (_runs.isEmpty) return;
    _runs.clear();
    notifyListeners();
  }
}
