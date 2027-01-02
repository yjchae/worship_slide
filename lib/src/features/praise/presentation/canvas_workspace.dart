part of 'praise_home_page.dart';

class _CanvasWorkspace extends StatelessWidget {
  const _CanvasWorkspace({
    required this.navigatorWidth,
    required this.onNavigatorWidthChanged,
    required this.showCompactConti,
    required this.toggleCompactConti,
    required this.showInspector,
    required this.toggleInspector,
    required this.navigator,
    required this.canvas,
    required this.resources,
    required this.inspector,
    required this.showResources,
  });

  final double? navigatorWidth;
  final ValueChanged<double> onNavigatorWidthChanged;
  final bool showCompactConti;
  final VoidCallback toggleCompactConti;
  final bool showInspector;
  final VoidCallback toggleInspector;
  final Widget navigator;
  final Widget canvas;
  final Widget resources;
  final Widget inspector;
  final bool showResources;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final dockInspector = width >= 1120;
        final dockConti = width >= 590;
        const minCenter = 278.0;
        final maxNavigator = (width - minCenter - (dockInspector ? 276 : 0))
            .clamp(292.0, 640.0)
            .toDouble();
        // 큰 창에서는 콘티 행의 편집·헌금송·배경 버튼까지 한눈에 보인다.
        final preferredWidth =
            navigatorWidth ?? (width >= 1600 ? 480.0 : 372.0);
        final actualWidth = preferredWidth
            .clamp(292.0, maxNavigator)
            .toDouble();

