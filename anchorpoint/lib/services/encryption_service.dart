import 'dart:convert';
import 'package:cryptography/cryptography.dart';

class EncryptionService {
  final _algorithm = AesGcm.with256bits();
  
  // In a real P2P mesh, this would be derived via X25519 handshake
  // Using a fixed "handshake" key for simulation
  static const String _mockSharedSecret = 'anchorpoint-p2p-mesh-secure-key-256';

  Future<SecretKey> _getSecretKey() async {
    final bytes = utf8.encode(_mockSharedSecret.padRight(32).substring(0, 32));
    return SecretKey(bytes);
  }

  Future<String> encryptMessage(String cleartext) async {
    final secretKey = await _getSecretKey();
    final cleartextBytes = utf8.encode(cleartext);
    
    final secretBox = await _algorithm.encrypt(
      cleartextBytes,
      secretKey: secretKey,
    );
    
    // Combine nonce + mac + ciphertext for transmission
    final combined = [
      ...secretBox.nonce,
      ...secretBox.mac.bytes,
      ...secretBox.cipherText,
    ];
    
    return base64Encode(combined);
  }

  Future<String> decryptMessage(String ciphertextBase64) async {
    try {
      final secretKey = await _getSecretKey();
      final combined = base64Decode(ciphertextBase64);
      
      // Nonce is 12 bytes for AesGcm, MAC is 16 bytes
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
      return '[DECRYPTION ERROR: KEY MISMATCH OR TAMPERED]';
    }
  }

  String getFingerprint() {
    // Mock fingerprint for security dashboard
    return 'SHA-256: 8A:F2:C4:99...E2:B1';
  }
}