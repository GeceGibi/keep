part of 'utils.dart';

/// Utility mixin for codec operations.
mixin KeepCodecUtils {
  static final Uint32List _crc32Table = _buildCrc32Table();

  static Uint32List _buildCrc32Table() {
    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var j = 0; j < 8; j++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[i] = c;
    }
    return table;
  }

  /// Computes the standard IEEE 802.3 CRC-32 checksum over [bytes]
  /// in the half-open range `[start, end)`.
  int crc32(Uint8List bytes, [int start = 0, int? end]) {
    final limit = end ?? bytes.length;
    var crc = 0xFFFFFFFF;
    for (var i = start; i < limit; i++) {
      crc = _crc32Table[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  /// Obfuscates bytes using a bitwise left rotation (ROL 1).
  ///
  /// Returns a freshly allocated [Uint8List]; the input buffer is not
  /// modified. Callers that need an in-place transform should copy the
  /// result back themselves.
  Uint8List shiftBytes(Uint8List bytes) {
    final out = Uint8List(bytes.length);
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      out[i] = ((b << 1) | (b >> 7)) & 0xFF;
    }
    return out;
  }

  /// Reverses the bitwise rotation obfuscation (ROR 1).
  ///
  /// Returns a freshly allocated [Uint8List]; the input buffer is not
  /// modified.
  Uint8List unShiftBytes(Uint8List bytes) {
    final out = Uint8List(bytes.length);
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      out[i] = ((b >> 1) | (b << 7)) & 0xFF;
    }
    return out;
  }

  /// Generates a non-reversible hash for a given [key] name using DJB2.
  /// Used for obfuscating filenames and internal map keys.
  String hash(String key) {
    final bytes = utf8.encode(key);

    var hash = 5381;
    for (final byte in bytes) {
      hash = ((hash << 5) + hash) + byte;
    }

    return hash.toUnsigned(64).toRadixString(36);
  }
}