        Widget drawer({
          required bool leading,
          required String label,
          required VoidCallback onClose,
          required Widget child,
          required double drawerWidth,
        }) => Positioned(
          top: 0,
          bottom: 0,
          left: leading ? 0 : null,
          right: leading ? null : 0,
          width: drawerWidth.clamp(0.0, width).toDouble(),
          child: Material(
            color: cs.surface,
            elevation: 8,
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: label,
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (dockConti) ...[
                  SizedBox(width: actualWidth, child: navigator),
                  _PanelResizeHandle(
                    crossExtent: 10,
                    axis: Axis.horizontal,
                    color: cs.outlineVariant,
                    onDrag: (delta) => onNavigatorWidthChanged(
                      (actualWidth + delta)
                          .clamp(292.0, maxNavigator)
                          .toDouble(),
                    ),
                  ),
                ],
                Expanded(
                  child: Column(
                    children: [
                      if (!dockConti || !dockInspector)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            children: [
                              if (!dockConti)
                                TextButton.icon(
                                  onPressed: toggleCompactConti,
                                  icon: const Icon(
                                    Icons.view_sidebar_outlined,
                                    size: 17,
                                  ),
                                  label: const Text('콘티'),
                                ),
                              if (!dockInspector)
                                TextButton.icon(
                                  onPressed: toggleInspector,
                                  icon: const Icon(
                                    Icons.tune_rounded,
                                    size: 17,
                                  ),
                                  label: Text(showResources ? '미리보기' : '속성'),
                                ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: IndexedStack(
                          index: showResources ? 1 : 0,
                          sizing: StackFit.expand,
                          children: [
                            ExcludeFocus(
                              excluding: showResources,
                              child: canvas,
                            ),
                            LayoutBuilder(
                              builder: (context, area) {
                                // 숨은 검색 탭은 쿼리와 검색 결과를 유지한다. 좁은
                                // 캔버스의 크기로 검색 폼을 강제로 배치하지 않는다.
                                final width = showResources
                                    ? area.maxWidth
                                    : area.maxWidth.clamp(
                                        480.0,
                                        double.infinity,
                                      );
                                final height = showResources
                                    ? area.maxHeight
                                    : area.maxHeight.clamp(
                                        430.0,
                                        double.infinity,
                                      );
                                return OverflowBox(
                                  minWidth: width.toDouble(),
                                  maxWidth: width.toDouble(),
                                  minHeight: height.toDouble(),
                                  maxHeight: height.toDouble(),
                                  child: ExcludeFocus(
                                    excluding: !showResources,
                                    child: resources,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (dockInspector) ...[
                  const SizedBox(width: 10),
                  SizedBox(width: 266, child: inspector),
                ],
              ],
            ),
            if (!dockConti && showCompactConti)
              drawer(
                leading: true,
                label: '콘티 닫기',
                onClose: toggleCompactConti,
                child: navigator,
                drawerWidth: 312,
              ),
            if (!dockInspector && showInspector)
              drawer(
                leading: false,
                label: '속성 닫기',
                onClose: toggleInspector,
                child: inspector,
                drawerWidth: 288,
              ),
          ],
        );
      },
    );
  }
}

class _ContiNavigator extends StatelessWidget {
  const _ContiNavigator({
    required this.onAddSong,
    required this.onAddBible,
    required this.resourceTab,
    required this.isCollapsed,
    required this.staging,
  });

  final VoidCallback onAddSong;
  final VoidCallback onAddBible;
  final int? resourceTab;
  final bool isCollapsed;
  final Widget staging;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget addButton(
      int tab,
      IconData icon,
      String label,
      VoidCallback onPressed,
    ) {
      final active = resourceTab == tab;
      return Expanded(
        child: FilledButton.tonal(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            backgroundColor: active ? cs.primary : cs.primaryContainer,
            foregroundColor: active ? cs.onPrimary : cs.onPrimaryContainer,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16),
              const SizedBox(width: 4),
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              addButton(0, Icons.music_note_outlined, '찬양 추가', onAddSong),
              const SizedBox(width: 6),
              addButton(1, Icons.menu_book_outlined, '말씀 추가', onAddBible),
            ],
          ),
        ),
        if (isCollapsed) staging else Expanded(child: staging),
      ],
    );
  }
}

/// 큰 미리보기. [onEdited] 가 있으면 글자를 눌러 그 자리에서 고친다. 페이지마다 key 를 달리 준다.
class _EditableSlide extends StatefulWidget {
  const _EditableSlide({super.key, required this.data, this.onEdited});

  final SlidePageData data;
  final void Function(String main, String sub, String extra)? onEdited;

  @override
  State<_EditableSlide> createState() => _EditableSlideState();
}

class _EditableSlideState extends State<_EditableSlide> {
  bool _editing = false;
  Offset? _tap;

  @override
  Widget build(BuildContext context) {
    final onEdited = widget.onEdited;
    if (_editing && onEdited != null) {
      return _WorkspaceSlide(
        data: widget.data,
        raised: true,
        child: SlideInlineEditor(
          data: widget.data,
          tapPosition: _tap,
          onDone: (main, sub, extra) {
            setState(() => _editing = false);
            onEdited(main, sub, extra);
          },
        ),
      );
    }
    final slide = _WorkspaceSlide(data: widget.data, raised: true);
    if (onEdited == null) return slide;
    return Semantics(
      button: true,
      label: '글자를 눌러 바로 수정',
      child: MouseRegion(
        cursor: SystemMouseCursors.text,
        child: GestureDetector(
          onTapUp: (details) => setState(() {
            _tap = details.globalPosition;
            _editing = true;
          }),
          child: slide,
        ),
      ),
    );
  }
}

class _PreparationCanvas extends StatelessWidget {
  const _PreparationCanvas({
    required this.title,
    required this.kind,
    required this.pageCount,
    required this.pageAt,
    required this.selectedPage,
    required this.onPageSelected,
    required this.onAddSong,
    required this.onAddBible,
    required this.onEditPage,
    required this.onEditLyrics,
    required this.onSend,
    required this.pageKey,
    required this.onTextEdited,
  });

  /// 지금 페이지(항목 uid + 쪽) — 바뀌면 고치던 상태를 버린다.
  final Object pageKey;

  /// 미리보기 글자를 바로 고쳤을 때. 그림(PPT·편집 페이지)·미디어 페이지면 null.
  final void Function(String main, String sub, String extra)? onTextEdited;

  final String? title;
  final String? kind;
  final int pageCount;
  final SlidePageData Function(int index) pageAt;
  final int selectedPage;
  final ValueChanged<int> onPageSelected;
  final VoidCallback onAddSong;
  final VoidCallback onAddBible;
  final VoidCallback? onEditPage;
  final VoidCallback? onEditLyrics;
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (selectedPage < 0) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.slideshow_outlined, size: 40, color: cs.primary),
              const SizedBox(height: 12),
              Text('콘티에 슬라이드를 담아 보세요', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: onAddSong,
                    child: const Text('찬양 찾기'),
                  ),
                  OutlinedButton(
                    onPressed: onAddBible,
                    child: const Text('말씀 찾기'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final slide = pageAt(selectedPage);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title ?? '슬라이드',
              style: theme.textTheme.titleLarge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${kind ?? '슬라이드'} · ${selectedPage + 1} / $pageCount',
              style: theme.textTheme.bodySmall,
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (onEditLyrics != null)
                    TextButton(
                      onPressed: onEditLyrics,
                      child: const Text('가사 편집'),
                    ),
                  TextButton(
                    onPressed: onEditPage,
                    child: const Text('페이지 편집'),
                  ),
                  if (onSend != null)
                    FilledButton(
                      onPressed: onSend,
                      child: const Text('선택 페이지 송출'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Center(
                  child: _EditableSlide(
                    key: ValueKey(pageKey),
                    data: slide,
                    onEdited: onTextEdited,
                  ),
                ),
              ),
            ),
            if (pageCount > 1 && constraints.maxHeight >= 200)
              _WorkspacePageStrip(
                // 큰 미리보기 자리는 남긴다.
                maxHeight: (constraints.maxHeight - 240).clamp(
                  pageStripMin,
                  pageStripMax,
                ),
                pageCount: pageCount,
                pageAt: pageAt,
                selected: selectedPage,
                onSelected: onPageSelected,
              ),
          ],
        ),
      ),
    );
  }
}

