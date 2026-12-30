import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/page_clock.dart';
import '../domain/page_element.dart';
import '../domain/shape_geometry.dart';
import 'page_canvas.dart';
import 'page_clock_fields.dart';
import 'page_rich_text.dart';
import 'style_fields.dart';

// 슬라이드 편집 창 리본과 위치·크기 입력. 편집 상태는 PageEditorDialog가 관리한다.

double _ribbonTextGrowth(BuildContext context) =>
    (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0, 14);

/// 좁은 창에서도 숨은 도구를 스크롤바로 찾을 수 있게 한다.
class _RibbonStrip extends StatefulWidget {
  const _RibbonStrip({super.key, required this.children, this.height = 44});

  final List<Widget> children;
  final double? height;

  @override
  State<_RibbonStrip> createState() => _RibbonStripState();
}

class _RibbonStripState extends State<_RibbonStrip> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height == null
        ? null
        : widget.height! + _ribbonTextGrowth(context),
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        thickness: 4,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(
            10,
            widget.height == null ? 4 : 0,
            10,
            4,
          ),
          child: Row(children: widget.children),
        ),
      ),
    ),
  );
}

/// 리본과 속성 패널의 선택 상태를 같은 모양으로 표시한다.
class PageEditorTab extends StatelessWidget {
  const PageEditorTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Semantics(
      selected: selected,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? cs.secondary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: selected ? cs.onSurface : cs.onSurfaceVariant,
            backgroundColor: selected ? cs.secondaryContainer : null,
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(5)),
            ),
            textStyle: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

Widget _divider(ColorScheme cs) => SizedBox(
  height: 22,
  child: VerticalDivider(width: 13, color: cs.outlineVariant),
);

/// 맞춤 6가지(하나면 슬라이드 기준, 여럿이면 고른 범위 기준).
enum PageAlign {
  left('왼쪽 맞춤', Icons.align_horizontal_left_rounded),
  center('가운데 맞춤', Icons.align_horizontal_center_rounded),
  right('오른쪽 맞춤', Icons.align_horizontal_right_rounded),
  top('위쪽 맞춤', Icons.align_vertical_top_rounded),
  middle('중간 맞춤', Icons.align_vertical_center_rounded),
  bottom('아래쪽 맞춤', Icons.align_vertical_bottom_rounded);

