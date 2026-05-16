import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _ink = Color(0xFF1B2329);
const _mutedInk = Color(0xFF5B6771);
const _fog = Color(0xB3FFFFFF);
const _fogStrong = Color(0xE6FFFFFF);
const _strokeSoft = Color(0x33424B52);
const _statusRed = Color(0xFFE15454);
const _statusGreen = Color(0xFF4DB894);
const _statusBlue = Color(0xFF4E83E1);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const PadApp());
}

enum PadMode { keyboard, trackpad }

enum HostId { windows, mac }

enum HostStatus { unpaired, active, standby }

extension HostIdStyle on HostId {
  String get label {
    switch (this) {
      case HostId.windows:
        return 'Windows';
      case HostId.mac:
        return 'macOS';
    }
  }

  String get shortLabel {
    switch (this) {
      case HostId.windows:
        return 'Win';
      case HostId.mac:
        return 'Mac';
    }
  }
}

extension HostStatusStyle on HostStatus {
  Color get color {
    switch (this) {
      case HostStatus.unpaired:
        return _statusRed;
      case HostStatus.active:
        return _statusGreen;
      case HostStatus.standby:
        return _statusBlue;
    }
  }
}

class HostDeviceInfo {
  const HostDeviceInfo({required this.name, required this.address});

  final String name;
  final String address;
}

class HidService {
  static const MethodChannel _channel = MethodChannel('pad/hid');

  Future<bool> requestPermissions() async {
    if (!Platform.isAndroid) {
      return false;
    }
    final result = await _channel.invokeMethod<bool>('requestPermissions');
    return result ?? false;
  }

  Future<bool> initHid() async {
    if (!Platform.isAndroid) {
      return false;
    }
    final result = await _channel.invokeMethod<bool>('initHid');
    return result ?? false;
  }

  Future<void> makeDiscoverable() async {
    if (!Platform.isAndroid) {
      return;
    }
    await _channel.invokeMethod('makeDiscoverable');
  }

  Future<List<HostDeviceInfo>> getBondedDevices() async {
    if (!Platform.isAndroid) {
      return const [];
    }
    final raw = await _channel.invokeListMethod<dynamic>('getBondedDevices');
    if (raw == null) {
      return const [];
    }
    return raw
        .map((item) => Map<String, dynamic>.from(item as Map))
        .map(
          (map) => HostDeviceInfo(
            name: map['name'] as String? ?? 'Unknown',
            address: map['address'] as String? ?? '',
          ),
        )
        .where((device) => device.address.isNotEmpty)
        .toList();
  }

  Future<bool> connect(String address) async {
    if (!Platform.isAndroid) {
      return false;
    }
    final result = await _channel.invokeMethod<bool>(
      'connect',
      {'address': address},
    );
    return result ?? false;
  }

  Future<void> disconnect(String address) async {
    if (!Platform.isAndroid) {
      return;
    }
    await _channel.invokeMethod('disconnect', {'address': address});
  }

  Future<void> sendKeyPress({required int keyCode, int modifier = 0}) async {
    if (!Platform.isAndroid) {
      return;
    }
    await _channel.invokeMethod('sendKeyPress', {
      'keyCode': keyCode,
      'modifier': modifier,
    });
  }

  Future<void> sendMouseMove({required int dx, required int dy, int wheel = 0, int buttons = 0}) async {
    if (!Platform.isAndroid) {
      return;
    }
    await _channel.invokeMethod('sendMouseMove', {
      'dx': dx,
      'dy': dy,
      'wheel': wheel,
      'buttons': buttons,
    });
  }

  Future<void> sendMouseButton(int buttons) async {
    if (!Platform.isAndroid) {
      return;
    }
    await _channel.invokeMethod('sendMouseButton', {'buttons': buttons});
  }
}

