import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import '../models/track_model.dart';

enum AppThemeColor { red, blue, pink, violet }

class _ThemePalette {
  final String label;
  final Color accent;
  final Color accentSoft;
  final Color discStart;
  final Color discEnd;
  final Color bgTop;
  final Color bgMid;

  const _ThemePalette({
    required this.label,
    required this.accent,
    required this.accentSoft,
    required this.discStart,
    required this.discEnd,
    required this.bgTop,
    required this.bgMid,
  });
}

const Map<AppThemeColor, _ThemePalette> _kThemes = {
  AppThemeColor.red: _ThemePalette(
    label: 'Red',
    accent: Color(0xFFFF4D6D),
    accentSoft: Color(0xFFFF9EBB),
    discStart: Color(0xFFB81D3B),
    discEnd: Color(0xFF3A0914),
    bgTop: Color(0xFF7A1429),
    bgMid: Color(0xFF2D0912),
  ),
  AppThemeColor.blue: _ThemePalette(
    label: 'Blue',
    accent: Color(0xFF38BDF8),
    accentSoft: Color(0xFF93E2FF),
    discStart: Color(0xFF0284C7),
    discEnd: Color(0xFF0A2442),
    bgTop: Color(0xFF0C4A6E),
    bgMid: Color(0xFF081B2E),
  ),
  AppThemeColor.pink: _ThemePalette(
    label: 'Pink',
    accent: Color(0xFFF472B6),
    accentSoft: Color(0xFFFBCFE8),
    discStart: Color(0xFFDB2777),
    discEnd: Color(0xFF3B0D24),
    bgTop: Color(0xFF831843),
    bgMid: Color(0xFF2B091A),
  ),
  AppThemeColor.violet: _ThemePalette(
    label: 'Violet',
    accent: Color(0xFFC084FC),
    accentSoft: Color(0xFFE9D5FF),
    discStart: Color(0xFF9333EA),
    discEnd: Color(0xFF2E1052),
    bgTop: Color(0xFF6B21A8),
    bgMid: Color(0xFF240C3D),
  ),
};

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin {
  AudioPlayer? _player;
  final OnAudioQuery _audioQuery = OnAudioQuery();
  late final AnimationController _vinylController;

  final List<TrackModel> _tracks = [];
  final List<String?> _trackUris = [];
  final Set<String> _favoriteKeys = {};

  AppThemeColor _themeColor = AppThemeColor.violet;
  int _currentIndex = -1;
  int _tabIndex = 0; // 0 = Vinyl, 1 = List of Songs, 2 = Favorites
  bool _isPlaying = false;
  bool _isScanning = false;
  bool _isRepeat = false;
  final bool _isShuffle = false;
  bool _isScrubbing = false;
  bool _isAdjustingVolume = false;

  double _volume = 1.0;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  int _lastDisplayedSecond = -1;

  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _positionSub;

  @override
  void initState() {
    super.initState();
    _vinylController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    );
    _attachPlayer();
  }

  String _trackKey(TrackModel track, String? uri) {
    if (track.path.isNotEmpty) return track.path;
    if (uri != null && uri.isNotEmpty) return uri;
    return '${track.title}__${track.artist}__${track.duration.inMilliseconds}';
  }

  bool _isFavoriteIndex(int index) {
    if (index < 0 || index >= _tracks.length) return false;
    final uri = index < _trackUris.length ? _trackUris[index] : null;
    return _favoriteKeys.contains(_trackKey(_tracks[index], uri));
  }

  Future<void> _cancelPlayerSubscriptions() async {
    await _stateSub?.cancel();
    await _durationSub?.cancel();
    await _positionSub?.cancel();
    _stateSub = null;
    _durationSub = null;
    _positionSub = null;
  }

  Future<void> _attachPlayer({bool recreate = false}) async {
    await _cancelPlayerSubscriptions();

    if (recreate && _player != null) {
      try {
        await _player!.dispose();
      } catch (_) {}
      _player = null;
    }

    _player ??= AudioPlayer();
    final activePlayer = _player!;

    _stateSub = activePlayer.playerStateStream.listen(
      (state) {
        if (!mounted) return;
        final playing =
            state.playing && state.processingState != ProcessingState.completed;
        if (playing != _isPlaying) {
          setState(() => _isPlaying = playing);
        }
        if (playing && !_isScrubbing) {
          if (!_vinylController.isAnimating) {
            _vinylController.repeat();
          }
        } else {
          if (_vinylController.isAnimating) {
            _vinylController.stop();
          }
        }

        if (state.processingState == ProcessingState.completed &&
            _tracks.isNotEmpty) {
          if (_isRepeat) {
            // LoopMode.one handles repeat natively on the player.
            return;
          } else if (_isShuffle && _tracks.length > 1) {
            final next = math.Random().nextInt(_tracks.length);
            _playAt(
              next == _currentIndex ? (next + 1) % _tracks.length : next,
            );
          } else {
            _playAt((_currentIndex + 1) % _tracks.length);
          }
        }
      },
      onError: (_) {},
    );

    _durationSub = activePlayer.durationStream.listen(
      (d) {
        if (mounted && d != null && d > Duration.zero && d != _duration) {
          setState(() => _duration = d);
        }
      },
      onError: (_) {},
    );

    _positionSub = activePlayer.positionStream.listen(
      (p) {
        if (!mounted || _isScrubbing) return;
        final sec = p.inSeconds;
        if (sec != _lastDisplayedSecond) {
          _lastDisplayedSecond = sec;
          setState(() => _position = p);
        }
      },
      onError: (_) {},
    );
  }

  Future<AudioPlayer> _getReadyPlayer() async {
    if (_player == null) {
      await _attachPlayer(recreate: false);
    }
    return _player!;
  }

  Future<void> _scanAllDeviceSongs() async {
    if (_isScanning) return;
    setState(() => _isScanning = true);

    try {
      bool granted = await _audioQuery.permissionsStatus();
      if (!granted) {
        granted = await _audioQuery.permissionsRequest();
      }

      if (!granted) {
        if (mounted) {
          setState(() => _isScanning = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Please allow audio permission to scan device songs.',
              ),
            ),
          );
        }
        return;
      }

      final songs = await _audioQuery.querySongs(
        sortType: SongSortType.TITLE,
        orderType: OrderType.ASC_OR_SMALLER,
        uriType: UriType.EXTERNAL,
        ignoreCase: true,
      );

      final found = <TrackModel>[];
      final uris = <String?>[];
      for (final s in songs) {
        final hasPath = s.data.trim().isNotEmpty;
        final hasUri = s.uri != null && s.uri!.trim().isNotEmpty;
        if (!hasPath && !hasUri) continue;

        found.add(
          TrackModel(
            title: s.title.trim().isNotEmpty ? s.title : s.displayNameWOExt,
            artist: (s.artist == null || s.artist == '<unknown>')
                ? 'Unknown Artist'
                : s.artist!,
            path: s.data.trim(),
            duration: Duration(milliseconds: s.duration ?? 0),
          ),
        );
        uris.add(s.uri?.trim());
      }

      if (!mounted) return;
      setState(() {
        _tracks
          ..clear()
          ..addAll(found);
        _trackUris
          ..clear()
          ..addAll(uris);
        if (_tracks.isNotEmpty &&
            (_currentIndex < 0 || _currentIndex >= _tracks.length)) {
          _currentIndex = 0;
          _duration = _tracks[0].duration;
        }
        _isScanning = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            _tracks.isEmpty
                ? 'No songs found on device.'
                : 'Scanned ${_tracks.length} songs.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isScanning = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Scan error: $e')),
      );
    }
  }

  Future<void> _playAt(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final uri = index < _trackUris.length ? _trackUris[index] : null;

    _lastDisplayedSecond = 0;
    setState(() {
      _currentIndex = index;
      _tabIndex = 0;
      _position = Duration.zero;
      _duration = track.duration > Duration.zero
          ? track.duration
          : const Duration(minutes: 3);
      _isPlaying = false;
    });
    _vinylController.stop();

    try {
      AudioPlayer player = await _getReadyPlayer();

      Future<void> configureAndLoad(AudioPlayer p) async {
        try {
          await p.stop();
        } catch (_) {}
        await p.setLoopMode(_isRepeat ? LoopMode.one : LoopMode.off);
        await p.setVolume(_volume);

        bool loaded = false;
        Object? lastErr;

        if (uri != null && uri.isNotEmpty) {
          try {
            await p.setAudioSource(AudioSource.uri(Uri.parse(uri)));
            loaded = true;
          } catch (e) {
            lastErr = e;
          }
        }

        if (!loaded && track.path.isNotEmpty) {
          try {
            final file = File(track.path);
            if (await file.exists()) {
              await p.setAudioSource(AudioSource.file(track.path));
              loaded = true;
            }
          } catch (e) {
            lastErr = e;
          }
        }

        if (!loaded) {
          throw Exception(lastErr ?? 'Unable to load audio source.');
        }

        await p.play();
      }

      try {
        await configureAndLoad(player);
      } catch (e) {
        final msg = e.toString();
        if (msg.contains('already exists') || msg.contains('Platform player')) {
          await _attachPlayer(recreate: true);
          player = await _getReadyPlayer();
          await configureAndLoad(player);
        } else {
          rethrow;
        }
      }

      if (mounted) {
        setState(() => _isPlaying = true);
        _vinylController.repeat();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPlaying = false);
      _vinylController.stop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Text('Play error: $e'),
        ),
      );
    }
  }

  Future<void> _playNext() async {
    if (_tracks.isEmpty) return;
    if (_isShuffle && _tracks.length > 1) {
      final next = math.Random().nextInt(_tracks.length);
      await _playAt(next == _currentIndex ? (next + 1) % _tracks.length : next);
    } else {
      final base = _currentIndex < 0 ? 0 : _currentIndex;
      await _playAt((base + 1) % _tracks.length);
    }
  }

  Future<void> _playPrevious() async {
    if (_tracks.isEmpty) return;
    final base = _currentIndex < 0 ? 0 : _currentIndex;
    final prev = (base - 1 + _tracks.length) % _tracks.length;
    await _playAt(prev);
  }

  Future<void> _togglePlay() async {
    if (_tracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 2),
          content: Text(
            'Tap the scan icon at the top to load your songs.',
          ),
        ),
      );
      return;
    }

    if (_isPlaying) {
      try {
        await _player?.pause();
      } catch (_) {}
      if (mounted) {
        setState(() => _isPlaying = false);
      }
      _vinylController.stop();
    } else if (_currentIndex < 0) {
      await _playAt(0);
    } else {
      try {
        final player = await _getReadyPlayer();
        await player.setLoopMode(_isRepeat ? LoopMode.one : LoopMode.off);
        await player.setVolume(_volume);
        await player.play();
        if (mounted) {
          setState(() => _isPlaying = true);
        }
        _vinylController.repeat();
      } catch (_) {
        await _playAt(_currentIndex);
      }
    }
  }

  Future<void> _toggleRepeat() async {
    final nextRepeat = !_isRepeat;
    setState(() => _isRepeat = nextRepeat);
    try {
      await _player?.setLoopMode(nextRepeat ? LoopMode.one : LoopMode.off);
    } catch (_) {}
  }

  void _cycleThemeColor() {
    const values = AppThemeColor.values;
    final nextIndex = (values.indexOf(_themeColor) + 1) % values.length;
    setState(() => _themeColor = values[nextIndex]);
  }

  void _toggleFavorite(int index) {
    if (index < 0 || index >= _tracks.length) return;
    final uri = index < _trackUris.length ? _trackUris[index] : null;
    final key = _trackKey(_tracks[index], uri);
    setState(() {
      if (_favoriteKeys.contains(key)) {
        _favoriteKeys.remove(key);
      } else {
        _favoriteKeys.add(key);
      }
    });
  }

  void _adjustVolumeByVerticalDelta(double dy) {
    // Slide up (dy < 0) = increase volume; slide down (dy > 0) = decrease volume
    final nextVol = (_volume - (dy / 140.0)).clamp(0.0, 1.0);
    setState(() {
      _isAdjustingVolume = true;
      _volume = nextVol;
    });
    _player?.setVolume(nextVol).catchError((_) {});
  }

  void _finishVolumeSlide() {
    if (!_isAdjustingVolume) return;
    setState(() => _isAdjustingVolume = false);
  }

  Widget _buildSideVolumeGestureZone({
    required double height,
    required AlignmentGeometry alignment,
  }) {
    return Align(
      alignment: alignment,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragUpdate: (details) =>
            _adjustVolumeByVerticalDelta(details.delta.dy),
        onVerticalDragEnd: (_) => _finishVolumeSlide(),
        onVerticalDragCancel: () => _finishVolumeSlide(),
        child: SizedBox(
          width: 44,
          height: height,
        ),
      ),
    );
  }

  Future<void> _seekToArcRatio(double ratio) async {
    if (_currentIndex < 0 || _duration <= Duration.zero) return;
    final clamped = ratio.clamp(0.0, 1.0);
    final targetMs = (_duration.inMilliseconds * clamped).round();
    final target = Duration(milliseconds: targetMs);

    _lastDisplayedSecond = target.inSeconds;
    setState(() {
      _isScrubbing = false;
      _position = target;
    });

    try {
      await _player?.seek(target);
    } catch (_) {}
    if (_isPlaying && !_vinylController.isAnimating) {
      _vinylController.repeat();
    }
  }

  void _scrubVinylByDelta(Offset localPos, Offset delta, Size boxSize) {
    if (_currentIndex < 0 || _duration <= Duration.zero) return;
    final center = Offset(boxSize.width / 2, boxSize.height / 2);
    final prevPos = localPos - delta;
    final prevAngle =
        math.atan2(prevPos.dy - center.dy, prevPos.dx - center.dx);
    final currAngle =
        math.atan2(localPos.dy - center.dy, localPos.dx - center.dx);

    var dAngle = currAngle - prevAngle;
    if (dAngle > math.pi) dAngle -= math.pi * 2;
    if (dAngle < -math.pi) dAngle += math.pi * 2;

    final nextTurns = (_vinylController.value + (dAngle / (math.pi * 2))) % 1.0;
    _vinylController.value = nextTurns < 0 ? nextTurns + 1.0 : nextTurns;

    final seekDeltaMs = ((dAngle / (math.pi * 2)) * 12000).round();
    final targetMs = (_position.inMilliseconds + seekDeltaMs)
        .clamp(0, _duration.inMilliseconds);

    _lastDisplayedSecond = targetMs ~/ 1000;
    setState(() {
      _isScrubbing = true;
      _position = Duration(milliseconds: targetMs);
    });
  }

  Future<void> _finishVinylScrub() async {
    if (!_isScrubbing) return;
    final target = _position;
    _lastDisplayedSecond = target.inSeconds;
    setState(() => _isScrubbing = false);
    try {
      await _player?.seek(target);
    } catch (_) {}
    if (_isPlaying) {
      _vinylController.repeat();
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString();
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _cancelPlayerSubscriptions();
    _vinylController.dispose();
    final p = _player;
    _player = null;
    if (p != null) {
      p.dispose().catchError((_) {});
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = _kThemes[_themeColor]!;
    final track = (_currentIndex >= 0 && _currentIndex < _tracks.length)
        ? _tracks[_currentIndex]
        : null;
    final progress = _duration.inMilliseconds > 0
        ? (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final favoriteIndices = <int>[];
    for (var i = 0; i < _tracks.length; i++) {
      if (_isFavoriteIndex(i)) {
        favoriteIndices.add(i);
      }
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0A0710),
      body: Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0.0, -0.45),
            radius: 1.2,
            colors: [
              palette.bgTop,
              palette.bgMid,
              const Color(0xFF09060E),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildTopBar(palette),
              Expanded(
                child: _tabIndex == 0
                    ? _buildVinylView(track, progress, palette)
                    : _tabIndex == 1
                        ? _buildTrackListView(
                            indices: List.generate(_tracks.length, (i) => i),
                            emptyText:
                                'No scanned songs found. Tap the scan icon above.',
                            palette: palette,
                          )
                        : _buildTrackListView(
                            indices: favoriteIndices,
                            emptyText: 'No favorite songs yet.',
                            palette: palette,
                          ),
              ),
              _buildBottomNav(palette),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(_ThemePalette palette) {
    final isFav = _isFavoriteIndex(_currentIndex);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          GestureDetector(
            onTap: () => setState(() => _tabIndex = 0),
            child: Text(
              'Mpr3nz',
              style: TextStyle(
                color: palette.accentSoft,
                fontSize: 17,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: _isScanning ? null : _scanAllDeviceSongs,
                tooltip: 'Scan',
                icon: _isScanning
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: palette.accentSoft,
                        ),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        color: Colors.white70,
                        size: 22,
                      ),
              ),
              IconButton(
                onPressed: _currentIndex < 0
                    ? null
                    : () => _toggleFavorite(_currentIndex),
                tooltip: 'Favorites',
                icon: Icon(
                  isFav ? Icons.favorite : Icons.favorite_border,
                  color: isFav ? palette.accent : Colors.white70,
                  size: 22,
                ),
              ),
              IconButton(
                onPressed: _cycleThemeColor,
                tooltip: 'Theme: ${palette.label}',
                icon: Icon(
                  Icons.palette_outlined,
                  color: palette.accent,
                  size: 22,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVinylView(
    TrackModel? track,
    double progress,
    _ThemePalette palette,
  ) {
    final songTitle = track?.title ?? 'No Track Selected';
    final volPercent = (_volume * 100).round();
    final progressText = _isAdjustingVolume
        ? 'Volume: $volPercent%'
        : _isScrubbing
            ? 'Seeking... ${_fmt(_position)} / ${_fmt(_duration)}'
            : _isRepeat
                ? '${_fmt(_position)} / ${_fmt(_duration)} • Repeat'
                : '${_fmt(_position)} / ${_fmt(_duration)}';

    return LayoutBuilder(
      builder: (context, constraints) {
        final discSize = (constraints.maxWidth - 48).clamp(150.0, 276.0);
        final vinylSize = discSize * 0.82;
        final outerRingSize = vinylSize * 0.84;
        final innerRingSize = vinylSize * 0.67;
        final centerBadgeSize = vinylSize * 0.43;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              const Spacer(),
              SizedBox(
                width: constraints.maxWidth,
                height: discSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    GestureDetector(
                      onHorizontalDragEnd: (details) {
                        final vx = details.primaryVelocity ?? 0;
                        if (vx < -120) {
                          _playNext();
                        } else if (vx > 120) {
                          _playPrevious();
                        }
                      },
                      child: SizedBox(
                        width: discSize,
                        height: discSize,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            RepaintBoundary(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTapDown: (details) {
                                  if (_currentIndex < 0 ||
                                      _duration <= Duration.zero) {
                                    return;
                                  }
                                  final ratio =
                                      _CircularProgressArcPainter.pointToProgress(
                                    details.localPosition,
                                    Size(discSize, discSize),
                                  );
                                  _seekToArcRatio(ratio);
                                },
                                onPanStart: (_) {
                                  if (_currentIndex >= 0 &&
                                      _duration > Duration.zero) {
                                    _vinylController.stop();
                                    setState(() => _isScrubbing = true);
                                  }
                                },
                                onPanUpdate: (details) {
                                  if (_currentIndex < 0 ||
                                      _duration <= Duration.zero) {
                                    return;
                                  }
                                  final ratio =
                                      _CircularProgressArcPainter.pointToProgress(
                                    details.localPosition,
                                    Size(discSize, discSize),
                                  );
                                  final targetMs =
                                      (_duration.inMilliseconds * ratio).round();
                                  _lastDisplayedSecond = targetMs ~/ 1000;
                                  setState(() {
                                    _isScrubbing = true;
                                    _position =
                                        Duration(milliseconds: targetMs);
                                  });
                                },
                                onPanEnd: (_) => _finishVinylScrub(),
                                onPanCancel: () => _finishVinylScrub(),
                                child: CustomPaint(
                                  size: Size(discSize, discSize),
                                  painter: _CircularProgressArcPainter(
                                    progress: progress,
                                    trackColor: Colors.white12,
                                    activeColor: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                            RepaintBoundary(
                              child: GestureDetector(
                                onTap: _togglePlay,
                                onPanStart: (_) {
                                  if (_currentIndex >= 0 &&
                                      _duration > Duration.zero) {
                                    _vinylController.stop();
                                    setState(() => _isScrubbing = true);
                                  }
                                },
                                onPanUpdate: (details) => _scrubVinylByDelta(
                                  details.localPosition,
                                  details.delta,
                                  Size(discSize, discSize),
                                ),
                                onPanEnd: (_) => _finishVinylScrub(),
                                onPanCancel: () => _finishVinylScrub(),
                                child: RotationTransition(
                                  turns: _vinylController,
                                  child: Container(
                                    width: vinylSize,
                                    height: vinylSize,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: SweepGradient(
                                        colors: [
                                          const Color(0xFF14101D),
                                          palette.discEnd,
                                          palette.discStart,
                                          palette.discEnd,
                                          const Color(0xFF14101D),
                                        ],
                                      ),
                                      border: Border.all(
                                        color: Colors.white
                                            .withValues(alpha: 0.18),
                                        width: 1.5,
                                      ),
                                    ),
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Container(
                                          width: outerRingSize,
                                          height: outerRingSize,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.08),
                                              width: 1,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          width: innerRingSize,
                                          height: innerRingSize,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.08),
                                              width: 1,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          width: centerBadgeSize,
                                          height: centerBadgeSize,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: RadialGradient(
                                              colors: [
                                                palette.accent
                                                    .withValues(alpha: 0.35),
                                                const Color(0xFF130E1D)
                                                    .withValues(alpha: 0.92),
                                              ],
                                            ),
                                            border: Border.all(
                                              color: palette.accentSoft
                                                  .withValues(alpha: 0.45),
                                              width: 1.5,
                                            ),
                                          ),
                                          child: Center(
                                            child: Icon(
                                              Icons.music_note_rounded,
                                              size: centerBadgeSize * 0.42,
                                              color: palette.accentSoft,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    _buildSideVolumeGestureZone(
                      height: discSize,
                      alignment: Alignment.centerLeft,
                    ),
                    _buildSideVolumeGestureZone(
                      height: discSize,
                      alignment: Alignment.centerRight,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Text(
                songTitle,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                track?.artist ??
                    'Tap vinyl to play/pause, swipe left/right to switch tracks',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: _toggleRepeat,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: _isRepeat
                        ? palette.accent.withValues(alpha: 0.24)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _isRepeat
                          ? palette.accent
                          : Colors.white.withValues(alpha: 0.12),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isRepeat) ...[
                        Icon(
                          Icons.repeat_one_rounded,
                          size: 14,
                          color: palette.accentSoft,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        progressText,
                        style: TextStyle(
                          color: _isRepeat ? Colors.white : palette.accentSoft,
                          fontSize: 12,
                          fontWeight:
                              _isRepeat ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTrackListView({
    required List<int> indices,
    required String emptyText,
    required _ThemePalette palette,
  }) {
    if (indices.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            emptyText,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
      itemCount: indices.length,
      separatorBuilder: (_, _) =>
          const Divider(color: Colors.white10, height: 1),
      itemBuilder: (context, idx) {
        final trackIndex = indices[idx];
        final item = _tracks[trackIndex];
        final active = trackIndex == _currentIndex;
        final isFav = _isFavoriteIndex(trackIndex);

        return ListTile(
          contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          leading: Icon(
            active && _isPlaying ? Icons.graphic_eq : Icons.music_note,
            color: active ? palette.accentSoft : Colors.white70,
          ),
          title: Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: active ? palette.accentSoft : Colors.white,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          subtitle: Text(
            item.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          trailing: IconButton(
            onPressed: () => _toggleFavorite(trackIndex),
            icon: Icon(
              isFav ? Icons.favorite : Icons.favorite_border,
              color: isFav ? palette.accent : Colors.white54,
            ),
          ),
          onTap: () => _playAt(trackIndex),
        );
      },
    );
  }

  Widget _buildBottomNav(_ThemePalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF120C1C).withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            IconButton(
              onPressed: () => setState(() => _tabIndex = 1),
              tooltip: 'List of Songs',
              icon: Icon(
                Icons.queue_music,
                color: _tabIndex == 1 ? palette.accent : Colors.white54,
              ),
            ),
            IconButton(
              onPressed: _tracks.isEmpty ? null : _playPrevious,
              tooltip: 'Previous Song',
              icon: Icon(
                Icons.skip_previous_rounded,
                color: _tracks.isEmpty ? Colors.white24 : Colors.white70,
              ),
            ),
            IconButton(
              onPressed: () => setState(() => _tabIndex = 0),
              tooltip: 'Vinyl',
              icon: Icon(
                Icons.album,
                color: _tabIndex == 0 ? palette.accent : Colors.white54,
              ),
            ),
            IconButton(
              onPressed: _tracks.isEmpty ? null : _playNext,
              tooltip: 'Next Song',
              icon: Icon(
                Icons.skip_next_rounded,
                color: _tracks.isEmpty ? Colors.white24 : Colors.white70,
              ),
            ),
            IconButton(
              onPressed: () => setState(() => _tabIndex = 2),
              tooltip: 'Favorites',
              icon: Icon(
                Icons.favorite,
                color: _tabIndex == 2 ? palette.accent : Colors.white54,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircularProgressArcPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color activeColor;

  static const double _strokeWidth = 5.0;
  static const double _gapFromEdge = 6.0;
  static const bool _showGlow = true;

  const _CircularProgressArcPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
  });

  static double pointToProgress(Offset localPosition, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final dx = localPosition.dx - center.dx;
    final dy = localPosition.dy - center.dy;
    var angle = math.atan2(dy, dx) + (math.pi / 2);
    if (angle < 0) angle += math.pi * 2;
    return (angle / (math.pi * 2)).clamp(0.0, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final safeInset = math.max(_strokeWidth * 0.5, _gapFromEdge);
    final radius = math.max(4.0, (size.width / 2) - safeInset);
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: radius,
    );

    final bgPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth;

    canvas.drawArc(rect, 0, math.pi * 2, false, bgPaint);

    final clampedProgress = progress.clamp(0.0, 1.0);
    if (clampedProgress <= 0.0) return;

    final sweepAngle = math.pi * 2 * clampedProgress;

    if (_showGlow) {
      final glowPaint = Paint()
        ..color = activeColor.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = _strokeWidth + 4.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0);

      canvas.drawArc(rect, -math.pi / 2, sweepAngle, false, glowPaint);
    }

    final fgPaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _strokeWidth;

    canvas.drawArc(rect, -math.pi / 2, sweepAngle, false, fgPaint);
  }

  @override
  bool shouldRepaint(covariant _CircularProgressArcPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.activeColor != activeColor;
  }
}