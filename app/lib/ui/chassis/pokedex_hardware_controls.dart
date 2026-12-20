import 'package:material_ui/material_ui.dart';
import 'package:mix/mix.dart';

import '../../core/providers/app_providers.dart';
import '../../core/theme/pokedex_theme.dart';

/// Top sapphire-blue Pokédex optical dome lens (`#28AAFD`) that glows and pulses
/// with real-time [voiceAmplitude] (`0.0..1.0`) and [ledStatus].
class PokedexBlueDomeLens extends StatefulWidget {
  const PokedexBlueDomeLens({
    super.key,
    required this.ledStatus,
    this.voiceAmplitude = 0.0,
    this.size = 46,
  });

  final PokedexLedStatus ledStatus;
  final double voiceAmplitude;
  final double size;

  @override
  State<PokedexBlueDomeLens> createState() => _PokedexBlueDomeLensState();
}

class _PokedexBlueDomeLensState extends State<PokedexBlueDomeLens>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  bool get _shouldPulse =>
      widget.ledStatus == PokedexLedStatus.scanning ||
      widget.ledStatus == PokedexLedStatus.listening ||
      widget.ledStatus == PokedexLedStatus.speaking ||
      widget.ledStatus == PokedexLedStatus.alert;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    if (_shouldPulse) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant PokedexBlueDomeLens oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldPulse && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!_shouldPulse && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.value = 0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final amp = widget.voiceAmplitude.clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final pulse = _shouldPulse ? _pulseController.value : 0.0;
        final intensity = (amp * 0.8 + pulse * 0.5).clamp(0.0, 1.0);

        final baseColor = switch (widget.ledStatus) {
          PokedexLedStatus.alert =>
            Color.lerp(PokedexColors.sensorBlue, PokedexColors.ledRed, 0.45)!,
          PokedexLedStatus.scanning => Color.lerp(
              PokedexColors.sensorBlue, PokedexColors.sensorBlueGlow, 0.35)!,
          _ => Color.lerp(
              PokedexColors.sensorBlue,
              PokedexColors.sensorBlueGlow,
              intensity * 0.55,
            )!,
        };

        final glowColor = widget.ledStatus == PokedexLedStatus.alert
            ? PokedexColors.ledRed
            : PokedexColors.sensorBlueGlow;

        return Semantics(
          label: 'Dexter sensor dome ${widget.ledStatus.name}',
          child: Container(
            key: const ValueKey('pokedex_blue_dome_lens'),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: PokedexColors.inkLight,
              border: Border.all(color: PokedexColors.inkDark, width: 2.5),
              boxShadow: [
                BoxShadow(
                  color: glowColor.withValues(alpha: 0.32 + intensity * 0.52),
                  blurRadius: 8 + intensity * 16,
                  spreadRadius: intensity * 3.5,
                ),
              ],
            ),
            padding: EdgeInsets.all(widget.size * 0.095),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: PokedexColors.sensorBlueDark,
                  width: 1.5,
                ),
                gradient: RadialGradient(
                  center: const Alignment(-0.32, -0.35),
                  colors: [
                    Color.lerp(
                      PokedexColors.sensorBlueGlow,
                      Colors.white,
                      intensity * 0.45,
                    )!,
                    baseColor,
                    PokedexColors.sensorBlueDark,
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
              child: Align(
                alignment: const Alignment(-0.42, -0.42),
                child: Container(
                  width: widget.size * 0.24,
                  height: widget.size * 0.16,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(widget.size),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Red, Yellow, Green hardware indicator LEDs next to the Blue Dome Lens.
class PokedexStatusLeds extends StatelessWidget {
  const PokedexStatusLeds({
    super.key,
    required this.ledStatus,
    this.ledSize = 13,
    this.spacing = 7,
  });

  final PokedexLedStatus ledStatus;
  final double ledSize;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PokedexLedIndicator(
          color: PokedexColors.ledRed,
          size: ledSize,
          glowing: ledStatus == PokedexLedStatus.alert ||
              ledStatus == PokedexLedStatus.listening,
          pulsing: ledStatus == PokedexLedStatus.alert,
        ),
        SizedBox(width: spacing),
        PokedexLedIndicator(
          color: PokedexColors.ledYellow,
          size: ledSize,
          glowing: ledStatus == PokedexLedStatus.scanning ||
              ledStatus == PokedexLedStatus.listening,
          pulsing: ledStatus == PokedexLedStatus.scanning ||
              ledStatus == PokedexLedStatus.listening,
        ),
        SizedBox(width: spacing),
        PokedexLedIndicator(
          color: PokedexColors.ledGreen,
          size: ledSize,
          glowing: ledStatus == PokedexLedStatus.ready ||
              ledStatus == PokedexLedStatus.speaking,
          pulsing: ledStatus == PokedexLedStatus.speaking,
        ),
      ],
    );
  }
}

/// Three classic horizontal speaker grille slots on the lower-right bezel.
class PokedexSpeakerGrille extends StatelessWidget {
  const PokedexSpeakerGrille({
    super.key,
    required this.onTap,
    this.width = 40,
  });

  final VoidCallback onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Speak or replay Pokémon cry',
      child: InkWell(
        key: const ValueKey('speaker_grille_button'),
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (index) {
              return Container(
                width: width,
                height: 3.2,
                margin: EdgeInsets.only(bottom: index == 2 ? 0 : 3),
                decoration: BoxDecoration(
                  color: PokedexColors.dpadCharcoal,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.white54,
                      offset: Offset(0, 0.8),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// Green `#52AE5F` mini-LCD readout showing active entry, scanner state, or Dexter ticker.
class PokedexGreenMiniLcd extends StatelessWidget {
  const PokedexGreenMiniLcd({
    super.key,
    required this.primaryText,
    this.secondaryText,
    this.onTap,
    this.compact = false,
  });

  final String primaryText;
  final String? secondaryText;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final screen = Container(
      key: const ValueKey('green_mini_lcd'),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 5 : 7,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            PokedexColors.crtGreen,
            PokedexColors.ledGreen,
          ],
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: PokedexColors.inkDark, width: 2.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x44000000),
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            primaryText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PokedexTypography.pressStart2P(
              size: compact ? 8 : 9,
              color: const Color(0xFF0E2412),
              height: 1.2,
            ),
          ),
          if (secondaryText != null && secondaryText!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              secondaryText!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PokedexTypography.vt323(
                size: compact ? 15 : 17,
                color: const Color(0xFF15341B),
                height: 1.0,
              ),
            ),
          ],
        ],
      ),
    );

    if (onTap == null) return screen;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: screen,
      ),
    );
  }
}

