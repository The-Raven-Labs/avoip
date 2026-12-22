import 'package:flutter/material.dart';

import '../models/box_firmware_models.dart';
import '../services/unit_status_service.dart' show UnitStatus;
import '../theme/app_theme.dart';

/// Small red text on the pale red tint needs a slightly darker shade.
final Color firmwareErrorText =
    Color.lerp(AppTheme.brandError, AppTheme.textMain, 0.25)!;

final ButtonStyle _minHeight48 = TextButton.styleFrom(
  minimumSize: const Size(48, 48),
);

/// The firmware files the installer chose on the phone: one firmware per
/// kind of box and the Authentic patch.
class FirmwareFilesCard extends StatelessWidget {
  final FirmwareFile? tx;
  final FirmwareFile? rx;
  final FirmwareFile? patch;

  /// The chosen files are being read.
  final bool reading;

  /// An update is being sent or running: the files can't change.
  final bool locked;
  final List<String> problems;

  /// Set when the app's list of known files can't be used.
  final String? knownProblem;
  final VoidCallback onChoose;
  final void Function(FirmwareKind) onRemove;
  final VoidCallback onRemovePatch;
  final VoidCallback onDismissProblems;

  const FirmwareFilesCard({
    super.key,
    required this.tx,
    required this.rx,
    required this.patch,
    required this.reading,
    required this.locked,
    required this.problems,
    required this.knownProblem,
    required this.onChoose,
    required this.onRemove,
    required this.onRemovePatch,
    required this.onDismissProblems,
  });

