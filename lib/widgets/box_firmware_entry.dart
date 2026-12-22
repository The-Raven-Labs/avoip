import 'package:flutter/material.dart';

import '../screens/box_firmware_screen.dart';
import '../theme/app_theme.dart';

/// The Utilities entry that opens the Tx/Rx box firmware screen.
class BoxFirmwareEntry extends StatelessWidget {
  const BoxFirmwareEntry({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.highlightGrey,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Tx / Rx box firmware',
            style: TextStyle(
              color: AppTheme.textMain,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Updates the firmware inside the VTX1 and VRX1 boxes, through the '
            'SC-1, with firmware files you choose on this phone. Only update '
            'when there is a need.',
            style: TextStyle(color: AppTheme.textMuted, height: 1.4),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed:
                () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const BoxFirmwareScreen()),
                ),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: const Icon(Icons.memory),
            label: const Text('Update box firmware'),
          ),
        ],
      ),
    );
  }
}
