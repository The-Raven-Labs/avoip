import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../logic/app_state.dart';
import '../services/box_firmware_service.dart';
import '../services/unit_status_service.dart';
import '../theme/app_theme.dart';
import '../widgets/box_firmware_widgets.dart';

/// The name the installer gave a box, otherwise its address.
String defaultBoxName(UnitStatus unit) {
  final state = AppState.instance;
  for (final d in [
    ...state.sources,
    ...state.destinationsByLocation.values.expand((d) => d),
  ]) {
    if (d.controllerId == unit.id) return d.name;
  }
  return state.controllerDeviceNames[unit.id] ?? unit.ip;
}

/// A file the installer chose, before the app has read it: its bytes, or why
/// it could not be read.
class PickedFile {
  final String name;
  final Uint8List? bytes;
  final String? problem;
  const PickedFile(this.name, Uint8List this.bytes) : problem = null;
  const PickedFile.unreadable(this.name, String this.problem) : bytes = null;
}

/// Opens the phone's file chooser; several files may be chosen at once.
/// Empty when the installer cancels.
Future<List<PickedFile>> pickFirmwareFiles() async {
  final files = await FilePicker.pickFiles(type: FileType.any);
  final out = <PickedFile>[];
  for (final f in files) {
    try {
      final int? length = f.lengthSync() ?? await f.length();
      if (length != null && length > FirmwareFileReader.maxBytes) {
        out.add(
          PickedFile.unreadable(
            f.name,
            'The file is ${(length / 1048576).toStringAsFixed(1)} MB; the '
            'largest a box takes is '
            '${FirmwareFileReader.maxBytes ~/ 1048576} MB.',
          ),
        );
        continue;
      }
      out.add(PickedFile(f.name, await f.readAsBytes()));
    } catch (_) {
      out.add(PickedFile.unreadable(f.name, 'The file could not be read.'));
    }
  }
  return out;
}

enum _Load { loading, ready, unsupported, error }

/// Updates the firmware inside the VTX1 (Tx) and VRX1 (Rx) boxes, through the
/// SC-1. The installer chooses the firmware files on the phone and picks the
/// boxes; the SC-1 does the work and reports each box.
class BoxFirmwareScreen extends StatefulWidget {
  final BoxFirmwareService? service;
  final Future<KnownFirmwareList> Function() loadKnown;
  final Future<List<UnitStatus>> Function() loadUnits;
  final Future<List<PickedFile>> Function() pickFiles;
  final Future<FirmwareFile> Function(String, Uint8List, KnownFirmwareList)
  readFile;
  final String Function(UnitStatus) nameOf;
  final Duration pollEvery;

  const BoxFirmwareScreen({
    super.key,
    this.service,
    this.loadKnown = KnownFirmwareList.load,
    this.loadUnits = UnitStatusService.fetchAll,
    this.pickFiles = pickFirmwareFiles,
    this.readFile = FirmwareFileReader.read,
    this.nameOf = defaultBoxName,
    this.pollEvery = const Duration(seconds: 3),
  });

  @override
  State<BoxFirmwareScreen> createState() => _BoxFirmwareScreenState();
}

class _BoxFirmwareScreenState extends State<BoxFirmwareScreen> {
  late final BoxFirmwareService _service =
      widget.service ?? HttpBoxFirmwareService();

  _Load _load = _Load.loading;
  String _loadError = '';
  KnownFirmwareList _known = KnownFirmwareList.empty;
  List<UnitStatus> _units = const [];
  final Map<FirmwareKind, FirmwareSelection> _selection = {
    for (final k in FirmwareKind.values) k: FirmwareSelection(),
  };

  // The chosen files. Kept in memory only, until the screen is left.
  final Map<FirmwareKind, FirmwareFile> _firmware = {};
  FirmwareFile? _patch;
  bool _readingFiles = false;
  List<String> _fileProblems = const [];

  FwJob? _job;
  bool _jobClosed = false;
  bool _stopRequested = false;
  bool _lostContact = false;
  int _pollFailures = 0;
  FirmwareKind? _sending;
  FirmwareKind? _failureKind;
  FirmwareFailure? _failure;
  Timer? _timer;

