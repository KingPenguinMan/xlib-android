import 'dart:async';
import 'dart:io' show HttpOverrides;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'controller.dart';
import 'eink.dart';
import 'proxy.dart';
import 'widgets.dart';
import 'screens.dart';
import 'reading_invite.dart';
import 'tip_page.dart';
import 'weread/weread_controller.dart';
import 'weread/weread_screens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = AppHttpOverrides();
  runApp(ReaderApp(controller: ReaderController(), weread: WereadController()));
}

/// 静态字体没有可变字宽轴，用字距近似整体宽窄（1.0 时不改变原排版）。
double _widthSpacing(double fontWidth, [double base = 0]) =>
    base + (fontWidth - 1.0) * 6.0;

/// 按倍率调整字重（100% 保持原设计字重）。
FontWeight _scaledWeight(FontWeight base, double scale) {
  final value = (base.value * scale).round().clamp(100, 900);
  return FontWeight((value / 100).round() * 100);
}

/// 墨水屏主题：只用黑、白、灰，圆角压小，卡片用描边代替阴影。
ThemeData einkTheme(
  Brightness brightness, {
  String? fontFamily,
  double fontWidth = 1.0,
  double fontWeightScale = 1.0,
}) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? const Color(0xfff2f2f2) : const Color(0xff101010);
  final paper = dark ? const Color(0xff101010) : const Color(0xffffffff);
  final line = dark ? const Color(0xff3a3a3a) : const Color(0xffd0d0d0);
  final fill = dark ? const Color(0xff1c1c1c) : const Color(0xfff2f2f2);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: ink,
    onPrimary: paper,
    secondary: ink,
    onSecondary: paper,
    error: ink,
    onError: paper,
    surface: paper,
    onSurface: ink,
    surfaceContainerHighest: fill,
    outlineVariant: line,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: paper,
    fontFamily: fontFamily,
    // 墨水屏整屏刷新很慢，页面切换不做任何动画。
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: _NoTransitionsBuilder()},
    ),
    navigationBarTheme: const NavigationBarThemeData(
      iconTheme: WidgetStatePropertyAll(IconThemeData(size: 19)),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: paper,
      shape: const RoundedRectangleBorder(),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      shape: Border(bottom: BorderSide(color: line, width: 1)),
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: fill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: line),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: line),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: paper,
      showDragHandle: true,
    ),
    dividerTheme: DividerThemeData(color: line, space: 1),
    textTheme: TextTheme(
      headlineLarge: TextStyle(
        fontSize: 22,
        fontWeight: _scaledWeight(FontWeight.w800, fontWeightScale),
        height: 1.35,
        letterSpacing: _widthSpacing(fontWidth),
      ),
      headlineSmall: TextStyle(
        fontSize: 20,
        fontWeight: _scaledWeight(FontWeight.w700, fontWeightScale),
        height: 1.35,
        letterSpacing: _widthSpacing(fontWidth),
      ),
      titleLarge: TextStyle(
        fontSize: 17,
        fontWeight: _scaledWeight(FontWeight.w700, fontWeightScale),
        letterSpacing: _widthSpacing(fontWidth),
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: _scaledWeight(FontWeight.w600, fontWeightScale),
        height: 1.5,
        letterSpacing: _widthSpacing(fontWidth),
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.6,
        letterSpacing: _widthSpacing(fontWidth),
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        height: 1.5,
        letterSpacing: _widthSpacing(fontWidth),
      ),
    ),
  );
}

/// 不做任何转场动画，直接显示目标页。
class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

/// 每种主题风格的视觉参数：不只是换配色，圆角、卡片、按钮、输入框、
/// 导航栏和排版都会一起变化。
class _Look {
  final Color seed, lightSurface, darkSurface;
  final double cardRadius, buttonRadius, inputRadius, sheetRadius, drawerRadius;
  final double cardElevation;
  final bool glass, pill, underlineInput, transparent, floatingNav, cardBorder;
  final bool dense;
  final double borderAlpha, cardAlpha, bodyHeight, bodySpacing, titleSpacing;
  final FontWeight titleWeight, headlineWeight;
  const _Look({
    required this.seed,
    required this.lightSurface,
    required this.darkSurface,
    this.cardRadius = 8,
    this.buttonRadius = 16,
    this.inputRadius = 8,
    this.sheetRadius = 0,
    this.drawerRadius = 0,
    this.cardElevation = 0,
    this.glass = false,
    this.pill = false,
    this.underlineInput = false,
    this.transparent = false,
    this.floatingNav = false,
    this.cardBorder = false,
    this.dense = false,
    this.borderAlpha = .05,
    this.cardAlpha = 1,
    this.bodyHeight = 1.6,
    this.bodySpacing = 0,
    this.titleSpacing = 0,
    this.titleWeight = FontWeight.w700,
    this.headlineWeight = FontWeight.w800,
  });
}

/// 自选配色：保留统一、圆润的浅色卡片风格，只把主色换成用户选的颜色。
_Look _customLook(int seed, bool dark) {
  return _Look(
    seed: Color(seed),
    lightSurface: const Color(0xfff6f6f8),
    darkSurface: const Color(0xff18191c),
    cardRadius: 16,
    buttonRadius: 16,
    inputRadius: 14,
    sheetRadius: 24,
    drawerRadius: 18,
    cardElevation: 0,
    cardBorder: true,
    borderAlpha: .08,
    titleWeight: FontWeight.w600,
    headlineWeight: FontWeight.w700,
    titleSpacing: .1,
    bodyHeight: 1.65,
  );
}

