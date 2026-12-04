import 'package:flutter/material.dart';

import '../app/router.dart';
import '../models/pickup.dart';
import '../providers/app_state.dart';
import '../widgets/recircle_branding.dart';
import 'nearby_partners_screen.dart';
import 'notifications_screen.dart';
import 'pickup_booking_screen.dart';
import 'pickup_tracking_screen.dart';
import 'rewards_screen.dart';

const _canvas = Color(0xFFF8F7F2);
const _surface = Color(0xFFFFFFFF);
const _primary = Color(0xFF174C3C);
const _interactive = Color(0xFF2D8061);
const _mint = Color(0xFFDCEFE2);
const _warm = Color(0xFFE9B76A);
const _ink = Color(0xFF1F3028);
const _muted = Color(0xFF68776F);
const _line = Color(0xFFE7EAE5);

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.appState,
    required this.onNavigateToTab,
  });

  final AppState appState;
  final Function(int index, {String? actionMode}) onNavigateToTab;

  Future<void> _refresh() async {
    final refreshes = <Future<void>>[appState.refreshRequests()];
    if (appState.isAuthenticated) {
      refreshes.add(appState.refreshNotifications());
    }
    try {
      await Future.wait(refreshes);
    } catch (_) {
      // AppState retains its records and exposes the actual error for retry.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _canvas,
    appBar: AppBar(
      toolbarHeight: 64,
      backgroundColor: _canvas,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 20,
      title: const ReCircleLogo(width: 112),
      actions: [
        AnimatedBuilder(
          animation: appState,
          builder: (context, _) {
            final unread = appState.unreadNotificationCount;
            return IconButton(
              tooltip: unread == 0
                  ? 'Notifications'
                  : 'Notifications, $unread unread',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => NotificationsScreen(appState: appState),
                ),
              ),
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.notifications_none_rounded),
                  if (unread > 0)
                    Positioned(
                      right: -6,
                      top: -5,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 17),
                        height: 17,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: Color(0xFFB94C44),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          unread > 99 ? '99+' : '$unread',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        AnimatedBuilder(
          animation: appState,
          builder: (context, _) {
            final name = appState.user.name.trim();
            final initial = name.isEmpty || name == 'Your Name'
                ? 'R'
                : name.characters.first.toUpperCase();
            return IconButton(
              tooltip: 'Profile',
              onPressed: () => onNavigateToTab(AppTab.profile.index),
              icon: CircleAvatar(
                radius: 17,
                backgroundColor: _mint,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: _primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 10),
      ],
    ),
    body: AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final pickups = appState.pickups;
        final recentPickups = List<Pickup>.of(pickups)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final displayName = _displayName(appState.user.name);
        final firstName = displayName.split(RegExp(r'\s+')).first;
        return RefreshIndicator(
          color: _interactive,
          onRefresh: _refresh,
          child: ListView(
            key: const ValueKey<String>('customer-dashboard-scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              _WelcomeHeader(name: firstName),
              if (appState.requestError != null && pickups.isNotEmpty) ...[
                const SizedBox(height: 12),
                _InlineRetryCard(
                  message: appState.requestError!,
                  onRetry: _refresh,
                ),
              ],
              const SizedBox(height: 20),
              _RewardsCard(
                onViewHistory: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => RewardsScreen(appState: appState),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              _SectionHeader(
                title: 'Quick actions',
                subtitle: 'A good next step starts here.',
              ),
              const SizedBox(height: 12),
              _QuickActions(
                onAnalyze: () => onNavigateToTab(AppTab.scan.index),
                onFindPartners: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => NearbyPartnersScreen(appState: appState),
                  ),
                ),
                onBookPickup: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PickupBookingScreen(appState: appState),
                  ),
                ),
                onViewPickups: () => onNavigateToTab(AppTab.pickups.index),
              ),
              const SizedBox(height: 28),
              _PickupsOverview(
                appState: appState,
                onRetry: _refresh,
                onViewAll: () => onNavigateToTab(AppTab.pickups.index),
              ),
              const SizedBox(height: 28),
              _RecentActivity(
                pickups: recentPickups.take(3).toList(),
                isLoading: appState.loadingRequests,
                hasLoaded: appState.sessionReady,
                error: appState.requestError,
                onRetry: _refresh,
                onViewAll: () => onNavigateToTab(AppTab.pickups.index),
                onBookPickup: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PickupBookingScreen(appState: appState),
                  ),
                ),
                onOpen: (pickup) => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PickupTrackingScreen(
                      pickup: pickup,
                      appState: appState,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              _EnvironmentalImpact(appState: appState),
              const SizedBox(height: 28),
              _HowItWorks(
                onAnalyze: () => onNavigateToTab(AppTab.scan.index),
                onFindPartners: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => NearbyPartnersScreen(appState: appState),
                  ),
                ),
                onViewPickups: () => onNavigateToTab(AppTab.pickups.index),
              ),
            ],
          ),
        );
      },
    ),
  );

  String _displayName(String value) {
    final name = value.trim();
    if (name.isEmpty || name == 'Your Name' || name == 'ReCircle User') {
      return 'there';
    }
    return name;
  }
}

