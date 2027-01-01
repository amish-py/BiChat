// lib/screens/room_chat_screen.dart
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../models/room_message.dart';
import '../services/audio_call_service.dart';
import '../services/avatar_service.dart';
import '../services/bit_ai_service.dart';
import '../services/hf_model_downloader.dart';
import '../services/notification_service.dart';
import '../services/room_services.dart';
import '../services/sound_service.dart';
import '../theme.dart';
import '../widgets/pill_button.dart';
import 'call_screen.dart';
import 'profile_sheet.dart';
import 'thank_you_screen.dart';

class RoomChatScreen extends StatefulWidget {
  const RoomChatScreen({super.key});

  @override
  State<RoomChatScreen> createState() => _RoomChatScreenState();
}

class _RoomChatScreenState extends State<RoomChatScreen> {
  final RoomService _s = RoomService.instance;
  final TextEditingController _input = TextEditingController();
  final FocusNode _composerFocus = FocusNode();

  // Voice recording state
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  bool _isStartingRecorder = false;
  bool _stopRequestedWhileStarting = false;
  bool _recordCancelled = false;
  int _recordSeconds = 0;
  DateTime? _recordStartTime;
  String? _currentRecordingPath;
  Timer? _recordTimer;
  double _dragOffset = 0.0;

  // Mention & Notification state
  bool _showMentionSuggestions = false;
  bool _showAiSuggestion = false;
  int _mentionStartIndex = -1;
  List<RoomMember> _matchingMembers = [];
  RoomMessage? _mentionNotification;
  RoomMessage? _lastMentionNotification;
  Timer? _notificationTimer;

  // Typing status state
  Timer? _typingDebounceTimer;
  bool _isLocalTyping = false;
  bool _isAiGenerating = false;

  /// The message the user is currently replying to (null when not replying).
  RoomMessage? _replyingTo;

  static const List<String> _quickEmojis = [
    '❤️',
    '😂',
    '😮',
    '😢',
    '👍',
    '🔥',
    '🎉',
  ];