/// Interactive black cross D-Pad with Up/Down (Pokémon/scroll) & Left/Right (detail tabs).
class PokedexDPad extends StatelessWidget {
  const PokedexDPad({
    super.key,
    required this.onUp,
    required this.onDown,
    required this.onLeft,
    required this.onRight,
    this.size = 108,
  });

  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final double size;

  @override
  Widget build(BuildContext context) {
    final arm = size / 3;
    return SizedBox(
      width: size,
      height: size,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: arm, height: arm),
              _DPadArmButton(
                key: const ValueKey('dpad_up'),
                width: arm,
                height: arm,
                icon: Icons.arrow_drop_up,
                semanticsLabel: 'D-Pad Up',
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(6)),
                onTap: onUp,
              ),
              SizedBox(width: arm, height: arm),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DPadArmButton(
                key: const ValueKey('dpad_left'),
                width: arm,
                height: arm,
                icon: Icons.arrow_left,
                semanticsLabel: 'D-Pad Left',
                borderRadius:
                    const BorderRadius.horizontal(left: Radius.circular(6)),
                onTap: onLeft,
              ),
              Container(
                width: arm,
                height: arm,
                color: PokedexColors.dpadCharcoal,
                alignment: Alignment.center,
                child: Container(
                  width: arm * 0.56,
                  height: arm * 0.56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: PokedexColors.dpadPressed,
                    border: Border.all(
                      color: PokedexColors.inkDark,
                      width: 1,
                    ),
                  ),
                ),
              ),
              _DPadArmButton(
                key: const ValueKey('dpad_right'),
                width: arm,
                height: arm,
                icon: Icons.arrow_right,
                semanticsLabel: 'D-Pad Right',
                borderRadius:
                    const BorderRadius.horizontal(right: Radius.circular(6)),
                onTap: onRight,
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: arm, height: arm),
              _DPadArmButton(
                key: const ValueKey('dpad_down'),
                width: arm,
                height: arm,
                icon: Icons.arrow_drop_down,
                semanticsLabel: 'D-Pad Down',
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(6)),
                onTap: onDown,
              ),
              SizedBox(width: arm, height: arm),
            ],
          ),
        ],
      ),
    );
  }
}

class _DPadArmButton extends StatefulWidget {
  const _DPadArmButton({
    super.key,
    required this.width,
    required this.height,
    required this.icon,
    required this.semanticsLabel,
    required this.borderRadius,
    required this.onTap,
  });

  final double width;
  final double height;
  final IconData icon;
  final String semanticsLabel;
  final BorderRadius borderRadius;
  final VoidCallback onTap;

  @override
  State<_DPadArmButton> createState() => _DPadArmButtonState();
}

class _DPadArmButtonState extends State<_DPadArmButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticsLabel,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          widget.onTap();
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 70),
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: _pressed
                ? PokedexColors.dpadPressed
                : PokedexColors.dpadCharcoal,
            borderRadius: widget.borderRadius,
            border: Border.all(color: PokedexColors.inkDark, width: 1.8),
            boxShadow: _pressed
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x66000000),
                      offset: Offset(0, 2.5),
                    ),
                  ],
          ),
          child: Icon(
            widget.icon,
            size: widget.width * 0.72,
            color: const Color(0xFF9C9C9C),
          ),
        ),
      ),
    );
  }
}

