import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../models/device_model.dart';
import '../logic/app_state.dart';
import '../screens/live_view_screen.dart';
import '../widgets/device_preview.dart';
import '../widgets/routing_sheets.dart';
import '../services/snapshot_service.dart';
import 'snapshots_module.dart';

class OperateModule extends StatefulWidget {
  const OperateModule({super.key});

  @override
  State<OperateModule> createState() => _OperateModuleState();
}

enum _StatusFilter { all, online, offline, idle }

enum _MenuAction {
  largeGrid,
  compactGrid,
  list,
  snapshots,
  quickSave,
  recallLast,
}

// Colours that only this screen needs. Everything else comes from AppTheme.
//
// Sources (Tx) are purple and screens (Rx) are blue, the app-wide rule in
// AppTheme.typeSource / typeDisplay, so the two are told apart at a glance. The video area is dark slate, never pure black,
// so a frame sits softly in a light page.
const Color _videoBackdrop = Color(0xFF0F172A);
const Color _sourceAccent = AppTheme.typeSource;
const Color _sourceAccentSoft = AppTheme.brandPrimarySoft;
const Color _screenAccent = AppTheme.typeDisplay;

class _OperateModuleState extends State<OperateModule> {
  // More screens than this, in more than one room: the rooms start collapsed,
  // so the page is a short list of rooms to pick from.
  static const int _autoCollapseOver = 30;
  // Large system text is honoured up to here; beyond it the tiles stop fitting.
  static const double _maxTextScale = 1.3;

  ViewMode _viewMode = ViewMode.largeGrid;
  bool _isSourcesView = false;

  Map<String, String?> get _activeRoutes => AppState.instance.activeRoutes;
  List<Device> get _sources => AppState.instance.sources;
  Map<String, List<Device>> get _destinationsByLocation =>
      AppState.instance.destinationsByLocation;

  final Map<String, bool> _expandedLocations = {};
  String? _selectedDestinationId;

  final TextEditingController _search = TextEditingController();
  String _query = '';
  _StatusFilter _filter = _StatusFilter.all;

  // Built once per rebuild, so a tile never scans every source or route.
  Map<String, Device> _sourcesById = {};
  Map<String, int> _routedCounts = {};

  List<Device> get _allDestinations =>
      _destinationsByLocation.values.expand((d) => d).toList();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reindex() {
    _sourcesById = {for (final s in _sources) s.id: s};
    final counts = <String, int>{};
    for (final sourceId in _activeRoutes.values) {
      if (sourceId != null) counts[sourceId] = (counts[sourceId] ?? 0) + 1;
    }
    _routedCounts = counts;
  }

  // A screen the user never put in a room is stored as "Unassigned"; people
  // read that as jargon, so it is shown as "No room".
  static String _roomLabel(String location) =>
      location == 'Unassigned' ? 'No room' : location;

  bool get _filtering =>
      _query.trim().isNotEmpty || _filter != _StatusFilter.all;

