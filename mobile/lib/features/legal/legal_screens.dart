import 'package:flutter/material.dart';

import '../../core/theme/olfa_colors.dart';
import '../../core/theme/olfa_typography.dart';
import '../../shared/components/labels.dart';
import 'legal_content.dart';

/// A policy (terms, privacy, professional, community guidelines, child safety,
/// account deletion) in the app's language, readable offline. Texts come from
/// web/content/legal.json, the same source as the website.
class LegalScreen extends StatelessWidget {
  const LegalScreen(this.kind, {super.key});
  const LegalScreen.terms({super.key}) : kind = LegalKind.terms;
  const LegalScreen.privacy({super.key}) : kind = LegalKind.privacy;
  const LegalScreen.professional({super.key}) : kind = LegalKind.professional;
  final LegalKind kind;

  @override
  Widget build(BuildContext context) {
    final lang = langOf(context);
    final doc = legalDoc(kind, lang);
    final t = context.type;
    return Scaffold(
      appBar: AppBar(title: Text(doc.title)),
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
          children: [
            Text(doc.updated, style: t.caption),
            const SizedBox(height: 12),
            Text(doc.intro, style: t.bodyLarge),
            for (final s in doc.sections) ...[
              const SizedBox(height: 22),
              Semantics(header: true, child: Text(s.title, style: t.h3.copyWith(color: OlfaColors.primary))),
              const SizedBox(height: 8),
              Text(s.body, style: t.bodyMedium),
            ],
          ],
        ),
      ),
    );
  }
}
