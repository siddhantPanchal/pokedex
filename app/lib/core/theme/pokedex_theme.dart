import 'package:material_ui/material_ui.dart';
import 'package:mix/mix.dart';

/// Canonical Gen-1 Kanto Pokédex hardware, CRT screen, and type colors.
abstract final class PokedexColors {
  // Hardware chassis & bezel
  static const Color pokedexRed = Color(0xFFDC0A2D);
  static const Color pokedexRedDark = Color(0xFFA00720);
  static const Color pokedexRedHighlight = Color(0xFFFF4663);
  static const Color chassisBezel = Color(0xFFDEDEDE);
  static const Color chassisBezelShadow = Color(0xFFB3B3B3);
  static const Color dpadCharcoal = Color(0xFF232323);
  static const Color dpadPressed = Color(0xFF121212);
  static const Color hingeShadow = Color(0xFF8B061C);

  // Sensor & status LEDs
  static const Color sensorBlue = Color(0xFF28AAFD);
  static const Color sensorBlueGlow = Color(0xFF8AD8FF);
  static const Color sensorBlueDark = Color(0xFF0E5E99);
  static const Color ledGreen = Color(0xFF52AE5F);
  static const Color ledYellow = Color(0xFFFFCB05);
  static const Color ledRed = Color(0xFFE3350D);

  // CRT / Game Boy LCD palette
  static const Color crtGreen = Color(0xFF98CB98);
  static const Color crtScreenDark = Color(0xFF1D2920);
  static const Color crtScreenDeep = Color(0xFF131B15);
  static const Color crtScanline = Color(0x22000000);
  static const Color crtInkLight = Color(0xFFD8F0D8);
  static const Color crtInkMuted = Color(0xFF8FB893);

  // Ink / contrast
  static const Color inkDark = Color(0xFF1A1A1A);
  static const Color inkMuted = Color(0xFF5A5A5A);
  static const Color inkLight = Color(0xFFFAFAFA);

  /// Canonical colors for all 15 Gen-1 Kanto types.
  static const Map<String, Color> typeColors = {
    'Normal': Color(0xFFA8A77A),
    'Fire': Color(0xFFEE8130),
    'Water': Color(0xFF6390F0),
    'Electric': Color(0xFFF7D02C),
    'Grass': Color(0xFF7AC74C),
    'Ice': Color(0xFF96D9D6),
    'Fighting': Color(0xFFC22E28),
    'Poison': Color(0xFFA33EA1),
    'Ground': Color(0xFFE2BF65),
    'Flying': Color(0xFFA98FF3),
    'Psychic': Color(0xFFF95587),
    'Bug': Color(0xFFA6B91A),
    'Rock': Color(0xFFB6A136),
    'Ghost': Color(0xFF735797),
    'Dragon': Color(0xFF6F35FC),
  };

  /// Canonical ordering of the 15 Gen-1 types.
  static List<String> get gen1Types => typeColors.keys.toList(growable: false);

  /// Resolves a Pokémon type name (case-insensitive) to its Gen-1 color.
  static Color typeColor(String type) {
    final normalized = type.trim().toLowerCase();
    for (final entry in typeColors.entries) {
      if (entry.key.toLowerCase() == normalized) {
        return entry.value;
      }
    }
    return const Color(0xFF8A8A8A);
  }

  /// Resolves high-contrast foreground text color for a type badge background.
  static Color typeForegroundColor(String type) {
    final bg = typeColor(type);
    return bg.computeLuminance() > 0.48 ? inkDark : inkLight;
  }
}

/// Font family names declared in `pubspec.yaml`.
abstract final class PokedexFonts {
  static const String pressStart2P = 'PressStart2P';
  static const String vt323 = 'VT323';
}

