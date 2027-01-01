// lib/models/room_message.dart
import 'dart:typed_data';

class RoomMessage {
  final String id;
  final String uid;
  final String sender;
  final String text;
  final DateTime time;
  final bool mine;
  final bool system;

  /// True when the sender unsent (deleted for everyone) this message.
  final bool unsent;

  /// True when the local user chose "delete for me" on this message.
  final bool deletedForMe;

  /// Reply support: id + preview of the message being quoted.
  final String? replyToId;
  final String? replyToSender;
  final String? replyToText;
  final bool replyToIsMine;

  // Attachment properties
  final String? fileType; // 'image', 'voice', or 'file'
  final String? fileName;
  final int? fileSize;
  final int? durationSeconds; // for voice notes
  final String? localPath;
  final Uint8List? fileBytes;
  final bool isTransferring;
  final double progress; // 0.0 to 1.0

  // Emoji reactions: {uid: emoji}
  final Map<String, String> reactions;

  // Seen by tracking: {uid: username}
  final Map<String, String> seenBy;

  const RoomMessage({
    required this.id,
    required this.uid,
    required this.sender,
    required this.text,
    required this.time,
    required this.mine,
    this.system = false,
    this.unsent = false,
    this.deletedForMe = false,
    this.replyToId,
    this.replyToSender,
    this.replyToText,
    this.replyToIsMine = false,
    this.fileType,
    this.fileName,
    this.fileSize,
    this.durationSeconds,
    this.localPath,
    this.fileBytes,
    this.isTransferring = false,
    this.progress = 1.0,
    this.reactions = const {},
    this.seenBy = const {},
  });

  bool get hasAttachment => fileType != null;
  bool get isImage => fileType == 'image';
  bool get isVoice => fileType == 'voice';
  bool get hasReply => replyToId != null;

  /// Counts of each emoji reaction: { '❤️': 2, '🔥': 1 }
  Map<String, int> get reactionCounts {
    final counts = <String, int>{};
    for (final emoji in reactions.values) {
      if (emoji.isNotEmpty) {
        counts[emoji] = (counts[emoji] ?? 0) + 1;
      }
    }
    return counts;
  }

  RoomMessage copyWith({
    String? id,
    String? uid,
    String? sender,
    String? text,
    DateTime? time,
    bool? mine,
    bool? system,
    bool? unsent,
    bool? deletedForMe,
    String? replyToId,
    String? replyToSender,
    String? replyToText,
    bool? replyToIsMine,
    String? fileType,
    String? fileName,
    int? fileSize,
    int? durationSeconds,
    String? localPath,
    Uint8List? fileBytes,
    bool? isTransferring,
    double? progress,
    Map<String, String>? reactions,
    Map<String, String>? seenBy,
  }) {
    return RoomMessage(
      id: id ?? this.id,
      uid: uid ?? this.uid,
      sender: sender ?? this.sender,
      text: text ?? this.text,
      time: time ?? this.time,
      mine: mine ?? this.mine,
      system: system ?? this.system,
      unsent: unsent ?? this.unsent,
      deletedForMe: deletedForMe ?? this.deletedForMe,
      replyToId: replyToId ?? this.replyToId,
      replyToSender: replyToSender ?? this.replyToSender,
      replyToText: replyToText ?? this.replyToText,
      replyToIsMine: replyToIsMine ?? this.replyToIsMine,
      fileType: fileType ?? this.fileType,
      fileName: fileName ?? this.fileName,
      fileSize: fileSize ?? this.fileSize,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      localPath: localPath ?? this.localPath,
      fileBytes: fileBytes ?? this.fileBytes,
      isTransferring: isTransferring ?? this.isTransferring,
      progress: progress ?? this.progress,
      reactions: reactions ?? this.reactions,
      seenBy: seenBy ?? this.seenBy,
    );
  }

