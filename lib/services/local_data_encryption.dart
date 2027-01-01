import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class SecretKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class _PlatformSecretKeyStore implements SecretKeyStore {
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Encrypts app-private persisted data with AES-256-GCM.
class LocalDataEncryption {
  LocalDataEncryption({SecretKeyStore? keyStore})
    : _keyStore = keyStore ?? _PlatformSecretKeyStore();

  static final LocalDataEncryption instance = LocalDataEncryption();
  static const int _formatVersion = 1;
  static const int _nonceLength = 12;
  static const int _macLength = 16;
  static const String _storageKeyName = 'bichat.local_data_key.v1';

  final SecretKeyStore _keyStore;
  final AesGcm _cipher = AesGcm.with256bits(nonceLength: _nonceLength);
  Future<SecretKey>? _keyFuture;

  Future<Uint8List> encrypt(
    List<int> clearText, {
    required String context,
  }) async {
    final secretBox = await _cipher.encrypt(
      clearText,
      secretKey: await _getKey(),
      aad: utf8.encode(context),
    );
    if (secretBox.mac.bytes.length != _macLength) {
      throw StateError('AES-GCM returned an unexpected authentication tag.');
    }

    return Uint8List.fromList([
      _formatVersion,
      ...secretBox.nonce,
      ...secretBox.mac.bytes,
      ...secretBox.cipherText,
    ]);
  }

  Future<Uint8List> decrypt(
    List<int> encrypted, {
    required String context,
  }) async {
    if (encrypted.length < 1 + _nonceLength + _macLength ||
        encrypted.first != _formatVersion) {
      throw const FormatException('Invalid encrypted data format.');
    }

    const nonceStart = 1;
    const macStart = nonceStart + _nonceLength;
    const cipherTextStart = macStart + _macLength;
    final secretBox = SecretBox(
      encrypted.sublist(cipherTextStart),
      nonce: encrypted.sublist(nonceStart, macStart),
      mac: Mac(encrypted.sublist(macStart, cipherTextStart)),
    );
    final clearText = await _cipher.decrypt(
      secretBox,
      secretKey: await _getKey(),
      aad: utf8.encode(context),
    );
    return Uint8List.fromList(clearText);
  }

  Future<SecretKey> _getKey() async {
    final pending = _keyFuture ??= _loadOrCreateKey();
    try {
      return await pending;
    } catch (_) {
      if (identical(_keyFuture, pending)) {
        _keyFuture = null;
      }
      rethrow;
    }
  }

  Future<SecretKey> _loadOrCreateKey() async {
    final storedKey = await _keyStore.read(_storageKeyName);
    if (storedKey != null) {
      final bytes = base64Decode(storedKey);
      if (bytes.length != 32) {
        throw StateError('The stored AES-256 key has an invalid length.');
      }
      return SecretKey(bytes);
    }

    final key = await _cipher.newSecretKey();
    final keyBytes = await key.extractBytes();
    await _keyStore.write(_storageKeyName, base64Encode(keyBytes));
    return key;
  }
}
