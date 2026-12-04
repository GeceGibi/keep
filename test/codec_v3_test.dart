import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/keep.dart';
import 'package:keep/src/codec/codec.dart';

class _MigrationKeep extends Keep {
  _MigrationKeep()
    : super(
        'MigrationKeep',
        encrypter: SimpleKeepEncrypter(
          secureKey: 'migration_test_key_32_chars!!!!',
        ),
      );

  final KeepKeyPlain<String> legacyV1 = Keep.kString('legacy_v1');
  final KeepKeyPlain<Map<String, dynamic>> legacyV2 = Keep.kMap('legacy_v2');
  final KeepKeyPlain<String> freshV3 = Keep.kString('fresh_v3');

  final KeepKeyPlain<String> extV1 = Keep.kString(
    'ext_v1',
    useExternal: true,
    removable: true,
  );
  final KeepKeyPlain<String> extV2 = Keep.kString('ext_v2', useExternal: true);
  final KeepKeyPlain<String> extV3 = Keep.kString('ext_v3', useExternal: true);
}

void main() {
  group('Codec V3 (unshifted + CRC-32)', () {
    test('CRC-32 matches standard IEEE 802.3 test vector', () {
      final bytes = Uint8List.fromList(utf8.encode('123456789'));
      expect(KeepCodec.current.crc32(bytes), 0xCBF43926);
    });

    test('KeepCodec.current is V3 and encodes unshifted with magic byte', () {
      expect(KeepCodec.current.version, 3);

      final encoded = KeepCodec.current.encode(
        storeName: 'store_abc',
        keyName: 'myKey',
        value: {'name': 'ali', 'age': 25},
        flags: KeepCodec.flagRemovable,
      )!;

      // Starts with magic 'K' (0x4B) and version 3, no shiftBytes applied.
      expect(encoded[0], KeepCodec.magicByte);
      expect(encoded[1], 3);
      expect(encoded[2], KeepCodec.flagRemovable);

      final decoded = KeepCodec.of(encoded).decode();
      expect(decoded, isNotNull);
      expect(decoded!.version, 3);
      expect(decoded.storeName, 'store_abc');
      expect(decoded.name, 'myKey');
      expect(decoded.flags, KeepCodec.flagRemovable);
      expect(decoded.value, {'name': 'ali', 'age': 25});
    });

    test('V3 handles all supported types including Uint8List', () {
      final binary = Uint8List.fromList([0, 1, 2, 127, 128, 255]);
      final testCases = <String, Object>{
        'int': 42,
        'double': 3.14,
        'string': 'hello türkçe 🚀',
        'bool': true,
        'bytes': binary,
        'list': [1, 2, 3],
        'map': {'a': 1, 'b': 'two'},
        'nested': {
          'user': {
            'name': 'ali',
            'tags': ['a', 'b'],
          },
        },
      };

      for (final entry in testCases.entries) {
        final encoded = KeepCodec.current.encode(
          storeName: 's_${entry.key}',
          keyName: entry.key,
          value: entry.value,
          flags: 0,
        )!;

        final decoded = KeepCodec.of(encoded).decode();
        expect(decoded, isNotNull, reason: 'Failed for ${entry.key}');
        expect(decoded!.version, 3);
        expect(decoded.value, entry.value, reason: 'Failed for ${entry.key}');
      }
    });

    test('V3 header parses from header-only slice without payload/CRC', () {
      final encoded = KeepCodec.current.encode(
        storeName: 'hashed_store',
        keyName: 'original_name',
        value: 'x' * 2048,
        flags: KeepCodec.flagRemovable | KeepCodec.flagSecure,
      )!;

      final headerOnly = Uint8List.sublistView(encoded, 0, 516);
      final header = KeepCodec.of(headerOnly).header();

      expect(header, isNotNull);
      expect(header!.version, 3);
      expect(header.storeName, 'hashed_store');
      expect(header.name, 'original_name');
      expect(header.isRemovable, isTrue);
      expect(header.isSecure, isTrue);
    });

    test('V3 CRC-32 detects single-bit corruption anywhere in the frame', () {
      final encoded = KeepCodec.current.encode(
        storeName: 'store_key',
        keyName: 'key_name',
        value: 'important_value',
        flags: 0,
      )!;

      // Flip a bit in flags, keyName, payload, and CRC trailer.
      final positions = <int>[
        2, // flags
        8, // storeName
        encoded.length - 6, // payload
        encoded.length - 1, // CRC trailer
      ];

      for (final pos in positions) {
        final corrupted = Uint8List.fromList(encoded);
        corrupted[pos] ^= 0x01;
        expect(
          KeepCodec.of(corrupted).decode(),
          isNull,
          reason: 'Bit flip at index $pos must be rejected by CRC-32.',
        );
      }

      // Truncated frame must also return null.
      final truncated = Uint8List.sublistView(encoded, 0, encoded.length - 2);
      expect(KeepCodec.of(truncated).decode(), isNull);
    });

    test(
      'Entry migration: V1 and V2 payloads auto-detect and upgrade to V3',
      () {
      final v1Bytes = KeepCodec.forVersion(1).encode(
        storeName: 's1',
        keyName: 'k1',
        value: {'v': 1},
        flags: 1,
      )!;
      final v2Bytes = KeepCodec.forVersion(2).encode(
        storeName: 's2',
        keyName: 'k2',
        value: {'v': 2},
        flags: 2,
      )!;

      final d1 = KeepCodec.of(v1Bytes).decode()!;
      final d2 = KeepCodec.of(v2Bytes).decode()!;
      expect(d1.version, 1);
      expect(d1.value, {'v': 1});
      expect(d2.version, 2);
      expect(d2.value, {'v': 2});

      final upgraded = KeepCodec.current.encode(
        storeName: d2.storeName,
        keyName: d2.name,
        value: d2.value,
        flags: d2.flags,
      )!;
      final d3 = KeepCodec.of(upgraded).decode()!;
      expect(d3.version, 3);
      expect(d3.value, {'v': 2});
      expect(d3.flags, 2);
    });

    test(
      'Full migration: legacy shifted main.keep & external files upgrade to '
      'unshifted KEEP v3',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('keep_v3_mig');
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });

        final keep = _MigrationKeep();
        await keep.init(path: tempDir.path);
        final rootPath = keep.root.path;
        await keep.dispose();

        // 1. Manually craft a legacy shifted main.keep containing V1 + V2 data.
        final v1Payload = KeepCodec.forVersion(1).encode(
          storeName: keep.legacyV1.storeName,
          keyName: keep.legacyV1.name,
          value: 'from_v1_internal',
          flags: 0,
        )!;
        final v2Payload = KeepCodec.forVersion(2).encode(
          storeName: keep.legacyV2.storeName,
          keyName: keep.legacyV2.name,
          value: {'migrated': true, 'count': 7},
          flags: 0,
        )!;

        final legacyMainBuffer = BytesBuilder();
        for (final p in [v1Payload, v2Payload]) {
          final len = p.length;
          legacyMainBuffer
            ..addByte((len >> 24) & 0xFF)
            ..addByte((len >> 16) & 0xFF)
            ..addByte((len >> 8) & 0xFF)
            ..addByte(len & 0xFF)
            ..add(p);
        }
        final legacyMainBytes = KeepCodec.current.shiftBytes(
          legacyMainBuffer.toBytes(),
        );
        await File('$rootPath/main.keep').writeAsBytes(
          legacyMainBytes,
          flush: true,
        );

        // 2. Manually write legacy shifted V1 & V2 external files.
        final extV1Bytes = KeepCodec.forVersion(1).encode(
          storeName: keep.extV1.storeName,
          keyName: keep.extV1.name,
          value: 'ext_from_v1',
          flags: KeepCodec.flagRemovable,
        )!;
        final extV2Bytes = KeepCodec.forVersion(2).encode(
          storeName: keep.extV2.storeName,
          keyName: keep.extV2.name,
          value: 'ext_from_v2',
          flags: 0,
        )!;
        await File('$rootPath/external/${keep.extV1.storeName}').writeAsBytes(
          extV1Bytes,
          flush: true,
        );
        await File('$rootPath/external/${keep.extV2.storeName}').writeAsBytes(
          extV2Bytes,
          flush: true,
        );

        // 3. Reopen with V3 Keep and verify all legacy data reads cleanly.
        final migrated = _MigrationKeep();
        await migrated.init(path: tempDir.path);

        expect(await migrated.legacyV1.read(), 'from_v1_internal');
        expect(await migrated.legacyV2.read(), {'migrated': true, 'count': 7});
        expect(await migrated.extV1.read(), 'ext_from_v1');
        expect(await migrated.extV2.read(), 'ext_from_v2');

        // 4. Write new V3 keys and verify main.keep upgrades to KEEP v3 magic.
        await migrated.freshV3.write('hello_v3');
        await migrated.extV3.write('ext_from_v3');

        final upgradedMain = await File('$rootPath/main.keep').readAsBytes();
        expect(upgradedMain.sublist(0, 5), [0x4B, 0x45, 0x45, 0x50, 3]);

        final extV3Disk = await File(
          '$rootPath/external/${migrated.extV3.storeName}',
        ).readAsBytes();
        expect(extV3Disk[0], KeepCodec.magicByte);
        expect(extV3Disk[1], 3);

        // 5. Verify removable cleanup still detects legacy V1 header flags.
        await migrated.clearRemovable();
        expect(await migrated.extV1.exists, isFalse);
        expect(await migrated.extV2.exists, isTrue);
        expect(await migrated.extV3.exists, isTrue);

        await migrated.dispose();

        // 6. Reopen from upgraded KEEP v3 container to confirm durability.
        final verified = _MigrationKeep();
        await verified.init(path: tempDir.path);
        expect(await verified.legacyV1.read(), 'from_v1_internal');
        expect(await verified.legacyV2.read(), {'migrated': true, 'count': 7});
        expect(await verified.freshV3.read(), 'hello_v3');
        expect(await verified.extV2.read(), 'ext_from_v2');
        expect(await verified.extV3.read(), 'ext_from_v3');
        await verified.dispose();
      },
    );
  });
}