_Look _lookFor(String a, bool dark) {
  const w6 = FontWeight.w600, w7 = FontWeight.w700, w8 = FontWeight.w800;
  switch (a) {
    case 'glass':
      return _Look(
        seed: const Color(0xff3d8694),
        lightSurface: const Color(0xffe6efec),
        darkSurface: const Color(0xff152228),
        cardRadius: 26,
        buttonRadius: 26,
        inputRadius: 26,
        sheetRadius: 34,
        drawerRadius: 28,
        cardElevation: 6,
        glass: true,
        pill: true,
        transparent: true,
        cardBorder: true,
        borderAlpha: .35,
        cardAlpha: dark ? .46 : .50,
        titleWeight: w6,
        headlineWeight: w6,
        bodyHeight: 1.65,
        titleSpacing: -.2,
      );
    case 'modern':
      return _Look(
        seed: const Color(0xff56699e),
        lightSurface: const Color(0xfff3f5fb),
        darkSurface: const Color(0xff1c2030),
        cardRadius: 26,
        buttonRadius: 26,
        inputRadius: 18,
        sheetRadius: 30,
        drawerRadius: 28,
        cardElevation: 0,
        transparent: true,
        titleWeight: w6,
        headlineWeight: w6,
      );
    case 'qq':
      return _Look(
        seed: const Color(0xff7a5af8),
        lightSurface: const Color(0xfff4efff),
        darkSurface: const Color(0xff221c33),
        cardRadius: 22,
        buttonRadius: 22,
        inputRadius: 22,
        sheetRadius: 28,
        drawerRadius: 24,
        cardElevation: 3,
        transparent: true,
        floatingNav: true,
        titleWeight: w7,
        headlineWeight: w8,
      );
    case 'cute':
      return _Look(
        seed: const Color(0xffe386a8),
        lightSurface: const Color(0xfffff3f7),
        darkSurface: const Color(0xff2d2026),
        cardRadius: 26,
        buttonRadius: 26,
        inputRadius: 24,
        sheetRadius: 30,
        drawerRadius: 26,
        cardElevation: 2,
        transparent: true,
        floatingNav: true,
        pill: true,
        cardBorder: true,
        borderAlpha: .14,
        titleWeight: w6,
        headlineWeight: w7,
        bodyHeight: 1.65,
      );
    case 'mint':
      return _Look(
        seed: const Color(0xff07c160),
        lightSurface: const Color(0xfff2f2f2),
        darkSurface: const Color(0xff15171a),
        cardRadius: 6,
        buttonRadius: 8,
        inputRadius: 6,
        sheetRadius: 14,
        cardElevation: 0,
        underlineInput: true,
        dense: true,
        titleWeight: FontWeight.w500,
        headlineWeight: w6,
        bodyHeight: 1.55,
      );
    case 'lavender':
      return _Look(
        seed: const Color(0xff8063a9),
        lightSurface: const Color(0xfff8f4fd),
        darkSurface: const Color(0xff241f2d),
        cardRadius: 14,
        buttonRadius: 14,
        inputRadius: 12,
        sheetRadius: 24,
        drawerRadius: 16,
        cardElevation: 0,
        transparent: true,
        cardBorder: true,
        borderAlpha: .07,
        titleWeight: w6,
        headlineWeight: w7,
        titleSpacing: .3,
        bodySpacing: .25,
        bodyHeight: 1.78,
      );
    case 'business':
      return _Look(
        seed: const Color(0xff8a6a34),
        lightSurface: const Color(0xfff7f3ea),
        darkSurface: const Color(0xff1c1b18),
        cardRadius: 3,
        buttonRadius: 3,
        inputRadius: 3,
        sheetRadius: 10,
        cardElevation: 0,
        cardBorder: true,
        borderAlpha: .38,
        dense: true,
        titleWeight: w6,
        headlineWeight: w6,
        titleSpacing: 1.2,
      );
    default: // classic
      return _Look(
        seed: const Color(0xff435534),
        lightSurface: const Color(0xfffaf6ec),
        darkSurface: const Color(0xff1e221b),
        cardRadius: 8,
        buttonRadius: 16,
        inputRadius: 8,
      );
  }
}

/// 液态玻璃主题下，按所选背景（纯色或渐变）推导主题色与表面色，
/// 让详情页、收藏、书单、微信读书详情、线路等弹窗和页面跟随背景颜色变化。
({Color seed, Color surface}) _glassPalette(
  bool dark,
  int tint,
  int gradientId,
) {
  if (tint != 0) {
    final raw = Color(tint);
    // 纯黑等极深颜色：中性深色表面，配合中性黑白配色。
    if (dark && raw.computeLuminance() < .05) {
      return (seed: const Color(0xff9a9a9a), surface: const Color(0xff0a0a0a));
    }
    final hsl = HSLColor.fromColor(raw);
    final surface = dark
        ? hsl
              .withLightness(.15)
              .withSaturation((hsl.saturation * .55).clamp(.08, .60).toDouble())
              .toColor()
        : hsl
              .withLightness(.94)
              .withSaturation((hsl.saturation * .55).clamp(.06, .65).toDouble())
              .toColor();
    return (seed: Color(tint), surface: surface);
  }
  final idx = (gradientId - 1).clamp(0, kGlassGradients.length - 1);
  final colors = kGlassGradients[idx];
  final base = HSLColor.fromColor(colors[colors.length ~/ 2]);
  final seed = base
      .withSaturation(base.saturation.clamp(.28, .72).toDouble())
      .withLightness(dark ? .58 : .42)
      .toColor();
  final surface = dark
      ? base
            .withLightness(.14)
            .withSaturation((base.saturation * .5).clamp(.08, .55).toDouble())
            .toColor()
      : colors.first;
  return (seed: seed, surface: surface);
}

