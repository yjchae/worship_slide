import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_inline_editor.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_render_view.dart';

/// 바로 고치는 입력칸이 미리보기 글자와 같은 자리·크기인지. 어긋나면 누르는 순간 글이 튄다.
void main() {
  const style = ExportStyle(
    fontSize: 30,
    bibleFontSize: 30,
    backgroundColor: Color(0xFF1B1B1B),
    textColor: Colors.white,
    bibleTextColor: Colors.white,
    textPosition: VerticalTextPosition.bottom,
    bibleTextPosition: VerticalTextPosition.middle,
    lyricsTextAlign: HorizontalPosition.center,
    bibleTextAlign: HorizontalPosition.center,
    includeEnglishLyrics: true,
    englishTextColor: Color(0xFFFFF176),
    showSongTitle: true,
    showBibleTitle: false,
    titleFontSize: 14,
    bibleTitleFontSize: 14,
    titleTextColor: Colors.white,
    bibleTitleTextColor: Colors.white,
    titleHorizontalPosition: HorizontalPosition.right,
    titleVerticalPosition: VerticalTextPosition.bottom,
    bibleTitleHorizontalPosition: HorizontalPosition.right,
    bibleTitleVerticalPosition: VerticalTextPosition.bottom,
  );

  Future<void> check(WidgetTester tester, SlidePageData data) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> show(Widget child) =>
        tester.pumpWidget(MaterialApp(home: Material(child: child)));

    Rect rectOf(String text) => tester.getRect(
      find.byWidgetPredicate(
        (w) =>
            w is RichText &&
            w.text.toPlainText().replaceAll('\u2060', '') == text,
      ),
    );
    final texts = [data.mainText, data.englishText, data.extraText];
    await show(SlideRenderView(data: data));
    final before = [for (final t in texts) rectOf(t)];

    (String, String, String)? done;
    await show(
      SlideInlineEditor(
        data: data,
        tapPosition: before[1].center,
        onDone: (a, b, c) => done = (a, b, c),
      ),
    );
    await tester.pump();
    final fields = find.byType(EditableText);
    expect(fields, findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      final now = tester.getRect(fields.at(i));
      expect(now.top, moreOrLessEquals(before[i].top, epsilon: 1.5));
      expect(now.height, moreOrLessEquals(before[i].height, epsilon: 1.5));
    }
    // 누른 블록(보조)에 커서가 간다.
    expect(
      tester.widget<EditableText>(fields.at(1)).focusNode.hasFocus,
      isTrue,
    );
    // 고른 글자 표시는 앱 테마색이 아니라 그 블록 글자색이라 어두운 슬라이드에서도 보인다.
    expect(
      tester.widget<EditableText>(fields.at(1)).selectionColor,
      data.style.englishTextColor.withValues(alpha: 0.4),
    );
    await tester.enterText(fields.at(1), 'changed');
    await tester.tapAt(const Offset(2, 2)); // 슬라이드 안은 바깥이 아니다
    expect(done, isNull);
  }

  for (final position in VerticalTextPosition.values) {
    testWidgets('찬양 $position', (tester) async {
      await check(
        tester,
        SlidePageData(
          mainText: '주의 사랑\n둘째 줄',
          englishText: 'Your love',
          extraText: 'Kasih-Mu',
          title: '제목',
          isBible: false,
          pageIndex: 0,
          totalPages: 1,
          style: style.copyWith(
            textPosition: position,
            includeEnglishLyrics: true,
            includeExtraLyrics: true,
          ),
        ),
      );
    });
  }

  testWidgets("성경 '역본 나란히'도 예외 없이 그 자리에서 고친다", (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final layout in BibleLayout.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: SlideInlineEditor(
              key: ValueKey(layout),
              data: SlidePageData(
                mainText: '1. 태초에 하나님이\n2. 땅이 혼돈하고',
                englishText: '',
                title: '창세기 1:1-2',
                isBible: true,
                pageIndex: 0,
                totalPages: 1,
                style: style.copyWith(bibleLayout: layout),
              ),
              onDone: (_, _, _) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(EditableText), '');
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(EditableText), findsOneWidget);
    }
  });
}
