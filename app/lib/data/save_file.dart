import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';

/// Downloads in a browser. On a phone it opens the system "save to" picker.
Future<void> saveFile(String name, String extension, Uint8List bytes) async {
  final type = extension == 'csv' ? MimeType.csv : MimeType.json;
  if (kIsWeb) {
    await FileSaver.instance.saveFile(name: name, bytes: bytes, fileExtension: extension, mimeType: type);
  } else {
    await FileSaver.instance.saveAs(name: name, bytes: bytes, fileExtension: extension, mimeType: type);
  }
}
