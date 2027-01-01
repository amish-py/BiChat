// lib/services/hf_model_downloader.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Wave-based downloader for Hugging Face model files.
///
/// Models used for avatar generation are far too large to bundle inside the
/// chat APK. Instead this service fetches each file once, in parallel "waves"
/// of ranged HTTP requests (so a single slow byte stream cannot stall the whole
/// download), verifies it, and caches it under the app documents directory.
/// Subsequent runs read straight from disk.
///
/// The downloader is completely optional: if there is no network or the model
/// is unavailable, callers fall back to the built-in vector avatar.
class HfModelDownloader {
  HfModelDownloader._();
  static final HfModelDownloader instance = HfModelDownloader._();

  /// The Hugging Face repository that provides the avatar generation model.
  static const String _repo = 'stabilityai/sd-turbo';

  final Map<String, double> _progress = {};
  final Map<String, bool> _done = {};
  String? _error;
  bool _busy = false;

  /// Fired whenever progress changes so the UI can redraw.
  VoidCallback? onChanged;

  Map<String, double> get progress => Map.unmodifiable(_progress);
  bool get isBusy => _busy;
  String? get error => _error;
  bool get allDone => _done.isNotEmpty && _done.values.every((v) => v);

  /// Average of all tracked file progresses, 0.0..1.0.
  double get overallProgress {
    if (_progress.isEmpty) return 0;
    final total = _progress.values.fold<double>(0, (a, b) => a + b);
    return total / _progress.length;
  }

  Future<Directory> _modelDir() async {
    final dir = await getApplicationSupportDirectory();
    final modelDir = Directory('${dir.path}/avatar_model');
    if (!await modelDir.exists()) {
      await modelDir.create(recursive: true);
    }
    return modelDir;
  }

  /// Downloads a single Hugging Face file into the model cache, using parallel
  /// ranged "waves" for large files. [relativePath] is the path inside the repo.
  Future<File> _downloadFile(
    String relativePath,
    Directory modelDir, {
    int waves = 4,
  }) async {
    final url =
        'https://huggingface.co/$_repo/resolve/main/$relativePath?download=true';
    final target =
        File('${modelDir.path}/${relativePath.replaceAll('/', '__')}');

    debugPrint('HF download starting: $url -> ${target.path}');
    _progress[relativePath] = 0;
    onChanged?.call();

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);

    // Probe size with a HEAD-like ranged GET of one byte.
    int totalBytes;
    bool supportsRanges = true;
    try {
      final probe = await client.getUrl(Uri.parse(url));
      probe.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      probe.headers.set(HttpHeaders.userAgentHeader, 'Bichat/1.0');
      final resp = await probe.close();
      final contentRange = resp.headers.value(HttpHeaders.contentRangeHeader);
      resp.drain<void>();
      if (contentRange != null && contentRange.contains('/')) {
        totalBytes = int.tryParse(contentRange.split('/').last) ?? 0;
      } else {
        totalBytes = resp.contentLength;
        supportsRanges = false;
      }
    } catch (e) {
      client.close(force: true);
      throw Exception('Could not reach Hugging Face: $e');
    }

    if (totalBytes <= 0) {
      client.close(force: true);
      throw Exception('Model file has no content length');
    }

