import 'dart:io';

/// Windows SAPI orqali o'zbekcha/matnli javoblarni ovozda o'qish xizmati.
class VoiceService {
  VoiceService._();

  static Process? _current;

  static Future<void> stop() async {
    try {
      _current?.kill();
    } catch (_) {}
    _current = null;
  }

  static Future<void> speak(String text) async {
    final clean = text.trim();
    if (clean.isEmpty || !Platform.isWindows) return;
    await stop();
    final safe = clean.replaceAll("'", "''").replaceAll('\r', ' ').replaceAll('\n', ' ');
    final script = "Add-Type -AssemblyName System.Speech; "
        "\$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; "
        "\$s.Rate = 0; "
        "\$s.Speak('$safe');";
    try {
      _current = await Process.start(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        runInShell: false,
      );
    } catch (_) {
      _current = null;
    }
  }
}