class _WelcomeHeader extends StatelessWidget {
  const _WelcomeHeader({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Welcome, $name',
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: _ink,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      const SizedBox(height: 5),
      const Text(
        'Reuse first. Recycle when needed.',
        style: TextStyle(color: _muted, fontSize: 14, height: 1.35),
      ),
    ],
  );
}

class _RewardsCard extends StatelessWidget {
  const _RewardsCard({required this.onViewHistory});
  final VoidCallback onViewHistory;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: _primary,
      borderRadius: BorderRadius.circular(22),
      boxShadow: [
        BoxShadow(
          color: _primary.withValues(alpha: 0.13),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.stars_rounded, color: _warm, size: 23),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'REWARD WALLET',
                style: TextStyle(
                  color: Color(0xFFDCEFE2),
                  fontSize: 11,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                'Coming soon',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Rewards are on the way',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Verified points for eligible completed collections will appear here when rewards are connected.',
          style: TextStyle(color: Color(0xFFDCE8E1), fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onViewHistory,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
            ),
            icon: const Icon(Icons.history_rounded, size: 18),
            label: const Text('View reward activity'),
          ),
        ),
      ],
    ),
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.subtitle, this.action});
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: _ink,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.25,
              ),
            ),
            if (subtitle case final subtitle?) ...[
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(color: _muted, fontSize: 12.5),
              ),
            ],
          ],
        ),
      ),
      ?action,
    ],
  );
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.onAnalyze,
    required this.onFindPartners,
    required this.onBookPickup,
    required this.onViewPickups,
  });

  final VoidCallback onAnalyze;
  final VoidCallback onFindPartners;
  final VoidCallback onBookPickup;
  final VoidCallback onViewPickups;

  @override
  Widget build(BuildContext context) => GridView.count(
    crossAxisCount: 2,
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
    mainAxisExtent: 92,
    children: [
      _QuickActionTile(
        icon: Icons.center_focus_strong_rounded,
        label: 'Analyze E-Waste',
        onTap: onAnalyze,
      ),
      _QuickActionTile(
        icon: Icons.location_on_outlined,
        label: 'Find Collection Partners',
        onTap: onFindPartners,
      ),
      _QuickActionTile(
        icon: Icons.local_shipping_outlined,
        label: 'Book a Pickup',
        onTap: onBookPickup,
      ),
      _QuickActionTile(
        icon: Icons.receipt_long_outlined,
        label: 'My Pickup Requests',
        onTap: onViewPickups,
      ),
    ],
  );
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: _surface,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: _mint,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: _primary, size: 20),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PickupsOverview extends StatelessWidget {
  const _PickupsOverview({
    required this.appState,
    required this.onRetry,
    required this.onViewAll,
  });

  final AppState appState;
  final Future<void> Function() onRetry;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    final pickups = appState.pickups;
    final waitingForFirstResponse =
        pickups.isEmpty && (appState.loadingRequests || !appState.sessionReady);
    final failedBeforeFirstResponse =
        pickups.isEmpty && appState.requestError != null;
    if (waitingForFirstResponse || failedBeforeFirstResponse) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeader(
            title: 'My pickups',
            subtitle: 'Your collection requests, at a glance.',
          ),
          const SizedBox(height: 12),
          if (waitingForFirstResponse)
            const _LoadingCard(label: 'Loading your pickup requests…')
          else
            _InlineRetryCard(message: appState.requestError!, onRetry: onRetry),
        ],
      );
    }

    final counts = <({String label, int value, IconData icon})>[
      (
        label: 'Total requests',
        value: pickups.length,
        icon: Icons.inbox_outlined,
      ),
      (
        label: 'Submitted',
        value: _count(pickups, PickupStatus.booked),
        icon: Icons.schedule_rounded,
      ),
      (
        label: 'Accepted',
        value: _count(pickups, PickupStatus.partnerAssigned),
        icon: Icons.handshake_outlined,
      ),
      (
        label: 'Collected',
        value: _count(pickups, PickupStatus.collected),
        icon: Icons.inventory_2_outlined,
      ),
      (
        label: 'Processing',
        value: _count(pickups, PickupStatus.processing),
        icon: Icons.factory_outlined,
      ),
      (
        label: 'Completed',
        value: _count(pickups, PickupStatus.completed),
        icon: Icons.task_alt_rounded,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: 'My pickups',
          subtitle: 'Your collection requests, at a glance.',
          action: _TextAction(label: 'See all', onTap: onViewAll),
        ),
        if (appState.loadingRequests) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(
            minHeight: 2,
            color: _interactive,
            backgroundColor: _mint,
          ),
        ],
        const SizedBox(height: 12),
        GridView.builder(
          itemCount: counts.length,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: 88,
          ),
          itemBuilder: (context, index) => _CountCard(
            label: counts[index].label,
            count: counts[index].value,
            icon: counts[index].icon,
            highlight: index == 0,
          ),
        ),
      ],
    );
  }

  static int _count(List<Pickup> pickups, PickupStatus status) =>
      pickups.where((pickup) => pickup.status == status).length;
}

