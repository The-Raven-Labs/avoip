import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../services/sc1_ble_setup.dart';
import '../services/sc1_update.dart';
import '../theme/app_theme.dart';

/// Where the update package that ships inside this app lives (phase 1: put it there by hand).
const bundledUpdatePackage = 'assets/updates/sc1-update.zip';

/// The package bundled in the app, null when there is none. A file that is there but is not an
/// update package throws [Sc1UpdateFormatException].
Future<Sc1UpdatePackage?> loadBundledUpdatePackage() async {
  final ByteData data;
  try {
    data = await rootBundle.load(bundledUpdatePackage);
  } catch (_) {
    return null; // nothing was put there
  }
  return Sc1UpdatePackage.parse(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

enum _Phase {
  scanning,
  choose,
  connecting,
  ready,
  sending,
  working,
  reconnecting,
  finished,
}

/// Sends the bundled update to an SC-1 over Bluetooth and shows what happens. Needs no
/// internet and no Wi-Fi. The SC-1 checks the package, keeps a backup, installs it, and puts
/// the old version back if the new one does not start.
class Sc1UpdateScreen extends StatefulWidget {
  final Sc1BleSetup? ble;
  final Future<Sc1UpdatePackage?> Function() loadPackage;

  const Sc1UpdateScreen({
    super.key,
    this.ble,
    this.loadPackage = loadBundledUpdatePackage,
  });

  @override
  State<Sc1UpdateScreen> createState() => _Sc1UpdateScreenState();
}

class _Sc1UpdateScreenState extends State<Sc1UpdateScreen> {
  late final Sc1BleSetup _ble = widget.ble ?? Sc1BleSetup();

  _Phase _phase = _Phase.scanning;
  Sc1UpdatePackage? _package;
  String? _packageProblem;
  List<ScanResult> _devices = const [];
  ScanResult? _device;
  Sc1UpdateInfo? _info;
  Sc1BleUpdateTransport? _transport;
  Sc1UpdateClient? _client;
  Sc1UpdateStatus? _status;
  Sc1UpdateOutcome? _outcome;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPackage());
    unawaited(_scan());
  }

  @override
  void dispose() {
    _client?.cancel(); // leaving while data is going out stops it; the SC-1 keeps what it has
    unawaited(_transport?.close());
    unawaited(_ble.dispose());
    super.dispose();
  }

  Future<void> _loadPackage() async {
    try {
      final package = await widget.loadPackage();
      if (mounted) setState(() => _package = package);
    } on Sc1UpdateFormatException catch (e) {
      if (mounted) setState(() => _packageProblem = e.message);
    }
  }

  Future<void> _scan() async {
    setState(() {
      _phase = _Phase.scanning;
      _error = null;
    });
    try {
      await _ble.scan();
      if (mounted) setState(() => _devices = _ble.devices);
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error =
                  'Bluetooth scan failed. Check that Bluetooth is on and the app is allowed to use it, then try again.',
        );
      }
    } finally {
      if (mounted && _phase == _Phase.scanning) {
        setState(() => _phase = _Phase.choose);
      }
    }
  }

  Future<void> _connect(ScanResult result) async {
    setState(() {
      _phase = _Phase.connecting;
      _device = result;
      _error = null;
    });
    try {
      await _ble.connect(result);
      if (!_ble.supportsContractVersion) {
        throw const _UpdateProblem(
          'This SC-1 uses a newer setup protocol. Update the app first.',
        );
      }
      if (_ble.info?['code_required'] == true && !_ble.codeAccepted) {
        final code = await _askForSetupCode();
        if (code == null) {
          await _backToChoose();
          return;
        }
        await _ble.writeSetupCode(code);
      }
      final info = Sc1UpdateInfo.fromSetupInfo(_ble.info);
      await _transport?.close();
      _transport =
          info.supported ? await Sc1BleUpdateTransport.open(result.device) : null;
      if (!mounted) return;
      setState(() {
        _info = info;
        _phase = _Phase.ready;
      });
    } on _UpdateProblem catch (e) {
      await _backToChoose(e.message);
    } on Sc1BleWriteException {
      await _backToChoose(
        'The setup code was not accepted. Check it and try again. Five wrong codes lock setup for 5 minutes.',
      );
    } catch (_) {
      await _backToChoose('Could not connect to this SC-1. Move closer and try again.');
    }
  }

  Future<void> _backToChoose([String? message]) async {
    await _ble.disconnect();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.choose;
      _error = message;
    });
  }

  Future<String?> _askForSetupCode() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Enter SC-1 setup code'),
            content: TextField(
              controller: controller,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Setup code',
                helperText: 'The code that belongs to this SC-1.',
              ),
              onSubmitted: (value) => Navigator.pop(dialogContext, value),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('Verify'),
              ),
            ],
          ),
    );
    controller.dispose();
    final normalized = Sc1BleSetup.normalizeSetupCode(code ?? '');
    return normalized.isEmpty ? null : normalized;
  }

  Future<bool> _confirmStart(Sc1UpdatePackage package) async {
    final from = _info?.installed;
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Update the SC-1?'),
            content: Text(
              '${from == null ? 'The SC-1' : 'The SC-1 (now ${from.toString()})'} '
              'will be updated to ${package.version}.\n\n'
              'Stay near the SC-1 and keep the app open. When the update has been sent, the SC-1 '
              'installs it and restarts, which takes about a minute. If the new version does not '
              'start, the SC-1 goes back to the version it has now.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Update'),
              ),
            ],
          ),
    );
    return confirmed == true;
  }

  Future<void> _start() async {
    final package = _package;
    final transport = _transport;
    if (package == null || transport == null) return;
    if (!await _confirmStart(package) || !mounted) return;
    setState(() {
      _phase = _Phase.sending;
      _status = null;
      _outcome = null;
      _error = null;
    });
    final client = _client = Sc1UpdateClient(transport);
    try {
      _finish(await client.send(package, onStatus: _onStatus));
    } on Sc1UpdateLinkLost {
      final status = _status;
      final allSent =
          status != null &&
          (status.state.isWorking ||
              (status.size > 0 && status.received >= status.size));
      if (allSent) {
        // The SC-1 has everything and restarts: the link is expected to drop.
        await _awaitResultAfterReconnect(package);
      } else {
        await _backToChoose(
          'The Bluetooth connection was lost while sending. Move closer and connect again: '
          'what was sent is kept, and the update carries on where it stopped.',
        );
      }
    } on TimeoutException {
      await _backToChoose(
        'The SC-1 stopped answering. Move closer, connect again and try again.',
      );
    } catch (_) {
      await _backToChoose('The update could not be sent. Connect again and try again.');
    }
  }

  void _onStatus(Sc1UpdateStatus status) {
    if (!mounted) return;
    setState(() {
      _status = status;
      if (status.state.isWorking && _phase == _Phase.sending) {
        _phase = _Phase.working;
      }
    });
  }

  void _finish(Sc1UpdateOutcome outcome) {
    if (!mounted) return;
    setState(() {
      _outcome = outcome;
      _phase = _Phase.finished;
    });
  }

  /// The link drops while the SC-1 restarts: find it again and read how the update ended.
  Future<void> _awaitResultAfterReconnect(Sc1UpdatePackage package) async {
    final wanted = _device?.device.remoteId;
    if (mounted) setState(() => _phase = _Phase.reconnecting);
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (mounted && DateTime.now().isBefore(deadline)) {
      try {
        await _ble.scan(timeout: const Duration(seconds: 8));
        final found =
            _ble.devices.where((d) => d.device.remoteId == wanted).firstOrNull;
        if (found != null) {
          await _ble.connect(found);
          final transport = await Sc1BleUpdateTransport.open(found.device);
          if (transport != null) {
            await _transport?.close();
            _transport = transport;
            _finish(
              await Sc1UpdateClient.awaitResult(
                transport,
                target: package.version,
                onStatus: _onStatus,
              ),
            );
            return;
          }
        }
      } catch (_) {
        /* the SC-1 is still restarting: try again */
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    await _backToChoose(
      'Lost contact with the SC-1. Wait a minute, connect again and open this screen to see how the update ended.',
    );
  }

  Future<bool> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Stop sending the update?'),
            content: const Text(
              'The SC-1 keeps running as it is. What was sent so far is kept, and you can carry on later.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep sending'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Stop'),
              ),
            ],
          ),
    );
    return leave == true;
  }

  // ── Screen ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _phase != _Phase.sending,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) {
          _client?.cancel();
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('SC-1 software update')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  _packageCard(),
                  const SizedBox(height: 16),
                  ..._body(),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppTheme.statusError),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _packageCard() {
    final package = _package;
    final String title, detail;
    if (package != null) {
      title = 'Update package: ${package.version}';
      final notes = package.notes.isEmpty ? '' : '\n${package.notes}';
      detail = '${(package.size / 1024).ceil()} KB$notes';
    } else if (_packageProblem != null) {
      title = 'This app\'s update package cannot be used';
      detail = _packageProblem!;
    } else {
      title = 'No update package in this app';
      detail = 'Put sc1-update.zip in assets/updates/ and build the app again.';
    }
    return Card(
      child: ListTile(
        leading: const Icon(Icons.system_update_alt),
        title: Text(title),
        subtitle: Text(detail),
      ),
    );
  }

  List<Widget> _body() => switch (_phase) {
    _Phase.scanning || _Phase.connecting => [
      const Center(child: CircularProgressIndicator()),
      const SizedBox(height: 12),
      Center(
        child: Text(
          _phase == _Phase.scanning
              ? 'Looking for SC-1 controllers…'
              : 'Connecting to the SC-1…',
        ),
      ),
    ],
    _Phase.choose => _choose(),
    _Phase.ready => _ready(),
    _Phase.sending ||
    _Phase.working ||
    _Phase.reconnecting => _progress(),
    _Phase.finished => _result(),
  };

  List<Widget> _choose() => [
    Text('Controllers nearby', style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 8),
    if (_devices.isEmpty)
      const Text(
        'No SC-1 found. Check it is powered on, stay within a few metres, and make sure Bluetooth is on.',
      ),
    for (final device in _devices)
      Card(
        child: ListTile(
          leading: const Icon(Icons.bluetooth),
          title: Text(Sc1BleSetup.nameOf(device)),
          subtitle: Text('Signal ${device.rssi} dBm'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _connect(device),
        ),
      ),
    OutlinedButton.icon(
      onPressed: _scan,
      icon: const Icon(Icons.refresh),
      label: const Text('Scan again'),
    ),
  ];

  List<Widget> _ready() {
    final package = _package;
    final info = _info;
    final installed = info?.installed;
    String? reason;
    if (info == null || !info.supported || _transport == null) {
      reason =
          'This SC-1 cannot take an update over Bluetooth yet. Its software has to be updated once the usual way first.';
    } else if (package == null) {
      reason = 'There is no update package in this app.';
    } else if (installed != null && !(package.version > installed)) {
      reason = 'This SC-1 already runs $installed, which is not older than ${package.version}.';
    } else if (installed != null && installed.compareTo(package.minVersion) < 0) {
      reason =
          'This SC-1 runs $installed. It needs ${package.minVersion} or newer before this update.';
    } else if (!info.fits(package.size)) {
      reason = 'This update is too large for this SC-1.';
    }
    return [
      Card(
        child: ListTile(
          leading: const Icon(Icons.memory),
          title: Text(_ble.info?['name']?.toString() ?? 'SC-1'),
          subtitle: Text(
            installed == null
                ? 'Software version unknown'
                : 'Software version $installed',
          ),
        ),
      ),
      const SizedBox(height: 16),
      if (reason != null)
        Text(reason, style: const TextStyle(color: AppTheme.textMuted, height: 1.4)),
      if (reason == null)
        FilledButton.icon(
          onPressed: _start,
          icon: const Icon(Icons.system_update_alt),
          label: Text('Update SC-1 to ${package!.version}'),
        ),
      TextButton(onPressed: () => _backToChoose(), child: const Text('Choose another SC-1')),
    ];
  }

  List<Widget> _progress() {
    final status = _status;
    final working = _phase != _Phase.sending;
    final String text = switch (_phase) {
      _Phase.sending =>
        'Sending the update… ${(((status?.fraction ?? 0) * 100).floor())}%',
      _Phase.reconnecting => 'Reconnecting to the SC-1…',
      _ => switch (status?.state) {
        Sc1UpdateState.installing => 'Installing…',
        Sc1UpdateState.restarting => 'Restarting the SC-1…',
        _ => 'Checking the update…',
      },
    };
    return [
      LinearProgressIndicator(value: working ? null : status?.fraction),
      const SizedBox(height: 12),
      Text(text, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Text(
        working
            ? 'Please wait. The SC-1 is installing the update and restarting. Do not switch it off.'
            : 'Keep the app open and stay near the SC-1.',
        style: const TextStyle(color: AppTheme.textMuted, height: 1.4),
      ),
    ];
  }

  List<Widget> _result() {
    final outcome = _outcome!;
    final (IconData icon, Color color, String title, String message) = switch (outcome
        .result) {
      Sc1UpdateResult.success => (
        Icons.check_circle,
        AppTheme.statusOnline,
        'Update successful',
        'The SC-1 now runs ${outcome.version ?? _package?.version}.',
      ),
      Sc1UpdateResult.rolledBack => (
        Icons.history,
        AppTheme.statusWarning,
        'Update failed, previous version restored',
        '${Sc1UpdateText.forError(outcome.errorCode)}\n'
            'The SC-1 is running ${outcome.version ?? 'its previous version'} again.',
      ),
      Sc1UpdateResult.cancelled => (
        Icons.cancel_outlined,
        AppTheme.textMuted,
        'Update cancelled',
        'The SC-1 was not changed.',
      ),
      Sc1UpdateResult.failed => (
        Icons.error_outline,
        AppTheme.statusError,
        'Update failed',
        '${Sc1UpdateText.forError(outcome.errorCode)}\n'
            '${outcome.errorCode == 'timeout' ? 'Check the SC-1 and try again.' : 'The SC-1 was not changed.'}',
      ),
    };
    return [
      Icon(icon, size: 56, color: color),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(message, textAlign: TextAlign.center, style: const TextStyle(height: 1.4)),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done'),
      ),
    ];
  }
}

class _UpdateProblem implements Exception {
  final String message;
  const _UpdateProblem(this.message);
}