  bool _matchesQuery(Device d) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final routed = _isSourcesView ? null : _routedSource(d);
    return d.name.toLowerCase().contains(q) ||
        d.ip.toLowerCase().contains(q) ||
        _roomLabel(d.location).toLowerCase().contains(q) ||
        (routed?.name.toLowerCase().contains(q) ?? false);
  }

  // A screen showing no source, or a source no screen is showing.
  bool _isIdle(Device d) =>
      _isSourcesView
          ? (_routedCounts[d.id] ?? 0) == 0
          : _routedSource(d) == null;

  bool _matchesStatus(Device d) => switch (_filter) {
    _StatusFilter.all => true,
    _StatusFilter.online => d.status != DeviceStatus.offline,
    _StatusFilter.offline => d.status == DeviceStatus.offline,
    _StatusFilter.idle => _isIdle(d),
  };

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: media.textScaler.clamp(maxScaleFactor: _maxTextScale),
      ),
      child: ValueListenableBuilder<int>(
        valueListenable: AppState.instance.stateVersionNotifier,
        builder: (context, _, child) {
          _reindex();
          final isMobile = MediaQuery.of(context).size.width < 600;
          final everything = _isSourcesView ? _sources : _allDestinations;
          final pool = everything.where(_matchesQuery).toList();
          return Column(
            children: [
              _buildToolbar(pool),
              Expanded(
                // Slivers build only the tiles on (or just off) the screen, so
                // 100 or 1000 screens scroll as smoothly as 10.
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        isMobile ? 12 : 20,
                        isMobile ? 8 : 12,
                        isMobile ? 12 : 20,
                        isMobile ? 12 : 20,
                      ),
                      sliver:
                          _isSourcesView
                              ? _buildSourcesSliver(pool, isMobile)
                              : _buildDestinationsSliver(isMobile),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------- toolbar

  // Two slim rows: search, filter and the menu; then Screens/Sources and how
  // many are up. The page title is already in the app bar above.
  Widget _buildToolbar(List<Device> pool) {
    final offline = pool.where((d) => d.status == DeviceStatus.offline).length;
    final online = pool.length - offline;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: const BoxDecoration(
        color: AppTheme.backgroundLight,
        border: Border(bottom: BorderSide(color: AppTheme.brandBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _buildSearchField()),
              const SizedBox(width: 4),
              _buildFilterButton(pool),
              _buildMenuButton(),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            // Wraps, so large text moves the summary to its own line instead
            // of cutting it off with "...".
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                _buildScopeToggle(),
                if (pool.isNotEmpty)
                  Text(
                    '$online online · $offline offline',
                    style: const TextStyle(
                      color: AppTheme.brandTextMuted,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    const radius = BorderRadius.all(Radius.circular(12));
    return TextField(
      controller: _search,
      onChanged: (value) => setState(() => _query = value),
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: 14, color: AppTheme.brandTextPrimary),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: AppTheme.highlightGrey,
        hintText: 'Search',
        hintStyle: const TextStyle(color: AppTheme.brandTextMuted),
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 20,
          color: AppTheme.brandTextMuted,
        ),
        suffixIcon:
            _query.isEmpty
                ? null
                : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: 'Clear search',
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                  },
                ),
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        border: const OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide.none,
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: AppTheme.brandBorder),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: AppTheme.brandPrimary, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildFilterButton(List<Device> pool) {
    final active = _filter != _StatusFilter.all;
    return IconButton(
      tooltip: 'Filter',
      onPressed: () => _showFilterSheet(pool),
      color: active ? AppTheme.brandPrimary : AppTheme.brandTextSecondary,
      icon: Badge(
        isLabelVisible: active,
        smallSize: 8,
        backgroundColor: AppTheme.brandPrimary,
        child: const Icon(Icons.filter_list_rounded),
      ),
    );
  }

  Future<void> _showFilterSheet(List<Device> pool) {
    final offline = pool.where((d) => d.status == DeviceStatus.offline).length;
    final idle = pool.where(_isIdle).length;

    Widget option(_StatusFilter value, String label, int count, IconData icon) {
      final selected = _filter == value;
      return ListTile(
        leading: Icon(
          icon,
          color: selected ? AppTheme.brandPrimary : AppTheme.brandTextMuted,
        ),
        title: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppTheme.brandPrimary : AppTheme.brandTextPrimary,
          ),
        ),
        trailing: Text(
          '$count',
          style: const TextStyle(
            color: AppTheme.brandTextMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        selected: selected,
        onTap: () {
          setState(() => _filter = value);
          Navigator.pop(context);
        },
      );
    }

    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.backgroundLight,
      showDragHandle: true,
      builder:
          (sheetContext) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text(
                    _isSourcesView ? 'Show sources' : 'Show screens',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandTextPrimary,
                    ),
                  ),
                ),
                option(
                  _StatusFilter.all,
                  'All',
                  pool.length,
                  Icons.apps_rounded,
                ),
                option(
                  _StatusFilter.online,
                  'Online',
                  pool.length - offline,
                  Icons.check_circle_outline_rounded,
                ),
                option(
                  _StatusFilter.offline,
                  'Offline',
                  offline,
                  Icons.power_off_outlined,
                ),
                option(
                  _StatusFilter.idle,
                  _isSourcesView ? 'Not in use' : 'No source',
                  idle,
                  Icons.hide_source_rounded,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
    );
  }

  Widget _buildMenuButton() {
    PopupMenuItem<_MenuAction> item(
      _MenuAction value,
      IconData icon,
      String label,
    ) {
      return PopupMenuItem<_MenuAction>(
        value: value,
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppTheme.brandTextSecondary),
            const SizedBox(width: 12),
            Flexible(child: Text(label)),
          ],
        ),
      );
    }

    CheckedPopupMenuItem<_MenuAction> layout(
      _MenuAction value,
      ViewMode mode,
      String label,
    ) {
      return CheckedPopupMenuItem<_MenuAction>(
        value: value,
        checked: _viewMode == mode,
        child: Text(label),
      );
    }

    return PopupMenuButton<_MenuAction>(
      tooltip: 'Layout and more',
      icon: const Icon(
        Icons.more_vert_rounded,
        color: AppTheme.brandTextSecondary,
      ),
      color: AppTheme.backgroundLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: _onMenu,
      itemBuilder:
          (context) => [
            layout(_MenuAction.largeGrid, ViewMode.largeGrid, 'Large grid'),
            layout(
              _MenuAction.compactGrid,
              ViewMode.compactGrid,
              'Compact grid',
            ),
            layout(_MenuAction.list, ViewMode.list, 'List'),
            const PopupMenuDivider(),
            item(
              _MenuAction.snapshots,
              Icons.auto_awesome_motion_rounded,
              'Snapshots',
            ),
            item(_MenuAction.quickSave, Icons.save_outlined, 'Quick save'),
            item(_MenuAction.recallLast, Icons.history_rounded, 'Recall last'),
          ],
    );
  }

  void _onMenu(_MenuAction action) {
    switch (action) {
      case _MenuAction.largeGrid:
        setState(() => _viewMode = ViewMode.largeGrid);
      case _MenuAction.compactGrid:
        setState(() => _viewMode = ViewMode.compactGrid);
      case _MenuAction.list:
        setState(() => _viewMode = ViewMode.list);
      case _MenuAction.snapshots:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const SnapshotsModule(showAppBar: true),
          ),
        );
      case _MenuAction.quickSave:
        _quickSave();
      case _MenuAction.recallLast:
        _recallLatest();
    }
  }

  Widget _buildScopeToggle() {
    // Scales down on a very narrow phone with large text instead of
    // overflowing; at normal sizes it is untouched.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppTheme.highlightGrey,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.brandBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _scopeOption(false, 'Screens', Icons.monitor_rounded),
            _scopeOption(true, 'Sources', Icons.cast_rounded),
          ],
        ),
      ),
    );
  }

  Widget _scopeOption(bool sources, String label, IconData icon) {
    final selected = _isSourcesView == sources;
    return InkWell(
      onTap: () => setState(() => _isSourcesView = sources),
      borderRadius: BorderRadius.circular(9),
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? AppTheme.brandPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? Colors.white : AppTheme.brandTextSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : AppTheme.brandTextSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------------- quick actions

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppTheme.warningText : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Saves every screen's current source as a snapshot on the controller.
  Future<void> _quickSave() async {
    final displays = _allDestinations;
    final routes = AppState.instance.currentSnapshotRoutes(displays);
    if (routes.isEmpty) {
      _toast('Route a source to a screen first.', error: true);
      return;
    }
    final now = DateTime.now();
    final name =
        'Quick Save ${now.hour}:${now.minute.toString().padLeft(2, '0')}';
    try {
      await AppState.instance.createSnapshot(
        name: name,
        scope: routes.length == displays.length ? 'global' : 'exclusive',
        routes: routes,
      );
      _toast('Snapshot saved: $name');
    } on ControllerApiException catch (e) {
      _toast(e.message, error: true);
    }
  }

  // Recalls the newest snapshot on the controller.
  Future<void> _recallLatest() async {
    final messenger = ScaffoldMessenger.of(context);
    await AppState.instance.loadSnapshots();
    final error = AppState.instance.snapshotsError;
    if (error != null) {
      _toast(error.message, error: true);
      return;
    }
    final snapshots = [...AppState.instance.snapshots];
    if (snapshots.isEmpty) {
      _toast('No snapshots saved yet.', error: true);
      return;
    }
    snapshots.sort(
      (a, b) =>
          (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)),
    );
    await recallSnapshot(messenger, snapshots.last);
  }

  // ----------------------------------------------------------------- slivers

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _filter = _StatusFilter.all;
    });
  }

  Widget _noMatches() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Nothing matches.',
              style: TextStyle(color: AppTheme.brandTextMuted, fontSize: 14),
            ),
            TextButton(
              onPressed: _clearFilters,
              child: const Text('Clear search and filters'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Text(
          '$title\nDevices adopted in Discovery appear here.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppTheme.brandTextMuted, fontSize: 14),
        ),
      ),
    );
  }

  Widget _buildDestinationsSliver(bool isMobile) {
    final groups = _destinationsByLocation;
    if (groups.isEmpty) {
      return SliverToBoxAdapter(child: _emptyState('No screens yet.'));
    }
    final totalScreens = _allDestinations.length;
    final slivers = <Widget>[];
    // Rooms read A-Z ("Room 2" before "Room 10"); screens with no room last.
    final ordered = groups.entries.toList()
      ..sort((x, y) => compareRoomNames(x.key, y.key));
    for (final entry in ordered) {
      final shown =
          entry.value
              .where((d) => _matchesQuery(d) && _matchesStatus(d))
              .toList();
      if (shown.isEmpty) continue;
      slivers.add(
        _buildLocationGroup(
          entry.key,
          entry.value.length,
          entry.value.where((d) => d.status == DeviceStatus.offline).length,
          shown,
          groups.length,
          totalScreens,
          isMobile,
        ),
      );
    }
    if (slivers.isEmpty) return SliverToBoxAdapter(child: _noMatches());
    return SliverMainAxisGroup(slivers: slivers);
  }

  Widget _buildLocationGroup(
    String location,
    int totalInLocation,
    int offlineInLocation,
    List<Device> devices,
    int groupCount,
    int totalScreens,
    bool isMobile,
  ) {
    // Searching opens every room that has a match; otherwise a big site
    // starts collapsed. A tap on the header always wins.
    final defaultExpanded =
        _filtering || !(groupCount > 1 && totalScreens > _autoCollapseOver);
    final isExpanded = _expandedLocations[location] ?? defaultExpanded;

    return SliverMainAxisGroup(
      slivers: [
        PinnedHeaderSliver(
          child: _buildGroupHeader(
            location,
            totalInLocation,
            devices.length,
            isExpanded,
            offlineInLocation,
          ),
        ),
        if (isExpanded)
          SliverPadding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            sliver:
                _viewMode != ViewMode.list
                    ? SliverGrid(
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent:
                            _viewMode == ViewMode.largeGrid ? 260 : 160,
                        crossAxisSpacing: isMobile ? 12 : 16,
                        mainAxisSpacing: isMobile ? 12 : 16,
                        mainAxisExtent:
                            _viewMode == ViewMode.largeGrid ? 208 : 184,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (ctx, i) => _buildGridCard(devices[i]),
                        childCount: devices.length,
                        addAutomaticKeepAlives: false,
                      ),
                    )
                    : SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (ctx, i) => _buildListCard(devices[i]),
                        childCount: devices.length,
                        addAutomaticKeepAlives: false,
                      ),
                    ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }

  // Stays at the top of the screen while its room scrolls past, so on a long
  // list you always see which room you are in.
  Widget _buildGroupHeader(
    String location,
    int total,
    int shown,
    bool isExpanded,
    int offline,
  ) {
    final count =
        shown == total
            ? '$total screen${total == 1 ? '' : 's'}'
            : '$shown of $total';
    return ColoredBox(
      color: AppTheme.backgroundLight,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppTheme.highlightGrey,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppTheme.brandBorder),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap:
                () =>
                    setState(() => _expandedLocations[location] = !isExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    location == 'Unassigned'
                        ? Icons.help_outline_rounded
                        : Icons.meeting_room_outlined,
                    size: 18,
                    color: AppTheme.brandTextSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    // Wraps, so a long room name or large text moves the
                    // chips to the next line instead of being cut off.
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          _roomLabel(location),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: AppTheme.brandTextPrimary,
                          ),
                        ),
                        _roomChip(
                          count,
                          AppTheme.brandPrimarySoft,
                          AppTheme.brandPrimary,
                        ),
                        if (offline > 0)
                          _roomChip(
                            '$offline offline',
                            AppTheme.brandErrorBackground,
                            AppTheme.brandError,
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: AppTheme.brandTextMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _roomChip(String text, Color background, Color foreground) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 11,
          color: foreground,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- sources

  Widget _buildSourcesSliver(List<Device> pool, bool isMobile) {
    if (_sources.isEmpty) {
      return SliverToBoxAdapter(child: _emptyState('No sources yet.'));
    }
    final shown = pool.where(_matchesStatus).toList();
    if (shown.isEmpty) return SliverToBoxAdapter(child: _noMatches());
    return SliverGrid(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 400,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 96,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, index) => _buildSourceCard(shown[index]),
        childCount: shown.length,
        addAutomaticKeepAlives: false,
      ),
    );
  }

  Widget _buildSourceCard(Device source) {
    final routedCount = _routedCounts[source.id] ?? 0;
    final inUse = routedCount > 0;

    return Material(
      color: AppTheme.brandCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppTheme.brandBorder),
      ),
      child: InkWell(
        onTap: () => showDisplayPicker(context, source),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              // A purple outline marks a source; screens use blue.
              Container(
                width: 88,
                height: 52,
                decoration: BoxDecoration(
                  color: _sourceAccentSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _sourceAccent, width: 2),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child:
                      source.previewUrl != null
                          ? ColoredBox(
                            color: _videoBackdrop,
                            child: PolledPreview(
                              key: ValueKey(source.id),
                              url: source.previewUrl!,
                              deviceOffline:
                                  source.status == DeviceStatus.offline,
                            ),
                          )
                          : const Center(
                            child: Icon(
                              Icons.cast_rounded,
                              color: _sourceAccent,
                            ),
                          ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        _statusDot(source.status),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: AppTheme.brandTextPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      source.ip,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.brandTextMuted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        _pill(
                          'SOURCE',
                          background: _sourceAccentSoft,
                          foreground: _sourceAccent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: _pill(
                            '$routedCount Active',
                            background:
                                inUse
                                    ? AppTheme.brandSuccessBackground
                                    : AppTheme.brandBackgroundSecondary,
                            foreground:
                                inUse
                                    ? AppTheme.brandSuccess
                                    : AppTheme.brandTextMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(
    String text, {
    required Color background,
    required Color foreground,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: foreground,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  // Green online, amber while it needs attention, red offline.
  Widget _statusDot(DeviceStatus status) {
    final color = switch (status) {
      DeviceStatus.online => AppTheme.statusOnline,
      DeviceStatus.offline => AppTheme.statusError,
      DeviceStatus.pending || DeviceStatus.warning => AppTheme.brandWarning,
    };
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  // ------------------------------------------------------------------ routes

  // The source [dest] is showing. None if its route points at a source that
  // is no longer on the network, even if the app still remembers one.
  Device? _routedSource(Device dest) {
    if (dest.staleRoute) return null;
    final sourceId = _activeRoutes[dest.id];
    if (sourceId == null) return null;
    return _sourcesById[sourceId];
  }

  static const String _staleRouteText =
      "Routed to a source that's no longer on the network – choose a source "
      'again';

  // A line under the source name: the channel the screen is routed by, or
  // why its route shows nothing. Null when there is nothing to add.
  Widget? _routeNote(Device dest, {required double fontSize}) {
    if (dest.staleRoute) {
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          _staleRouteText,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: AppTheme.warningText, fontSize: fontSize),
        ),
      );
    }
    final channel = dest.routeChannel;
    if (channel == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Text(
        'by channel $channel',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: AppTheme.brandTextMuted, fontSize: fontSize),
      ),
    );
  }

  void _toggleSelected(Device dest) {
    setState(() {
      _selectedDestinationId =
          _selectedDestinationId == dest.id ? null : dest.id;
    });
  }

  Widget _selectSourceButton(Device dest, {required bool compact}) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: () => _pickSource(dest),
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.brandPrimary,
          foregroundColor: Colors.white,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text(
          'Select Source',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: compact ? 11 : 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------- cards

  Widget _buildGridCard(Device dest) {
    final activeSource = _routedSource(dest);
    final compact = _viewMode == ViewMode.compactGrid;
    final note = _routeNote(dest, fontSize: compact ? 10 : 11);
    final isSelected = _selectedDestinationId == dest.id;
    final routed = activeSource != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => _showDeleteDeviceDialog(dest),
      onTap: () => _toggleSelected(dest),
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.brandCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? _screenAccent : AppTheme.brandBorder,
            width: isSelected ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color:
                  isSelected
                      ? _screenAccent.withValues(alpha: 0.18)
                      : const Color(0x14111827),
              blurRadius: isSelected ? 16 : 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Column(
            children: [
              Expanded(
                child: ColoredBox(
                  color: _videoBackdrop,
                  child: _buildVideoPreview(dest, activeSource),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 8 : 12,
                  8,
                  compact ? 8 : 12,
                  8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _statusDot(dest.status),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            dest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.brandTextPrimary,
                              fontSize: compact ? 12 : 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.cast_connected_rounded,
                          size: compact ? 11 : 12,
                          color:
                              routed ? _sourceAccent : AppTheme.brandTextMuted,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            activeSource?.name ?? 'None',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color:
                                  routed
                                      ? _sourceAccent
                                      : AppTheme.brandTextMuted,
                              fontSize: compact ? 11 : 12,
                              fontWeight:
                                  routed ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (note != null) note,
                    if (isSelected) ...[
                      const SizedBox(height: 8),
                      _selectSourceButton(dest, compact: compact),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListCard(Device dest) {
    final activeSource = _routedSource(dest);
    final note = _routeNote(dest, fontSize: 12);
    final isSelected = _selectedDestinationId == dest.id;
    final routed = activeSource != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => _showDeleteDeviceDialog(dest),
      onTap: () => _toggleSelected(dest),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: AppTheme.brandCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? _screenAccent : AppTheme.brandBorder,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Container(
                width: 88,
                height: 52,
                decoration: BoxDecoration(
                  color: _videoBackdrop,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: _buildVideoPreview(
                    dest,
                    activeSource,
                    showOverlay: false,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _statusDot(dest.status),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            dest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: AppTheme.brandTextPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.cast_connected_rounded,
                          size: 13,
                          color:
                              routed ? _sourceAccent : AppTheme.brandTextMuted,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            activeSource?.name ?? 'No Source',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color:
                                  routed
                                      ? _sourceAccent
                                      : AppTheme.brandTextMuted,
                              fontSize: 12,
                              fontWeight:
                                  routed ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (note != null) note,
                  ],
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 112,
                  child: _selectSourceButton(dest, compact: true),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showDeleteDeviceDialog(Device dest) {
    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            backgroundColor: AppTheme.backgroundLight,
            title: const Text(
              'Remove screen',
              style: TextStyle(color: AppTheme.brandTextPrimary),
            ),
            content: Text(
              'Are you sure you want to remove "${dest.name}" from ${_roomLabel(dest.location)}?',
              style: const TextStyle(color: AppTheme.brandTextSecondary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: AppTheme.brandTextMuted),
                ),
              ),
              TextButton(
                onPressed: () async {
                  if (_selectedDestinationId == dest.id) {
                    setState(() => _selectedDestinationId = null);
                  }
                  await AppState.instance.removeDevice(dest.id, dest.location);
                  if (context.mounted) {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Removed ${dest.name}')),
                    );
                  }
                },
                child: const Text(
                  'Remove',
                  style: TextStyle(color: AppTheme.brandError),
                ),
              ),
            ],
          ),
    );
  }

  Widget _buildVideoPreview(
    Device dest,
    Device? routedSource, {
    bool showOverlay = true,
  }) {
    // What the display itself is showing; else the routed source's frame.
    final previewUrl = dest.previewUrl ?? routedSource?.previewUrl;

    if (previewUrl != null || routedSource != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          previewUrl != null
              ? PolledPreview(
                key: ValueKey(dest.id),
                url: previewUrl,
                deviceOffline: dest.status == DeviceStatus.offline,
              )
              : DeviceThumbnail(device: routedSource!),
          if (showOverlay &&
              _selectedDestinationId == dest.id &&
              (dest.streamUrl != null || dest.previewUrl != null))
            Positioned(bottom: 6, right: 6, child: _fullscreenButton(dest)),
        ],
      );
    }

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.monitor_outlined,
            size: 24,
            color: Color(0xFF64748B),
          ),
          if (showOverlay) ...[
            const SizedBox(height: 4),
            const Text(
              'NO SIGNAL',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickSource(Device dest) async {
    final applied = await showSourcePicker(context, dest);
    if (applied && mounted) setState(() => _selectedDestinationId = null);
  }

  // Opens the display's full-screen live stream.
  Widget _fullscreenButton(Device dest) {
    return Material(
      color: Colors.black.withValues(alpha: 0.7),
      shape: const CircleBorder(),
      child: IconButton(
        icon: const Icon(
          Icons.fullscreen_rounded,
          color: Colors.white,
          size: 18,
        ),
        tooltip: 'Full screen live view',
        padding: const EdgeInsets.all(4),
        constraints: const BoxConstraints(),
        onPressed: () => LiveViewScreen.open(context, dest),
      ),
    );
  }
}

/// Orders room names for display: case-insensitive, numbers by value, and the
/// "Unassigned" bucket (shown as "No room") always last.
@visibleForTesting
int compareRoomNames(String a, String b) {
  if (a == b) return 0;
  if (a == 'Unassigned') return 1;
  if (b == 'Unassigned') return -1;
  final x = RegExp(r'\d+|\D+').allMatches(a.toLowerCase()).map((m) => m[0]!);
  final y = RegExp(r'\d+|\D+').allMatches(b.toLowerCase()).map((m) => m[0]!);
  final xi = x.iterator, yi = y.iterator;
  while (xi.moveNext() && yi.moveNext()) {
    final p = xi.current, q = yi.current;
    final pn = int.tryParse(p), qn = int.tryParse(q);
    final c = (pn != null && qn != null) ? pn.compareTo(qn) : p.compareTo(q);
    if (c != 0) return c;
  }
  return a.length.compareTo(b.length);
}
