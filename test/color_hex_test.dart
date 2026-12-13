import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';

void main() {
  test('colorToHex: 알파가 작은 색도 6자리', () {
    expect(colorToHex(Colors.transparent), '#000000');
    expect(colorToHex(const Color(0x0512AB34)), '#12AB34');
    expect(colorToHex(const Color(0xFF12AB34)), '#12AB34');
  });
}
