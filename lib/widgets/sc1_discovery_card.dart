import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Whether the SC-1 this phone uses answered the last time the app asked it
/// for its device list.
enum Sc1Link { checking, online, unreachable }

/// The color of the SC1 type badge in Discovery, beside RX (blue) and TX
/// (purple).
const Color sc1TypeColor = AppTheme.brandTextSecondary;

/// The SC-1 this phone uses, shown in Discovery above the Tx/Rx it found.
///
/// The SC-1 is not a box: it is not adopted into a room, so the card has no
/// Adopt button. It shows the name the SC-1 announces on the network (for
/// example "SC1-2063") and the address the app talks to.
class Sc1DiscoveryCard extends StatelessWidget {
  final String name;
  final String ip;
  final Sc1Link link;

  const Sc1DiscoveryCard({
    super.key,
    required this.name,
    required this.ip,
    required this.link,
  });

  @override
  Widget build(BuildContext context) {
    final online = link == Sc1Link.online;
    final unreachable = link == Sc1Link.unreachable;
    final statusColor =
        online
            ? AppTheme.brandSuccess
            : unreachable
            ? AppTheme.brandError
            : AppTheme.brandTextMuted;
    final statusText =
        online
            ? 'Online'
            : unreachable
            ? "Can't reach"
            : 'Checking...';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color:
            unreachable
                ? Color.alphaBlend(
                  AppTheme.brandErrorBackground,
                  AppTheme.brandCard,
                )
                : AppTheme.brandCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color:
              unreachable
                  ? AppTheme.brandError
                  : online
                  ? AppTheme.brandSuccess.withValues(alpha: 0.5)
                  : AppTheme.brandBorder,
          width: online ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: sc1TypeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.hub_rounded,
                    color: sc1TypeColor,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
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
                              color: sc1TypeColor.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'SC1',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: sc1TypeColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        ip,
                        style: const TextStyle(
                          color: AppTheme.brandTextMuted,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Row(
              children: [
                Icon(
                  Icons.router_rounded,
                  size: 12,
                  color: AppTheme.brandTextMuted,
                ),
                SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Controller: finds and switches the Tx/Rx',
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
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.circle, size: 8, color: statusColor),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          statusText,
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (link != Sc1Link.checking) ...[
                  const SizedBox(width: 16),
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.4),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      online ? 'Connected ✓' : 'Not connected',
                      style: TextStyle(
                        color: online ? AppTheme.successText : AppTheme.brandError,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
