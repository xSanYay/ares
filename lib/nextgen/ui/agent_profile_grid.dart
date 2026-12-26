import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/agent_avatar_store.dart';
import '../nextgen_preferences.dart';
import '../theme/profile_color.dart';

class AgentUnreadRing extends StatelessWidget {
  const AgentUnreadRing({super.key, required this.style, required this.child});

  final NgProfileUnreadGlow style;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (style == NgProfileUnreadGlow.off) return child;
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: style == NgProfileUnreadGlow.soft
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: 0.23),
                  blurRadius: 9,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: accent.withValues(alpha: 0.62), width: 2),
        ),
        child: child,
      ),
    );
  }
}

/// Converts gateway profile identifiers into short, readable display names.
String humanizeAgentProfile(String profile) {
  final value = profile.trim();
  if (value.toLowerCase() == 'finance-advisor') return 'Finance';
  if (value.toLowerCase() == 'dev-san' || value.toLowerCase() == 'devsan') {
    return 'DevSan';
  }
  final separated = value.replaceAllMapped(
    RegExp(r'([a-z0-9])([A-Z])'),
    (match) => '${match[1]} ${match[2]}',
  );
  return separated
      .split(RegExp(r'[-_\s]+'))
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

/// A circular, display-only avatar by default.
class AgentProfileAvatar extends StatefulWidget {
  const AgentProfileAvatar({
    super.key,
    required this.store,
    required this.profile,
    required this.size,
    this.interactive = false,
    this.onTap,
    this.unread = false,
  });

  final AgentAvatarStore store;
  final String profile;
  final double size;
  final bool interactive;
  final VoidCallback? onTap;
  final bool unread;

  @override
  State<AgentProfileAvatar> createState() => _AgentProfileAvatarState();
}

class _AgentProfileAvatarState extends State<AgentProfileAvatar> {
  late Future<Uint8List?> _image;

  @override
  void initState() {
    super.initState();
    _image = widget.store.read(widget.profile);
    widget.store.addListener(_reload);
  }

  @override
  void didUpdateWidget(covariant AgentProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_reload);
      widget.store.addListener(_reload);
    }
    if (oldWidget.store != widget.store ||
        oldWidget.profile != widget.profile) {
      _image = widget.store.read(widget.profile);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() => _image = widget.store.read(widget.profile));
  }

  @override
  Widget build(BuildContext context) {
    final diameter = widget.size.isFinite
        ? widget.size.clamp(1.0, 512.0).toDouble()
        : 48.0;
    final tappable = widget.interactive && widget.onTap != null;
    return FutureBuilder<Uint8List?>(
      future: _image,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        final image = bytes == null
            ? _placeholder(context, widget.profile, diameter)
            : Image.memory(
                bytes,
                width: diameter,
                height: diameter,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) =>
                    _placeholder(context, widget.profile, diameter),
              );
        final avatar = ListenableBuilder(
          listenable: NextGenLook.instance,
          builder: (context, child) => AgentUnreadRing(
            style: widget.unread
                ? NextGenLook.instance.profileUnreadGlow
                : NgProfileUnreadGlow.off,
            child: child!,
          ),
          child: Container(
            width: diameter,
            height: diameter,
            decoration: const BoxDecoration(shape: BoxShape.circle),
            foregroundDecoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: agentProfileColor(context, widget.profile),
                width: 1.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: image,
          ),
        );
        return Semantics(
          image: true,
          label:
              '${humanizeAgentProfile(widget.profile)} avatar'
              '${widget.unread ? ', unread' : ''}',
          child: tappable
              ? GestureDetector(onTap: widget.onTap, child: avatar)
              : avatar,
        );
      },
    );
  }

  Widget _placeholder(BuildContext context, String profile, double diameter) =>
      ColoredBox(
        color: agentProfileColor(context, profile).withValues(alpha: 0.16),
        child: Center(
          child: Text(
            humanizeAgentProfile(profile).characters.firstOrNull ?? '?',
            style: TextStyle(
              fontSize: diameter * 0.42,
              fontWeight: FontWeight.w600,
              color: agentProfileColor(context, profile),
            ),
          ),
        ),
      );
}

