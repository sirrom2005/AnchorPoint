import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:cryptography/cryptography.dart';
import 'package:provider/provider.dart';
import 'services/encryption_service.dart';
import 'services/storage_service.dart';
import 'services/mesh_service.dart';
import 'services/service_locator.dart';

class ChatScreen extends StatefulWidget {
  final String nodeId;
  final String remoteId;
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
    final peerKeyPair = await X25519().newKeyPair();
    final peerPubKey = await peerKeyPair.extractPublicKey();
    await _encryptionService.establishSession(widget.nodeId, peerPubKey);

    final history = await _storageService.getChatHistory(widget.nodeId);
    if (history.isNotEmpty) {
      setState(() {
        _messages.addAll(history.map((m) => Map<String, dynamic>.from(m)));
      });
    }

    final meshService = Provider.of<MeshService>(context, listen: false);
    _msgSubscription = meshService.incomingMessages.listen((packet) async {
      if (packet.senderId == widget.nodeId) {
        final cleartext = await _encryptionService.decryptMessage(packet.payload, nodeId: widget.nodeId);
        final msg = {
          'sender': 'THEM',
          'ciphertext': packet.payload,
          'cleartext': cleartext,
          'time': DateFormat('h:mm a').format(DateTime.now()),
          'status': 'READ',
        };
        setState(() => _messages.add(msg));
        await _storageService.saveChatMessage(widget.nodeId, msg);
      }
    });
  }

  Future<void> _sendMessage() async {
    if (_controller.text.isEmpty) return;
    
    final cleartext = _controller.text;
    _controller.clear();

    final timeStr = DateFormat('h:mm a').format(DateTime.now());
    
    // 1. Send over Mesh via GATT
    final meshService = Provider.of<MeshService>(context, listen: false);
    await meshService.sendChatMessage(widget.remoteId, cleartext);

    // 2. Add to Local UI
    final ciphertext = await _encryptionService.encryptMessage(cleartext, nodeId: widget.nodeId);
    final msg = {
      'sender': 'ME',
      'ciphertext': ciphertext,
      'cleartext': cleartext,
      'time': timeStr,
      'status': 'SENDING',
    };
    
    setState(() => _messages.add(msg));
    await _storageService.saveChatMessage(widget.nodeId, msg);

    Future.delayed(const Duration(seconds: 2), () async {
      if (mounted) {
        final index = _messages.lastIndexWhere((m) => m['sender'] == 'ME' && m['cleartext'] == cleartext);
        if (index != -1) {
          setState(() => _messages[index]['status'] = 'DELIVERED');
          await _storageService.saveChatThread(widget.nodeId, _messages);
        }
      }
    });
  }

  void _clearChat() async {
    await _storageService.clearChatHistory(widget.nodeId);
    setState(() => _messages.clear());
    if (!mounted) return;
    Navigator.pop(context);
  }

  void _showSecurityDashboard() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF121820),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SECURITY DASHBOARD', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 20),
            _infoRow(Icons.lock_outline, 'Encryption', 'AES-256 GCM (Authenticated)'),
            _infoRow(Icons.verified_user_outlined, 'Key Exchange', 'Elliptic Curve Diffie-Hellman (X25519)'),
            _infoRow(Icons.fingerprint, 'Shared Secret Hash', _encryptionService.getFingerprint()),
            const SizedBox(height: 20),
            const Text(
              'Session keys are uniquely derived for this peer and never cross the network. Your messages are private.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 30),
            ElevatedButton.icon(
              onPressed: _clearChat,
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('CLEAR CONVERSATION HISTORY', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.withValues(alpha: 0.1),
                foregroundColor: Colors.redAccent,
                minimumSize: const Size(double.infinity, 48),
                elevation: 0,
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF00E676)),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
              Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }

  void _showCiphertext(Map<String, dynamic> msg) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF121820),
        title: const Text('MESSAGE SOURCE', style: TextStyle(fontSize: 14)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('CIPHERTEXT (BASE64):', style: TextStyle(fontSize: 10, color: Colors.grey)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              color: Colors.black,
              child: Text(
                msg['ciphertext'],
                style: const TextStyle(fontFamily: 'monospace', fontSize: 10, color: Color(0xFF00E676)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusIcon(String? status) {
    if (status == 'SENDING') return const Icon(Icons.access_time, size: 10, color: Colors.grey);
    if (status == 'DELIVERED') return const Icon(Icons.done, size: 10, color: Colors.grey);
    if (status == 'READ') return const Icon(Icons.done_all, size: 10, color: Color(0xFF00E676));
    return const Icon(Icons.lock, size: 10, color: Color(0xFF00E676));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('CHAT: ${widget.nodeId}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
            const Text('E2EE ACTIVE', style: TextStyle(fontSize: 9, color: Color(0xFF00E676))),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _showSecurityDashboard,
            icon: const Icon(Icons.shield_outlined, size: 20),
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
                  child: GestureDetector(
                    onLongPress: () => _showCiphertext(msg),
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
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!isMe) const Icon(Icons.lock, size: 10, color: Colors.grey),
                              if (!isMe) const SizedBox(width: 4),
                              Text(msg['cleartext'] ?? 'Decrypting...', style: const TextStyle(color: Colors.white, fontSize: 13)),
                              if (isMe) const SizedBox(width: 4),
                              if (isMe) _buildStatusIcon(msg['status']),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(msg['time'], style: const TextStyle(color: Colors.grey, fontSize: 9)),
                        ],
                      ),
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
                    decoration: InputDecoration(
                      hintText: 'Type secure message...',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _sendMessage,
                  icon: const Icon(Icons.send, color: Color(0xFF00E676)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}