  Map<String, dynamic> toJson() => {
        'i': id,
        'u': uid,
        's': sender,
        't': text,
        if (unsent) 'us': true,
        if (replyToId != null) 'rid': replyToId,
        if (replyToSender != null) 'rs': replyToSender,
        if (replyToText != null) 'rt': replyToText,
        if (replyToIsMine) 'rm': true,
        if (fileType != null) 'ft': fileType,
        if (fileName != null) 'fn': fileName,
        if (fileSize != null) 'fs': fileSize,
        if (durationSeconds != null) 'dur': durationSeconds,
        if (reactions.isNotEmpty) 'r': reactions,
        if (seenBy.isNotEmpty) 'sb': seenBy,
      };

  factory RoomMessage.fromJson(Map<String, dynamic> j) {
    Map<String, String> parsedReactions = {};
    if (j['r'] is Map) {
      parsedReactions = (j['r'] as Map).map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    }
    Map<String, String> parsedSeenBy = {};
    if (j['sb'] is Map) {
      parsedSeenBy = (j['sb'] as Map).map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    }

    return RoomMessage(
      id: j['i'] as String,
      uid: j['u'] as String,
      sender: j['s'] as String,
      text: j['t'] as String? ?? '',
      time: DateTime.now(),
      mine: false,
      unsent: j['us'] == true,
      replyToId: j['rid'] as String?,
      replyToSender: j['rs'] as String?,
      replyToText: j['rt'] as String?,
      replyToIsMine: j['rm'] == true,
      fileType: j['ft'] as String?,
      fileName: j['fn'] as String?,
      fileSize: j['fs'] as int?,
      durationSeconds: j['dur'] as int?,
      reactions: parsedReactions,
      seenBy: parsedSeenBy,
    );
  }

  Map<String, dynamic> toStorageJson() => {
        'id': id,
        'uid': uid,
        'sender': sender,
        'text': text,
        'time': time.toIso8601String(),
        'mine': mine,
        'system': system,
        'unsent': unsent,
        'deletedForMe': deletedForMe,
        'replyToId': replyToId,
        'replyToSender': replyToSender,
        'replyToText': replyToText,
        'replyToIsMine': replyToIsMine,
        'fileType': fileType,
        'fileName': fileName,
        'fileSize': fileSize,
        'durationSeconds': durationSeconds,
        'localPath': localPath,
        'progress': progress,
        'reactions': reactions,
        'seenBy': seenBy,
      };

  factory RoomMessage.fromStorageJson(Map<String, dynamic> j) {
    Map<String, String> parsedReactions = {};
    if (j['reactions'] is Map) {
      parsedReactions = (j['reactions'] as Map).map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    }
    Map<String, String> parsedSeenBy = {};
    if (j['seenBy'] is Map) {
      parsedSeenBy = (j['seenBy'] as Map).map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    }
    return RoomMessage(
      id: j['id'] as String? ?? '',
      uid: j['uid'] as String? ?? '',
      sender: j['sender'] as String? ?? 'User',
      text: j['text'] as String? ?? '',
      time: j['time'] != null ? (DateTime.tryParse(j['time']) ?? DateTime.now()) : DateTime.now(),
      mine: j['mine'] as bool? ?? false,
      system: j['system'] as bool? ?? false,
      unsent: j['unsent'] as bool? ?? false,
      deletedForMe: j['deletedForMe'] as bool? ?? false,
      replyToId: j['replyToId'] as String?,
      replyToSender: j['replyToSender'] as String?,
      replyToText: j['replyToText'] as String?,
      replyToIsMine: j['replyToIsMine'] as bool? ?? false,
      fileType: j['fileType'] as String?,
      fileName: j['fileName'] as String?,
      fileSize: j['fileSize'] as int?,
      durationSeconds: j['durationSeconds'] as int?,
      localPath: j['localPath'] as String?,
      progress: (j['progress'] as num?)?.toDouble() ?? 1.0,
      reactions: parsedReactions,
      seenBy: parsedSeenBy,
    );
  }
}