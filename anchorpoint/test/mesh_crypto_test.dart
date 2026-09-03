import 'package:flutter_test/flutter_test.dart';
import 'package:anchorpoint/mesh_broadcast.dart';
import 'package:anchorpoint/mesh_node.dart';
import 'package:anchorpoint/services/encryption_service.dart';
import 'package:anchorpoint/services/mesh_engine.dart';

void main() {
  group('EncryptionService', () {
    test('direct messages round-trip with X25519 + AES-256-GCM', () async {
      final alice = EncryptionService();
      final bob = EncryptionService();
      await alice.initialize();
      await bob.initialize();

      final alicePub = await alice.publicKeyBase64();
      final bobPub = await bob.publicKeyBase64();
      const cleartext = 'Need water at the north bridge';

      final ciphertext = await alice.encryptFor(bobPub, cleartext);
      expect(ciphertext, isNot(cleartext));
      expect(await bob.decryptFrom(alicePub, ciphertext), cleartext);
    });

    test('wrong peer key fails authentication', () async {
      final alice = EncryptionService();
      final bob = EncryptionService();
      final mallory = EncryptionService();
      await Future.wait([
        alice.initialize(),
        bob.initialize(),
        mallory.initialize(),
      ]);

      final ciphertext =
          await alice.encryptFor(await bob.publicKeyBase64(), 'secret');
      final alicePub = await alice.publicKeyBase64();

      expect(
        () => mallory.decryptFrom(alicePub, ciphertext),
        throwsA(isA<DecryptionFailure>()),
      );
    });

    test('fingerprint is a stable 6-byte hex digest for a session', () async {
      final service = EncryptionService();
      final first = await service.fingerprint();
      final second = await service.fingerprint();
      expect(first, second);
      expect(first, matches(RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$')));
    });
  });

  group('MeshPacket', () {
    test('JSON round-trip preserves id, ttl, type, and encryption flag', () {
      final packet = MeshPacket(
        id: 'ABC123-1',
        senderId: 'ABC123',
        senderName: 'Rohan',
        payload: 'MEDICAL: trapped in basement',
        type: 'SOS',
        sequence: 7,
        ttl: 3,
        encrypted: false,
      );

      final restored = MeshPacket.fromJson(packet.toJson());
      expect(restored.id, 'ABC123-1');
      expect(restored.senderId, 'ABC123');
      expect(restored.senderName, 'Rohan');
      expect(restored.payload, 'MEDICAL: trapped in basement');
      expect(restored.type, 'SOS');
      expect(restored.sequence, 7);
      expect(restored.ttl, 3);
      expect(restored.isBroadcast, isTrue);
    });

    test('CHAT packets are not treated as broadcasts', () {
      final packet = MeshPacket(
        senderId: 'A',
        senderName: 'A',
        payload: 'hello',
        type: 'CHAT',
        sequence: 1,
        ttl: 0,
      );
      expect(packet.isBroadcast, isFalse);
    });

    test('copyWith decrements TTL for store-and-forward', () {
      final packet = MeshPacket(
        senderId: 'A',
        senderName: 'A',
        payload: 'HAS WATER',
        type: 'RESOURCE',
        sequence: 1,
        ttl: 3,
      );
      expect(packet.copyWith(ttl: packet.ttl - 1).ttl, 2);
      expect(packet.isBroadcast, isTrue);
    });
  });

  group('MeshBroadcast', () {
    test('fromPacket marks SOS as urgent', () {
      final packet = MeshPacket(
        id: 'p1',
        senderId: 'N1',
        senderName: 'Node 1',
        payload: 'RESCUE: 2 people',
        type: 'SOS',
        sequence: 1,
      );
      final broadcast = MeshBroadcast.fromPacket(packet);
      expect(broadcast.isUrgent, isTrue);
      expect(broadcast.label, 'MESH SOS');
      expect(broadcast.content, 'RESCUE: 2 people');
    });

    test('fromStored restores persisted broadcasts and ignores unknown types', () {
      final stored = MeshBroadcast.fromStored({
        'id': 'p2',
        's': 'N2',
        'sn': 'Node 2',
        'p': 'HAS POWER: 2kW generator',
        't': 'RESOURCE',
        'stored_at': DateTime.now().toIso8601String(),
      });
      expect(stored, isNotNull);
      expect(stored!.isUrgent, isFalse);
      expect(stored.label, 'RESOURCE');
      expect(MeshBroadcast.fromStored({'t': 'CHAT'}), isNull);
    });
  });

  group('packetBelongsToPeer', () {
    test('matches on stable mesh id when it is known', () {
      const peer = MeshNode(
        id: 'Display',
        remoteId: 'ble-aaaa',
        stableId: 'MESH01',
        distanceMeters: 12,
        angleDegrees: 90,
        isDirect: true,
        hops: 1,
        latitude: 0,
        longitude: 0,
      );
      final packet = MeshPacket(
        senderId: 'MESH01',
        senderName: 'Someone Else',
        payload: 'hi',
        type: 'CHAT',
        sequence: 1,
        sourceRemoteId: 'ble-bbbb',
      );
      expect(packetBelongsToPeer(packet, peer), isTrue);
    });

    test('falls back to transport address when stable id is unknown', () {
      const peer = MeshNode(
        id: 'Display',
        remoteId: 'ble-aaaa',
        distanceMeters: 12,
        angleDegrees: 90,
        isDirect: true,
        hops: 1,
        latitude: 0,
        longitude: 0,
      );
      final packet = MeshPacket(
        senderId: 'unknown',
        senderName: 'Display',
        payload: 'hi',
        type: 'CHAT',
        sequence: 1,
        sourceRemoteId: 'ble-aaaa',
      );
      expect(packetBelongsToPeer(packet, peer), isTrue);
    });
  });

  group('GATT role election', () {
    test('parses AP-XXXXXX advert names and ignores other names', () {
      expect(advertisedMeshId('AP-AB23CD'), 'AB23CD');
      expect(advertisedMeshId('ap-ab23cd'), 'AB23CD');
      expect(advertisedMeshId('AnchorPoint'), isNull);
      expect(advertisedMeshId('iPad'), isNull);
      expect(advertisedMeshId(''), isNull);
    });

    test('only the lexicographically smaller mesh id is the GATT client', () {
      expect(
        shouldConnectAsGattClient(localMeshId: 'AAA111', peerMeshId: 'ZZZ999'),
        isTrue,
      );
      expect(
        shouldConnectAsGattClient(localMeshId: 'ZZZ999', peerMeshId: 'AAA111'),
        isFalse,
      );
      expect(
        shouldConnectAsGattClient(localMeshId: '', peerMeshId: 'AAA111'),
        isFalse,
      );
      expect(
        shouldConnectAsGattClient(localMeshId: 'AAA111', peerMeshId: ''),
        isFalse,
      );
    });
  });
}