  const PageAlign(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// '도형 ▾' 의 말풍선 구역(정의 이름, 메뉴 순서).
const pageCalloutPresets = [
  'wedgeRectCallout',
  'wedgeRoundRectCallout',
  'wedgeEllipseCallout',
  'cloudCallout',
];

/// '도형 ▾' 의 구름·별 구역(작은 그림 격자).
const pageCloudStarPresets = [
  'cloud',
  'star4',
  'star5',
  'star6',
  'star8',
  'star10',
  'star12',
  'star16',
  'star24',
  'star32',
];

/// '도형 ▾' 의 기본 도형 격자(사각형·타원 등 [PageShapeKind] 다음, 3차).
const pageBasicPresets = [
  'triangle',
  'rtTriangle',
  'diamond',
  'parallelogram',
  'trapezoid',
  'pentagon',
  'hexagon',
  'octagon',
  'plus',
  'frame',
  'donut',
  'can',
  'cube',
  'heart',
  'sun',
  'moon',
  'lightningBolt',
  'snip1Rect',
  'round1Rect',
  'round2SameRect',
  'plaque',
];

/// '도형 ▾' 의 블록 화살표 격자.
const pageArrowPresets = [
  'rightArrow',
  'leftArrow',
  'upArrow',
  'downArrow',
  'leftRightArrow',
  'upDownArrow',
  'chevron',
  'homePlate',
];

/// '도형 ▾' 의 순서도 격자.
const pageFlowPresets = [
  'flowChartProcess',
  'flowChartAlternateProcess',
  'flowChartDecision',
  'flowChartInputOutput',
  'flowChartPredefinedProcess',
  'flowChartDocument',
  'flowChartTerminator',
  'flowChartPreparation',
  'flowChartManualInput',
  'flowChartConnector',
];

/// '도형 ▾' 의 연결선(채우기 없는 열린 경로) 격자.
const pageConnectorPresets = ['bentConnector3', 'curvedConnector3'];

/// 격자 칸 아래 짧은 이름.
String _gridLabel(String name) {
  final label = PageGeometry.presetLabels[name] ?? name;
  return label.replaceFirst('별 ', '').replaceFirst('순서도 ', '');
}

/// 정의에 있는 이름만 메뉴에 낸다(아직 못 읽었거나 없는 이름은 못 그리니 넣지 않게).
bool _presetAvailable(String name) => PresetShapes.contains(name);

/// 특수 모양 작은 그림(메뉴용). 실제 정의로 외곽선만 그린다 — 정의가 없으면 빈칸.
class ShapeThumb extends StatelessWidget {
  const ShapeThumb(this.preset, {super.key, this.size = 20, this.color});

  final String preset;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _ShapeThumbPainter(
        preset,
        color ?? Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _ShapeThumbPainter extends CustomPainter {
  const _ShapeThumbPainter(this.preset, this.color);

  final String preset;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final def = PresetShapes.preset(preset);
    if (def == null) return;
    // 말풍선은 꼬리가 칸 안에 들게 몸통을 작게(위쪽 왼쪽에 붙여) 잡는다.
    final callout = preset.endsWith('Callout');
    final box = callout
        ? Rect.fromLTWH(
            size.width * 0.14,
            size.height * 0.1,
            size.width * 0.78,
            size.height * 0.52,
          )
        : Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height - 3);
    final o = evaluateShape(def, box.size);
    if (o == null) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    canvas.save();
    canvas.translate(box.left, box.top);
    for (final p in o.paths) {
      canvas.drawPath(p.path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShapeThumbPainter old) =>
      old.preset != preset || old.color != color;
}

/// '도형 ▾' 갤러리 한 칸(아이콘 + 짧은 이름). [value] = [PageShapeKind] 또는 정의 이름.
class _ShapeCell extends StatelessWidget {
  const _ShapeCell({
    required this.value,
    required this.label,
    required this.thumb,
    required this.onPick,
  });

  final Object value;
  final String label;
  final Widget thumb;
  final ValueChanged<Object> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        key: ValueKey(switch (value) {
          final PageShapeKind k => 'page-shape-${k.name}',
          _ => 'page-geom-$value',
        }),
        borderRadius: BorderRadius.circular(6),
        onTap: () => onPick(value),
        child: SizedBox(
          width: 52,
          height: 50,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              thumb,
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// '도형 ▾': PowerPoint 처럼 넓은 갤러리 한 장 — 선 / 기본 도형 / 블록 화살표 / 순서도 / 말풍선 / 구름·별.
/// 고르면 [onPick] 에 [PageShapeKind](기본 도형) 이나 정의 이름(String)이 온다(편집 창이 '끌어서 그리기'로 들어간다).
/// 정의를 못 읽은 이름은 숨긴다.
class _ShapeMenuButton extends StatefulWidget {
  const _ShapeMenuButton({
    required this.cs,
    required this.onPick,
    this.label = '도형',
    this.tooltip = '도형 넣기',
    this.icon = Icons.category_outlined,
    this.only,
  });

  final ColorScheme cs;
  final ValueChanged<Object> onPick;
  final String label;
  final String tooltip;
  final IconData icon;

  /// '모양 바꾸기': true = 선 묶음만, false = 선 빼고 면 도형만, null = 전부(넣기).
  final bool? only;

  @override
  State<_ShapeMenuButton> createState() => _ShapeMenuButtonState();
}

class _ShapeMenuButtonState extends State<_ShapeMenuButton> {
  final _menu = MenuController();

  void _pick(Object v) {
    _menu.close();
    widget.onPick(v);
  }

  Widget _section(String title, List<Widget> cells) {
    final cs = widget.cs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Wrap(children: cells),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = widget.cs;
    List<String> have(List<String> names) =>
        names.where(_presetAvailable).toList();
    Widget kindCell(PageShapeKind k) => _ShapeCell(
      value: k,
      label: k.label,
      thumb: Icon(pageShapeIcon(k), size: 22, color: cs.onSurface),
      onPick: _pick,
    );
    Widget geomCell(String name, {bool full = false}) => _ShapeCell(
      value: name,
      label: full
          ? (PageGeometry.presetLabels[name] ?? name)
          : _gridLabel(name),
      thumb: ShapeThumb(name, size: 22),
      onPick: _pick,
    );
    final lines = [PageShapeKind.line, PageShapeKind.arrow];
    final all = <(String, List<Widget>)>[
      (
        '선·연결선',
        [
          for (final k in lines) kindCell(k),
          for (final n in have(pageConnectorPresets)) geomCell(n),
        ],
      ),
      (
        '기본 도형',
        [
          for (final k in PageShapeKind.values)
            if (!lines.contains(k)) kindCell(k),
          for (final n in have(pageBasicPresets)) geomCell(n),
        ],
      ),
      ('블록 화살표', [for (final n in have(pageArrowPresets)) geomCell(n)]),
      ('순서도', [for (final n in have(pageFlowPresets)) geomCell(n)]),
      (
        '말풍선',
        [for (final n in have(pageCalloutPresets)) geomCell(n, full: true)],
      ),
      ('구름·별', [for (final n in have(pageCloudStarPresets)) geomCell(n)]),
    ];
    final sections = switch (widget.only) {
      null => all,
      true => all.take(1).toList(),
      false => all.skip(1).toList(),
    };
    return MenuAnchor(
      controller: _menu,
      menuChildren: [
        ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 52 * 11 + 20,
            maxHeight: 640,
          ),
          child: SingleChildScrollView(
            primary: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (title, cells) in sections)
                    if (cells.isNotEmpty) _section(title, cells),
                ],
              ),
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => _menuAnchorButton(
        cs,
        controller,
        icon: widget.icon,
        label: widget.label,
        tooltip: widget.tooltip,
      ),
    );
  }
}

/// [MenuAnchor] 를 여닫는 리본 버튼(도형 ▾ · 표 ▾).
Widget _menuAnchorButton(
  ColorScheme cs,
  MenuController controller, {
  required IconData icon,
  required String label,
  required String tooltip,
}) => Tooltip(
  message: tooltip,
  child: InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: () => controller.isOpen ? controller.close() : controller.open(),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: cs.onSurface),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(color: cs.onSurface)),
          Icon(Icons.arrow_drop_down_rounded, size: 18, color: cs.onSurface),
        ],
      ),
    ),
  ),
);

