import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'slide_page_data.dart';
import 'slide_render_view.dart';
import 'slide_text_layout.dart';

/// 준비 화면 큰 미리보기의 글자를 그 자리에서 고친다. 배경·제목은 평소처럼 그리고, 가사 상자 자리에
/// 같은 글꼴·크기·색의 입력칸을 보이는 언어 블록(본문 → 보조 → 추가 보조)마다 놓는다.
/// 바깥을 누르거나 Esc 면 [onDone] 으로 지금 글을 돌려준다(취소 없음 — 되돌리기는 ⌘/Ctrl+Z).
/// ponytail: 입력칸은 한글을 음절에서 줄바꿈한다(낱말 보호 글자를 넣으면 커서가 어긋난다) — 끝내면 낱말째 감긴다.
class SlideInlineEditor extends StatefulWidget {
  const SlideInlineEditor({
    super.key,
    required this.data,
    required this.onDone,
    this.tapPosition,
  });

  final SlidePageData data;
  final void Function(String main, String sub, String extra) onDone;

  /// 누른 자리(전역 좌표). 그 글자에 커서를 둔다. null 이면 본문 끝.
  final Offset? tapPosition;

  @override
  State<SlideInlineEditor> createState() => _SlideInlineEditorState();
}

class _SlideInlineEditorState extends State<SlideInlineEditor> {
  late final _texts = [
    for (final text in [
      widget.data.mainText,
      widget.data.englishText,
      widget.data.extraText,
    ])
      TextEditingController(text: text),
  ];
  final _focus = [for (var i = 0; i < 3; i++) FocusNode()];
  final _fields = [for (var i = 0; i < 3; i++) GlobalKey()];

  /// 처음에 보이던 블록만 입력칸을 둔다. 고치다 비워도 칸은 남는다.
  late final List<int> _shown = [
    0,
    if (SlideTextLayout.showsSub(widget.data)) 1,
    if (SlideTextLayout.showsExtra(widget.data)) 2,
  ];
  bool _done = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _placeCaret());
  }

  @override
  void dispose() {
    for (final c in _texts) {
      c.dispose();
    }
    for (final f in _focus) {
      f.dispose();
    }
    super.dispose();
  }

  void _placeCaret() {
    if (!mounted) return;
    var field = 0;
    var offset = _texts[0].text.length;
    final tap = widget.tapPosition;
    if (tap != null) {
      var nearest = double.infinity;
      for (final i in _shown) {
        final state = _fields[i].currentState;
        if (state is! TextSelectionGestureDetectorBuilderDelegate) continue;
        final editable = (state as TextSelectionGestureDetectorBuilderDelegate)
            .editableTextKey
            .currentState
            ?.renderEditable;
        if (editable == null) continue;
        final y = editable.globalToLocal(tap).dy;
        final away = y < 0
            ? -y
            : (y > editable.size.height ? y - editable.size.height : 0.0);
        if (away >= nearest) continue;
        nearest = away;
        field = i;
        offset = editable.getPositionForPoint(tap).offset;
      }
    }
    _texts[field].selection = TextSelection.collapsed(offset: offset);
    _focus[field].requestFocus();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone(_texts[0].text, _texts[1].text, _texts[2].text);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _finish},
      // 입력칸과 같은 묶음 — 오른쪽 클릭 메뉴(붙여 넣기 등)는 바깥으로 치지 않는다.
      child: TapRegion(
        groupId: EditableText,
        onTapOutside: (_) => _finish(),
        // F5(발표 시작) 등으로 포커스를 뺏겨도 담는다. 다른 앱에 다녀오는 동안(창 비활성)은 계속 고친다.
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (focused) {
            final app = WidgetsBinding.instance.lifecycleState;
            if (!focused && (app == null || app == AppLifecycleState.resumed)) {
              _finish();
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              SlideRenderView(data: data.withText('', '', '')),
              LayoutBuilder(
                builder: (context, constraints) => ListenableBuilder(
                  listenable: Listenable.merge(_texts),
                  builder: (context, _) => _box(constraints.biggest),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _box(Size size) {
    final data = widget.data;
    final now = data.withText(_texts[0].text, _texts[1].text, _texts[2].text);
    final unit = size.height / SlideTextLayout.slideH;
    final scale = unit / 72 * SlideTextLayout.fitScale(now);
    final box = SlideTextLayout.bodyBox(data);
    final styles = SlideTextLayout.editStyles(data, scale);
    final align = SlideTextLayout.isPanel(data)
        ? TextAlign.left
        : SlideTextLayout.textAlign(data);
    final vertical = SlideTextLayout.bodyAlignment(data);
    return Stack(
      children: [
        Positioned(
          left: box.left * unit,
          top: box.top * unit,
          width: box.width * unit,
          height: box.height * unit,
          child: Align(
            alignment: vertical,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: vertical,
              child: SizedBox(
                width: box.width * unit,
                child: MediaQuery.withNoTextScaling(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (n, i) in _shown.indexed) ...[
                        if (n > 0)
                          SizedBox(
                            height: SlideTextLayout.editGap(data, scale),
                          ),
                        // 앱 강조색(진한 회색)은 어두운 슬라이드에서 안 보인다 — 배경과 늘 구분되는 글자색을 옅게 깐다.
                        TextSelectionTheme(
                          data: TextSelectionThemeData(
                            selectionColor: styles[n].color?.withValues(
                              alpha: 0.4,
                            ),
                          ),
                          child: TextField(
                            key: _fields[i],
                            controller: _texts[i],
                            focusNode: _focus[i],
                            maxLines: null,
                            style: styles[n],
                            strutStyle: StrutStyle.disabled,
                            textAlign: align,
                            cursorColor: styles[n].color,
                            decoration: InputDecoration(
                              isCollapsed: true,
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              hintText: '글자를 입력하세요',
                              hintStyle: styles[n].copyWith(
                                color: styles[n].color?.withValues(alpha: 0.4),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // 고치는 중이라는 표시.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
