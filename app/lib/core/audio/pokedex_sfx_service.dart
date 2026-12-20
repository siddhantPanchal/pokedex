import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 8-bit UI sound effects generated into `assets/audio/sfx/`.
enum PokedexSfx {
  open('audio/sfx/sfx_open.wav'),
  beep('audio/sfx/sfx_beep.wav'),
  scan('audio/sfx/sfx_scan.wav'),
  lock('audio/sfx/sfx_lock.wav'),
  register('audio/sfx/sfx_register.wav'),
  error('audio/sfx/sfx_error.wav');

  const PokedexSfx(this.assetPath);

  /// Asset path relative to `AudioCache.instance.prefix` (`assets/`).
  final String assetPath;
}

/// Abstracts low-level audio playback so unit tests can run without platform channels.
abstract interface class PokedexAudioAdapter {
  Future<void> playAsset(String assetPath, {required bool lowLatency, required double volume});
  Future<void> stop();
  Future<void> dispose();
}

class _AudioplayersAdapter implements PokedexAudioAdapter {
  _AudioplayersAdapter({required PlayerMode initialMode})
      : _player = AudioPlayer()..setPlayerMode(initialMode);

  final AudioPlayer _player;

  @override
  Future<void> playAsset(
    String assetPath, {
    required bool lowLatency,
    required double volume,
  }) async {
    await _player.setPlayerMode(
      lowLatency ? PlayerMode.lowLatency : PlayerMode.mediaPlayer,
    );
    await _player.setReleaseMode(ReleaseMode.stop);
    await _player.setVolume(volume.clamp(0.0, 1.0));
    await _player.play(AssetSource(assetPath));
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

/// No-op adapter for headless tests or muted runs.
class NoopPokedexAudioAdapter implements PokedexAudioAdapter {
  const NoopPokedexAudioAdapter();

  @override
  Future<void> playAsset(
    String assetPath, {
    required bool lowLatency,
    required double volume,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// Plays 8-bit Gen-1 UI SFX (`assets/audio/sfx/*.wav`) and Pokémon cries (`assets/audio/cries/*.ogg`).
class PokedexSfxService {
  PokedexSfxService({
    PokedexAudioAdapter? sfxAdapter,
    PokedexAudioAdapter? cryAdapter,
    bool muted = false,
  })  : _sfxAdapter =
            sfxAdapter ?? _AudioplayersAdapter(initialMode: PlayerMode.lowLatency),
        _cryAdapter =
            cryAdapter ?? _AudioplayersAdapter(initialMode: PlayerMode.mediaPlayer) {
    _muted = muted;
  }

  /// Creates a test-safe instance that never touches platform audio plugins.
  factory PokedexSfxService.noop({bool muted = false}) {
    return PokedexSfxService(
      sfxAdapter: const NoopPokedexAudioAdapter(),
      cryAdapter: const NoopPokedexAudioAdapter(),
      muted: muted,
    );
  }

  final PokedexAudioAdapter _sfxAdapter;
  final PokedexAudioAdapter _cryAdapter;

  bool _muted = false;
  bool _disposed = false;

  bool get isMuted => _muted;

  void setMuted(bool muted) {
    _muted = muted;
    if (muted) {
      stopAll();
    }
  }

  Future<void> playSfx(PokedexSfx sfx, {double volume = 0.85}) async {
    if (_disposed || _muted) return;
    await _safeRun(() async {
      await _sfxAdapter.playAsset(
        sfx.assetPath,
        lowLatency: true,
        volume: volume,
      );
    });
  }

  Future<void> playOpen() => playSfx(PokedexSfx.open);
  Future<void> playBeep() => playSfx(PokedexSfx.beep);
  Future<void> playScan() => playSfx(PokedexSfx.scan);
  Future<void> playLock() => playSfx(PokedexSfx.lock);
  Future<void> playRegister() => playSfx(PokedexSfx.register);
  Future<void> playError() => playSfx(PokedexSfx.error);

  /// Plays the Gen-1 8-bit cry for [pokemonId] (`1..151`).
  Future<void> playPokemonCry(int pokemonId, {double volume = 0.95}) async {
    if (_disposed || _muted) return;
    if (pokemonId < 1 || pokemonId > 151) {
      await playError();
      return;
    }
    await _safeRun(() async {
      await _cryAdapter.stop();
      await _cryAdapter.playAsset(
        'audio/cries/$pokemonId.ogg',
        lowLatency: false,
        volume: volume,
      );
    });
  }

  Future<void> stopCry() async {
    if (_disposed) return;
    await _safeRun(_cryAdapter.stop);
  }

  Future<void> stopAll() async {
    if (_disposed) return;
    await _safeRun(_sfxAdapter.stop);
    await _safeRun(_cryAdapter.stop);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _safeRun(_sfxAdapter.dispose);
    await _safeRun(_cryAdapter.dispose);
  }

  Future<void> _safeRun(Future<void> Function() action) async {
    try {
      await action();
    } on MissingPluginException catch (e) {
      debugPrint('PokedexSfxService skipped (no audio plugin): $e');
    } on PlatformException catch (e) {
      debugPrint('PokedexSfxService platform audio error: $e');
    } catch (e) {
      debugPrint('PokedexSfxService audio error: $e');
    }
  }
}