/// '표 ▾': PowerPoint 처럼 격자에 마우스를 올려 크기를 정하고 누르면 그 행·열 수로 넣는다.
class _TableMenuButton extends StatefulWidget {
  const _TableMenuButton({required this.cs, required this.onPick});

  final ColorScheme cs;
  final void Function(int rows, int cols) onPick;

  static const maxRows = 10;
  static const maxCols = 8;

  @override
  State<_TableMenuButton> createState() => _TableMenuButtonState();
}

class _TableMenuButtonState extends State<_TableMenuButton> {
  final _menu = MenuController();
  int _rows = 0, _cols = 0;

  void _show(int rows, int cols) => setState(() {
    _rows = rows;
    _cols = cols;
  });

  Widget _cell(int rows, int cols) {
    final cs = widget.cs;
    final on = rows <= _rows && cols <= _cols;
    return Semantics(
      label: '$rows행 $cols열 표',
      button: true,
      child: InkWell(
        key: ValueKey('page-table-$rows-$cols'),
        onHover: (over) => over ? _show(rows, cols) : null,
        onFocusChange: (over) => over ? _show(rows, cols) : null,
        onTap: () {
          _menu.close();
          widget.onPick(rows, cols);
        },
        // 칸 사이 틈도 누를 수 있게 틈은 칸 안쪽에 둔다.
        child: Padding(
          padding: const EdgeInsets.all(1.5),
          child: Container(
            width: 21,
            height: 21,
            decoration: BoxDecoration(
              color: on ? cs.secondaryContainer : cs.surface,
              border: Border.all(color: on ? cs.secondary : cs.outline),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = widget.cs;
    return MenuAnchor(
      controller: _menu,
      onOpen: () => _show(0, 0),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _rows == 0 ? '표 크기 고르기' : '$_rows행 × $_cols열',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              for (var r = 1; r <= _TableMenuButton.maxRows; r++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var c = 1; c <= _TableMenuButton.maxCols; c++)
                      _cell(r, c),
                  ],
                ),
            ],
          ),
        ),
      ],
      builder: (context, controller, _) => _menuAnchorButton(
        cs,
        controller,
        icon: Icons.table_chart_outlined,
        label: '표',
        tooltip: '표 넣기',
      ),
    );
  }
}

/// 리본 '도형 ▾' 메뉴 아이콘.
IconData pageShapeIcon(PageShapeKind kind) => switch (kind) {
  PageShapeKind.rect => Icons.crop_square_rounded,
  PageShapeKind.roundRect => Icons.check_box_outline_blank_rounded,
  PageShapeKind.ellipse => Icons.circle_outlined,
  PageShapeKind.line => Icons.horizontal_rule_rounded,
  PageShapeKind.arrow => Icons.arrow_right_alt_rounded,
};

/// 글자 라벨 + ▾ 메뉴 버튼(도형·맞춤). 비활성이면 [onSelected] 가 null.
Widget _menuButton<T extends Object>({
  required ColorScheme cs,
  required IconData icon,
  required String label,
  required String tooltip,
  required String header,
  required List<(T?, IconData, String)?> items,
  required ValueChanged<T>? onSelected,
}) {
  final enabled = onSelected != null;
  final ink = enabled ? cs.onSurface : cs.onSurface.withValues(alpha: 0.38);
  return PopupMenuButton<T>(
    tooltip: tooltip,
    enabled: enabled,
    onSelected: onSelected,
    itemBuilder: (_) => [
      PopupMenuItem<T>(
        enabled: false,
        height: 32,
        child: Text(
          header,
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
      ),
      for (final item in items)
        if (item case (final value, final icon, final text))
          PopupMenuItem<T>(
            value: value,
            enabled: value != null,
            child: Row(
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: 10),
                Flexible(child: Text(text)),
              ],
            ),
          )
        else
          const PopupMenuDivider(),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: ink),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(color: ink)),
          Icon(Icons.arrow_drop_down_rounded, size: 18, color: ink),
        ],
      ),
    ),
  );
}

/// 삽입·편집·배치 도구.
/// 누를 수 없으면 콜백이 null.
class PageInsertRow extends StatelessWidget {
  const PageInsertRow({
    super.key,
    required this.isMac,
    required this.pasting,
    required this.onPickImage,
    required this.onPaste,
    required this.onAddText,
    required this.onPickShape,
    required this.onAddTable,
    required this.onAddClock,
    this.alignCount = 0,
    this.onAlign,
    this.onDuplicate,
    this.onDelete,
    this.onToFront,
    this.onForward,
    this.onBackward,
    this.onToBack,
  });

  final bool isMac;
  final bool pasting;
  final VoidCallback onPickImage;
  final VoidCallback onPaste;
  final VoidCallback onAddText;

  /// '도형 ▾' 에서 고른 것 — [PageShapeKind](기본 도형) 또는 정의 이름(특수 모양). 편집 창은 끌어서 그리기로 들어간다.
  final ValueChanged<Object> onPickShape;

  /// '표 ▾' 격자에서 고른 행·열 수.
  final void Function(int rows, int cols) onAddTable;

  /// '시계 ▾' 에서 고른 것(종류와 아날로그 여부만 쓴다).
  final ValueChanged<PageClockSpec> onAddClock;