class PadApp extends StatelessWidget {
  const PadApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF6B7A86);
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.light,
    ).copyWith(
      surface: const Color(0xFFE9EDF1),
      onSurface: _ink,
    );
    final base = ThemeData.from(colorScheme: scheme, useMaterial3: true);

    return MaterialApp(
      title: 'Pad',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        textTheme: base.textTheme.apply(
          fontFamily: 'Avenir Next',
          bodyColor: _ink,
          displayColor: _ink,
        ).copyWith(
          headlineMedium: base.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.4,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
          labelLarge: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
          ),
        ),
      ),
      home: const PadHome(),
    );
  }
}

class PadHome extends StatefulWidget {
  const PadHome({super.key});

  @override
  State<PadHome> createState() => _PadHomeState();
}

class _PadHomeState extends State<PadHome> {
  PadMode _mode = PadMode.keyboard;
  Offset? _pointer;
  final HidService _hid = HidService();
  final Map<HostId, HostDeviceInfo> _hostDevices = {};
  HostId? _activeHost;
  bool _hidReady = false;
  bool _permissionsGranted = false;
  int _modifierMask = 0;
  bool _capsLockOn = false;
  DateTime _lastMouseSend = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastWarning = DateTime.fromMillisecondsSinceEpoch(0);

  double _swipeAccumulatorX = 0.0;
  double _swipeAccumulatorY = 0.0;
  int _lastPointerCount = 0;
  bool _swipeTriggered = false;

  @override
  void initState() {
    super.initState();
    _bootstrapHid();
  }

  void _setMode(PadMode mode) {
    setState(() {
      _mode = mode;
    });
  }

  void _updatePointer(Offset offset) {
    setState(() {
      _pointer = offset;
    });
  }

  Future<void> _bootstrapHid() async {
    final granted = await _hid.requestPermissions();
    if (!mounted) {
      return;
    }
    if (!granted) {
      _permissionsGranted = false;
      _showSnack('Bluetooth permission is required to use HID.');
      return;
    }
    final ready = await _hid.initHid();
    if (!mounted) {
      return;
    }
    setState(() {
      _permissionsGranted = granted;
      _hidReady = ready;
    });
    if (!ready) {
      _showSnack('Bluetooth HID is not available on this device.');
    }
  }

  HostStatus _statusFor(HostId id) {
    if (!_hostDevices.containsKey(id)) {
      return HostStatus.unpaired;
    }
    if (_activeHost == id) {
      return HostStatus.active;
    }
    return HostStatus.standby;
  }

  Future<void> _handleHostTap(HostId id) async {
    if (!_ensureReady()) {
      return;
    }
    final device = _hostDevices[id];
    if (device == null) {
      await _showDevicePicker(id);
      return;
    }
    if (_activeHost == id) {
      await _disconnectHost(id);
      return;
    }
    await _connectHost(id);
  }

  bool _ensureReady() {
    if (!_permissionsGranted) {
      _warnOnce('Bluetooth permission is required.');
      return false;
    }
    if (!_hidReady) {
      _warnOnce('Bluetooth HID is not ready.');
      return false;
    }
    return true;
  }