ThemeData readerTheme(
  Brightness brightness, {
  String? fontFamily,
  String appearance = 'classic',
  int accentColor = 0xff435534,
  int glassTint = 0,
  int glassGradient = 0,
  double fontWidth = 1.0,
  double fontWeightScale = 1.0,
}) {
  if (einkMode || appearance == 'eink') {
    return einkTheme(
      brightness,
      fontFamily: fontFamily,
      fontWidth: fontWidth,
      fontWeightScale: fontWeightScale,
    );
  }
  // 纯黑等极深玻璃背景：直接按深色玻璃渲染，文字/卡片自动切到深色主题。
  final glassDark =
      appearance == 'glass' &&
      glassTint != 0 &&
      Color(glassTint).computeLuminance() < .05;
  final dark = brightness == Brightness.dark || glassDark;
  final resolvedBrightness = dark ? Brightness.dark : Brightness.light;
  final look = appearance == 'custom'
      ? _customLook(accentColor, dark)
      : _lookFor(appearance, dark);
  // 液态玻璃选了纯色/渐变背景后，主题色与卡片、弹窗底色都按所选颜色推导，
  // 不再固定为默认青绿色。
  var seedColor = look.seed;
  var surfaceColor = dark ? look.darkSurface : look.lightSurface;
  if (appearance == 'glass' && (glassTint != 0 || glassGradient > 0)) {
    final palette = _glassPalette(dark, glassTint, glassGradient);
    seedColor = palette.seed;
    surfaceColor = palette.surface;
  }
  // 纯黑等极深玻璃背景使用中性黑白配色，避免 Material 从无彩色种子
  // 推导出偏粉/偏红的主题色，保证「黑底白字」。
  final scheme = glassDark
      ? ColorScheme.fromSeed(
          seedColor: const Color(0xff9a9a9a),
          brightness: Brightness.dark,
          surface: surfaceColor,
          dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
        ).copyWith(
          onSurface: const Color(0xffffffff),
          onSurfaceVariant: const Color(0xffd6d6d6),
        )
      : ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: resolvedBrightness,
          surface: surfaceColor,
        );
  final glass = look.glass;

  // 卡片：每种风格形态不同（描边 / 白底 / 半透明玻璃 / 暖纸）。
  final Color cardColor;
  switch (appearance) {
    case 'classic':
      cardColor = dark ? const Color(0xff272d23) : const Color(0xfff6f1e6);
      break;
    case 'glass':
      cardColor = scheme.surface.withValues(alpha: look.cardAlpha);
      break;
    case 'mint':
      cardColor = dark ? const Color(0xff1f2328) : Colors.white;
      break;
    case 'business':
      cardColor = dark ? const Color(0xff23221e) : const Color(0xfffbf8f1);
      break;
    case 'qq':
    case 'cute':
      cardColor = dark ? scheme.surfaceContainerHigh : Colors.white;
      break;
    default:
      cardColor = scheme.surfaceContainerHighest.withValues(alpha: .78);
  }
  final Color cardBorderColor;
  if (appearance == 'business') {
    cardBorderColor = scheme.primary.withValues(alpha: dark ? .40 : .30);
  } else if (look.cardBorder) {
    cardBorderColor = scheme.onSurface.withValues(alpha: look.borderAlpha);
  } else {
    cardBorderColor = Colors.transparent;
  }

  final OutlinedBorder controlShape = look.pill
      ? const StadiumBorder()
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(look.buttonRadius),
        );

  final InputBorder baseInput = look.underlineInput
      ? UnderlineInputBorder(
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: .9),
          ),
        )
      : OutlineInputBorder(
          borderRadius: BorderRadius.circular(look.inputRadius),
          borderSide: appearance == 'business'
              ? BorderSide(color: scheme.primary.withValues(alpha: .35))
              : appearance == 'glass'
              ? BorderSide(color: scheme.onSurface.withValues(alpha: .18))
              : BorderSide.none,
        );

  final Border? appBarBorder = switch (appearance) {
    'classic' => Border(
      bottom: BorderSide(
        color: scheme.outlineVariant.withValues(alpha: .6),
        width: .6,
      ),
    ),
    'business' => Border(
      bottom: BorderSide(
        color: scheme.primary.withValues(alpha: .55),
        width: 1,
      ),
    ),
    _ => null,
  };

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: resolvedBrightness,
    scaffoldBackgroundColor: look.transparent
        ? Colors.transparent
        : scheme.surface,
    fontFamily: fontFamily,
    // Android 默认 ZoomPageTransitionsBuilder 会对前后整页做缩放离屏合成，
    // 换成纯 GPU 水平滑动过渡，推入/返回更跟手且支持侧滑返回。
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    // 微信/商务风格去掉水波纹，更接近原生列表点击反馈。
    splashFactory: appearance == 'mint' || appearance == 'business'
        ? NoSplash.splashFactory
        : InkRipple.splashFactory,
    visualDensity: look.dense
        ? const VisualDensity(horizontal: -1, vertical: -1)
        : VisualDensity.standard,
    navigationBarTheme: NavigationBarThemeData(
      height: look.dense ? 46 : (look.floatingNav ? 58 : 52),
      backgroundColor: switch (appearance) {
        'glass' => scheme.surface.withValues(alpha: .16),
        'qq' => scheme.surface.withValues(alpha: .97),
        'cute' => scheme.surface.withValues(alpha: .97),
        'mint' => dark ? scheme.surface : Colors.white,
        _ => scheme.surface,
      },
      elevation: 0,
      indicatorColor: switch (appearance) {
        'classic' => scheme.primary.withValues(alpha: .10),
        'mint' => scheme.primary.withValues(alpha: .12),
        'modern' => scheme.primaryContainer.withValues(alpha: .70),
        'qq' => scheme.primary.withValues(alpha: .14),
        'cute' => scheme.primary.withValues(alpha: .16),
        'business' => scheme.primary.withValues(alpha: .12),
        _ => scheme.primaryContainer.withValues(alpha: .68),
      },
      indicatorShape: switch (appearance) {
        'classic' => null,
        'mint' => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        'business' => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
        ),
        _ => const StadiumBorder(),
      },
      iconTheme: const WidgetStatePropertyAll(IconThemeData(size: 19)),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(
          fontSize: look.dense ? 10 : 11,
          fontWeight: appearance == 'business'
              ? FontWeight.w600
              : FontWeight.w500,
          letterSpacing: appearance == 'business' ? .8 : 0,
        ),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: glass ? scheme.surface : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          right: Radius.circular(look.drawerRadius),
        ),
      ),
      elevation: glass || look.floatingNav ? 8 : 0,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: glass || look.transparent
          ? Colors.transparent
          : scheme.surface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: appearance == 'mint' || appearance == 'business',
      shape: appBarBorder,
      surfaceTintColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      titleTextStyle: TextStyle(
        fontSize: look.dense ? 17 : 20,
        fontWeight: look.titleWeight,
        letterSpacing: look.titleSpacing,
        color: scheme.onSurface,
      ),
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: !look.underlineInput,
      fillColor: look.underlineInput
          ? null
          : glass
          ? (dark
                ? Colors.white.withValues(alpha: .08)
                : Colors.white.withValues(alpha: .26))
          : scheme.surfaceContainerHighest.withValues(alpha: .5),
      border: baseInput,
      enabledBorder: baseInput,
      focusedBorder: look.underlineInput
          ? UnderlineInputBorder(
              borderSide: BorderSide(color: scheme.primary, width: 1.6),
            )
          : OutlineInputBorder(
              borderRadius: BorderRadius.circular(look.inputRadius),
              borderSide: BorderSide(
                color: scheme.primary.withValues(alpha: .65),
                width: 1.2,
              ),
            ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        shape: controlShape,
        elevation: appearance == 'business' ? 0 : null,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: controlShape,
        side: appearance == 'business'
            ? BorderSide(color: scheme.primary.withValues(alpha: .6))
            : null,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: look.cardElevation,
      margin: EdgeInsets.zero,
      color: cardColor,
      shadowColor: glass
          ? Colors.black.withValues(alpha: .18)
          : appearance == 'qq' || appearance == 'cute'
          ? scheme.primary.withValues(alpha: .22)
          : Colors.black.withValues(alpha: .12),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.cardRadius),
        side: look.cardBorder || appearance == 'business'
            ? BorderSide(color: cardBorderColor)
            : BorderSide.none,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: glass
          ? scheme.surface.withValues(alpha: .90)
          : scheme.surface,
      shape: look.sheetRadius > 0
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(look.sheetRadius),
              ),
            )
          : null,
      showDragHandle: true,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: glass
          ? scheme.surface.withValues(alpha: .92)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          look.cardRadius > 16 ? look.cardRadius : 16,
        ),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: appearance == 'business'
          ? scheme.primary.withValues(alpha: .32)
          : scheme.outlineVariant.withValues(
              alpha: appearance == 'mint' ? .9 : .5,
            ),
      thickness: appearance == 'business' ? .8 : .6,
      space: 1,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: scheme.outlineVariant.withValues(
        alpha: look.glass ? .3 : .55,
      ),
      labelStyle: TextStyle(
        fontSize: look.dense ? 13 : 14,
        fontWeight: FontWeight.w600,
        letterSpacing: look.titleSpacing,
      ),
      unselectedLabelStyle: TextStyle(
        fontSize: look.dense ? 13 : 14,
        fontWeight: FontWeight.w500,
      ),
      indicator: switch (appearance) {
        'qq' || 'cute' || 'modern' => BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: .70),
          borderRadius: BorderRadius.circular(16),
        ),
        'business' => UnderlineTabIndicator(
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        _ => UnderlineTabIndicator(
          borderSide: BorderSide(
            color: scheme.primary,
            width: look.glass ? 3 : 2.5,
          ),
        ),
      },
    ),
    textTheme: TextTheme(
      headlineLarge: TextStyle(
        fontSize: look.dense ? 20 : 22,
        fontWeight: _scaledWeight(look.headlineWeight, fontWeightScale),
        height: 1.35,
        letterSpacing: _widthSpacing(
          fontWidth,
          look.titleSpacing == 0 ? -.8 : look.titleSpacing,
        ),
      ),
      headlineSmall: TextStyle(
        fontSize: 20,
        fontWeight: look.headlineWeight,
        height: 1.35,
        letterSpacing: _widthSpacing(fontWidth, look.titleSpacing),
      ),
      titleLarge: TextStyle(
        fontSize: 17,
        fontWeight: look.titleWeight,
        letterSpacing: _widthSpacing(fontWidth, look.titleSpacing),
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: _scaledWeight(
          appearance == 'business' ? FontWeight.w500 : FontWeight.w600,
          fontWeightScale,
        ),
        height: 1.5,
        letterSpacing: _widthSpacing(fontWidth),
      ),
      bodyMedium: TextStyle(
        fontSize: look.dense ? 13.5 : 14,
        height: look.bodyHeight,
        letterSpacing: _widthSpacing(fontWidth, look.bodySpacing),
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        height: 1.5,
        letterSpacing: _widthSpacing(fontWidth),
      ),
    ),
  );
}

