import 'dart:convert';

import 'package:bt_chat/services/local_data_encryption.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryKeyStore implements SecretKeyStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  group('LocalDataEncryption', () {
    test('encrypts and decrypts with a persisted 256-bit key', () async {
      final keyStore = _MemoryKeyStore();
      final encryption = LocalDataEncryption(keyStore: keyStore);
      final clearText = utf8.encode('private room message');

      final encrypted = await encryption.encrypt(
        clearText,
        context: 'room-history:private-room',
      );

      expect(encrypted, isNot(containsAll(clearText)));
      expect(keyStore.values, hasLength(1));
      expect(base64Decode(keyStore.values.values.single), hasLength(32));
      expect(
        await LocalDataEncryption(
          keyStore: keyStore,
        ).decrypt(encrypted, context: 'room-history:private-room'),
        clearText,
      );
    });

    test('uses a fresh nonce for each encryption', () async {
      final encryption = LocalDataEncryption(keyStore: _MemoryKeyStore());
      final clearText = utf8.encode('same message');

      final first = await encryption.encrypt(clearText, context: 'room');
      final second = await encryption.encrypt(clearText, context: 'room');

      expect(first, isNot(second));
    });

    test('rejects modified ciphertext and mismatched context', () async {
      final encryption = LocalDataEncryption(keyStore: _MemoryKeyStore());
      final encrypted = await encryption.encrypt(
        utf8.encode('authenticated data'),
        context: 'room-a',
      );

      final modified = encrypted.toList()..[encrypted.length - 1] ^= 1;
      await expectLater(
        encryption.decrypt(modified, context: 'room-a'),
        throwsA(anything),
      );
      await expectLater(
        encryption.decrypt(encrypted, context: 'room-b'),
        throwsA(anything),
      );
    });

    test('rejects an unsupported encrypted format', () async {
      final encryption = LocalDataEncryption(keyStore: _MemoryKeyStore());

      await expectLater(
        encryption.decrypt([2, ...List<int>.filled(28, 0)], context: 'room'),
        throwsFormatException,
      );
    });
  });
}
