import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Last unsuccessful batch attempt per clip. Device-local, excluded from
/// analytics and corpus exports. No note means the previous outcome is unknown.
class RetryNotes {
  final File file;
  RetryNotes(this.file);
  static Future<RetryNotes> local() async => RetryNotes(File(
      '${(await getApplicationDocumentsDirectory()).path}/batch_notes.json'));
  Future<Map<String, String>> read() async {
    try {
      return Map<String, String>.from(jsonDecode(await file.readAsString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> set(String name, String? reason) async {
    final data = await read();
    if (reason == null) {
      if (data.remove(name) == null) return;
    } else {
      data[name] = reason;
    }
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  }
}
