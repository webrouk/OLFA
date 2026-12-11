import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/app_update/app_update.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';

String _date(BuildContext context, DateTime d) => DateFormat.yMMMMd(Localizations.localeOf(context).languageCode).format(d);

/// Settings › About: installed version and build, when this version was
/// released, and "Check for updates" (Play's in-app update on Android, the
/// App Store page on iOS).
class AppVersionCard extends ConsumerWidget {
  const AppVersionCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final async = ref.watch(appUpdateProvider);
    final s = async.valueOrNull;
    final checking = async.isLoading || async.isRefreshing;
    final installed = s?.installed;
    // the installed version's release date: the build date, or the store date when it's the latest
    final rel = s?.release;
    final updated = installed?.builtOn ?? (rel != null && installed != null && rel.build == installed.build ? rel.releasedAt : null);
    final lang = Localizations.localeOf(context).languageCode;
    return TileGroup(children: [
      OlfaListTile(
        icon: Icons.info_outline_rounded,
        title: l.appVersion,
        subtitle: [
          if (updated != null) l.lastUpdated(_date(context, updated)),
          switch (s?.state) {
            UpdateState.upToDate => l.upToDate,
            UpdateState.available => l.updateAvailableVersion(rel!.version),
            UpdateState.required => l.updateRequiredShort,
            _ => null,
          },
        ].whereType<String>().join(' · '),
        showChevron: false,
        trailing: Text(installed == null ? '—' : '${installed.version} (${installed.build})', textDirection: TextDirection.ltr, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
      ),
      if (s?.state == UpdateState.available || s?.state == UpdateState.required)
        OlfaListTile(
          icon: Icons.system_update_rounded,
          title: l.updateNow,
          subtitle: (rel?.notes[lang] ?? rel?.notes['en'] ?? '').isEmpty ? null : (rel!.notes[lang] ?? rel.notes['en']),
          onTap: () => ref.read(appUpdateProvider.notifier).updateNow(),
        )
      else
        OlfaListTile(
          icon: Icons.refresh_rounded,
          title: l.checkForUpdates,
          trailing: checking ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          showChevron: false,
          onTap: checking
              ? null
              : () async {
                  final r = await ref.read(appUpdateProvider.notifier).check(userAsked: true);
                  if (!context.mounted) return;
                  showToast(context, switch (r.state) {
                    UpdateState.upToDate => l.upToDate,
                    UpdateState.available => l.updateAvailableVersion(r.release!.version),
                    UpdateState.required => l.updateRequiredShort,
                    UpdateState.unknown => l.updateCheckFailed,
                  });
                },
        ),
    ]);
  }
}

/// A build below the minimum can't continue (security fix, API change): the
/// whole app is covered until it is updated. Optional updates never block.
class RequiredUpdateGate extends ConsumerWidget {
  const RequiredUpdateGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appUpdateProvider).valueOrNull;
    final required = s?.state == UpdateState.required;
    return Stack(children: [
      child,
      if (required) Positioned.fill(child: _RequiredUpdate(status: s!)),
    ]);
  }
}

class _RequiredUpdate extends ConsumerWidget {
  const _RequiredUpdate({required this.status});
  final UpdateStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final lang = Localizations.localeOf(context).languageCode;
    final notes = status.release?.notes[lang] ?? status.release?.notes['en'] ?? '';
    return Material(
      color: OlfaColors.white,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
          child: Column(children: [
            const Spacer(flex: 3),
            const OlfaLogo(size: 64),
            const SizedBox(height: 22),
            Text(l.updateRequiredTitle, style: t.h2, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(l.updateRequiredBody(status.release?.version ?? ''), style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(notes, style: t.bodySmall, textAlign: TextAlign.center),
            ],
            const Spacer(flex: 3),
            PrimaryButton(label: l.updateNow, icon: Icons.system_update_rounded, onPressed: () => ref.read(appUpdateProvider.notifier).updateNow()),
            const SizedBox(height: 8),
            Text('${status.installed.version} (${status.installed.build}) → ${status.release?.version ?? ''}', textDirection: TextDirection.ltr, style: t.caption),
          ]),
        ),
      ),
    );
  }
}
