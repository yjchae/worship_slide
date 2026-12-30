import 'package:flutter/material.dart';

/// 앱 화면 색. 따뜻한 회색 작업면과 짙은 녹색 강조.
/// 기능색은 발표 중(live)만.
/// 슬라이드·발표 창·PPTX 색과는 무관하다.
class AppColors {
  static const canvas = Color(0xFFEDEFEA);
  static const surface = Color(0xFFFCFCF9);
  static const line = Color(0xFFDCE1D9);
  static const outline = Color(0xFF9AA89E);
  static const point = Color(0xFF265548);
  static const ink = Color(0xFF202B27);
  static const muted = Color(0xFF59655E);
  static const subtle = Color(0xFFE5EEE8);
  static const graphite = Color(0xFF265548);
  static const live = Color(0xFFE5484D);

  // 어두운 테마
  static const stage = Color(0xFF141417);
  static const stagePanel = Color(0xFF1F1F24);
  static const stageLine = Color(0xFF30364A);
  static const stageOutline = Color(0xFF4A5268);
  static const stagePoint = Color(0xFF93A5CC);
  static const stageText = Color(0xFFEDEDF0);
  static const stageMuted = Color(0xFF9A9AA6);
}

/// 둥글기 3단계: 컨트롤 / 패널 / 다이얼로그.
class AppRadius {
  static const control = 6.0;
  static const panel = 10.0;
  static const dialog = 14.0;
}
