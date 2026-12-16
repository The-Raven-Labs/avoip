import 'dart:async';
import 'package:flutter/material.dart';
import 'dart:math';
import '../theme/app_theme.dart';
import '../logic/app_state.dart';
import '../models/device_model.dart';
import '../services/device_api_service.dart';
import '../services/database_service.dart';
import '../config/api_config.dart';

// Using global DeviceType from models/device_model.dart
enum AdoptStatus { pending, adopting, adopted }

/// What to tell the installer when the SC-1 lists no Tx/Rx. The SC-1 finds
/// the boxes over the cable, not over the phone's Wi-Fi.
const String noDevicesHint =
    "The SC-1 can't see any Tx/Rx yet. Check the boxes and the SC-1 are on "
    'the same switch and powered on. After a power cut, boxes can take about '
    'a minute to appear.';

/// When the phone can't reach the SC-1 at all, that is the first thing to fix.
const String controllerUnreachableHint =
    "Can't reach the SC-1. Check this phone is on the SC-1's Wi-Fi (or the "
    'same network as the SC-1), then try again.';

class DiscoveredDevice {
  // The controller's id for this box (stable, derived from its MAC).
  final String? controllerId;
  final String name;
  final String ip;
  final String mac;
  final int signal;
  final DeviceType type;
  // Controller `preview_url` / `stream_url` for this device.
  final String? previewUrl;
  final String? streamUrl;
  // IP of the TX this RX shows, when the controller knows it.
  final String? currentTxIp;
  // Controller-managed TX channel; null until the controller has read it.
  final String? channel;
  // What an RX says it is routed to: a channel ("0032") or, if it is still
  // routed the old way, a TX IP. Null for a TX.
  final String? selected;
  AdoptStatus status;

  DiscoveredDevice({
    this.controllerId,
    required this.name,
    required this.ip,
    required this.mac,
    required this.signal,
    required this.type,
    this.previewUrl,
    this.streamUrl,
    this.currentTxIp,
    this.channel,
    this.selected,
    this.status = AdoptStatus.pending,
  });
}

class DiscoveryModule extends StatefulWidget {
  const DiscoveryModule({super.key});
  @override
  State<DiscoveryModule> createState() => _DiscoveryModuleState();
}

