import 'package:flutter/material.dart';

import '../models/pickup.dart';
import '../providers/app_state.dart';
import '../widgets/recircle_branding.dart';
import 'notifications_screen.dart';
import 'pickups_screen.dart';

const _canvas = Color(0xFFF8F7F2);
const _card = Color(0xFFFFFFFF);
const _primary = Color(0xFF174C3C);
const _interactive = Color(0xFF2D8061);
const _mint = Color(0xFFDCEFE2);
const _warm = Color(0xFFE9B76A);
const _ink = Color(0xFF1F3028);
const _muted = Color(0xFF68776F);
const _line = Color(0xFFE7EAE5);

class ProfileScreen extends StatefulWidget {
  final AppState appState;

  const ProfileScreen({super.key, required this.appState});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Future<void> _refresh() async {
    try {
      await widget.appState.refreshRequests();
    } catch (_) {
      // AppState preserves loaded records and exposes the API error for retry.
    }
  }

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You can sign back in to access your account.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: _primary),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.appState.logout();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not sign out. Please try again.')),
      );
    }
  }

  void _showPrivacyInfo() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Privacy and security'),
        content: const Text(
          'Your password and sign-in credentials are never displayed in your profile. '
          'Profile details are read-only because customer profile updates are not '
          'supported by the current service.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _canvas,
    appBar: AppBar(
      title: const ReCircleBrandTitle('Your Profile'),
      backgroundColor: _canvas,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    body: AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) => RefreshIndicator(
        color: _interactive,
        onRefresh: _refresh,
        child: ListView(
          key: const ValueKey<String>('customer-profile-scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: _profileContent(widget.appState),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _profileContent(AppState state) {
    final user = state.user;
    final pickups = state.pickups;
    final isLoading = state.loadingRequests && pickups.isEmpty;
    final hasUncachedError = state.requestError != null && pickups.isEmpty;
    final initials = _initials(user.name);
    final name = user.name.trim().isEmpty ? 'Customer' : user.name.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProfileHeader(
          name: name,
          email: user.email,
          initials: initials,
          avatarUrl: user.avatarUrl,
          createdAt: user.createdAt,
        ),
        const SizedBox(height: 20),
        const _SectionTitle(
          title: 'Personal information',
          subtitle: 'Details provided by your ReCircle account',
        ),
        const SizedBox(height: 10),
        _SurfaceCard(
          child: Column(
            children: [
              _InfoRow(label: 'Full name', value: user.name),
              _rowDivider(),
              _InfoRow(label: 'Email', value: user.email),
              _rowDivider(),
              _InfoRow(label: 'Phone number', value: user.phone),
              _rowDivider(),
              _InfoRow(label: 'Address', value: user.address),
              _rowDivider(),
              _InfoRow(label: 'City', value: user.city),
              _rowDivider(),
              _InfoRow(label: 'PIN code', value: user.pinCode),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const _ReadOnlyNotice(),
        const SizedBox(height: 24),
        const _SectionTitle(
          title: 'Account activity',
          subtitle: 'Counts from your pickup requests',
        ),
        const SizedBox(height: 10),
        if (isLoading)
          const _StateCard(
            icon: Icons.hourglass_top_rounded,
            message: 'Loading your pickup activity…',
          )
        else if (hasUncachedError)
          _ErrorCard(message: state.requestError!, onRetry: _refresh)
        else ...[
          if (state.requestError != null) ...[
            _ErrorCard(message: state.requestError!, onRetry: _refresh),
            const SizedBox(height: 10),
          ],
          _ActivityCounts(pickups: pickups),
          if (pickups.isEmpty && state.sessionReady) ...[
            const SizedBox(height: 10),
            const _StateCard(
              icon: Icons.inbox_outlined,
              message: 'No pickup activity yet.',
            ),
          ],
        ],
        const SizedBox(height: 24),
        const _SectionTitle(
          title: 'Account settings',
          subtitle: 'Manage account activity and privacy',
        ),
        const SizedBox(height: 10),
        _SurfaceCard(
          child: Column(
            children: [
              _ActionRow(
                icon: Icons.notifications_none_rounded,
                title: 'Notifications',
                subtitle: 'View pickup updates and activity',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => NotificationsScreen(appState: state),
                  ),
                ),
              ),
              _rowDivider(),
              _ActionRow(
                icon: Icons.local_shipping_outlined,
                title: 'Pickup requests',
                subtitle: 'View your requests and current status',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PickupsScreen(appState: state),
                  ),
                ),
              ),
              _rowDivider(),
              _ActionRow(
                icon: Icons.shield_outlined,
                title: 'Privacy and security',
                subtitle: 'How profile details and sign-in are handled',
                onTap: _showPrivacyInfo,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          key: const ValueKey<String>('profile-sign-out'),
          onPressed: _signOut,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Sign out'),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF9B463E),
            side: const BorderSide(color: Color(0xFFD8A59D)),
            minimumSize: const Size.fromHeight(50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _rowDivider() => const Divider(height: 1, indent: 16, endIndent: 16);
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.name,
    required this.email,
    required this.initials,
    required this.avatarUrl,
    required this.createdAt,
  });

  final String name;
  final String email;
  final String initials;
  final String avatarUrl;
  final DateTime? createdAt;

  @override
  Widget build(BuildContext context) => _SurfaceCard(
    padding: const EdgeInsets.all(22),
    child: Column(
      children: [
        CircleAvatar(
          radius: 38,
          backgroundColor: _mint,
          child: avatarUrl.trim().isEmpty
              ? Text(
                  initials,
                  style: const TextStyle(
                    color: _primary,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                  ),
                )
              : ClipOval(
                  child: Image.network(
                    avatarUrl,
                    width: 76,
                    height: 76,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Center(
                      child: Text(
                        initials,
                        style: const TextStyle(
                          color: _primary,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 14),
        Text(
          name,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: _ink,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          email.isEmpty ? 'Email not provided' : email,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: _mint,
            borderRadius: BorderRadius.circular(24),
          ),
          child: const Text(
            'CUSTOMER',
            style: TextStyle(
              color: _primary,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
        ),
        if (createdAt != null) ...[
          const SizedBox(height: 12),
          Text(
            'Member since ${_formatMonth(createdAt!)}',
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
        ],
      ],
    ),
  );
}

class _ActivityCounts extends StatelessWidget {
  const _ActivityCounts({required this.pickups});
  final List<Pickup> pickups;

  @override
  Widget build(BuildContext context) {
    final counts = <({String label, int value, IconData icon})>[
      (
        label: 'Total pickups',
        value: pickups.length,
        icon: Icons.inbox_outlined,
      ),
      (
        label: 'Active pickups',
        value: pickups.where((pickup) => pickup.isActive).length,
        icon: Icons.local_shipping_outlined,
      ),
      (
        label: 'Completed',
        value: pickups
            .where((pickup) => pickup.status == PickupStatus.completed)
            .length,
        icon: Icons.task_alt_rounded,
      ),
      (
        label: 'Cancelled',
        value: pickups
            .where((pickup) => pickup.status == PickupStatus.cancelled)
            .length,
        icon: Icons.cancel_outlined,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 420 ? 2 : 4;
        return GridView.count(
          crossAxisCount: columns,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          mainAxisExtent: 100,
          children: [
            for (final count in counts)
              _ActivityCard(
                label: count.label,
                value: count.value,
                icon: count.icon,
              ),
          ],
        );
      },
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final int value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => _SurfaceCard(
    key: ValueKey<String>(
      'profile-activity-${label.toLowerCase().replaceAll(' ', '-')}',
    ),
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Icon(icon, color: _interactive, size: 20),
        Text(
          '$value',
          style: const TextStyle(
            color: _ink,
            fontSize: 21,
            height: 1,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _muted, fontSize: 11),
        ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: _ink,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 3),
        Text(subtitle, style: const TextStyle(color: _muted, fontSize: 12)),
      ],
    ),
  );
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(6),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _line),
      boxShadow: [
        BoxShadow(
          color: _primary.withValues(alpha: 0.035),
          blurRadius: 14,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    child: child,
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SelectableText(
            value.trim().isEmpty ? 'Not provided' : value.trim(),
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: _ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ReadOnlyNotice extends StatelessWidget {
  const _ReadOnlyNotice();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF7E9),
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: _warm.withValues(alpha: 0.6)),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline_rounded, color: _primary, size: 18),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'Profile details are read-only. Customer profile updates are not supported yet.',
            style: TextStyle(color: _ink, fontSize: 12, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

class _StateCard extends StatelessWidget {
  const _StateCard({required this.icon, required this.message});
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => _SurfaceCard(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        Icon(icon, color: _interactive, size: 20),
        const SizedBox(width: 11),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => _SurfaceCard(
    padding: const EdgeInsets.all(14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.cloud_off_outlined,
          color: Color(0xFF9B463E),
          size: 19,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: _ink, fontSize: 12.5, height: 1.35),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: _card,
    child: ListTile(
      onTap: onTap,
      leading: Container(
        width: 38,
        height: 38,
        decoration: const BoxDecoration(color: _mint, shape: BoxShape.circle),
        child: Icon(icon, color: _primary, size: 19),
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: _ink,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: _muted, fontSize: 11.5),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: _muted),
    ),
  );
}

String _initials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return 'R';
  if (parts.length == 1) return parts.first.characters.first.toUpperCase();
  return '${parts.first.characters.first}${parts.last.characters.first}'
      .toUpperCase();
}

String _formatMonth(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[date.month - 1]} ${date.year}';
}