/// Classic Gen-1 2x5 Blue 0–9 Numeric Keypad (`1..5`, `6..0`) with `CLR`, `OK`, `MODE`.
class PokedexNumericKeypad extends StatelessWidget {
  const PokedexNumericKeypad({
    super.key,
    required this.digitBuffer,
    required this.onDigit,
    required this.onClear,
    required this.onConfirm,
    required this.onCycleMode,
    this.errorText,
    this.compact = false,
  });

  final String digitBuffer;
  final ValueChanged<int> onDigit;
  final VoidCallback onClear;
  final VoidCallback onConfirm;
  final VoidCallback onCycleMode;
  final String? errorText;
  final bool compact;

  static const List<int> _topRow = [1, 2, 3, 4, 5];
  static const List<int> _bottomRow = [6, 7, 8, 9, 0];

  @override
  Widget build(BuildContext context) {
    final displayBuffer = errorText ??
        '#${digitBuffer.padLeft(3, '-')}';
    final keyHeight = compact ? 30.0 : 38.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Jump code buffer + CLR / OK / MODE bar
        Row(
          children: [
            Container(
              key: const ValueKey('keypad_buffer_readout'),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 7 : 10,
                vertical: compact ? 4 : 5,
              ),
              decoration: BoxDecoration(
                color: PokedexColors.crtScreenDeep,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: PokedexColors.inkDark, width: 1.5),
              ),
              child: Text(
                displayBuffer,
                style: PokedexTypography.pressStart2P(
                  size: compact ? 8 : 9.5,
                  color: errorText != null
                      ? PokedexColors.ledRed
                      : PokedexColors.sensorBlueGlow,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: PokedexTactileButton(
                key: const ValueKey('keypad_clr'),
                label: 'CLR',
                compact: true,
                color: PokedexColors.dpadCharcoal,
                onPressed: onClear,
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: PokedexTactileButton(
                key: const ValueKey('keypad_ok'),
                label: 'OK',
                compact: true,
                color: PokedexColors.ledGreen,
                foregroundColor: PokedexColors.inkDark,
                onPressed: onConfirm,
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: PokedexTactileButton(
                key: const ValueKey('keypad_mode'),
                label: 'MODE',
                compact: true,
                color: PokedexColors.sensorBlueDark,
                onPressed: onCycleMode,
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 5 : 7),
        // 2x5 Blue Numeric Keys
        Row(
          children: [
            for (final digit in _topRow) ...[
              Expanded(
                child: _BlueDigitKey(
                  key: ValueKey('keypad_$digit'),
                  digit: digit,
                  height: keyHeight,
                  onTap: () => onDigit(digit),
                ),
              ),
              if (digit != _topRow.last) const SizedBox(width: 4),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final digit in _bottomRow) ...[
              Expanded(
                child: _BlueDigitKey(
                  key: ValueKey('keypad_$digit'),
                  digit: digit,
                  height: keyHeight,
                  onTap: () => onDigit(digit),
                ),
              ),
              if (digit != _bottomRow.last) const SizedBox(width: 4),
            ],
          ],
        ),
      ],
    );
  }
}

class _BlueDigitKey extends StatelessWidget {
  const _BlueDigitKey({
    super.key,
    required this.digit,
    required this.height,
    required this.onTap,
  });

  final int digit;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: PressableBox(
        onPress: onTap,
        semanticsLabel: 'Keypad $digit',
        style: PokedexMixStyles.tactileButton(
          color: PokedexColors.sensorBlue,
          pressedColor: PokedexColors.sensorBlueDark,
          borderColor: PokedexColors.inkDark,
          radius: 5,
          padding: EdgeInsets.zero,
        ),
        child: Center(
          child: StyledText(
            '$digit',
            style: TextStyler()
                .fontFamily(PokedexFonts.pressStart2P)
                .fontSize(10.5)
                .color(PokedexColors.inkDark),
          ),
        ),
      ),
    );
  }
}

/// Cylindrical crimson hinge joining the Left & Right flaps in Landscape clamshell mode.
class PokedexHingeSpine extends StatelessWidget {
  const PokedexHingeSpine({super.key, this.width = 22});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('landscape_clamshell_hinge'),
      width: width,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: PokedexColors.inkDark, width: 2),
        gradient: const LinearGradient(
          colors: [
            PokedexColors.hingeShadow,
            PokedexColors.pokedexRedHighlight,
            PokedexColors.pokedexRed,
            PokedexColors.hingeShadow,
          ],
          stops: [0.0, 0.28, 0.65, 1.0],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _jointBand(),
          _jointBand(),
        ],
      ),
    );
  }

  Widget _jointBand() {
    return Container(
      height: 16,
      decoration: const BoxDecoration(
        color: PokedexColors.hingeShadow,
        border: Border.symmetric(
          horizontal: BorderSide(color: PokedexColors.inkDark, width: 1.5),
        ),
      ),
    );
  }
}
