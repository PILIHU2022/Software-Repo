import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Database files contained in an official Recurring Expense Tracker `.rexp` backup.
///
/// `wal`/`shm` are decoded for compatibility and validation only; restore writes
/// the main database and ignores sidecars so it can never mix an old WAL with a
/// newly imported main file.
class BackupPayload {
  const BackupPayload({required this.main, this.wal, this.shm});

  final Uint8List main;
  final Uint8List? wal;
  final Uint8List? shm;
}

/// Encodes and decodes the ZIP container used by the Kotlin app.
///
/// Kotlin `DatabaseBackupRestore` writes the SQLite main database and, when
/// present, its `-wal`/`-shm` sidecars into a ZIP whose entry names are exactly
/// the database file names. This codec accepts that format and also accepts a
/// bare SQLite file for convenience. Our own exports contain only the
/// checkpointed main database.
class BackupCodec {
  BackupCodec._();

  static const databaseName = 'recurring-expenses';
  static const walName = 'recurring-expenses-wal';
  static const shmName = 'recurring-expenses-shm';

  static Uint8List encode({
    required Uint8List main,
    Uint8List? wal,
    Uint8List? shm,
  }) {
    final archive = Archive();
    archive.addFile(ArchiveFile(databaseName, main.length, main));
    if (wal != null && wal.isNotEmpty) {
      archive.addFile(ArchiveFile(walName, wal.length, wal));
    }
    if (shm != null && shm.isNotEmpty) {
      archive.addFile(ArchiveFile(shmName, shm.length, shm));
    }
    return ZipEncoder().encodeBytes(archive);
  }

  static BackupPayload decode(List<int> bytes) {
    if (bytes.isEmpty) {
      throw const FormatException('The backup file is empty');
    }
    final input = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (isZip(input)) {
      return _decodeZip(input);
    }
    if (isSqlite(input)) {
      return BackupPayload(main: input);
    }
    throw const FormatException('Not a Recurring Expense Tracker backup or SQLite database');
  }

  static bool isZip(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07) &&
        (bytes[3] == 0x04 || bytes[3] == 0x06 || bytes[3] == 0x08);
  }

  static bool isSqlite(Uint8List bytes) {
    if (bytes.length < 16) return false;
    const magic = 'SQLite format 3\u0000';
    final head = latin1.decode(bytes.sublist(0, 16), allowInvalid: true);
    return head == magic;
  }

  static BackupPayload _decodeZip(Uint8List bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (error) {
      throw FormatException('The backup ZIP is corrupt: $error');
    }

    Uint8List? main;
    Uint8List? wal;
    Uint8List? shm;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/');
      if (normalized.startsWith('/') || normalized.split('/').contains('..')) {
        throw const FormatException('The backup contains an unsafe path');
      }
      final basename = normalized.split('/').last;
      if (basename != databaseName && basename != walName && basename != shmName) {
        continue;
      }
      final content = _contentOf(entry);
      if (basename == databaseName) main = content;
      if (basename == walName) wal = content;
      if (basename == shmName) shm = content;
    }
    if (main == null || main.isEmpty || !isSqlite(main)) {
      throw const FormatException('The backup does not contain a valid $databaseName database');
    }
    return BackupPayload(main: main, wal: wal, shm: shm);
  }

  static Uint8List _contentOf(ArchiveFile entry) {
    // archive 4.x changed `content` from raw bytes to a lazy FileContent
    // object; readBytes() is the stable accessor that decompresses in memory.
    final content = entry.readBytes();
    if (content == null) {
      throw FormatException('Unsupported entry content in ${entry.name} (size ${entry.size})');
    }
    return content;
  }
}
