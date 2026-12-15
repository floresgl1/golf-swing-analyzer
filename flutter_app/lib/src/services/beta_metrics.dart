import 'dart:async';
import 'dart:io';

enum BetaEvent { started, failed, completed, firstReport, returnDay }

/// Only a closed set of counters can leave the phone. Never pass an
/// error message, path, participant ID or measurement to this interface.
class BetaMetrics {
  BetaMetrics(this._send);
  static final instance = BetaMetrics(_post);
  final Future<void> Function(BetaEvent) _send;
  File? _consent;
  String _stage = '';
  bool get enabled => _stage.isNotEmpty;
  bool get available => _consent != null;

  Future<void> load(File file) async {
    try {
      final saved = await file.exists() ? await file.readAsString() : '';
      _stage = saved;
      _consent = file;
    } catch (_) {
      _stage = '';
      _consent = null;
    }
  }

  Future<void> setEnabled(bool value) async {
    final file = _consent!;
    if (value) {
      await file.writeAsString('on', flush: true);
      _stage = 'on';
    } else {
      _stage = '';
      if (await file.exists()) await file.delete();
    }
  }

  void count(BetaEvent event, {DateTime? today}) {
    if (!enabled) return;
    unawaited(_safeSend(event));
    if (event != BetaEvent.completed || _stage == 'returned') return;
    final day = (today ?? DateTime.now()).toIso8601String().split('T').first;
    if (_stage == day) return;
    final first = _stage == 'on';
    _stage = first ? day : 'returned';
    try {
      // Synchronize this tiny local marker before another report or opt-out.
      _consent!.writeAsStringSync(_stage);
      unawaited(_safeSend(first ? BetaEvent.firstReport : BetaEvent.returnDay));
    } catch (_) {
      // Reporting must never interrupt analysis.
    }
  }

  Future<void> _safeSend(BetaEvent event) async {
    try {
      await _send(event);
    } catch (_) {
      // No offline queue or retries.
    }
  }

  static Future<void> _post(BetaEvent event) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.postUrl(
        Uri.https('golf-swing-beta.floresgl1-apps.workers.dev', '/beta-event'),
      );
      request.headers.contentType = ContentType.text;
      request.contentLength = event.name.length;
      request.write(event.name);
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>().timeout(const Duration(seconds: 3));
    } finally {
      client.close(force: true);
    }
  }
}
