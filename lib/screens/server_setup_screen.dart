import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../theme/app_theme.dart';
import '../widgets/app_shell.dart';
import '../config/api_config.dart';
import '../services/controller_discovery.dart';
import '../services/network_binding.dart';
import 'sc1_ble_setup_screen.dart';
import 'sc1_update_screen.dart';

/// Shown right after login so the app can find the client's AV controller on
/// the Wi-Fi. Controllers announce themselves on the network, so they are listed
/// here to pick from; typing the IP is the fallback.
///
/// Finding none is not a dead end. A software update goes over Bluetooth and the
/// Wi-Fi setup needs no controller either, so the app opens anyway and says which
/// tabs need the Wi-Fi (AppShell's banner). That banner opens this screen again,
/// with [returnToApp], to look for the controller once the phone is on the Wi-Fi.
class ServerSetupScreen extends StatefulWidget {
  final bool isAdmin;

  /// Opened from inside the app to find a controller: closes with `true` once
  /// connected, or `false` if cancelled, instead of opening the app again.
  final bool returnToApp;

  /// The software update screen; tests put a stand-in here.
  @visibleForTesting
  final WidgetBuilder? softwareUpdate;

  /// The main app; tests put a stand-in here.
  @visibleForTesting
  final WidgetBuilder? app;

  const ServerSetupScreen({
    super.key,
    required this.isAdmin,
    this.returnToApp = false,
    this.softwareUpdate,
    this.app,
  });

  @override
  State<ServerSetupScreen> createState() => _ServerSetupScreenState();
}

class _ServerSetupScreenState extends State<ServerSetupScreen> {
  late final TextEditingController _ipCtrl;
  String? _error;
  bool _searching = false;
  // checking → straight to the app, connected if an SC-1 answers and not if none
  // does; the list of controllers (connect) only when there are several, or
  // when this screen was opened to look for one.
  _Stage _stage = _Stage.checking;
  List<FoundController> _found = const [];

  static final _ipv4Re = RegExp(
    r'^(25[0-5]|2[0-4][0-9]|1?[0-9]{1,2})(\.(25[0-5]|2[0-4][0-9]|1?[0-9]{1,2})){3}$',
  );

  @override
  void initState() {
    super.initState();
    _ipCtrl = TextEditingController(text: ApiConfig.ip ?? '');
    _start();
  }

  // Day 2: an SC-1 that's already set up should just connect.
  Future<void> _start() async {
    // On the SC-1's hotspot (no internet) Android would otherwise use mobile
    // data for the requests below.
    await NetworkBinding.bindToWifi();
    final saved = ApiConfig.ip;
    if (saved != null && saved.isNotEmpty) {
      // rediscover() also tries the SC-1's hotspot address.
      if (await ApiConfig.responds(saved) || await ApiConfig.rediscover()) {
        return _openApp();
      }
    } else {
      // A phone that has never connected, but is on the SC-1's own Wi-Fi.
      final hotspot = await ApiConfig.reachableHotspot();
      if (hotspot != null) {
        await ApiConfig.setIp(hotspot);
        return _openApp();
      }
    }
    await _search();
    if (!mounted || _stage != _Stage.checking) return;
    if (_found.length == 1) {
      await _connect(_found.single.ip, hostname: _found.single.hostname);
      return;
    }
    if (_found.isEmpty && !widget.returnToApp) return _enterApp();
    setState(() => _stage = _Stage.connect);
  }

  // A controller answered: this phone is connected to it.
  void _openApp() {
    if (!mounted) return;
    if (widget.returnToApp) {
      Navigator.pop(context, true);
    } else {
      _enterApp();
    }
  }

