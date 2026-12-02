import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shown above every tab while the phone is not connected to an SC-1's controller
/// (over Wi-Fi). Scanning and controlling Rx/Tx need that connection; a software
/// update does not (it goes over Bluetooth), so it is offered right here.
class NoControllerBanner extends StatelessWidget {
  /// Look for the controller on the Wi-Fi.
  final VoidCallback onFind;

  /// Start a Bluetooth software update. Null for people who may not (not admins).
  final VoidCallback? onUpdate;

  const NoControllerBanner({super.key, required this.onFind, this.onUpdate});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: const BoxDecoration(
        color: AppTheme.brandPrimarySoft,
        border: Border(bottom: BorderSide(color: AppTheme.brandBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.wifi_off_rounded, color: AppTheme.brandPrimary),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Not connected to an SC-1 over Wi-Fi',
                  style: TextStyle(
                    color: AppTheme.brandTextPrimary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'To scan and control Rx/Tx, connect this phone to the same Wi-Fi as '
            'your SC-1. A software update needs only Bluetooth.',
            style: TextStyle(
              color: AppTheme.brandTextSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: onFind,
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('Find SC-1'),
              ),
              if (onUpdate != null)
                OutlinedButton.icon(
                  onPressed: onUpdate,
                  icon: const Icon(Icons.system_update_alt, size: 18),
                  label: const Text('Update SC-1 (Bluetooth)'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
