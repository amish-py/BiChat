// lib/services/room_services.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/room_message.dart';
import '../services/audio_call_service.dart';
import '../services/local_data_encryption.dart';
import '../services/sound_service.dart';
import '../services/notification_service.dart';

class RoomMember {
  final String endpointId;
  final String uid;
  final String name;

  const RoomMember({
    required this.endpointId,
    required this.uid,
    required this.name,
  });
}

class _RelayEntry {
  final Map<String, dynamic> packet;
  DateTime storedAt;
  int ttl;
  int attempts = 0;

  _RelayEntry({required this.packet, required this.ttl})
      : storedAt = DateTime.now();
}

class _Link {
  final String key;
  final BtcConnection connection;
  final bool outgoing;
  final List<int> buffer = [];
  StreamSubscription<dynamic>? subscription;
  StreamSubscription<dynamic>? stateSubscription;
  bool hello = false;
  String uid = '';
  String name = '';
  int lastSeenSeq = -1;

  _Link({
    required this.key,
    required this.connection,
    required this.outgoing,
  });
}

class _IncomingTransfer {
  final String id;
  final String uid;
  final String sender;
  final String text;
  final String fileType;
  final String fileName;
  final int fileSize;
  final int totalChunks;
  final int? durationSeconds;
  final Map<int, List<int>> chunks = {};

  _IncomingTransfer({
    required this.id,
    required this.uid,
    required this.sender,
    required this.text,
    required this.fileType,
    required this.fileName,
    required this.fileSize,
    required this.totalChunks,
    this.durationSeconds,
  });
}

class RoomService extends ChangeNotifier {
  RoomService._();

  static final RoomService instance = RoomService._();

  static const String _uuid = BtcUuid.spp;
  static const Duration _scanInterval = Duration(seconds: 20);
  static const Duration _scanDuration = Duration(seconds: 10);

  final FlutterClassicBluetooth _bluetooth = FlutterClassicBluetooth();
  final String uid = _randomUid();

  String userName = 'User';
  bool active = false;
  String? error;

  final String _tag = 'pub';
  int _counter = 0;
  int _nextLinkId = 0;
  bool _scanning = false;

  BtcServerSocket? _server;
  StreamSubscription<dynamic>? _serverSubscription;
  StreamSubscription<dynamic>? _discoverySubscription;
  Timer? _scanTimer;

  final Map<String, RoomMember> members = {};
  final Map<String, _Link> _links = {};
  final Map<String, DateTime> _lastAttempt = {};
  final Set<String> _candidates = {};
  final Set<String> _connecting = {};
  final Set<String> _pairing = {};
  final Set<String> _seen = {};
  List<RoomMessage> messages = [];
  Future<void> _historyWriteQueue = Future<void>.value();

  final Set<String> blockedUids = {};
  final Set<String> blockedNames = {};

  final Map<String, String> _typingUsers = {};
  final Map<String, Timer> _typingTimers = {};
  bool _aiTyping = false;

  Map<String, String> get typingUsers => Map.unmodifiable(_typingUsers);
  bool get isAiTyping => _aiTyping;

  /// Mesh relay: dedup cache for forwarded packets to prevent loops.
  final Set<String> _forwardedPacketIds = {};

  /// Store-and-forward relay queue. Packets are held so they can be
  /// re-delivered when a hop comes back into range, enabling A -> B -> C
  /// delivery even when C was out of range when the message was first sent.
  final Map<String, _RelayEntry> _relayQueue = {};
  Timer? _relayFlushTimer;
  static const Duration _relayFlushInterval = Duration(seconds: 6);
  static const int _relayMaxEntries = 200;

  /// Mesh relay TTL for store-and-forward hops.
  static const int _meshTtl = 5;

  bool isBlocked(String uid, String name) {
    if (uid.isNotEmpty && blockedUids.contains(uid)) return true;
    if (name.isNotEmpty && blockedNames.contains(name.trim().toLowerCase())) return true;
    return false;
  }

  void blockUser(String uid, String name) {
    if (uid.isNotEmpty) blockedUids.add(uid);
    if (name.isNotEmpty) blockedNames.add(name.trim().toLowerCase());
    notifyListeners();
  }

  void unblockUser(String uid, String name) {
    if (uid.isNotEmpty) blockedUids.remove(uid);
    if (name.isNotEmpty) blockedNames.remove(name.trim().toLowerCase());
    notifyListeners();
  }

  bool checkIsMentioned(String text) {
    if (text.isEmpty) return false;
    final myName = userName.trim().toLowerCase();
    final textLower = text.toLowerCase();

    if (textLower.contains('@all') ||
        textLower.contains('@everyone') ||
        textLower.contains('@here')) {
      return true;
    }

    if (myName.isNotEmpty) {
      if (textLower.contains('@$myName')) return true;
      final noSpace = myName.replaceAll(RegExp(r'\s+'), '');
      if (noSpace.isNotEmpty && textLower.contains('@$noSpace')) return true;
      final words = myName.split(RegExp(r'[\s_.\-]+')).where((w) => w.length >= 2);
      for (final w in words) {
        if (textLower.contains('@$w')) return true;
      }
      final mentionMatches = RegExp(r'@([a-zA-Z0-9_\u0080-\uFFFF]+)').allMatches(textLower);
      for (final match in mentionMatches) {
        final tagged = match.group(1);
        if (tagged != null && tagged.isNotEmpty) {
          if (myName.contains(tagged) || tagged.contains(myName)) {
            return true;
          }
        }
      }
    }

    return false;
  }

  Function(RoomMessage message)? onMentionReceived;

