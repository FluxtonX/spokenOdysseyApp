/// Speaks AI replies aloud on the phone (text-to-speech). The sound follows
/// the phone's audio route, so it is heard on the glasses when they are the
/// connected Bluetooth audio device.
abstract class GlassesAiSpeaker {
  /// Speaks [text]; completes when speaking finished or was stopped.
  Future<void> speak(String text);

  Future<void> stop();
}