class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.label,
    required this.count,
    required this.icon,
    required this.highlight,
  });

  final String label;
  final int count;
  final IconData icon;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: '$label: $count',
    child: Container(
      key: ValueKey<String>('pickup-card-$label'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: highlight ? _mint : _line),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: highlight ? _mint : _canvas,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: _interactive, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$count',
                  key: ValueKey<String>('pickup-count-$label'),
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 19,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _RecentActivity extends StatelessWidget {
  const _RecentActivity({
    required this.pickups,
    required this.isLoading,
    required this.hasLoaded,
    required this.error,
    required this.onRetry,
    required this.onViewAll,
    required this.onBookPickup,
    required this.onOpen,
  });

  final List<Pickup> pickups;
  final bool isLoading;
  final bool hasLoaded;
  final String? error;
  final Future<void> Function() onRetry;
  final VoidCallback onViewAll;
  final VoidCallback onBookPickup;
  final ValueChanged<Pickup> onOpen;

  @override
  Widget build(BuildContext context) {
    final waiting = pickups.isEmpty && (isLoading || !hasLoaded);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: 'Recent activity',
          subtitle: 'The latest updates on your pickups.',
          action: pickups.isEmpty
              ? null
              : _TextAction(label: 'See all', onTap: onViewAll),
        ),
        const SizedBox(height: 12),
        if (waiting)
          const _LoadingCard(label: 'Loading recent activity…')
        else if (pickups.isEmpty && error != null)
          _InlineRetryCard(message: error!, onRetry: onRetry)
        else if (pickups.isEmpty)
          _EmptyActivity(onBookPickup: onBookPickup),
        for (final pickup in pickups) ...[
          _RecentPickupCard(pickup: pickup, onTap: () => onOpen(pickup)),
          if (pickup != pickups.last) const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _RecentPickupCard extends StatelessWidget {
  const _RecentPickupCard({required this.pickup, required this.onTap});
  final Pickup pickup;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final date = [
      pickup.preferredDate,
      pickup.preferredTime,
    ].where((value) => value.trim().isNotEmpty).join(' · ');
    return Material(
      color: _surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      pickup.itemName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusPill(label: _statusLabel(pickup.status)),
                ],
              ),
              const SizedBox(height: 11),
              if ((pickup.partnerName ?? '').trim().isNotEmpty) ...[
                _PickupMeta(
                  icon: Icons.handshake_outlined,
                  text: 'Partner · ${pickup.partnerName}',
                ),
                const SizedBox(height: 6),
              ],
              _PickupMeta(
                icon: Icons.event_outlined,
                text: date.isEmpty ? 'Schedule to be confirmed' : date,
              ),
              const SizedBox(height: 6),
              _PickupMeta(
                icon: Icons.tag_rounded,
                text: 'Request ${_shortId(pickup.id)}',
              ),
              const SizedBox(height: 10),
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'View details',
                    style: TextStyle(
                      color: _interactive,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(width: 4),
                  Icon(
                    Icons.arrow_forward_rounded,
                    color: _interactive,
                    size: 15,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PickupMeta extends StatelessWidget {
  const _PickupMeta({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 15, color: _muted),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _muted, fontSize: 12),
        ),
      ),
    ],
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 130),
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: _mint,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: _primary,
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

String _statusLabel(PickupStatus status) => switch (status) {
  PickupStatus.booked => 'Submitted',
  PickupStatus.partnerAssigned => 'Accepted',
  PickupStatus.pickupInProgress => 'Pickup in progress',
  PickupStatus.collected => 'Collected',
  PickupStatus.processing => 'Processing',
  PickupStatus.completed => 'Completed',
  PickupStatus.cancelled => 'Cancelled',
};

String _shortId(String id) {
  if (id.length <= 12) return id;
  return '${id.substring(0, 6)}…${id.substring(id.length - 4)}';
}

class _EmptyActivity extends StatelessWidget {
  const _EmptyActivity({required this.onBookPickup});
  final VoidCallback onBookPickup;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _line),
    ),
    child: Column(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: const BoxDecoration(color: _mint, shape: BoxShape.circle),
          child: const Icon(Icons.inventory_2_outlined, color: _primary),
        ),
        const SizedBox(height: 10),
        const Text(
          'No pickup requests yet',
          style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        const Text(
          'Your collection updates will appear here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, fontSize: 12.5),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onBookPickup,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Book a pickup'),
          style: OutlinedButton.styleFrom(
            foregroundColor: _primary,
            side: const BorderSide(color: _interactive),
          ),
        ),
      ],
    ),
  );
}