class _WorkspacePageStrip extends StatefulWidget {
  const _WorkspacePageStrip({
    required this.maxHeight,
    required this.pageCount,
    required this.pageAt,
    required this.selected,
    required this.onSelected,
  });

  final double maxHeight;
  final int pageCount;
  final SlidePageData Function(int index) pageAt;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  State<_WorkspacePageStrip> createState() => _WorkspacePageStripState();
}

class _WorkspacePageStripState extends State<_WorkspacePageStrip> {
  double get _height =>
      pageStripSize.value.clamp(pageStripMin, widget.maxHeight);
  static const _padding = EdgeInsets.symmetric(vertical: 5, horizontal: 2);
  static const _gap = 7.0;
  static const _inset = 2.0;
  double get _thumbWidth =>
      (_height - _padding.vertical - _inset * 2) * 16 / 9 + _inset * 2;

  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    pageStripSize.addListener(_resized);
  }

  void _resized() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _showSelected());
  }

  @override
  void didUpdateWidget(_WorkspacePageStrip old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showSelected());
    }
  }

  @override
  void dispose() {
    pageStripSize.removeListener(_resized);
    _scroll.dispose();
    super.dispose();
  }

  /// 고른 페이지가 줄 밖이면 양옆이 한 장쯤 보이게 스크롤한다(키보드로 옮길 때).
  void _showSelected() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final step = _thumbWidth + _gap;
    final left = _padding.left + widget.selected * step;
    final least = left + _thumbWidth + step - position.viewportDimension;
    final most = left - step;
    final target =
        (least > most
                ? left - (position.viewportDimension - _thumbWidth) / 2
                : position.pixels.clamp(least, most))
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target != position.pixels) _scroll.jumpTo(target.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final _WorkspacePageStrip(:pageCount, :pageAt, :selected, :onSelected) =
        widget;
    final strip = Row(
      children: [
        IconButton(
          tooltip: '이전 미리보기',
          onPressed: selected > 0 ? () => onSelected(selected - 1) : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: SizedBox(
            height: _height,
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: _padding,
              itemCount: pageCount,
              separatorBuilder: (_, _) => const SizedBox(width: _gap),
              itemBuilder: (context, index) => Tooltip(
                message: '${index + 1}페이지 미리보기',
                child: Semantics(
                  selected: index == selected,
                  label: '${index + 1}페이지 미리보기',
                  button: true,
                  child: InkWell(
                    onTap: () => onSelected(index),
                    borderRadius: BorderRadius.circular(5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: index == selected
                              ? cs.primary
                              : cs.outlineVariant,
                          width: index == selected ? 2 : 1,
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(_inset),
                        child: ExcludeSemantics(
                          child: _WorkspaceSlide(data: pageAt(index)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: '다음 미리보기',
          onPressed: selected + 1 < pageCount
              ? () => onSelected(selected + 1)
              : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: '끌어서 미리보기 크기 조절',
                child: Listener(
                  onPointerUp: (_) => savePreviewSizes(),
                  child: _PanelResizeHandle(
                    crossExtent: 24,
                    color: cs.outlineVariant,
                    onDrag: (dy) => pageStripSize.value = (_height - dy).clamp(
                      pageStripMin,
                      widget.maxHeight,
                    ),
                  ),
                ),
              ),
            ),
            PreviewSizeButtons(
              size: pageStripSize,
              min: pageStripMin,
              max: widget.maxHeight,
            ),
          ],
        ),
        strip,
      ],
    );
  }
}

class _WorkspaceSlide extends StatelessWidget {
  const _WorkspaceSlide({required this.data, this.raised = false, this.child});

  /// 있으면 [data] 대신 그린다(글자 고치는 중).
  final Widget? child;

  final SlidePageData data;
  final bool raised;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 16 / 9,
    child: Material(
      elevation: raised ? 5 : 0,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(4),
      child: child ?? ConsoleSlideView(data: data),
    ),
  );
}

class _WorkspaceInspector extends StatelessWidget {
  const _WorkspaceInspector({
    required this.showResources,
    required this.item,
    required this.pagePosition,
    required this.pageCount,
    required this.onDesign,
    required this.onBackground,
    required this.onEditPage,
    required this.song,
    required this.verse,
    required this.style,
    required this.bibleVersions,
  });

  final bool showResources;
  final StagingItem? item;
  final int pagePosition;
  final int pageCount;
  final VoidCallback onDesign;
  final VoidCallback? onBackground;
  final VoidCallback? onEditPage;
  final PraiseSong? song;
  final BibleVerse? verse;
  final ExportStyle style;
  final List<String> bibleVersions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = showResources ? '자료 미리보기' : '속성';
    final preview = switch ((song, verse)) {
      (final song?, _) => SongStagingItem(song),
      (_, final verse?) => BibleStagingItem(
        reference: '${verse.bookName} ${verse.chapter}:${verse.verse}',
        text: verse.text,
      ),
      _ => null,
    };
    return Card(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          if (showResources) ...[
            if (preview == null)
              const Text('곡이나 절을 선택하면 여기에 표시됩니다.')
            else ...[
              Text(preview.displayTitle, style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              _PreviewBox(
                style: style,
                previewItem: preview,
                bibleVersions: bibleVersions,
              ),
            ],
          ] else ...[
            if (item case final item?) ...[
              Text(
                item.displayTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (pageCount > 0) Text('$pagePosition / $pageCount페이지'),
              const SizedBox(height: 12),
            ],
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('콘티 디자인'),
              subtitle: const Text('공통 · 찬양 · 성경'),
              trailing: const Icon(Icons.tune_rounded, size: 18),
              onTap: onDesign,
            ),
            if (onBackground != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('항목 배경'),
                subtitle: const Text('현재 콘티 항목에 적용'),
                trailing: const Icon(Icons.palette_outlined, size: 18),
                onTap: onBackground,
              ),
            if (onEditPage != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('현재 페이지'),
                subtitle: const Text('내용과 서식 편집'),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: onEditPage,
              ),
          ],
        ],
      ),
    );
  }
}
