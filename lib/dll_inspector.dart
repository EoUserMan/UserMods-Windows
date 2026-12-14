import 'dart:typed_data';

class DllInspection {
  const DllInspection({
    required this.fileName,
    required this.fileSize,
    required this.machine,
    required this.machineLabel,
    required this.isManaged,
    required this.clrFlags,
    required this.isIlOnly,
    required this.isValidPe,
    this.error,
  });

  final String fileName;
  final int fileSize;
  final int machine;
  final String machineLabel;
  final bool isManaged;
  final int? clrFlags;
  final bool? isIlOnly;
  final bool isValidPe;
  final String? error;

  static DllInspection inspect(String name, Uint8List bytes) {
    int u16(int offset) => _read(bytes, offset, 2);
    int u32(int offset) => _read(bytes, offset, 4);

    if (bytes.length < 64 || u16(0) != 0x5A4D) {
      return _invalid(name, bytes.length, 'Assinatura MZ ausente: o arquivo não parece ser um executável PE/DLL válido.');
    }

    final peOffset = u32(0x3C);
    if (peOffset < 64 || peOffset + 24 > bytes.length ||
        u32(peOffset) != 0x00004550) {
      return _invalid(name, bytes.length, 'Cabeçalho PE inválido ou incompleto.');
    }

    final machine = u16(peOffset + 4);
    final optionalSize = u16(peOffset + 20);
    final optional = peOffset + 24;
    if (optional + optionalSize > bytes.length || optionalSize < 2) {
      return _invalid(name, bytes.length, 'Cabeçalho opcional PE truncado.');
    }

    final magic = u16(optional);
    final isPe32Plus = magic == 0x20B;
    if (magic != 0x10B && !isPe32Plus) {
      return _invalid(name, bytes.length, 'Formato PE opcional desconhecido.');
    }

    final directoryBase = optional + (isPe32Plus ? 112 : 96);
    final clrDirectory = directoryBase + 14 * 8;
    var clrRva = 0;
    if (clrDirectory + 8 <= optional + optionalSize &&
        clrDirectory + 8 <= bytes.length) {
      clrRva = u32(clrDirectory);
    }

    var managed = false;
    int? flags;
    if (clrRva != 0) {
      final sectionCount = u16(peOffset + 6);
      final sectionTable = optional + optionalSize;
      for (var i = 0; i < sectionCount; i++) {
        final section = sectionTable + i * 40;
        if (section + 40 > bytes.length) break;
        final virtualSize = u32(section + 8);
        final virtualAddress = u32(section + 12);
        final rawSize = u32(section + 16);
        final rawPointer = u32(section + 20);
        final span = virtualSize > rawSize ? virtualSize : rawSize;
        if (clrRva >= virtualAddress && clrRva < virtualAddress + span) {
          final clrOffset = rawPointer + (clrRva - virtualAddress);
          if (clrOffset + 20 <= bytes.length) {
            managed = true;
            flags = u32(clrOffset + 16);
          }
          break;
        }
      }
    }

    final label = switch (machine) {
      0x014C => 'x86 (32 bits)',
      0x8664 => 'x64 (64 bits)',
      0xAA64 => 'ARM64',
      0x01C4 => 'ARM (32 bits)',
      0x0200 => 'IA-64',
      0x0000 => 'Independente / desconhecida',
      _ => 'Desconhecida (0x${machine.toRadixString(16)})',
    };

    return DllInspection(
      fileName: name,
      fileSize: bytes.length,
      machine: machine,
      machineLabel: label,
      isManaged: managed,
      clrFlags: flags,
      isIlOnly: flags == null ? null : (flags & 1) != 0,
      isValidPe: true,
    );
  }

  static int _read(Uint8List bytes, int offset, int length) {
    if (offset < 0 || offset + length > bytes.length) return 0;
    final data = ByteData.sublistView(bytes, offset, offset + length);
    return length == 2 ? data.getUint16(0, Endian.little) : data.getUint32(0, Endian.little);
  }

  static DllInspection _invalid(String name, int size, String reason) =>
      DllInspection(
        fileName: name,
        fileSize: size,
        machine: 0,
        machineLabel: 'Inválida',
        isManaged: false,
        clrFlags: null,
        isIlOnly: null,
        isValidPe: false,
        error: reason,
      );
}