class ReaderApp extends StatefulWidget {
  final ReaderController controller;
  final WereadController weread;
  final bool autoStart;
  const ReaderApp({
    super.key,
    required this.controller,
    required this.weread,
    this.autoStart = true,
  });
  @override
  State<ReaderApp> createState() => _ReaderAppState();
}

class _ThemeSnapshot {
  final ThemeMode themeMode;
  final String themeStyle;
  final int accentColor;
  final int glassTint;
  final int glassGradient;
  final String fontFamily;
  final double fontScale;
  final double fontWidth;
  final double fontWeightScale;

  const _ThemeSnapshot({
    required this.themeMode,
    required this.themeStyle,
    required this.accentColor,
    required this.glassTint,
    required this.glassGradient,
    required this.fontFamily,
    required this.fontScale,
    required this.fontWidth,
    required this.fontWeightScale,
  });

  factory _ThemeSnapshot.from(ReaderController c) => _ThemeSnapshot(
    themeMode: c.theme,
    themeStyle: c.themeStyle,
    accentColor: c.accentColor,
    glassTint: c.glassTint,
    glassGradient: c.glassGradient,
    fontFamily: c.fontFamily,
    fontScale: c.fontScale,
    fontWidth: c.fontWidth,
    fontWeightScale: c.fontWeightScale,
  );

  @override
  bool operator ==(Object other) =>
      other is _ThemeSnapshot &&
      other.themeMode == themeMode &&
      other.themeStyle == themeStyle &&
      other.accentColor == accentColor &&
      other.glassTint == glassTint &&
      other.glassGradient == glassGradient &&
      other.fontFamily == fontFamily &&
      other.fontScale == fontScale &&
      other.fontWidth == fontWidth &&
      other.fontWeightScale == fontWeightScale;

  @override
  int get hashCode => Object.hash(
    themeMode,
    themeStyle,
    accentColor,
    glassTint,
    glassGradient,
    fontFamily,
    fontScale,
    fontWidth,
    fontWeightScale,
  );
}

class _ReaderAppState extends State<ReaderApp> {
  late _ThemeSnapshot _themeKey;
  late ThemeData _lightTheme;
  late ThemeData _darkTheme;
  late Widget _home;

  @override
  void initState() {
    super.initState();
    _syncThemes();
    _home = AppShell(controller: widget.controller, weread: widget.weread);
    widget.controller.addListener(_onControllerChanged);
    if (widget.autoStart) unawaited(widget.controller.init());
  }

  @override
  void didUpdateWidget(covariant ReaderApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.weread != widget.weread) {
      _home = AppShell(controller: widget.controller, weread: widget.weread);
      _syncThemes();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _syncThemes() {
    final c = widget.controller;
    _themeKey = _ThemeSnapshot.from(c);
    final family = c.fontFamily == 'system' ? null : c.fontFamily;
    _lightTheme = readerTheme(
      Brightness.light,
      fontFamily: family,
      appearance: c.themeStyle,
      accentColor: c.accentColor,
      glassTint: c.glassTint,
      glassGradient: c.glassGradient,
      fontWidth: c.fontWidth,
      fontWeightScale: c.fontWeightScale,
    );
    _darkTheme = readerTheme(
      Brightness.dark,
      fontFamily: family,
      appearance: c.themeStyle,
      accentColor: c.accentColor,
      glassTint: c.glassTint,
      glassGradient: c.glassGradient,
      fontWidth: c.fontWidth,
      fontWeightScale: c.fontWeightScale,
    );
  }

  void _onControllerChanged() {
    final next = _ThemeSnapshot.from(widget.controller);
    if (next == _themeKey) return;
    setState(_syncThemes);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return MaterialApp(
      title: 'xlib',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: _themeKey.themeMode,
      // 墨水屏下切主题也别做渐变，省一次全屏刷新。
      themeAnimationDuration: einkMode
          ? Duration.zero
          : kThemeAnimationDuration,
      home: _home,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final scale = _themeKey.fontScale;
        // 全局字体大小调节：保留系统缩放比例，再乘以 App 内的倍率。
        final scaler = scale == 1.0
            ? mq.textScaler
            : TextScaler.linear((mq.textScaler.scale(16) / 16) * scale);
        final activeTheme = Theme.of(context);
        final isDark = activeTheme.brightness == Brightness.dark;
        final navBarColor =
            !einkMode &&
                (_themeKey.themeStyle == 'glass' ||
                    _themeKey.themeStyle == 'qq' ||
                    _themeKey.themeStyle == 'cute')
            ? Colors.transparent
            : activeTheme.colorScheme.surface;
        final overlayStyle =
            (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: navBarColor,
                  systemNavigationBarDividerColor: Colors.transparent,
                  systemNavigationBarIconBrightness: isDark
                      ? Brightness.light
                      : Brightness.dark,
                  systemNavigationBarContrastEnforced: false,
                );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: MediaQuery(
            data: mq.copyWith(textScaler: scaler),
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: _ThemeBackdrop(
                      style: _themeKey.themeStyle,
                      glassTint: _themeKey.glassTint,
                      glassGradient: _themeKey.glassGradient,
                    ),
                  ),
                ),
                ?child,
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 64 + mq.padding.bottom,
                  child: _GlobalUpdateBar(c: controller),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class AppShell extends StatefulWidget {
  final ReaderController controller;
  final WereadController weread;
  const AppShell({super.key, required this.controller, required this.weread});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  bool _promptsStarted = false;

  /// IndexedStack 会预构建所有子页，微信读书页改为首次访问后再创建，
  /// 免得每次启动都去读密钥库和微信接口。
  bool _wereadVisited = false;
  late final Widget _searchTab = SearchScreen(
    controller: widget.controller,
    weread: widget.weread,
  );
  late final Widget _booklistsTab = BooklistsScreen(
    controller: widget.controller,
  );
  late final Widget _historyTab = HistoryScreen(controller: widget.controller);
  Widget? _wereadTab;

  Future<void> _startupPrompts() async {
    if (!mounted) return;
    if (!c.hideGroupInvite) {
      final choice = await showDialog<InviteChoice>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const ReadingInvite(),
      );
      if (choice?.hide == true) {
        c.hideGroupInvite = true;
        try {
          await c.persist();
          if (mounted) c.say('以后可以从侧边栏「一起读书」加入群聊');
        } catch (_) {
          c.hideGroupInvite = false;
          if (mounted) c.say('未能保存邀请偏好，请稍后重试');
        }
      }
      if (choice?.join == true) await _open(kReadingClubUrl);
    }
    await _maybePromptUpdate();
  }

  /// 检查 Gitee 上有没有新版本，有则弹更新提醒（可勾选以后不再弹出）。
  Future<void> _maybePromptUpdate() async {
    if (c.hideUpdatePrompt) return;
    await c.loadReleases();
    if (!mounted) return;
    final update = c.latestUpdate();
    if (update == null) return;
    final result = await showDialog<({bool hide, bool install})>(
      context: context,
      builder: (_) => UpdatePrompt(release: update, controller: c),
    );
    if (result?.hide == true) {
      c.hideUpdatePrompt = true;
      try {
        await c.persist();
      } catch (_) {
        c.hideUpdatePrompt = false;
      }
    }
    if (result?.install == true && mounted) {
      await installReleaseUpdate(context, c, update);
    }
  }

  Future<void> _open(String url) async {
    try {
      await c.native.openUrl(url);
    } catch (_) {
      c.say('无法打开链接，请检查设备是否已安装浏览器');
    }
  }

  int _noticeId = 0;
  bool _supportPromptShowing = false;
  bool _lastReady = false;
  String _lastThemeStyle = '';
  bool _lastProbing = false;
  int _lastHealthyCount = 0;
  bool _lastAutomatic = true;
  String _lastHost = '';
  bool _lastLoggedIn = false;
  bool _lastHistoryLoading = false;
  bool _lastShowWereadTab = true;

  ReaderController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    _syncShellSnapshot();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_notice);
    c.tabNotifier.addListener(_onTabChanged);
  }