  Future<void> _showDevicePicker(HostId id) async {
    final devices = await _hid.getBondedDevices();
    if (!mounted) {
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: GlassPanel(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Assign ${id.label}',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(color: _ink),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Pair your computer in Bluetooth settings, then select it here.',
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(color: _mutedInk),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: _hid.makeDiscoverable,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _ink,
                      side: const BorderSide(color: _strokeSoft),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    child: const Text('Make tablet discoverable'),
                  ),
                  const SizedBox(height: 12),
                  if (devices.isEmpty)
                    Text(
                      'No bonded devices found.',
                      style: Theme.of(context)
                          .textTheme
                          .labelMedium
                          ?.copyWith(color: _mutedInk),
                    ),
                  for (final device in devices)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        device.name,
                        style: Theme.of(context)
                            .textTheme
                            .labelLarge
                            ?.copyWith(color: _ink),
                      ),
                      subtitle: Text(
                        device.address,
                        style: Theme.of(context)
                            .textTheme
                            .labelMedium
                            ?.copyWith(color: _mutedInk),
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        _assignHost(id, device);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _assignHost(HostId id, HostDeviceInfo device) async {
    setState(() {
      _hostDevices[id] = device;
    });
    await _connectHost(id);
  }

  Future<void> _connectHost(HostId id) async {
    final device = _hostDevices[id];
    if (device == null) {
      return;
    }
    final ok = await _hid.connect(device.address);
    if (!mounted) {
      return;
    }
    if (!ok) {
      _showSnack('Unable to connect to ${device.name}.');
      return;
    }
    setState(() {
      _activeHost = id;
    });
  }

  Future<void> _disconnectHost(HostId id) async {
    final device = _hostDevices[id];
    if (device == null) {
      return;
    }
    await _hid.disconnect(device.address);
    if (!mounted) {
      return;
    }
    setState(() {
      if (_activeHost == id) {
        _activeHost = null;
      }
    });
  }

  void _handleKeyDown(String label) {
    if (!_ensureReady() || _activeHost == null) {
      _warnOnce('Connect a host to send input.');
      return;
    }
    if (label == 'Caps') return;
    
    switch (label) {
      case 'Shift':
        setState(() => _modifierMask |= 0x02);
        return;
      case 'Ctrl':
        setState(() => _modifierMask |= 0x01);
        return;
      case 'Alt':
        setState(() => _modifierMask |= 0x04);
        return;
      case 'Cmd':
        setState(() => _modifierMask |= 0x08);
        return;
      case 'Fn':
        return;
    }

    final keyCode = _keyCodeForLabel(label);
    if (keyCode == null) {
      return;
    }
    int modifier = _modifierMask;

    if (_capsLockOn && label.length == 1) {
      final codeUnit = label.codeUnitAt(0);
      if (codeUnit >= 65 && codeUnit <= 90) {
        modifier ^= 0x02; // Toggle shift for letters A-Z
      }
    }

    _hid.sendKeyPress(keyCode: keyCode, modifier: modifier);
  }

  void _handleKeyUp(String label) {
    if (!_ensureReady() || _activeHost == null) return;
    
    if (label == 'Caps') {
      setState(() {
        _capsLockOn = !_capsLockOn;
      });
      return;
    }
    switch (label) {
      case 'Shift':
        setState(() => _modifierMask &= ~0x02);
        return;
      case 'Ctrl':
        setState(() => _modifierMask &= ~0x01);
        return;
      case 'Alt':
        setState(() => _modifierMask &= ~0x04);
        return;
      case 'Cmd':
        setState(() => _modifierMask &= ~0x08);
        return;
      case 'Fn':
        return;
    }
  }

  int? _keyCodeForLabel(String label) {
    if (label.length == 1) {
      final codeUnit = label.codeUnitAt(0);
      if (codeUnit >= 65 && codeUnit <= 90) {
        return 0x04 + (codeUnit - 65);
      }
      if (codeUnit >= 48 && codeUnit <= 57) {
        return codeUnit == 48 ? 0x27 : 0x1E + (codeUnit - 49);
      }
      switch (label) {
        case ',':
          return 0x36;
        case '.':
          return 0x37;
        case '/':
          return 0x38;
        case ';':
          return 0x33;
        case '\\':
          return 0x31;
      }
    }
    switch (label) {
      case 'Esc':
        return 0x29;
      case 'Del':
        return 0x2A;
      case 'Tab':
        return 0x2B;
      case 'Enter':
        return 0x28;
      case 'Space':
        return 0x2C;
      case 'Caps':
        return 0x39;
    }
    return null;
  }

  void _handleTrackpadMove(int pointerCount, Offset delta) {
    if (!_ensureReady() || _activeHost == null) {
      return;
    }

    if (pointerCount != _lastPointerCount) {
      _swipeAccumulatorX = 0.0;
      _swipeAccumulatorY = 0.0;
      _swipeTriggered = false;
      _lastPointerCount = pointerCount;
    }

    if (pointerCount == 3) {
      _swipeAccumulatorX += delta.dx;
      _swipeAccumulatorY += delta.dy;
      if (!_swipeTriggered) {
        if (_swipeAccumulatorX < -50.0) {
          // Swipe left -> Next Desktop (Ctrl + Right Arrow)
          _hid.sendKeyPress(keyCode: 0x4F, modifier: 0x01);
          _swipeTriggered = true;
        } else if (_swipeAccumulatorX > 50.0) {
          // Swipe right -> Prev Desktop (Ctrl + Left Arrow)
          _hid.sendKeyPress(keyCode: 0x50, modifier: 0x01);
          _swipeTriggered = true;
        } else if (_swipeAccumulatorY < -50.0) {
          // Swipe up -> Mission Control (Ctrl + Up Arrow)
          _hid.sendKeyPress(keyCode: 0x52, modifier: 0x01);
          _swipeTriggered = true;
        } else if (_swipeAccumulatorY > 50.0) {
          // Swipe down -> App Expose (Ctrl + Down Arrow)
          _hid.sendKeyPress(keyCode: 0x51, modifier: 0x01);
          _swipeTriggered = true;
        }
      }
      return; // Do not send mouse move for 3 fingers
    }

    final now = DateTime.now();
    if (now.difference(_lastMouseSend).inMilliseconds < 12) {
      return;
    }
    _lastMouseSend = now;
    final dx = (delta.dx * 2.2).round().clamp(-127, 127).toInt();
    final dy = (delta.dy * 2.2).round().clamp(-127, 127).toInt();
    if (dx == 0 && dy == 0) {
      return;
    }
    if (pointerCount == 2) {
      int wheel = (-dy / 3).round().clamp(-127, 127).toInt();
      _hid.sendMouseMove(dx: 0, dy: 0, wheel: wheel, buttons: _isDragActive ? 1 : 0);
    } else if (pointerCount == 1) {
      _hid.sendMouseMove(dx: dx, dy: dy, buttons: _isDragActive ? 1 : 0);
    }
  }

  bool _isDragActive = false;

  void _handleTrackpadDragChange(bool active) {
    if (!_ensureReady() || _activeHost == null) return;
    _isDragActive = active;
    if (active) {
      _hid.sendMouseMove(dx: 0, dy: 0, wheel: 0, buttons: 1); // Mouse down
    } else {
      _hid.sendMouseMove(dx: 0, dy: 0, wheel: 0, buttons: 0); // Mouse up
    }
  }

  void _handleTrackpadClick(int pointerCount) {
    if (!_ensureReady() || _activeHost == null) {
      _warnOnce('Connect a host to send input.');
      return;
    }
    int button = 1;
    if (pointerCount == 2) {
      button = 2; // Right click
    } else if (pointerCount >= 3) {
      button = 4; // Middle click
    }
    _hid.sendMouseButton(button);
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _warnOnce(String message) {
    final now = DateTime.now();
    if (now.difference(_lastWarning).inMilliseconds < 1500) {
      return;
    }
    _lastWarning = now;
    _showSnack(message);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          const _Atmosphere(),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ControlBar(
                    mode: _mode,
                    onModeChanged: _setMode,
                    statusFor: _statusFor,
                    onHostTap: _handleHostTap,
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        final slide = Tween<Offset>(
                          begin: const Offset(0, 0.04),
                          end: Offset.zero,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(position: slide, child: child),
                        );
                      },
                      child: _mode == PadMode.keyboard
                          ? KeyboardSurface(
                              key: const ValueKey('keyboard'),
                              onKeyDown: _handleKeyDown,
                              onKeyUp: _handleKeyUp,
                              isCapsLockOn: _capsLockOn,
                              activeModifiers: _modifierMask,
                            )
                          : TrackpadSurface(
                              key: const ValueKey('trackpad'),
                              pointer: _pointer,
                              onPointer: _updatePointer,
                              onMove: _handleTrackpadMove,
                              onClick: _handleTrackpadClick,
                              onDragChange: _handleTrackpadDragChange,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ModeToggle extends StatelessWidget {
  const ModeToggle({super.key, required this.mode, required this.onChanged});

  final PadMode mode;
  final ValueChanged<PadMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.labelLarge;

    return GlassPanel(
      padding: const EdgeInsets.all(4),
      child: SizedBox(
        height: 40,
        child: Stack(
          children: [
            AnimatedAlign(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: mode == PadMode.keyboard
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                child: Container(
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: _fogStrong,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(20),
                        blurRadius: 12,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => onChanged(PadMode.keyboard),
                    style: TextButton.styleFrom(
                      foregroundColor: _ink,
                      textStyle: labelStyle,
                    ),
                    child: const Text('Keyboard'),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: () => onChanged(PadMode.trackpad),
                    style: TextButton.styleFrom(
                      foregroundColor: _ink,
                      textStyle: labelStyle,
                    ),
                    child: const Text('Trackpad'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.mode,
    required this.onModeChanged,
    required this.statusFor,
    required this.onHostTap,
  });

  final PadMode mode;
  final ValueChanged<PadMode> onModeChanged;
  final HostStatus Function(HostId) statusFor;
  final ValueChanged<HostId> onHostTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 220,
          child: ModeToggle(mode: mode, onChanged: onModeChanged),
        ),
        const Spacer(),
        GlassPanel(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _HostButton(
                label: HostId.windows.shortLabel,
                status: statusFor(HostId.windows),
                onTap: () => onHostTap(HostId.windows),
              ),
              _HostButton(
                label: HostId.mac.shortLabel,
                status: statusFor(HostId.mac),
                onTap: () => onHostTap(HostId.mac),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HostButton extends StatelessWidget {
  const _HostButton({
    required this.label,
    required this.status,
    required this.onTap,
  });

  final String label;
  final HostStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(color: _ink);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: status == HostStatus.active ? _fogStrong : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _strokeSoft),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: status.color,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            const SizedBox(width: 8),
            Text(label, style: textStyle),
          ],
        ),
      ),
    );
  }
}

class KeyboardSurface extends StatelessWidget {
  const KeyboardSurface({
    super.key,
    required this.onKeyDown,
    required this.onKeyUp,
    required this.isCapsLockOn,
    required this.activeModifiers,
  });

  final ValueChanged<String> onKeyDown;
  final ValueChanged<String> onKeyUp;
  final bool isCapsLockOn;
  final int activeModifiers;
  static const double _maxKeyHeight = 84;

  static const _rows = [
    [
      _KeySpec('Esc', 2),
      _KeySpec('1', 1),
      _KeySpec('2', 1),
      _KeySpec('3', 1),
      _KeySpec('4', 1),
      _KeySpec('5', 1),
      _KeySpec('6', 1),
      _KeySpec('7', 1),
      _KeySpec('8', 1),
      _KeySpec('9', 1),
      _KeySpec('0', 1),
      _KeySpec('Del', 2),
    ],
    [
      _KeySpec('Tab', 2),
      _KeySpec('Q', 1),
      _KeySpec('W', 1),
      _KeySpec('E', 1),
      _KeySpec('R', 1),
      _KeySpec('T', 1),
      _KeySpec('Y', 1),
      _KeySpec('U', 1),
      _KeySpec('I', 1),
      _KeySpec('O', 1),
      _KeySpec('P', 1),
      _KeySpec('\\', 2),
    ],
    [
      _KeySpec('Caps', 2),
      _KeySpec('A', 1),
      _KeySpec('S', 1),
      _KeySpec('D', 1),
      _KeySpec('F', 1),
      _KeySpec('G', 1),
      _KeySpec('H', 1),
      _KeySpec('J', 1),
      _KeySpec('K', 1),
      _KeySpec('L', 1),
      _KeySpec(';', 1),
      _KeySpec('Enter', 2),
    ],
    [
      _KeySpec('Shift', 2),
      _KeySpec('Z', 1),
      _KeySpec('X', 1),
      _KeySpec('C', 1),
      _KeySpec('V', 1),
      _KeySpec('B', 1),
      _KeySpec('N', 1),
      _KeySpec('M', 1),
      _KeySpec(',', 1),
      _KeySpec('.', 1),
      _KeySpec('/', 1),
      _KeySpec('Shift', 2),
    ],
    [
      _KeySpec('Fn', 1),
      _KeySpec('Ctrl', 1),
      _KeySpec('Cmd', 1),
      _KeySpec('Space', 5),
      _KeySpec('Alt', 1),
      _KeySpec('Ctrl', 1),
      _KeySpec('Cmd', 1),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final rowCount = _rows.length;
          final rowSpacing =
              (constraints.maxHeight * 0.015).clamp(2.0, 5.0).toDouble();
          final colSpacing =
              (constraints.maxWidth * 0.01).clamp(2.0, 5.0).toDouble();
          final totalSpacing = rowSpacing * (rowCount - 1);
          final usableHeight = constraints.maxHeight - totalSpacing;
          final keyHeight =
              (usableHeight / rowCount).clamp(0.0, _maxKeyHeight).toDouble();
          final fontSize = (keyHeight * 0.32).clamp(10.0, 20.0).toDouble();

          return Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final row in _rows)
                _buildKeyRow(row, keyHeight, fontSize, colSpacing),
            ],
          );
        },
      ),
    );
  }

  Widget _buildKeyRow(
    List<_KeySpec> row,
    double keyHeight,
    double fontSize,
    double colSpacing,
  ) {
    return Row(
      children: [
        for (var i = 0; i < row.length; i++) ...[
          Expanded(
            flex: row[i].flex,
            child: KeyCap(
              label: row[i].label,
              height: keyHeight,
              fontSize: fontSize,
              onTapDown: () => onKeyDown(row[i].label),
              onTapUp: () => onKeyUp(row[i].label),
              isActive: row[i].label == 'Caps'
                  ? isCapsLockOn
                  : (row[i].label == 'Shift' && (activeModifiers & 0x02) != 0) ||
                      (row[i].label == 'Ctrl' && (activeModifiers & 0x01) != 0) ||
                      (row[i].label == 'Alt' && (activeModifiers & 0x04) != 0) ||
                      (row[i].label == 'Cmd' && (activeModifiers & 0x08) != 0)
                          ? true
                          : null,
            ),
          ),
          if (i != row.length - 1) SizedBox(width: colSpacing),
        ],
      ],
    );
  }
}

class TrackpadSurface extends StatefulWidget {
  const TrackpadSurface({
    super.key,
    required this.pointer,
    required this.onPointer,
    required this.onMove,
    required this.onClick,
    required this.onDragChange,
  });

  final Offset? pointer;
  final ValueChanged<Offset> onPointer;
  final void Function(int pointerCount, Offset delta) onMove;
  final void Function(int pointerCount) onClick;
  final ValueChanged<bool> onDragChange;

  @override
  State<TrackpadSurface> createState() => _TrackpadSurfaceState();
}

class _TrackpadSurfaceState extends State<TrackpadSurface> {
  final Map<int, Offset> _pointers = {};
  bool _isMoving = false;
  int _maxPointers = 0;
  int _lastTapUpTime = 0;
  bool _isDragHolding = false;

  void _handleDown(PointerDownEvent event, BoxConstraints constraints) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length > _maxPointers) {
      _maxPointers = _pointers.length;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_pointers.length == 1 && (now - _lastTapUpTime) < 300) {
      _isDragHolding = true;
      widget.onDragChange(true);
    }
    widget.onPointer(_clamp(event.localPosition, constraints));
  }