  /// 고른 요소 수(맞춤 메뉴 머리 — 1 이면 '슬라이드 기준').
  final int alignCount;
  final ValueChanged<PageAlign>? onAlign;
  final VoidCallback? onDuplicate;
  final VoidCallback? onDelete;
  final VoidCallback? onToFront;
  final VoidCallback? onForward;
  final VoidCallback? onBackward;
  final VoidCallback? onToBack;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mod = isMac ? '⌘' : 'Ctrl+';
    final shift = isMac ? '⇧' : 'Shift+';
    Widget labeled(
      IconData icon,
      String label,
      String tooltip,
      VoidCallback? onPressed,
    ) => Tooltip(
      message: tooltip,
      child: TextButton.icon(
        icon: Icon(icon, size: 18),
        label: Text(label),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: cs.onSurface,
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 7),
        ),
      ),
    );

    Widget group(String label, List<Widget> tools) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: tools),
        Text(label, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      ],
    );

    final layers = <(VoidCallback?, IconData, String)>[
      (onToFront, Icons.flip_to_front_outlined, '맨 앞으로 ($mod$shift])'),
      (onForward, Icons.arrow_upward_rounded, '앞으로 ($mod])'),
      (onBackward, Icons.arrow_downward_rounded, '뒤로 ($mod[)'),
      (onToBack, Icons.flip_to_back_outlined, '맨 뒤로 ($mod$shift[)'),
    ];
    return _RibbonStrip(
      height: null,
      children: [
        group('삽입', [
          labeled(
            Icons.add_photo_alternate_outlined,
            '그림',
            '그림 추가 (파일)',
            onPickImage,
          ),
          labeled(
            Icons.text_fields_rounded,
            '글 상자',
            '글 상자 추가 (고른 글 상자와 같은 글꼴·색)',
            onAddText,
          ),
          _ShapeMenuButton(cs: cs, onPick: onPickShape),
          _TableMenuButton(cs: cs, onPick: onAddTable),
          _menuButton<PageClockSpec>(
            cs: cs,
            icon: Icons.schedule_rounded,
            label: '시계',
            tooltip: '시계·타이머 추가 (관객 화면에서 흐릅니다)',
            header: '시계·타이머',
            items: [
              for (final (spec, label) in const [
                (PageClockSpec(), '디지털 시계'),
                (PageClockSpec(design: PageClockDesign.face), '아날로그 시계'),
                (PageClockSpec(kind: PageClockKind.countdown), '카운트다운'),
                (PageClockSpec(kind: PageClockKind.until), '시각까지 남은 시간'),
                (PageClockSpec(kind: PageClockKind.countup), '스톱워치'),
              ])
                (spec, pageClockIcon(spec), label),
            ],
            onSelected: onAddClock,
          ),
        ]),
        _divider(cs),
        group('편집', [
          labeled(
            Icons.content_paste_rounded,
            '붙여 넣기',
            '붙여 넣기 (⌘V / Ctrl+V)',
            pasting ? null : onPaste,
          ),
          labeled(Icons.copy_all_outlined, '복제', '복제 (${mod}D)', onDuplicate),
          labeled(Icons.delete_outline_rounded, '삭제', '삭제 (Delete)', onDelete),
        ]),
        _divider(cs),
        group('배치', [
          _menuButton<PageAlign>(
            cs: cs,
            icon: Icons.align_horizontal_center_rounded,
            label: '맞춤',
            tooltip: '맞춤',
            header: alignCount > 1 ? '고른 요소 $alignCount개 기준' : '슬라이드 기준',
            items: [
              for (final a in PageAlign.values) ...[
                if (a == PageAlign.top) null,
                (a, a.icon, a.label),
              ],
            ],
            onSelected: onAlign,
          ),
          _menuButton<VoidCallback>(
            cs: cs,
            icon: Icons.layers_outlined,
            label: '순서',
            tooltip: '쌓인 순서 변경',
            header: '요소 쌓인 순서',
            items: layers,
            onSelected: layers.any((item) => item.$1 != null)
                ? (run) => run()
                : null,
          ),
        ]),
      ],
    );
  }
}

/// 줄 2 '도형 서식' 앞부분에 보일 값(고른 첫 도형). [holdsText] = 고른 도형 중 글을 담는 것이 있음(선·화살표뿐이면 false).
typedef PageShapeFormat = ({
  Color? fill,
  double fillAlpha,
  Color? stroke,
  double strokeWidth,
  PageVAlign valign,
  bool holdsText,
  PageGradient? gradient,
  String? dash,
  bool shadow,
  bool openLine,
  PageLineEnd headEnd,
  PageLineEnd tailEnd,

  /// 표를 골랐을 때만. cell = 칸 하나를 편집 중(테두리는 표 전체에만 있어 잠근다),
  /// mixed = 칸·선마다 값이 다른 서식 키.
  ({bool cell, Set<String> mixed})? table,
});

/// 그라데이션 방향 메뉴(키 → 이름·아이콘).
const pageGradientModes = <(String, String, IconData)>[
  ('down', '위 → 아래', Icons.south_rounded),
  ('right', '왼쪽 → 오른쪽', Icons.east_rounded),
  ('diag', '대각선', Icons.south_east_rounded),
  ('radial', '가운데 → 바깥', Icons.blur_circular_rounded),
];