  void _syncShellSnapshot() {
    _lastReady = c.ready;
    _lastThemeStyle = c.themeStyle;
    _lastProbing = c.probing;
    _lastHealthyCount = c.healthyCount;
    _lastAutomatic = c.automatic;
    _lastHost = c.host;
    _lastLoggedIn = c.loggedIn;
    _lastHistoryLoading = c.historyLoading;
    _lastShowWereadTab = c.effectiveShowWereadTab;
  }

  bool _shellSnapshotChanged() =>
      _lastReady != c.ready ||
      _lastThemeStyle != c.themeStyle ||
      _lastProbing != c.probing ||
      _lastHealthyCount != c.healthyCount ||
      _lastAutomatic != c.automatic ||
      _lastHost != c.host ||
      _lastLoggedIn != c.loggedIn ||
      _lastHistoryLoading != c.historyLoading ||
      _lastShowWereadTab != c.effectiveShowWereadTab;

  void _onTabChanged() {
    if (!mounted) return;
    if (c.selectedTab == 3 && !_wereadVisited) {
      setState(() {
        _wereadVisited = true;
        _wereadTab ??= WereadScreen(controller: widget.weread);
      });
    }
  }

  Future<void> _showSupportMilestone() async {
    try {
      await c.dismissSupportPrompt();
      if (!mounted) return;
      final action = await showModalBottomSheet<SupportMilestoneAction>(
        context: context,
        builder: (_) => SupportMilestoneSheet(
          downloadedCount: c.completedDownloadsTotal,
        ),
      );
      if (!mounted) return;
      if (action == SupportMilestoneAction.star) {
        await _open(kGithubRepoUrl);
      } else if (action == SupportMilestoneAction.donate) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => TipPage(controller: c)),
        );
      }
    } finally {
      _supportPromptShowing = false;
    }
  }

  void _notice() {
    if (!mounted) return;
    if (_shellSnapshotChanged()) {
      setState(_syncShellSnapshot);
    }
    if (c.pendingSupportPrompt && !_supportPromptShowing) {
      _supportPromptShowing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_showSupportMilestone());
        } else {
          _supportPromptShowing = false;
        }
      });
    }
    if (c.noticeId == _noticeId) return;
    _noticeId = c.noticeId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(c.notice),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });
  }

  DateTime? _pausedAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = _pausedAt == null
          ? Duration.zero
          : DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
      unawaited(c.onAppResumed(checkRoute: away >= const Duration(seconds: 25)));
    }
  }

  @override
  void dispose() {
    c.tabNotifier.removeListener(_onTabChanged);
    c.removeListener(_notice);
    widget.weread.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _selectTab(int index) {
    if (index == 3 && !_wereadVisited) {
      setState(() {
        _wereadVisited = true;
        _wereadTab ??= WereadScreen(controller: widget.weread);
      });
    }
    c.setTab(index);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (!c.ready) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandMark(size: 64),
              SizedBox(height: 24),
              Text('xlib · 把好书带在身边'),
              SizedBox(height: 24),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }
    if (!_promptsStarted) {
      _promptsStarted = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_startupPrompts()),
      );
    }
    final navStyle = c.themeStyle;
    final floatingNav = navStyle == 'qq' || navStyle == 'cute';
    final appBar = AppBar(
      toolbarHeight: 48,
      titleSpacing: 0,
      title: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'xlib',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
        ],
      ),
      actions: [
        ValueListenableBuilder<int>(
          valueListenable: c.tabNotifier,
          builder: (context, tab, _) {
            if (tab != 2 || !c.loggedIn) return const SizedBox.shrink();
            return IconButton(
              tooltip: '刷新历史',
              icon: const Icon(Icons.refresh),
              onPressed: c.historyLoading ? null : c.loadHistory,
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: TextButton.icon(
            onPressed: () => showRoutes(context, c),
            icon: c.probing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    Icons.lan_outlined,
                    size: 18,
                    color: c.healthyCount > 0 ? colors.primary : colors.error,
                  ),
            label: Text(
              c.probing
                  ? '检测线路'
                  : c.healthyCount == 0
                  ? '选择线路'
                  : '${c.automatic ? '自动' : '手动'} · ${c.host}',
              style: const TextStyle(fontSize: 12),
            ),
            style: TextButton.styleFrom(maximumSize: const Size(220, 48)),
          ),
        ),
      ],
    );
    return Scaffold(
      // 液态玻璃与悬浮胶囊导航：页面内容延伸到导航下方，
      // 透过磨砂玻璃能看到滚动内容，产生「悬浮在页面上方」的感觉。
      extendBody: !einkMode && (navStyle == 'glass' || floatingNav),
      appBar: navStyle == 'glass' && !einkMode
          ? PreferredSize(
              // Scaffold 会自行给 appBar 加上顶部安全区，这里只报工具栏高度。
              preferredSize: const Size.fromHeight(48),
              child: ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: appBar,
                ),
              ),
            )
          : appBar,
      body: SafeArea(
        top: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<int>(
              valueListenable: c.tabNotifier,
              builder: (context, tab, _) {
                final showWeread = c.effectiveShowWereadTab;
                final safeTab = (!showWeread && tab >= 3) ? 0 : tab;
                return _FadeIndexedStack(
                  index: safeTab,
                  children: [
                    _searchTab,
                    _booklistsTab,
                    _historyTab,
                    showWeread && _wereadVisited
                        ? (_wereadTab ??= WereadScreen(
                            controller: widget.weread,
                          ))
                        : const SizedBox.shrink(),
                  ],
                );
              },
            ),
            DownloadEdgeHandle(controller: c),
          ],
        ),
      ),
      drawer: Drawer(
        width: (MediaQuery.sizeOf(context).width * .82)
            .clamp(280.0, 320.0)
            .toDouble(),
        // 液态玻璃主题：「我的」抽屉做成磨砂玻璃面板，后面内容透出模糊光影，
        // 但底色保持足够不透明，文字依然清晰可点。
        backgroundColor: navStyle == 'glass' && !einkMode
            ? Colors.transparent
            : null,
        child: navStyle == 'glass' && !einkMode
            ? ClipRRect(
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(28),
                ),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          colors.surface.withValues(alpha: .66),
                          colors.surface.withValues(alpha: .54),
                        ],
                      ),
                      border: Border(
                        right: BorderSide(
                          color: Colors.white.withValues(
                            alpha:
                                Theme.of(context).brightness == Brightness.dark
                                ? .20
                                : .55,
                          ),
                        ),
                      ),
                    ),
                    child: SafeArea(child: ProfileScreen(controller: c)),
                  ),
                ),
              )
            : SafeArea(child: ProfileScreen(controller: c)),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: DownloadProgressBar(controller: c),
          ),
          ValueListenableBuilder<int>(
            valueListenable: c.tabNotifier,
            builder: (context, tab, _) {
              final showWeread = c.effectiveShowWereadTab;
              final safeTab = (!showWeread && tab >= 3) ? 0 : tab;
              final navigationBar = NavigationBar(
                height: navStyle == 'business' ? 48 : (floatingNav ? 56 : 52),
                backgroundColor: switch (navStyle) {
                  'glass' => colors.surface.withValues(alpha: .14),
                  'qq' || 'cute' => colors.surface,
                  'mint' =>
                    Theme.of(context).brightness == Brightness.dark
                        ? colors.surface
                        : Colors.white,
                  _ => colors.surface,
                },
                indicatorColor: switch (navStyle) {
                  'classic' => colors.primary.withValues(alpha: .10),
                  'mint' => colors.primary.withValues(alpha: .12),
                  'modern' => colors.primaryContainer.withValues(alpha: .70),
                  'qq' => colors.primary.withValues(alpha: .14),
                  'cute' => colors.primary.withValues(alpha: .16),
                  'business' => colors.primary.withValues(alpha: .12),
                  _ => colors.primaryContainer.withValues(alpha: .68),
                },
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                selectedIndex: safeTab,
                onDestinationSelected: _selectTab,
                destinations: [
                  const NavigationDestination(
                    icon: Icon(Icons.menu_book_outlined),
                    selectedIcon: Icon(Icons.menu_book_rounded),
                    label: '首页',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.collections_bookmark_outlined),
                    selectedIcon: Icon(Icons.collections_bookmark_rounded),
                    label: '书单',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.history_outlined),
                    selectedIcon: Icon(Icons.history_rounded),
                    label: '历史',
                  ),
                  if (showWeread)
                    const NavigationDestination(
                      icon: Icon(Icons.auto_stories_outlined),
                      selectedIcon: Icon(Icons.auto_stories_rounded),
                      label: '微信读书',
                    ),
                ],
              );
              final bottomBar = navStyle == 'glass' && !einkMode
                  ? _GlassNavBar(
                      selectedIndex: safeTab,
                      onSelected: _selectTab,
                      items: [
                        const _GlassNavItem(
                          Icons.menu_book_outlined,
                          Icons.menu_book_rounded,
                          '首页',
                        ),
                        const _GlassNavItem(
                          Icons.collections_bookmark_outlined,
                          Icons.collections_bookmark_rounded,
                          '书单',
                        ),
                        const _GlassNavItem(
                          Icons.history_outlined,
                          Icons.history_rounded,
                          '历史',
                        ),
                        if (showWeread)
                          const _GlassNavItem(
                            Icons.auto_stories_outlined,
                            Icons.auto_stories_rounded,
                            '微信读书',
                          ),
                      ],
                    )
                  : navigationBar;
              return _navBarFor(context, bottomBar, navStyle);
            },
          ),
        ],
      ),
    );
  }

  /// 按主题风格包装底部导航：玻璃磨砂 / 悬浮胶囊(QQ、软萌) / 细线(微信、商务)。
  Widget _navBarFor(BuildContext context, Widget bar, String style) {
    final colors = Theme.of(context).colorScheme;
    if (style == 'glass') {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final bottomInset = MediaQuery.paddingOf(context).bottom;
      return Padding(
        padding: EdgeInsets.fromLTRB(14, 0, 14, 12 + bottomInset),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? .35 : .14),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  // 玻璃亮边与高光：模拟镜片边缘反光。
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: dark
                        ? Colors.white.withValues(alpha: .16)
                        : Colors.white.withValues(alpha: .38),
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: dark
                        ? [
                            Colors.white.withValues(alpha: .04),
                            Colors.white.withValues(alpha: .01),
                          ]
                        : [
                            Colors.white.withValues(alpha: .07),
                            Colors.white.withValues(alpha: .015),
                          ],
                  ),
                ),
                child: bar,
              ),
            ),
          ),
        ),
      );
    }
    if (style == 'qq' || style == 'cute') {
      final radius = style == 'cute' ? 28.0 : 24.0;
      final bottomInset = MediaQuery.paddingOf(context).bottom;
      return Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 10 + bottomInset),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: [
              BoxShadow(
                color: colors.primary.withValues(alpha: .18),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: MediaQuery.removePadding(
              context: context,
              removeBottom: true,
              child: bar,
            ),
          ),
        ),
      );
    }
    if (style == 'mint') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: .6,
            color: colors.outlineVariant.withValues(alpha: .8),
          ),
          bar,
        ],
      );
    }
    if (style == 'business') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(height: 1, color: colors.primary.withValues(alpha: .45)),
          bar,
        ],
      );
    }
    return bar;
  }
}

