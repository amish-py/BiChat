import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

import 'ai/instruction_engine.dart';

/// Represents a result from BitAi which may include generated text and/or images.
class BitAiResult {
  final String text;
  final Uint8List? imageBytes;
  final bool isImage;

  const BitAiResult({
    required this.text,
    this.imageBytes,
    this.isImage = false,
  });
}

/// Runs BitAi locally using a model bundled with the application.
class BitAiService {
  BitAiService._();
  static final BitAiService instance = BitAiService._();

  static const String _modelAssetPath =
      'assets/models/qwen2.5-0.5b-instruct-q2_k.gguf';
  static const String _modelFileName = 'qwen2.5-0.5b-instruct-q2_k.gguf';
  static const int _modelFileSizeBytes = 415182688;
  static const String _systemPrompt =
      'You are BitAi, a helpful assistant. Answer the user directly and '
      'accurately. Use concise explanations and markdown when appropriate. '
      'Do not claim to have searched the internet or accessed live information.';
  static const MethodChannel _modelAssetChannel = MethodChannel(
    'com.example.bt_chat/model_assets',
  );

  Future<LlamaEngine>? _engineFuture;

  /// Detects whether the query is requesting image / photo generation.
  bool isImagePrompt(String query) {
    final lower = query.toLowerCase().trim();
    const triggers = [
      'generate image',
      'generate photo',
      'generate picture',
      'create image',
      'create photo',
      'create picture',
      'make an image',
      'make a photo',
      'make a picture',
      'draw an image',
      'draw a photo',
      'draw a picture',
      'draw a ',
      'draw an ',
      'draw ',
      'photo of ',
      'picture of ',
      'image of ',
      'sketch of ',
      'sketch a ',
      'paint a ',
      'painting of ',
      'wallpaper of ',
    ];
    return triggers.any(
      (trigger) => lower.startsWith(trigger) || lower.contains(trigger),
    );
  }

  /// Main AI entry point. Text generation uses only the bundled local model.
  Future<BitAiResult> askWithMedia(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      return const BitAiResult(text: 'Hello! How can I help you?');
    }

    if (isImagePrompt(clean)) {
      return const BitAiResult(
        text:
            'Image generation is not available offline yet. I can still '
            'help you write or refine an image prompt.',
      );
    }

    return BitAiResult(text: await ask(clean));
  }

  /// Generates a response entirely on-device, with the built-in assistant as
  /// a local fallback if the bundled model cannot be loaded.
  Future<String> ask(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      return 'Hello! How can I help you?';
    }

    try {
      final engine = await _getEngine();
      final response = await engine.create([
        const LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: _systemPrompt,
        ),
        LlamaChatMessage.fromText(role: LlamaChatRole.user, text: clean),
      ], params: const GenerationParams(maxTokens: 512, temp: 0.7)).text();
      if (response.trim().isNotEmpty) {
        return response.trim();
      }
      throw StateError('The offline language model returned an empty reply.');
    } catch (error, stackTrace) {
      debugPrint('BitAi local model inference failed: $error\n$stackTrace');
      final fallback = askSync(clean);
      if (fallback.isNotEmpty) {
        return fallback;
      }
      return 'The offline language model is unavailable. Please check that '
          'the app was installed with its bundled model.';
    }
  }

  /// Synchronous built-in response engine, retained as a lightweight fallback.
  String askSync(String query) {
    return InstructionEngine.instance.generate(query);
  }

  Future<LlamaEngine> _getEngine() async {
    final pending = _engineFuture ??= _loadEngine();
    try {
      return await pending;
    } catch (_) {
      if (identical(_engineFuture, pending)) {
        _engineFuture = null;
      }
      rethrow;
    }
  }

  Future<LlamaEngine> _loadEngine() async {
    final modelPath = await _copyBundledModel();
    return LlamaEngine.load(
      LlamaModel(ModelSource.path(modelPath)),
      params: const ModelParams(contextSize: 2048, gpuLayers: 0),
    );
  }

  Future<String> _copyBundledModel() async {
    if (Platform.isAndroid) {
      final path = await _modelAssetChannel
          .invokeMethod<String>('copyBundledModel', {
            'assetPath': _modelAssetPath,
            'fileName': _modelFileName,
            'expectedLength': _modelFileSizeBytes,
          });
      if (path == null || path.isEmpty) {
        throw StateError('Android did not return the bundled model path.');
      }
      final modelFile = File(path);
      if (!await modelFile.exists() ||
          await modelFile.length() != _modelFileSizeBytes) {
        throw StateError('The bundled offline model has an invalid file size.');
      }
      return path;
    }

    final supportDirectory = await getApplicationSupportDirectory();
    final modelFile = File(
      '${supportDirectory.path}${Platform.pathSeparator}$_modelFileName',
    );
    if (await modelFile.exists() &&
        await modelFile.length() == _modelFileSizeBytes) {
      return modelFile.path;
    }

    final modelAsset = await rootBundle.load(_modelAssetPath);
    await modelFile.parent.create(recursive: true);
    await modelFile.writeAsBytes(
      modelAsset.buffer.asUint8List(
        modelAsset.offsetInBytes,
        modelAsset.lengthInBytes,
      ),
      flush: true,
    );
    if (await modelFile.length() != _modelFileSizeBytes) {
      throw StateError('The bundled offline model has an invalid file size.');
    }
    return modelFile.path;
  }
}
