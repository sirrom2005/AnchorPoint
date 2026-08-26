import 'dart:convert';
import 'package:cryptography/cryptography.dart';

/// Thrown when a payload cannot be authenticated with the derived session key.
class DecryptionFailure implements Exception {
  final String reason;
  const DecryptionFailure(this.reason);

  @override
  String toString() => 'DecryptionFailure: $reason';
}

/// Direct (one-to-one) mesh traffic is encrypted with AES-256-GCM under a key
/// derived from an X25519 exchange.
///
/// Both sides arrive at the same key because ECDH is symmetric: the sender
/// combines its private key with the recipient's public key (read from the
/// recipient's GATT identity characteristic), and the recipient combines its
/// private key with the sender's public key (carried on the packet).
///
/// Broadcasts (SOS / RESOURCE) are deliberately *not* encrypted: they are
/// one-to-many and every nearby device must be able to relay and read them.
class EncryptionService {
  static const int _nonceLength = 12;
  static const int _macLength = 16;

  static final List<int> _kdfSalt = utf8.encode('anchorpoint-mesh-hkdf-v1');
  static final List<int> _kdfInfo = utf8.encode('anchorpoint-direct-aes256gcm');

  final _cipher = AesGcm.with256bits();
  final _keyExchange = X25519();
  final _kdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  SimpleKeyPair? _keyPair;
  SimplePublicKey? _publicKey;

  /// Derived keys cached by the peer's public key, so a peer changing its
  /// display name or BLE address cannot invalidate an established session.
  final Map<String, SecretKey> _sessionKeys = {};

  Future<void> initialize() async {
    if (_keyPair != null) return;
    _keyPair = await _keyExchange.newKeyPair();
    _publicKey = await _keyPair!.extractPublicKey();
  }

  /// This device's X25519 public key, wire-encoded for transmission.
  Future<String> publicKeyBase64() async {
    await initialize();
    return base64Encode(_publicKey!.bytes);
  }

  /// Short human-comparable digest of our public key, for out-of-band
  /// verification. Keys are per-session, so this changes on relaunch.
  Future<String> fingerprint() async {
    await initialize();
    final digest = await Sha256().hash(_publicKey!.bytes);
    return digest.bytes
        .take(6)
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  Future<SecretKey> _sessionKey(String peerPublicKeyBase64) async {
    final cached = _sessionKeys[peerPublicKeyBase64];
    if (cached != null) return cached;

    await initialize();

    final SimplePublicKey peerKey;
    try {
      peerKey = SimplePublicKey(
        base64Decode(peerPublicKeyBase64),
        type: KeyPairType.x25519,
      );
    } catch (e) {
      throw DecryptionFailure('malformed peer public key');
    }

    final sharedSecret = await _keyExchange.sharedSecretKey(
      keyPair: _keyPair!,
      remotePublicKey: peerKey,
    );

    // The raw ECDH output is not uniformly distributed, so it must be run
    // through a KDF rather than used directly as an AES key.
    final derived = await _kdf.deriveKey(
      secretKey: sharedSecret,
      nonce: _kdfSalt,
      info: _kdfInfo,
    );

    _sessionKeys[peerPublicKeyBase64] = derived;
    return derived;
  }

  /// Returns base64(nonce || mac || ciphertext).
  Future<String> encryptFor(String peerPublicKeyBase64, String cleartext) async {
    final secretKey = await _sessionKey(peerPublicKeyBase64);
    final secretBox = await _cipher.encrypt(
      utf8.encode(cleartext),
      secretKey: secretKey,
    );

    return base64Encode([
      ...secretBox.nonce,
      ...secretBox.mac.bytes,
      ...secretBox.cipherText,
    ]);
  }

  Future<String> decryptFrom(String peerPublicKeyBase64, String payload) async {
    final secretKey = await _sessionKey(peerPublicKeyBase64);

    final List<int> combined;
    try {
      combined = base64Decode(payload);
    } catch (_) {
      throw const DecryptionFailure('payload is not valid base64');
    }

    if (combined.length < _nonceLength + _macLength) {
      throw const DecryptionFailure('payload too short to contain nonce and tag');
    }

    final secretBox = SecretBox(
      combined.sublist(_nonceLength + _macLength),
      nonce: combined.sublist(0, _nonceLength),
      mac: Mac(combined.sublist(_nonceLength, _nonceLength + _macLength)),
    );

    try {
      return utf8.decode(await _cipher.decrypt(secretBox, secretKey: secretKey));
    } catch (e) {
      throw const DecryptionFailure('authentication tag mismatch');
    }
  }

  void forgetSessions() => _sessionKeys.clear();
}