/// 테두리 두께 목록(pt, 540pt 기준).
const pageStrokeWidths = <double>[1, 2, 3, 4, 6, 8, 12, 16, 24];

/// 글자 서식 또는 고른 도형·표의 모양 서식.
/// 누르면 [onFormat](키, 값): font(String) · size(double) · step(+1/-1) · bold/italic/underline/strike(bool)
/// · color(Color) · align(TextAlign) · list('bullet'|'ordered'|null) · clear(null).
class PageFormatRow extends StatefulWidget {
  const PageFormatRow({
    super.key,
    required this.isMac,
    required this.format,
    required this.appearance,
    required this.colors,
    required this.onFormat,
    this.shape,
    this.onShape,
  });

  final bool isMac;
  final PageTextFormat? format;
  final bool appearance;

  /// 도형 서식(고른 것이 도형일 때). 누르면 [onShape](키, 값): fill(Color?) · fill_alpha(double, 끌기 시작에
  /// 'begin') · stroke(Color?) · stroke_width(double) · valign(PageVAlign).
  final PageShapeFormat? shape;
  final void Function(String key, Object? value)? onShape;

  /// 글자 색 창의 견본.
  final List<Color> colors;
  final void Function(String key, Object? value) onFormat;

  @override
  State<PageFormatRow> createState() => _PageFormatRowState();
}

class _PageFormatRowState extends State<PageFormatRow> {
  final _size = TextEditingController();
  final _sizeFocus = FocusNode(debugLabel: 'page-ribbon-size');

  @override
  void initState() {
    super.initState();
    _syncSize();
    _sizeFocus.addListener(() {
      if (!_sizeFocus.hasFocus) _syncSize();
    });
  }

  @override
  void didUpdateWidget(PageFormatRow old) {
    super.didUpdateWidget(old);
    if (!_sizeFocus.hasFocus) _syncSize();
  }

  void _syncSize() {
    final size = widget.format?.size;
    _size.text = size == null ? '' : _sizeText(size);
  }

