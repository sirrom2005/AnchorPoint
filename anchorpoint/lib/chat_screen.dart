import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'mesh_node.dart';
import 'services/mesh_engine.dart';
import 'services/storage_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

class ChatScreen extends StatefulWidget {
  final MeshNode node;
  const ChatScreen({super.key, required this.node});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final StorageService _storageService = sl<StorageService>();
  final MeshService _meshService = sl<MeshService>();
  final List<Map<String, dynamic>> _messages = [];
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  StreamSubscription<MeshPacket>? _msgSubscription;
  bool _isSending = false;
  String? _seenStableId;

  /// Set once we have actually exchanged an encrypted packet with this peer, so
  /// the header reflects reality instead of always claiming to be secure.
  bool _channelEncrypted = false;

  /// Threads are keyed on the peer's stable mesh id where known, falling back
  /// to its transport address. Never on the display name, which can change.
  MeshNode get _peer => _meshService.resolvePeer(widget.node);

  String get _threadId => _peer.stableId ?? _peer.remoteId;

  @override
  void initState() {
    super.initState();
    _loadHistory();
    _meshService.addListener(_onMeshChanged);
    _msgSubscription = _meshService.incomingMessages.listen(_onPacket);
  }

  @override
  void dispose() {
    _meshService.removeListener(_onMeshChanged);
    _msgSubscription?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onMeshChanged() {
    final live = _meshService.resolvePeer(widget.node);
    if (live.stableId == _seenStableId) return;
    _seenStableId = live.stableId;
    if (mounted) setState(() {});
  }

  Future<void> _loadHistory() async {
    final ids = <String>{_peer.remoteId};
    final stable = _peer.stableId;
    if (stable != null && stable.isNotEmpty) ids.add(stable);

    final seen = <String>{};
    final merged = <Map<String, dynamic>>[];
    for (final id in ids) {
      for (final message in await _storageService.getChatHistory(id)) {
        final key = (message['packetId'] ??
                '${message['sentAt']}|${message['cleartext']}|${message['sender']}')
            .toString();
        if (seen.add(key)) merged.add(message);
      }
    }
    merged.sort((a, b) {
      final aAt = DateTime.tryParse(a['sentAt'] as String? ?? '') ?? DateTime(0);
      final bAt = DateTime.tryParse(b['sentAt'] as String? ?? '') ?? DateTime(0);
      return aAt.compareTo(bAt);
    });

    if (!mounted) return;
    setState(() => _messages.addAll(merged));
    _scrollToBottom();
  }

  Future<void> _onPacket(MeshPacket packet) async {
    // Bind on the peer's stable identity. The old substring match on display
    // names leaked messages between similarly named peers.
    if (!packetBelongsToPeer(packet, _peer)) return;

    if (packet.type == 'ACK') {
      final seq = int.tryParse(packet.payload);
      if (seq == null) return;
      await _markDelivered(seq, 'READ');
      return;
    }

    if (packet.type != 'CHAT') return;
    if (_messages.any((m) => m['packetId'] == packet.id)) return;

    final message = {
      'sender': 'THEM',
      'cleartext': packet.readable
          ? packet.payload
          : 'Message could not be decrypted.',
      'readable': packet.readable,
      'sentAt': DateTime.now().toIso8601String(),
      'status': 'READ',
      'packetId': packet.id,
    };

    if (!mounted) return;
    setState(() {
      _messages.add(message);
      if (packet.encrypted && packet.readable) _channelEncrypted = true;
    });
    _scrollToBottom();
    await _storageService.saveChatMessage(_threadId, message);
  }

  Future<void> _markDelivered(int sequence, String status) async {
    final index = _messages.lastIndexWhere(
      (m) => m['sender'] == 'ME' && m['sequence'] == sequence,
    );
    if (index == -1) return;

    if (!mounted) return;
    setState(() => _messages[index]['status'] = status);
    await _storageService.saveChatThread(_threadId, _messages);
  }

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _isSending) return;

    _controller.clear();
    final sequence = DateTime.now().millisecondsSinceEpoch % 100000;

    final message = {
      'sender': 'ME',
      'cleartext': text,
      'readable': true,
      'sentAt': DateTime.now().toIso8601String(),
      'status': 'SENDING',
      'sequence': sequence,
    };

    setState(() {
      _isSending = true;
      _messages.add(message);
    });
    _scrollToBottom();
    await _storageService.saveChatMessage(_threadId, message);

    final outcome = await _meshService.sendChatMessage(
      _peer.remoteId,
      text,
      sequence: sequence,
    );

