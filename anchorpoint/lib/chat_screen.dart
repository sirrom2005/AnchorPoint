import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:cryptography/cryptography.dart';
import 'package:provider/provider.dart';
import 'services/encryption_service.dart';
import 'services/storage_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

class ChatScreen extends StatefulWidget {
  final String nodeId; // Display Name (Identity)
  final String remoteId; // Physical BLE ID (Address)
  const ChatScreen({super.key, required this.nodeId, required this.remoteId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final EncryptionService _encryptionService = sl<EncryptionService>();
  final StorageService _storageService = sl<StorageService>();
  final List<Map<String, dynamic>> _messages = [];
  final TextEditingController _controller = TextEditingController();
  StreamSubscription? _msgSubscription;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _initChat();
  }

  @override
  void dispose() {
    _msgSubscription?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _initChat() async {
    // Establish dynamic session for this peer
    final peerKeyPair = await X25519().newKeyPair();
    final peerPubKey = await peerKeyPair.extractPublicKey();
    await _encryptionService.establishSession(widget.nodeId, peerPubKey);

    final history = await _storageService.getChatHistory(widget.nodeId);
    if (mounted) {
      setState(() {
        _messages.addAll(history.map((m) => Map<String, dynamic>.from(m)));
      });
    }

    final meshService = Provider.of<MeshService>(context, listen: false);
    _msgSubscription = meshService.incomingMessages.listen((packet) async {
      debugPrint('ChatScreen: Received packet type ${packet.type} from ${packet.senderId}');
      
      if (packet.type == 'ACK') {
        final seq = int.tryParse(packet.payload);
        if (seq != null) {
          setState(() {
            final index = _messages.lastIndexWhere((m) => m['sender'] == 'ME' && m['sequence'] == seq);
            if (index != -1) _messages[index]['status'] = 'READ';
          });
          await _storageService.saveChatThread(widget.nodeId, _messages);
        }
        return;
      }

      // Check if message is for this conversation
      final senderName = packet.senderId.toLowerCase().trim();
      final currentPeer = widget.nodeId.toLowerCase().trim();

      if (senderName.contains(currentPeer) || currentPeer.contains(senderName)) {
        final cleartext = await _encryptionService.decryptMessage(packet.payload, nodeId: widget.nodeId);
        
        final msg = {
          'sender': 'THEM',
          'cleartext': cleartext,
          'time': DateFormat('h:mm a').format(DateTime.now()),
          'status': 'READ',
        };
        
        if (mounted) {
          setState(() => _messages.add(msg));
          await _storageService.saveChatMessage(widget.nodeId, msg);
        }
      }
    });
  }

  Future<void> _sendMessage() async {
    if (_controller.text.isEmpty || _isSending) return;
    
    final text = _controller.text;
    _controller.clear();
    setState(() => _isSending = true);

    final timeStr = DateFormat('h:mm a').format(DateTime.now());
    final seq = DateTime.now().millisecondsSinceEpoch % 10000;

    final msg = {
      'sender': 'ME',
      'cleartext': text,
      'time': timeStr,
      'status': 'SENDING',
      'sequence': seq,
    };
    
    setState(() => _messages.add(msg));
    await _storageService.saveChatMessage(widget.nodeId, msg);

    // Physical radio send
    final meshService = Provider.of<MeshService>(context, listen: false);
    final success = await meshService.sendChatMessage(widget.remoteId, widget.nodeId, text);

    if (mounted) {
      final index = _messages.lastIndexWhere((m) => m['sender'] == 'ME' && m['sequence'] == seq);
      if (index != -1) {
        setState(() {
          _messages[index]['status'] = success ? 'DELIVERED' : 'ERROR';
          _isSending = false;
        });
        await _storageService.saveChatThread(widget.nodeId, _messages);
      }
    }
  }

  void _clearChat() async {
    await _storageService.clearChatHistory(widget.nodeId);
    setState(() => _messages.clear());
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.nodeId, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const Text('MESH ENCRYPTED CHANNEL', style: TextStyle(fontSize: 9, color: Color(0xFF00E676))),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () => _showOptions(context),
            icon: const Icon(Icons.more_vert),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length,
              itemBuilder: (context, index) {
                final msg = _messages[index];
                final isMe = msg['sender'] == 'ME';
                return Align(
                  alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isMe ? const Color(0xFF00E676).withValues(alpha: 0.2) : const Color(0xFF121820),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isMe ? const Color(0xFF00E676).withValues(alpha: 0.5) : Colors.white10),
                    ),
                    child: Column(
                      crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        Text(msg['cleartext'] ?? '', style: const TextStyle(color: Colors.white, fontSize: 13)),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(msg['time'], style: const TextStyle(color: Colors.grey, fontSize: 9)),
                            if (isMe) ...[
                              const SizedBox(width: 4),
                              _buildStatusIcon(msg['status']),
                            ]
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            color: const Color(0xFF121820),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    enabled: !_isSending,
                    maxLength: 160,
                    style: const TextStyle(fontSize: 14),
                    decoration: InputDecoration(
                      hintText: _isSending ? 'Connecting...' : 'Type mesh message...',
                      hintStyle: const TextStyle(fontSize: 13),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      counterText: '', 
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  children: [
                    IconButton(
                      onPressed: _sendMessage,
                      icon: Icon(_isSending ? Icons.hourglass_empty : Icons.send, color: const Color(0xFF00E676)),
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
        ],
      ),
    );
  }

  void _showOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF121820),
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
            title: const Text('Clear Chat History'),
            onTap: _clearChat,
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildStatusIcon(String? status) {
    if (status == 'SENDING') return const Icon(Icons.access_time, size: 10, color: Colors.grey);
    if (status == 'DELIVERED') return const Icon(Icons.done, size: 10, color: Color(0xFF00E676));
    if (status == 'READ') return const Icon(Icons.done_all, size: 10, color: Color(0xFF00E676));
    if (status == 'ERROR') return const Icon(Icons.error_outline, size: 10, color: Colors.redAccent);
    return const Icon(Icons.done, size: 10, color: Colors.grey);
  }
}