import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 준비 화면 작은 미리보기 크기. 콘티 목록은 미리보기 폭, 하단 페이지 줄은 줄 높이다.
/// Application Support/preview_size.json 에 남는다.
const contiThumbMin = 56.0, contiThumbDefault = 80.0, contiThumbMax = 320.0;
const pageStripMin = 49.0, pageStripMax = 260.0;

final contiThumbSize = ValueNotifier(contiThumbDefault);
final pageStripSize = ValueNotifier(pageStripMin);

Future<File> _file() async => File(
  p.join((await getApplicationSupportDirectory()).path, 'preview_size.json'),
);

Future<void> loadPreviewSizes() async {
  try {
    final file = await _file();
    if (!await file.exists()) return;
    final json = jsonDecode(await file.readAsString());
    if (json case {'conti': final num conti, 'strip': final num strip}) {
      contiThumbSize.value = conti.toDouble().clamp(
        contiThumbMin,
        contiThumbMax,
      );
      pageStripSize.value = strip.toDouble().clamp(pageStripMin, pageStripMax);
    }
  } catch (_) {}
}

void savePreviewSizes() {
  final text = jsonEncode({
    'conti': contiThumbSize.value,
    'strip': pageStripSize.value,
  });
  // 동기로 써서 버튼을 연달아 눌러도 쓰기가 겹치지 않게 한다.
  _file().then((f) => f.writeAsStringSync(text)).catchError((Object _) {});
}

/// 미리보기 작게·크게 버튼. [max] = 지금 자리에서 실제로 커질 수 있는 한계.
class PreviewSizeButtons extends StatelessWidget {
  const PreviewSizeButtons({
    super.key,
    required this.size,
    required this.min,
    required this.max,
    this.step = 24,
    this.fullTooltip = '더 크게 할 자리가 없습니다',
  });

  final ValueNotifier<double> size;
  final double min;
  final double max;
  final double step;
  final String fullTooltip;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: size,
    builder: (context, value, _) {
      final top = max < min ? min : max;
      final now = value.clamp(min, top);
      void set(double next) {
        size.value = next.clamp(min, top);
        savePreviewSizes();
      }

      Widget button(IconData icon, String tooltip, VoidCallback? onPressed) =>
          IconButton(
            icon: Icon(icon, size: 18),
            tooltip: tooltip,
            style: IconButton.styleFrom(
              minimumSize: const Size(28, 24),
              maximumSize: const Size(28, 24),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onPressed,
          );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            Icons.zoom_out_rounded,
            '미리보기 작게',
            now > min ? () => set(now - step) : null,
          ),
          button(
            Icons.zoom_in_rounded,
            now < top ? '미리보기 크게' : fullTooltip,
            now < top ? () => set(now + step) : null,
          ),
        ],
      );
    },
  );
}
