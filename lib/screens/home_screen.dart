import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../models.dart';
import '../services/auth_service.dart';
import '../services/daq_service.dart';
import '../services/mock_backend.dart';
import '../services/remote_backend.dart';
import 'voice_login_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _storage = const FlutterSecureStorage();
  late final _auth = AuthService(_storage);
  final _tts = FlutterTts(), _daq = DaqService();
  final _account = TextEditingController(),
      _secret = TextEditingController(),
      _display = TextEditingController(),
      _message = TextEditingController();
  String _screen = 'welcome', _authError = '';
  UserRole _authRole = UserRole.guide;
  AppUser? _current, _selectedPerson;
  List<AppUser> _knownUsers = AuthService.demoUsers;
  final Set<String> _chosenGuides = {};
  final List<MessageItem> _messages = [];
  bool _recording = false, _alert = false, _busy = false;
  Timer? _commandTimer;
  final Set<String> _announcedCommands = {};
  Telemetry? _remoteTelemetry;
  List<RemoteCommandRequest> _remoteCommands = [];
  Telemetry get t => _remoteTelemetry ?? MockBackend.sample;
  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _commandTimer?.cancel();
    _account.dispose();
    _secret.dispose();
    _display.dispose();
    _message.dispose();
    _tts.stop();
    super.dispose();
  }

  Future<void> _restore() async {
    await RemoteBackend.instance.init(_storage);
    try {
      final links = await _auth.readAssignments();
      if (links.isNotEmpty) {
        MockBackend.assignments.links
          ..clear()
          ..addAll(links);
      }
    } catch (_) {}
    final user = await _auth.restore();
    if (!mounted || user == null) return;
    await _refreshUsers();
    setState(() {
      _current = user;
      _screen = user.role == UserRole.guide ? 'guide' : 'assistive';
      _selectedPerson = _assignedPeople().firstOrNull;
    });
    _startPolling();
    if (user.role == UserRole.visuallyImpaired) {
      await _say('BlindNav is ready. Your guides are available.');
      await _announceSample();
    }
  }

  Future<void> _refreshUsers() async {
    try {
      final users = await _auth.users();
      if (RemoteBackend.instance.isConfigured) {
        final links = await _auth.readAssignments();
        MockBackend.assignments.links
          ..clear()
          ..addAll(links);
      }
      if (mounted) setState(() => _knownUsers = users);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Server sync failed: $e')));
      }
    }
  }

  List<AppUser> _assignedPeople() => MockBackend.assignments
      .usersVisibleToGuide(_current?.id ?? '', _knownUsers);
  List<AppUser> _assignedGuides() => _knownUsers
      .where((u) =>
          u.role == UserRole.guide &&
          MockBackend.assignments.canCommunicate(_current?.id ?? '', u.id))
      .toList();
  void _goAuth(UserRole role, bool register) {
    setState(() {
      _authRole = role;
      _screen = register ? 'register' : 'login';
      _authError = '';
      _account.clear();
      _secret.clear();
      _display.clear();
      _chosenGuides.clear();
    });
    if (register) _refreshUsers();
  }

  Future<void> _login() async {
    try {
      final user =
          await _auth.signIn(_account.text, _secret.text, role: _authRole);
      await _refreshUsers();
      if (!mounted) return;
      setState(() {
        _current = user;
        _screen = user.role == UserRole.guide ? 'guide' : 'assistive';
        _selectedPerson = _assignedPeople().firstOrNull;
        _authError = '';
      });
      if (user.role == UserRole.visuallyImpaired) {
        await _say('BlindNav is ready. Your guides are available.');
        await _announceSample();
      }
      _startPolling();
    } catch (e) {
      setState(() => _authError = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _register() async {
    if (_authRole == UserRole.visuallyImpaired && _chosenGuides.isEmpty) {
      setState(() => _authError =
          'Select one primary guide. Additional secondary guides are optional.');
      return;
    }
    try {
      final user = await _auth.register(
          account: _account.text,
          name: _display.text,
          secret: _secret.text,
          role: _authRole);
      if (_authRole == UserRole.visuallyImpaired) {
        var i = 0;
        for (final guideId in _chosenGuides) {
          MockBackend.assignments.assign(user.id, guideId, primary: i++ == 0);
        }
        if (RemoteBackend.instance.isConfigured) {
          await RemoteBackend.instance
              .saveAssignments(user.id, _chosenGuides.toList());
        }
        await _auth.writeAssignments(MockBackend.assignments.links);
      }
      await _refreshUsers();
      if (!mounted) return;
      setState(() {
        _current = user;
        _screen = user.role == UserRole.guide ? 'guide' : 'assistive';
        _selectedPerson = _assignedPeople().firstOrNull;
        _authError = '';
      });
      if (user.role == UserRole.visuallyImpaired) {
        await _say('Account created. BlindNav is ready.');
        await _announceSample();
      }
      _startPolling();
    } catch (e) {
      setState(() => _authError = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _signOut() async {
    _commandTimer?.cancel();
    await _auth.signOut();
    if (!mounted) return;
    setState(() {
      _current = null;
      _selectedPerson = null;
      _screen = 'welcome';
      _alert = false;
    });
  }

  void _startPolling() {
    _commandTimer?.cancel();
    final interval = RemoteBackend.instance.isConfigured
        ? const Duration(seconds: 2)
        : const Duration(seconds: 1);
    _commandTimer = Timer.periodic(interval, (_) async {
      if (!mounted || _current == null) return;
      if (_screen == 'assistive') {
        if (RemoteBackend.instance.isConfigured) {
          try {
            final pending = await RemoteBackend.instance
                .fetchCommands(_current!.id, pendingOnly: true);
            for (final command in pending) {
              if (_announcedCommands.add(command.id)) {
                unawaited(_handleCommand(command));
              }
            }
          } catch (_) {}
        } else {
          for (final command in MockBackend.pendingCommands(_current!.id)) {
            if (_announcedCommands.add(command.id)) {
              unawaited(_handleCommand(command));
            }
          }
        }
      } else if (_screen == 'guide' &&
          RemoteBackend.instance.isConfigured &&
          _selectedPerson != null) {
        try {
          final cmds = await RemoteBackend.instance
              .fetchCommands(_selectedPerson!.id);
          final msgs = await RemoteBackend.instance.fetchMessages(
              userId: _selectedPerson!.id, guideId: _current!.id);
          final tel = await RemoteBackend.instance
              .fetchTelemetry(_selectedPerson!.id);
          if (!mounted) return;
          setState(() {
            _remoteCommands = cmds;
            _messages
              ..clear()
              ..addAll(msgs);
            _remoteTelemetry = tel;
          });
        } catch (_) {}
      }
    });
  }

  Future<void> _handleCommand(RemoteCommandRequest request) async {
    if (!mounted) return;
    switch (request.command) {
      case 'LOC':
        await _tts.speak(
            'Your guide requested your location. Choose whether to share it.');
        if (!mounted) return;
        final share = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                    title: const Text('Location requested'),
                    content: const Text(
                        'Your assigned guide asked for your location. Share the sample location with this guide?'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Not now')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Share location'))
                    ]));
        request.handled = true;
        if (share == true) {
          request.response =
              'Location shared with permission: ${t.lat.toStringAsFixed(4)}, ${t.lon.toStringAsFixed(4)} (simulation)';
          await _daq.log('LOC', {
            'userId': request.userId,
            'guideId': request.guideId,
            'lat': t.lat,
            'lon': t.lon
          });
          await _tts.speak('Sample location shared with your guide.');
        } else {
          request.response = 'The wearer did not share location.';
        }
        break;
      case 'STATUS':
        request.handled = true;
        request.response =
            'Battery ${t.battery.round()} percent; nearest sample object ${t.nearestCm.round()} centimeters.';
        await _tts
            .speak('Status request. Battery ${t.battery.round()} percent.');
        break;
      case 'CANCEL':
        request.handled = true;
        setState(() => _alert = false);
        request.response = 'Alert cancellation requested.';
        await _tts.speak('Your guide requested alert cancellation.');
        break;
      case 'SOS':
        request.handled = true;
        request.response = 'Emergency command received.';
        setState(() => _alert = true);
        await _tts
            .speak('Emergency alert from your guide. Contact your guide.');
        break;
    }
    if (RemoteBackend.instance.isConfigured && request.handled) {
      try {
        await RemoteBackend.instance
            .respondToCommand(request.id, request.response ?? '');
      } catch (_) {}
    }
  }

  Future<void> _shareExport() async {
    final person =
        _current?.role == UserRole.guide ? _selectedPerson : _current;
    if (person == null) return;
    final format = await showDialog<String>(
        context: context,
        builder: (_) => AlertDialog(
                title: const Text('Export this person’s DAQ log'),
                content: const Text(
                    'Only records tagged for the selected person will be exported.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, 'csv'),
                      child: const Text('CSV')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, 'json'),
                      child: const Text('JSON'))
                ]));
    if (format == null) return;
    final data = format == 'csv'
        ? await _daq.exportCsv(userId: person.id)
        : await _daq.exportJson(userId: person.id);
    await Share.share(data,
        subject: 'BlindNav ${person.name} DAQ export ($format)');
  }

  Future<void> _takeTextPhoto() async {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      _say('Photo text reading is available on Android and iOS.');
      return;
    }
    setState(() => _busy = true);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final image = await ImagePicker()
          .pickImage(source: ImageSource.camera, imageQuality: 90);
      if (image == null) return;
      final result =
          await recognizer.processImage(InputImage.fromFilePath(image.path));
      final text = result.text.trim();
      if (text.isEmpty) {
        await _say(
            'I could not find readable text. Try taking a closer, steadier photo.');
        return;
      }
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
                  title: const Text('Text in the photo'),
                  content: SingleChildScrollView(child: Text(text)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close')),
                    FilledButton(
                        onPressed: () {
                          Navigator.pop(context);
                          _say(text);
                        },
                        child: const Text('Read aloud'))
                  ]));
      await _say('I found text. Tap Read aloud to hear it.');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Text reading failed: $e')));
      }
    } finally {
      await recognizer.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _say(String text) async {
    await _tts.speak(text);
  }

  Future<void> _announceSample() async {
    if (t.objects.isEmpty) return;
    await _say(
        'Sample surroundings. Nearest object is ${t.objects.first.label}, ${t.nearestCm.round()} centimeters ahead. These are demonstration values.');
  }

  Future<void> _sendMessage() async {
    final text = _message.text.trim();
    if (text.isEmpty || _current == null || _selectedPerson == null) return;
    if (!MockBackend.assignments
        .canCommunicate(_selectedPerson!.id, _current!.id)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This guide is not assigned to that person.')));
      return;
    }
    if (RemoteBackend.instance.isConfigured) {
      try {
        await RemoteBackend.instance.sendMessage(
          userId: _selectedPerson!.id,
          guideId: _current!.id,
          senderId: _current!.id,
          from: _current!.name,
          text: text,
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Send failed: $e')));
        return;
      }
    }
    if (!mounted) return;
    setState(() => _messages.add(MessageItem(_current!.name, text)));
    await _daq.log('message', {
      'userId': _selectedPerson!.id,
      'guideId': _current!.id,
      'senderId': _current!.id,
      'body': text
    });
    _message.clear();
  }

  @override
  Widget build(BuildContext context) {
    final title = _screen == 'guide'
        ? 'Guide dashboard'
        : _screen == 'assistive'
            ? 'BlindNav audio assistance'
            : 'BlindNav Open';
    return Scaffold(
        appBar: AppBar(title: Text(title), actions: [
          IconButton(
              tooltip: RemoteBackend.instance.isConfigured
                  ? 'Online server connected'
                  : 'Set online server URL',
              onPressed: _configureServer,
              icon: Icon(RemoteBackend.instance.isConfigured
                  ? Icons.cloud_done
                  : Icons.cloud_off)),
          if (_current != null)
            IconButton(
                tooltip: 'Sign out',
                onPressed: _signOut,
                icon: const Icon(Icons.logout))
        ]),
        body: switch (_screen) {
          'welcome' => _welcome(),
          'login' => _authForm(false),
          'register' => _authForm(true),
          'guide' => _guideView(),
          'assistive' => _assistView(),
          _ => _welcome()
        });
  }

  Widget _welcome() => ListView(padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 32),
        const Icon(Icons.accessibility_new, size: 84, color: Color(0xff176b68)),
        const Text('BlindNav Open',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
        const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Choose the account type to sign in or register.',
                textAlign: TextAlign.center)),
        FilledButton.icon(
            onPressed: () => _goAuth(UserRole.guide, false),
            icon: const Icon(Icons.support_agent),
            label: const Text('Guide sign in')),
        OutlinedButton.icon(
            onPressed: () => _goAuth(UserRole.guide, true),
            icon: const Icon(Icons.person_add),
            label: const Text('Guide registration')),
        FilledButton.icon(
            onPressed: () => _goAuth(UserRole.visuallyImpaired, false),
            icon: const Icon(Icons.hearing),
            label: const Text('Visually impaired sign in')),
        OutlinedButton.icon(
            onPressed: () => _goAuth(UserRole.visuallyImpaired, true),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Visually impaired registration')),
        const Divider(height: 36),
        const Text('Simulation demo accounts',
            style: TextStyle(fontWeight: FontWeight.bold)),
        OutlinedButton(
            onPressed: () =>
                _demoLogin(UserRole.visuallyImpaired, 'amina', '2468'),
            child: const Text('Open Amina demo')),
        OutlinedButton(
            onPressed: () => _demoLogin(UserRole.guide, 'nour', 'NourDemo1!'),
            child: const Text('Open Nour guide demo')),
        const Text(
            'Demo objects, distances, messages and positions are simulated.',
            textAlign: TextAlign.center)
      ]);
  Future<void> _demoLogin(UserRole role, String user, String secret) async {
    try {
      final signed = await _auth.signIn(user, secret, role: role);
      await _refreshUsers();
      if (!mounted) return;
      setState(() {
        _current = signed;
        _screen = role == UserRole.guide ? 'guide' : 'assistive';
        _selectedPerson = _assignedPeople().firstOrNull;
      });
      if (role == UserRole.visuallyImpaired) {
        await _say('BlindNav is ready.');
        await _announceSample();
      }
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _authForm(bool register) {
    final isGuide = _authRole == UserRole.guide;
    final heading =
        '${isGuide ? 'Guide' : 'Visually impaired'} ${register ? 'registration' : 'sign in'}';
    final availableGuides =
        _knownUsers.where((u) => u.role == UserRole.guide).toList();
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text(heading,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
      const SizedBox(height: 18),
      TextField(
          controller: _account,
          textCapitalization: TextCapitalization.none,
          decoration: const InputDecoration(
              labelText: 'Account name', border: OutlineInputBorder())),
      if (register)
        TextField(
            controller: _display,
            decoration: const InputDecoration(
                labelText: 'Display name', border: OutlineInputBorder())),
      TextField(
          controller: _secret,
          obscureText: true,
          keyboardType: isGuide ? TextInputType.text : TextInputType.number,
          decoration: InputDecoration(
              labelText: isGuide ? 'Password' : '4 to 6 digit PIN',
              border: const OutlineInputBorder())),
      if (register && isGuide)
        const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
                'Guide password: 8+ characters with a number, uppercase letter, lowercase letter, and special character.')),
      if (register && !isGuide) ...[
        const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
                'Choose one primary guide. Select additional guides as secondary.')),
        for (final guide in availableGuides)
          CheckboxListTile(
              value: _chosenGuides.contains(guide.id),
              title: Text(guide.name),
              subtitle: Text(_chosenGuides.isEmpty
                  ? 'Tap to choose a primary guide'
                  : _chosenGuides.first == guide.id
                      ? 'Primary guide'
                      : 'Secondary guide'),
              onChanged: (v) => setState(() {
                    if (v == true) {
                      _chosenGuides.add(guide.id);
                    } else {
                      _chosenGuides.remove(guide.id);
                    }
                  }))
      ],
      if (_authError.isNotEmpty)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_authError, style: const TextStyle(color: Colors.red))),
      const SizedBox(height: 12),
      SizedBox(
          height: 58,
          child: FilledButton(
              onPressed: _busy
                  ? null
                  : register
                      ? _register
                      : _login,
              child: Text(register ? 'Create account' : 'Sign in'))),
      if (!register && !isGuide)
        OutlinedButton.icon(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => VoiceLoginScreen(onSuccess: (user) {
                          setState(() {
                            _current = user;
                            _screen = 'assistive';
                            _selectedPerson = null;
                          });
                          _startPolling();
                          _announceSample();
                        }))),
            icon: const Icon(Icons.mic),
            label: const Text('Start voice-only login')),
      TextButton(
          onPressed: () => setState(() => _screen = 'welcome'),
          child: const Text('Back'))
    ]);
  }

  Widget _guideView() {
    final people = _assignedPeople();
    if (_selectedPerson == null && people.isNotEmpty) {
      _selectedPerson = people.first;
    }
    final person = _selectedPerson;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Signed in as ${_current?.name}. Only assigned people appear here.',
          style: const TextStyle(fontSize: 17)),
      const SizedBox(height: 12),
      if (people.isEmpty)
        const Card(
            child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'No people are assigned to this guide yet. A visually impaired user must choose this account, or an administrator must create the assignment.'))),
      Wrap(spacing: 8, children: [
        for (final u in people)
          ChoiceChip(
              label: Text(u.name),
              selected: u.id == person?.id,
              onSelected: (_) => setState(() => _selectedPerson = u))
      ]),
      if (person != null) ...[
        _mapCard(),
        _card(
            'Surrounding objects and distances',
            Icons.radar,
            Column(children: [
              for (final o in t.objects)
                ListTile(
                    title: Text('${o.label} · ${o.direction}'),
                    trailing: Text('${o.distanceCm.round()} cm')),
              ListTile(
                  title: const Text('Nearest fused distance'),
                  trailing: Text('${t.nearestCm.round()} cm')),
              const Text(
                  'Simulation values, not live camera/sensor measurements.')
            ])),
        _card(
            'Remote commands',
            Icons.settings_remote,
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text(
                  'LOC asks the wearer to approve location sharing. STATUS asks for a spoken battery report. CANCEL asks to clear an active alert.'),
              Wrap(children: [
                _commandButton('LOC', person),
                _commandButton('STATUS', person),
                _commandButton('CANCEL', person)
              ]),
              for (final r in (RemoteBackend.instance.isConfigured
                      ? _remoteCommands
                      : MockBackend.commands)
                  .where((r) => r.userId == person.id && r.response != null))
                ListTile(
                    title: Text('${r.command} response'),
                    subtitle: Text(r.response!))
            ])),
        _card(
            'Messages with ${person.name}',
            Icons.chat,
            Column(children: [
              for (final m in _messages)
                ListTile(title: Text(m.text), subtitle: Text(m.from)),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: _message,
                        decoration:
                            const InputDecoration(hintText: 'Message'))),
                IconButton(
                    onPressed: _sendMessage, icon: const Icon(Icons.send))
              ])
            ])),
        _card(
            'Data acquisition',
            Icons.sensors,
            Wrap(children: [
              FilledButton(
                  onPressed: () {
                    final start = !_recording;
                    setState(() => _recording = start);
                    _daq.log(start ? 'daq_start' : 'daq_stop',
                        {'userId': person.id});
                  },
                  child: Text(_recording ? 'Stop session' : 'Start session')),
              TextButton(
                  onPressed: _shareExport,
                  child: const Text('Export CSV / JSON')),
              TextButton(
                  onPressed: () => _daq.log('telemetry', {
                        'userId': person.id,
                        'lat': t.lat,
                        'lon': t.lon,
                        'sample': true
                      }),
                  child: const Text('Log sample'))
            ]))
      ]
    ]);
  }

  Widget _commandButton(String command, AppUser person) => OutlinedButton(
      onPressed: () async {
        try {
          if (RemoteBackend.instance.isConfigured) {
            await RemoteBackend.instance.sendCommand(
                userId: person.id,
                guideId: _current!.id,
                senderId: _current!.id,
                command: command);
          } else {
            MockBackend.sendCommand(
                userId: person.id,
                guideId: _current!.id,
                senderId: _current!.id,
                command: command);
          }
          await _daq.log('command', {
            'userId': person.id,
            'guideId': _current!.id,
            'senderId': _current!.id,
            'command': command
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('$command request sent to ${person.name}')));
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
      },
      child: Text(command));
  Widget _mapCard() => SizedBox(
      height: 220,
      child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: FlutterMap(
              options: MapOptions(
                  initialCenter: LatLng(t.lat, t.lon), initialZoom: 15),
              children: [
                TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'org.blindnav.open'),
                MarkerLayer(markers: [
                  Marker(
                      point: LatLng(t.lat, t.lon),
                      child: const Icon(Icons.person_pin_circle,
                          size: 44, color: Colors.teal))
                ])
              ])));
  Widget _assistView() =>
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Welcome, ${_current?.name ?? 'friend'}.',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        const Text('Audio assistance dashboard · sample telemetry'),
        Card(
            child: ListTile(
                title: Text('Nearest sample object: ${t.objects.first.label}'),
                subtitle: Text('${t.nearestCm.round()} centimeters ahead'),
                leading: const Icon(Icons.radar, size: 36))),
        for (final o in t.objects)
          ListTile(
              title: Text(o.label),
              subtitle: Text('${o.direction} · simulation'),
              trailing: Text('${o.distanceCm.round()} cm')),
        SizedBox(
            height: 76,
            child: FilledButton.icon(
                style: FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade800),
                onPressed: () {
                  setState(() => _alert = !_alert);
                  _daq.log('SOS', {'userId': _current?.id, 'active': _alert});
                  _say(_alert
                      ? 'SOS sent to your assigned guides.'
                      : 'SOS cancelled.');
                },
                icon: const Icon(Icons.sos),
                label: Text(
                    _alert ? 'SOS ACTIVE — TAP TO CANCEL' : 'SOS EMERGENCY'))),
        OutlinedButton.icon(
            onPressed: _manageAssignments,
            icon: const Icon(Icons.group),
            label: const Text('Manage my primary and secondary guides')),
        OutlinedButton.icon(
            onPressed: _shareLocationButton,
            icon: const Icon(Icons.my_location),
            label: const Text('Share my location (sample mode)')),
        OutlinedButton.icon(
            onPressed: () => _say(
                'Nearest sample object is ${t.objects.first.label}, ${t.nearestCm.round()} centimeters ahead.'),
            icon: const Icon(Icons.volume_up),
            label: const Text('Hear surroundings (simulation)')),
        FilledButton.icon(
            onPressed: _busy ? null : _takeTextPhoto,
            icon: const Icon(Icons.document_scanner),
            label: Text(
                _busy ? 'Reading text...' : 'Photograph text and read aloud')),
        GestureDetector(
          onLongPressStart: (_) =>
              _say('Recording simulation. Release to send.'),
          onLongPressEnd: (_) {
            setState(() => _messages.add(
                MessageItem(_current?.name ?? 'You', 'Voice message sent')));
            _daq.log('voice_message', {
              'userId': _current?.id,
              'guideIds': _assignedGuides().map((g) => g.id).toList()
            });
          },
          child: SizedBox(
              height: 64,
              child: FilledButton.tonalIcon(
                  onPressed: () {},
                  icon: const Icon(Icons.mic),
                  label: const Text('Hold to talk to assigned guide'))),
        ),
        if (_alert)
          TextButton(
              onPressed: () {
                setState(() => _alert = false);
                _daq.log('CANCEL', {'userId': _current?.id});
              },
              child: const Text('Cancel alert')),
        const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
                'The glasses hardware button, glasses camera object detector and distance sensors are not connected in this software simulation.'))
      ]);
  Future<void> _shareLocationButton() async {
    final accepted = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
                title: const Text('Share location?'),
                content: const Text(
                    'This simulation shares a sample location with assigned guides. Continue?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Share'))
                ]));
    if (accepted != true) return;
    for (final g in _assignedGuides()) {
      await _daq.log('LOC', {
        'userId': _current?.id,
        'guideId': g.id,
        'lat': t.lat,
        'lon': t.lon,
        'sample': true
      });
    }
    await _say('Sample location shared with your assigned guides.');
  }

  Future<void> _manageAssignments() async {
    final user = _current;
    if (user == null || user.role != UserRole.visuallyImpaired) return;
    final available =
        _knownUsers.where((u) => u.role == UserRole.guide).toList();
    final picked =
        List<String>.from(MockBackend.assignments.guidesForUser(user.id));
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Assigned guides'),
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text(
                'First selected guide is primary. Additional guides are secondary.'),
            for (final g in available)
              CheckboxListTile(
                value: picked.contains(g.id),
                title: Text(g.name),
                subtitle: Text(picked.isNotEmpty && picked.first == g.id
                    ? 'Primary guide'
                    : 'Secondary guide'),
                onChanged: (v) => setDialog(() {
                  if (v == true) {
                    picked.add(g.id);
                  } else {
                    picked.remove(g.id);
                  }
                }),
              ),
          ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: picked.isEmpty
                    ? null
                    : () => Navigator.pop(context, picked),
                child: const Text('Save assignments')),
          ],
        ),
      ),
    );
    if (result == null || result.isEmpty) return;
    MockBackend.assignments.links[user.id] = <String>{};
    for (var i = 0; i < result.length; i++) {
      MockBackend.assignments.assign(user.id, result[i], primary: i == 0);
    }
    if (RemoteBackend.instance.isConfigured) {
      await RemoteBackend.instance.saveAssignments(user.id, result);
    }
    await _auth.writeAssignments(MockBackend.assignments.links);
    await _say('Your guide assignments were updated.');
    if (mounted) setState(() {});
  }

  Future<void> _configureServer() async {
    final controller =
        TextEditingController(text: RemoteBackend.instance.baseUrl);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Online server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Enter your deployed server URL (e.g. https://your-app.onrender.com). Leave empty for offline simulation mode.'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'https://your-server.onrender.com',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Save & test')),
        ],
      ),
    );
    controller.dispose();
    if (saved == null) return;
    await RemoteBackend.instance.setBaseUrl(_storage, saved);
    if (!RemoteBackend.instance.isConfigured) {
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Switched to offline simulation.')));
      }
      return;
    }
    try {
      final ok = await RemoteBackend.instance.checkHealth();
      await _refreshUsers();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok
              ? 'Connected to ${RemoteBackend.instance.baseUrl}'
              : 'Server did not respond healthy.')));
    } catch (e) {
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Connection failed: $e')));
    }
  }

  Widget _card(String title, IconData icon, Widget child) => Card(
      child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, color: Colors.teal),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold)))
            ]),
            const Divider(),
            child
          ])));
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
