import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../logic/app_state.dart';
import '../models/device_model.dart';
import '../services/database_service.dart';

class ConfigurationModule extends StatefulWidget {
  const ConfigurationModule({super.key});

  @override
  State<ConfigurationModule> createState() => _ConfigurationModuleState();
}

class _ConfigurationModuleState extends State<ConfigurationModule> {
  @override
  void initState() {
    super.initState();
    // Use postFrameCallback to ensure the dialog triggers AFTER the first build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkNewAdoption();
    });
    // Listen for tab changes as well
    AppState.instance.currentTab.addListener(_checkNewAdoption);
  }

  @override
  void dispose() {
    AppState.instance.currentTab.removeListener(_checkNewAdoption);
    super.dispose();
  }

  void _checkNewAdoption() {
    // Only proceed if the configuration tab is now active
    if (AppState.instance.currentTab.value != AppTabs.configuration) return;

    final newId = AppState.instance.lastAdoptedDeviceId;
    if (newId != null) {
      // Use postFrame to ensure any existing build cycle is complete
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          final device = _allDevices.firstWhere((d) => d.id == newId);
          _showEditDeviceDialog(device);
        } catch (e) {
          debugPrint('Auto-focus failed: Device $newId not found in registry');
        }
        AppState.instance.lastAdoptedDeviceId = null;
      });
    }
  }

  // Deep extraction of global devices
  List<Device> get _allDevices {
    final List<Device> all = [];
    all.addAll(AppState.instance.sources);
    for (var list in AppState.instance.destinationsByLocation.values) {
      all.addAll(list);
    }
    // Sort generically
    all.sort((a, b) => a.name.compareTo(b.name));
    return all;
  }

  // Decommissioning removes the device and its routes from the app, so
  // ask first.
  Future<bool> _confirmDecommission(BuildContext ctx, Device device) async {
    final confirmed = await showDialog<bool>(
      context: ctx,
      builder:
          (dialogContext) => AlertDialog(
            backgroundColor: AppTheme.backgroundLight,
            title: const Text(
              'Decommission device?',
              style: TextStyle(color: AppTheme.accentWhite),
            ),
            content: Text(
              'Are you sure you want to decommission ${device.name}? '
              'This action cannot be undone.',
              style: const TextStyle(color: AppTheme.textMuted),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: AppTheme.textMuted),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text(
                  'Decommission',
                  style: TextStyle(color: AppTheme.brandError),
                ),
              ),
            ],
          ),
    );
    return confirmed == true;
  }

  void _showEditDeviceDialog(Device device) {
    final nameCtrl = TextEditingController(text: device.name);
    // A screen with no room is stored as "Unassigned"; start the field empty
    // so the user types the room name without deleting that first.
    final locCtrl = TextEditingController(
      text: device.location == 'Unassigned' ? '' : device.location,
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder:
          (ctx) => AnimatedPadding(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: SingleChildScrollView(
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 560),
                  margin: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppTheme.backgroundLight,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppTheme.brandBorder),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x29111827),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Column(
                        children: [
                          Icon(
                            device.type == DeviceType.tx
                                ? Icons.play_arrow_rounded
                                : Icons.monitor,
                            color: AppTheme.accentWhite,
                            size: 32,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Hardware Configuration',
                            style: const TextStyle(
                              color: AppTheme.accentWhite,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Modify parameters for ${device.name}',
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 13,
                              fontWeight: FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Divider(
                            color: AppTheme.brandBorder,
                            height: 24,
                          ),
                          TextField(
                            controller: nameCtrl,
                            style: const TextStyle(
                              color: AppTheme.textMain,
                              fontSize: 15,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Alias Name',
                              labelStyle: const TextStyle(
                                color: AppTheme.textMuted,
                              ),
                              prefixIcon: const Icon(
                                Icons.abc,
                                color: AppTheme.textMuted,
                              ),
                              filled: true,
                              fillColor: AppTheme.highlightGrey,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: AppTheme.brandBorderInput,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: locCtrl,
                            style: const TextStyle(
                              color: AppTheme.textMain,
                              fontSize: 15,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Room',
                              hintText: 'e.g. Kitchen',
                              hintStyle: const TextStyle(
                                color: AppTheme.textMuted,
                              ),
                              labelStyle: const TextStyle(
                                color: AppTheme.textMuted,
                              ),
                              prefixIcon: const Icon(
                                Icons.place_outlined,
                                color: AppTheme.textMuted,
                              ),
                              filled: true,
                              fillColor: AppTheme.highlightGrey,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: AppTheme.brandBorderInput,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 12,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton(
                              onPressed: () async {
                                if (!await _confirmDecommission(ctx, device)) {
                                  return;
                                }
                                await AppState.instance.removeDevice(
                                  device.id,
                                  device.location,
                                );
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '${device.name} decommissioned',
                                        style: const TextStyle(color: AppTheme.onAccent),
                                      ),
                                      backgroundColor: AppTheme.brandError,
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                              child: const Text(
                                'DECOMMISSION',
                                style: TextStyle(
                                  color: AppTheme.brandError,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text(
                                'CANCEL',
                                style: TextStyle(
                                  color: AppTheme.textMuted,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.brandPrimary,
                                foregroundColor: AppTheme.onAccent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                elevation: 0,
                              ),
                              onPressed: () async {
                                final oldLocation = device.location;
                                final newName =
                                    nameCtrl.text.isNotEmpty
                                        ? nameCtrl.text
                                        : device.name;
                                final typedRoom = locCtrl.text.trim();
                                // "kitchen" joins the existing "Kitchen" room
                                // instead of creating a second one.
                                final existingRoom =
                                    AppState.instance.destinationsByLocation.keys
                                        .where(
                                          (k) =>
                                              k.toLowerCase() ==
                                              typedRoom.toLowerCase(),
                                        )
                                        .firstOrNull;
                                final newLocation =
                                    typedRoom.isEmpty
                                        ? device.location
                                        : (existingRoom ?? typedRoom);

                                device.name = newName;

                                // If location changed, move device to new location group
                                if (newLocation != oldLocation &&
                                    device.type != DeviceType.tx) {
                                  AppState
                                      .instance
                                      .destinationsByLocation[oldLocation]
                                      ?.remove(device);
                                  if (AppState
                                          .instance
                                          .destinationsByLocation[oldLocation]
                                          ?.isEmpty ??
                                      false) {
                                    AppState.instance.destinationsByLocation
                                        .remove(oldLocation);
                                  }
                                  AppState.instance.destinationsByLocation
                                      .putIfAbsent(newLocation, () => []);
                                  AppState
                                      .instance
                                      .destinationsByLocation[newLocation]!
                                      .add(device);
                                }
                                device.location = newLocation;

                                // Persist to DB
                                await DatabaseService.instance
                                    .saveAdoptedDevice(device);
                                if (ctx.mounted) {
                                  AppState.instance.notifyListeners();
                                  Navigator.pop(ctx);
                                }
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '${device.name} Configured',
                                        style: const TextStyle(color: AppTheme.onAccent),
                                      ),
                                      backgroundColor: AppTheme.successText,
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                              child: const Text(
                                'SAVE',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
    ).whenComplete(() {
      nameCtrl.dispose();
      locCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppState.instance.stateVersionNotifier,
      builder: (context, _, child) {
        // PROACTIVE ADOPTION CHECK:
        // Every time the global state changes, check if we need to show the naming menu.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _checkNewAdoption(),
        );

        final devices = _allDevices;
        final isMobile = MediaQuery.of(context).size.width < 700;
        final spacing = isMobile ? 12.0 : 20.0;

        return SingleChildScrollView(
          padding: EdgeInsets.all(isMobile ? 16.0 : 32.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'Configuration',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textMain,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Set an app-only display name and location. Device IPs are managed automatically.',
                style: TextStyle(color: AppTheme.textMuted),
              ),
              const SizedBox(height: 24),
              if (devices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: Text(
                      'No devices yet.\nDevices adopted in Discovery appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                    ),
                  ),
                ),
              // Cards size to their content, so long names can wrap.
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = (constraints.maxWidth / 500).ceil().clamp(
                    1,
                    4,
                  );
                  final width =
                      (constraints.maxWidth - spacing * (columns - 1)) /
                      columns;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final dev in devices)
                        SizedBox(width: width, child: _buildDeviceCard(dev)),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDeviceCard(Device dev) {
    final isTx = dev.type == DeviceType.tx;
    final isOnline = dev.status == DeviceStatus.online;
    // Pending = not confirmed by the controller yet (just opened the app).
    final isChecking = dev.status == DeviceStatus.pending;
    final typeColor = isTx ? AppTheme.typeSource : AppTheme.typeDisplay;
    final statusColor =
        isOnline
            ? AppTheme.successText
            : isChecking
            ? AppTheme.textMuted
            : AppTheme.brandError;
    final statusText =
        isOnline
            ? 'ONLINE'
            : isChecking
            ? 'CHECKING'
            : 'OFFLINE';

    // The whole card opens the editor (it used to be a tiny icon only).
    return Material(
      color: AppTheme.highlightGrey,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color:
              isOnline || isChecking
                  ? AppTheme.brandBorder
                  : AppTheme.brandError,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _showEditDeviceDialog(dev),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDeviceIcon(dev),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dev.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: AppTheme.accentWhite,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _tag(isTx ? 'TX' : 'RX', typeColor),
                        if (isTx && dev.channel != null)
                          _tag('Ch ${dev.channel}', AppTheme.warningText),
                        _tag(statusText, statusColor),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.lan_outlined,
                          size: 12,
                          color: AppTheme.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            dev.ip,
                            style: TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _miniActionButton(
                icon: Icons.tune_rounded,
                tooltip: 'Configure',
                onTap: () => _showEditDeviceDialog(dev),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildDeviceIcon(Device dev) {
    final isTx = dev.type == DeviceType.tx;
    final dotColor = switch (dev.status) {
      DeviceStatus.online => AppTheme.brandSuccess,
      DeviceStatus.pending => AppTheme.textMuted,
      _ => AppTheme.brandError,
    };

    return Stack(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: AppTheme.backgroundLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.brandBorder),
          ),
          // A play button for sources, a screen for displays.
          child: Icon(
            isTx ? Icons.play_arrow_rounded : Icons.monitor,
            color: isTx ? AppTheme.typeSource : AppTheme.typeDisplay,
            size: isTx ? 30 : 24,
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.highlightGrey, width: 2),
            ),
          ),
        ),
      ],
    );
  }

  Widget _miniActionButton({
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    return Material(
      color: Colors.transparent,
      child: Tooltip(
        message: tooltip ?? '',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppTheme.brandPrimarySoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 22, color: AppTheme.brandPrimary),
          ),
        ),
      ),
    );
  }
}