/// Selectable, borderless profile tiles with a compact phone layout.
/// Tap to open a profile; long-press for explicit avatar change/reset actions.
class AgentProfileGrid extends StatelessWidget {
  const AgentProfileGrid({
    super.key,
    required this.store,
    required this.profiles,
    required this.active,
    required this.onSelect,
    this.unreadProfiles = const <String>{},
  });

  final AgentAvatarStore store;
  final List<String> profiles;
  final String? active;
  final ValueChanged<String> onSelect;
  final Set<String> unreadProfiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 900
          ? 4
          : constraints.maxWidth >= 600
          ? 3
          : 2;
      final tileWidth = (constraints.maxWidth - (columns - 1) * 16) / columns;
      final rows = (profiles.length / columns).ceil();
      final labelSpace = MediaQuery.textScalerOf(context).scale(26) + 24;
      final availablePerRow = rows > 0
          ? (constraints.maxHeight - (rows - 1) * 12) / rows
          : constraints.maxHeight;
      final fits = rows <= 3 && availablePerRow >= 56 + labelSpace;
      final avatarSize = (tileWidth * 0.72).clamp(56.0, 144.0).toDouble();
      final tileHeight = fits
          ? (avatarSize + labelSpace)
                .clamp(56 + labelSpace, availablePerRow)
                .toDouble()
          : avatarSize + labelSpace;
      final diameter = tileHeight - labelSpace;
      return GridView.builder(
        shrinkWrap: true,
        physics: fits ? const NeverScrollableScrollPhysics() : null,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 16,
          mainAxisSpacing: 12,
          mainAxisExtent: tileHeight,
        ),
        itemCount: profiles.length,
        itemBuilder: (context, index) {
          final profile = profiles[index];
          final isActive = profile == active;
          return Semantics(
            button: true,
            selected: isActive,
            label:
                '${humanizeAgentProfile(profile)}'
                '${unreadProfiles.contains(profile) ? ', unread' : ''}',
            hint: 'Tap to open. Long-press for avatar options.',
            child: InkWell(
              onTap: () => onSelect(profile),
              onLongPress: () => _showAvatarOptions(context, profile),
              borderRadius: BorderRadius.circular(18),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AgentProfileAvatar(
                    store: store,
                    profile: profile,
                    size: diameter,
                    unread: unreadProfiles.contains(profile),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          humanizeAgentProfile(profile),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      if (isActive) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.check_circle,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );

  Future<void> _showAvatarOptions(BuildContext context, String profile) async {
    final bytes = await store.read(profile);
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Change avatar'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _chooseAndPreview(context, profile);
              },
            ),
            if (bytes != null)
              ListTile(
                leading: const Icon(Icons.restart_alt),
                title: const Text('Reset avatar'),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  await store.reset(profile);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Avatar reset')),
                    );
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseAndPreview(BuildContext context, String profile) async {
    try {
      final selection = await store.pickImage();
      if (!context.mounted) return;
      if (selection.status == AgentAvatarPickStatus.cancelled) return;
      if (selection.status == AgentAvatarPickStatus.invalid) {
        _showInvalidPng(context);
        return;
      }
      final bytes = selection.bytes!;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Preview ${humanizeAgentProfile(profile)} avatar'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipOval(
                child: Image.memory(
                  bytes,
                  width: 192,
                  height: 192,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox(
                    width: 192,
                    height: 192,
                    child: Icon(Icons.broken_image_outlined, size: 40),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'This circular preview shows how the image will be cropped.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Use avatar'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final saved = await store.saveBytes(profile, bytes);
      if (!context.mounted) return;
      if (!saved) {
        _showInvalidPng(context);
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Avatar updated')));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the image picker')),
        );
      }
    }
  }

  void _showInvalidPng(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Choose a PNG image under 8 MB with supported dimensions.',
        ),
      ),
    );
  }
}
