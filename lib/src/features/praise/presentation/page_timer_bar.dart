import 'package:flutter/material.dart';

import '../domain/page_clock.dart';
import '../domain/page_element.dart';
import 'page_clock_view.dart';

/// 발표 보기: 지금 페이지의 타이머 [clocks] 마다 멈춤·계속·처음부터(따로 움직인다). 많으면 가로로 스크롤한다.
class PageTimerBar extends StatelessWidget {
  const PageTimerBar({
    super.key,
    required this.clocks,
    required this.timers,
    required this.onChanged,
  });

  static const double height = 44;

  final List<PageClockEntry> clocks;
  final PageTimers timers;

  /// 상태를 바꾼 뒤(관객 화면에 다시 보낸다).
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    // Tab·방향키로 버튼에 들어가면 발표 단축키와 헷갈리므로 마우스로만 누른다(재생바와 같다).
    return ExcludeFocus(
      child: SizedBox(
        height: height,
        child: ListenableBuilder(
          listenable: timers,
          builder: (context, _) => ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: clocks.length,
            separatorBuilder: (_, _) =>
                const VerticalDivider(width: 20, indent: 10, endIndent: 10),
            itemBuilder: (context, i) => _timer(context, i),
          ),
        ),
      ),
    );
  }

  Widget _timer(BuildContext context, int i) {
    final cs = Theme.of(context).colorScheme;
    final (:element, :key, timers: _) = clocks[i];
    final running = timers[key]?.isRunning ?? false;
    // 같은 종류가 여럿이면 넣은 순서로 번호를 붙인다.
    final kind = element.spec.kind;
    bool same(PageClockEntry c) => c.element.spec.kind == kind;
    final name = clocks.where(same).length < 2
        ? kind.label
        : '${kind.label} ${clocks.take(i + 1).where(same).length}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.timer_outlined, size: 18, color: cs.onSurfaceVariant),
        const SizedBox(width: 6),
        Text(name, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(width: 6),
        SizedBox(
          width: 70,
          height: 24,
          child: PageClockFace(
            key: ValueKey(key),
            element: element.copyWith(
              spec: element.spec.copyWith(design: PageClockDesign.plain),
              look: PageTextElement(
                id: '',
                rect: Rect.zero,
                fontSize: 15,
                bold: true,
                color: cs.onSurface,
                align: TextAlign.left,
              ),
            ),
            fontScale: 1,
            elapsed: () => timers.elapsed(key),
          ),
        ),
        IconButton(
          onPressed: () {
            timers.setRunning([key], !running);
            onChanged();
          },
          icon: Icon(running ? Icons.pause_rounded : Icons.play_arrow_rounded),
          tooltip: '$name ${running ? '멈춤' : '계속'}',
        ),
        IconButton(
          onPressed: () {
            timers.restart([key]);
            onChanged();
          },
          icon: const Icon(Icons.restart_alt_rounded),
          tooltip: '$name 처음부터',
        ),
      ],
    );
  }
}
