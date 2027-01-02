import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'src/app.dart';
import 'src/app_theme.dart';
import 'src/features/praise/data/font_library.dart';
import 'src/features/praise/domain/shape_geometry.dart';
import 'src/features/praise/presentation/preview_size.dart';
import 'src/features/update/update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  // 추가 폰트가 망가져도 앱은 떠야 한다. 없으면 기본 3종만 보인다.
  try {
    await FontLibrary.load();
  } catch (_) {}
  // PPT 에서 가져온 말풍선 등 특수 모양 정의(못 읽으면 그 도형만 안 보인다).
  await PresetShapes.ensureLoaded();
  await loadThemeMode();
  await loadPreviewSizes();
  UpdateService.cleanupWindowsLeftovers();
  runApp(const WorshipSlidesApp());
}
