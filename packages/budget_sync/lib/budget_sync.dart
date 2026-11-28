/// Encrypted Event sync through Google Drive's app data folder: one folder
/// per device, every file sealed with the Budget Key (ticket 12, ADR 0002).
library;

export 'src/drive.dart';
export 'src/drive_http.dart';
export 'src/envelope.dart';
export 'src/google_sign_in.dart';
export 'src/gzip_codec.dart';
export 'src/in_memory_drive.dart';
export 'src/mcp_folder.dart';
export 'src/merge.dart';
export 'src/pairing.dart';
export 'src/recovery_phrase.dart';
export 'src/segment.dart';
export 'src/sync_book.dart';
export 'src/sync_client.dart';
