// lib/services/avatar_service.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'hf_model_downloader.dart';

/// Avatar system.
///
/// Two layers:
///  1. A fast, fully-offline vector avatar (gradient + glyph + monogram) shown
///     instantly for every user.
///  2. A Hugging Face cartoon avatar: once the avatar model has been fetched by
///     [HfModelDownloader], each user's stable uid is turned into a prompt and
///     a cartoon avatar is generated and cached on disk. It replaces the vector
///     avatar as soon as it is ready.
class AvatarPalette {
  /// Vivid background gradients (Instagram-ish, but readable on dark).
  static const List<List<Color>> _backgrounds = [
    [Color(0xFFFF6B6B), Color(0xFFFF8E53)],
    [Color(0xFF4E54C8), Color(0xFF8F94FB)],
    [Color(0xFF11998E), Color(0xFF38EF7D)],
    [Color(0xFFFF416C), Color(0xFFFF4B2B)],
    [Color(0xFF2193B0), Color(0xFF6DD5ED)],
    [Color(0xFFC33764), Color(0xFF1D2671)],
    [Color(0xFFF7971E), Color(0xFFFFD200)],
    [Color(0xFF8E2DE2), Color(0xFF4A00E0)],
    [Color(0xFF00B4DB), Color(0xFF0083B0)],
    [Color(0xFFFF512F), Color(0xFFDD2476)],
    [Color(0xFF56AB2F), Color(0xFFA8E063)],
    [Color(0xFFEC008C), Color(0xFFFC6767)],
    [Color(0xFF3A1C71), Color(0xFFD76D77)],
    [Color(0xFF0F2027), Color(0xFF2C5364)],
    [Color(0xFFFF9966), Color(0xFFFF5E62)],
    [Color(0xFF6A3093), Color(0xFFA044FF)],
  ];

  static const List<IconData> _icons = [
    Icons.pets_rounded,
    Icons.rocket_launch_rounded,
    Icons.emoji_emotions_rounded,
    Icons.bolt_rounded,
    Icons.favorite_rounded,
    Icons.star_rounded,
    Icons.local_fire_department_rounded,
    Icons.music_note_rounded,
    Icons.sports_basketball_rounded,
    Icons.catching_pokemon_rounded,
    Icons.auto_awesome_rounded,
    Icons.ac_unit_rounded,
  ];

  /// Stable 32-bit hash from any string (FNV-1a).
  static int _hash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  static List<Color> gradientFor(String seed) {
    final h = _hash(seed.isEmpty ? 'user' : seed);
    return _backgrounds[h % _backgrounds.length];
  }

  static IconData iconFor(String seed) {
    final h = _hash('${seed}_icon');
    return _icons[(h ~/ 7) % _icons.length];
  }

  /// Two-letter monogram fallback (kept for places that need text).
  static String initials(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return '?';
    final parts = clean.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.substring(0, min(2, parts.first.length)).toUpperCase();
    }
    return (parts.first.substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  /// Shared background color used for avatars and profile headers.
  static Color accentFor(String seed) => gradientFor(seed).first;

  /// Deterministic prompt describing each user's cartoon avatar.
  static String promptFor(String seed) {
    final h = _hash(seed.isEmpty ? 'user' : seed);
    const styles = [
      'friendly cartoon face',
      'cute animated portrait',
      'modern flat illustration avatar',
      'playful 3d character portrait',
      'minimal vector character face',
    ];
    const vibes = [
      'warm smile',
      'confident look',
      'cheerful expression',
      'calm friendly gaze',
      'bright happy eyes',
    ];
    const hair = [
      'short curly hair',
      'long wavy hair',
      'neat buzz cut',
      'messy bun',
      'straight bob',
    ];
    const palette = [
      'teal and coral palette',
      'purple and gold palette',
      'blue and pink palette',
      'green and amber palette',
      'crimson and slate palette',
    ];
    final style = styles[h % styles.length];
    final vibe = vibes[(h ~/ 5) % vibes.length];
    final hairStyle = hair[(h ~/ 11) % hair.length];
    final pal = palette[(h ~/ 17) % palette.length];
    return 'cute cartoon avatar, $style, $vibe, $hairStyle, $pal, '
        'clean soft background, centered portrait, high detail, no text';
  }
}

/// A circular avatar widget that shows the HF cartoon avatar when available and
/// falls back to a deterministic vector avatar otherwise.
class UserAvatar extends StatelessWidget {
  final String uid;
  final String name;
  final double size;
  final bool isAi;
  final bool showRing;
  final VoidCallback? onTap;

  const UserAvatar({
    super.key,
    required this.uid,
    required this.name,
    this.size = 36,
    this.isAi = false,
    this.showRing = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final seed = uid.isNotEmpty ? uid : name;

    Widget inner;
    if (isAi) {
      inner = Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF3F3F46), Color(0xFF18181B)],
          ),
        ),
        child: ClipOval(
          child: Image.asset(
            'logo/ai.png',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Icon(
              Icons.smart_toy_rounded,
              size: size * 0.5,
              color: Colors.white,
            ),
          ),
        ),
      );
    } else {
      inner = _GeneratedAvatar(uid: seed, name: name, size: size);
    }

    final avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: showRing ? Colors.white : const Color(0xFF27272A),
          width: showRing ? 2 : 1,
        ),
      ),
      child: inner,
    );

    if (onTap == null) return avatar;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: avatar,
    );
  }
}