/// 全局更新下载进度条：悬浮卡片，所有页面（含详情、搜索、历史版本等）都能看到。
class _GlobalUpdateBar extends StatelessWidget {
  final ReaderController c;
  const _GlobalUpdateBar({required this.c});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (!c.updateDownloading) return const SizedBox.shrink();
        return Material(
          elevation: 8,
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.updatePaused
                            ? '更新已暂停'
                            : '正在下载更新… ${(c.updateProgress * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: c.updateProgress,
                          minHeight: 5,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: c.updatePaused ? '继续下载' : '暂停下载',
                  icon: Icon(c.updatePaused ? Icons.play_arrow : Icons.pause),
                  onPressed: c.updatePaused ? c.resumeUpdate : c.pauseUpdate,
                ),
                IconButton(
                  tooltip: '取消下载',
                  icon: const Icon(Icons.close),
                  onPressed: c.cancelUpdate,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 液态玻璃背景上的柔和光斑（用预羽化径向渐变代替每帧 sigma=70 高斯模糊，零 GPU 模糊开销）。
class _GlassBlob extends StatelessWidget {
  final Color color;
  final double size;
  const _GlassBlob({required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final peak = dark ? .24 : .32;
    return RepaintBoundary(
      child: IgnorePointer(
        child: SizedBox(
          width: size * 1.45,
          height: size * 1.45,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  color.withValues(alpha: peak),
                  color.withValues(alpha: peak * .45),
                  color.withValues(alpha: 0),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 液态玻璃背景渐变：glassTint 为 0 用默认多色渐变，否则按色调生成柔和渐变。
LinearGradient _glassGradient(bool dark, int tint, int gradientId) {
  // 纯色背景（深色模式压暗，浅色模式提亮为柔和浅色）。
  if (tint != 0) {
    final raw = Color(tint);
    // 纯黑等极深颜色直接按所选颜色铺底，不再提亮，保持真正的纯黑。
    if (raw.computeLuminance() < .05) {
      return LinearGradient(colors: [raw, raw]);
    }
    final hsl = HSLColor.fromColor(raw);
    final c = dark
        ? hsl.withLightness(.18).toColor()
        : hsl.withLightness(.90).toColor();
    return LinearGradient(colors: [c, c]);
  }
  const presets = <List<Color>>[
    [
      Color(0xffe7f0ec),
      Color(0xffd9e8e8),
      Color(0xffe4e0ee),
      Color(0xffdcebe1),
    ],
    [Color(0xffd8e4f0), Color(0xffe0d8f0), Color(0xffdcdcee)],
    [Color(0xffd8f0e8), Color(0xffd0e8e0), Color(0xffdcf0d8)],
    [Color(0xfff0e4d0), Color(0xfff0dcc8), Color(0xfff0d8c8)],
  ];
  const darkPresets = <List<Color>>[
    [Color(0xff10252b), Color(0xff233b48), Color(0xff18252f)],
    [Color(0xff1c2430), Color(0xff242030), Color(0xff1c2030)],
    [Color(0xff182820), Color(0xff182420), Color(0xff1c2818)],
    [Color(0xff2c2218), Color(0xff2c2018), Color(0xff2c1c18)],
  ];
  final idx = gradientId.clamp(0, 3);
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: dark ? darkPresets[idx] : presets[idx],
  );
}

/// 主题背景：渐变（切换带过渡动画）与液态玻璃光斑。
class _ThemeBackdrop extends StatelessWidget {
  final String style;
  final int glassTint;
  final int glassGradient;
  const _ThemeBackdrop({
    required this.style,
    this.glassTint = 0,
    this.glassGradient = 0,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final gradient = einkMode
        ? null
        : switch (style) {
            'glass' => _glassGradient(dark, glassTint, glassGradient),
            'lavender' => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [Color(0xff292233), Color(0xff1c202a)]
                  : const [Color(0xfffff9ff), Color(0xffeee6f8)],
            ),
            'modern' => LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [Color(0xff20263a), Color(0xff191d29)]
                  : const [Color(0xfff9faff), Color(0xffe8ebf7)],
            ),
            'qq' => LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [Color(0xff30213e), Color(0xff1c1b2b)]
                  : const [
                      Color(0xfffaf5ff),
                      Color(0xffe9dcff),
                      Color(0xfff2eafa),
                    ],
            ),
            'cute' => LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [Color(0xff38232e), Color(0xff231c26)]
                  : const [
                      Color(0xfffff8fa),
                      Color(0xffffe5ed),
                      Color(0xfffff3e9),
                    ],
            ),
            _ => null,
          };
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(gradient: gradient),
        ),
        // 自定义纯色背景时去掉流动光斑，保证是干净的纯色。
        if (style == 'glass' && !einkMode && glassTint == 0)
          const _GlassBlobs(),
      ],
    );
  }
}

/// 液态玻璃的流动光斑：通过纯 GPU Transform 缓慢浮动，不触发每帧布局重算。
class _GlassBlobs extends StatefulWidget {
  const _GlassBlobs();