/// Typography helpers for PressStart2P (headers, IDs, badges) and VT323 (body, stats, logs).
abstract final class PokedexTypography {
  static TextStyle pressStart2P({
    double size = 12,
    Color color = PokedexColors.inkDark,
    double height = 1.35,
    double letterSpacing = 0.4,
    FontWeight fontWeight = FontWeight.w400,
    List<Shadow>? shadows,
  }) {
    return TextStyle(
      fontFamily: PokedexFonts.pressStart2P,
      fontSize: size,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontWeight: fontWeight,
      shadows: shadows,
    );
  }

  static TextStyle vt323({
    double size = 20,
    Color color = PokedexColors.inkDark,
    double height = 1.15,
    double letterSpacing = 0.5,
    FontWeight fontWeight = FontWeight.w400,
    List<Shadow>? shadows,
  }) {
    return TextStyle(
      fontFamily: PokedexFonts.vt323,
      fontSize: size,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontWeight: fontWeight,
      shadows: shadows,
    );
  }

  static TextStyle get hudHeader => pressStart2P(
        size: 13,
        color: PokedexColors.inkLight,
        shadows: const [
          Shadow(color: PokedexColors.pokedexRedDark, offset: Offset(0, 2)),
        ],
      );

  static TextStyle get entryNumber => pressStart2P(
        size: 11,
        color: PokedexColors.crtInkMuted,
      );

  static TextStyle get pokemonName => pressStart2P(
        size: 15,
        color: PokedexColors.inkDark,
      );

  static TextStyle get badgeLabel => pressStart2P(
        size: 8.5,
        color: PokedexColors.inkLight,
        height: 1.1,
      );

  static TextStyle get lcdBody => vt323(
        size: 21,
        color: PokedexColors.crtInkLight,
        height: 1.2,
      );

  static TextStyle get lcdStat => vt323(
        size: 19,
        color: PokedexColors.crtGreen,
        height: 1.05,
      );

  static TextStyle get bezelLabel => vt323(
        size: 18,
        color: PokedexColors.inkDark,
      );

  /// Mix [TextStyler] preset for pixel headers.
  static TextStyler pixelTitleStyler({
    double size = 13,
    Color color = PokedexColors.inkLight,
  }) {
    return TextStyler()
        .fontFamily(PokedexFonts.pressStart2P)
        .fontSize(size)
        .color(color)
        .height(1.3)
        .letterSpacing(0.4);
  }

  /// Mix [TextStyler] preset for VT323 CRT readouts.
  static TextStyler vtReadoutStyler({
    double size = 20,
    Color color = PokedexColors.crtInkLight,
  }) {
    return TextStyler()
        .fontFamily(PokedexFonts.vt323)
        .fontSize(size)
        .color(color)
        .height(1.15)
        .letterSpacing(0.5);
  }
}

/// Mix design tokens for the Gen-1 Pokédex hardware theme.
abstract final class PokedexTokens {
  // Color tokens
  static const pokedexRed = ColorToken('pokedex.color.red');
  static const pokedexRedDark = ColorToken('pokedex.color.redDark');
  static const sensorBlue = ColorToken('pokedex.color.sensorBlue');
  static const ledGreen = ColorToken('pokedex.color.ledGreen');
  static const ledYellow = ColorToken('pokedex.color.ledYellow');
  static const ledRed = ColorToken('pokedex.color.ledRed');
  static const chassisBezel = ColorToken('pokedex.color.chassisBezel');
  static const dpadCharcoal = ColorToken('pokedex.color.dpadCharcoal');
  static const crtGreen = ColorToken('pokedex.color.crtGreen');
  static const crtScreenDark = ColorToken('pokedex.color.crtScreenDark');

  // Space tokens
  static const spaceXs = SpaceToken('pokedex.space.xs');
  static const spaceSm = SpaceToken('pokedex.space.sm');
  static const spaceMd = SpaceToken('pokedex.space.md');
  static const spaceLg = SpaceToken('pokedex.space.lg');

  // Radius tokens
  static const radiusShell = RadiusToken('pokedex.radius.shell');
  static const radiusBezel = RadiusToken('pokedex.radius.bezel');
  static const radiusScreen = RadiusToken('pokedex.radius.screen');
  static const radiusPill = RadiusToken('pokedex.radius.pill');

