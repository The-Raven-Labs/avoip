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

class _OperateModuleState extends State<OperateModule> {
  // More displays than this, in more than one location: the locations start
  // collapsed, so the page is a short list of rooms to pick from.
  static const int _autoCollapseOver = 30;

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

  bool get _filtering =>
      _query.trim().isNotEmpty || _filter != _StatusFilter.all;

  bool _matchesQuery(Device d) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final routed = _isSourcesView ? null : _routedSource(d);
    return d.name.toLowerCase().contains(q) ||
        d.ip.toLowerCase().contains(q) ||
        d.location.toLowerCase().contains(q) ||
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
    return ValueListenableBuilder<int>(
      valueListenable: AppState.instance.stateVersionNotifier,
      builder: (context, _, child) {
        _reindex();
        final isMobile = MediaQuery.of(context).size.width < 600;
        final everything = _isSourcesView ? _sources : _allDestinations;
        final pool = everything.where(_matchesQuery).toList();
        return Column(
          children: [
            _buildControlHeader(isMobile),
            if (everything.isNotEmpty) _buildFilterBar(pool),
            Expanded(
              // Slivers build only the tiles on (or just off) the screen, so
              // 100 or 1000 screens scroll as smoothly as 10.
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.all(isMobile ? 12 : 20),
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
    );
  }

  Widget _buildFilterBar(List<Device> pool) {
    final offline = pool.where((d) => d.status == DeviceStatus.offline).length;
    final idle = pool.where(_isIdle).length;

    Widget chip(_StatusFilter value, String label, int count) {
      final selected = _filter == value;
      return ChoiceChip(
        label: Text('$label $count'),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        selectedColor: AppTheme.brandPrimary,
        labelStyle: TextStyle(
          color: selected ? Colors.white : AppTheme.brandTextMuted,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
        onSelected: (_) => setState(() => _filter = value),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: const BoxDecoration(
        color: AppTheme.backgroundLight,
        border: Border(bottom: BorderSide(color: AppTheme.brandBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _search,
            onChanged: (value) => setState(() => _query = value),
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText:
                  _isSourcesView
                      ? 'Search sources'
                      : 'Search screens, rooms or sources',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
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
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppTheme.brandBorder),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              chip(_StatusFilter.all, 'All', pool.length),
              chip(_StatusFilter.online, 'Online', pool.length - offline),
              chip(_StatusFilter.offline, 'Offline', offline),
              chip(
                _StatusFilter.idle,
                _isSourcesView ? 'Not in use' : 'No source',
                idle,
              ),
            ],
          ),
        ],
      ),
    );
  }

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
              style: TextStyle(color: Colors.grey, fontSize: 13),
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

  Widget _buildDestinationsSliver(bool isMobile) {
    final groups = _destinationsByLocation;
    if (groups.isEmpty) {
      return SliverToBoxAdapter(child: _emptyState('No displays yet.'));
    }
    final totalDisplays = _allDestinations.length;
    final slivers = <Widget>[];
    for (final entry in groups.entries) {
      final shown =
          entry.value
              .where((d) => _matchesQuery(d) && _matchesStatus(d))
              .toList();
      if (shown.isEmpty) continue;
      slivers.add(
        _buildLocationGroup(
          entry.key,
          entry.value.length,
          shown,
          groups.length,
          totalDisplays,
          isMobile,
        ),
      );
    }
    if (slivers.isEmpty) return SliverToBoxAdapter(child: _noMatches());
    return SliverMainAxisGroup(slivers: slivers);
  }

  Widget _emptyState(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Text(
          '$title\nDevices adopted in Discovery appear here.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey, fontSize: 13),
        ),
      ),
    );
  }

  Widget _buildSourcesSliver(List<Device> pool, bool isMobile) {
    if (_sources.isEmpty) {
      return SliverToBoxAdapter(child: _emptyState('No sources yet.'));
    }
    final shown = pool.where(_matchesStatus).toList();
    return SliverMainAxisGroup(
      slivers: [
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: Text(
              'Active Transmitters',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppTheme.brandTextPrimary,
              ),
            ),
          ),
        ),
        if (shown.isEmpty)
          SliverToBoxAdapter(child: _noMatches())
        else
          SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 400,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
              mainAxisExtent: 100,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _buildSourceCard(shown[index]),
              childCount: shown.length,
              addAutomaticKeepAlives: false,
            ),
          ),
      ],
    );
  }

  Widget _buildSourceCard(Device source) {
    final routedCount = _routedCounts[source.id] ?? 0;

    return InkWell(
      onTap: () => showDisplayPicker(context, source),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.highlightGrey,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.brandBorder),
        ),
        child: Row(
          children: [
            if (source.previewUrl != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 85,
                  height: 48,
                  child: PolledPreview(
                    key: ValueKey(source.id),
                    url: source.previewUrl!,
                    deviceOffline: source.status == DeviceStatus.offline,
                  ),
                ),
              )
            else
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppTheme.brandPrimarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.cast_rounded,
                  color: AppTheme.brandPrimary,
                ),
              ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    source.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.brandTextPrimary,
                    ),
                  ),
                  Text(
                    source.ip,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.brandTextMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color:
                    routedCount > 0
                        ? AppTheme.brandSuccessBackground
                        : AppTheme.brandBackgroundSecondary,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$routedCount Active',
                style: TextStyle(
                  color:
                      routedCount > 0
                          ? AppTheme.brandSuccess
                          : AppTheme.brandTextMuted,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlHeader(bool isMobile) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        border: const Border(bottom: BorderSide(color: AppTheme.brandBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Text(
                      'Operate',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.brandTextPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.brandPrimarySoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _isSourcesView
                            ? '${_sources.length} Src'
                            : '${_allDestinations.length} Disp',
                        style: TextStyle(
                          color: AppTheme.brandPrimary,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const SnapshotsModule(showAppBar: true),
                    ),
                  );
                },
                icon: const Icon(
                  Icons.auto_awesome_motion_rounded,
                  color: AppTheme.brandPrimary,
                  size: 20,
                ),
                tooltip: 'Snapshots',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
              if (!isMobile) ...[
                const SizedBox(width: 12),
                _buildDisplaysSourcesToggle(isMobile),
                const SizedBox(width: 12),
                _buildViewModeSwitcher(),
                const SizedBox(width: 12),
                _buildQuickActions(),
              ],
            ],
          ),
          if (isMobile) ...[
            const SizedBox(height: 8),
            // Wraps onto another line when large text makes it too wide.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                _buildDisplaysSourcesToggle(isMobile),
                _buildViewModeSwitcher(),
                _buildQuickActions(),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDisplaysSourcesToggle(bool isMobile) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppTheme.highlightGrey,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _viewModeToggleCap(
            '_isSourcesView',
            false,
            isMobile ? 'D' : 'Displays',
            Icons.monitor,
          ),
          _viewModeToggleCap(
            '_isSourcesView',
            true,
            isMobile ? 'S' : 'Sources',
            Icons.cast,
          ),
        ],
      ),
    );
  }

  Widget _buildViewModeSwitcher() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.highlightGrey,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.brandBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _viewModeCapsule(ViewMode.largeGrid, Icons.grid_view_rounded),
          Container(width: 1, height: 16, color: AppTheme.brandBorder),
          _viewModeCapsule(ViewMode.compactGrid, Icons.grid_on_rounded),
          Container(width: 1, height: 16, color: AppTheme.brandBorder),
          _viewModeCapsule(ViewMode.list, Icons.view_list_rounded),
        ],
      ),
    );
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.orangeAccent : null,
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

  Widget _buildQuickActions() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: _quickSave,
          icon: const Icon(
            Icons.save_outlined,
            color: Colors.greenAccent,
            size: 20,
          ),
          tooltip: 'Quick Save State',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: _recallLatest,
          icon: const Icon(
            Icons.history_rounded,
            color: Colors.blueAccent,
            size: 20,
          ),
          tooltip: 'Recall Last',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
      ],
    );
  }

  Widget _viewModeToggleCap(
    String property,
    bool value,
    String label,
    IconData icon,
  ) {
    final isSelected = _isSourcesView == value;
    return InkWell(
      onTap: () => setState(() => _isSourcesView = value),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.brandPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 14,
              color: isSelected ? Colors.white : AppTheme.brandTextMuted,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : AppTheme.brandTextMuted,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _viewModeCapsule(ViewMode mode, IconData icon) {
    final isSelected = _viewMode == mode;
    return InkWell(
      onTap: () => setState(() => _viewMode = mode),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.brandPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(
          icon,
          size: 18,
          color: isSelected ? Colors.white : AppTheme.brandTextMuted,
        ),
      ),
    );
  }

  Widget _buildLocationGroup(
    String location,
    int totalInLocation,
    List<Device> devices,
    int groupCount,
    int totalDisplays,
    bool isMobile,
  ) {
    // Searching opens every room that has a match; otherwise a big site
    // starts collapsed. A tap on the header always wins.
    final defaultExpanded =
        _filtering || !(groupCount > 1 && totalDisplays > _autoCollapseOver);
    final isExpanded = _expandedLocations[location] ?? defaultExpanded;

    return SliverMainAxisGroup(
      slivers: [
        PinnedHeaderSliver(
          child: _buildGroupHeader(
            location,
            totalInLocation,
            devices.length,
            isExpanded,
            defaultExpanded,
          ),
        ),
        if (isExpanded)
          SliverPadding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            sliver:
                _viewMode != ViewMode.list
                    ? SliverGrid(
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent:
                            _viewMode == ViewMode.largeGrid ? 260 : 160,
                        crossAxisSpacing: isMobile ? 12 : 16,
                        mainAxisSpacing: isMobile ? 12 : 16,
                        mainAxisExtent:
                            _viewMode == ViewMode.largeGrid ? 200 : 180,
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
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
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
    bool defaultExpanded,
  ) {
    final count =
        shown == total
            ? '$total display${total == 1 ? '' : 's'}'
            : '$shown of $total';
    return ColoredBox(
      color: AppTheme.backgroundLight,
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.highlightGrey,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.brandBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap:
              () => setState(() => _expandedLocations[location] = !isExpanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    location,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.brandPrimarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    count,
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.brandPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const Spacer(),
                Icon(
                  isExpanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  color: AppTheme.brandTextMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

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
          style: TextStyle(color: Colors.orangeAccent, fontSize: fontSize),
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
        style: TextStyle(color: Colors.grey.shade500, fontSize: fontSize),
      ),
    );
  }

  Widget _buildGridCard(Device dest) {
    final activeSource = _routedSource(dest);
    final note = _routeNote(
      dest,
      fontSize: _viewMode == ViewMode.compactGrid ? 9 : 10,
    );
    final isSelected = _selectedDestinationId == dest.id;

    return GestureDetector(
      onLongPress: () => _showDeleteDeviceDialog(dest),
      onTap: () {
        setState(() {
          if (_selectedDestinationId == dest.id) {
            _selectedDestinationId = null;
          } else {
            _selectedDestinationId = dest.id;
          }
        });
      },
      child: Container(
        decoration: BoxDecoration(
          color: Colors.grey.shade900,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? Colors.greenAccent : Colors.grey.shade800,
            width: isSelected ? 3 : 2,
          ),
          boxShadow: [
            BoxShadow(
              color:
                  isSelected
                      ? Colors.greenAccent.withValues(alpha: 0.2)
                      : Colors.black.withValues(alpha: 0.3),
              blurRadius: isSelected ? 15 : 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Column(
            children: [
              Expanded(child: _buildVideoPreview(dest, activeSource)),
              Container(
                color: Colors.black,
                padding: EdgeInsets.symmetric(
                  horizontal: _viewMode == ViewMode.compactGrid ? 4 : 16,
                  vertical: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      dest.name,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: _viewMode == ViewMode.compactGrid ? 11 : 13,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.cast_connected,
                          size: _viewMode == ViewMode.compactGrid ? 9 : 10,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: Text(
                            activeSource?.name ?? 'None',
                            style: TextStyle(
                              color:
                                  activeSource != null
                                      ? Colors.greenAccent
                                      : Colors.grey.shade600,
                              fontSize:
                                  _viewMode == ViewMode.compactGrid ? 10 : 11,
                              fontWeight:
                                  activeSource != null
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    if (note != null) note,
                    if (isSelected) ...[
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () => _pickSource(dest),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.greenAccent,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Center(
                            child: Text(
                              'Select Source',
                              style: TextStyle(
                                color: Colors.black,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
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
    final note = _routeNote(dest, fontSize: 11);
    final isSelected = _selectedDestinationId == dest.id;

    return GestureDetector(
      onLongPress: () => _showDeleteDeviceDialog(dest),
      onTap: () {
        setState(() {
          if (_selectedDestinationId == dest.id) {
            _selectedDestinationId = null;
          } else {
            _selectedDestinationId = dest.id;
          }
        });
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.grey.shade900,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? Colors.greenAccent : Colors.grey.shade800,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 80,
                height: 50,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade800),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: _buildVideoPreview(
                    dest,
                    activeSource,
                    showOverlay: false,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      dest.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.cast_connected,
                          size: 12,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            activeSource?.name ?? 'No Source',
                            style: TextStyle(
                              color:
                                  activeSource != null
                                      ? Colors.greenAccent
                                      : Colors.grey.shade600,
                              fontSize: 12,
                              fontWeight:
                                  activeSource != null
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                ElevatedButton(
                  onPressed: () => _pickSource(dest),
                  style: ElevatedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: Colors.greenAccent,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text(
                    'Select Source',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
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
            backgroundColor: Colors.grey.shade900,
            title: const Text(
              'Remove Display',
              style: TextStyle(color: Colors.white),
            ),
            content: Text(
              'Are you sure you want to remove "${dest.name}" from ${dest.location}?',
              style: TextStyle(color: Colors.grey.shade300),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.grey),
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
                  style: TextStyle(color: Colors.redAccent),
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
          if (showOverlay && routedSource != null)
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  routedSource.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          if (showOverlay &&
              _selectedDestinationId == dest.id &&
              (dest.streamUrl != null || dest.previewUrl != null))
            Positioned(bottom: 6, right: 6, child: _fullscreenButton(dest)),
        ],
      );
    }

    return Container(
      color: Colors.grey.shade900,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.monitor_outlined, size: 24, color: Colors.grey.shade700),
            if (showOverlay) ...[
              const SizedBox(height: 4),
              const Text(
                'NO SIGNAL',
                style: TextStyle(
                  color: Colors.grey,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ],
        ),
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