  String get _title => 'Chatting';
  String get _hint => 'Message everyone...';

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
    _s.onMentionReceived = _handleMentionReceived;
    NotificationService.instance.init();
    NotificationService.instance.requestPermission();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _s.join();
      _s.markAllMessagesSeen();
      _prepareAvatarModel();
    });
  }

  /// Kicks off the one-time avatar model download in the background and, when
  /// finished, asks avatars to regenerate. Silent and best-effort — the app is
  /// fully usable with the built-in vector avatars while it runs.
  Future<void> _prepareAvatarModel() async {
    if (HfModelDownloader.instance.allDone) return;
    HfModelDownloader.instance.onChanged = () {
      if (mounted) setState(() {});
    };
    AvatarCache.instance.onAvatarReady = (_) {
      if (mounted) setState(() {});
    };
    await HfModelDownloader.instance.ensureModel();
    if (mounted) setState(() {});
  }

  void _handleMentionReceived(RoomMessage m) {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _mentionNotification = m;
      _lastMentionNotification = m;
    });
    _notificationTimer?.cancel();
    _notificationTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _mentionNotification = null);
    });
  }

  void _onInputChanged() {
    final text = _input.text;
    final sel = _input.selection;
    if (sel.baseOffset > 0) {
      final beforeCursor = text.substring(0, sel.baseOffset);
      final atIndex = beforeCursor.lastIndexOf('@');
      if (atIndex != -1) {
        final query = beforeCursor.substring(atIndex + 1);
        if (!query.contains(' ')) {
          final members = _s.members.values.toList();
          final q = query.toLowerCase();
          final matches = members.where((m) => m.name.toLowerCase().contains(q)).toList();
          final matchAi = q.isEmpty || 'bitai'.contains(q) || 'ai'.contains(q) || 'bit'.contains(q) || 'bot'.contains(q);
          setState(() {
            _showMentionSuggestions = true;
            _mentionStartIndex = atIndex;
            _matchingMembers = matches.isNotEmpty ? matches : (q.isEmpty ? members : []);
            _showAiSuggestion = matchAi;
          });
          _handleTypingStatus(text);
          return;
        }
      }
    }
    if (_showMentionSuggestions) {
      setState(() {
        _showMentionSuggestions = false;
        _showAiSuggestion = false;
      });
    }
    _handleTypingStatus(text);
  }

  void _handleTypingStatus(String text) {    if (text.trim().isNotEmpty) {
      if (!_isLocalTyping) {
        _isLocalTyping = true;
        _s.setLocalTyping(true);
      }
      _typingDebounceTimer?.cancel();
      _typingDebounceTimer = Timer(const Duration(milliseconds: 3200), () {
        if (_isLocalTyping) {
          _isLocalTyping = false;
          _s.setLocalTyping(false);
        }
      });
    } else {
      if (_isLocalTyping) {
        _isLocalTyping = false;
        _typingDebounceTimer?.cancel();
        _s.setLocalTyping(false);
      }
    }
  }

  void _selectMention(RoomMember member) {
    final text = _input.text;
    final start = _mentionStartIndex;
    final cursor = _input.selection.baseOffset;
    if (start >= 0 && cursor >= start) {
      final prefix = text.substring(0, start);
      final suffix = cursor <= text.length ? text.substring(cursor) : '';
      final replacement = '@${member.name} ';
      _input.value = TextEditingValue(
        text: '$prefix$replacement$suffix',
        selection: TextSelection.collapsed(offset: prefix.length + replacement.length),
      );
    }
    setState(() {
      _showMentionSuggestions = false;
      _showAiSuggestion = false;
    });
  }

  void _selectMentionAi() {
    final text = _input.text;
    final start = _mentionStartIndex;
    final cursor = _input.selection.baseOffset;
    if (start >= 0 && cursor >= start) {
      final prefix = text.substring(0, start);
      final suffix = cursor <= text.length ? text.substring(cursor) : '';
      const replacement = '@BitAi ';
      _input.value = TextEditingValue(
        text: '$prefix$replacement$suffix',
        selection: TextSelection.collapsed(offset: prefix.length + replacement.length),
      );
    } else {
      _input.value = TextEditingValue(
        text: '${_input.text}@BitAi ',
        selection: TextSelection.collapsed(offset: _input.text.length + 7),
      );
    }
    setState(() {
      _showMentionSuggestions = false;
      _showAiSuggestion = false;
    });
  }

  Future<void> _confirmLeave() async {
    await SoundService.instance.playTap();
    final shouldLeave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: const Color(0xFF141416),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFF27272A)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Leave Chat?',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Leaving will disconnect from nearby phones and permanently clear this session.',
                style: TextStyle(color: Color(0xFF71717A), fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  GestureDetector(
                    onTap: () async { await SoundService.instance.playTap(); Navigator.of(dialogContext).pop(false); },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1F),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: const Text(
                        'Stay',
                        style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () async { await SoundService.instance.playTap(); Navigator.of(dialogContext).pop(true); },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Leave',
                        style: TextStyle(color: Colors.black, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (shouldLeave == true && mounted) {
      // If a call is still running, tear it down first. Leaving the chat while
      // the call screen is still mounted caused a black screen on the way out.
      try {
        if (AudioCallService.instance.inCall) {
          await AudioCallService.instance.endCall();
        }
      } catch (_) {}
      await SoundService.instance.playLeave();
      await _s.leave(clearStorage: true);
      if (mounted) {
        Navigator.of(context).pushReplacement(ThankYouScreen.route());
      }
    }
  }

  @override
  void dispose() {
    _input.removeListener(_onInputChanged);
    _typingDebounceTimer?.cancel();
    if (_isLocalTyping) {
      _s.setLocalTyping(false);
    }
    _s.onMentionReceived = null;
    _notificationTimer?.cancel();
    _recordTimer?.cancel();
    _audioRecorder.dispose();
    _composerFocus.dispose();
    _input.dispose();
    super.dispose();
  }



  String _formatFullTime(DateTime t) {
    final hour = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
    final ampm = t.hour >= 12 ? 'PM' : 'AM';
    final min = t.minute.toString().padLeft(2, '0');
    return '$hour:$min $ampm';
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _send() async {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    await SoundService.instance.playTap();
    final replyTarget = _replyingTo;
    _s.send(text, replyTo: replyTarget);
    _input.clear();
    if (replyTarget != null) {
      setState(() => _replyingTo = null);
    }

    if (_isLocalTyping) {
      _isLocalTyping = false;
      _typingDebounceTimer?.cancel();
      _s.setLocalTyping(false);
    }

    if (_isMentioningAi(text)) {
      _triggerBitAi(text);
    }
  }

  /// Starts replying to [m]: shows the quote bar and focuses the composer.
  void _startReply(RoomMessage m) {
    setState(() => _replyingTo = m);
    _input.text = _input.text; // keep draft
    FocusScope.of(context).requestFocus(_composerFocus);
  }

  void _cancelReply() {
    SoundService.instance.playTap();
    setState(() => _replyingTo = null);
  }

  bool _isMentioningAi(String text) {
    final lower = text.toLowerCase();
    return lower.contains('@bitai') ||
        lower.contains('@bit_ai') ||
        lower.contains('@ai') ||
        lower.contains('@bit');
  }

  String _extractAiPrompt(String text) {
    return text
        .replaceAll(RegExp(r'@(bitai|bit_ai|ai|bit)', caseSensitive: false), '')
        .trim();
  }

  Future<void> _triggerBitAi(String fullText) async {
    final prompt = _extractAiPrompt(fullText);
    setState(() {
      _isAiGenerating = true;
    });
    _s.setAiTyping(true);

    try {
      final result = await BitAiService.instance.askWithMedia(prompt);
      if (mounted) {
        if (result.isImage && result.imageBytes != null) {
          await _s.sendAiMessage(result.text, imageBytes: result.imageBytes);
        } else {
          await _s.sendAiMessage(result.text);
        }
      }
    } catch (_) {
      if (mounted) {
        await _s.sendAiMessage('Ai is currently facing internal issue');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isAiGenerating = false;
        });
      }
      _s.setAiTyping(false);
    }
  }

  // ── VOICE RECORDING (INSTANT HOLD & RELEASE TO SEND) ─────────────────────

  Offset _pointerDownPos = Offset.zero;

  Future<void> _onMicPointerDown(PointerDownEvent event) async {
    await SoundService.instance.playTap();
    _pointerDownPos = event.position;

    final hasPerm = await _audioRecorder.hasPermission();
    if (!hasPerm) {
      final status = await Permission.microphone.request();
      if (!status.isGranted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Please allow microphone permission to send voice notes.')),
          );
        }
        return;
      }
    }

    if (_isRecording || _isStartingRecorder) return;

    final tempDir = await getTemporaryDirectory();
    final path = '${tempDir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    _currentRecordingPath = path;

    setState(() {
      _isRecording = true;
      _isStartingRecorder = true;
      _stopRequestedWhileStarting = false;
      _recordCancelled = false;
      _recordSeconds = 0;
      _dragOffset = 0.0;
    });

    _recordStartTime = DateTime.now();
    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (mounted && _recordStartTime != null) {
        final sec = DateTime.now().difference(_recordStartTime!).inSeconds;
        if (sec != _recordSeconds) {
          setState(() => _recordSeconds = sec);
        }
      }
    });

    HapticFeedback.heavyImpact();

    try {
      await _audioRecorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 48000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
    } catch (e) {
      debugPrint('AAC start failed, falling back to default encoder: $e');
      try {
        await _audioRecorder.start(
          const RecordConfig(),
          path: path,
        );
      } catch (e2) {
        debugPrint('Fallback start also failed: $e2');
      }
    } finally {
      _isStartingRecorder = false;
      if (_stopRequestedWhileStarting) {
        _onMicPointerUp(null);
      }
    }
  }

  void _onMicPointerMove(PointerMoveEvent event) {
    if (!_isRecording) return;
    final dx = event.position.dx - _pointerDownPos.dx;
    setState(() {
      _dragOffset = dx.clamp(-120.0, 0.0);
      if (dx < -60 && !_recordCancelled) {
        _recordCancelled = true;
        HapticFeedback.selectionClick();
      } else if (dx >= -60 && _recordCancelled) {
        _recordCancelled = false;
      }
    });
  }

  Future<void> _onMicPointerUp(PointerUpEvent? event) async {
    if (!_isRecording) return;

    if (_isStartingRecorder) {
      _stopRequestedWhileStarting = true;
      return;
    }

    _recordTimer?.cancel();
    _recordTimer = null;

    final elapsedMs = _recordStartTime != null
        ? DateTime.now().difference(_recordStartTime!).inMilliseconds
        : 0;
    final durSec = math.max(1, (elapsedMs / 1000).round());
    final isCancelled = _recordCancelled;
    final localPath = _currentRecordingPath;

    setState(() {
      _isRecording = false;
      _isStartingRecorder = false;
      _stopRequestedWhileStarting = false;
      _recordSeconds = 0;
      _dragOffset = 0.0;
      _currentRecordingPath = null;
    });

    String? stoppedPath;
    try {
      stoppedPath = await _audioRecorder.stop();
    } catch (e) {
      debugPrint('Recorder stop error: $e');
    }

    final finalPath = stoppedPath ?? localPath;

    if (isCancelled) {
      HapticFeedback.lightImpact();
      if (finalPath != null) {
        try {
          File(finalPath).deleteSync();
        } catch (_) {}
      }
      return;
    }

    // Minimum hold threshold is 350ms (less is an accidental tap)
    if (elapsedMs < 350 || finalPath == null) {
      if (finalPath != null) {
        try {
          File(finalPath).deleteSync();
        } catch (_) {}
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Hold to record voice note, release to send'),
            duration: Duration(milliseconds: 1500),
          ),
        );
      }
      return;
    }

    // Wait for file buffer flush if necessary
    final file = File(finalPath);
    int retries = 0;
    while (retries < 6 && (!await file.exists() || (await file.length()) == 0)) {
      await Future.delayed(const Duration(milliseconds: 40));
      retries++;
    }

    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      if (bytes.isNotEmpty) {
        final fileName = 'voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
        HapticFeedback.mediumImpact();
        await _s.sendAttachment(
          bytes: bytes,
          fileName: fileName,
          fileType: 'voice',
          durationSeconds: durSec,
          replyTo: _replyingTo,
        );
        if (mounted && _replyingTo != null) {
          setState(() => _replyingTo = null);
        }
      }
    }
  }

  void _onMicPointerCancel(PointerCancelEvent event) {
    if (!_isRecording) return;
    _recordCancelled = true;
    _onMicPointerUp(null);
  }

  // ── EMOJI REACTION POPUP (CLEANLY FLOATING ABOVE MESSAGE, ZERO OVERLAP) ───

  void _showReactionMenu(BuildContext context, RoomMessage m, Offset touchPos) async { await SoundService.instance.playTap();
    HapticFeedback.mediumImpact();
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final topPadding = mediaQuery.padding.top;

    // Anchor menu ABOVE the touched message by default
    // If touched near top of screen (< topPadding + 110), anchor BELOW the touch point
    final bool showBelow = touchPos.dy < topPadding + 110;
    final double topPos = showBelow
        ? (touchPos.dy + 16)
        : (touchPos.dy - 96).clamp(topPadding + 10, mediaQuery.size.height - 130);

    // Responsive width dynamically sized for screen (max 310px, min screenWidth - 32px)
    final double menuWidth = math.min(screenWidth - 32, 310.0);
    // Align with message bubble: sender right-aligned, other left-aligned
    final double leftPos = m.mine
        ? (screenWidth - menuWidth - 16).clamp(16.0, screenWidth - menuWidth - 16)
        : 16.0;

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Reactions',
      barrierColor: Colors.black26,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, anim1, anim2) {
        return Stack(
          children: [
            Positioned(
              top: topPos,
              left: leftPos,
              child: Material(
                color: Colors.transparent,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.7, end: 1.0),
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutBack,
                  builder: (context, scale, child) => Transform.scale(
                    scale: scale,
                    alignment: m.mine ? Alignment.bottomRight : Alignment.bottomLeft,
                    child: child,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                    children: [
                      // Info badge shown on hold: Timestamp + Who has seen the message
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        constraints: BoxConstraints(maxWidth: screenWidth - 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141416),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFF2E2E32), width: 1.2),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black87,
                              blurRadius: 16,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.access_time_rounded, size: 12, color: Color(0xFFA1A1AA)),
                            const SizedBox(width: 5),
                            Text(
                              _formatFullTime(m.time),
                              style: const TextStyle(
                                color: Color(0xFFE4E4E7),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (m.seenBy.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Container(
                                width: 3,
                                height: 3,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF71717A),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: m.seenBy.entries.take(3).map((e) {
                                  return Container(
                                    margin: const EdgeInsets.only(right: 3),
                                    width: 14,
                                    height: 14,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF3F3F46),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Center(
                                      child: Icon(Icons.person_rounded, size: 9, color: Colors.white),
                                    ),
                                  );
                                }).toList(),
                              ),
                              const SizedBox(width: 3),
                              Flexible(
                                child: Text(
                                  'Seen by ${m.seenBy.values.where((v) => v.isNotEmpty).toSet().join(', ')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFE4E4E7),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Reaction emojis bar
                      Container(
                        constraints: BoxConstraints(maxWidth: screenWidth - 32),
                        height: 52,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141416),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFF2E2E32), width: 1.2),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black87,
                              blurRadius: 24,
                              offset: Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: _quickEmojis.map((emoji) {
                            final isSelected = m.reactions[_s.uid] == emoji;
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () async {
                                await SoundService.instance.playTap();
                                Navigator.of(dialogContext).pop();
                                HapticFeedback.lightImpact();
                                _s.reactToMessage(m.id, emoji);
                              },
                              child: Container(
                                margin: const EdgeInsets.symmetric(horizontal: 1),
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? const Color(0xFF27272A)
                                      : Colors.transparent,
                                  shape: BoxShape.circle,
                                ),
                                child: Text(
                                  emoji,
                                  style: const TextStyle(fontSize: 20),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 6),
                      _messageActions(
                        dialogContext,
                        m,
                        menuWidth,
                        screenWidth,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// The quick action strip shown under the reaction bar in the long-press
  /// menu: Reply, Copy (text only) and Unsend (own messages only).
  Widget _messageActions(
    BuildContext dialogContext,
    RoomMessage m,
    double menuWidth,
    double screenWidth,
  ) {
    final actions = <Widget>[];

    actions.add(_actionChip(
      icon: Icons.reply_rounded,
      label: 'Reply',
      color: Colors.white,
      onTap: () async {
        await SoundService.instance.playTap();
        Navigator.of(dialogContext).pop();
        HapticFeedback.selectionClick();
        _startReply(m);
      },
    ));

    if (m.text.trim().isNotEmpty && !m.hasAttachment) {
      actions.add(_actionChip(
        icon: Icons.copy_rounded,
        label: 'Copy',
        color: Colors.white,
        onTap: () async {
          await SoundService.instance.playTap();
          await Clipboard.setData(ClipboardData(text: m.text));
          Navigator.of(dialogContext).pop();
          if (mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(
                content: Text('Copied to clipboard'),
                behavior: SnackBarBehavior.floating,
                duration: Duration(seconds: 1),
              ));
          }
        },
      ));
    }

    if (m.mine && !m.hasAttachment) {
      actions.add(_actionChip(
        icon: Icons.edit_rounded,
        label: 'Edit',
        color: Colors.white,
        onTap: () async {
          await SoundService.instance.playTap();
          Navigator.of(dialogContext).pop();
          _promptEdit(m);
        },
      ));
    }

    if (m.mine) {
      actions.add(_actionChip(
        icon: Icons.undo_rounded,
        label: 'Unsend',
        color: const Color(0xFFE4E4E7),
        onTap: () async {
          await SoundService.instance.playLeave();
          Navigator.of(dialogContext).pop();
          HapticFeedback.mediumImpact();
          _s.unsendMessage(m.id);
        },
      ));
    }

    return SizedBox(
      width: menuWidth,
      child: Wrap(
        alignment: m.mine ? WrapAlignment.end : WrapAlignment.start,
        spacing: 6,
        runSpacing: 6,
        children: actions,
      ),
    );
  }

  Widget _actionChip({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF141416),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFF2E2E32), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Colors.black87,
              blurRadius: 24,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Simple dialog to edit one of your own messages.
  Future<void> _promptEdit(RoomMessage m) async {
    final controller = TextEditingController(text: m.text);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: const Color(0xFF141416),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFF27272A)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Edit message',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                minLines: 1,
                maxLines: 5,
                style: const TextStyle(color: Colors.white, fontSize: 15),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: const Color(0xFF18181B),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFF27272A)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(dialogContext).pop(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1F),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () => Navigator.of(dialogContext)
                        .pop(controller.text.trim()),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Save',
                        style: TextStyle(
                            color: Colors.black,
                            fontSize: 13,
                            fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (result != null && result.isNotEmpty && result != m.text) {
      _s.editMessage(m.id, result);
    }
  }

  bool _showHeader(List<RoomMessage> list, int i) {
    final m = list[i];
    if (i == list.length - 1) return true;
    final older = list[i + 1];
    if (older.system) return true;
    if (older.uid != m.uid) return true;
    return m.time.difference(older.time).inMinutes >= 5;
  }

  bool _isAi(String uid, String name) =>
      uid == 'bit_ai' || name.toLowerCase() == 'bitai';

  Widget _avatar(String uid, String name) {
    return UserAvatar(
      uid: uid,
      name: name,
      size: 32,
      isAi: _isAi(uid, name),
      onTap: () {
        SoundService.instance.playTap();
        showUserProfile(context,
            uid: uid, name: name, isAi: _isAi(uid, name));
      },
    );
  }

  Widget _animated(RoomMessage m, Widget child) {
    if (DateTime.now().difference(m.time).inMilliseconds > 1200) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: c),
      ),
      child: child,
    );
  }

  void _openPhotoViewer(RoomMessage m) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _FullScreenPhotoViewer(message: m),
      ),
    );
  }

  Future<void> _downloadAttachment(RoomMessage m) async {
    final path = await _s.saveAttachmentToDevice(m);
    if (!mounted) return;
    if (path != null) {
      final name = path.split('/').last;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text('Saved: $name to device storage', style: const TextStyle(color: Colors.white, fontSize: 13))),
              ],
            ),
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFF18181B),
            duration: const Duration(seconds: 3),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFF27272A)),
            ),
          ),
        );
    }
  }

  // ── REACTION PILL BADGE ──────────────────────────────────────────────────

  Widget _reactionsBadge(RoomMessage m) {
    if (m.reactions.isEmpty) return const SizedBox.shrink();

    // Group users by emoji: { '❤️': ['uid1', 'uid2'], '🔥': ['uid3'] }
    final emojiGroups = <String, List<String>>{};
    for (final entry in m.reactions.entries) {
      if (entry.value.isNotEmpty) {
        emojiGroups.putIfAbsent(entry.value, () => []).add(entry.key);
      }
    }
    if (emojiGroups.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Wrap(
        spacing: 5,
        runSpacing: 4,
        alignment: m.mine ? WrapAlignment.end : WrapAlignment.start,
        children: emojiGroups.entries.map((group) {
          final emoji = group.key;
          final uids = group.value;
          final isMyReaction = uids.contains(_s.uid);

          return _TappableScale(
            onTap: () async {
              await SoundService.instance.playTap();
              HapticFeedback.lightImpact();
              _s.reactToMessage(m.id, emoji);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: isMyReaction ? const Color(0xFF27272A) : const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isMyReaction ? Colors.white54 : const Color(0xFF27272A),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 13)),
                  const SizedBox(width: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: uids.take(4).map((uid) {
                      final uName = _getUserName(uid, m);
                      return Tooltip(
                        message: uName,
                        child: Container(
                          margin: const EdgeInsets.only(left: 2),
                          child: UserAvatar(uid: uid, name: uName, size: 16),
                        ),
                      );
                    }).toList(),
                  ),
                  if (uids.length > 4) ...[
                    const SizedBox(width: 3),
                    Text(
                      '+${uids.length - 4}',
                      style: const TextStyle(
                        color: Color(0xFFA1A1AA),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  String _getUserName(String uid, RoomMessage m) {
    if (uid == _s.uid) return _s.userName;
    if (_s.members.containsKey(uid)) return _s.members[uid]!.name;
    if (m.seenBy.containsKey(uid)) return m.seenBy[uid]!;
    if (uid == m.uid) return m.sender;
    return 'User';
  }

  // ── BUBBLES ─────────────────────────────────────────────────────────────

  Widget _imageBubble(RoomMessage m) {
    final double bubbleWidth = math.min(MediaQuery.of(context).size.width * 0.72, 260.0);
    Widget imageContent;
    if (m.fileBytes != null) {
      imageContent = Image.memory(
        m.fileBytes!,
        fit: BoxFit.cover,
        width: bubbleWidth,
        height: 200,
      );
    } else if (m.localPath != null) {
      imageContent = FutureBuilder<Uint8List?>(
        future: _s.readAttachmentBytes(m),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _unavailableImage(bubbleWidth, m.mine);
          }
          final bytes = snapshot.data;
          if (bytes == null) {
            if (snapshot.connectionState == ConnectionState.done) {
              return _unavailableImage(bubbleWidth, m.mine);
            }
            return SizedBox(
              width: bubbleWidth,
              height: 180,
              child: const Center(child: CircularProgressIndicator()),
            );
          }
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            width: bubbleWidth,
            height: 200,
          );
        },
      );
    } else {
      imageContent = _unavailableImage(bubbleWidth, m.mine);
    }

    return GestureDetector(
      onTap: m.isTransferring ? null : () => _openPhotoViewer(m),
      child: Container(
        width: bubbleWidth,
        decoration: BoxDecoration(
          color: m.mine ? Colors.white : const Color(0xFF18181B),
          borderRadius: BorderRadius.circular(20),
          border: m.mine ? null : Border.all(color: const Color(0xFF27272A)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                imageContent,
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.photo_outlined,
                        size: 14,
                        color: m.mine ? const Color(0xFF71717A) : const Color(0xFFA1A1AA),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _formatBytes(m.fileSize ?? 0),
                        style: TextStyle(
                          color: m.mine ? const Color(0xFF09090B) : const Color(0xFFA1A1AA),
                          fontSize: 11,
                          fontWeight: m.mine ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                      const Spacer(),
                      if (!m.isTransferring)
                        GestureDetector(
                          onTap: () => _downloadAttachment(m),
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: m.mine ? Colors.black : const Color(0xFF222226),
                            ),
                            child: Icon(
                              Icons.download_rounded,
                              size: 16,
                              color: m.mine ? Colors.white : Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (m.isTransferring)
              Positioned.fill(
                child: Container(
                  color: Colors.black54,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: CircularProgressIndicator(
                          value: m.progress > 0 ? m.progress : null,
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        m.mine
                            ? 'Sending ${(m.progress * 100).toInt()}%'
                            : 'Receiving ${(m.progress * 100).toInt()}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _unavailableImage(double width, bool mine) {
    return Container(
      width: width,
      height: 180,
      color: mine ? const Color(0xFFF4F4F5) : const Color(0xFF1C1C1F),
      child: Center(
        child: Icon(
          Icons.image_outlined,
          size: 48,
          color: mine ? Colors.black38 : AppColors.muted,
        ),
      ),
    );
  }

  Widget _fileBubble(RoomMessage m) {
    final double bubbleWidth = math.min(MediaQuery.of(context).size.width * 0.72, 260.0);
    final ext = m.fileName?.split('.').last.toLowerCase() ?? '';
    IconData fileIcon = Icons.insert_drive_file_outlined;

    if (ext == 'pdf') {
      fileIcon = Icons.picture_as_pdf_outlined;
    } else if (ext == 'zip' || ext == 'rar' || ext == '7z') {
      fileIcon = Icons.folder_zip_outlined;
    } else if (ext == 'txt' || ext == 'doc' || ext == 'docx') {
      fileIcon = Icons.description_outlined;
    }

    return Container(
      width: bubbleWidth,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: m.mine ? Colors.white : const Color(0xFF18181B),
        borderRadius: BorderRadius.circular(20),
        border: m.mine ? null : Border.all(color: const Color(0xFF27272A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: m.mine ? const Color(0xFFF4F4F5) : const Color(0xFF222226),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  fileIcon,
                  color: m.mine ? Colors.black : Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m.fileName ?? 'File',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: m.mine ? const Color(0xFF09090B) : Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatBytes(m.fileSize ?? 0),
                      style: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (m.isTransferring) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: m.progress > 0 ? m.progress : null,
                minHeight: 4,
                backgroundColor: m.mine ? const Color(0xFFE4E4E7) : const Color(0xFF27272A),
                valueColor: AlwaysStoppedAnimation(m.mine ? Colors.black : Colors.white),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              m.mine
                  ? 'Sending ${(m.progress * 100).toInt()}%'
                  : 'Receiving ${(m.progress * 100).toInt()}%',
              style: TextStyle(
                color: m.mine ? const Color(0xFF71717A) : const Color(0xFF71717A),
                fontSize: 10,
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GestureDetector(
                  onTap: () => _downloadAttachment(m),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: m.mine ? Colors.black : const Color(0xFF222226),
                      borderRadius: BorderRadius.circular(999),
                      border: m.mine ? null : Border.all(color: const Color(0xFF27272A)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.download_rounded,
                          size: 14,
                          color: m.mine ? Colors.white : Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Save file',
                          style: TextStyle(
                            color: m.mine ? Colors.white : Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ── MESSAGE ITEM (SENDER RIGHT, OTHERS LEFT) ────────────────────────────

  Widget _message(List<RoomMessage> list, int i) {
    final m = list[i];

    if (m.system) {
      return _animated(
        m,
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFF141416),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: Text(
                m.text,
                style: const TextStyle(
                  color: Color(0xFFA1A1AA),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final header = _showHeader(list, i);

    final isBlocked = !m.mine && _s.isBlocked(m.uid, m.sender);

    // Build the inner message content
    Widget contentWidget;
    if (isBlocked) {
      contentWidget = _blockedMessageBubble(m);
    } else if (m.unsent) {
      contentWidget = _unsentBubble(m);
    } else if (m.isVoice) {
      contentWidget = _VoicePlayerBubble(message: m);
    } else if (m.isImage) {
      contentWidget = _imageBubble(m);
    } else if (m.hasAttachment) {
      contentWidget = _fileBubble(m);
    } else {
      final isMentioned = _s.checkIsMentioned(m.text);
      contentWidget = Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: m.mine ? Colors.white : const Color(0xFF18181B),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(m.mine ? 20 : 4),
            bottomRight: Radius.circular(m.mine ? 4 : 20),
          ),
          border: m.mine ? null : Border.all(color: const Color(0xFF27272A)),
        ),
        child: Column(
          crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isMentioned)
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF2E2E32),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('👋', style: TextStyle(fontSize: 10)),
                    SizedBox(width: 4),
                    Text(
                      'Mentioned you',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            _buildFormattedMessage(m.text, m.mine),
          ],
        ),
      );
    }

    // Outer layout: Sender on RIGHT, Others on LEFT
    return _animated(
      m,
      GestureDetector(
        // Swipe right-to-left (or left-to-right) to reply, like WhatsApp.
        onHorizontalDragEnd: (isBlocked || m.unsent || m.system)
            ? null
            : (details) {
                final v = details.primaryVelocity ?? 0;
                if (v.abs() > 300) {
                  HapticFeedback.selectionClick();
                  _startReply(m);
                }
              },
        child: Padding(
          padding: EdgeInsets.only(top: header ? 12 : 2),
          child: Row(
            mainAxisAlignment:
                m.mine ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
            if (!m.mine) ...[
              SizedBox(width: 32, child: header ? _avatar(m.uid, m.sender) : null),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Column(
                crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (header && !m.mine)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: (m.uid == 'bit_ai' ||
                              m.sender.toLowerCase() == 'bitai')
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'BitAi',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(width: 5),
                                _AiBadge(),
                              ],
                            )
                          : GestureDetector(
                              onTap: () {
                                SoundService.instance.playTap();
                                showUserProfile(context,
                                    uid: m.uid, name: m.sender);
                              },
                              child: Text(
                                m.sender,
                                style: const TextStyle(
                                  color: Color(0xFFD4D4D8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                    ),
                  if (m.hasReply && !isBlocked)
                    _quotedReply(m, isBlocked),
                  GestureDetector(
                    onLongPressStart: (isBlocked || m.unsent)
                        ? null
                        : (d) => _showReactionMenu(context, m, d.globalPosition),
                    onDoubleTap: (isBlocked || m.unsent)
                        ? null
                        : () async {
                            await SoundService.instance.playTap();
                            HapticFeedback.mediumImpact();
                            _s.reactToMessage(m.id, '❤️');
                          },
                    child: contentWidget,
                  ),
                  if (!isBlocked && m.hasAttachment && m.text.isNotEmpty && !m.isVoice) ...[
                    const SizedBox(height: 4),
                    Text(
                      m.text,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ],
                  if (!isBlocked) _reactionsBadge(m),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  /// Inline quoted-reply preview rendered above a bubble (WhatsApp-style).
  Widget _quotedReply(RoomMessage m, bool isBlocked) {
    final who = m.replyToIsMine ? 'You' : (m.replyToSender ?? 'User');
    final text = m.replyToText ?? '';
    return Container(
      constraints:
          BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: const Color(0xFF101012),
        borderRadius: BorderRadius.circular(12),
        border: const Border(
          left: BorderSide(color: Color(0xFFA1A1AA), width: 3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            who,
            style: const TextStyle(
              color: Color(0xFFE4E4E7),
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _blockedMessageBubble(RoomMessage m) {
    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
          bottomLeft: Radius.circular(4),
          bottomRight: Radius.circular(20),
        ),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block_rounded, size: 16, color: Color(0xFFA1A1AA)),
          SizedBox(width: 8),
          Flexible(
            child: Text(
              'Blocked user message cant be seen',
              style: TextStyle(
                color: Color(0xFFA1A1AA),
                fontSize: 13,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unsentBubble(RoomMessage m) {
    return Container(
      constraints:
          BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(20),
          topRight: const Radius.circular(20),
          bottomLeft: Radius.circular(m.mine ? 20 : 4),
          bottomRight: Radius.circular(m.mine ? 4 : 20),
        ),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.block_rounded, size: 14, color: Color(0xFF71717A)),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              m.mine ? 'You unsent a message' : '${m.sender} unsent a message',
              style: const TextStyle(
                color: Color(0xFF71717A),
                fontSize: 13,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── MARKDOWN FORMATTER (BOLD, ITALIC, CODE, MENTIONS) ───────────────────

  Widget _buildFormattedMessage(String text, bool isMine) {
    if (text.contains('```')) {
      return _buildMessageWithCodeBlocks(text, isMine);
    }
    return _buildRichTextParagraph(text, isMine);
  }

  Widget _buildMessageWithCodeBlocks(String text, bool isMine) {
    final parts = text.split('```');
    final widgets = <Widget>[];

    for (int i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (i % 2 == 0) {
        if (part.trim().isNotEmpty) {
          widgets.add(_buildRichTextParagraph(part, isMine));
        }
      } else {
        final lines = part.split('\n');
        String lang = '';
        String code = part;
        if (lines.isNotEmpty && lines.first.trim().isNotEmpty && !lines.first.contains(' ')) {
          lang = lines.first.trim();
          code = lines.sublist(1).join('\n');
        }
        widgets.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF141416),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (lang.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      lang.toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFF71717A),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                Text(
                  code.trim(),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    color: Color(0xFFE4E4E7),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  Widget _buildRichTextParagraph(String text, bool isMine) {
    final spans = _parseMarkdownSpans(text, isMine);
    return Text.rich(
      TextSpan(
        style: TextStyle(
          color: isMine ? const Color(0xFF09090B) : const Color(0xFFFAFAFA),
          fontSize: 14.5,
          height: 1.4,
        ),
        children: spans,
      ),
    );
  }

  List<InlineSpan> _parseMarkdownSpans(String text, bool isMine) {
    final spans = <InlineSpan>[];
    // Matches ***bold italic***, **bold**, __bold__, *italic*, _italic_, `code`, and @mention
    final pattern = RegExp(
      r'(\*\*\*([^*]+?)\*\*\*)'
      r'|(\*\*([^*]+?)\*\*)'
      r'|(__([^_]+?)__)'
      r'|(\*([^*]+?)\*)'
      r'|(_([^_]+?)_)'
      r'|(`([^`]+?)`)'
      r'|(@[a-zA-Z0-9_\u0080-\uFFFF]+)',
    );

    int lastIndex = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > lastIndex) {
        spans.add(TextSpan(text: text.substring(lastIndex, match.start)));
      }

      final matched = match.group(0)!;
      if (match.group(1) != null) {
        // ***bold italic***
        final content = match.group(2)!;
        spans.add(
          TextSpan(
            text: content,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontStyle: FontStyle.italic,
              color: isMine ? Colors.black : Colors.white,
            ),
          ),
        );
      } else if (match.group(3) != null) {
        // **bold text**
        final content = match.group(4)!;
        spans.add(
          TextSpan(
            text: content,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: isMine ? Colors.black : Colors.white,
            ),
          ),
        );
      } else if (match.group(5) != null) {
        // __bold text__
        final content = match.group(6)!;
        spans.add(
          TextSpan(
            text: content,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: isMine ? Colors.black : Colors.white,
            ),
          ),
        );
      } else if (match.group(7) != null) {
        // *italic text*
        final content = match.group(8)!;
        spans.add(
          TextSpan(
            text: content,
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: isMine ? Colors.black : Colors.white,
            ),
          ),
        );
      } else if (match.group(9) != null) {
        // _italic text_
        final content = match.group(10)!;
        spans.add(
          TextSpan(
            text: content,
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: isMine ? Colors.black : Colors.white,
            ),
          ),
        );
      } else if (match.group(11) != null) {
        // `inline code`
        final content = match.group(12)!;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: isMine ? const Color(0xFFE4E4E7) : const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                content,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  color: isMine ? Colors.black87 : const Color(0xFFE4E4E7),
                ),
              ),
            ),
          ),
        );
      } else if (matched.startsWith('@')) {
        // @mention
        final isMe = _s.checkIsMentioned(matched);
        spans.add(
          TextSpan(
            text: matched,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: isMine ? Colors.black : Colors.white,
              decoration: isMe ? TextDecoration.underline : null,
            ),
          ),
        );
      }
      lastIndex = match.end;
    }

    if (lastIndex < text.length) {
      spans.add(TextSpan(text: text.substring(lastIndex)));
    }

    return spans;
  }

  // ── BLUETOOTH DEVICES UI ────────────────────────────────────────────────

  Widget _deviceCard(BtcDevice device, {bool isPaired = false}) {
    final addr = device.address.toUpperCase();
    final isConnected = _s.isDeviceConnected(addr);
    final isConnecting = _s.isDeviceConnecting(addr);
    final isPairing = _s.isDevicePairing(addr);
    final paired = isPaired || device.bondState == BtcBondState.bonded;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isConnected ? Colors.white : const Color(0xFF27272A),
          width: isConnected ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: isConnected ? Colors.white : const Color(0xFF1C1C1F),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.phone_android_rounded,
              size: 20,
              color: isConnected ? Colors.black : Colors.white70,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        device.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1F),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        paired ? 'Paired' : 'Nearby',
                        style: TextStyle(
                          color: paired ? Colors.white : const Color(0xFF71717A),
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isConnected)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_rounded, color: Colors.black, size: 14),
                  SizedBox(width: 4),
                  Text(
                    'Online',
                    style: TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            )
          else if (isConnecting)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              ),
            )
          else if (isPairing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
              ),
            )
          else if (paired)
            GestureDetector(
              onTap: () => _s.connectDevice(addr),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Connect',
                  style: TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: () => _s.pairDevice(addr),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E22),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFF2E2E32)),
                    ),
                    child: const Text(
                      'Pair',
                      style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => _s.connectDevice(addr),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'Connect',
                      style: TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              '👋',
              style: TextStyle(fontSize: 56),
            ),
            const SizedBox(height: 16),
            const Text(
              'Start Your Chat',
              style: TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Send a message to people nearby.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF71717A),
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF141416),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _s.onlineCount > 0 ? Colors.white : const Color(0xFF71717A),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _s.onlineCount > 0
                        ? '${_s.onlineCount} nearby online'
                        : 'Searching nearby...',
                    style: const TextStyle(
                      color: Color(0xFFA1A1AA),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDevicesSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (sheetContext) {
        return ListenableBuilder(
          listenable: _s,
          builder: (context, _) {
            final discoveredList = _s.discoveredDevices.values.toList();
            final pairedList = _s.pairedDevices;

            return DraggableScrollableSheet(
              initialChildSize: 0.65,
              minChildSize: 0.4,
              maxChildSize: 0.9,
              expand: false,
              builder: (_, scrollController) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: ListView(
                    controller: scrollController,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFF2E2E32),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Bluetooth Devices',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Connect or pair directly with nearby phones',
                                  style: TextStyle(color: Color(0xFF71717A), fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          GestureDetector(
                            onTap: _s.isScanning ? null : () => _s.scanNow(),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1C1C1F),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: const Color(0xFF27272A)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.refresh_rounded,
                                    size: 14,
                                    color: _s.isScanning ? const Color(0xFF71717A) : Colors.white,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _s.isScanning ? 'Scanning...' : 'Scan',
                                    style: TextStyle(
                                      color: _s.isScanning ? const Color(0xFF71717A) : Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      GestureDetector(
                        onTap: () => _s.makeDiscoverable(),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF18181B),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFF27272A)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.visibility_outlined, color: Colors.white, size: 20),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Make phone discoverable (300s)',
                                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                                ),
                              ),
                              Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFF71717A), size: 12),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Paired Devices',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (pairedList.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'No paired Bluetooth devices found.',
                            style: TextStyle(color: Color(0xFF71717A), fontSize: 13),
                          ),
                        )
                      else
                        for (final d in pairedList)
                          _deviceCard(d, isPaired: true),
                      const SizedBox(height: 18),
                      const Text(
                        'Discovered Nearby',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (discoveredList.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            _s.isScanning ? 'Scanning for nearby Bluetooth devices...' : 'No other devices discovered yet.',
                            style: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                          ),
                        )
                      else
                        for (final d in discoveredList)
                          _deviceCard(d),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141416),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF27272A)),
                        ),
                        child: const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFF71717A)),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'If pairing in app fails, pair once in Android Settings -> Bluetooth, then return here and tap Connect.',
                                style: TextStyle(color: Color(0xFF71717A), fontSize: 12, height: 1.4),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showMembers() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101012),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final allMembers = _s.members.values.toList();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFF2E2E32),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                const Text(
                  'Room Members',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1C20),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFF2E2E34)),
                  ),
                  child: Text(
                    '${allMembers.length + 1} active',
                    style: const TextStyle(
                      color: Color(0xFFA1A1AA),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _s.connectionStatus,
              style: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Current user card
                    _memberCard(
                      uid: _s.uid,
                      name: _s.userName,
                      isSelf: true,
                      setModalState: setModalState,
                    ),
                    const SizedBox(height: 8),
                    // Connected peer members
                    for (final m in allMembers) ...[
                      _memberCard(
                        uid: m.uid,
                        name: m.name,
                        isSelf: false,
                        setModalState: setModalState,
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (allMembers.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            vertical: 24, horizontal: 16),
                        margin: const EdgeInsets.only(top: 8, bottom: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141416),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFF242428)),
                        ),
                        child: const Column(
                          children: [
                            Icon(Icons.wifi_tethering_rounded,
                                color: Color(0xFF71717A), size: 28),
                            SizedBox(height: 8),
                            Text(
                              'Waiting for others to connect...',
                              style: TextStyle(
                                  color: Color(0xFFA1A1AA), fontSize: 13),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Connect with people nearby',
                              style: TextStyle(
                                  color: Color(0xFF52525B), fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
          },
        );
      },
    );
  }

  Widget _memberCard({
    required String uid,
    required String name,
    required bool isSelf,
    required StateSetter setModalState,
  }) {
    final isBlocked = !isSelf && _s.isBlocked(uid, name);

    return GestureDetector(
      onTap: () {
        SoundService.instance.playTap();
        showUserProfile(context, uid: uid, name: name);
      },
      child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isBlocked ? const Color(0xFF3F3F46) : const Color(0xFF242428),
        ),
      ),
      child: Row(
        children: [
          _avatar(uid, name),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (isSelf) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF242428),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'You',
                          style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 10, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  isSelf
                      ? 'Local device'
                      : (isBlocked ? 'Blocked (Messages hidden)' : 'Connected'),
                  style: TextStyle(
                    color: isBlocked ? const Color(0xFFA1A1AA) : const Color(0xFF71717A),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (!isSelf) ...[
            // Mention Action Button (@)
            GestureDetector(
              onTap: () {
                Navigator.of(context).pop();
                final currentText = _input.text;
                final mentionTag = '@$name ';
                _input.text = '$currentText$mentionTag';
                _input.selection = TextSelection.collapsed(offset: _input.text.length);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF222226),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF2E2E34)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('@', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                    SizedBox(width: 3),
                    Text('Tag', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
            // Block / Unblock Toggle Button
            GestureDetector(
              onTap: () {
                HapticFeedback.heavyImpact();
                if (isBlocked) {
                  _s.unblockUser(uid, name);
                  setModalState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Unblocked $name'),
                      duration: const Duration(seconds: 2),
                      backgroundColor: const Color(0xFF242428),
                    ),
                  );
                } else {
                  _s.blockUser(uid, name);
                  setModalState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Blocked $name. Incoming messages will be hidden.'),
                      duration: const Duration(seconds: 2),
                      backgroundColor: const Color(0xFF242428),
                    ),
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isBlocked ? const Color(0xFF2E2E34) : const Color(0xFF232326),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isBlocked ? const Color(0xFF3F3F46) : const Color(0xFF3F3F46),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isBlocked ? Icons.lock_open_rounded : Icons.block_rounded,
                      size: 13,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isBlocked ? 'Unblock' : 'Block',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    ),
    );
  }

  void _showAttachmentPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2E2E32),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Send Attachment',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Works without internet',
                  style: TextStyle(color: Color(0xFF71717A), fontSize: 12),
                ),
                const SizedBox(height: 18),
                _attachmentOption(
                  icon: Icons.camera_alt_outlined,
                  title: 'Take Photo',
                  subtitle: 'Use camera and send immediately',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _pickAndSendImage(ImageSource.camera);
                  },
                ),
                const SizedBox(height: 10),
                _attachmentOption(
                  icon: Icons.photo_library_outlined,
                  title: 'Choose from Gallery',
                  subtitle: 'Select pictures from your phone',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _pickAndSendImage(ImageSource.gallery);
                  },
                ),
                const SizedBox(height: 10),
                _attachmentOption(
                  icon: Icons.folder_open_outlined,
                  title: 'Send File / Document',
                  subtitle: 'PDFs, docs, archives, etc.',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _pickAndSendFile();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _attachmentOption({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF18181B),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF27272A)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: Color(0xFF222226),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFF71717A), size: 14),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 70,
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      final caption = _input.text.trim();
      _input.clear();

      final fileName = picked.name.isNotEmpty
          ? picked.name
          : 'photo_${DateTime.now().millisecondsSinceEpoch}.jpg';

      await _s.sendAttachment(
        bytes: bytes,
        fileName: fileName,
        fileType: 'image',
        caption: caption.isNotEmpty ? caption : null,
        replyTo: _replyingTo,
      );
      if (mounted && _replyingTo != null) {
        setState(() => _replyingTo = null);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not attach photo: $e')),
      );
    }
  }

  Future<void> _pickAndSendFile() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return;

      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;

      final caption = _input.text.trim();
      _input.clear();

      final ext = file.extension?.toLowerCase() ?? '';
      final isImg = ext == 'jpg' || ext == 'png' || ext == 'jpeg' || ext == 'webp' || ext == 'gif';

      await _s.sendAttachment(
        bytes: bytes,
        fileName: file.name,
        fileType: isImg ? 'image' : 'file',
        caption: caption.isNotEmpty ? caption : null,
        replyTo: _replyingTo,
      );
      if (mounted && _replyingTo != null) {
        setState(() => _replyingTo = null);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not attach file: $e')),
      );
    }
  }

  Widget _circleButton(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: () async { await SoundService.instance.playTap(); onTap(); },
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF141416),
          border: Border.all(color: const Color(0xFF27272A)),
        ),
        child: Icon(icon, size: 18, color: Colors.white),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Row(
        children: [
          _circleButton(Icons.arrow_back_ios_new_rounded, _confirmLeave),
          const SizedBox(width: 12),
          _memberStack(),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_s.onlineCount} online',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF71717A),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          _circleButton(Icons.bluetooth_searching_rounded, _showDevicesSheet),
          const SizedBox(width: 8),
          _circleButton(Icons.people_outline_rounded, _showMembers),
          const SizedBox(width: 8),
          _circleButton(Icons.call_rounded, () async {
            await SoundService.instance.playCallStart();
            if (!mounted) return;
            await CallScreen.open(context);
          }),
        ],
      ),
    );
  }

  /// Overlapping stack of member avatars shown next to the channel name.
  Widget _memberStack() {
    const avatar = 36.0;
    const overlap = 24.0;
    final members = _s.members.values.toList();
    // Self first, then up to two others (three faces total).
    final stack = <Widget>[
      UserAvatar(uid: _s.uid, name: _s.userName, size: avatar),
      for (final m in members.take(2))
        UserAvatar(uid: m.uid, name: m.name, size: avatar),
    ];

    return SizedBox(
      width: avatar + (stack.length - 1) * overlap,
      height: avatar,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (int i = 0; i < stack.length; i++)
            Positioned(
              left: i * overlap,
              child: Container(
                width: avatar,
                height: avatar,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.bg, width: 2),
                ),
                child: ClipOval(child: stack[i]),
              ),
            ),
        ],
      ),
    );
  }

  // ── COMPOSER WITH INSTAGRAM-STYLE RECORDING HUD ────────────────────────

  Widget _composer() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_showMentionSuggestions && (_matchingMembers.isNotEmpty || _showAiSuggestion))
          _mentionSuggestionsOverlay(),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: _replyingTo == null
              ? const SizedBox(width: double.infinity)
              : _replyBar(_replyingTo!),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(14, 4, 14, math.max(12.0, MediaQuery.of(context).padding.bottom)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: _isRecording
                  ? (_recordCancelled ? const Color(0xFF1C1C1F) : const Color(0xFF141416))
                  : const Color(0xFF141416),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: _isRecording
                    ? (_recordCancelled ? const Color(0xFFA1A1AA) : Colors.white54)
                    : const Color(0xFF27272A),
                width: 1.2,
              ),
            ),
            child: _isRecording ? _recordingHud() : _normalInputRow(),
          ),
        ),
      ],
    );
  }

  Widget _replyBar(RoomMessage m) {
    final preview = _replyPreviewText(m);
    final who = m.mine ? 'You' : m.sender;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Replying to $who',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: _cancelReply,
            behavior: HitTestBehavior.opaque,
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.close_rounded, size: 18, color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }

  String _replyPreviewText(RoomMessage m) {
    if (m.unsent) return 'Message unsent';
    if (m.isImage) return m.text.trim().isEmpty ? '📷 Photo' : '📷 ${m.text.trim()}';
    if (m.isVoice) return '🎤 Voice message';
    if (m.hasAttachment) return '📎 ${m.fileName ?? 'File'}';
    return m.text.trim();
  }

  Widget _mentionSuggestionsOverlay() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(vertical: 8),
      constraints: const BoxConstraints(maxHeight: 240),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF27272A)),
        boxShadow: const [
          BoxShadow(
            color: Colors.black87,
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── FIELD 1: USERS ─────────────────────────────────────────────
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: Text(
                'USERS',
                style: TextStyle(
                  color: Color(0xFF71717A),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            if (_matchingMembers.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text(
                  'No users found',
                  style: TextStyle(color: Color(0xFF52525B), fontSize: 12),
                ),
              )
            else
              ..._matchingMembers.map((member) => InkWell(
                    onTap: () => _selectMention(member),
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        children: [
                          _avatar(member.uid, member.name),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              member.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E22),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: const Color(0xFF2E2E32)),
                            ),
                            child: Text(
                              '@${member.name}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )),

            // Divider between Users and AI
            if (_showAiSuggestion) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Divider(color: Color(0xFF222226), height: 1),
              ),

              // ── FIELD 2: AI (BELOW USERS) ──────────────────────────────────
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 6, 14, 4),
                child: Text(
                  'AI',
                  style: TextStyle(
                    color: Color(0xFF71717A),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              InkWell(
                onTap: _selectMentionAi,
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: const Color(0xFF222226),
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFF333338), width: 1.2),
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            'logo/ai.png',
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Text('🤖', style: TextStyle(fontSize: 16)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'BitAi',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(width: 6),
                                _AiBadge(),
                              ],
                            ),
                            Text(
                              'Offline Student Assistant',
                              style: TextStyle(
                                color: Color(0xFFA1A1AA),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E22),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFF2E2E32)),
                        ),
                        child: const Text(
                          '@BitAi',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _normalInputRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        GestureDetector(
          onTap: () async { await SoundService.instance.playTap(); _showAttachmentPicker(); },
          child: Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF222226),
            ),
            child: const Icon(
              Icons.add_rounded,
              size: 22,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: TextField(
            controller: _input,
            focusNode: _composerFocus,
            minLines: 1,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.3),
            decoration: InputDecoration(
              hintText: _hint,
              hintStyle: const TextStyle(color: Color(0xFF71717A)),
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _input,
          builder: (context, value, _) {
            final hasText = value.text.trim().isNotEmpty;
            if (hasText) {
              return GestureDetector(
                onTap: () async { await SoundService.instance.playTap(); _send(); },
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                  child: const Icon(
                    Icons.arrow_upward_rounded,
                    size: 20,
                    color: Colors.black,
                  ),
                ),
              );
            }
            return _micButtonWidget();
          },
        ),
      ],
    );
  }

  Widget _recordingHud() {
    final mins = (_recordSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_recordSeconds % 60).toString().padLeft(2, '0');

    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 12),
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$mins:$secs',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _recordCancelled ? Icons.delete_outline_rounded : Icons.chevron_left_rounded,
                  color: _recordCancelled ? const Color(0xFFE4E4E7) : const Color(0xFF71717A),
                  size: 18,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _recordCancelled ? 'Release to cancel' : 'Slide left to cancel',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _recordCancelled ? const Color(0xFFE4E4E7) : const Color(0xFF71717A),
                      fontSize: 12,
                      fontWeight: _recordCancelled ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          ),
          _micButtonWidget(),
        ],
      ),
    );
  }

  Widget _micButtonWidget() {
    return Listener(
      onPointerDown: _onMicPointerDown,
      onPointerMove: _onMicPointerMove,
      onPointerUp: _onMicPointerUp,
      onPointerCancel: _onMicPointerCancel,
      child: Transform.translate(
        offset: Offset(_dragOffset, 0),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _recordCancelled ? const Color(0xFFE4E4E7) : Colors.white,
          ),
          child: Icon(
            _recordCancelled ? Icons.delete_outline_rounded : Icons.mic_rounded,
            size: 20,
            color: Colors.black,
          ),
        ),
      ),
    );
  }

  Widget _mentionNotificationBanner() {
    final m = _mentionNotification ?? _lastMentionNotification;
    final isVisible = _mentionNotification != null;
    if (m == null) return const SizedBox.shrink();

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutBack,
      top: isVisible ? 68 : -140,
      left: 14,
      right: 14,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 250),
        opacity: isVisible ? 1.0 : 0.0,
        child: IgnorePointer(
          ignoring: !isVisible,
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white, width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.65),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: Text(
                        '@',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                m.sender,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            const Text(
                              'mentioned you',
                              style: TextStyle(
                                color: Color(0xFFA1A1AA),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          m.text.isNotEmpty ? m.text : (m.isVoice ? 'Sent a voice note' : 'Sent an attachment'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFE4E4E7),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      setState(() => _mentionNotification = null);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Color(0xFF27272A),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.close_rounded, color: Colors.white, size: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirmLeave();
      },
      child: ListenableBuilder(
        listenable: _s,
        builder: (context, _) {
          final list = _s.messages.reversed.toList();
          return Scaffold(
            body: SafeArea(
              child: Stack(
                children: [
                  Column(
                    children: [
                      _header(),
                      const Divider(height: 1, thickness: 1, color: Color(0xFF18181B)),
                      Expanded(
                        child: Column(
                          children: [
                            if (_s.error != null)
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 120),
                                child: Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF18181B),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: const Color(0xFF3F3F46)),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.info_outline_rounded, color: Colors.white, size: 18),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () async {
                                            if (_s.error!.contains('Settings') || _s.error!.contains('denied')) {
                                              await openAppSettings();
                                            } else {
                                              _s.join();
                                            }
                                          },
                                          child: SingleChildScrollView(
                                            child: Text(
                                              _s.error!,
                                              style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 12,
                                                height: 1.3,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      if (_s.error!.contains('Settings') || _s.error!.contains('denied'))
                                        GestureDetector(
                                          onTap: () => openAppSettings(),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: const Text('Settings', style: TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                                          ),
                                        ),
                                      GestureDetector(
                                        onTap: () => _s.clearError(),
                                        child: const Padding(
                                          padding: EdgeInsets.only(left: 8),
                                          child: Icon(Icons.close_rounded, color: Color(0xFF71717A), size: 18),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 300),
                                child: list.isEmpty
                                    ? _empty()
                                    : ListView.builder(
                                        key: const ValueKey('list'),
                                        reverse: true,
                                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                                        itemCount: list.length,
                                        itemBuilder: (_, i) => KeyedSubtree(
                                          key: ValueKey(list[i].id),
                                          child: _message(list, i),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      _buildTypingIndicator(),
                      _composer(),
                    ],
                  ),
                  _mentionNotificationBanner(),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTypingIndicator() {
    final isAi = _isAiGenerating || _s.isAiTyping;
    final typingPeers = _s.typingUsers.values.toSet().toList();

    if (!isAi && typingPeers.isEmpty) {
      return const SizedBox.shrink();
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isAi)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: const Color(0xFF222226),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFF333338), width: 1.2),
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'logo/ai.png',
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Center(
                            child: Text('🤖', style: TextStyle(fontSize: 13)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C22),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(16),
                          topRight: Radius.circular(16),
                          bottomRight: Radius.circular(16),
                          bottomLeft: Radius.circular(4),
                        ),
                        border: Border.all(color: const Color(0xFF2E2E38)),
                      ),
                      child: const InstagramBouncingDots(
                        color: Color(0xFFE4E4E7),
                        size: 6.0,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'BitAi is typing...',
                      style: TextStyle(
                        color: Color(0xFFA1A1AA),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            if (typingPeers.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _avatar('', typingPeers.first),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C1C22),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(16),
                        topRight: Radius.circular(16),
                        bottomRight: Radius.circular(16),
                        bottomLeft: Radius.circular(4),
                      ),
                      border: Border.all(color: const Color(0xFF2E2E38)),
                    ),
                    child: const InstagramBouncingDots(
                      color: Color(0xFFD4D4D8),
                      size: 6.0,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    typingPeers.length == 1
                        ? '${typingPeers.first} is typing...'
                        : '${typingPeers.take(2).join(" and ")} are typing...',
                    style: const TextStyle(
                      color: Color(0xFFA1A1AA),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

// ── IN-CHAT REPLAYABLE VOICE PLAYER BUBBLE ─────────────────────────────────

class _VoicePlayerBubble extends StatefulWidget {
  final RoomMessage message;

  const _VoicePlayerBubble({required this.message});

  @override
  State<_VoicePlayerBubble> createState() => _VoicePlayerBubbleState();
}

class _VoicePlayerBubbleState extends State<_VoicePlayerBubble> {
  final AudioPlayer _player = AudioPlayer();
  PlayerState _state = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  StreamSubscription? _posSub;
  StreamSubscription? _durSub;
  StreamSubscription? _stateSub;

  @override
  void initState() {
    super.initState();
    final durSec = widget.message.durationSeconds;
    if (durSec != null && durSec > 0) {
      _duration = Duration(seconds: durSec);
    }

    _posSub = _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });

    _durSub = _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });

    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) {
        setState(() {
          _state = s;
          if (s == PlayerState.completed) {
            _position = Duration.zero;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_state == PlayerState.playing) {
      await _player.pause();
    } else if (_state == PlayerState.paused) {
      await _player.resume();
    } else {
      final m = widget.message;
      try {
        final bytes = await RoomService.instance.readAttachmentBytes(m);
        if (bytes == null) {
          throw StateError('Voice attachment data is unavailable.');
        }
        await _player.play(BytesSource(bytes));
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not decrypt voice note: $error')),
          );
        }
      }
    }
  }

  String _format(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final isPlaying = _state == PlayerState.playing;
    final isTransferring = m.isTransferring;
    final progressRatio = _duration.inMilliseconds > 0
        ? (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final bubbleWidth = math.min(MediaQuery.of(context).size.width * 0.74, 260.0);

    return Container(
      width: bubbleWidth,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: m.mine ? Colors.white : const Color(0xFF18181B),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(20),
          topRight: const Radius.circular(20),
          bottomLeft: Radius.circular(m.mine ? 20 : 4),
          bottomRight: Radius.circular(m.mine ? 4 : 20),
        ),
        border: m.mine ? null : Border.all(color: const Color(0xFF27272A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: isTransferring ? null : _togglePlay,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: m.mine ? Colors.black : Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: isTransferring
                      ? Padding(
                          padding: const EdgeInsets.all(10),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: m.mine ? Colors.white : Colors.black,
                          ),
                        )
                      : Icon(
                          isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: m.mine ? Colors.white : Colors.black,
                          size: 24,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _WaveformWidget(
                      progress: progressRatio,
                      activeColor: m.mine ? Colors.black : Colors.white,
                      inactiveColor: m.mine ? const Color(0xFFE4E4E7) : const Color(0xFF3F3F46),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isTransferring
                              ? '${(m.progress * 100).toInt()}%'
                              : _format(_position),
                          style: TextStyle(
                            color: m.mine ? const Color(0xFF52525B) : const Color(0xFFA1A1AA),
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          _format(_duration),
                          style: TextStyle(
                            color: m.mine ? const Color(0xFF52525B) : const Color(0xFFA1A1AA),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${m.time.hour.toString().padLeft(2, '0')}:${m.time.minute.toString().padLeft(2, '0')}',
              style: TextStyle(
                color: m.mine ? const Color(0xFF71717A) : const Color(0xFF71717A),
                fontSize: 10,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveformWidget extends StatelessWidget {
  final double progress;
  final Color activeColor;
  final Color inactiveColor;

  const _WaveformWidget({
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
  });

  static const List<double> _heights = [
    6, 12, 18, 10, 16, 24, 14, 20, 8, 16, 22, 12, 18, 14, 20, 10, 16, 12, 18, 8
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 24,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: List.generate(_heights.length, (i) {
          final barProgress = i / _heights.length;
          final isActive = barProgress <= progress;
          return Container(
            width: 3,
            height: _heights[i],
            decoration: BoxDecoration(
              color: isActive ? activeColor : inactiveColor,
              borderRadius: BorderRadius.circular(999),
            ),
          );
        }),
      ),
    );
  }
}

// ── FULLSCREEN PHOTO VIEWER ────────────────────────────────────────────────

class _FullScreenPhotoViewer extends StatefulWidget {
  final RoomMessage message;

  const _FullScreenPhotoViewer({required this.message});

  @override
  State<_FullScreenPhotoViewer> createState() => _FullScreenPhotoViewerState();
}

class _FullScreenPhotoViewerState extends State<_FullScreenPhotoViewer> {
  bool _saving = false;

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _download() async {
    setState(() => _saving = true);
    final savedPath = await RoomService.instance.saveAttachmentToDevice(widget.message);
    setState(() => _saving = false);

    if (!mounted) return;
    if (savedPath != null) {
      final fileName = savedPath.split('/').last;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text('Saved: $fileName to device storage', style: const TextStyle(color: Colors.white, fontSize: 13))),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF18181B),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF27272A)),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    Widget imgWidget;
    if (m.fileBytes != null) {
      imgWidget = Image.memory(m.fileBytes!, fit: BoxFit.contain);
    } else if (m.localPath != null) {
      imgWidget = FutureBuilder<Uint8List?>(
        future: RoomService.instance.readAttachmentBytes(m),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text(
                'Could not decrypt image data',
                style: TextStyle(color: Color(0xFF71717A)),
              ),
            );
          }
          final bytes = snapshot.data;
          if (bytes == null) {
            if (snapshot.connectionState == ConnectionState.done) {
              return const Center(
                child: Text(
                  'Image data is not available',
                  style: TextStyle(color: Color(0xFF71717A)),
                ),
              );
            }
            return const Center(child: CircularProgressIndicator());
          }
          return Image.memory(bytes, fit: BoxFit.contain);
        },
      );
    } else {
      imgWidget = const Center(
        child: Text('Image data is not available', style: TextStyle(color: Color(0xFF71717A))),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              m.fileName ?? 'Photo',
              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
            ),
            Text(
              'From ${m.sender} • ${_formatBytes(m.fileSize ?? 0)}',
              style: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.download_rounded, color: Colors.white),
            tooltip: 'Save to Device',
            onPressed: _saving ? null : _download,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: Center(child: imgWidget),
              ),
            ),
            if (m.text.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                color: Colors.black87,
                child: Text(
                  m.text,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: PillButton(
                label: _saving ? 'Saving...' : 'Download to Device Storage',
                onTap: _saving ? () {} : _download,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── META AI / INSTAGRAM BADGE & TYPING ANIMATION ────────────────────────────

class _AiBadge extends StatelessWidget {
  const _AiBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0xFF27272A),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFF3F3F46), width: 0.8),
      ),
      child: const Text(
        'AI',
        style: TextStyle(
          color: Color(0xFFE4E4E7),
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class InstagramBouncingDots extends StatefulWidget {
  final Color color;
  final double size;

  const InstagramBouncingDots({
    super.key,
    this.color = const Color(0xFFA1A1AA),
    this.size = 6.0,
  });

  @override
  State<InstagramBouncingDots> createState() => _InstagramBouncingDotsState();
}

class _InstagramBouncingDotsState extends State<InstagramBouncingDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildDot(int index) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final double t = (_controller.value - (index * 0.2)) % 1.0;
        final double bounce = (t >= 0.0 && t <= 0.5)
            ? math.sin(t * math.pi * 2) * -5.0
            : 0.0;
        return Transform.translate(
          offset: Offset(0, bounce),
          child: Container(
            width: widget.size,
            height: widget.size,
            margin: const EdgeInsets.symmetric(horizontal: 2.2),
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: (t >= 0.0 && t <= 0.5) ? 1.0 : 0.4),
              shape: BoxShape.circle,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildDot(0),
        _buildDot(1),
        _buildDot(2),
      ],
    );
  }
}
/// A tiny press-scale wrapper that gives taps a springy, satisfying feel.
class _TappableScale extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const _TappableScale({required this.child, required this.onTap});

  @override
  State<_TappableScale> createState() => _TappableScaleState();
}

class _TappableScaleState extends State<_TappableScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) {
        setState(() => _down = false);
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