  void _handleMove(PointerMoveEvent event, BoxConstraints constraints) {
    if (_pointers.isEmpty) return;
    final movement = event.localPosition - (_pointers[event.pointer] ?? event.localPosition);
    if (movement.distance > 2.0) {
      _isMoving = true;
    }
    _pointers[event.pointer] = event.localPosition;
    widget.onPointer(_clamp(event.localPosition, constraints));
    widget.onMove(_pointers.length, event.delta);
  }

  void _handleUp(PointerEvent event, BoxConstraints constraints) {
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) {
      if (_isDragHolding) {
        _isDragHolding = false;
        widget.onDragChange(false);
      } else if (!_isMoving && _maxPointers > 0) {
        if (_maxPointers == 1) {
          _lastTapUpTime = DateTime.now().millisecondsSinceEpoch;
        }
        widget.onClick(_maxPointers);
      }
      _isMoving = false;
      _maxPointers = 0;
    }
  }

  Offset _clamp(Offset offset, BoxConstraints constraints) {
    final dx = offset.dx.clamp(0.0, constraints.maxWidth).toDouble();
    final dy = offset.dy.clamp(0.0, constraints.maxHeight).toDouble();
    return Offset(dx, dy);
  }

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _handleDown(e, constraints),
            onPointerMove: (e) => _handleMove(e, constraints),
            onPointerUp: (e) => _handleUp(e, constraints),
            onPointerCancel: (e) => _handleUp(e, constraints),
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _GridPainter(),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.gesture,
                            size: 32,
                            color: _mutedInk,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Drag to move pointer',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(color: _ink),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Two-finger scroll, tap to click',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: _mutedInk),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (widget.pointer != null)
                  Positioned(
                    left: widget.pointer!.dx - 6,
                    top: widget.pointer!.dy - 6,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: _ink,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(51),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}