  // Text style tokens
  static const textPixelHeader = TextStyleToken('pokedex.text.pixelHeader');
  static const textVtReadout = TextStyleToken('pokedex.text.vtReadout');

  static Map<ColorToken, Color> get colors => {
        pokedexRed: PokedexColors.pokedexRed,
        pokedexRedDark: PokedexColors.pokedexRedDark,
        sensorBlue: PokedexColors.sensorBlue,
        ledGreen: PokedexColors.ledGreen,
        ledYellow: PokedexColors.ledYellow,
        ledRed: PokedexColors.ledRed,
        chassisBezel: PokedexColors.chassisBezel,
        dpadCharcoal: PokedexColors.dpadCharcoal,
        crtGreen: PokedexColors.crtGreen,
        crtScreenDark: PokedexColors.crtScreenDark,
      };

  static Map<SpaceToken, double> get spaces => {
        spaceXs: 4,
        spaceSm: 8,
        spaceMd: 12,
        spaceLg: 18,
      };

  static Map<RadiusToken, Radius> get radii => {
        radiusShell: const Radius.circular(18),
        radiusBezel: const Radius.circular(12),
        radiusScreen: const Radius.circular(8),
        radiusPill: const Radius.circular(6),
      };

  static Map<TextStyleToken, TextStyle> get textStyles => {
        textPixelHeader: PokedexTypography.hudHeader,
        textVtReadout: PokedexTypography.lcdBody,
      };
}

/// Wraps [child] in a [MixScope] populated with all [PokedexTokens].
Widget pokedexMixScope({required Widget child, Key? key}) {
  return MixScope(
    key: key,
    colors: PokedexTokens.colors,
    spaces: PokedexTokens.spaces,
    radii: PokedexTokens.radii,
    textStyles: PokedexTokens.textStyles,
    child: child,
  );
}

/// Reusable Mix 2.5 [BoxStyler] and [TextStyler] builders for Gen-1 Pokédex hardware UI.
abstract final class PokedexMixStyles {
  /// Red Pokédex chassis surface with beveled border.
  static BoxStyler chassisPanel({
    Color color = PokedexColors.pokedexRed,
    double radius = 16,
    EdgeInsetsGeometry padding = const EdgeInsets.all(12),
  }) {
    return BoxStyler()
        .color(color)
        .borderRadius(.circular(radius))
        .border(
          .all(
            .color(PokedexColors.pokedexRedDark).width(2.5),
          ),
        )
        .padding(.value(padding))
        .shadow(
          .color(const Color(0x44000000))
              .offset(x: 0, y: 4)
              .blurRadius(8),
        );
  }

  /// Classic `#DEDEDE` off-white inner bezel framing the CRT screen.
  static BoxStyler bezelFrame({
    double radius = 12,
    EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(12, 12, 12, 14),
  }) {
    return BoxStyler()
        .color(PokedexColors.chassisBezel)
        .borderRadius(.circular(radius))
        .border(
          .all(
            .color(PokedexColors.chassisBezelShadow).width(2),
          ),
        )
        .padding(.value(padding))
        .shadow(
          .color(const Color(0x33000000))
              .offset(x: 0, y: 3)
              .blurRadius(0),
        );
  }

  /// Recessed CRT/LCD viewport container.
  static BoxStyler crtScreen({
    bool dark = true,
    double radius = 8,
    EdgeInsetsGeometry padding = const EdgeInsets.all(10),
  }) {
    return BoxStyler()
        .color(dark ? PokedexColors.crtScreenDark : PokedexColors.crtGreen)
        .borderRadius(.circular(radius))
        .border(
          .all(
            .color(PokedexColors.dpadCharcoal).width(2.5),
          ),
        )
        .padding(.value(padding));
  }

