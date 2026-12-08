typedef SSECallback = void Function(String eventName, String data);

class ProjectEventStream {
  void connect(String url, SSECallback onEvent, void Function(bool connected) onStatus) {
    onStatus(false);
  }

  void dispose() {}
}
