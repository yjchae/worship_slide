import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../app_colors.dart';

/// 이보다 좁은 줄(들여쓴 뒤 폭)은 첫 줄을 접어 내리고 배지·칩을 줄인다.
const songLineNarrow = 240.0;

/// ⋯ 메뉴 한 줄. null 은 구분선.
typedef ContiSongMenuItem = ({String label, VoidCallback onTap});

/// 콘티 줄·그룹 머리줄 오른쪽 끝의 ⋯ 버튼. 화면 읽기 이름에는 줄 제목([title])이 붙는다.
class ContiMenuButton<T> extends StatelessWidget {
  const ContiMenuButton({
    super.key,
    required this.title,
    required this.tooltip,
    required this.onSelected,
    required this.itemBuilder,
  });

  final String title;
  final String tooltip;
  final ValueChanged<T> onSelected;
  final PopupMenuItemBuilder<T> itemBuilder;

  /// 고르면 그 동작을 바로 하는 줄 메뉴.
  static ContiMenuButton<VoidCallback> of(
    List<ContiSongMenuItem?> menu, {
    required String title,
    String tooltip = '항목 메뉴',
  }) => ContiMenuButton(
    title: title,
    tooltip: tooltip,
    onSelected: (action) => action(),
    itemBuilder: (_) => [
      for (final m in menu)
        if (m == null)
          const PopupMenuDivider()
        else
          PopupMenuItem(value: m.onTap, child: Text(m.label)),
    ],
  );

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    icon: Icon(
      Icons.more_horiz_rounded,
      size: 20,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      semanticLabel: "'$title' $tooltip",
    ),
    tooltip: tooltip,
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      minimumSize: const Size(32, 32),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onSelected: onSelected,
    itemBuilder: itemBuilder,
  );
}

/// 콘티 항목 줄의 첫 줄: 제목([ContiHeadTitle])을 줄여 한 줄에 놓되, 제목이 [_minTitle] 보다
/// 좁아지면 줄이지 않고 뒤 칩을 다음 줄로 내린다.
class ContiHeadLine extends Wrap {
  const ContiHeadLine({super.key, required super.children})
    : super(crossAxisAlignment: WrapCrossAlignment.center);

  @override
  RenderWrap createRenderObject(BuildContext context) => _RenderHeadLine(
    crossAxisAlignment: crossAxisAlignment,
    textDirection: Directionality.of(context),
  );
}

/// [ContiHeadLine] 이 폭을 정하는 제목.
class ContiHeadTitle extends ConstrainedBox {
  ContiHeadTitle({super.key, required Text super.child})
    : super(constraints: const BoxConstraints());

  @override
  RenderConstrainedBox createRenderObject(BuildContext context) =>
      _RenderHeadTitle(additionalConstraints: constraints);
}

class _RenderHeadTitle extends RenderConstrainedBox {
  _RenderHeadTitle({required super.additionalConstraints});
}

class _RenderHeadLine extends RenderWrap {
  _RenderHeadLine({super.crossAxisAlignment, super.textDirection});

  static const _minTitle = 120.0;

  @override
  void performLayout() {
    _RenderHeadTitle? title;
    var before = 0.0, after = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      if (c is _RenderHeadTitle) {
        title = c;
      } else {
        final width = c.getMaxIntrinsicWidth(double.infinity);
        title == null ? before += width : after += width;
      }
    }
    if (title != null) {
      final need = math.min(
        title.child!.getMaxIntrinsicWidth(double.infinity),
        _minTitle,
      );
      final width = [
        constraints.maxWidth - before - after, // 모두 한 줄
        constraints.maxWidth - before, // 뒤 칩은 다음 줄
        constraints.maxWidth, // 앞 태그도 윗줄
      ].firstWhere((w) => w >= need, orElse: () => constraints.maxWidth);
      invokeLayoutCallback<BoxConstraints>(
        (_) => title!.additionalConstraints = BoxConstraints(maxWidth: width),
      );
    }
    super.performLayout();
  }
}

/// 곡 묶음의 접기·펼치기 화살표.
class ContiSongArrow extends StatelessWidget {
  const ContiSongArrow({
    super.key,
    required this.title,
    required this.count,
    required this.expanded,
    required this.onToggle,
    this.focusNode,
  });

  final String title;
  final int count;
  final bool expanded;
  final VoidCallback onToggle;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final action = expanded ? '조각 접기' : '조각 $count개 펼치기';
    return MergeSemantics(
      child: Semantics(
        label: "'$title' $action",
        expanded: expanded,
        child: Tooltip(
          message: action,
          excludeFromSemantics: true,
          child: IconButton(
            focusNode: focusNode,
            icon: Icon(
              expanded
                  ? Icons.expand_more_rounded
                  : Icons.chevron_right_rounded,
              size: 20,
              color: cs.onSurfaceVariant,
            ),
            style: IconButton.styleFrom(
              minimumSize: const Size(24, 32),
              maximumSize: const Size(24, 32),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              hoverColor: cs.surfaceContainerHighest,
            ),
            onPressed: onToggle,
          ),
        ),
      ),
    );
  }
}

/// 콘티 목록의 곡 묶음 줄([arrow] 있음) 또는 펼친 묶음의 조각 줄([arrow] 없음 — 번호·화살표 자리를 비워
/// 글이 곡 제목과 같은 세로선에서 시작한다).
class ContiSongLine extends StatelessWidget {
  const ContiSongLine({
    super.key,
    this.number,
    this.arrow,
    required this.head,
    required this.preview,
    this.form = '',
    required this.title,
    required this.menu,
    required this.selected,
    required this.flash,
    required this.onTap,
    required this.semanticLabel,
  });

  final int? number;
  final Widget? arrow;

  /// 첫 줄(제목·태그·칩). 인자는 좁은 줄([songLineNarrow] 미만)인지.
  final List<Widget> Function(bool narrow) head;
  final String preview;
  final String form;

  /// ⋯ 버튼의 화면 읽기 이름에 붙는 줄 이름.
  final String title;
  final List<ContiSongMenuItem?> menu;
  final bool selected;
  final bool flash;
  final VoidCallback onTap;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget small(String text, double size) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: size, color: cs.onSurfaceVariant),
    );
    return Semantics(
      container: true,
      label: semanticLabel,
      selected: selected,
      child: Material(
        color: selected
            ? cs.secondaryContainer
            : flash
            ? cs.primary.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.control),
          onTap: onTap,
          child: LayoutBuilder(
            builder: (context, box) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: number == null
                          ? null
                          : Center(
                              child: Text(
                                '$number',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                    ),
                    SizedBox(width: 24, child: arrow),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: head(box.maxWidth < songLineNarrow),
                          ),
                          if (preview.isNotEmpty) small(preview, 11),
                          if (form.isNotEmpty) small(form, 12),
                        ],
                      ),
                    ),
                    ContiMenuButton.of(
                      menu,
                      title: title,
                      tooltip: arrow != null ? '곡 메뉴' : '조각 메뉴',
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 조각마다 값이 다를 때의 작은 칩(`조 섞임`·`배경 섞임`).
class SongMixedChip extends StatelessWidget {
  const SongMixedChip(
    this.label, {
    super.key,
    required this.tooltip,
    this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          margin: const EdgeInsets.only(left: 6),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(color: cs.outline),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

/// 조각마다 다른 값을 곡 전체에 하나로 맞추기 전에 묻는다. '계속'이면 true.
Future<bool> confirmMixedSong(
  BuildContext context, {
  required String title,
  required String message,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('계속'),
          ),
        ],
      ),
    ) ??
    false;