  // The main app, with or without a controller.
  void _enterApp() {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: widget.app ?? (context) => AppShell(isAdmin: widget.isAdmin),
      ),
    );
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    super.dispose();
  }

  Future<void> _search({bool retryIfEmpty = true}) async {
    setState(() => _searching = true);
    final announced = await ControllerDiscovery.find();
    if (!mounted) return;
    // The first search on iOS can come back empty while the "find devices
    // on your local network" permission prompt is still up, so try once more.
    if (announced.isEmpty && retryIfEmpty) {
      return _search(retryIfEmpty: false);
    }
    // A controller announces all its addresses (cable, hotspot, the one on
    // the AV switch); list it once, at an address this phone can reach.
    final found = await ApiConfig.reachable(announced);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _found = found;
    });
  }

  Future<void> _connect(String ip, {String? hostname}) async {
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final response = await http
          .get(Uri.parse('http://$ip:${ApiConfig.port}/health'))
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200 ||
          (jsonDecode(response.body) as Map)['status'] != 'ok') {
        throw const FormatException('Controller health check failed');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _searching = false;
          _stage = _Stage.connect;
          _error =
              'Could not confirm this controller. Check your network and try again.';
        });
      }
      return;
    }
    await ApiConfig.setIp(ip, hostname: hostname);
    _openApp();
  }

  Future<void> _continueWithTypedIp() async {
    final ip = _ipCtrl.text.trim();
    if (!_ipv4Re.hasMatch(ip)) {
      setState(() => _error = 'Enter a valid IP address, e.g. 192.168.22.11');
      return;
    }
    setState(() => _error = null);
    // Keep the hostname if this IP belongs to a controller on the list, or
    // is the one already saved, so a later IP change can still be followed.
    final listed = _found.where((c) => c.ip == ip).firstOrNull;
    final hostname =
        listed?.hostname ?? (ip == ApiConfig.ip ? ApiConfig.hostname : null);
    await _connect(ip, hostname: hostname);
  }

  @override
  Widget build(BuildContext context) {
    if (_stage == _Stage.checking) return _buildChecking();
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar:
          widget.returnToApp
              ? AppBar(
                backgroundColor: AppTheme.backgroundLight,
                elevation: 0,
                foregroundColor: AppTheme.brandTextPrimary,
              )
              : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.dns_outlined,
                    color: AppTheme.brandTextMuted,
                    size: 48,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Connect to Existing SC-1',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Pick the controller on this network, or enter its IP address.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.brandTextSecondary),
                  ),
                  const SizedBox(height: 32),
                  _panel(child: _buildFoundList()),
                  const SizedBox(height: 16),
                  _panel(child: _buildManualEntry()),
                  const SizedBox(height: 16),
                  TextButton.icon(
                    onPressed: _openBluetoothSetup,
                    icon: const Icon(Icons.bluetooth, size: 18),
                    label: const Text('Set Up New SC-1 instead'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChecking() {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(color: AppTheme.accentWhite),
                const SizedBox(height: 24),
                Text(
                  'Looking for your SC-1...',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Make sure this phone is on the same Wi-Fi as your SC-1.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.brandTextSecondary),
                ),
                const SizedBox(height: 24),
                TextButton(
                  onPressed:
                      widget.returnToApp
                          ? () => Navigator.pop(context, false)
                          : _enterApp,
                  child: Text(widget.returnToApp ? 'Cancel' : 'Skip'),
                ),
                // A software update needs only Bluetooth: no need to wait for the
                // Wi-Fi search to give up first. Admin only, like Utilities.
                if (widget.isAdmin && !widget.returnToApp)
                  TextButton.icon(
                    onPressed: _openSoftwareUpdate,
                    icon: const Icon(Icons.system_update_alt, size: 18),
                    label: const Text('Update SC-1 Software (Bluetooth)'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openBluetoothSetup() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Sc1BleSetupScreen(isAdmin: widget.isAdmin),
      ),
    );
  }

  void _openSoftwareUpdate() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: widget.softwareUpdate ?? (_) => const Sc1UpdateScreen(),
      ),
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.brandBackgroundSecondary,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.brandBorder),
      ),
      child: child,
    );
  }

  Widget _buildFoundList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Controllers on this network',
                style: TextStyle(
                  color: AppTheme.brandTextPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (_searching)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.brandPrimary,
                ),
              )
            else
              IconButton(
                onPressed: () => _search(retryIfEmpty: false),
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: AppTheme.brandTextMuted,
                ),
                tooltip: 'Search again',
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_searching && _found.isEmpty)
          const Text(
            'Searching...',
            style: TextStyle(color: AppTheme.brandTextSecondary),
          )
        else if (_found.isEmpty)
          const Text(
            'No controller found. Make sure this phone is on the same Wi-Fi as your SC-1 controller, or enter its IP below.',
            style: TextStyle(color: AppTheme.brandTextSecondary, height: 1.4),
          ),
        for (final controller in _found)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Material(
              color: AppTheme.brandCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppTheme.brandBorder),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap:
                    () =>
                        _connect(controller.ip, hostname: controller.hostname),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.router_outlined,
                        color: AppTheme.brandSuccess,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              controller.label,
                              style: const TextStyle(
                                color: AppTheme.brandTextPrimary,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              controller.ip,
                              style: const TextStyle(
                                color: AppTheme.brandTextMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AppTheme.brandTextMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static OutlineInputBorder _ipBorder(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );

  Widget _buildManualEntry() {
    return Column(
      children: [
        TextField(
          controller: _ipCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          style: const TextStyle(color: AppTheme.brandTextPrimary),
          decoration: InputDecoration(
            labelText: 'Controller IP address',
            labelStyle: const TextStyle(color: AppTheme.brandTextMuted),
            hintText: '192.168.22.11',
            hintStyle: const TextStyle(color: AppTheme.brandTextMuted),
            prefixIcon: const Icon(
              Icons.wifi_tethering,
              color: AppTheme.brandTextMuted,
            ),
            filled: true,
            fillColor: AppTheme.brandCard,
            border: _ipBorder(AppTheme.brandBorderInput),
            enabledBorder: _ipBorder(AppTheme.brandBorderInput),
            focusedBorder: _ipBorder(AppTheme.brandPrimary, width: 1.6),
            errorBorder: _ipBorder(AppTheme.brandError),
            focusedErrorBorder: _ipBorder(AppTheme.brandError, width: 1.6),
            errorText: _error,
          ),
          onSubmitted: (_) => _continueWithTypedIp(),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: _continueWithTypedIp,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.brandPrimary,
              foregroundColor: AppTheme.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Continue',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
        ),
      ],
    );
  }
}

enum _Stage { checking, connect }
