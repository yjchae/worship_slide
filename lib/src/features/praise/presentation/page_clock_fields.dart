import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/page_clock.dart';
import '../domain/page_element.dart';
import 'page_clock_view.dart';
import 'style_fields.dart';

/// 종류마다의 아이콘(리본 메뉴·요소 목록 공용).
IconData pageClockIcon(PageClockSpec spec) => switch (spec.kind) {
  PageClockKind.clock when !spec.isAnalog => Icons.watch_outlined,
  PageClockKind.clock => Icons.schedule_rounded,
  PageClockKind.countdown => Icons.hourglass_bottom_rounded,
  PageClockKind.until => Icons.event_available_outlined,
  PageClockKind.countup => Icons.timer_outlined,
};

/// 편집 창 오른쪽 패널의 시계·타이머 설정: 종류 + 종류마다 다른 칸.
/// 숫자는 Enter 나 바깥을 누를 때 한 번에 바뀐다(되돌리기 한 번).
class PageClockFields extends StatefulWidget {
  const PageClockFields({
    super.key,
    required this.spec,
    required this.look,
    required this.onChanged,
  });

  final PageClockSpec spec;

  /// 글자 모양(디자인 견본이 같은 글꼴·색으로 보인다).
  final PageTextElement look;
  final ValueChanged<PageClockSpec> onChanged;

  @override
  State<PageClockFields> createState() => _PageClockFieldsState();
}

const _accents = [
  Color(0xFF1F2937),
  Color(0xFF000000),
  Color(0xFFFFFFFF),
  Color(0xFFFFB020),
  Color(0xFFFF5A4F),
  Color(0xFF22C55E),
  Color(0xFF38BDF8),
  Color(0xFF6366F1),
];

/// 디자인 견본 한 칸(고른 글꼴·색으로 실제 모습).
class _DesignTile extends StatelessWidget {
  const _DesignTile({
    required this.spec,
    required this.look,
    required this.selected,
    required this.onTap,
  });