  /// Tactile hardware button with pressed-state color/offset response.
  static BoxStyler tactileButton({
    Color color = PokedexColors.dpadCharcoal,
    Color? pressedColor,
    Color borderColor = PokedexColors.inkDark,
    double radius = 8,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: 10,
    ),
  }) {
    final activePressed =
        pressedColor ?? Color.lerp(color, Colors.black, 0.28) ?? color;

    return BoxStyler()
        .color(color)
        .borderRadius(.circular(radius))
        .border(.all(.color(borderColor).width(2)))
        .padding(.value(padding))
        .shadow(
          .color(borderColor)
              .offset(x: 0, y: 3)
              .blurRadius(0),
        )
        .onPressed(
          BoxStyler()
              .color(activePressed)
              .shadow(
                .color(borderColor)
                    .offset(x: 0, y: 1)
                    .blurRadius(0),
              ),
        )
        .onDisabled(
          BoxStyler().color(
            Color.lerp(color, PokedexColors.chassisBezelShadow, 0.45) ?? color,
          ),
        );
  }

  /// Circular LED indicator (blue lens, green ready LED, yellow scan LED, red alert LED).
  static BoxStyler ledIndicator({
    required Color color,
    double size = 14,
    bool glowing = true,
    Color rimColor = PokedexColors.inkDark,
    double rimWidth = 2,
  }) {
    var styler = BoxStyler()
        .size(size, size)
        .color(color)
        .borderRadius(.circular(size / 2))
        .border(.all(.color(rimColor).width(rimWidth)));

    if (glowing) {
      styler = styler.shadow(
        .color(color.withValues(alpha: 0.72))
            .offset(x: 0, y: 0)
            .blurRadius(size * 0.65)
            .spreadRadius(1),
      );
    }
    return styler;
  }

  /// Type badge box styler colored for the given Gen-1 Pokémon type.
  static BoxStyler typePillBox(String type, {bool compact = false}) {
    final fill = PokedexColors.typeColor(type);
    return BoxStyler()
        .color(fill)
        .borderRadius(.circular(6))
        .border(.all(.color(PokedexColors.inkDark).width(1.5)))
        .padding(
          .symmetric(
            horizontal: compact ? 7 : 10,
            vertical: compact ? 4 : 5,
          ),
        )
        .shadow(
          .color(const Color(0x44000000))
              .offset(x: 0, y: 2)
              .blurRadius(0),
        );
  }

  /// Type badge text styler with automatic foreground contrast.
  static TextStyler typePillLabel(String type, {bool compact = false}) {
    return TextStyler()
        .fontFamily(PokedexFonts.pressStart2P)
        .fontSize(compact ? 8 : 9.5)
        .color(PokedexColors.typeForegroundColor(type))
        .letterSpacing(0.5)
        .height(1.1);
  }
}

/// Mix-powered tactile Pokédex hardware button.
class PokedexTactileButton extends StatelessWidget {
  const PokedexTactileButton({
    super.key,
    this.label,
    this.icon,
    this.child,
    this.onPressed,
    this.color = PokedexColors.dpadCharcoal,
    this.foregroundColor = PokedexColors.inkLight,
    this.borderColor = PokedexColors.inkDark,
    this.radius = 8,
    this.compact = false,
    this.enabled = true,
    this.semanticsLabel,
  });

  final String? label;
  final IconData? icon;
  final Widget? child;
  final VoidCallback? onPressed;
  final Color color;
  final Color foregroundColor;
  final Color borderColor;
  final double radius;
  final bool compact;
  final bool enabled;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final isEnabled = enabled && onPressed != null;
    final padding = compact
        ? const EdgeInsets.symmetric(horizontal: 10, vertical: 7)
        : const EdgeInsets.symmetric(horizontal: 14, vertical: 10);