    if (!mounted) return;
    final index = _messages.lastIndexWhere(
      (m) => m['sender'] == 'ME' && m['sequence'] == sequence,
    );
    setState(() {
      _isSending = false;
      if (index != -1) {
        _messages[index]['status'] = outcome.delivered ? 'DELIVERED' : 'ERROR';
      }
      if (outcome.encrypted) _channelEncrypted = true;
    });
    await _storageService.saveChatThread(_threadId, _messages);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  /// Dismisses the keyboard *before* presenting the sheet.
  ///
  /// `showModalBottomSheet` lays out against the current view insets, so
  /// opening it while the message field still had focus made the sheet appear
  /// above the keyboard and then drop as the keyboard collapsed — on an iPad
  /// Air that reads as the options sliding up and down under your finger.
  Future<void> _showOptions() async {
    final hadFocus = FocusScope.of(context).hasFocus;
    FocusScope.of(context).unfocus();

    if (hadFocus) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF121820),
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Clear Chat History'),
              onTap: () {
                Navigator.pop(sheetContext);
                _confirmClearChat();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF121820),
        title: const Text('Clear chat history?'),
        content: Text(
          'This permanently deletes your message history with ${_peer.id} on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('CLEAR', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await _storageService.clearChatHistory(_threadId);
    if (!mounted) return;
    setState(() => _messages.clear());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_peer.id,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text(
              _channelEncrypted
                  ? 'ENCRYPTED (X25519 + AES-256-GCM)'
                  : 'SECURING CHANNEL — SEND TO EXCHANGE KEYS',
              style: TextStyle(
                fontSize: 9,
                color: _channelEncrypted ? const Color(0xFF00E676) : Colors.orangeAccent,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _showOptions,
            icon: const Icon(Icons.more_vert),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? const Center(
                    child: Text('No messages yet.',
                        style: TextStyle(color: Colors.grey, fontSize: 13)),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) => _buildBubble(_messages[index]),
                  ),
          ),
          _buildComposer(),
        ],
      ),
    );
  }

  Widget _buildBubble(Map<String, dynamic> message) {
    final isMe = message['sender'] == 'ME';
    final readable = message['readable'] != false;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        decoration: BoxDecoration(
          color: isMe
              ? const Color(0xFF00E676).withValues(alpha: 0.2)
              : const Color(0xFF121820),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isMe
                ? const Color(0xFF00E676).withValues(alpha: 0.5)
                : Colors.white10,
          ),
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(
              message['cleartext'] as String? ?? '',
              style: TextStyle(
                color: readable ? Colors.white : Colors.orangeAccent,
                fontSize: 13,
                fontStyle: readable ? FontStyle.normal : FontStyle.italic,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatTime(message),
                  style: const TextStyle(color: Colors.grey, fontSize: 9),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  _buildStatusIcon(message['status'] as String?),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Handles both the current ISO timestamp and the pre-formatted `time` string
  /// written by older builds.
  String _formatTime(Map<String, dynamic> message) {
    final iso = message['sentAt'] as String?;
    if (iso != null) {
      final parsed = DateTime.tryParse(iso);
      if (parsed != null) return DateFormat('h:mm a').format(parsed);
    }
    return message['time'] as String? ?? '';
  }

  Widget _buildComposer() {
    return Container(
      padding: const EdgeInsets.all(16),
      color: const Color(0xFF121820),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                enabled: !_isSending,
                maxLength: 160,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendMessage(),
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: _isSending ? 'Connecting...' : 'Type mesh message...',
                  hintStyle: const TextStyle(fontSize: 13),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Column(
              children: [
                IconButton(
                  onPressed: _isSending ? null : _sendMessage,
                  icon: Icon(
                    _isSending ? Icons.hourglass_empty : Icons.send,
                    color: const Color(0xFF00E676),
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _controller,
                  builder: (context, value, child) {
                    final count = value.text.length;
                    return Text(
                      '$count/160',
                      style: TextStyle(
                        fontSize: 8,
                        color: count > 140 ? Colors.orangeAccent : Colors.grey,
                        fontWeight: FontWeight.bold,
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusIcon(String? status) {
    switch (status) {
      case 'SENDING':
        return const Icon(Icons.access_time, size: 10, color: Colors.grey);
      case 'DELIVERED':
        return const Icon(Icons.done, size: 10, color: Color(0xFF00E676));
      case 'READ':
        return const Icon(Icons.done_all, size: 10, color: Color(0xFF00E676));
      case 'ERROR':
        return const Icon(Icons.error_outline, size: 10, color: Colors.redAccent);
      default:
        return const Icon(Icons.done, size: 10, color: Colors.grey);
    }
  }
}