class KeyCap extends StatelessWidget {
  const KeyCap({
    super.key,
    required this.label,
    required this.height,
    required this.fontSize,
    this.onTapDown,
    this.onTapUp,
    this.isActive,
  });

  final String label;
  final double height;
  final double fontSize;
  final VoidCallback? onTapDown;
  final VoidCallback? onTapUp;
  final bool? isActive;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => onTapDown?.call(),
      onTapUp: (_) => onTapUp?.call(),
      onTapCancel: () => onTapUp?.call(),
      child: Container(
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _fogStrong,
              _fog,
            ],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _strokeSoft),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(13),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            Center(
              child: Text(
                label,
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: _ink, fontSize: fontSize),
              ),
            ),
            if (isActive != null)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isActive! ? _statusGreen : _strokeSoft,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _KeySpec {
  const _KeySpec(this.label, this.flex);

  final String label;
  final int flex;
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _fog,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _strokeSoft),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(20),
                blurRadius: 24,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _Atmosphere extends StatelessWidget {
  const _Atmosphere();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFFF3F5F8),
                Color(0xFFCDD6DE),
              ],
            ),
          ),
          child: SizedBox.expand(),
        ),
        Positioned(
          left: -120,
          top: -140,
          child: _GlowBlob(
            size: 320,
            color: Color(0xFFDDE3EA),
          ),
        ),
        Positioned(
          right: -140,
          bottom: -160,
          child: _GlowBlob(
            size: 360,
            color: Color(0xFFB9C4CE),
          ),
        ),
      ],
    );
  }
}

class _GlowBlob extends StatelessWidget {
  const _GlowBlob({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withAlpha(230),
            color.withAlpha(0),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF8B99A4).withAlpha(38)
      ..strokeWidth = 1;
    const spacing = 36.0;

    for (double x = 0; x <= size.width; x += spacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