/// Caches generated cartoon avatars on disk, keyed by uid.
class AvatarCache {
  AvatarCache._();
  static final AvatarCache instance = AvatarCache._();

  final Map<String, Uint8List> _memory = {};
  final Set<String> _inflight = {};
  final Set<String> _failed = {};

  /// Notifies listeners (via the owning widget's setState) when a new avatar
  /// finishes generating.
  void Function(String uid)? onAvatarReady;

  Future<File> _fileFor(String uid) async {
    final dir = await getApplicationSupportDirectory();
    final avatarDir = Directory('${dir.path}/avatars');
    if (!await avatarDir.exists()) {
      await avatarDir.create(recursive: true);
    }
    final safe = uid.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
    return File('${avatarDir.path}/$safe.png');
  }

  /// Synchronously returns a cached avatar, if present.
  Uint8List? cached(String uid) {
    if (_memory.containsKey(uid)) return _memory[uid];
    return null;
  }

  /// Loads an avatar from disk into memory (if one was generated earlier).
  Future<Uint8List?> loadFromDisk(String uid) async {
    try {
      final file = await _fileFor(uid);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          _memory[uid] = bytes;
          return bytes;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Generates a cartoon avatar via the Hugging Face inference API once the
  /// model is present, and caches the result. Returns the PNG bytes.
  ///
  /// This is intentionally best-effort: any failure marks the uid as failed so
  /// the UI keeps using the vector avatar without retry spam.
  Future<Uint8List?> generate(String uid) async {
    if (uid.isEmpty) return null;
    if (_memory.containsKey(uid)) return _memory[uid];
    if (_failed.contains(uid) || _inflight.contains(uid)) return null;
    if (!HfModelDownloader.instance.allDone) return null;

    _inflight.add(uid);
    try {
      final existing = await loadFromDisk(uid);
      if (existing != null) return existing;

      final bytes = await _requestFromHf(AvatarPalette.promptFor(uid));
      if (bytes == null || bytes.isEmpty) {
        _failed.add(uid);
        return null;
      }
      final file = await _fileFor(uid);
      await file.writeAsBytes(bytes, flush: true);
      _memory[uid] = bytes;
      onAvatarReady?.call(uid);
      return bytes;
    } catch (_) {
      _failed.add(uid);
      return null;
    } finally {
      _inflight.remove(uid);
    }
  }

  static const String _hfAvatarEndpoint =
      'https://api-inference.huggingface.co/models/stabilityai/sd-turbo';

  Future<Uint8List?> _requestFromHf(String prompt) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(Uri.parse(_hfAvatarEndpoint));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.userAgentHeader, 'Bichat/1.0');
      request.write(jsonEncode({
        'inputs': prompt,
        'parameters': {'width': 256, 'height': 256, 'num_inference_steps': 2},
      }));
      final response = await request.close();
      if (response.statusCode >= 400) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder();
      await for (final chunk in response) {
        builder.add(chunk);
      }
      final bytes = builder.toBytes();
      // Guard against JSON error bodies being cached as images.
      if (bytes.length < 256 || bytes[0] != 0x89) return null;
      return bytes;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> clear() async {
    _memory.clear();
    _failed.clear();
    try {
      final dir = await getApplicationSupportDirectory();
      final avatarDir = Directory('${dir.path}/avatars');
      if (await avatarDir.exists()) await avatarDir.delete(recursive: true);
    } catch (_) {}
  }
}

/// The inner content of a user avatar: HF cartoon image if cached, otherwise
/// the deterministic vector avatar. Triggers generation in the background.
class _GeneratedAvatar extends StatefulWidget {
  final String uid;
  final String name;
  final double size;

  const _GeneratedAvatar({
    required this.uid,
    required this.name,
    required this.size,
  });

  @override
  State<_GeneratedAvatar> createState() => _GeneratedAvatarState();
}

class _GeneratedAvatarState extends State<_GeneratedAvatar> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_GeneratedAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    if (widget.uid.isEmpty) return;
    final cached = AvatarCache.instance.cached(widget.uid);
    if (cached != null) {
      if (mounted) setState(() => _bytes = cached);
      return;
    }
    final fromDisk = await AvatarCache.instance.loadFromDisk(widget.uid);
    if (fromDisk != null && mounted) {
      setState(() => _bytes = fromDisk);
      return;
    }
    final generated = await AvatarCache.instance.generate(widget.uid);
    if (generated != null && mounted) {
      setState(() => _bytes = generated);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return ClipOval(
        child: Image.memory(
          _bytes!,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }

    final gradient = AvatarPalette.gradientFor(widget.uid);
    final icon = AvatarPalette.iconFor(widget.uid);
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Opacity(
            opacity: 0.22,
            child: Icon(icon, size: widget.size * 0.7, color: Colors.white),
          ),
          Text(
            AvatarPalette.initials(widget.name),
            style: TextStyle(
              color: Colors.white,
              fontSize: widget.size * 0.38,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              shadows: const [Shadow(color: Colors.black45, blurRadius: 4)],
            ),
          ),
        ],
      ),
    );
  }
}