class _EnvironmentalImpact extends StatelessWidget {
  const _EnvironmentalImpact({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final stats = appState.impactStats;
    final hasEstimate = stats.estimatedWasteDivertedKg > 0;
    final formattedWeight = stats.estimatedWasteDivertedKg >= 10
        ? stats.estimatedWasteDivertedKg.toStringAsFixed(1)
        : stats.estimatedWasteDivertedKg.toStringAsFixed(2);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _mint,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _primary.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeader(
            title: 'Your environmental impact',
            subtitle: 'A small choice can make a meaningful difference.',
          ),
          const SizedBox(height: 15),
          Row(
            children: [
              Expanded(
                child: _ImpactMetric(
                  icon: Icons.inventory_2_outlined,
                  value: '${appState.pickups.length}',
                  label: 'Pickup requests',
                ),
              ),
              Container(
                width: 1,
                height: 44,
                color: _primary.withValues(alpha: 0.14),
              ),
              Expanded(
                child: _ImpactMetric(
                  icon: Icons.eco_outlined,
                  value: hasEstimate ? '$formattedWeight kg' : '—',
                  label: 'Estimated e-waste',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Weight is an estimate based on category averages, not a physical measurement or verified recycling result.',
            style: TextStyle(color: _muted, fontSize: 11.5, height: 1.35),
          ),
        ],
      ),
    );
  }
}

class _ImpactMetric extends StatelessWidget {
  const _ImpactMetric({
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      children: [
        Icon(icon, color: _primary, size: 20),
        const SizedBox(height: 5),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: _primary,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted, fontSize: 11),
        ),
      ],
    ),
  );
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({
    required this.onAnalyze,
    required this.onFindPartners,
    required this.onViewPickups,
  });
  final VoidCallback onAnalyze;
  final VoidCallback onFindPartners;
  final VoidCallback onViewPickups;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _SectionHeader(
        title: 'How ReCircle works',
        subtitle: 'From an old device to its next useful chapter.',
      ),
      const SizedBox(height: 14),
      _StepCard(
        number: '01',
        icon: Icons.center_focus_strong_rounded,
        title: 'Analyze your e-waste',
        subtitle: 'Understand the item and explore reuse options first.',
        onTap: onAnalyze,
      ),
      const _StepConnector(),
      _StepCard(
        number: '02',
        icon: Icons.handshake_outlined,
        title: 'Connect with a collection partner',
        subtitle:
            'Find a partner and arrange a pickup when recycling is needed.',
        onTap: onFindPartners,
      ),
      const _StepConnector(),
      _StepCard(
        number: '03',
        icon: Icons.local_shipping_outlined,
        title: 'Track your pickup',
        subtitle:
            'Follow each update. Eligible rewards will appear when available.',
        onTap: onViewPickups,
      ),
    ],
  );
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.number,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final String number;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: _surface,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            Text(
              number,
              style: const TextStyle(
                color: _interactive,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: _mint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: _primary, size: 20),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 11.5,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.arrow_forward_ios_rounded,
              color: _muted,
              size: 14,
            ),
          ],
        ),
      ),
    ),
  );
}

class _StepConnector extends StatelessWidget {
  const _StepConnector();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 32),
    child: Container(width: 1, height: 12, color: _line),
  );
}

class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: _interactive,
      minimumSize: const Size(48, 36),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
    ),
    child: Text(label),
  );
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _line),
    ),
    child: Row(
      children: [
        const Icon(Icons.hourglass_top_rounded, color: _interactive, size: 18),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}

class _InlineRetryCard extends StatelessWidget {
  const _InlineRetryCard({required this.message, required this.onRetry});
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFE9C6BC)),
    ),
    child: Row(
      children: [
        const Icon(Icons.cloud_off_outlined, color: Color(0xFF9B463E)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: _ink, fontSize: 12.5, height: 1.3),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}
