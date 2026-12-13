import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../models.dart';
import '../services/auth_service.dart';
import '../services/session_service.dart';

class VoiceLoginScreen extends StatefulWidget {
  const VoiceLoginScreen({super.key, required this.onSuccess});
  final ValueChanged<AppUser> onSuccess;
  @override
  State<VoiceLoginScreen> createState() => _VoiceLoginScreenState();
}

class _VoiceLoginScreenState extends State<VoiceLoginScreen> {
  final _speech = SpeechToText(), _tts = FlutterTts();
  String _step = 'Tap to begin voice login', _account = '';
  int _tries = 0;
  bool _busy = false;
  Future<void> _say(String s) async {
    await _tts.speak(s);
  }

  Future<String?> _listen(String prompt) async {
    if (_busy) return null;
    _busy = true;
    try {
      await _say(prompt);
      final available = await _speech.initialize();
      if (!available) {
        await _say(
            'Speech recognition is unavailable. Please try again later.');
        return null;
      }
      String? result;
      await _speech.listen(
          onResult: (r) {
            if (r.finalResult) result = r.recognizedWords;
          },
          listenOptions: SpeechListenOptions(
            listenFor: const Duration(seconds: 8),
            pauseFor: const Duration(seconds: 2),
          ));
      await Future<void>.delayed(const Duration(seconds: 9));
      await _speech.stop();
      return result;
    } finally {
      _busy = false;
    }
  }

  Future<void> _start() async {
    setState(() => _step = 'Listening for account name');
    final account = await _listen(
        'BlindNav voice login. Say your account name. Demo accounts are Amina or Youssef. Say repeat to hear this prompt again.');
    if (!mounted) return;
    if (account == null || account.trim().isEmpty) {
      setState(() => _step = 'No account heard. Tap to retry.');
      return;
    }
    if (account.toLowerCase().contains('repeat')) {
      await _start();
      return;
    }
    _account = account.trim().split(RegExp(r'\s+')).first.toLowerCase();
    await _say(
        'Account heard: $_account. Now say your four to six digit voice PIN.');
    setState(() => _step = 'Listening for secure voice PIN');
    final pinWords = await _listen('Speak your PIN now.');
    if (!mounted) return;
    final pin = normalizeVoicePin(pinWords ?? '');
    _tries++;
    AppUser? signedIn;
    if (validVoicePin(pin)) {
      try {
        signedIn = await AuthService(const FlutterSecureStorage())
            .signIn(_account, pin, role: UserRole.visuallyImpaired);
      } catch (_) {
        signedIn = null;
      }
    }
    if (signedIn == null) {
      setState(() => _step = _tries >= 3
          ? 'Too many attempts. Please try again later.'
          : 'Account or PIN not recognized. Tap to retry ($_tries of 3).');
      await _say(_tries >= 3
          ? 'Too many attempts. Please try again later.'
          : 'Account or PIN not recognized. Please try again.');
      return;
    }
    await _say('Login successful. BlindNav is ready.');
    if (mounted) {
      widget.onSuccess(signedIn);
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      body: SafeArea(
          child: Center(
              child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.hearing,
                            size: 76, color: Color(0xff176b68)),
                        const SizedBox(height: 20),
                        const Text('Voice login',
                            style: TextStyle(
                                fontSize: 30, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 12),
                        Text(_step,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 20)),
                        const SizedBox(height: 28),
                        SizedBox(
                            width: double.infinity,
                            height: 72,
                            child: FilledButton.icon(
                                onPressed: _tries >= 3 ? null : _start,
                                icon: const Icon(Icons.mic),
                                label: const Text('Begin voice login',
                                    style: TextStyle(fontSize: 20)))),
                        const SizedBox(height: 18),
                        const Text(
                            'Demo: “Amina” + “two four six eight”\\nDemo: “Youssef” + “one three five seven nine”',
                            textAlign: TextAlign.center),
                      ])))));
}
