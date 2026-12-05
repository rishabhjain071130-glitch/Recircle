import 'package:flutter/material.dart';

import '../providers/app_state.dart';
import '../widgets/recircle_branding.dart';

class RewardsScreen extends StatelessWidget {
  const RewardsScreen({super.key, required this.appState});

  // Kept for existing navigation call sites. Rewards are not connected to a
  // persistent backend balance or ledger yet, so no local points are shown.
  final AppState appState;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF8F7F2),
    appBar: AppBar(
      title: const ReCircleBrandTitle('ReCircle Rewards'),
      backgroundColor: const Color(0xFFF8F7F2),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFE7EAE5)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF174C3C).withValues(alpha: 0.04),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 34,
                  backgroundColor: Color(0xFFDCEFE2),
                  child: Icon(
                    Icons.stars_rounded,
                    color: Color(0xFF174C3C),
                    size: 34,
                  ),
                ),
                SizedBox(height: 18),
                Text(
                  'Rewards are coming soon',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFF174C3C),
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'A real points balance and activity history are not available yet. '
                  'The app has no persistent rewards balance or ledger.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFF68776F),
                    fontSize: 14,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