  bool get _jobRunning => _job?.isRunning ?? false;
  bool get _busy => _sending != null || _jobRunning;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // ── Loading ─────────────────────────────────────────────────────────────

  Future<void> _reload() async {
    _timer?.cancel();
    setState(() => _load = _Load.loading);
    KnownFirmwareList known;
    try {
      known = await widget.loadKnown();
    } catch (_) {
      known = const KnownFirmwareList(
        [],
        'The list of known firmware files in this app cannot be read.',
      );
    }
    FwJob? job;
    try {
      job = await _service.current();
    } on FirmwareFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _known = known;
        _load =
            e.kind == FirmwareFailureKind.unsupported
                ? _Load.unsupported
                : _Load.error;
        _loadError = e.message;
      });
      return;
    }
    List<UnitStatus> units;
    try {
      units = await widget.loadUnits();
    } on ControllerApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _known = known;
        _load = _Load.error;
        _loadError = e.message;
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _known = known;
        _load = _Load.error;
        _loadError = "Couldn't read the boxes from the SC-1.";
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _known = known;
      _units = units;
      _load = _Load.ready;
      _job = job;
      _jobClosed = false;
      _stopRequested = false;
      _lostContact = false;
      _pollFailures = 0;
      _pruneSelection();
    });
    if (job != null && job.isRunning) _schedulePoll();
  }

  Future<void> _refreshUnits() async {
    try {
      final units = await widget.loadUnits();
      if (!mounted) return;
      setState(() {
        _units = units;
        _pruneSelection();
      });
    } catch (_) {
      // Keep what is shown; the refresh button tries again.
    }
  }

  void _pruneSelection() {
    for (final kind in FirmwareKind.values) {
      _selection[kind]!.prune(_unitsOf(kind), _planner(kind));
    }
  }

  List<UnitStatus> _unitsOf(FirmwareKind kind) => [
    for (final u in _units)
      if (u.isTx == (kind == FirmwareKind.tx)) u,
  ];

  /// The version boxes of [kind] must run afterwards: the chosen firmware's,
  /// or with the patch alone the newest version the app knows.
  String? _target(FirmwareKind kind) =>
      _firmware[kind]?.version ?? _known.newestVersion(kind);

  BoxPlan Function(UnitStatus) _planner(FirmwareKind kind) {
    final firmware = _firmware[kind];
    final patch = _patch;
    final target = _target(kind);
    return (u) =>
        planBox(u, firmware: firmware, patch: patch, target: target);
  }

  // ── Choosing files ──────────────────────────────────────────────────────

  Future<void> _chooseFiles() async {
    if (_busy || _readingFiles) return;
    final List<PickedFile> picked;
    final problems = <String>[];
    try {
      picked = await widget.pickFiles();
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _fileProblems = const ["The phone's files could not be opened."],
      );
      return;
    }
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _readingFiles = true;
      _fileProblems = const [];
    });
    final chosen = <FirmwareFile>[];
    for (final p in picked) {
      final bytes = p.bytes;
      if (bytes == null) {
        problems.add('${p.name}: ${p.problem}');
        continue;
      }
      try {
        var file = await widget.readFile(p.name, bytes, _known);
        if (!mounted) return;
        if (!file.isPatch && file.version == null) {
          setState(() => _readingFiles = false); // the installer is asked now
          final version = await askFirmwareVersion(context, file);
          if (!mounted) return;
          setState(() => _readingFiles = true);
          if (version == null) {
            problems.add('${p.name}: not used, because no version was given.');
            continue;
          }
          file = file.withVersion(version);
        }
        chosen.add(file);
      } on FirmwareFailure catch (e) {
        problems.add('${p.name}: ${e.message}');
      } catch (_) {
        problems.add('${p.name}: the file could not be read.');
      }
    }
    if (!mounted) return;
    // A file replaces the one chosen earlier for the same place. Two at once
    // for one place: the last one is used, and the installer is told.
    final seen = <String, String>{};
    for (final file in chosen) {
      final slot = file.isPatch ? 'the Authentic patch' : file.kind!.product;
      final before = seen[slot];
      if (before != null) {
        problems.add(
          'Two files were chosen for ${file.isPatch ? slot : '$slot boxes'} '
          '($before, ${file.name}). Using ${file.name}.',
        );
      }
      seen[slot] = file.name;
    }
    setState(() {
      for (final file in chosen) {
        if (file.isPatch) {
          _patch = file;
        } else {
          _firmware[file.kind!] = file;
        }
      }
      _readingFiles = false;
      _fileProblems = problems;
      _failure = null;
      _failureKind = null;
      _pruneSelection();
    });
  }

  void _removeFile({FirmwareKind? kind, bool patch = false}) {
    if (_busy) return;
    setState(() {
      if (patch) {
        _patch = null;
      } else {
        _firmware.remove(kind);
      }
      _pruneSelection();
    });
  }

  // ── Following a job ─────────────────────────────────────────────────────

  void _schedulePoll() {
    _timer?.cancel();
    _timer = Timer(widget.pollEvery, _poll);
  }

  Future<void> _poll() async {
    final current = _job;
    if (!mounted || current == null || !current.isRunning) return;
    try {
      final next = await _service.job(current.jobId);
      if (!mounted) return;
      setState(() {
        _job = next;
        _pollFailures = 0;
        _lostContact = false;
      });
      if (next.isRunning) {
        _schedulePoll();
      } else {
        await _onJobFinished();
      }
    } on FirmwareFailure catch (e) {
      if (!mounted) return;
      if (e.kind == FirmwareFailureKind.notFound) {
        setState(() {
          _job = null;
          _lostContact = false;
        });
        unawaited(_refreshUnits());
        return;
      }
      setState(() {
        _pollFailures++;
        _lostContact = _pollFailures >= 3;
      });
      _schedulePoll();
    }
  }

  Future<void> _onJobFinished() async {
    if (!mounted) return;
    setState(() => _stopRequested = false);
    // The boxes report their new versions once they are back.
    await _refreshUnits();
  }

  Future<void> _stop() async {
    final job = _job;
    if (job == null) return;
    setState(() => _stopRequested = true);
    try {
      await _service.cancel(job.jobId);
      if (!mounted) return;
      _timer?.cancel();
      unawaited(_poll());
    } on FirmwareFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _stopRequested = false;
        _failure = e;
        _failureKind = job.kind;
      });
    }
  }

  // ── Starting ────────────────────────────────────────────────────────────

  Future<void> _begin(FirmwareKind kind) async {
    if (_busy) return;
    final selection = _selection[kind]!;
    final plan = _planner(kind);
    final chosen = [
      for (final u in _unitsOf(kind))
        if (selection.contains(u.id) && plan(u).selectable) u,
    ];
    final target = _target(kind);
    if (chosen.isEmpty || target == null) return;
    final plans = [for (final u in chosen) plan(u)];
    final firmware =
        plans.any((p) => p.firmware) ? _firmware[kind] : null;
    final patch = plans.any((p) => p.patch) ? _patch : null;
    if (firmware == null && patch == null) return;
    final go = await confirmFirmwareAction(
      context,
      kind: kind,
      names: [for (final u in chosen) widget.nameOf(u)],
      version: target,
      firmware: firmware,
      patch: patch,
      goingBack:
          plans.where((p) => p.state == BoxFirmwareState.newer).length,
    );
    if (!go || !mounted) return;

    setState(() {
      _sending = kind;
      _failure = null;
      _failureKind = null;
    });
    try {
      final job = await _service.start(
        kind: kind,
        expectedVersion: target,
        deviceIds: [for (final u in chosen) u.id],
        firmware: firmware,
        patch: patch,
      );
      if (!mounted) return;
      setState(() {
        _job = job;
        _jobClosed = false;
        _stopRequested = false;
        _lostContact = false;
        _pollFailures = 0;
        selection.clear();
      });
      _schedulePoll();
    } on FirmwareFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _failure = e;
        _failureKind = kind;
      });
      // The update may have started even though the answer did not arrive.
      if (e.kind == FirmwareFailureKind.busy ||
          e.kind == FirmwareFailureKind.timedOut ||
          e.kind == FirmwareFailureKind.unreachable) {
        await _recoverRunningJob();
      }
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  Future<void> _recoverRunningJob() async {
    try {
      final job = await _service.current();
      if (!mounted || job == null || !job.isRunning) return;
      setState(() {
        _job = job;
        _jobClosed = false;
      });
      _schedulePoll();
    } on FirmwareFailure {
      // Nothing more to learn; the message above stays.
    }
  }

  // ── Building ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Box firmware'),
        actions: [
          IconButton(
            onPressed:
                (_load == _Load.loading || _sending != null || _readingFiles)
                    ? null
                    : _reload,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: _body(),
          ),
        ),
      ),
    );
  }

  Widget _body() {
    switch (_load) {
      case _Load.loading:
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppTheme.accentWhite),
              SizedBox(height: 12),
              Text(
                'Reading the boxes...',
                style: TextStyle(color: AppTheme.textMuted),
              ),
            ],
          ),
        );
      case _Load.unsupported:
        return _message(
          Icons.system_update_alt_rounded,
          'This SC-1 needs a software update before it can update box '
          'firmware.',
          null,
        );
      case _Load.error:
        return _message(Icons.cloud_off_rounded, _loadError, _reload);
      case _Load.ready:
        return _content();
    }
  }

  Widget _message(IconData icon, String text, VoidCallback? onRetry) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppTheme.textMuted),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 16,
                height: 1.4,
              ),
            ),
            if (onRetry != null)
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('Retry'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    final job = _job;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Only update the boxes when there is a need. Choose the firmware '
          'files on this phone, then pick the boxes; the SC-1 updates them and '
          'shows each result here.',
          style: TextStyle(color: AppTheme.textMuted, height: 1.4),
        ),
        const SizedBox(height: 16),
        FirmwareFilesCard(
          tx: _firmware[FirmwareKind.tx],
          rx: _firmware[FirmwareKind.rx],
          patch: _patch,
          reading: _readingFiles,
          locked: _busy,
          problems: _fileProblems,
          knownProblem: _known.problem,
          onChoose: _chooseFiles,
          onRemove: (kind) => _removeFile(kind: kind),
          onRemovePatch: () => _removeFile(patch: true),
          onDismissProblems: () => setState(() => _fileProblems = const []),
        ),
        const SizedBox(height: 16),
        for (final kind in [FirmwareKind.tx, FirmwareKind.rx]) ...[
          _section(kind, job),
          const SizedBox(height: 16),
        ],
      ],
    );
  }

  Widget _section(FirmwareKind kind, FwJob? job) {
    final selection = _selection[kind]!;
    final units = _unitsOf(kind);
    final plan = _planner(kind);
    final showJob = job != null && job.kind == kind && !_jobClosedFor(job);
    return FirmwareSection(
      kind: kind,
      firmware: _firmware[kind],
      patch: _patch,
      target: _target(kind),
      units: units,
      plan: plan,
      nameOf: widget.nameOf,
      selection: selection,
      busy: _busy || _readingFiles,
      sending: _sending == kind,
      job: showJob ? job : null,
      stopRequested: _stopRequested,
      lostContact: _lostContact,
      otherJobRunning:
          _jobRunning && job != null && job.kind != kind ||
          (_sending != null && _sending != kind),
      failure: _failureKind == kind ? _failure : null,
      onToggle: (id, v) => setState(() => selection.toggle(id, v)),
      onSelectNeedingUpdate:
          () => setState(() => selection.selectNeedingUpdate(units, plan)),
      onSelectAll: () => setState(() => selection.selectAll(units, plan)),
      onUpdate: () => _begin(kind),
      onStop: _stop,
      onDismissJob: () => setState(() => _jobClosed = true),
      onDismissFailure:
          () => setState(() {
            _failure = null;
            _failureKind = null;
          }),
    );
  }

  bool _jobClosedFor(FwJob job) => _jobClosed && !job.isRunning;
}
