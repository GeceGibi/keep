part of 'codec.dart';

/// Version 3 codec instance.
final _keepCodecV3 = KeepCodecV3._();

/// Version 3 codec - unshifted StandardMessageCodec binary format with CRC-32.
///
/// **Binary Format:**
/// ```text
/// [Magic(1): 0x4B ('K')][Version(1): 3][Flags(1)][Type(1)]
/// [StoreNameLen(1)][NameLen(1)][StoreNameBytes(N)][NameBytes(M)]
/// [StandardMessageCodec(P)][CRC32(4)]
/// ```
///
/// **Changes from v2:**
/// - Removes `shiftBytes` bit-rotation obfuscation (zero extra copy/pass)
/// - Prefixes entries with a `0x4B` (`'K'`) magic byte so modern unshifted
///   versions (v3+) can never collide with legacy shifted v1/v2 payloads
/// - Appends a 4-byte IEEE 802.3 CRC-32 checksum for corruption detection
/// - Retains Flutter's `StandardMessageCodec` with zero new dependencies
class KeepCodecV3 extends KeepCodec {
  KeepCodecV3._();

  static const int _headerFixedSize = 6;
  static const int _crcSize = 4;
  static const int _minFrameSize = _headerFixedSize + _crcSize;

  final _standardCodec = const StandardMessageCodec();

  @override
  int get version => 3;

  @override
  KeepKeyValue? decode(Uint8List data) {
    if (data.length < _minFrameSize) return null;

    try {
      if (data[0] != KeepCodec.magicByte || data[1] != version) {
        return null;
      }

      final payloadEnd = data.length - _crcSize;
      final expectedCrc =
          ((data[payloadEnd] << 24) |
                  (data[payloadEnd + 1] << 16) |
                  (data[payloadEnd + 2] << 8) |
                  data[payloadEnd + 3]) &
              0xFFFFFFFF;
      final actualCrc = crc32(data, 0, payloadEnd);
      if (actualCrc != expectedCrc) {
        return null;
      }

      var offset = 2;
      final flags = data[offset++];
      final type = data[offset++];
      final storeNameLen = data[offset++];
      final nameLen = data[offset++];

      if (offset + storeNameLen + nameLen > payloadEnd) return null;

      final storeName = utf8.decode(
        Uint8List.sublistView(data, offset, offset + storeNameLen),
      );
      offset += storeNameLen;

      final originalKey = utf8.decode(
        Uint8List.sublistView(data, offset, offset + nameLen),
      );
      offset += nameLen;

      final byteData = ByteData.sublistView(data, offset, payloadEnd);
      final value = _standardCodec.decodeMessage(byteData);

      if (value == null) {
        return null;
      }

      return KeepKeyValue(
        value: value,
        flags: flags,
        name: originalKey,
        storeName: storeName,
        version: version,
        type: .fromByte(type),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Uint8List? encode({
    required String storeName,
    required String keyName,
    required Object? value,
    required int flags,
  }) {
    try {
      final valueByteData = _standardCodec.encodeMessage(value);
      final valBytes = valueByteData != null
          ? Uint8List.view(
              valueByteData.buffer,
              valueByteData.offsetInBytes,
              valueByteData.lengthInBytes,
            )
          : Uint8List(0);

      final keyNameBytes = utf8.encode(keyName);
      final storeNameBytes = utf8.encode(storeName);

      if (keyNameBytes.length > 255) {
        throw KeepException<dynamic>('Key name too long: $keyName');
      }

      if (storeNameBytes.length > 255) {
        throw KeepException<dynamic>('Store name too long: $storeName');
      }

      final type = KeepType.inferType(value);
      final bodyLen =
          _headerFixedSize +
          storeNameBytes.length +
          keyNameBytes.length +
          valBytes.length;
      final out = Uint8List(bodyLen + _crcSize);

      var offset = 0;
      out[offset++] = KeepCodec.magicByte;
      out[offset++] = version;
      out[offset++] = flags;
      out[offset++] = type.byte;
      out[offset++] = storeNameBytes.length;
      out[offset++] = keyNameBytes.length;

      out.setRange(offset, offset + storeNameBytes.length, storeNameBytes);
      offset += storeNameBytes.length;

      out.setRange(offset, offset + keyNameBytes.length, keyNameBytes);
      offset += keyNameBytes.length;

      out.setRange(offset, offset + valBytes.length, valBytes);

      final checksum = crc32(out, 0, bodyLen);
      out[bodyLen] = (checksum >> 24) & 0xFF;
      out[bodyLen + 1] = (checksum >> 16) & 0xFF;
      out[bodyLen + 2] = (checksum >> 8) & 0xFF;
      out[bodyLen + 3] = checksum & 0xFF;

      return out;
    } catch (error, stackTrace) {
      if (error is KeepException<dynamic>) rethrow;
      throw KeepException<dynamic>(
        'Failed to encode payload',
        stackTrace: stackTrace,
        error: error,
      );
    }
  }

  @override
  KeepKeyHeader? header(Uint8List data) {
    if (data.length < _headerFixedSize) return null;

    try {
      if (data[0] != KeepCodec.magicByte || data[1] != version) {
        return null;
      }

      var offset = 2;
      final flags = data[offset++];
      final typeByte = data[offset++];
      final storeNameLen = data[offset++];
      final nameLen = data[offset++];

      if (offset + storeNameLen + nameLen > data.length) {
        return null;
      }

      final storeName = utf8.decode(
        Uint8List.sublistView(data, offset, offset + storeNameLen),
      );
      offset += storeNameLen;

      final name = utf8.decode(
        Uint8List.sublistView(data, offset, offset + nameLen),
      );

      return KeepKeyHeader(
        type: .fromByte(typeByte),
        storeName: storeName,
        version: version,
        flags: flags,
        name: name,
      );
    } catch (_) {
      return null;
    }
  }
}
