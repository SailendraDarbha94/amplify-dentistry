import 'dart:ui';

import 'package:ampdent_chart_engine/ampdent_chart_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => ChartTextCache.fallbackFontFamily = null);

  String? familyOf(ChartTextCache cache, {String? fontFamily}) => cache
      .painterFor(
        '36',
        fontSize: 11,
        color: const Color(0xFF000000),
        fontFamily: fontFamily,
      )
      .text!
      .style!
      .fontFamily;

  test('a label with no family is left to the platform by default', () {
    final cache = ChartTextCache();
    addTearDown(cache.dispose);
    expect(familyOf(cache), isNull);
  });

  test('the fallback family fills in only where a label names none', () {
    final cache = ChartTextCache();
    addTearDown(cache.dispose);
    ChartTextCache.fallbackFontFamily = 'Roboto';
    expect(familyOf(cache), 'Roboto');
    expect(familyOf(cache, fontFamily: 'Noto Sans'), 'Noto Sans');
  });

  test('a painter cached before the fallback changed is not reused', () {
    final cache = ChartTextCache();
    addTearDown(cache.dispose);
    expect(familyOf(cache), isNull);
    ChartTextCache.fallbackFontFamily = 'Roboto';
    expect(familyOf(cache), 'Roboto');
    expect(cache.length, 2);
  });
}
