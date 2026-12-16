import 'dart:async';
import 'package:flutter/material.dart';
import '../logic/app_state.dart';
import '../theme/app_theme.dart';
import '../modules/operate_module.dart';
import '../modules/discovery_module.dart';
import '../modules/configuration_module.dart';
import '../modules/snapshots_module.dart';
import '../modules/help_module.dart';
import '../modules/users_module.dart';
import '../modules/utilities_module.dart';
import '../screens/login_screen.dart';
import '../config/api_config.dart';
import '../config/session.dart';
import '../screens/server_setup_screen.dart';
import '../screens/sc1_update_screen.dart';
import '../services/network_binding.dart';
import 'no_controller_banner.dart';

class AppShell extends StatefulWidget {
  final bool isAdmin;
  const AppShell({super.key, required this.isAdmin});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  // Controller device ids (and so preview URLs) change when it restarts, so
  // the device list is reloaded on screen open, on resume and on this timer.
  // Also the heartbeat that keeps each box's Online/Offline status current.
  static const Duration _deviceRefreshInterval = Duration(seconds: 10);

  int _selectedIndex = 0;
  Timer? _deviceRefreshTimer;
  StreamSubscription<AppAlert>? _alertSub;
  bool _retrying = false;

  // 'id' is what AppState.currentTab holds (see AppTabs).
  final List<Map<String, dynamic>> _allNavItems = [
    {
      'id': AppTabs.discovery,
      'icon': Icons.manage_search_outlined,
      'label': 'Discovery',
      'adminOnly': true,
      'module': const DiscoveryModule(),
    },
    {
      'id': AppTabs.configuration,
      'icon': Icons.settings_outlined,
      'label': 'Configuration',
      'adminOnly': true,
      'module': const ConfigurationModule(),
    },
    {
      'id': AppTabs.operate,
      'icon': Icons.settings_input_component_outlined,
      'label': 'Operate',
      'module': const OperateModule(),
    },
    {
      'id': AppTabs.snapshots,
      'icon': Icons.camera_alt_outlined,
      'label': 'Snapshots',
      'module': const SnapshotsModule(),
    },
    {
      'id': AppTabs.users,
      'icon': Icons.people_outline_rounded,
      'label': 'User Management',
      'adminOnly': true,
      'module': const UsersModule(),
    },
    {
      'id': AppTabs.utilities,
      'icon': Icons.layers_outlined,
      'label': 'Utilities',
      'adminOnly': true,
      'module': const UtilitiesModule(),
    },
    {
      'id': AppTabs.help,
      'icon': Icons.help_outline,
      'label': 'Help & Support',
      'module': const HelpModule(),
    },
  ];

