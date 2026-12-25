import 'package:flutter/material.dart';

import '../../../app_colors.dart';

/// 곡 묶음 줄·조각 줄의 폭 기준(들여쓴 뒤 그 줄의 폭). 이보다 좁으면 헌금송·배경 버튼을, 더 좁으면
/// 연필·✕ 까지 ⋯ 메뉴로 접는다.
const songLineWide = 400.0;
const songLineNarrow = 240.0;

/// ⋯ 메뉴 한 줄. null 은 구분선.
typedef ContiSongMenuItem = ({String label, VoidCallback onTap});

/// 줄에 바로 보이는 버튼. [minWidth] 보다 좁은 줄에서는 숨는다(기능은 ⋯ 메뉴에 있다).
typedef ContiSongAction = ({double minWidth, Widget button});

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
    required this.actions,
    required this.menu,
    required this.close,
    required this.handle,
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
  final List<ContiSongAction> actions;
  final List<ContiSongMenuItem?> menu;
  final Widget close;
  final Widget handle;
  final bool selected;
  final bool flash;
  final VoidCallback onTap;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isSong = arrow != null;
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
              final width = box.maxWidth;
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
                            children: head(width < songLineNarrow),
                          ),
                          if (preview.isNotEmpty) small(preview, 11),
                          if (form.isNotEmpty) small(form, 12),
                        ],
                      ),
                    ),
                    for (final a in actions)
                      if (width >= a.minWidth) a.button,
                    if (isSong || width < songLineWide)
                      PopupMenuButton<VoidCallback>(
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                        tooltip: isSong ? '곡 메뉴' : '조각 메뉴',
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(32, 32),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onSelected: (action) => action(),
                        itemBuilder: (_) => [
                          for (final m in menu)
                            if (m == null)
                              const PopupMenuDivider()
                            else
                              PopupMenuItem(
                                value: m.onTap,
                                child: Text(m.label),
                              ),
                        ],
                      ),
                    if (width >= songLineNarrow) close,
                    handle,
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
