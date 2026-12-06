// Per-profile identity and background choices for NextGen chat panes.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/nextgen_theme.dart';
import 'brand.dart';
import 'widgets.dart';

enum NgChatIdentity { agent, ares, custom, hidden }

enum NgChatBackdrop { glow, plain, blue, green, violet, amber }

class NgChatAppearance {
  const NgChatAppearance({
    this.identity = NgChatIdentity.ares,
    this.backdrop = NgChatBackdrop.glow,
    this.customName = '',
  });

  final NgChatIdentity identity;
  final NgChatBackdrop backdrop;
  final String customName;

  String? get customNameOrNull =>
      customName.trim().isEmpty ? null : customName.trim();
}

/// Preferences follow the chat's own connection and profile, even when the
/// app has switched its active gateway elsewhere.
class NgChatAppearanceStore {
  NgChatAppearanceStore({
    required this.preferences,
    required this.connectionId,
    required this.profile,
  });

  final SharedPreferences preferences;
  final String connectionId;
  final String? profile;

  String get _prefix =>
      'nextgen_chat_appearance.${Uri.encodeComponent(connectionId)}.${Uri.encodeComponent(profile ?? '')}';

  NgChatAppearance get value {
    final stored = preferences.getStringList(_prefix);
    if (stored == null || stored.length != 3) return const NgChatAppearance();
    return NgChatAppearance(
      identity: NgChatIdentity.values.firstWhere(
        (item) => item.name == stored[0],
        orElse: () => NgChatIdentity.ares,
      ),
      backdrop: NgChatBackdrop.values.firstWhere(
        (item) => item.name == stored[1],
        orElse: () => NgChatBackdrop.glow,
      ),
      customName: stored[2],
    );
  }

  Future<void> save(NgChatAppearance appearance) async {
    await preferences.setStringList(_prefix, [
      appearance.identity.name,
      appearance.backdrop.name,
      appearance.customName.trim(),
    ]);
  }
}

Future<bool> showNgChatAppearanceSheet(
  BuildContext context, {
  required NgChatAppearanceStore store,
}) async {
  final c = NgColors.of(context);
  final current = store.value;
  var identity = current.identity;
  var backdrop = current.backdrop;
  var customName = current.customName;
  final result = await showNgSheet<NgChatAppearance>(
    context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, refresh) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            24 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Chat appearance',
                style: NgType.title.copyWith(color: c.text),
              ),
              const SizedBox(height: 14),
              Text(
                'New-chat identity',
                style: NgType.label.copyWith(color: c.text2),
              ),
              RadioGroup<NgChatIdentity>(
                groupValue: identity,
                onChanged: (next) {
                  if (next != null) refresh(() => identity = next);
                },
                child: Column(
                  children: [
                    for (final option in NgChatIdentity.values)
                      RadioListTile<NgChatIdentity>(
                        contentPadding: EdgeInsets.zero,
                        title: Text(switch (option) {
                          NgChatIdentity.agent => 'Agent name',
                          NgChatIdentity.ares => 'ARES',
                          NgChatIdentity.custom => 'Custom name',
                          NgChatIdentity.hidden => 'Hidden',
                        }),
                        value: option,
                      ),
                  ],
                ),
              ),
              if (identity == NgChatIdentity.custom)
                TextFormField(
                  initialValue: customName,
                  maxLength: 32,
                  decoration: const InputDecoration(labelText: 'Custom name'),
                  onChanged: (text) => customName = text,
                ),
              const SizedBox(height: 12),
              Text(
                'Chat background',
                style: NgType.label.copyWith(color: c.text2),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in NgChatBackdrop.values)
                    ChoiceChip(
                      label: Text(switch (option) {
                        NgChatBackdrop.glow => 'Glow',
                        NgChatBackdrop.plain => 'Plain',
                        NgChatBackdrop.blue => 'Blue',
                        NgChatBackdrop.green => 'Green',
                        NgChatBackdrop.violet => 'Violet',
                        NgChatBackdrop.amber => 'Amber',
                      }),
                      selected: backdrop == option,
                      onSelected: (_) => refresh(() => backdrop = option),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton(
                  onPressed: () => Navigator.of(sheetContext).pop(
                    NgChatAppearance(
                      identity: identity,
                      backdrop: backdrop,
                      customName: customName,
                    ),
                  ),
                  child: Text(
                    MaterialLocalizations.of(context).saveButtonLabel,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (result == null) return false;
  await store.save(result);
  return true;
}

/// Draws the selected identity above an empty new chat.
Widget? ngChatIdentityHeader(
  BuildContext context,
  NgChatAppearance appearance, {
  required String agentName,
  required double height,
  required double textScale,
}) {
  final title = switch (appearance.identity) {
    NgChatIdentity.agent =>
      agentName.trim().isEmpty ? 'Hermes' : agentName.trim(),
    NgChatIdentity.ares => null,
    NgChatIdentity.custom => appearance.customNameOrNull ?? agentName,
    NgChatIdentity.hidden => null,
  };
  if (appearance.identity == NgChatIdentity.hidden) return null;
  if (appearance.identity == NgChatIdentity.ares || title == null) {
    return ngNewChatBrand(height, textScale: textScale);
  }
  final compact = height < 220 * textScale + 165;
  final size = compact ? 36.0 : 72.0;
  final label = compact ? 22.0 : 28.0;
  final logo = NgBrandLogo(size: size);
  final text = Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: NgType.title.copyWith(color: NgColors.of(context).text),
  );
  return FittedBox(
    fit: BoxFit.scaleDown,
    child: compact
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              logo,
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 250),
                child: text,
              ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              logo,
              const SizedBox(height: 14),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NgType.title.copyWith(
                  color: NgColors.of(context).text,
                  fontSize: label,
                ),
              ),
            ],
          ),
  );
}

/// Applies a readable, softly tinted background behind the whole transcript.
class NgChatBackdropView extends StatelessWidget {
  const NgChatBackdropView({
    super.key,
    required this.backdrop,
    required this.child,
  });

  final NgChatBackdrop backdrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (backdrop == NgChatBackdrop.glow) return NgGlow(child: child);
    final c = NgColors.of(context);
    final tint = switch (backdrop) {
      NgChatBackdrop.blue => const Color(0xFF3B82F6),
      NgChatBackdrop.green => const Color(0xFF22A06B),
      NgChatBackdrop.violet => const Color(0xFF8B5CF6),
      NgChatBackdrop.amber => const Color(0xFFF59E0B),
      NgChatBackdrop.plain => c.background,
      NgChatBackdrop.glow => c.background,
    };
    final color = backdrop == NgChatBackdrop.plain
        ? c.background
        : Color.alphaBlend(tint.withValues(alpha: 0.10), c.background);
    return ColoredBox(color: color, child: child);
  }
}