  @override
  Widget build(BuildContext context) {
    final canChange = !locked && !reading;
    return Material(
      color: AppTheme.highlightGrey,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppTheme.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: const Row(
                children: [
                  Icon(Icons.folder_open_rounded, color: AppTheme.textMain),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Firmware files',
                      style: TextStyle(
                        color: AppTheme.textMain,
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose the files on this phone (Files, Drive or a download). '
              'Several can be chosen at once: the VTX1 firmware (webfwh.bin), '
              'the VRX1 firmware (webfwc.bin) and the Authentic patch. Each '
              'file is checked before anything is sent.',
              style: TextStyle(color: AppTheme.textMuted, height: 1.4),
            ),
            if (knownProblem != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  knownProblem!,
                  style: const TextStyle(color: AppTheme.warningText),
                ),
              ),
            const SizedBox(height: 10),
            _FileRow(
              title: 'VTX1 firmware',
              file: tx,
              onRemove: canChange ? () => onRemove(FirmwareKind.tx) : null,
            ),
            _FileRow(
              title: 'VRX1 firmware',
              file: rx,
              onRemove: canChange ? () => onRemove(FirmwareKind.rx) : null,
            ),
            _FileRow(
              title: 'Authentic patch',
              file: patch,
              onRemove: canChange ? onRemovePatch : null,
            ),
            if (problems.isNotEmpty) ...[
              const SizedBox(height: 8),
              FirmwareProblemPanel(
                failure: FirmwareFailure(
                  FirmwareFailureKind.fileProblem,
                  problems.length == 1
                      ? 'A file could not be used:'
                      : 'Some files could not be used:',
                  reasons: problems,
                ),
                onDismiss: onDismissProblems,
              ),
            ],
            const SizedBox(height: 10),
            if (reading)
              Semantics(
                liveRegion: true,
                child: const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Checking the files...',
                          style: TextStyle(color: AppTheme.textMain),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            OutlinedButton.icon(
              onPressed: canChange ? onChoose : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Choose files'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  final String title;
  final FirmwareFile? file;
  final VoidCallback? onRemove;
  const _FileRow({required this.title, required this.file, this.onRemove});

  @override
  Widget build(BuildContext context) {
    final f = file;
    final String detail;
    if (f == null) {
      detail = 'Not chosen';
    } else if (f.isPatch) {
      detail =
          f.patchName == null || f.patchName == f.name
              ? f.name
              : '${f.name}\nShows as ${f.patchName}';
    } else {
      detail = '${f.name}\nVersion ${f.versionLabel}';
    }
    return Semantics(
      container: true,
      label: '$title: ${detail.replaceAll('\n', ', ')}',
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                f == null ? Icons.remove_circle_outline : Icons.check_circle,
                size: 20,
                color: f == null ? AppTheme.textMuted : AppTheme.successText,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    detail,
                    style: const TextStyle(
                      color: AppTheme.textMuted,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                  if (f != null && !f.known)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        f.isPatch
                            ? 'Not in this app\'s list of known files. Make '
                                'sure it is the right patch.'
                            : 'Not in this app\'s list of known files. The '
                                'version was given by you.',
                        style: const TextStyle(
                          color: AppTheme.warningText,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (f != null)
              IconButton(
                onPressed: onRemove,
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Remove $title',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the installer sees about one kind of box: what would be installed,
/// the boxes, the progress of a running job, and the buttons.
class FirmwareSection extends StatelessWidget {
  final FirmwareKind kind;
  final FirmwareFile? firmware;
  final FirmwareFile? patch;

  /// The version boxes run afterwards; null when no file decides it.
  final String? target;
  final List<UnitStatus> units;
  final BoxPlan Function(UnitStatus) plan;
  final String Function(UnitStatus) nameOf;
  final FirmwareSelection selection;

  /// Something is going on (sending or a job running): nothing can change.
  final bool busy;
  final bool sending;

  /// The job to show here (its kind matches), if any.
  final FwJob? job;
  final bool stopRequested;
  final bool lostContact;

  /// Another kind's job is running.
  final bool otherJobRunning;
  final FirmwareFailure? failure;

  final void Function(String id, bool selected) onToggle;
  final VoidCallback onSelectNeedingUpdate;
  final VoidCallback onSelectAll;
  final VoidCallback onUpdate;
  final VoidCallback onStop;
  final VoidCallback onDismissJob;
  final VoidCallback onDismissFailure;

  const FirmwareSection({
    super.key,
    required this.kind,
    required this.firmware,
    required this.patch,
    required this.target,
    required this.units,
    required this.plan,
    required this.nameOf,
    required this.selection,
    required this.busy,
    required this.sending,
    required this.job,
    required this.stopRequested,
    required this.lostContact,
    required this.otherJobRunning,
    required this.failure,
    required this.onToggle,
    required this.onSelectNeedingUpdate,
    required this.onSelectAll,
    required this.onUpdate,
    required this.onStop,
    required this.onDismissJob,
    required this.onDismissFailure,
  });

  Color get _accent =>
      kind == FirmwareKind.tx ? AppTheme.typeSource : AppTheme.typeDisplay;

  String get title => '${kind.product} Firmware Update';

  @override
  Widget build(BuildContext context) {
    final count = selection.count;
    final canSend = firmware != null || patch != null;
    // A Material (not a decorated box) so the ticking tiles can show their ink.
    return Material(
      color: AppTheme.highlightGrey,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: _accent.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Row(
                children: [
                  Icon(
                    kind == FirmwareKind.tx
                        ? Icons.play_arrow_rounded
                        : Icons.monitor,
                    color: _accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: _accent,
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            _whatLine(),
            const SizedBox(height: 12),
            if (job != null) ...[
              FirmwareJobPanel(
                job: job!,
                accent: _accent,
                stopRequested: stopRequested,
                lostContact: lostContact,
                onStop: onStop,
                onDismiss: onDismissJob,
              ),
              const SizedBox(height: 12),
            ],
            if (failure != null) ...[
              FirmwareProblemPanel(
                failure: failure!,
                onDismiss: onDismissFailure,
              ),
              const SizedBox(height: 12),
            ],
            if (otherJobRunning)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Another firmware update is running. Wait for it to finish.',
                  style: TextStyle(color: AppTheme.textMuted, height: 1.4),
                ),
              ),
            if (units.isEmpty)
              Text(
                'No ${kind.product} boxes found.',
                style: const TextStyle(color: AppTheme.textMuted),
              )
            else ...[
              Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: (busy || !canSend) ? null : onSelectNeedingUpdate,
                    style: _minHeight48,
                    child: const Text('Select all that need an update'),
                  ),
                  TextButton(
                    onPressed: (busy || !canSend) ? null : onSelectAll,
                    style: _minHeight48,
                    child: const Text('Select all'),
                  ),
                ],
              ),
              for (final unit in units) _tile(unit),
            ],
            const SizedBox(height: 12),
            if (sending)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: _accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Sending the files to the SC-1...',
                          style: TextStyle(color: AppTheme.textMain),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            FilledButton(
              onPressed: (busy || count == 0 || !canSend) ? null : onUpdate,
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: AppTheme.onAccent,
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(
                count == 0 ? 'Update selected' : 'Update $count selected',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What an update here would install.
  Widget _whatLine() {
    final String text;
    Color color = AppTheme.textMain;
    if (firmware != null && patch != null) {
      text = 'Installs ${firmware!.versionLabel}, then the Authentic patch.';
    } else if (firmware != null) {
      text = 'Installs ${firmware!.versionLabel} (no Authentic patch chosen).';
    } else if (patch != null && target != null) {
      text =
          'Installs the Authentic patch on boxes that run $target. Choose the '
          '${kind.product} firmware to update older boxes too.';
    } else if (patch != null) {
      text = 'Choose the ${kind.product} firmware file too.';
      color = AppTheme.warningText;
    } else {
      text = 'Choose the firmware files above first.';
      color = AppTheme.textMuted;
    }
    return Text(
      text,
      style: TextStyle(color: color, fontWeight: FontWeight.w600, height: 1.4),
    );
  }

  Widget _tile(UnitStatus unit) {
    final p = plan(unit);
    final enabled = !busy && p.selectable;
    final name = nameOf(unit);
    final version =
        unit.firmwareVersion == null
            ? 'Version not reported'
            : unit.firmwareBuild == null
            ? 'Version ${unit.firmwareVersion}'
            : 'Version ${unit.firmwareVersion} (build ${unit.firmwareBuild})';
    final patchLine =
        !unit.reachable
            ? null
            : unit.authenticPatch == null
            ? 'No Authentic patch'
            : 'Authentic patch: ${unit.authenticPatch}';
    return CheckboxListTile(
      value: selection.contains(unit.id),
      onChanged: enabled ? (v) => onToggle(unit.id, v ?? false) : null,
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      activeColor: _accent,
      checkColor: AppTheme.onAccent,
      title: Text(
        name,
        style: const TextStyle(
          color: AppTheme.textMain,
          fontWeight: FontWeight.bold,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              unit.ip,
              style: const TextStyle(
                color: AppTheme.textMuted,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
            Text(
              version,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            if (patchLine != null)
              Text(
                patchLine,
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
              ),
            const SizedBox(height: 4),
            _badge(p, unit),
          ],
        ),
      ),
    );
  }

  Widget _badge(BoxPlan p, UnitStatus unit) {
    final goal = firmware?.version ?? target;
    final (String text, Color fg, Color bg) = switch (p.state) {
      BoxFirmwareState.upToDate => (
        'Up to date',
        AppTheme.successText,
        AppTheme.brandSuccessBackground,
      ),
      BoxFirmwareState.needsFirmware => (
        p.patch
            ? 'Needs an update: ${unit.firmwareVersion} -> $goal, then the '
                'patch'
            : 'Needs an update: ${unit.firmwareVersion} -> $goal',
        AppTheme.warningText,
        AppTheme.brandWarningBackground,
      ),
      BoxFirmwareState.needsPatch => (
        'Needs the Authentic patch',
        AppTheme.warningText,
        AppTheme.brandWarningBackground,
      ),
      BoxFirmwareState.newer => (
        'Runs a newer version: ${unit.firmwareVersion}. Updating takes it '
            'back to $goal',
        AppTheme.textMuted,
        AppTheme.backgroundLight,
      ),
      BoxFirmwareState.blocked => (
        p.reason ?? 'Cannot be updated with these files',
        AppTheme.warningText,
        AppTheme.backgroundLight,
      ),
      BoxFirmwareState.offline => (
        'Offline',
        AppTheme.textMuted,
        AppTheme.backgroundLight,
      ),
      BoxFirmwareState.unknown => (
        'Version not reported',
        AppTheme.textMuted,
        AppTheme.backgroundLight,
      ),
      BoxFirmwareState.noFile => (
        'No file chosen',
        AppTheme.textMuted,
        AppTheme.backgroundLight,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// A job's progress, one row per box.
class FirmwareJobPanel extends StatelessWidget {
  final FwJob job;
  final Color accent;
  final bool stopRequested;
  final bool lostContact;
  final VoidCallback onStop;
  final VoidCallback onDismiss;

  const FirmwareJobPanel({
    super.key,
    required this.job,
    required this.accent,
    required this.stopRequested,
    required this.lostContact,
    required this.onStop,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final running = job.isRunning;
    final failed = job.failedCount;
    final String summary;
    Color summaryColor = AppTheme.textMain;
    if (running) {
      summary =
          job.expectedPatch == null
              ? 'Installing ${job.expectedVersion}'
              : 'Updating to ${job.expectedVersion} with the Authentic patch';
    } else if (job.state == FwJobState.cancelled) {
      summary = 'Stopped. Boxes that were not started are unchanged.';
      summaryColor = AppTheme.warningText;
    } else if (failed > 0) {
      summary =
          failed == job.devices.length
              ? 'The update failed on every box.'
              : 'The update failed on $failed of ${job.devices.length} boxes.';
      summaryColor = firmwareErrorText;
    } else if (job.state == FwJobState.failed) {
      summary = 'The update did not finish.';
      summaryColor = firmwareErrorText;
    } else {
      summary = 'Update finished.';
      summaryColor = AppTheme.successText;
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              summary,
              style: TextStyle(
                color: summaryColor,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ),
          if (running)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Do not switch off the boxes or the SC-1. The boxes restart, '
                'once for the firmware and once for the patch.',
                style: TextStyle(color: AppTheme.textMuted, height: 1.4),
              ),
            ),
          if (lostContact)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'The app lost contact with the SC-1. It keeps trying. The '
                'update may still be running.',
                style: TextStyle(color: firmwareErrorText, height: 1.4),
              ),
            ),
          const SizedBox(height: 8),
          for (final d in job.devices)
            FirmwareJobRow(device: d, accent: accent),
          if (running) ...[
            const SizedBox(height: 4),
            if (stopRequested)
              const Text(
                'Stopping after the boxes being updated now.',
                style: TextStyle(color: AppTheme.textMuted),
              )
            else
              OutlinedButton(
                onPressed: onStop,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: firmwareErrorText,
                  side: const BorderSide(color: AppTheme.brandError),
                ),
                child: const Text('Stop remaining'),
              ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onDismiss,
                style: _minHeight48,
                child: const Text('Close'),
              ),
            ),
        ],
      ),
    );
  }
}

class FirmwareJobRow extends StatelessWidget {
  final FwJobDevice device;
  final Color accent;
  const FirmwareJobRow({super.key, required this.device, required this.accent});

  @override
  Widget build(BuildContext context) {
    final state = device.state;
    final failed = state == FwDeviceState.failed;
    final done = state == FwDeviceState.done;
    final Widget icon;
    if (state.active) {
      icon = SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: accent),
      );
    } else if (done) {
      icon = const Icon(
        Icons.check_circle,
        size: 20,
        color: AppTheme.successText,
      );
    } else if (failed) {
      icon = const Icon(Icons.error, size: 20, color: AppTheme.brandError);
    } else {
      icon = Icon(
        state == FwDeviceState.skipped
            ? Icons.remove_circle_outline
            : Icons.schedule,
        size: 20,
        color: AppTheme.textMuted,
      );
    }
    final versions =
        done &&
                device.versionBefore != null &&
                device.versionAfter != null &&
                device.versionBefore != device.versionAfter
            ? '${device.versionBefore} -> ${device.versionAfter}'
            : null;
    final message = device.message;
    final showMessage = message != null && (failed || done);
    final label =
        '${device.displayName}: ${device.stateLabel}'
        '${showMessage ? '. $message' : ''}';
    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: failed ? AppTheme.brandErrorBackground : null,
          borderRadius: BorderRadius.circular(8),
          border: failed ? Border.all(color: AppTheme.brandError) : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: icon),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.displayName,
                    style: TextStyle(
                      color: failed ? firmwareErrorText : AppTheme.textMain,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    versions == null
                        ? device.stateLabel
                        : '${device.stateLabel}  ($versions)',
                    style: TextStyle(
                      color: failed ? firmwareErrorText : AppTheme.textMuted,
                      fontSize: 12,
                    ),
                  ),
                  if (showMessage)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        message,
                        style: TextStyle(
                          color: failed ? firmwareErrorText : AppTheme.textMuted,
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The SC-1 would not start an update, it could not be sent, or a chosen
/// file can't be used.
class FirmwareProblemPanel extends StatelessWidget {
  final FirmwareFailure failure;
  final VoidCallback onDismiss;
  const FirmwareProblemPanel({
    super.key,
    required this.failure,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.brandErrorBackground,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.brandError),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              failure.message,
              style: TextStyle(
                color: firmwareErrorText,
                fontWeight: FontWeight.bold,
                height: 1.4,
              ),
            ),
            for (final reason in failure.reasons)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '\u2022 $reason',
                  style: TextStyle(color: firmwareErrorText, height: 1.4),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onDismiss,
                style: _minHeight48,
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks the installer to confirm before anything is sent. True = go ahead.
/// [firmware] / [patch] are the files that will be sent (null: not sent);
/// [goingBack] is how many boxes run a newer version than [version].
Future<bool> confirmFirmwareAction(
  BuildContext context, {
  required FirmwareKind kind,
  required List<String> names,
  required String version,
  required FirmwareFile? firmware,
  required FirmwareFile? patch,
  required int goingBack,
}) async {
  final product = kind.product;
  final count = names.length;
  final boxes = count == 1 ? '1 $product box' : '$count $product boxes';
  final steps = [
    if (firmware != null)
      'The firmware ${firmware.versionLabel} (${firmware.name}) on the boxes '
          'that do not run $version.',
    if (patch != null)
      '${firmware != null ? 'Then the' : 'The'} Authentic patch '
          '(${patch.name}).',
  ];
  final result = await showDialog<bool>(
    context: context,
    builder:
        (ctx) => AlertDialog(
          backgroundColor: AppTheme.backgroundLight,
          scrollable: true,
          title: Text(
            'Update $boxes?',
            style: const TextStyle(color: AppTheme.textMain),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final name in names)
                Text(
                  '\u2022 $name',
                  style: const TextStyle(
                    color: AppTheme.textMain,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: 12),
              const Text(
                'Each box gets only what it lacks:',
                style: TextStyle(color: AppTheme.textMain, height: 1.4),
              ),
              for (final (i, step) in steps.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '${i + 1}. $step',
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      height: 1.4,
                    ),
                  ),
                ),
              if (goingBack > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    goingBack == 1
                        ? '1 of them runs a newer version. It will go back to '
                            '$version.'
                        : '$goingBack of them run a newer version. They will '
                            'go back to $version.',
                    style: const TextStyle(
                      color: AppTheme.warningText,
                      height: 1.4,
                    ),
                  ),
                ),
              if ((firmware != null && !firmware.known) ||
                  (patch != null && !patch.known))
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'A file is not in this app\'s list of known files. Send it '
                    'only if you are sure it is the right one.',
                    style: TextStyle(color: AppTheme.warningText, height: 1.4),
                  ),
                ),
              const SizedBox(height: 12),
              for (final line in const [
                'Do not switch off the boxes or the SC-1 during the update.',
                'The boxes restart.',
                'Some settings, such as the channel, may be reset by the '
                    'update.',
                'Disconnect the boxes from their peers first.',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '\u2022 $line',
                    style: const TextStyle(
                      color: AppTheme.textMuted,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              style: _minHeight48,
              child: const Text(
                'Cancel',
                style: TextStyle(color: AppTheme.textMuted),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 48),
                backgroundColor:
                    kind == FirmwareKind.tx
                        ? AppTheme.typeSource
                        : AppTheme.typeDisplay,
                foregroundColor: AppTheme.onAccent,
              ),
              child: const Text('Update'),
            ),
          ],
        ),
  );
  return result == true;
}

/// Asks which version a firmware file the app does not know installs.
/// Null when the installer cancels.
Future<String?> askFirmwareVersion(
  BuildContext context,
  FirmwareFile file,
) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _VersionDialog(file: file),
  );
}

class _VersionDialog extends StatefulWidget {
  final FirmwareFile file;
  const _VersionDialog({required this.file});

  @override
  State<_VersionDialog> createState() => _VersionDialogState();
}

class _VersionDialogState extends State<_VersionDialog> {
  final TextEditingController _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final version = FirmwareVersion.normalize(_text.text);
    if (version == null) {
      setState(() => _error = 'Write it like A9.19.11.');
      return;
    }
    Navigator.pop(context, version);
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.file.kind?.product ?? 'box';
    return AlertDialog(
      backgroundColor: AppTheme.backgroundLight,
      scrollable: true,
      title: const Text(
        'Which version is this?',
        style: TextStyle(color: AppTheme.textMain),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.file.name} is $product firmware, but it is not in this '
            'app\'s list of known files. Type the version it installs, as '
            'written by Authentic (for example A9.19.11). The SC-1 checks '
            'each box for this version afterwards.',
            style: const TextStyle(color: AppTheme.textMain, height: 1.4),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: 'Version',
              hintText: 'A9.19.11',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: _minHeight48,
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        FilledButton(
          onPressed: _submit,
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          child: const Text('Use this version'),
        ),
      ],
    );
  }
}