  Future<File> _getStorageFile(String tag) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/room_cache_$tag.enc');
  }

  Future<File> _getLegacyStorageFile(String tag) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/room_cache_$tag.json');
  }

  Future<void> _writeEncryptedFile(
    File file,
    List<int> bytes, {
    required String context,
  }) async {
    final encrypted = await LocalDataEncryption.instance.encrypt(
      bytes,
      context: context,
    );
    final temporaryFile = File('${file.path}.tmp');
    await temporaryFile.writeAsBytes(encrypted, flush: true);
    await temporaryFile.rename(file.path);
  }

  Future<bool> saveMessagesToDisk() async {
    if (_tag.isEmpty) return false;
    final tag = _tag;
    final jsonList = messages.map((m) => m.toStorageJson()).toList();
    var saved = false;
    _historyWriteQueue = _historyWriteQueue.then((_) async {
      try {
        final file = await _getStorageFile(tag);
        await _writeEncryptedFile(
          file,
          utf8.encode(jsonEncode(jsonList)),
          context: 'room-history:$tag',
        );
        saved = true;
        if (error?.startsWith('Could not securely save chat history:') ==
            true) {
          error = null;
          notifyListeners();
        }
      } catch (e, stackTrace) {
        debugPrint('Could not encrypt and save chat history: $e\n$stackTrace');
        error = 'Could not securely save chat history: $e';
        notifyListeners();
      }
    });
    await _historyWriteQueue;
    return saved;
  }

  Future<void> loadMessagesFromDisk() async {
    if (_tag.isEmpty) return;
    try {
      final tag = _tag;
      final encryptedFile = await _getStorageFile(tag);
      final legacyFile = await _getLegacyStorageFile(tag);
      List<dynamic>? dynamicList;

      if (await encryptedFile.exists()) {
        final clearText = await LocalDataEncryption.instance.decrypt(
          await encryptedFile.readAsBytes(),
          context: 'room-history:$tag',
        );
        dynamicList = jsonDecode(utf8.decode(clearText)) as List<dynamic>;
      } else if (await legacyFile.exists()) {
        dynamicList = jsonDecode(await legacyFile.readAsString()) as List<dynamic>;
      }

      if (dynamicList == null) return;
      messages = dynamicList
          .map((item) =>
              RoomMessage.fromStorageJson(Map<String, dynamic>.from(item)))
          .toList();
      if (!await encryptedFile.exists()) {
        final legacyAttachments = await _migrateLegacyAttachments();
        if (await saveMessagesToDisk()) {
          for (final file in legacyAttachments) {
            if (await file.exists()) {
              await file.delete();
            }
          }
          await legacyFile.delete();
        }
      }
      for (final message in messages) {
        _seen.add(message.id);
      }
      error = null;
      notifyListeners();
    } catch (e, stackTrace) {
      debugPrint('Could not decrypt saved chat history: $e\n$stackTrace');
      error = 'Could not unlock saved chat history: $e';
      notifyListeners();
    }
  }

  Future<List<File>> _migrateLegacyAttachments() async {
    final migrated = <RoomMessage>[];
    final legacyAttachments = <File>[];
    for (final message in messages) {
      final path = message.localPath;
      if (path == null || !await File(path).exists()) {
        migrated.add(message);
        continue;
      }

      final legacyFile = File(path);
      final encryptedFile = File('$path.enc');
      await _writeEncryptedFile(
        encryptedFile,
        await legacyFile.readAsBytes(),
        context: 'attachment:${message.id}',
      );
      migrated.add(message.copyWith(localPath: encryptedFile.path));
      legacyAttachments.add(legacyFile);
    }
    messages = migrated;
    return legacyAttachments;
  }

  Future<void> clearLocalStorage() async {
    await _historyWriteQueue;
    if (_tag.isNotEmpty) {
      final file = await _getStorageFile(_tag);
      if (await file.exists()) {
        await file.delete();
      }
      final legacyFile = await _getLegacyStorageFile(_tag);
      if (await legacyFile.exists()) {
        await legacyFile.delete();
      }
      for (final message in messages) {
        final path = message.localPath;
        if (path != null && await File(path).exists()) {
          await File(path).delete();
        }
      }
    }
    messages.clear();
    notifyListeners();
  }

  Future<Uint8List?> readAttachmentBytes(RoomMessage message) async {
    if (message.fileBytes != null) return message.fileBytes;
    final path = message.localPath;
    if (path == null) return null;

    final file = File(path);
    if (!await file.exists()) return null;
    return LocalDataEncryption.instance.decrypt(
      await file.readAsBytes(),
      context: 'attachment:${message.id}',
    );
  }

  final Map<String, BtcDevice> discoveredDevices = {};
  List<BtcDevice> pairedDevices = [];
  final Map<String, _IncomingTransfer> _incomingTransfers = {};

  int get onlineCount => members.length + 1;
  bool get isScanning => _scanning;
  String get connectionStatus =>
      members.isEmpty ? (_scanning ? 'Scanning for nearby phones...' : 'Searching by Bluetooth') : '$onlineCount online';

  bool isDeviceConnected(String address) => _connectedTo(address.toUpperCase());
  bool isDeviceConnecting(String address) => _connecting.contains(address.toUpperCase());
  bool isDevicePairing(String address) => _pairing.contains(address.toUpperCase());

  static String _randomUid() {
    final random = Random.secure();
    return List.generate(8, (_) => random.nextInt(16).toRadixString(16)).join();
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  Future<bool> _ensurePermissions() async {
    if (!await _bluetooth.isSupported()) {
      error = 'This phone does not support Bluetooth Classic communication.';
      notifyListeners();
      return false;
    }

    try {
      await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.bluetoothAdvertise,
        Permission.location,
      ].request();
    } catch (e) {
      debugPrint('Bluetooth permission request error: $e');
    }

    if (!await _bluetooth.isEnabled()) {
      try {
        final enabled = await _bluetooth.enableBluetooth();
        if (!enabled) {
          error = 'Please turn on Bluetooth to chat.';
          notifyListeners();
          return false;
        }
      } catch (_) {
        error = 'Please turn on Bluetooth in your phone Settings.';
        notifyListeners();
        return false;
      }
    }

    final scanGranted = await Permission.bluetoothScan.isGranted;
    final connectGranted = await Permission.bluetoothConnect.isGranted;
    final locationGranted = await Permission.location.isGranted;

    if (!(scanGranted && connectGranted) && !locationGranted) {
      final isPermanentlyDenied = (await Permission.bluetoothScan.isPermanentlyDenied) ||
          (await Permission.bluetoothConnect.isPermanentlyDenied) ||
          (await Permission.location.isPermanentlyDenied);

      if (isPermanentlyDenied) {
        error = 'Bluetooth permissions are denied in Settings. Tap here to open Settings and allow Nearby Devices / Bluetooth.';
      } else {
        error = 'Bluetooth & Nearby Devices permissions are required to connect with nearby phones.';
      }
      notifyListeners();
      return false;
    }

    return true;
  }

  Future<void> join() async {
    if (active) return;

    if (userName == 'User') {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final file = File('${dir.path}/user_name.txt');
        if (await file.exists()) {
          final saved = (await file.readAsString()).trim();
          if (saved.isNotEmpty) userName = saved;
        }
      } catch (_) {}
    }

    final name = userName.trim().replaceAll('|', ' ');
    userName = name.isEmpty ? 'User' : (name.length > 20 ? name.substring(0, 20) : name);

    messages.clear();
    members.clear();
    _links.clear();
    _lastAttempt.clear();
    _candidates.clear();
    _connecting.clear();
    _pairing.clear();
    _seen.clear();
    discoveredDevices.clear();
    pairedDevices.clear();
    _incomingTransfers.clear();
    _forwardedPacketIds.clear();
    error = null;
    notifyListeners();

    await loadMessagesFromDisk();

    try {
      final hasPerms = await _ensurePermissions();
      if (!hasPerms) return;

      _server = await _bluetooth.startServer(
        serviceName: 'Bichat',
        uuid: _uuid,
        secure: false,
      );
      _serverSubscription = _server!.connections.listen(
        (connection) => _attach(connection, outgoing: false),
        onError: (Object e) {
          error = 'Bluetooth server connection failed: $e';
          notifyListeners();
        },
      );

      _discoverySubscription = _bluetooth.discoveryResults.listen(
        (device) {
          if (!active) return;
          final addr = device.address.toUpperCase();
          if (addr.isNotEmpty) {
            discoveredDevices[addr] = device;
            _candidates.add(addr);
            notifyListeners();
          }
        },
        onError: (Object _) {},
      );

      try {
        await _bluetooth.setDiscoverable(300);
      } catch (_) {}

      active = true;
      error = null;
      notifyListeners();

      _cycle();
      _scanTimer = Timer.periodic(_scanInterval, (_) => _cycle());
      _startRelayTimer();
    } catch (e) {
      error = 'Could not start Bluetooth chat: $e';
      await _stopBluetooth();
    }
    notifyListeners();
  }

  Future<void> leave({bool clearStorage = true}) async {
    active = false;
    _scanTimer?.cancel();
    _scanTimer = null;
    _relayFlushTimer?.cancel();
    _relayFlushTimer = null;
    _relayQueue.clear();

    try { AudioCallService.instance.endCall(); } catch (_) {}

    await _stopBluetooth();
    for (final link in _links.values.toList()) {
      link.subscription?.cancel();
      link.stateSubscription?.cancel();
      _closeConnection(link.connection);
    }
    _links.clear();
    members.clear();
    _connecting.clear();
    _pairing.clear();
    discoveredDevices.clear();
    pairedDevices.clear();
    _incomingTransfers.clear();
    _typingUsers.clear();
    for (final t in _typingTimers.values) {
      t.cancel();
    }
    _typingTimers.clear();
    _aiTyping = false;
    _forwardedPacketIds.clear();
    if (clearStorage) {
      await clearLocalStorage();
    }
    notifyListeners();
  }

  Future<void> _stopBluetooth() async {
    await _discoverySubscription?.cancel();
    _discoverySubscription = null;
    await _serverSubscription?.cancel();
    _serverSubscription = null;
    try {
      await _bluetooth.stopDiscovery();
    } catch (_) {}
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
  }

  Future<void> _closeConnection(BtcConnection connection) async {
    try {
      await connection.close();
    } catch (_) {}
    connection.dispose();
  }

  bool _connectedTo(String address) => _links.values.any(
        (link) => link.connection.address.toUpperCase() == address,
      );

  Future<void> scanNow() async {
    if (!active || _scanning) return;
    _cycle();
  }

  Future<void> makeDiscoverable() async {
    try {
      final ok = await _bluetooth.setDiscoverable(300);
      if (ok) {
        error = null;
      } else {
        error = 'Discoverability prompt was dismissed.';
      }
      notifyListeners();
    } catch (e) {
      error = 'Could not make discoverable: $e';
      notifyListeners();
    }
  }

  Future<void> _cycle() async {
    if (!active || _scanning) return;
    _scanning = true;
    notifyListeners();

    try {
      try {
        final paired = await _bluetooth.getPairedDevices();
        pairedDevices = paired;
        for (final device in paired) {
          final addr = device.address.toUpperCase();
          if (addr.isNotEmpty) {
            _candidates.add(addr);
            discoveredDevices.putIfAbsent(addr, () => device);
          }
        }
        notifyListeners();
      } catch (_) {}

      try {
        await _bluetooth.startDiscovery();
        await Future<void>.delayed(_scanDuration);
      } catch (_) {
      } finally {
        try {
          await _bluetooth.stopDiscovery();
        } catch (_) {}
      }

      final candidateList = _candidates.toList();
      final pairedAddresses = pairedDevices.map((d) => d.address.toUpperCase()).toSet();
      candidateList.sort((a, b) {
        final aPaired = pairedAddresses.contains(a);
        final bPaired = pairedAddresses.contains(b);
        if (aPaired && !bPaired) return -1;
        if (!aPaired && bPaired) return 1;
        return 0;
      });

      for (final address in candidateList) {
        if (!active) break;
        if (_connectedTo(address)) continue;
        await _tryConnect(address);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } catch (e) {
      if (active && error == null) {}
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  Future<void> _tryConnect(String address) async {
    if (!active || address.isEmpty || address == 'NULL') return;
    if (_connecting.contains(address) || _connectedTo(address) || _pairing.contains(address)) return;

    final lastAttempt = _lastAttempt[address];
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt).inSeconds < 15) {
      return;
    }
    _lastAttempt[address] = DateTime.now();

    final jitterMs = Random().nextInt(1500);
    await Future<void>.delayed(Duration(milliseconds: jitterMs));
    if (!active || _connectedTo(address) || _connecting.isNotEmpty) return;

    await _connect(address);
  }

  Future<bool> pairDevice(String address) async {
    final addr = address.toUpperCase();
    if (_pairing.contains(addr)) return false;
    _pairing.add(addr);
    error = null;
    notifyListeners();

    try {
      try {
        await _bluetooth.stopDiscovery();
      } catch (_) {}

      final bonded = await _bluetooth.bondDevice(addr);
      pairedDevices = await _bluetooth.getPairedDevices();
      notifyListeners();

      if (bonded || pairedDevices.any((d) => d.address.toUpperCase() == addr)) {
        await connectDevice(addr);
        return true;
      }
      return bonded;
    } catch (e) {
      error = 'Pairing failed: $e. You can also pair phones in Android Bluetooth Settings.';
      notifyListeners();
      return false;
    } finally {
      _pairing.remove(addr);
      notifyListeners();
    }
  }

  Future<void> connectDevice(String address) async {
    final addr = address.toUpperCase();
    if (!active) {
      error = 'Chat is not active. Please join room first.';
      notifyListeners();
      return;
    }
    if (_connectedTo(addr)) {
      error = 'Already connected to this device.';
      notifyListeners();
      return;
    }
    error = null;
    await _connect(addr);
  }

  Future<void> _connect(String address) async {
    final addr = address.toUpperCase();
    if (_connecting.contains(addr) || _connectedTo(addr)) return;
    _connecting.add(addr);
    notifyListeners();

    try {
      try {
        await _bluetooth.stopDiscovery();
      } catch (_) {}

      final connection = await _bluetooth.connect(
        address: addr,
        uuid: _uuid,
        secure: false,
        timeout: const Duration(seconds: 18),
      );

      if (!active) {
        await _closeConnection(connection);
        return;
      }
      _attach(connection, outgoing: true);
    } catch (_) {
    } finally {
      _connecting.remove(addr);
      notifyListeners();
    }
  }

  void _attach(BtcConnection connection, {required bool outgoing}) {
    final key = 'link-${_nextLinkId++}';
    final link = _Link(
      key: key,
      connection: connection,
      outgoing: outgoing,
    );
    _links[key] = link;

    link.subscription = connection.input.listen(
      (data) => _onData(link, data),
      onDone: () => _drop(key),
      onError: (Object _) => _drop(key),
    );

    link.stateSubscription = connection.stateStream.listen((state) {
      if (state == BtcConnectionState.disconnected) {
        _drop(key);
      }
    });

    _write(link, {'k': 'hello', 'tag': _tag, 'uid': uid, 'name': userName});
  }

  void _onData(_Link link, List<int> data) {
    link.buffer.addAll(data);
    while (true) {
      final newline = link.buffer.indexOf(10);
      if (newline < 0) return;
      final line = utf8.decode(link.buffer.sublist(0, newline), allowMalformed: true);
      link.buffer.removeRange(0, newline + 1);
      _handleLine(link, line);
    }
  }

  void _handleLine(_Link link, String line) {
    if (line.trim().isEmpty) return;
    try {
      final json = jsonDecode(line) as Map<String, dynamic>;
      switch (json['k']) {
        case 'hello':
          _hello(link, json);
        case 'msg':
          _incoming(link, json);
        case 'reaction':
          _onReaction(link, json);
        case 'typing':
          _onTyping(link, json);
        case 'seen':
          _onSeen(link, json);
        case 'unsent':
          _onUnsent(link, json);
        case 'edit':
          _onEdit(link, json);
        case 'f_start':
          _onFileStart(link, json);
        case 'f_chunk':
          _onFileChunk(link, json);
        case 'f_end':
          _onFileEnd(link, json);
        case 'call_audio':
          _onCallAudio(link, json);
        case 'call_start':
        case 'call_end':
          _onCallSignal(link, json);
      }
    } catch (_) {
      // Ignore malformed or unknown frames.
    }
  }

  void _hello(_Link link, Map<String, dynamic> json) {
    if (link.hello) return;
    final peerTag = json['tag'];
    final peerUid = json['uid'];
    final peerName = json['name'];
    if (peerTag != _tag || peerUid is! String || peerName is! String || peerUid == uid) {
      _drop(link.key, silent: true);
      return;
    }

    _Link? existing;
    for (final other in _links.values) {
      if (other != link && other.hello && other.uid == peerUid) {
        existing = other;
        break;
      }
    }

    link.uid = peerUid;
    link.name = peerName;
    if (existing != null) {
      final firstUid = uid.compareTo(peerUid) < 0 ? uid : peerUid;
      final newInitiator = link.outgoing ? uid : peerUid;
      if (newInitiator == firstUid) {
        _drop(existing.key, silent: true);
      } else {
        _drop(link.key, silent: true);
        return;
      }
    }

    link.hello = true;
    members[link.key] = RoomMember(
      endpointId: link.key,
      uid: peerUid,
      name: peerName,
    );
    _system('$peerName joined');
    error = null;
    notifyListeners();
    SoundService.instance.playJoin();

    try {
      AudioCallService.instance.bind((packet) {
        packet['uid'] = uid;
        packet['origin'] = uid;
        relayPacket(Map<String, dynamic>.from(packet), uid);
        _broadcastRaw(packet);
      });
    } catch (_) {}

    // A new hop just came online: re-deliver any stored relay packets so
    // messages that were queued while it was out of range are not lost.
    _flushRelayQueue();
  }

  void _drop(String key, {bool silent = false}) {
    final link = _links.remove(key);
    if (link == null) return;
    link.subscription?.cancel();
    link.stateSubscription?.cancel();
    _closeConnection(link.connection);
    final wasMember = members.remove(key) != null;
    if (wasMember && !silent) {
      _system('${link.name} left');
      SoundService.instance.playLeave();
    }
    notifyListeners();
  }

  void _system(String text) {
    messages.add(
      RoomMessage(
        id: 'sys-${DateTime.now().microsecondsSinceEpoch}',
        uid: '',
        sender: '',
        text: text,
        time: DateTime.now(),
        mine: false,
        system: true,
      ),
    );
  }

  Future<void> send(String text, {RoomMessage? replyTo}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;

    final message = RoomMessage(
      id: '$uid-${_counter++}',
      uid: uid,
      sender: userName,
      text: clean,
      time: DateTime.now(),
      mine: true,
      replyToId: replyTo?.id,
      replyToSender: replyTo?.mine == true ? userName : replyTo?.sender,
      replyToText: replyTo == null ? null : _replyPreview(replyTo),
      replyToIsMine: replyTo?.mine ?? false,
    );
    _seen.add(message.id);
    messages.add(message);
    notifyListeners();
    saveMessagesToDisk();
    if (members.isNotEmpty) {
      _broadcast(message);
    }

    SoundService.instance.playSend();

    if (checkIsMentioned(clean)) {
      onMentionReceived?.call(message);
      SoundService.instance.playNotify();
      NotificationService.instance.showMentionNotification(
        sender: userName,
        text: clean,
        roomTitle: '# public',
      );
    }
  }

  void _broadcast(RoomMessage message, {String? except}) {
    for (final link in _links.values.toList()) {
      if (!link.hello || link.key == except) continue;
      _write(link, {
        'k': 'msg',
        'origin': uid,
        'ttl': _meshTtl,
        ...message.toJson(),
      });
    }
  }

  void _broadcastRaw(Map<String, dynamic> data, {String? except}) {
    final enriched = Map<String, dynamic>.from(data);
    enriched.putIfAbsent('origin', () => uid);
    enriched.putIfAbsent('ttl', () => _meshTtl);
    for (final link in _links.values.toList()) {
      if (!link.hello || link.key == except) continue;
      _write(link, enriched);
    }
  }

  Future<void> _write(_Link link, Map<String, dynamic> data) async {
    try {
      await link.connection.output.writeString('${jsonEncode(data)}\n');
    } catch (e) {
      error = 'Bluetooth message could not be sent: $e';
      _drop(link.key);
    }
  }

  void _incoming(_Link link, Map<String, dynamic> json) {
    // Basic sanity checks on the envelope before trusting any fields.
    final rawId = json['i'];
    final rawUid = json['u'];
    final rawText = json['t'];
    if (rawId is! String || rawId.isEmpty || rawId.length > 128) return;
    if (rawUid is! String || rawUid.isEmpty || rawUid.length > 128) return;
    if (rawText is String && rawText.length > 20000) return;

    final message = RoomMessage.fromJson(json);
    if (!_seen.add(message.id)) {
      // Already seen — still forward relayed traffic so it can reach hops we
      // are connected to but the author is not (A -> B -> C mesh delivery).
      _relayForward(json, link);
      return;
    }
    // Keep the dedup set bounded so a flood of unique ids cannot grow memory
    // without limit. Oldest entries fall out first (insertion order is kept).
    if (_seen.length > 4000) {
      final keep = _seen.toList().sublist(_seen.length - 2000).toSet();
      _seen
        ..clear()
        ..addAll(keep);
    }

    final seenByMap = Map<String, String>.from(message.seenBy);
    seenByMap[uid] = userName;
    final messageWithSeen = message.copyWith(seenBy: seenByMap);

    messages.add(messageWithSeen);
    notifyListeners();
    _relayForward(json, link);
    saveMessagesToDisk();

    final seenPacket = {
      'k': 'seen',
      'mid': message.id,
      'uid': uid,
      'name': userName,
    };
    _broadcastRaw(seenPacket);

    final isBlockedSender = isBlocked(message.uid, message.sender);
    if (!message.mine && !isBlockedSender) {
      if (checkIsMentioned(message.text)) {
        onMentionReceived?.call(messageWithSeen);
        SoundService.instance.playNotify();
        NotificationService.instance.showMentionNotification(
          sender: message.sender,
          text: message.text,
          roomTitle: '# public',
        );
      }
    }

    SoundService.instance.playReceive();
  }

  /// Forwards a relayed packet to every other hop using store-and-forward,
  /// decrementing TTL and de-duplicating by origin + message id.
  void _relayForward(Map<String, dynamic> json, _Link from) {
    final origin = json['origin']?.toString() ?? json['u']?.toString() ?? '';
    if (origin.isEmpty || origin == uid) return;
    final clone = Map<String, dynamic>.from(json);
    clone['origin'] = origin;
    relayPacket(clone, origin);
  }

  Future<void> sendAttachment({
    required Uint8List bytes,
    required String fileName,
    required String fileType,
    String? caption,
    int? durationSeconds,
    RoomMessage? replyTo,
  }) async {
    final id = '$uid-${_counter++}';
    final cleanText = caption?.trim() ?? '';

    String? localPath;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final localFile = File(
        '${dir.path}/attachment-${_randomUid()}-$id.enc',
      );
      await _writeEncryptedFile(
        localFile,
        bytes,
        context: 'attachment:$id',
      );
      localPath = localFile.path;
    } catch (e, stackTrace) {
      debugPrint('Could not encrypt and save attachment: $e\n$stackTrace');
      error = 'Could not securely save attachment: $e';
      notifyListeners();
      return;
    }

    final hasPeers = members.isNotEmpty;

    final message = RoomMessage(
      id: id,
      uid: uid,
      sender: userName,
      text: cleanText,
      time: DateTime.now(),
      mine: true,
      fileType: fileType,
      fileName: fileName,
      fileSize: bytes.length,
      durationSeconds: durationSeconds,
      fileBytes: bytes,
      localPath: localPath,
      isTransferring: hasPeers,
      progress: hasPeers ? 0.0 : 1.0,
      replyToId: replyTo?.id,
      replyToSender: replyTo?.mine == true ? userName : replyTo?.sender,
      replyToText: replyTo == null ? null : _replyPreview(replyTo),
      replyToIsMine: replyTo?.mine ?? false,
    );

    _seen.add(id);
    messages.add(message);
    notifyListeners();
    saveMessagesToDisk();

    if (!hasPeers) return;

    const chunkSize = 16384;
    final totalChunks = (bytes.length / chunkSize).ceil().clamp(1, 999999);

    final startPacket = {
      'k': 'f_start',
      'id': id,
      'uid': uid,
      'sender': userName,
      'text': cleanText,
      'ft': fileType,
      'fn': fileName,
      'fs': bytes.length,
      'tc': totalChunks,
      if (durationSeconds != null) 'dur': durationSeconds,
      if (replyTo != null) 'rid': replyTo.id,
      if (replyTo != null)
        'rs': replyTo.mine == true ? userName : replyTo.sender,
      if (replyTo != null) 'rt': _replyPreview(replyTo),
      if (replyTo != null && replyTo.mine) 'rm': true,
    };
    _broadcastRaw(startPacket);

    for (int idx = 0; idx < totalChunks; idx++) {
      if (!active) break;
      final start = idx * chunkSize;
      final end = (start + chunkSize > bytes.length) ? bytes.length : start + chunkSize;
      final chunkData = bytes.sublist(start, end);
      final base64Chunk = base64Encode(chunkData);

      final chunkPacket = {
        'k': 'f_chunk',
        'id': id,
        'idx': idx,
        'd': base64Chunk,
      };
      _broadcastRaw(chunkPacket);

      final idxInMsg = messages.indexWhere((m) => m.id == id);
      if (idxInMsg != -1) {
        messages[idxInMsg] = messages[idxInMsg].copyWith(
          progress: (idx + 1) / totalChunks,
        );
        notifyListeners();
      }

      await Future.delayed(const Duration(milliseconds: 25));
    }

    final endPacket = {
      'k': 'f_end',
      'id': id,
    };
    _broadcastRaw(endPacket);

    final finalIdx = messages.indexWhere((m) => m.id == id);
    if (finalIdx != -1) {
      messages[finalIdx] = messages[finalIdx].copyWith(
        isTransferring: false,
        progress: 1.0,
      );
      notifyListeners();
    }
  }

  static const int _maxIncomingFileBytes = 64 * 1024 * 1024; // 64 MB
  static const int _maxChunkBytes = 64 * 1024; // per decoded chunk

  void _onFileStart(_Link link, Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final peerUid = json['uid'] as String?;
    final peerName = json['sender'] as String?;
    final fileType = json['ft'] as String? ?? 'file';
    final fileName = json['fn'] as String? ?? 'file';
    final fileSize = json['fs'] as int? ?? 0;
    final totalChunks = json['tc'] as int? ?? 1;
    final text = json['text'] as String? ?? '';
    final durationSeconds = json['dur'] as int?;

    if (id == null || peerUid == null || peerName == null || peerUid == uid) return;
    // Reject absurd/abusive transfers from rogue peers outright.
    if (fileSize < 0 || fileSize > _maxIncomingFileBytes) return;
    if (totalChunks < 1 || totalChunks > 20000) return;
    if (!_seen.add(id)) return;
    // Bound concurrent incoming transfers so a rogue peer cannot exhaust memory.
    if (_incomingTransfers.length >= 32) {
      _incomingTransfers.clear();
    }

    _incomingTransfers[id] = _IncomingTransfer(
      id: id,
      uid: peerUid,
      sender: peerName,
      text: text,
      fileType: fileType,
      fileName: fileName,
      fileSize: fileSize,
      totalChunks: totalChunks,
      durationSeconds: durationSeconds,
    );

    final message = RoomMessage(
      id: id,
      uid: peerUid,
      sender: peerName,
      text: text,
      time: DateTime.now(),
      mine: false,
      fileType: fileType,
      fileName: fileName,
      fileSize: fileSize,
      durationSeconds: durationSeconds,
      isTransferring: true,
      progress: 0.0,
      replyToId: json['rid'] as String?,
      replyToSender: json['rs'] as String?,
      replyToText: json['rt'] as String?,
      replyToIsMine: false,
    );

    messages.add(message);
    notifyListeners();

    if (!isBlocked(peerUid, peerName) && checkIsMentioned(text)) {
      onMentionReceived?.call(message);
      NotificationService.instance.showMentionNotification(
        sender: peerName,
        text: text,
        roomTitle: '# public',
      );
    }

    _broadcastRaw(json, except: link.key);
  }

  void _onFileChunk(_Link link, Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final idx = json['idx'] as int?;
    final dataStr = json['d'] as String?;
    if (id == null || idx == null || dataStr == null) return;

    final transfer = _incomingTransfers[id];
    if (transfer != null) {
      // Reject out-of-range indices and oversized chunks from rogue peers.
      if (idx < 0 || idx >= transfer.totalChunks) return;
      if (dataStr.length > _maxChunkBytes * 2) return;
      try {
        final chunkBytes = base64Decode(dataStr);
        if (chunkBytes.length > _maxChunkBytes) return;
        transfer.chunks[idx] = chunkBytes;

        final progress = transfer.chunks.length / transfer.totalChunks;
        final msgIdx = messages.indexWhere((m) => m.id == id);
        if (msgIdx != -1) {
          messages[msgIdx] = messages[msgIdx].copyWith(progress: progress);
          notifyListeners();
        }
      } catch (_) {}
    }

    _broadcastRaw(json, except: link.key);
  }

  Future<void> _onFileEnd(_Link link, Map<String, dynamic> json) async {
    final id = json['id'] as String?;
    if (id == null) return;

    final transfer = _incomingTransfers.remove(id);
    if (transfer != null) {
      final builder = BytesBuilder();
      for (int i = 0; i < transfer.totalChunks; i++) {
        final chunk = transfer.chunks[i];
        if (chunk != null) {
          builder.add(chunk);
        }
      }
      final fullBytes = builder.toBytes();
      // Guard against assembled payloads exceeding the advertised/global cap.
      if (fullBytes.length > _maxIncomingFileBytes) {
        if (transfer.uid.isNotEmpty) {
          debugPrint('Rejected oversized attachment from ${transfer.uid}');
        }
        _broadcastRaw(json, except: link.key);
        return;
      }

      String? localPath;
      try {
        final dir = await getApplicationDocumentsDirectory();
        final file = File(
          '${dir.path}/attachment-${_randomUid()}-$id.enc',
        );
        await _writeEncryptedFile(
          file,
          fullBytes,
          context: 'attachment:$id',
        );
        localPath = file.path;
      } catch (e, stackTrace) {
        debugPrint('Could not encrypt received attachment: $e\n$stackTrace');
        error = 'Could not securely save received attachment: $e';
        notifyListeners();
      }

      final msgIdx = messages.indexWhere((m) => m.id == id);
      if (msgIdx != -1) {
        messages[msgIdx] = messages[msgIdx].copyWith(
          fileBytes: fullBytes,
          localPath: localPath,
          durationSeconds: transfer.durationSeconds,
          isTransferring: false,
          progress: 1.0,
        );
        notifyListeners();
        saveMessagesToDisk();
      }
    }

    _broadcastRaw(json, except: link.key);
  }

  /// Short preview text for a quoted reply (handles attachments/unsent).
  String _replyPreview(RoomMessage m) {
    if (m.unsent) return 'Message unsent';
    if (m.isImage) return m.text.trim().isEmpty ? '📷 Photo' : '📷 ${m.text.trim()}';
    if (m.isVoice) return '🎤 Voice message';
    if (m.hasAttachment) return '📎 ${m.fileName ?? 'File'}';
    return m.text.trim();
  }

  /// Edits one of the local user's own messages and propagates the change.
  void editMessage(String messageId, String newText) {
    final clean = newText.trim();
    if (clean.isEmpty) return;
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    if (!messages[idx].mine || messages[idx].unsent) return;

    messages[idx] = messages[idx].copyWith(text: clean);
    notifyListeners();
    saveMessagesToDisk();

    _broadcastRaw({
      'k': 'edit',
      'mid': messageId,
      'uid': uid,
      't': clean,
    });
  }

  void _onEdit(_Link link, Map<String, dynamic> json) {
    final mid = json['mid'] as String?;
    final text = json['t'] as String?;
    if (mid == null || text == null) return;
    final idx = messages.indexWhere((m) => m.id == mid);
    if (idx != -1 && !messages[idx].unsent) {
      messages[idx] = messages[idx].copyWith(text: text);
      notifyListeners();
      saveMessagesToDisk();
      _broadcastRaw(json, except: link.key);
    }
  }

  /// Hides a message locally only (does not propagate to peers).
  void deleteForMe(String messageId) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    messages.removeAt(idx);
    notifyListeners();
    saveMessagesToDisk();
  }

  /// Unsends (deletes for everyone) a message the local user sent.
  void unsendMessage(String messageId) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    if (!messages[idx].mine) return;

    messages[idx] = messages[idx].copyWith(
      text: '',
      unsent: true,
      fileType: null,
      fileName: null,
      fileSize: null,
      fileBytes: null,
      localPath: null,
      isTransferring: false,
      reactions: const {},
      seenBy: const {},
    );
    notifyListeners();
    saveMessagesToDisk();

    _broadcastRaw({'k': 'unsent', 'mid': messageId, 'uid': uid});
  }

  void _onUnsent(_Link link, Map<String, dynamic> json) {
    final mid = json['mid'] as String?;
    if (mid == null) return;
    final idx = messages.indexWhere((m) => m.id == mid);
    if (idx != -1) {
      messages[idx] = messages[idx].copyWith(
        text: '',
        unsent: true,
        fileType: null,
        fileName: null,
        fileSize: null,
        fileBytes: null,
        localPath: null,
        isTransferring: false,
        reactions: const {},
        seenBy: const {},
      );
      notifyListeners();
      saveMessagesToDisk();
      _broadcastRaw(json, except: link.key);
    }
  }

  void reactToMessage(String messageId, String emoji) {    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      final current = Map<String, String>.from(messages[idx].reactions);
      if (current[uid] == emoji) {
        current.remove(uid);
      } else {
        current[uid] = emoji;
      }
      messages[idx] = messages[idx].copyWith(reactions: current);
      notifyListeners();
      saveMessagesToDisk();

      final packet = {
        'k': 'reaction',
        'mid': messageId,
        'uid': uid,
        'emoji': current[uid] ?? '',
      };
      _broadcastRaw(packet);
    }
  }

  void _onReaction(_Link link, Map<String, dynamic> json) {
    final mid = json['mid'] as String?;
    final peerUid = json['uid'] as String?;
    final emoji = json['emoji'] as String? ?? '';
    if (mid == null || peerUid == null) return;

    final idx = messages.indexWhere((m) => m.id == mid);
    if (idx != -1) {
      final current = Map<String, String>.from(messages[idx].reactions);
      if (emoji.isEmpty) {
        current.remove(peerUid);
      } else {
        current[peerUid] = emoji;
      }
      messages[idx] = messages[idx].copyWith(reactions: current);
      notifyListeners();
      saveMessagesToDisk();

      _broadcastRaw(json, except: link.key);
    }
  }

  void _onTyping(_Link link, Map<String, dynamic> json) {
    final tUid = json['uid'] as String?;
    final tName = json['name'] as String?;
    final isTyping = json['isTyping'] == true;
    if (tUid == null || tName == null || tUid == uid) return;

    if (tUid == 'bit_ai') {
      _aiTyping = isTyping;
      notifyListeners();
      return;
    }

    if (isTyping) {
      _typingUsers[tUid] = tName;
      _typingTimers[tUid]?.cancel();
      _typingTimers[tUid] = Timer(const Duration(seconds: 4), () {
        _typingUsers.remove(tUid);
        _typingTimers.remove(tUid);
        notifyListeners();
      });
    } else {
      _typingUsers.remove(tUid);
      _typingTimers.remove(tUid)?.cancel();
    }
    notifyListeners();
  }

  void setLocalTyping(bool isTyping) {
    if (members.isNotEmpty) {
      _broadcastRaw({
        'k': 'typing',
        'uid': uid,
        'name': userName,
        'isTyping': isTyping,
      });
    }
  }

  void setAiTyping(bool isTyping) {
    _aiTyping = isTyping;
    notifyListeners();
    if (members.isNotEmpty) {
      _broadcastRaw({
        'k': 'typing',
        'uid': 'bit_ai',
        'name': 'BitAi',
        'isTyping': isTyping,
      });
    }
  }

  Future<void> sendAiMessage(String text, {Uint8List? imageBytes, String? fileName}) async {
    final clean = text.trim();
    if (clean.isEmpty && imageBytes == null) return;

    final message = RoomMessage(
      id: 'ai-${DateTime.now().microsecondsSinceEpoch}',
      uid: 'bit_ai',
      sender: 'BitAi',
      text: clean,
      time: DateTime.now(),
      mine: false,
      fileType: imageBytes != null ? 'image' : null,
      fileName: fileName ?? (imageBytes != null ? 'ai_photo.jpg' : null),
      fileBytes: imageBytes,
    );
    _seen.add(message.id);
    messages.add(message);
    notifyListeners();
    saveMessagesToDisk();
    if (members.isNotEmpty) {
      _broadcast(message);
    }
  }

  void _onSeen(_Link link, Map<String, dynamic> json) {
    final mid = json['mid'] as String?;
    final peerUid = json['uid'] as String?;
    final peerName = json['name'] as String? ?? 'User';
    if (mid == null || peerUid == null) return;

    final idx = messages.indexWhere((m) => m.id == mid);
    if (idx != -1) {
      final current = Map<String, String>.from(messages[idx].seenBy);
      if (!current.containsKey(peerUid)) {
        current[peerUid] = peerName;
        messages[idx] = messages[idx].copyWith(seenBy: current);
        notifyListeners();
        saveMessagesToDisk();
      }
      _broadcastRaw(json, except: link.key);
    }
  }

  void markMessageSeen(String messageId) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      final m = messages[idx];
      if (m.seenBy.containsKey(uid)) return;

      final current = Map<String, String>.from(m.seenBy);
      current[uid] = userName;
      messages[idx] = m.copyWith(seenBy: current);
      notifyListeners();
      saveMessagesToDisk();

      final packet = {
        'k': 'seen',
        'mid': messageId,
        'uid': uid,
        'name': userName,
      };
      _broadcastRaw(packet);
    }
  }

  void markAllMessagesSeen() {
    bool changed = false;
    for (int i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (!m.mine && !m.seenBy.containsKey(uid)) {
        final current = Map<String, String>.from(m.seenBy);
        current[uid] = userName;
        messages[i] = m.copyWith(seenBy: current);
        changed = true;

        final packet = {
          'k': 'seen',
          'mid': m.id,
          'uid': uid,
          'name': userName,
        };
        _broadcastRaw(packet);
      }
    }
    if (changed) {
      notifyListeners();
      saveMessagesToDisk();
    }
  }

  Future<String?> saveAttachmentToDevice(RoomMessage message) async {
    Uint8List? bytes;
    try {
      bytes = await readAttachmentBytes(message);
    } catch (e, stackTrace) {
      debugPrint('Could not decrypt attachment for export: $e\n$stackTrace');
      error = 'Could not decrypt attachment: $e';
      notifyListeners();
      return null;
    }
    if (bytes == null || bytes.isEmpty) {
      error = 'File data is not available to download.';
      notifyListeners();
      return null;
    }

    try {
      Directory? targetDir;
      try {
        final publicDownload = Directory('/storage/emulated/0/Download');
        if (publicDownload.existsSync()) {
          targetDir = publicDownload;
        }
      } catch (_) {}

      targetDir ??= await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();

      final baseName = _sanitizeFileName(
        message.fileName ?? 'bichat_file_${DateTime.now().millisecondsSinceEpoch}',
      );
      var savePath = '${targetDir.path}/$baseName';
      var counter = 1;
      while (File(savePath).existsSync()) {
        final dot = baseName.lastIndexOf('.');
        if (dot != -1) {
          final name = baseName.substring(0, dot);
          final ext = baseName.substring(dot);
          savePath = '${targetDir.path}/${name}_$counter$ext';
        } else {
          savePath = '${targetDir.path}/${baseName}_$counter';
        }
        counter++;
      }

      final file = File(savePath);
      await file.writeAsBytes(bytes);
      return savePath;
    } catch (e) {
      error = 'Could not save file to device: $e';
      notifyListeners();
      return null;
    }
  }

  /// Strips path separators and traversal sequences from an incoming file
  /// name so a malicious peer cannot write outside the download directory.
  static String _sanitizeFileName(String raw) {
    var name = raw.replaceAll('\\', '/').split('/').last.trim();
    name = name.replaceAll('..', '').replaceAll(RegExp(r'[\x00-\x1F]'), '');
    name = name.replaceAll(RegExp(r'[<>:"|?*]'), '_');
    if (name.isEmpty || name == '.' || name == '..') {
      name = 'bichat_file_${DateTime.now().millisecondsSinceEpoch}';
    }
    if (name.length > 120) {
      final dot = name.lastIndexOf('.');
      if (dot > 0 && dot > name.length - 20) {
        name = name.substring(0, 120 - (name.length - dot)) + name.substring(dot);
      } else {
        name = name.substring(0, 120);
      }
    }
    return name;
  }

  // ── MESH RELAY (STORE-AND-FORWARD / TURN-STYLE) ──────────────────────────

  /// Mesh relay: a peer that doesn't have the app can still receive messages
  /// relayed through intermediate peers that do. Each packet carries a TTL,
  /// is deduped by origin + id to prevent loops, and is stored so it can be
  /// re-sent when a hop comes back into range (store-and-forward).
  void relayPacket(Map<String, dynamic> packet, String originUid,
      {int ttl = _meshTtl}) {
    if (!active) return;
    final pktId =
        '$originUid-${packet['id'] ?? packet['seq'] ?? DateTime.now().millisecondsSinceEpoch}';
    if (_forwardedPacketIds.contains(pktId)) return;
    _forwardedPacketIds.add(pktId);
    if (_forwardedPacketIds.length > 4000) {
      final keep =
          _forwardedPacketIds.toList().sublist(_forwardedPacketIds.length - 2000).toSet();
      _forwardedPacketIds
        ..clear()
        ..addAll(keep);
    }

    final currentTtl = (packet['ttl'] as int? ?? ttl) - 1;
    if (currentTtl <= 0) return;

    packet['ttl'] = currentTtl;
    packet['r'] = true; // relayed
    packet['rt'] = DateTime.now().millisecondsSinceEpoch;

    // Store for later re-delivery if no live hop is currently available.
    _enqueueRelay(pktId, packet, currentTtl);

    _deliverRelay(packet);
  }

  void _enqueueRelay(String id, Map<String, dynamic> packet, int ttl) {
    if (_relayQueue.length >= _relayMaxEntries) {
      final oldest = _relayQueue.entries.reduce(
        (a, b) => a.value.storedAt.isBefore(b.value.storedAt) ? a : b,
      );
      _relayQueue.remove(oldest.key);
    }
    _relayQueue[id] = _RelayEntry(
      packet: Map<String, dynamic>.from(packet),
      ttl: ttl,
    );
  }

  /// Writes a packet to every live hello'd link.
  void _deliverRelay(Map<String, dynamic> packet) {
    for (final link in _links.values.toList()) {
      if (!link.hello) continue;
      _write(link, packet);
    }
  }

  /// Re-sends all stored relay packets to currently-connected hops.
  void _flushRelayQueue() {
    if (_relayQueue.isEmpty || !active) return;
    final now = DateTime.now();
    final expired = <String>[];
    for (final entry in _relayQueue.entries) {
      final age = now.difference(entry.value.storedAt);
      if (age.inMinutes >= 2 || entry.value.attempts >= 4) {
        expired.add(entry.key);
        continue;
      }
      entry.value.attempts++;
      _deliverRelay(entry.value.packet);
    }
    for (final id in expired) {
      _relayQueue.remove(id);
    }
  }

  void _startRelayTimer() {
    _relayFlushTimer?.cancel();
    _relayFlushTimer = Timer.periodic(_relayFlushInterval, (_) {
      _flushRelayQueue();
    });
  }

  /// Audio call: relay PCM chunks through the mesh (TURN-style) when no
  /// direct link exists between call participants.
  void _onCallAudio(_Link link, Map<String, dynamic> json) {
    final origin = json['origin']?.toString() ?? json['uid']?.toString() ?? '';
    if (origin != uid && origin.isNotEmpty) {
      json['uid'] = origin;
      try {
        relayPacket(Map<String, dynamic>.from(json), origin);
      } catch (_) {}
    }
    try {
      AudioCallService.instance.onIncomingPacket(json);
    } catch (_) {}
  }

  void _onCallSignal(_Link link, Map<String, dynamic> json) {
    final origin = json['origin']?.toString() ?? json['uid']?.toString() ?? '';
    if (origin != uid && origin.isNotEmpty) {
      json['uid'] = origin;
      try {
        relayPacket(Map<String, dynamic>.from(json), origin);
      } catch (_) {}
    }
    try {
      AudioCallService.instance.onCallSignal(json); } catch (_) {}
  }

  /// Send audio call audio chunk with mesh relay support.
  void sendCallAudio(Uint8List pcm) {
    // Disabled
  }
}