  @override
  State<_GlassBlobs> createState() => _GlassBlobsState();
}

class _GlassBlobsState extends State<_GlassBlobs>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 22),
  )..repeat(reverse: true);

  static const _blob1 = _GlassBlob(color: Color(0xff8fc7cf), size: 270);
  static const _blob2 = _GlassBlob(color: Color(0xffc1b3dd), size: 310);
  static const _blob3 = _GlassBlob(color: Color(0xff9fcfb8), size: 280);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = Curves.easeInOutSine.transform(_ctrl.value);
            return Stack(
              children: [
                Positioned(
                  top: -130,
                  left: -110,
                  child: Transform.translate(
                    offset: Offset(28 * t, 24 * t),
                    child: _blob1,
                  ),
                ),
                Positioned(
                  top: 110,
                  right: -150,
                  child: Transform.translate(
                    offset: Offset(-24 * t, -22 * t),
                    child: _blob2,
                  ),
                ),
                Positioned(
                  bottom: 100,
                  left: -110,
                  child: Transform.translate(
                    offset: Offset(30 * (1 - t), -18 * t),
                    child: _blob3,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 底部栏目切换容器：
/// - 每页外层套 RepaintBoundary 缓存为 GPU 纹理层，过渡期不重绘列表内容；
/// - 非当前且非退场页全部 Offstage，空闲时屏幕内只保留 1 个可见页；
/// - 仅在切换的 180ms 内对进/退两页做纯合成层淡入淡出与轻度位移。
class _FadeIndexedStack extends StatefulWidget {
  final int index;
  final List<Widget> children;
  const _FadeIndexedStack({required this.index, required this.children});

  @override
  State<_FadeIndexedStack> createState() => _FadeIndexedStackState();
}

class _FadeIndexedStackState extends State<_FadeIndexedStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: einkMode ? Duration.zero : const Duration(milliseconds: 180),
    value: 1.0,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _anim,
    curve: Curves.easeOutCubic,
  );
  int? _previousIndex;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _anim.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _previousIndex != null) {
      setState(() => _previousIndex = null);
    }
  }

  @override
  void didUpdateWidget(covariant _FadeIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      if (einkMode) {
        _previousIndex = null;
        _anim.value = 1.0;
      } else {
        _previousIndex = oldWidget.index;
        _direction = widget.index > oldWidget.index ? 1 : -1;
        _anim.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _anim.removeStatusListener(_onStatus);
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.index;
    final prev = _previousIndex;
    final incomingSlide = Tween<Offset>(
      begin: Offset(_direction * 0.04, 0),
      end: Offset.zero,
    ).animate(_curved);
    final outgoingOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(_curved);

    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _buildSlot(
            index: i,
            isCurrent: i == current,
            isPrevious: prev != null && i == prev,
            incomingSlide: incomingSlide,
            outgoingOpacity: outgoingOpacity,
            child: widget.children[i],
          ),
      ],
    );
  }

  Widget _buildSlot({
    required int index,
    required bool isCurrent,
    required bool isPrevious,
    required Animation<Offset> incomingSlide,
    required Animation<double> outgoingOpacity,
    required Widget child,
  }) {
    final visible = isCurrent || isPrevious;
    Widget content = RepaintBoundary(
      child: TickerMode(enabled: isCurrent, child: child),
    );
    if (isCurrent && _previousIndex != null) {
      content = FadeTransition(
        opacity: _curved,
        child: SlideTransition(position: incomingSlide, child: content),
      );
    } else if (isPrevious) {
      content = FadeTransition(opacity: outgoingOpacity, child: content);
    }
    return Offstage(
      offstage: !visible,
      child: IgnorePointer(ignoring: !isCurrent, child: content),
    );
  }
}

/// 青音液态玻璃连续底栏：一个可拖动的玻璃镜片指示当前栏目。
///
/// 参照 Qyin Liquid Glass 2.0 的手感参数：
/// 跟随 39/0.86、松手吸附 17.8/0.85、收拢 18.5/0.72；
/// 按住鼓起、快速滑动拉长，松手按最近项落位。
class _GlassNavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  const _GlassNavItem(this.icon, this.selectedIcon, this.label);
}

