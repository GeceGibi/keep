part of 'codec.dart';

/// Wrapper that automatically selects the correct codec version from bytes.
///
/// This class reads the version byte from the payload and selects the
/// appropriate [KeepCodec] implementation for decoding.
///
/// Example:
/// ```dart
/// final codec = KeepCodec.of(bytes);
/// final entry = codec.decode();
/// ```
class KeepCodecOf with KeepCodecUtils {
  /// Creates a codec wrapper by detecting the format and version from [bytes].
  ///
  /// Modern formats (v3+) start with [KeepCodec.magicByte] and are kept
  /// unshifted with zero copy. Legacy formats (v1/v2) are unshifted once and
  /// cached for subsequent operations.
  KeepCodecOf(Uint8List bytes) {
    if (bytes.isEmpty) {
      _data = Uint8List(0);
      codec = KeepCodec.current;
    } else if (bytes.length >= 2 && bytes[0] == KeepCodec.magicByte) {
      _data = bytes;
      codec = KeepCodec.forVersion(bytes[1]);
    } else {
      _data = unShiftBytes(bytes);
      codec = KeepCodec.forVersion(_data[0]);
    }
  }

  /// The decoded-ready payload bytes (unshifted for legacy v1/v2, raw for v3+).
  late final Uint8List _data;

  /// The selected codec instance for this payload.
  late final KeepCodec codec;

  /// Decodes the payload using the selected codec.
  KeepKeyValue? decode() => codec.decode(_data);

  /// Encodes a single entry to the selected codec's version format.
  Uint8List? encode({
    required String storeName,
    required String keyName,
    required Object? value,
    required int flags,
  }) => codec.encode(
    storeName: storeName,
    keyName: keyName,
    value: value,
    flags: flags,
  );

  /// Parses header metadata without full decoding.
  KeepKeyHeader? header() => codec.header(_data);
}