  List<Map<String, dynamic>> get _visibleItems =>
      widget.isAdmin
          ? _allNavItems
          : _allNavItems.where((item) => item['adminOnly'] != true).toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Admins start in Discovery until a device is adopted; then, like
    // everyone else, in Operate.
    final hasDevices =
        AppState.instance.sources.isNotEmpty ||
        AppState.instance.destinationsByLocation.isNotEmpty;
    // With no controller yet the first job is the Bluetooth update, which is in
    // Utilities; Discovery would only say there is nothing to scan.
    final startTab =
        !ApiConfig.isConfigured && widget.isAdmin
            ? AppTabs.utilities
            : widget.isAdmin && !hasDevices
            ? AppTabs.discovery
            : AppTabs.operate;
    _selectedIndex = _visibleItems.indexWhere((i) => i['id'] == startTab);
    AppState.instance.currentTab.value = startTab;
    AppState.instance.currentTab.addListener(_syncTabIndex);
    _refreshDevices();
    _alertSub = AppState.instance.alerts.listen(_showAlert);
    _deviceRefreshTimer = Timer.periodic(_deviceRefreshInterval, (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refreshDevices();
      }
    });
  }

  // Android only: keeps the app's traffic on Wi-Fi when that Wi-Fi has no
  // internet (the SC-1's hotspot). Done before every refresh because the
  // binding follows one Wi-Fi network, and the phone may have changed it.
  Future<void> _refreshDevices() async {
    await NetworkBinding.bindToWifi();
    await AppState.instance.refreshDevices();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshDevices();
  }

  // Tab changes go through the shared notifier so it always matches the
  // visible tab (Discovery uses it to jump to Configuration after adopting).
  // Alerts about the SC-1 or a box dropping off (or coming back).
  void _showAlert(AppAlert alert) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        backgroundColor:
            alert.isError ? AppTheme.brandError : AppTheme.successText,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: alert.isError ? 10 : 4),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  alert.isError
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_outline,
                  color: AppTheme.onAccent,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    alert.title,
                    style: const TextStyle(
                      color: AppTheme.onAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            if (alert.detail != null)
              Padding(
                padding: const EdgeInsets.only(left: 30, top: 4),
                child: Text(
                  alert.detail!,
                  style: const TextStyle(color: AppTheme.onAccent, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // From the "not connected" banner: look for the controller on the Wi-Fi. When one
  // is found the tabs are built again, so each one loads from it.
  Future<void> _findController() async {
    final connected = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder:
            (_) =>
                ServerSetupScreen(isAdmin: widget.isAdmin, returnToApp: true),
      ),
    );
    if (connected != true || !mounted) return;
    setState(() {});
    unawaited(AppState.instance.refreshDevices(minInterval: Duration.zero));
  }

  void _openSoftwareUpdate() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const Sc1UpdateScreen()));
  }

  Future<void> _retryNow() async {
    setState(() => _retrying = true);
    await AppState.instance.refreshDevices(minInterval: Duration.zero);
    if (mounted) setState(() => _retrying = false);
  }

  // Shown above every tab while the SC-1 can't be reached.
  Widget _buildLinkBanner() {
    return ValueListenableBuilder<ControllerLink>(
      valueListenable: AppState.instance.controllerLink,
      builder: (context, link, _) {
        if (link != ControllerLink.lost) return const SizedBox.shrink();
        final last = AppState.instance.lastControllerContact;
        final lastText =
            last == null
                ? 'Not reached since the app opened.'
                : 'Last connected at '
                    '${last.hour.toString().padLeft(2, '0')}:'
                    '${last.minute.toString().padLeft(2, '0')}.';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          color: AppTheme.brandError,
          child: Row(
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                color: AppTheme.onAccent,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'SC-1 not responding',
                      style: TextStyle(
                        color: AppTheme.onAccent,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '$lastText Devices show as offline.',
                      style: const TextStyle(
                        color: AppTheme.onAccent,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              // The controller may not be installed yet (a new SC-1) or may have
              // stopped: a Bluetooth update is how it gets (back) there.
              if (widget.isAdmin)
                TextButton(
                  onPressed: _openSoftwareUpdate,
                  style: TextButton.styleFrom(foregroundColor: AppTheme.onAccent),
                  child: const Text('Bluetooth update'),
                ),
              _retrying
                  ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.onAccent,
                      ),
                    ),
                  )
                  : TextButton(
                    onPressed: _retryNow,
                    style: TextButton.styleFrom(foregroundColor: AppTheme.onAccent),
                    child: const Text('Retry'),
                  ),
            ],
          ),
        );
      },
    );
  }

  void _selectTab(int index) {
    AppState.instance.currentTab.value = _visibleItems[index]['id'] as String;
  }

  void _syncTabIndex() {
    if (!mounted) return;
    final index = _visibleItems.indexWhere(
      (i) => i['id'] == AppState.instance.currentTab.value,
    );
    if (index < 0) return;
    setState(() => _selectedIndex = index);
    AppState.instance.refreshDevices();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deviceRefreshTimer?.cancel();
    _alertSub?.cancel();
    AppState.instance.currentTab.removeListener(_syncTabIndex);
    // Leaving the controller (logout): let Android choose networks again.
    NetworkBinding.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visibleItems = _visibleItems;
    if (_selectedIndex < 0 || _selectedIndex >= visibleItems.length) {
      _selectedIndex = 0;
    }

    final isMobile = MediaQuery.of(context).size.width < 600;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        toolbarHeight: isMobile ? 60 : 70,
        backgroundColor: AppTheme.backgroundLight,
        elevation: 0,
        title: Row(
          children: [
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Authentic AV',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.brandTextMuted,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 12,
                        color: AppTheme.brandTextMuted,
                      ),
                    ],
                  ),
                  // Shrinks to fit rather than cutting the name ("Configurati...").
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      visibleItems[_selectedIndex]['label'],
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 17,
                        color: AppTheme.accentWhite,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.isAdmin
                    ? Icons.admin_panel_settings_outlined
                    : Icons.person_outline,
                color: AppTheme.accentWhite,
                size: 18,
              ),
              if (!isMobile) ...[
                const SizedBox(width: 6),
                Text(
                  widget.isAdmin ? 'Admin' : 'User',
                  style: const TextStyle(
                    color: AppTheme.accentWhite,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(width: 12),
              IconButton(
                icon: const Icon(
                  Icons.logout_outlined,
                  color: AppTheme.accentWhite,
                  size: 20,
                ),
                tooltip: 'Logout',
                onPressed: () {
                  // Logging out also ends "Remember me".
                  Session.forget();
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const LoginScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ), // closes AppBar
      drawer: Drawer(
        backgroundColor: AppTheme.backgroundLight,
        child: Column(
          children: [
            const SizedBox(height: 60),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 82,
                          height: 82,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppTheme.brandCard,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTheme.brandBorder),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x14111827),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Image(
                            image: AssetImage(
                              'assets/images/auth.av_icon_v2.png',
                            ),
                            fit: BoxFit.contain,
                          ),
                        ),
                        const SizedBox(width: 16),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Authentic AV',
                                style: TextStyle(
                                  color: AppTheme.brandTextPrimary,
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              SizedBox(height: 8),
                              Text(
                                'E X P E R I E N C E   C O N T R O L',
                                style: TextStyle(
                                  color: AppTheme.brandTextMuted,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Divider(color: AppTheme.brandBorder, height: 1),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: visibleItems.length,
                itemBuilder: (context, index) {
                  final item = visibleItems[index];
                  final isSelected = _selectedIndex == index;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    dense: true,
                    leading: Icon(
                      item['icon'] as IconData,
                      size: 20,
                      color:
                          isSelected
                              ? AppTheme.accentWhite
                              : AppTheme.textMuted,
                    ),
                    title: Text(
                      item['label'] as String,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w400,
                        color:
                            isSelected
                                ? AppTheme.accentWhite
                                : AppTheme.textMuted,
                      ),
                    ),
                    selected: isSelected,
                    selectedTileColor: AppTheme.brandPrimarySoft,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    style: ListTileStyle.drawer,
                    onTap: () {
                      _selectTab(index);
                      Navigator.pop(context);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (!ApiConfig.isConfigured)
            NoControllerBanner(
              onFind: _findController,
              onUpdate: widget.isAdmin ? _openSoftwareUpdate : null,
            ),
          _buildLinkBanner(),
          Expanded(
            child: IndexedStack(
              index: _selectedIndex,
              children: [
                // Hidden tabs keep their state but stop tickers and preview
                // polling. The key makes each tab start over when the phone
                // gets connected to a controller, so it loads from it.
                for (int i = 0; i < visibleItems.length; i++)
                  TickerMode(
                    enabled: i == _selectedIndex,
                    child: KeyedSubtree(
                      key: ValueKey(
                        '${visibleItems[i]['id']}:${ApiConfig.isConfigured}',
                      ),
                      child: visibleItems[i]['module'] as Widget,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