class _GlassNavBar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<_GlassNavItem> items;
  const _GlassNavBar({
    required this.selectedIndex,
    required this.onSelected,
    required this.items,
  });

  @override
  State<_GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<_GlassNavBar>
    with SingleTickerProviderStateMixin {
  static const double _height = 58;
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
  );

  bool _pressed = false;
  double _stretch = 1.0;
  double _dragStartPos = 0;
  double _dragStartX = 0;
  double _grabOffset = 0;
  double _lastDx = 0;
  int _startIndex = 0;

  @override
  void didUpdateWidget(covariant _GlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) {
      final maxIdx = (widget.items.length - 1).clamp(0, 10).toDouble();
      if (_pos.value > maxIdx) {
        _pos.value = widget.selectedIndex.toDouble().clamp(0.0, maxIdx);
      }
    }
    if (oldWidget.selectedIndex != widget.selectedIndex && !_pressed) {
      final target = widget.selectedIndex.toDouble();
      // 点击/拖动时已经启动弹簧并立即提交切换，这里不要重复起一次。
      if (_springingTo != null && (_springingTo! - target).abs() < .01) return;
      if ((_pos.value - target).abs() > 0.02) {
        _springTo(target, omega: 18.5, zeta: .72);
      }
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  double? _springingTo;

  Future<void> _springTo(
    double target, {
    double velocity = 0,
    double omega = 17.8,
    double zeta = .85,
    VoidCallback? onDone,
  }) async {
    _springingTo = target;
    final sim = SpringSimulation(
      SpringDescription(
        mass: 1,
        stiffness: omega * omega,
        damping: 2 * zeta * omega,
      ),
      _pos.value,
      target,
      velocity,
    );
    try {
      await _pos.animateWith(sim).orCancel;
    } on TickerCanceled {
      if (_springingTo == target) _springingTo = null;
      return;
    }
    if (_springingTo == target) _springingTo = null;
    if (mounted) onDone?.call();
  }

  int _indexAt(double dx, double tabW) {
    final n = widget.items.length;
    return ((dx / tabW) - .5).round().clamp(0, n - 1);
  }

  void _resetPress() {
    if (!_pressed && _stretch == 1.0) return;
    setState(() {
      _pressed = false;
      _stretch = 1.0;
    });
  }

  void _commit(int index) {
    if (index != widget.selectedIndex) widget.onSelected(index);
  }

  void _handlePointerDown(double dx, double tabW) {
    _pressed = true;
    _startIndex = widget.selectedIndex;
    _dragStartPos = _pos.value;
    _dragStartX = dx;
    _lastDx = dx;
    final touchIndex = (dx / tabW) - .5;
    _grabOffset = touchIndex - _pos.value;
    setState(() {});
    // 按住其他项时，镜片先跟过去（预览，不提交）。
    final downIndex = _indexAt(dx, tabW);
    if (downIndex != widget.selectedIndex) {
      _springTo(downIndex.toDouble(), omega: 39, zeta: .86);
    }
  }

  void _handleMove(double dx, double tabW) {
    if (!_pressed) return;
    final delta = (dx - _dragStartX) / tabW;
    final decay = (1 - delta.abs() * 2).clamp(0.0, 1.0);
    final raw = _dragStartPos + delta + _grabOffset * decay;
    final n = widget.items.length;
    _pos.value = raw.clamp(-0.25, n - 0.75);
    final step = ((dx - _lastDx) / tabW).abs();
    _lastDx = dx;
    final target = (1 + step * 2.4).clamp(1.0, 1.3);
    _stretch = _stretch + (target - _stretch) * .4;
    setState(() {});
  }

  void _handleRelease(double dx, double tabW, double velocityDx) {
    final n = widget.items.length;
    final p = _pos.value;
    // 按最终落点选最近项；等距时优先靠近起始项的一侧。
    var target = p.round().clamp(0, n - 1);
    final lower = p.floor();
    final upper = p.ceil();
    if (lower != upper && (p - lower) == (upper - p)) {
      target = (_startIndex == lower || _startIndex == upper)
          ? _startIndex
          : lower;
    }
    final velocity = (velocityDx / tabW).clamp(-6.0, 6.0);
    setState(() {
      _pressed = false;
      _stretch = 1.0;
    });
    // 松手立即切换页面（与默认主题一样跟手），镜片再继续滑到位。
    _commit(target);
    _springTo(target.toDouble(), velocity: velocity, omega: 17.8, zeta: .85);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final n = widget.items.length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tabW = constraints.maxWidth / n;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _handlePointerDown(d.localPosition.dx, tabW),
          onTapUp: (d) {
            final index = _indexAt(d.localPosition.dx, tabW);
            setState(() {
              _pressed = false;
              _stretch = 1.0;
            });
            _commit(index);
            _springTo(index.toDouble(), omega: 18.5, zeta: .72);
          },
          onTapCancel: _resetPress,
          onPanStart: (d) {
            if (!_pressed) _handlePointerDown(d.localPosition.dx, tabW);
          },
          onPanUpdate: (d) => _handleMove(d.localPosition.dx, tabW),
          onPanEnd: (d) => _handleRelease(
            d.localPosition.dx,
            tabW,
            d.velocity.pixelsPerSecond.dx,
          ),
          onPanCancel: _resetPress,
          child: SizedBox(
            height: _height,
            child: AnimatedBuilder(
              animation: _pos,
              builder: (context, _) {
                final pos = _pos.value;
                final lensW = (tabW * .72).clamp(52.0, 86.0);
                final centerX = (pos + .5) * tabW;
                final stretchX = _stretch;
                final stretchY = _pressed ? 1.07 : 1.0;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 玻璃镜片：随选中项移动，按压鼓起、滑动拉长。
                    Positioned(
                      left: centerX - lensW / 2 - (lensW * (stretchX - 1)) / 2,
                      top: (_height - 44) / 2,
                      child: IgnorePointer(
                        child: Transform.scale(
                          scaleX: stretchX,
                          scaleY: stretchY,
                          child: Container(
                            width: lensW,
                            height: 44,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: dark
                                    ? [
                                        Colors.white.withValues(alpha: .18),
                                        Colors.white.withValues(alpha: .05),
                                      ]
                                    : [
                                        Colors.white.withValues(alpha: .46),
                                        Colors.white.withValues(alpha: .14),
                                      ],
                              ),
                              border: Border.all(
                                color: dark
                                    ? Colors.white.withValues(alpha: .24)
                                    : Colors.white.withValues(alpha: .62),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: colors.primary.withValues(alpha: .16),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Row(
                        children: [
                          for (var i = 0; i < n; i++)
                            Expanded(
                              child: Semantics(
                                button: true,
                                selected: i == widget.selectedIndex,
                                label: widget.items[i].label,
                                onTap: () {
                                  _commit(i);
                                  _springTo(
                                    i.toDouble(),
                                    omega: 18.5,
                                    zeta: .72,
                                  );
                                },
                                child: ExcludeSemantics(
                                  child: _GlassNavTab(
                                    item: widget.items[i],
                                    position: pos,
                                    index: i,
                                    selected: i == widget.selectedIndex,
                                    colors: colors,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _GlassNavTab extends StatelessWidget {
  final _GlassNavItem item;
  final double position;
  final int index;
  final bool selected;
  final ColorScheme colors;
  const _GlassNavTab({
    required this.item,
    required this.position,
    required this.index,
    required this.selected,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final coverage = (1 - (position - index).abs()).clamp(0.0, 1.0);
    final color = Color.lerp(colors.onSurfaceVariant, colors.primary, coverage);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(selected ? item.selectedIcon : item.icon, size: 22, color: color),
        const SizedBox(height: 2),
        Text(
          item.label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: color,
          ),
        ),
      ],
    );
  }
}