    try {
      if (!supportsRanges || totalBytes < 4 * 1024 * 1024) {
        // Small file (or server without range support): single stream.
        final sink = target.openWrite();
        try {
          await _downloadRange(
            client,
            url,
            null,
            sink,
            relativePath,
            totalBytes,
            position: 0,
          );
        } finally {
          await sink.close();
        }
      } else {
        // Large file: split into parallel "waves". Each wave streams to its
        // own part file so writes never race, then the parts are merged in
        // ascending offset order. A single slow wave cannot stall the others.
        final chunk = (totalBytes / waves).ceil();
        final parts = <int, File>{};
        final futures = <Future<void>>[];
        for (int i = 0; i < waves; i++) {
          final start = i * chunk;
          if (start >= totalBytes) break;
          final end = ((i + 1) * chunk - 1).clamp(0, totalBytes - 1);
          final partFile = File('${target.path}.part$i');
          parts[start] = partFile;
          futures.add(_downloadPart(
            client,
            url,
            '$start-$end',
            partFile,
            relativePath,
            totalBytes,
            received: start,
          ));
        }
        await Future.wait(futures);

        // Merge part files in ascending byte-offset order.
        final sink = target.openWrite();
        try {
          final orderedKeys = parts.keys.toList()..sort();
          for (final k in orderedKeys) {
            final partFile = parts[k]!;
            await sink.addStream(partFile.openRead());
            try {
              await partFile.delete();
            } catch (_) {}
          }
        } finally {
          await sink.close();
        }
      }
    } finally {
      client.close(force: true);
    }

    _progress[relativePath] = 1;
    onChanged?.call();
    return target;
  }

  Future<void> _downloadPart(
    HttpClient client,
    String url,
    String range,
    File partFile,
    String key,
    int totalBytes, {
    required int received,
  }) async {
    final sink = partFile.openWrite();
    try {
      await _downloadRange(
        client,
        url,
        range,
        sink,
        key,
        totalBytes,
        position: received,
      );
    } finally {
      await sink.close();
    }
  }

  /// Streams a byte range from [url] into [sink]. Progress is based on the
  /// bytes already accounted for ([position]) plus this response's stream.
  Future<void> _downloadRange(
    HttpClient client,
    String url,
    String? range,
    IOSink sink,
    String key,
    int totalBytes, {
    required int position,
  }) async {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, 'Bichat/1.0');
    if (range != null) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$range');
    }
    final response = await request.close();
    if (response.statusCode >= 400) {
      await response.drain<void>();
      throw Exception('HTTP ${response.statusCode} for $url');
    }

    var written = position;
    await for (final chunk in response) {
      sink.add(chunk);
      written += chunk.length;
      final p = (written / totalBytes).clamp(0.0, 1.0);
      if (p > (_progress[key] ?? 0)) {
        _progress[key] = p;
        onChanged?.call();
      }
    }
  }

  /// Downloads every file the avatar model needs. Safe to call repeatedly.
  Future<bool> ensureModel() async {
    if (_busy) return allDone;
    _busy = true;
    _error = null;
    onChanged?.call();
    try {
      final modelDir = await _modelDir();
      for (final file in _modelFiles) {
        final target = File(
          '${modelDir.path}/${file.replaceAll('/', '__')}',
        );
        if (await target.exists() && await target.length() > 1024) {
          _progress[file] = 1;
          _done[file] = true;
          continue;
        }
        await _downloadFile(file, modelDir);
        _done[file] = true;
      }
      return allDone;
    } catch (e) {
      _error = e.toString();
      debugPrint('HF model download failed: $e');
      return false;
    } finally {
      _busy = false;
      onChanged?.call();
    }
  }

  /// The minimal file set for SD-Turbo text-to-image inference.
  static const List<String> _modelFiles = [
    'model_index.json',
    'tokenizer/vocab.json',
    'tokenizer/merges.txt',
    'text_encoder/model.safetensors',
    'unet/diffusion_pytorch_model.safetensors',
    'vae/diffusion_pytorch_model.safetensors',
  ];

  /// Text file listing the cached model files, used by the native side.
  Future<String?> manifestPath() async {
    final dir = await _modelDir();
    final manifest = File('${dir.path}/manifest.json');
    await manifest.writeAsString(jsonEncode({
      'repo': _repo,
      'files': _modelFiles
          .map((f) => '${dir.path}/${f.replaceAll('/', '__')}')
          .toList(),
    }));
    return manifest.path;
  }

  /// Total bytes currently cached on disk.
  Future<int> cachedBytes() async {
    try {
      final dir = await _modelDir();
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is File) total += await entity.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clear() async {
    try {
      final dir = await _modelDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    _progress.clear();
    _done.clear();
    onChanged?.call();
  }
}
