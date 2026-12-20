import 'package:bookisle/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('glass theme scheme follows the selected background tint', () {
    final orange = readerTheme(
      Brightness.light,
      appearance: 'glass',
      glassTint: 0xffc08a3a,
    );
    final green = readerTheme(
      Brightness.light,
      appearance: 'glass',
      glassTint: 0xff4a9a6a,
    );
    final fallback = readerTheme(Brightness.light, appearance: 'glass');

    // 选不同背景色时，主题主色与卡片/弹窗表面色都不同。
    expect(orange.colorScheme.primary, isNot(green.colorScheme.primary));
    expect(orange.colorScheme.surface, isNot(green.colorScheme.surface));
    // 默认背景（未选择）保持原来的主题。
    expect(fallback.colorScheme.primary, isNot(orange.colorScheme.primary));
  });

  test('glass gradient presets also drive the theme color', () {
    final warm = readerTheme(
      Brightness.light,
      appearance: 'glass',
      glassGradient: 3,
    );
    final cool = readerTheme(
      Brightness.light,
      appearance: 'glass',
      glassGradient: 1,
    );
    expect(warm.colorScheme.primary, isNot(cool.colorScheme.primary));
    expect(warm.colorScheme.surface, isNot(cool.colorScheme.surface));
  });

  test('pure black glass background switches to dark scheme', () {
    final black = readerTheme(
      Brightness.light,
      appearance: 'glass',
      glassTint: 0xff000000,
    );
    expect(black.brightness, Brightness.dark);
    expect(black.colorScheme.brightness, Brightness.dark);
    expect(black.colorScheme.surface.computeLuminance(), lessThan(.1));
    // 纯黑背景配中性黑白主题：主色/文字不偏红（R=G=B）。
    final primary = black.colorScheme.primary;
    final onSurface = black.colorScheme.onSurface;
    expect(primary.r, primary.g);
    expect(primary.g, primary.b);
    expect(onSurface.r, onSurface.g);
    expect(onSurface.g, onSurface.b);
    expect(onSurface.computeLuminance(), greaterThan(.85));
    final surface = black.colorScheme.surface;
    expect(surface.r, surface.g);
    expect(surface.g, surface.b);
    // 其他常规背景色仍按浅色主题渲染。
    final blue = readerTheme(
      Brightness.light,
      appearance: 'glass',
      glassTint: 0xff4a7ba8,
    );
    expect(blue.brightness, Brightness.light);
    expect(blue.colorScheme.brightness, Brightness.light);
  });
}
