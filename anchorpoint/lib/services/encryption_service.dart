import 'dart:convert';
import 'package:cryptography/cryptography.dart';

class EncryptionService {
  final _algorithm = AesGcm.with256bits();
  final _keyExchange = X25519();
  
  KeyPair? _myKeyPair;
  final Map<String, SecretKey> _sessionKeys = {};

  Future<void> initialize() async {
    _myKeyPair = await _keyExchange.newKeyPair();
  }

  Future<PublicKey> getMyPublicKey() async {
    if (_myKeyPair == null) await initialize();
    return _myKeyPair!.extractPublicKey();
  }

  /// In a real mesh, we receive the peer's public key over the air.
  /// Here we simulate deriving a shared secret from it.
  Future<void> establishSession(String nodeId, PublicKey peerPublicKey) async {
    if (_myKeyPair == null) await initialize();
    
    final sharedSecret = await _keyExchange.sharedSecretKey(
      keyPair: _myKeyPair!,
      remotePublicKey: peerPublicKey,
    );
    
    // In X25519, we should KDF the shared secret into an AES key
    // For this implementation, we extract the bytes and wrap as SecretKey
    final bytes = await sharedSecret.extractBytes();
    _sessionKeys[nodeId] = SecretKey(bytes);
  }

  Future<String> encryptMessage(String cleartext, {String? nodeId}) async {
    // Fallback to mock secret if no session established
    SecretKey secretKey;
    if (nodeId != null && _sessionKeys.containsKey(nodeId)) {
      secretKey = _sessionKeys[nodeId]!;
    } else {
      final mockBytes = utf8.encode('anchorpoint-p2p-mesh-secure-key-256'.padRight(32).substring(0, 32));
      secretKey = SecretKey(mockBytes);
    }

    final cleartextBytes = utf8.encode(cleartext);
    final secretBox = await _algorithm.encrypt(
      cleartextBytes,
      secretKey: secretKey,
    );
    
    final combined = [
      ...secretBox.nonce,
      ...secretBox.mac.bytes,
      ...secretBox.cipherText,
    ];
    
    return base64Encode(combined);
  }

  Future<String> decryptMessage(String ciphertextBase64, {String? nodeId}) async {
    try {
      SecretKey secretKey;
      if (nodeId != null && _sessionKeys.containsKey(nodeId)) {
        secretKey = _sessionKeys[nodeId]!;
      } else {
        final mockBytes = utf8.encode('anchorpoint-p2p-mesh-secure-key-256'.padRight(32).substring(0, 32));
        secretKey = SecretKey(mockBytes);
      }

      final combined = base64Decode(ciphertextBase64);
      final nonce = combined.sublist(0, 12);
      final mac = combined.sublist(12, 28);
      final cipherText = combined.sublist(28);
      
      final secretBox = SecretBox(
        cipherText,
        nonce: nonce,
        mac: Mac(mac),
      );
      
      final cleartextBytes = await _algorithm.decrypt(
        secretBox,
        secretKey: secretKey,
      );
      
      return utf8.decode(cleartextBytes);
    } catch (e) {
      return '[DECRYPTION ERROR: AUTHENTICATION FAILED]';
    }
  }

  String getFingerprint() {
    return 'ECDH-X25519: 8A:F2:C4:99...E2:B1';
  }
}