  final PageClockSpec spec;
  final PageTextElement look;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 흰 글자도 검은 글자도 보이게 글자 색과 반대 밝기 바탕.
    final dark = look.color.computeLuminance() > 0.4;
    final now = spec.kind == PageClockKind.until
        ? DateTime(2026, 1, 1, 0, spec.target - 20)
        : DateTime(2026, 1, 1, 10, 8, 36);
    final elapsed = Duration(
      seconds: spec.kind == PageClockKind.countdown ? spec.duration ~/ 3 : 38,
    );
    return Semantics(
      button: true,
      selected: selected,
      label: spec.designLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('clock-design-${spec.design.json}'),
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Column(
          children: [
            Expanded(
              child: Ink(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF334155) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: selected ? cs.primary : cs.outlineVariant,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(7),
                      child: PageClockFace(
                        element: PageClockElement(
                          id: '',
                          rect: Rect.zero,
                          spec: spec,
                          look: look.copyWith(
                            fontSize: 18,
                            align: TextAlign.center,
                          ),
                        ),
                        fontScale: 1,
                        sample: spec.read(now, elapsed),
                      ),
                    ),
                    if (selected)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.check,
                              size: 11,
                              color: cs.onPrimary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              spec.designLabel,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageClockFieldsState extends State<PageClockFields> {
  final _major = TextEditingController();
  final _minor = TextEditingController();
  final _majorFocus = FocusNode();
  final _minorFocus = FocusNode();

  bool get _isUntil => widget.spec.kind == PageClockKind.until;
  bool get _hasTimeFields =>
      _isUntil || widget.spec.kind == PageClockKind.countdown;

  /// 카운트다운은 (분, 초), 시각까지는 (시, 분).
  int get _total => _isUntil ? widget.spec.target : widget.spec.duration;

  @override
  void initState() {
    super.initState();
    _sync(_total);
    for (final focus in [_majorFocus, _minorFocus]) {
      focus.addListener(() {
        if (!focus.hasFocus) _submit();
      });
    }
  }

  @override
  void didUpdateWidget(PageClockFields old) {
    super.didUpdateWidget(old);
    if (old.spec.kind != widget.spec.kind ||
        old.spec.duration != widget.spec.duration ||
        old.spec.target != widget.spec.target) {
      _sync(_total);
    }
  }

  @override
  void dispose() {
    _major.dispose();
    _minor.dispose();
    _majorFocus.dispose();
    _minorFocus.dispose();
    super.dispose();
  }

  void _sync(int total) {
    final major = '${total ~/ 60}';
    final minor = (total % 60).toString().padLeft(2, '0');
    if (_major.text != major) _major.text = major;
    if (_minor.text != minor) _minor.text = minor;
  }

  void _submit() {
    if (!mounted || !_hasTimeFields) return;
    int read(TextEditingController c, int fallback) =>
        int.tryParse(c.text.trim()) ?? fallback;
    final major = read(_major, _total ~/ 60);
    final minor = read(_minor, _total % 60);
    final total = _isUntil
        ? major.clamp(0, 23) * 60 + minor.clamp(0, 59)
        : major * 60 + minor;
    final next = _isUntil
        ? widget.spec.copyWith(target: total)
        : widget.spec.copyWith(duration: total);
    _applyTime(next);
  }

  void _applyTime(PageClockSpec next) {
    _sync(_isUntil ? next.target : next.duration);
    if (next != widget.spec) {
      widget.onChanged(next);
    }
  }

  Widget _number(
    String label,
    TextEditingController c,
    FocusNode focus, {
    required int maxDigits,
  }) => Expanded(
    child: TextField(
      controller: c,
      focusNode: focus,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(maxDigits),
      ],
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      onSubmitted: (_) => _submit(),
      onTapOutside: (_) => focus.unfocus(),
    ),
  );

  Widget _designGrid(List<PageClockDesign> designs) => LayoutBuilder(
    builder: (context, constraints) => GridView.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: (constraints.maxWidth / 88).floor().clamp(2, 5),
        mainAxisExtent: 78,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      shrinkWrap: true,
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: designs.length,
      itemBuilder: (context, index) {
        final spec = widget.spec;
        final design = designs[index];
        final next = spec.copyWith(design: design);
        return _DesignTile(
          spec: next,
          look: widget.look,
          selected: spec.design == design,
          onTap: () => widget.onChanged(next),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final cs = Theme.of(context).colorScheme;
    Widget toggle(String label, bool value, ValueChanged<bool> onChanged) =>
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          value: value,
          onChanged: onChanged,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<PageClockKind>(
          key: ValueKey(spec.kind),
          initialValue: spec.kind,
          isDense: true,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: '종류',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: [
            for (final kind in PageClockKind.values)
              DropdownMenuItem(value: kind, child: Text(kind.label)),
          ],
          onChanged: (kind) => widget.onChanged(spec.copyWith(kind: kind)),
        ),
        const SizedBox(height: 10),
        switch (spec.kind) {
          PageClockKind.clock => Column(
            children: [
              toggle(
                spec.isAnalog ? '초침 보이기' : '초 보이기',
                spec.showSeconds,
                (v) => widget.onChanged(spec.copyWith(showSeconds: v)),
              ),
              if (!spec.isAnalog)
                toggle(
                  '오전·오후 12시간제',
                  spec.hour12,
                  (v) => widget.onChanged(spec.copyWith(hour12: v)),
                ),
            ],
          ),
          PageClockKind.countdown || PageClockKind.until => Row(
            children: [
              _number(
                _isUntil ? '시 (0~23)' : '분',
                _major,
                _majorFocus,
                maxDigits: _isUntil ? 2 : 4,
              ),
              const SizedBox(width: 8),
              _number(
                _isUntil ? '분 (0~59)' : '초',
                _minor,
                _minorFocus,
                maxDigits: _isUntil ? 2 : 4,
              ),
            ],
          ),
          PageClockKind.countup => const SizedBox.shrink(),
        },
        if (spec.kind == PageClockKind.countdown) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (final minutes in const [1, 3, 5, 10])
                ChoiceChip(
                  label: Text('$minutes분'),
                  labelStyle: Theme.of(context).textTheme.labelMedium,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  selected: spec.duration == minutes * 60,
                  showCheckmark: false,
                  onSelected: (_) =>
                      _applyTime(widget.spec.copyWith(duration: minutes * 60)),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Text(switch (spec.kind) {
          PageClockKind.clock => '이 PC의 현재 시각을 표시합니다.',
          PageClockKind.countdown || PageClockKind.countup =>
            '페이지가 처음 발표되면 시작합니다. 발표 보기에서 멈추거나 다시 시작할 수 있습니다.',
          PageClockKind.until =>
            '목표 시각에 00:00이 됩니다. 12시간 넘게 남은 시각은 이미 지난 것으로 처리합니다.',
        }, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 16),
        Text('디자인', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        if (spec.kind == PageClockKind.clock) ...[
          Text('디지털', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
        ],
        _designGrid([
          for (final design in PageClockDesign.values)
            if (spec.kind == PageClockKind.clock
                ? !design.hasHands
                : !design.clockOnly)
              design,
        ]),
        if (spec.kind == PageClockKind.clock) ...[
          const SizedBox(height: 12),
          Text('아날로그', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          _designGrid(PageClockDesign.values.where((d) => d.hasHands).toList()),
        ],
        if (spec.design != PageClockDesign.plain) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '꾸밈 색',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (spec.accent != null)
                TextButton(
                  onPressed: () =>
                      widget.onChanged(spec.copyWith(resetAccent: true)),
                  child: const Text('기본색으로'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ColorField(
            dialogTitle: '꾸밈 색',
            color: spec.effectiveAccent,
            colors: _accents,
            onSelected: (color) =>
                widget.onChanged(spec.copyWith(accent: color)),
          ),
        ],
      ],
    );
  }
}