    final content = child ??
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: compact ? 15 : 18, color: foregroundColor),
              if (label != null) const SizedBox(width: 6),
            ],
            if (label != null)
              StyledText(
                label!,
                style: TextStyler()
                    .fontFamily(PokedexFonts.pressStart2P)
                    .fontSize(compact ? 9 : 10.5)
                    .color(foregroundColor)
                    .height(1.2),
              ),
          ],
        );

    return PressableBox(
      enabled: isEnabled,
      onPress: onPressed,
      semanticsLabel: semanticsLabel ?? label,
      style: PokedexMixStyles.tactileButton(
        color: color,
        borderColor: borderColor,
        radius: radius,
        padding: padding,
      ),
      child: content,
    );
  }
}

/// Mix-powered LED indicator (optionally animated pulse when scanning/listening).
class PokedexLedIndicator extends StatefulWidget {
  const PokedexLedIndicator({
    super.key,
    required this.color,
    this.size = 14,
    this.glowing = true,
    this.pulsing = false,
    this.rimColor = PokedexColors.inkDark,
    this.rimWidth = 2,
    this.highlightSpecular = true,
  });

  final Color color;
  final double size;
  final bool glowing;
  final bool pulsing;
  final Color rimColor;
  final double rimWidth;
  final bool highlightSpecular;

  @override
  State<PokedexLedIndicator> createState() => _PokedexLedIndicatorState();
}

class _PokedexLedIndicatorState extends State<PokedexLedIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    if (widget.pulsing) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(PokedexLedIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulsing && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.pulsing && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final effectiveColor = widget.pulsing
            ? Color.lerp(widget.color, Colors.white, _controller.value * 0.35)!
            : widget.color;
        return Box(
          style: PokedexMixStyles.ledIndicator(
            color: effectiveColor,
            size: widget.size,
            glowing: widget.glowing,
            rimColor: widget.rimColor,
            rimWidth: widget.rimWidth,
          ),
          child: widget.highlightSpecular
              ? Align(
                  alignment: const Alignment(-0.4, -0.4),
                  child: Container(
                    width: widget.size * 0.28,
                    height: widget.size * 0.28,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.72),
                      shape: BoxShape.circle,
                    ),
                  ),
                )
              : null,
        );
      },
    );
  }
}

/// Mix-powered Gen-1 Pokémon type pill badge.
class PokedexTypePill extends StatelessWidget {
  const PokedexTypePill({
    super.key,
    required this.type,
    this.compact = false,
  });

  final String type;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Box(
      style: PokedexMixStyles.typePillBox(type, compact: compact),
      child: StyledText(
        type.toUpperCase(),
        style: PokedexMixStyles.typePillLabel(type, compact: compact),
      ),
    );
  }
}

/// Material [ThemeData] configured with Gen-1 Pokédex colors & fonts.
abstract final class PokedexTheme {
  static ThemeData materialTheme() {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: PokedexColors.pokedexRed,
      onPrimary: PokedexColors.inkLight,
      secondary: PokedexColors.sensorBlue,
      onSecondary: PokedexColors.inkDark,
      tertiary: PokedexColors.ledGreen,
      onTertiary: PokedexColors.inkDark,
      error: PokedexColors.ledRed,
      onError: PokedexColors.inkLight,
      surface: PokedexColors.crtScreenDark,
      onSurface: PokedexColors.crtInkLight,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: PokedexColors.pokedexRed,
      fontFamily: PokedexFonts.vt323,
      appBarTheme: AppBarTheme(
        backgroundColor: PokedexColors.pokedexRed,
        foregroundColor: PokedexColors.inkLight,
        elevation: 0,
        titleTextStyle: PokedexTypography.hudHeader,
      ),
      textTheme: TextTheme(
        headlineMedium: PokedexTypography.pressStart2P(
          size: 16,
          color: PokedexColors.inkLight,
        ),
        titleMedium: PokedexTypography.pressStart2P(
          size: 12,
          color: PokedexColors.inkLight,
        ),
        bodyLarge: PokedexTypography.lcdBody,
        bodyMedium: PokedexTypography.vt323(
          size: 18,
          color: PokedexColors.crtInkLight,
        ),
        labelMedium: PokedexTypography.badgeLabel,
      ),
    );
  }
}