class _DiscoveryModuleState extends State<DiscoveryModule>
    with TickerProviderStateMixin {
  bool _isScanning = false;
  String _scanStatus = '';
  String _filterType = 'All';
  late AnimationController _pulseCtrl;
  late Animation<double> _pulseAnim;

  final List<DiscoveredDevice> _devices = [];
  // The list on screen came from the phone's last saved scan.
  bool _showingSavedScan = false;
  // Set when the controller couldn't be reached.
  String? _controllerError;

  List<DiscoveredDevice> get _filteredDevices {
    if (_filterType == 'RX') {
      return _devices.where((d) => d.type == DeviceType.rx).toList();
    }
    if (_filterType == 'TX') {
      return _devices.where((d) => d.type == DeviceType.tx).toList();
    }
    if (_filterType == 'CX') {
      return _devices.where((d) => d.type == DeviceType.cx).toList();
    }
    return _devices;
  }

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _pulseAnim = CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut);
    // Show the last scan right away, then replace it with the live list.
    _loadFromDatabase().then((_) => _refreshList());
    AppState.instance.currentTab.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (AppState.instance.currentTab.value == AppTabs.discovery) _refreshList();
  }

  // Quietly replaces the list with the controller's current one.
  Future<void> _refreshList() async {
    if (_isScanning || !ApiConfig.isConfigured) return;
    if (_devices.any((d) => d.status == AdoptStatus.adopting)) return;
    final found = await DeviceApiService.fetchDevices();
    if (!mounted || _isScanning) return;
    _applyFound(found);
  }

  void _applyFound(List<DiscoveredDevice>? found) {
    if (found == null) {
      setState(
        () =>
            _controllerError =
                "Couldn't reach the controller at ${ApiConfig.ip}.",
      );
      return;
    }
    AppState.instance.applyControllerDevices(found);
    setState(() {
      _devices
        ..clear()
        ..addAll(found);
      _restoreAdoptedStatus();
      _showingSavedScan = false;
      _controllerError = null;
    });
    _saveToDatabase(found);
  }

  // ── Load last scan results from DB on app open ─────────────────────────────
  Future<void> _loadFromDatabase() async {
    final rows = await DatabaseService.instance.loadDiscoveredDevices();
    if (!mounted || rows.isEmpty) return;

    // Build set of already-adopted device IDs (mac-based)
    final adoptedIds = {
      ...AppState.instance.sources.map((d) => d.id),
      ...AppState.instance.destinationsByLocation.values
          .expand((d) => d)
          .map((d) => d.id),
    };

    setState(() {
      _showingSavedScan = true;
      for (final row in rows) {
        final ip = row['ip'] as String;
        if (_devices.any((d) => d.ip == ip)) continue;
        final mac = row['mac'] as String;
        final deviceId = mac.replaceAll(':', '');
        _devices.add(
          DiscoveredDevice(
            name: row['name'] as String,
            ip: ip,
            mac: mac,
            signal: (row['signal'] as int?) ?? 100,
            type: DeviceType.values.firstWhere(
              (e) => e.name == (row['type'] as String),
              orElse: () => DeviceType.rx,
            ),
            status:
                adoptedIds.contains(deviceId)
                    ? AdoptStatus.adopted
                    : AdoptStatus.pending,
          ),
        );
      }
    });
  }

  // ── Mark already-adopted devices after every scan ─────────────────────────
  void _restoreAdoptedStatus() {
    final adoptedIds = {
      ...AppState.instance.sources.map((d) => d.id),
      ...AppState.instance.destinationsByLocation.values
          .expand((d) => d)
          .map((d) => d.id),
    };
    for (final device in _devices) {
      final deviceId = device.mac.replaceAll(':', '');
      if (adoptedIds.contains(deviceId)) {
        device.status = AdoptStatus.adopted;
      }
    }
  }

  // ── Save scan results to DB after every scan ───────────────────────────────
  Future<void> _saveToDatabase(List<DiscoveredDevice> devices) async {
    final maps =
        devices
            .map(
              (d) => {
                'name': d.name,
                'ip': d.ip,
                'mac': d.mac,
                'signal': d.signal,
                'type': d.type.name,
              },
            )
            .toList();
    await DatabaseService.instance.saveDiscoveredDevices(maps);
  }

  @override
  void dispose() {
    AppState.instance.currentTab.removeListener(_onTabChanged);
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _startScan() async {
    setState(() {
      _isScanning = true;
      _scanStatus = 'Searching for devices...';
    });

    // Ask the controller to look for new boxes, then list all it knows.
    // After a network change the first scan can take about 20 s while the
    // SC-1 finds the boxes itself. The list still loads if the scan fails.
    final scanError = await DeviceApiService.triggerScan();
    if (!mounted) return;
    setState(() => _scanStatus = 'Loading devices...');
    final found = await DeviceApiService.fetchDevices(
      onStatus: (status) {
        if (mounted) setState(() => _scanStatus = status);
      },
    );
    if (!mounted) return;

    final previousCount = _devices.length;
    setState(() {
      _isScanning = false;
      _scanStatus = '';
    });
    _applyFound(found);
    if (scanError != null && found != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            // 502 scan_failed: the SC-1 couldn't find any box.
            '${scanError.startsWith('scan_failed') ? 'The SC-1 found no devices on its network' : 'Network scan failed ($scanError)'}. '
            'Showing the devices it already knows.',
            style: const TextStyle(color: AppTheme.onAccent),
          ),
          backgroundColor: AppTheme.warningText,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    if (found != null) _showScanResultPopup(found, previousCount);
  }

  void _showScanResultPopup(List<DiscoveredDevice> found, int previousCount) {
    final newDevices =
        found.where((d) {
          final id = d.mac.replaceAll(':', '');
          final adoptedIds = {
            ...AppState.instance.sources.map((s) => s.id),
            ...AppState.instance.destinationsByLocation.values
                .expand((l) => l)
                .map((s) => s.id),
          };
          return !adoptedIds.contains(id);
        }).toList();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder:
          (ctx) => Container(
            padding: const EdgeInsets.all(24),
            decoration: const BoxDecoration(
              color: AppTheme.brandCard,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(top: BorderSide(color: AppTheme.brandBorder)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.brandBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                // Result icon
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color:
                        found.isEmpty
                            ? AppTheme.brandWarningBackground
                            : AppTheme.brandSuccessBackground,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    found.isEmpty
                        ? Icons.wifi_off_rounded
                        : Icons.radar_rounded,
                    color:
                        found.isEmpty
                            ? AppTheme.brandWarning
                            : AppTheme.brandSuccess,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  found.isEmpty ? 'No Devices Found' : 'Scan Complete',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textMain,
                  ),
                ),
                const SizedBox(height: 8),
                if (found.isEmpty)
                  Text(
                    noDevicesHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                  )
                else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _resultChip('${found.length} Total', AppTheme.brandInfo),
                      const SizedBox(width: 8),
                      _resultChip(
                        '${newDevices.length} New',
                        AppTheme.successText,
                      ),
                      const SizedBox(width: 8),
                      _resultChip(
                        '${found.length - newDevices.length} Adopted',
                        AppTheme.brandPrimary,
                      ),
                    ],
                  ),
                  if (newDevices.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'New Devices Found',
                        style: TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...newDevices
                        .take(3)
                        .map(
                          (d) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Icon(
                                  d.type == DeviceType.tx
                                      ? Icons.cast_rounded
                                      : Icons.monitor_rounded,
                                  size: 16,
                                  color:
                                      d.type == DeviceType.tx
                                          ? AppTheme.typeSource
                                          : AppTheme.typeDisplay,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    d.name,
                                    softWrap: true,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.textMain,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  d.ip,
                                  style: TextStyle(
                                    color: AppTheme.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    if (newDevices.length > 3)
                      Text(
                        '+${newDevices.length - 3} more',
                        style: TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandPrimary,
                      foregroundColor: AppTheme.onAccent,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Got it',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
    );
  }

  Widget _resultChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  List<DiscoveredDevice> get _pendingDevices =>
      _devices.where((d) => d.status == AdoptStatus.pending).toList();

  // Adopts all pending devices without opening Configuration for each one.
  Future<void> _adoptAll() async {
    final pending = _pendingDevices;
    setState(() {
      for (final dev in pending) {
        dev.status = AdoptStatus.adopting;
      }
    });

    for (final dev in pending) {
      await AppState.instance.adoptDevice(
        dev.mac.replaceAll(':', ''),
        dev.name,
        dev.ip,
        dev.type,
        previewUrl: dev.previewUrl,
        streamUrl: dev.streamUrl,
        channel: dev.channel,
        status: dev.signal > 0 ? DeviceStatus.online : DeviceStatus.offline,
      );
    }
    AppState.instance.lastAdoptedDeviceId = null;
    // Devices listed from the last saved scan carry no URLs yet.
    if (pending.any((d) => d.previewUrl == null)) {
      unawaited(AppState.instance.refreshDevices(minInterval: Duration.zero));
    }
    if (!mounted) return;

    setState(() {
      for (final dev in pending) {
        dev.status = AdoptStatus.adopted;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${pending.length} device${pending.length == 1 ? '' : 's'} adopted',
          style: const TextStyle(color: AppTheme.onAccent),
        ),
        backgroundColor: AppTheme.successText,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _adoptDevice(DiscoveredDevice dev) async {
    setState(() => dev.status = AdoptStatus.adopting);

    // Execute the registry adoption in AppState
    await AppState.instance.adoptDevice(
      dev.mac.replaceAll(':', ''),
      dev.name,
      dev.ip,
      dev.type,
      previewUrl: dev.previewUrl,
      streamUrl: dev.streamUrl,
      channel: dev.channel,
      status: dev.signal > 0 ? DeviceStatus.online : DeviceStatus.offline,
    );
    // Devices listed from the last saved scan carry no URLs yet.
    if (dev.previewUrl == null) {
      unawaited(AppState.instance.refreshDevices(minInterval: Duration.zero));
    }
    if (!mounted) return;

    setState(() => dev.status = AdoptStatus.adopted);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${dev.name} Adopted! Opening Hardware Config...',
          style: const TextStyle(color: AppTheme.onAccent),
        ),
        backgroundColor: AppTheme.successText,
        behavior: SnackBarBehavior.floating,
      ),
    );

    // Wait for snackbar to be seen
    await Future.delayed(const Duration(milliseconds: 800));

    if (mounted) {
      AppState.instance.currentTab.value = AppTabs.configuration;
    }
  }

  IconData _typeIcon(DeviceType type) {
    switch (type) {
      case DeviceType.rx:
        return Icons.monitor_rounded;
      case DeviceType.tx:
        return Icons.cast_rounded;
      case DeviceType.cx:
        return Icons.hub_rounded;
    }
  }

  String _typeLabel(DeviceType type) {
    switch (type) {
      case DeviceType.rx:
        return 'RX';
      case DeviceType.tx:
        return 'TX';
      case DeviceType.cx:
        return 'CX';
    }
  }

  Color _typeColor(DeviceType type) {
    switch (type) {
      case DeviceType.rx:
        return AppTheme.brandInfo;
      case DeviceType.tx:
        return AppTheme.brandPrimary;
      case DeviceType.cx:
        return AppTheme.brandWarning;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _devices.length;
    final adopted =
        _devices.where((d) => d.status == AdoptStatus.adopted).length;
    final pending = total - adopted;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ──────────────────────────────────────────────────────────
          const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'Discovery',
              maxLines: 1,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: AppTheme.textMain,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Scan the network for AVoIP hardware',
            style: TextStyle(color: AppTheme.brandTextMuted, fontSize: 14),
          ),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: _buildScanButton()),
          const SizedBox(height: 16),

          // ── WiFi Notice Banner ───────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppTheme.brandPrimarySoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.brandPrimaryLight),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.brandPrimaryLight,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.wifi_rounded,
                    color: AppTheme.brandPrimary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Connect your phone to Wi-Fi',
                        style: TextStyle(
                          color: AppTheme.brandTextPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Make sure this phone is on the same Wi-Fi as your SC-1 controller.',
                        style: TextStyle(
                          color: AppTheme.brandTextSecondary,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ── Stats Row ───────────────────────────────────────────────────────
          Row(
            children: [
              _statTile(
                Icons.devices_rounded,
                total.toString(),
                'Found',
                AppTheme.brandPrimary,
              ),
              const SizedBox(width: 10),
              _statTile(
                Icons.check_circle_rounded,
                adopted.toString(),
                'Adopted',
                AppTheme.brandSuccess,
              ),
              const SizedBox(width: 10),
              _statTile(
                Icons.pending_rounded,
                pending.toString(),
                'Pending',
                AppTheme.brandWarning,
              ),
            ],
          ),
          const SizedBox(height: 20),

          // ── Adopt every pending device in one go ────────────────────────────
          if (!_isScanning && _pendingDevices.isNotEmpty) ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _adoptAll,
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: Text('Adopt all (${_pendingDevices.length})'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.brandSuccess,
                  side: const BorderSide(color: AppTheme.brandSuccess),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],

          // ── Radar Animation + Progress (when scanning) ──────────────────────
          if (!_isScanning && (_controllerError != null || _showingSavedScan))
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _buildListNote(),
            ),
          if (_isScanning) _buildRadar(),
          if (_isScanning) const SizedBox(height: 12),
          if (_isScanning)
            Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: null, // indeterminate — scanning all IPs at once
                    minHeight: 4,
                    backgroundColor: AppTheme.brandBorder,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppTheme.brandPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _scanStatus.isEmpty ? 'Scanning network...' : _scanStatus,
                  style: TextStyle(
                    color: AppTheme.brandTextMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          if (_isScanning) const SizedBox(height: 20),

          // ── Filter Chips ─────────────────────────────────────────────────────
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children:
                  ['All', 'RX', 'TX', 'CX'].map((f) {
                    final selected = _filterType == f;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () => setState(() => _filterType = f),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color:
                                selected
                                    ? AppTheme.brandPrimary
                                    : AppTheme.brandCard,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color:
                                  selected
                                      ? AppTheme.brandPrimary
                                      : AppTheme.brandBorder,
                            ),
                          ),
                          child: Text(
                            f,
                            style: TextStyle(
                              color:
                                  selected
                                      ? AppTheme.onAccent
                                      : AppTheme.brandTextSecondary,
                              fontSize: 12,
                              fontWeight:
                                  selected
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          // ── Device List / Empty State ─────────────────────────────────────────
          if (_filteredDevices.isEmpty && !_isScanning)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppTheme.brandPrimarySoft,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.wifi_find_rounded,
                        size: 40,
                        color: AppTheme.brandPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      // Devices may exist that the TX/RX/CX filter hides.
                      _devices.isEmpty
                          ? 'No Devices Found'
                          : 'No $_filterType devices',
                      style: TextStyle(
                        color: AppTheme.brandTextPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _devices.isNotEmpty
                          ? 'Choose another filter to see the other devices.'
                          : _controllerError != null
                          ? controllerUnreachableHint
                          : noDevicesHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppTheme.brandTextMuted,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 20),
                    GestureDetector(
                      onTap: _startScan,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.brandPrimarySoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.brandPrimary.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.radar_rounded,
                              color: AppTheme.brandPrimary,
                              size: 16,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Try Again',
                              style: TextStyle(
                                color: AppTheme.brandPrimary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...List.generate(
              _filteredDevices.length,
              (i) => _buildDeviceCard(_filteredDevices[i]),
            ),
        ],
      ),
    );
  }

  // Says when the list may be out of date, and why.
  Widget _buildListNote() {
    final error = _controllerError;
    final color = error != null ? AppTheme.warningText : AppTheme.textMuted;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(
            error != null ? Icons.cloud_off_rounded : Icons.history_rounded,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error != null
                  ? '$error${_devices.isEmpty ? '' : ' Showing the last scan.'}'
                  : 'Showing the last scan. Updating...',
              style: TextStyle(color: color, fontSize: 12),
            ),
          ),
          if (error != null)
            TextButton(onPressed: _refreshList, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _buildScanButton() {
    return GestureDetector(
      onTap: _isScanning ? null : _startScan,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: _isScanning ? AppTheme.brandTextMuted : AppTheme.brandPrimary,
          borderRadius: BorderRadius.circular(14),
          boxShadow:
              _isScanning
                  ? []
                  : [
                    BoxShadow(
                      color: AppTheme.brandPrimary.withValues(alpha: 0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isScanning)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.onAccent,
                ),
              )
            else
              const Icon(
                Icons.radar_rounded,
                size: 16,
                color: AppTheme.onAccent,
              ),
            const SizedBox(width: 8),
            Text(
              _isScanning ? 'Scanning...' : 'Start Scan',
              style: TextStyle(
                color: AppTheme.onAccent,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statTile(IconData icon, String value, String label, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: AppTheme.brandCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.brandBorder),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 16, color: color),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 18,
                color: AppTheme.brandTextPrimary,
              ),
            ),
            Text(
              label,
              style: TextStyle(fontSize: 11, color: AppTheme.brandTextMuted),
              softWrap: true,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRadar() {
    return Center(
      child: AnimatedBuilder(
        animation: _pulseAnim,
        builder: (context, child) {
          return SizedBox(
            width: 150,
            height: 150,
            child: CustomPaint(painter: _RadarPainter(_pulseAnim.value)),
          );
        },
      ),
    );
  }

  Widget _buildDeviceCard(DiscoveredDevice dev) {
    final isAdopted = dev.status == AdoptStatus.adopted;
    final isAdopting = dev.status == AdoptStatus.adopting;
    // An adopted box the controller reports offline needs attention.
    // A scan saved on this phone says nothing about right now.
    final unverified = _showingSavedScan;
    final isOffline = isAdopted && !unverified && dev.signal == 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color:
            isOffline
                ? Color.alphaBlend(
                  AppTheme.brandErrorBackground,
                  AppTheme.brandCard,
                )
                : AppTheme.brandCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color:
              isOffline
                  ? AppTheme.brandError
                  : isAdopted
                  ? AppTheme.brandSuccess.withValues(alpha: 0.5)
                  : AppTheme.brandBorder,
          width: isAdopted ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // Type badge icon
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _typeColor(dev.type).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _typeIcon(dev.type),
                    color: _typeColor(dev.type),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                // Name and IP
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              dev.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: AppTheme.brandTextPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _typeColor(
                                dev.type,
                              ).withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _typeLabel(dev.type),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: _typeColor(dev.type),
                              ),
                            ),
                          ),
                          if (dev.type == DeviceType.tx &&
                              dev.channel != null) ...[
                            const SizedBox(width: 6),
                            _channelBadge(dev.channel!),
                          ],
                          if (isAdopted) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.check_circle_rounded,
                              size: 14,
                              color: AppTheme.brandSuccess,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            dev.ip,
                            style: TextStyle(
                              color: AppTheme.brandTextMuted,
                              fontSize: 12,
                            ),
                          ),
                          if (dev.type == DeviceType.cx) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.brandWarningBackground,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: AppTheme.brandWarning.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                              ),
                              child: const Text(
                                'AUTO-IP DISCOVERED',
                                style: TextStyle(
                                  color: AppTheme.warningText,
                                  fontSize: 8,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // MAC + Divider
            Row(
              children: [
                Icon(
                  Icons.memory_rounded,
                  size: 12,
                  color: AppTheme.brandTextMuted,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'MAC: ${dev.mac}',
                    style: TextStyle(
                      color: AppTheme.brandTextMuted,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Online status (as reported by the controller) + Adopt button
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color:
                            unverified
                                ? AppTheme.brandTextMuted
                                : dev.signal > 0
                                ? AppTheme.brandSuccess
                                : AppTheme.brandError,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          unverified
                              ? 'Checking...'
                              : dev.signal > 0
                              ? 'Online'
                              : 'Offline',
                          style: TextStyle(
                            color:
                                unverified
                                    ? AppTheme.brandTextMuted
                                    : dev.signal > 0
                                    ? AppTheme.brandSuccess
                                    : AppTheme.brandError,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  height: 36,
                  child:
                      isAdopted
                          ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            decoration: BoxDecoration(
                              color: (isOffline
                                      ? AppTheme.brandError
                                      : AppTheme.brandSuccess)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: (isOffline
                                        ? AppTheme.brandError
                                        : AppTheme.brandSuccess)
                                    .withValues(alpha: 0.4),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              isOffline ? 'Adopted · Offline' : 'Adopted ✓',
                              style: TextStyle(
                                color:
                                    isOffline
                                        ? AppTheme.brandError
                                        : AppTheme.successText,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          )
                          : ElevatedButton(
                            onPressed:
                                isAdopting ? null : () => _adoptDevice(dev),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.brandPrimary,
                              foregroundColor: AppTheme.onAccent,
                              disabledBackgroundColor: AppTheme.brandBorder,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              elevation: 0,
                            ),
                            child:
                                isAdopting
                                    ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppTheme.onAccent,
                                      ),
                                    )
                                    : const Text(
                                      'Adopt',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                          ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _channelBadge(String channel) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: AppTheme.brandWarningBackground,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: AppTheme.brandWarning.withValues(alpha: 0.3)),
    ),
    child: Text(
      'Ch $channel',
      style: const TextStyle(
        color: AppTheme.warningText,
        fontSize: 10,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

// ── Helpers ────────────────────────────────────────────────────────────────────

class _RadarPainter extends CustomPainter {
  final double progress;
  _RadarPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.width / 2;

    // Background circles
    for (int i = 1; i <= 3; i++) {
      canvas.drawCircle(
        center,
        maxR * i / 3,
        Paint()
          ..color = AppTheme.brandPrimary.withValues(alpha: 0.15)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    // Sweeping arc
    final sweepPaint =
        Paint()
          ..shader = SweepGradient(
            colors: [
              Colors.transparent,
              AppTheme.brandPrimary.withValues(alpha: 0.4),
            ],
            startAngle: -pi / 2,
            endAngle: -pi / 2 + 2 * pi * progress,
          ).createShader(Rect.fromCircle(center: center, radius: maxR))
          ..style = PaintingStyle.fill;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: maxR),
      -pi / 2,
      2 * pi * progress,
      true,
      sweepPaint,
    );

    // Center dot
    canvas.drawCircle(center, 4, Paint()..color = AppTheme.brandPrimary);

    // Pulsing dot at edge of sweep
    final angle = -pi / 2 + 2 * pi * progress;
    final dotPos = Offset(
      center.dx + maxR * cos(angle),
      center.dy + maxR * sin(angle),
    );
    canvas.drawCircle(
      dotPos,
      4,
      Paint()..color = AppTheme.brandPrimary.withValues(alpha: 0.8),
    );
  }

  @override
  bool shouldRepaint(_RadarPainter old) => old.progress != progress;
}