  static String _sizeText(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  @override
  void dispose() {
    _size.dispose();
    _sizeFocus.dispose();
    super.dispose();
  }

  void _submitSize(String v) {
    final n = double.tryParse(v.trim());
    if (n == null || !n.isFinite || n <= 0) {
      _syncSize();
      return;
    }
    widget.onFormat(
      'size',
      n.clamp(PageTextElement.minFontSize, PageTextElement.maxFontSize),
    );
  }

  Future<void> _pickGradientEnd(
    BuildContext context,
    PageShapeFormat sh,
  ) async {
    final g = sh.gradient;
    if (g == null) return;
    final picked = await showDialog<Color>(
      context: context,
      builder: (_) => HexColorDialog(
        title: '그라데이션 끝 색',
        initialColor: g.stops.last.$2.withValues(alpha: 1),
        colors: widget.colors,
        inputFormatter: hexInputFormatter,
      ),
    );
    if (picked != null) widget.onShape?.call('gradient_end', picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = widget.format;
    final sh = widget.shape;
    final mod = widget.isMac ? '⌘' : 'Ctrl+';
    void send(String key, Object? value) => widget.onFormat(key, value);
    void shape(String key, Object? value) => widget.onShape?.call(key, value);
    final body = sh != null && sh.holdsText;
    final table = sh?.table;
    bool mixed(String key) => table?.mixed.contains(key) ?? false;
    String mixedTip(String tip, bool on) => on ? '$tip (여러 값)' : tip;

    Widget toggle(
      IconData icon,
      String tooltip,
      bool selected,
      VoidCallback? onPressed,
    ) => IconButton(
      icon: Icon(icon, size: 18),
      tooltip: tooltip,
      isSelected: selected,
      style: IconButton.styleFrom(
        backgroundColor: selected ? cs.secondaryContainer : null,
        minimumSize: const Size.square(32),
        padding: const EdgeInsets.all(6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        foregroundColor: selected ? cs.onSecondaryContainer : null,
      ),
      onPressed: onPressed,
    );
    return _RibbonStrip(
      key: ValueKey(widget.appearance),
      children: [
        if (widget.appearance && sh != null) ...[
          // 모양 바꾸기: 자리·서식·글은 그대로(선 ↔ 면 도형은 안 바뀐다).
          if (table == null)
            _ShapeMenuButton(
              cs: cs,
              label: '모양',
              tooltip: '모양 바꾸기 (자리·서식·글 유지)',
              icon: Icons.swap_horiz_rounded,
              only: sh.openLine,
              onPick: (v) => shape('shape', v),
            ),
          _ColorButton(
            tooltip: mixedTip('채우기 색', mixed('fill')),
            icon: Icons.format_color_fill_rounded,
            noneLabel: '채우기 없음',
            color: mixed('fill') ? null : sh.fill,
            enabled: body,
            colors: widget.colors,
            onSelected: (c) => shape('fill', c),
          ),
          Tooltip(
            message: '투명도',
            child: Semantics(
              label: '투명도',
              value: mixed('fill_alpha')
                  ? '여러 값'
                  : '${((1 - sh.fillAlpha) * 100).round()}%',
              child: SizedBox(
                width: 96,
                child: Slider(
                  value: 1 - sh.fillAlpha,
                  onChangeStart: body && sh.fill != null
                      ? (_) => shape('begin', null)
                      : null,
                  onChanged: body && sh.fill != null
                      ? (v) => shape('fill_alpha', 1 - v)
                      : null,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 36,
            child: Text(
              mixed('fill_alpha')
                  ? '–'
                  : '${((1 - sh.fillAlpha) * 100).round()}%',
              style: TextStyle(
                fontSize: 12,
                color: body ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
          PopupMenuButton<Object>(
            tooltip: '그라데이션',
            enabled: body,
            onSelected: (v) => v == 'end'
                ? _pickGradientEnd(context, sh)
                : shape('gradient', v),
            itemBuilder: (_) => [
              for (final (key, label, icon) in pageGradientModes)
                PopupMenuItem<Object>(
                  value: key,
                  child: Row(
                    children: [
                      Icon(icon, size: 18),
                      const SizedBox(width: 10),
                      Text(label),
                    ],
                  ),
                ),
              const PopupMenuDivider(),
              PopupMenuItem<Object>(
                value: 'end',
                enabled: sh.gradient != null,
                child: const Text('끝 색 고르기…'),
              ),
              PopupMenuItem<Object>(
                value: 'off',
                enabled: sh.gradient != null,
                child: const Text('그라데이션 없음'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.gradient_rounded,
                size: 20,
                color: !body
                    ? cs.onSurface.withValues(alpha: 0.38)
                    : sh.gradient != null
                    ? cs.primary
                    : cs.onSurface,
              ),
            ),
          ),
          _ColorButton(
            tooltip: mixedTip('테두리 색', mixed('stroke')),
            icon: Icons.border_color_outlined,
            noneLabel: '테두리 없음',
            color: mixed('stroke') ? null : sh.stroke,
            enabled: true,
            colors: widget.colors,
            onSelected: (c) => shape('stroke', c),
          ),
          PopupMenuButton<double>(
            tooltip: '테두리 두께',
            enabled: sh.stroke != null,
            onSelected: (v) => shape('stroke_width', v),
            itemBuilder: (_) => [
              for (final w in pageStrokeWidths)
                PopupMenuItem(value: w, child: Text('${_sizeText(w)}pt')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                mixed('stroke_width')
                    ? '– ▾'
                    : '${_sizeText(sh.strokeWidth)}pt ▾',
                style: TextStyle(
                  fontSize: 13,
                  color: sh.stroke != null
                      ? cs.onSurface
                      : cs.onSurface.withValues(alpha: 0.38),
                ),
              ),
            ),
          ),
          if (table == null)
            PopupMenuButton<String>(
              tooltip: '선 모양',
              enabled: sh.stroke != null,
              onSelected: (v) => shape('dash', v.isEmpty ? null : v),
              itemBuilder: (_) => [
                for (final (key, label) in [
                  ('', '실선'),
                  for (final MapEntry(:key, :value) in pageDashLabels.entries)
                    (key, value),
                ])
                  PopupMenuItem(
                    value: key,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 48,
                          height: 12,
                          child: CustomPaint(
                            painter: _DashSamplePainter(
                              key.isEmpty ? null : key,
                              cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(label),
                      ],
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  Icons.line_style_rounded,
                  size: 20,
                  color: sh.stroke != null
                      ? (sh.dash != null ? cs.primary : cs.onSurface)
                      : cs.onSurface.withValues(alpha: 0.38),
                ),
              ),
            ),
          if (sh.openLine) ...[
            for (final (key, tip, value) in [
              ('head_end', '시작 모양', sh.headEnd),
              ('tail_end', '끝 모양', sh.tailEnd),
            ])
              PopupMenuButton<PageLineEnd>(
                tooltip: tip,
                onSelected: (v) => shape(key, v),
                itemBuilder: (_) => [
                  for (final end in PageLineEnd.values)
                    PopupMenuItem(
                      value: end,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 40,
                            height: 14,
                            child: CustomPaint(
                              painter: _LineEndSamplePainter(end, cs.onSurface),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(end.label),
                        ],
                      ),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.flip(
                        flipX: key == 'head_end',
                        child: SizedBox(
                          width: 28,
                          height: 14,
                          child: CustomPaint(
                            painter: _LineEndSamplePainter(value, cs.onSurface),
                          ),
                        ),
                      ),
                      Icon(
                        Icons.arrow_drop_down_rounded,
                        size: 16,
                        color: cs.onSurface,
                      ),
                    ],
                  ),
                ),
              ),
          ],
          if (table == null)
            toggle(
              Icons.filter_none_rounded,
              '그림자',
              sh.shadow,
              () => shape('shadow', !sh.shadow),
            ),
          _divider(cs),
          for (final (v, icon, label) in const [
            (PageVAlign.top, Icons.vertical_align_top_rounded, '위에 맞춤'),
            (PageVAlign.middle, Icons.vertical_align_center_rounded, '가운데에 맞춤'),
            (PageVAlign.bottom, Icons.vertical_align_bottom_rounded, '아래에 맞춤'),
          ])
            toggle(
              icon,
              label,
              body && !mixed('valign') && sh.valign == v,
              body ? () => shape('valign', v) : null,
            ),
        ] else if (f != null) ...[
          SizedBox(
            width: 148,
            child: FontFamilyPicker(
              selected: f.font,
              onChanged: (v) => send('font', v),
            ),
          ),
          const SizedBox(width: 6),
          Semantics(
            label: '글자 크기',
            value: f.size == null ? '여러 값' : null,
            child: SizedBox(
              width: 52,
              child: TextField(
                controller: _size,
                focusNode: _sizeFocus,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                ),
                onSubmitted: _submitSize,
                onTapOutside: (_) => _sizeFocus.unfocus(),
              ),
            ),
          ),
          PopupMenuButton<double>(
            tooltip: '글자 크기 목록',
            icon: const Icon(Icons.arrow_drop_down_rounded),
            onSelected: (v) => send('size', v),
            itemBuilder: (_) => [
              for (final s in pageFontSizes)
                PopupMenuItem(value: s, child: Text(_sizeText(s))),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.text_increase_rounded, size: 20),
            tooltip: '한 단계 크게',
            onPressed: () => send('step', 1),
          ),
          IconButton(
            icon: const Icon(Icons.text_decrease_rounded, size: 20),
            tooltip: '한 단계 작게',
            onPressed: () => send('step', -1),
          ),
          _divider(cs),
          toggle(
            Icons.format_bold_rounded,
            '굵게 (${mod}B)',
            f.bold,
            () => send('bold', !f.bold),
          ),
          toggle(
            Icons.format_italic_rounded,
            '기울임 (${mod}I)',
            f.italic,
            () => send('italic', !f.italic),
          ),
          toggle(
            Icons.format_underlined_rounded,
            '밑줄 (${mod}U)',
            f.underline,
            () => send('underline', !f.underline),
          ),
          toggle(
            Icons.format_strikethrough_rounded,
            '취소선',
            f.strike,
            () => send('strike', !f.strike),
          ),
          _ColorButton(
            tooltip: mixedTip('글자 색', f.color == null),
            color: f.color,
            enabled: true,
            colors: widget.colors,
            onSelected: (c) => send('color', c),
          ),
          _ColorButton(
            tooltip: '형광펜',
            icon: Icons.border_color_rounded,
            noneLabel: '형광펜 없음',
            color: f.highlight,
            enabled: true,
            // 처음 고를 색은 노랑.
            colors: {const Color(0xFFFFFF00), ...widget.colors}.toList(),
            onSelected: (c) => send('background', c),
          ),
          _divider(cs),
          for (final (align, icon, label) in const [
            (TextAlign.left, Icons.format_align_left_rounded, '왼쪽 정렬'),
            (TextAlign.center, Icons.format_align_center_rounded, '가운데 정렬'),
            (TextAlign.right, Icons.format_align_right_rounded, '오른쪽 정렬'),
          ])
            toggle(icon, label, f.align == align, () => send('align', align)),
          _divider(cs),
          toggle(
            Icons.format_list_bulleted_rounded,
            '글머리 기호',
            f.list == 'bullet',
            () => send('list', f.list == 'bullet' ? null : 'bullet'),
          ),
          toggle(
            Icons.format_list_numbered_rounded,
            '번호 매기기',
            f.list == 'ordered',
            () => send('list', f.list == 'ordered' ? null : 'ordered'),
          ),
          _divider(cs),
          Tooltip(
            message: '서식 지우기',
            child: TextButton.icon(
              icon: const Icon(Icons.format_clear_rounded, size: 18),
              label: const Text('서식 지우기'),
              onPressed: () => send('clear', null),
            ),
          ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '글 상자·도형·표를 고르면 쓸 수 있습니다.',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

/// '가'(또는 [icon]) + 지금 색 막대. 색이 섞였거나 없음이면 막대가 테두리만.
/// [noneLabel] 이 있으면 누를 때 '없음 / 색 고르기…' 메뉴부터(없음 = null).
class _ColorButton extends StatelessWidget {
  const _ColorButton({
    required this.tooltip,
    required this.color,
    required this.enabled,
    required this.colors,
    required this.onSelected,
    this.icon,
    this.noneLabel,
  });

  final String tooltip;
  final IconData? icon;
  final String? noneLabel;
  final Color? color;
  final bool enabled;
  final List<Color> colors;
  final ValueChanged<Color?> onSelected;

  Future<void> _pick(BuildContext context) async {
    final picked = await showDialog<Color>(
      context: context,
      builder: (_) => HexColorDialog(
        title: tooltip,
        initialColor: color ?? colors.first,
        colors: colors,
        inputFormatter: hexInputFormatter,
      ),
    );
    if (picked != null) onSelected(picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = enabled ? cs.onSurface : cs.onSurface.withValues(alpha: 0.38);
    final face = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon case final icon?)
          Icon(icon, size: 16, color: ink)
        else
          Text(
            '가',
            style: TextStyle(
              fontSize: 14,
              height: 1.1,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
        Container(
          width: 18,
          height: 4,
          decoration: BoxDecoration(
            color: enabled ? color : null,
            border: Border.all(color: cs.outline, width: 0.5),
          ),
        ),
      ],
    );
    final none = noneLabel;
    if (none == null) {
      return IconButton(
        tooltip: tooltip,
        onPressed: enabled ? () => _pick(context) : null,
        icon: face,
      );
    }
    return PopupMenuButton<bool>(
      tooltip: tooltip,
      enabled: enabled,
      onSelected: (pick) => pick ? _pick(context) : onSelected(null),
      itemBuilder: (_) => [
        PopupMenuItem(value: false, child: Text(none)),
        const PopupMenuItem(value: true, child: Text('색 고르기…')),
      ],
      child: Padding(padding: const EdgeInsets.all(8), child: face),
    );
  }
}

/// 오른쪽 패널의 위치·크기 칸(1920x1080 기준 px). 칸을 떠나거나 Enter 면 [onChanged].
class PageRectFields extends StatefulWidget {
  const PageRectFields({
    super.key,
    required this.rect,
    required this.place,
    required this.onChanged,
    this.rot,
    this.onRotChanged,
  });

  final Rect rect;

  /// 친 자리로 옮긴 요소(요소 규칙대로 맞춘 것 — 선은 높이 0 허용, 표는 글 높이까지).
  final PageElement Function(Rect) place;
  final ValueChanged<PageElement> onChanged;

  /// 회전(도, 시계 방향). null 이면 회전 칸을 안 보인다(선·화살표).
  final double? rot;
  final ValueChanged<double>? onRotChanged;

  @override
  State<PageRectFields> createState() => _PageRectFieldsState();
}

class _PageRectFieldsState extends State<PageRectFields> {
  late final _fields = [
    for (var i = 0; i < 5; i++) (TextEditingController(), FocusNode()),
  ];

  List<double> get _values => [
    widget.rect.left * PageCanvas.width,
    widget.rect.top * PageCanvas.height,
    widget.rect.width * PageCanvas.width,
    widget.rect.height * PageCanvas.height,
    widget.rot ?? 0,
  ];

  @override
  void initState() {
    super.initState();
    _sync();
    for (final (_, focus) in _fields) {
      focus.addListener(() {
        if (!focus.hasFocus) _submit();
      });
    }
  }

  @override
  void didUpdateWidget(PageRectFields old) {
    super.didUpdateWidget(old);
    if (old.rect != widget.rect || old.rot != widget.rot) _sync();
  }

  void _sync() {
    final values = _values;
    for (var i = 0; i < 5; i++) {
      if (!_fields[i].$2.hasFocus) {
        _fields[i].$1.text = values[i].round().toString();
      }
    }
  }

  void _submit() {
    // 안 고친 칸(보여 준 반올림 값 그대로)은 원래 값을 쓴다 — X 만 고쳐도 회전 12.345° 가 12° 로 바뀌지 않게.
    final exact = _values;
    final v = [
      for (var i = 0; i < 5; i++)
        _fields[i].$1.text.trim() == exact[i].round().toString()
            ? exact[i]
            : double.tryParse(_fields[i].$1.text.trim()) ?? exact[i],
    ];
    final rot = PageElement.normalizeRot(v[4]);
    if (widget.rot != null && rot != widget.rot) {
      widget.onRotChanged?.call(rot);
    }
    final next = widget.place(
      Rect.fromLTWH(
        v[0] / PageCanvas.width,
        v[1] / PageCanvas.height,
        v[2] / PageCanvas.width,
        v[3] / PageCanvas.height,
      ),
    );
    if (next.rect != widget.rect) {
      widget.onChanged(next);
    } else {
      _sync();
    }
  }

  @override
  void dispose() {
    for (final (c, f) in _fields) {
      c.dispose();
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget field(int i, String label) => Expanded(
      child: TextField(
        controller: _fields[i].$1,
        focusNode: _fields[i].$2,
        keyboardType: const TextInputType.numberWithOptions(signed: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[-0-9]'))],
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
        onTapOutside: (_) => _fields[i].$2.unfocus(),
      ),
    );
    return Column(
      children: [
        Row(children: [field(0, 'X'), const SizedBox(width: 8), field(1, 'Y')]),
        const SizedBox(height: 8),
        Row(
          children: [field(2, '폭'), const SizedBox(width: 8), field(3, '높이')],
        ),
        if (widget.rot != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              field(4, '회전 (°)'),
              const SizedBox(width: 8),
              const Expanded(child: SizedBox()),
            ],
          ),
        ],
      ],
    );
  }
}

/// '선 모양' 메뉴 견본(가로선 하나).
class _DashSamplePainter extends CustomPainter {
  const _DashSamplePainter(this.dash, this.color);

  final String? dash;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height / 2)
      ..lineTo(size.width, size.height / 2);
    canvas.drawPath(
      dash == null
          ? path
          : PageShapePainter.dashedPath(path, pageDashPatterns[dash]!, 2),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_DashSamplePainter old) =>
      old.dash != dash || old.color != color;
}

/// 선 끝 모양 견본(오른쪽 끝에 모양).
class _LineEndSamplePainter extends CustomPainter {
  const _LineEndSamplePainter(this.end, this.color);

  final PageLineEnd end;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 2.0;
    final y = size.height / 2;
    final tip = Offset(size.width - 2, y);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    canvas.drawLine(Offset(2, y), tip, paint);
    if (end == PageLineEnd.none) return;
    final head = PageShapePainter.lineEndPath(
      end,
      tip,
      const Offset(1, 0),
      width * PageShapePainter.arrowHead,
    );
    canvas.drawPath(
      head,
      end == PageLineEnd.arrow ? paint : (Paint()..color = color),
    );
  }

  @override
  bool shouldRepaint(_LineEndSamplePainter old) =>
      old.end != end || old.color != color;
}
