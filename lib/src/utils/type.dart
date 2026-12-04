part of 'utils.dart';

/// Represents the type of a stored value in binary format.
enum KeepType {
  /// Null type.
  tNull(0),

  /// Integer type.
  tInt(1),

  /// Double type.
  tDouble(2),

  /// Boolean type.
  tBool(3),

  /// String type.
  tString(4),

  /// List type.
  tList(5),

  /// Map type.
  tMap(6),

  /// Bytes type.
  tBytes(7)
  ;

  const KeepType(this.byte);

  /// The byte value used in binary encoding.
  final int byte;

  /// Infers the [KeepType] from a dynamic value.
  static KeepType inferType(Object? value) {
    return switch (value) {
      int() => .tInt,
      double() => .tDouble,
      bool() => .tBool,
      String() => .tString,
      Uint8List() => .tBytes,
      List() => .tList,
      Map() => .tMap,
      _ => .tNull,
    };
  }

  /// Returns the [KeepType] for the given [byte], or [tNull] if not found.
  static KeepType fromByte(int byte) {
    for (final type in values) {
      if (type.byte == byte) return type;
    }

    return tNull;
  }
}
