import 'dart:js_interop';
import 'package:web/web.dart' as web;

typedef SSECallback = void Function(String eventName, String data);

class ProjectEventStream {
  web.EventSource? _source;

  void connect(String url, SSECallback onEvent, void Function(bool connected) onStatus) {
    dispose();
    final es = web.EventSource(url);
    _source = es;

    es.addEventListener(
      'connected',
      ((web.MessageEvent e) {
        onStatus(true);
      }).toJS,
    );

    es.addEventListener(
      'activity',
      ((web.MessageEvent e) {
        onStatus(true);
        final raw = (e.data as JSString?)?.toDart ?? '';
        if (raw.isNotEmpty) {
          onEvent('activity', raw);
        }
      }).toJS,
    );

    es.onerror = ((web.Event e) {
      onStatus(false);
    }).toJS;
  }

  void dispose() {
    _source?.close();
    _source = null;
  }
}
