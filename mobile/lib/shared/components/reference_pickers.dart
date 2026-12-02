import 'package:flutter/material.dart';

import '../../core/localization/generated/app_localizations.dart';
import '../../core/theme/olfa_colors.dart';
import '../../core/theme/olfa_spacing.dart';
import '../../core/theme/olfa_typography.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/inputs.dart';
import '../models/models.dart';
import 'labels.dart';
import '../utils/text_fold.dart';

/// Searchable dropdowns over the shared reference lists
/// (shared/reference/*.tsv → generate.py): every country, every nationality
/// and the occupation catalogue. Values are ISO codes / occupation keys —
/// never display text — so the server can validate them.

class _Option {
  const _Option(this.value, this.label, {this.leading, this.group});
  final String? value;
  final String label;
  final String? leading;
  final String? group;
}

Future<String?> _pick(BuildContext context, {required String title, required List<_Option> options, String? selected}) {
  return showModalBottomSheet<String?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PickerSheet(title: title, options: options, selected: selected),
  );
}

/// Arabic letter variants, Latin accents and case folded: "امارات" finds
/// "الإمارات", "egypte" finds "Égypte".
String _fold(String s) => foldForPicker(s);

class _PickerSheet extends StatefulWidget {
  const _PickerSheet({required this.title, required this.options, this.selected});
  final String title;
  final List<_Option> options;
  final String? selected;
  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final q = _fold(_q.trim());
    final list = q.isEmpty ? widget.options : widget.options.where((o) => _fold(o.label).contains(q) || (o.value?.toLowerCase() == q)).toList();
    return FractionallySizedBox(
      heightFactor: 0.88,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, style: context.type.h3),
            const SizedBox(height: 10),
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(hintText: l.searchList, prefixIcon: const Icon(Icons.search_rounded)),
            ),
          ]),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text(l.noResults, style: context.type.bodyMedium.copyWith(color: OlfaColors.textMuted)))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final o = list[i];
                    final prevGroup = i == 0 ? null : list[i - 1].group;
                    final sel = o.value == widget.selected;
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (q.isEmpty && o.group != null && o.group != prevGroup)
                        Padding(padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 6), child: Text(o.group!, style: context.type.caption.copyWith(fontWeight: FontWeight.w700))),
                      ListTile(
                        leading: o.leading == null ? null : Text(o.leading!, style: const TextStyle(fontSize: 22)),
                        title: Text(o.label, style: context.type.bodyMedium.copyWith(fontWeight: sel ? FontWeight.w700 : FontWeight.w400)),
                        trailing: sel ? const Icon(Icons.check_rounded, color: OlfaColors.primary) : null,
                        onTap: () => Navigator.of(context).pop(o.value ?? ''),
                      ),
                    ]);
                  },
                ),
        ),
      ]),
    );
  }
}

/// Field-shaped trigger that opens the searchable sheet.
class _PickerField extends StatelessWidget {
  const _PickerField({required this.label, required this.text, required this.onTap, this.leading, this.error, this.locked = false});
  final String label;
  final String? text;
  final String? leading;
  final String? error;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: context.type.inputLabel),
        const SizedBox(height: 8),
        Semantics(
          button: true,
          label: '$label: ${text ?? l.select}',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: OlfaRadius.all(16),
            onTap: onTap,
            child: InputDecorator(
              isEmpty: text == null,
              decoration: InputDecoration(
                errorText: error,
                suffixIcon: Icon(locked ? Icons.lock_outline_rounded : Icons.expand_more_rounded, color: locked ? OlfaColors.primary : null),
              ),
              child: Row(children: [
                if (leading != null) ...[Text(leading!, style: const TextStyle(fontSize: 18)), const SizedBox(width: 8)],
                Expanded(child: Text(text ?? l.select, overflow: TextOverflow.ellipsis, style: context.type.bodyMedium.copyWith(color: text == null ? OlfaColors.textMuted : null))),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class CountryField extends StatelessWidget {
  const CountryField({super.key, required this.label, required this.value, required this.onChanged, this.allowAny = false, this.locked = false, this.onLockedTap});
  final String label;
  final String? value;
  final bool allowAny;
  final bool locked;
  final VoidCallback? onLockedTap;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final c = countryOrNull(value);
    final sorted = [...kCountries]..sort((a, b) => a.label(lang).compareTo(b.label(lang)));
    return _PickerField(
      label: label,
      text: c?.label(lang) ?? (allowAny ? l.anyCountry : null),
      leading: c?.flag,
      locked: locked,
      onTap: () async {
        if (locked) return onLockedTap?.call();
        final v = await _pick(context, title: label, selected: value, options: [
          if (allowAny) _Option(null, l.anyCountry),
          for (final x in sorted) _Option(x.iso, x.label(lang), leading: x.flag),
        ]);
        if (v != null) onChanged(v.isEmpty ? null : v);
      },
    );
  }
}

class NationalityField extends StatelessWidget {
  const NationalityField({super.key, required this.label, required this.value, required this.onChanged, this.allowAny = false, this.female = false, this.locked = false, this.onLockedTap, this.helper});
  final String label;
  final String? value;
  final bool allowAny;
  final bool female;
  final bool locked;
  final VoidCallback? onLockedTap;
  final String? helper;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final n = nationalityByIso(value);
    final sorted = [...kNationalities]..sort((a, b) => a.label(lang).compareTo(b.label(lang)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _PickerField(
        label: label,
        text: n?.label(lang, female: female) ?? (allowAny ? l.anyNationality : null),
        leading: countryOrNull(n?.iso)?.flag,
        locked: locked,
        onTap: () async {
          if (locked) return onLockedTap?.call();
          final v = await _pick(context, title: label, selected: value, options: [
            if (allowAny) _Option(null, l.anyNationality),
            for (final x in sorted) _Option(x.iso, x.label(lang, female: female), leading: countryOrNull(x.iso)?.flag),
          ]);
          if (v != null) onChanged(v.isEmpty ? null : v);
        },
      ),
      if (helper != null) Padding(padding: const EdgeInsets.only(top: 0, bottom: 14), child: Text(helper!, style: context.type.caption)),
    ]);
  }
}

class OccupationField extends StatelessWidget {
  const OccupationField({super.key, required this.label, required this.value, required this.onChanged, this.allowAny = false, this.error, this.locked = false, this.onLockedTap});
  final String label;
  final String? value;
  final bool allowAny;
  final String? error;
  final bool locked;
  final VoidCallback? onLockedTap;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final o = occupationByKey(value);
    // categories in their reference order, names alphabetical inside each
    final order = {for (var i = 0; i < kOccupationCategories.length; i++) kOccupationCategories[i].key: i};
    final byCat = [...kOccupations]..sort((a, b) {
        final c = (order[a.category] ?? 99).compareTo(order[b.category] ?? 99);
        return c != 0 ? c : a.label(lang).compareTo(b.label(lang));
      });
    return _PickerField(
      label: label,
      text: o?.label(lang) ?? (allowAny ? l.anyOccupation : null),
      error: error,
      locked: locked,
      onTap: () async {
        if (locked) return onLockedTap?.call();
        final v = await _pick(context, title: label, selected: value, options: [
          if (allowAny) _Option(null, l.anyOccupation),
          for (final x in byCat) _Option(x.key, x.label(lang), group: occupationCategoryLabel(l, x.category)),
        ]);
        if (v != null) onChanged(v.isEmpty ? null : v);
      },
    );
  }
}

/// Category heading, from the shared reference data (ar / en / fr).
String occupationCategoryLabel(AppLocalizations l, String c) => occupationCategoryByKey(c)?.label(l.localeName) ?? l.occOther;

/// Display label for a stored occupation key (falls back to legacy free text).
String occupationLabel(BuildContext context, String keyOrText) => occupationByKey(keyOrText)?.label(langOf(context)) ?? keyOrText;

/// Optional height (cm) and weight (kg), side by side. "—" keeps it private.
class BodyMetricsFields extends StatelessWidget {
  const BodyMetricsFields({super.key, required this.heightCm, required this.weightKg, required this.onHeight, required this.onWeight});
  final int? heightCm;
  final int? weightKg;
  final ValueChanged<int?> onHeight;
  final ValueChanged<int?> onWeight;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget field(String label, int? value, List<int> range, String unit, ValueChanged<int?> onChanged) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: context.type.inputLabel),
            const SizedBox(height: 8),
            DropdownButtonFormField<int?>(
              value: value,
              isExpanded: true,
              items: [
                DropdownMenuItem<int?>(value: null, child: Text(l.preferNotToSay)),
                for (final v in range) DropdownMenuItem<int?>(value: v, child: Text('$v $unit', textDirection: TextDirection.ltr)),
              ],
              onChanged: onChanged,
            ),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        field(l.height, heightCm, [for (var v = 140; v <= 220; v++) v], l.cm, onHeight),
        const SizedBox(width: 12),
        field(l.weight, weightKg, [for (var v = 40; v <= 160; v++) v], l.kg, onWeight),
      ]),
    );
  }
}

/// A filter range with an "any" switch (height or weight).
class RangeFilter extends StatelessWidget {
  const RangeFilter({super.key, required this.label, required this.unit, required this.min, required this.max, required this.value, required this.onChanged, this.defaultRange});
  final String label;
  final String unit;
  final int min;
  final int max;
  final (int, int)? value;
  final (int, int)? defaultRange;
  final ValueChanged<(int, int)?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final on = value != null;
    final v = value ?? defaultRange ?? (min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: context.type.inputLabel)),
          Text(on ? '${v.$1}–${v.$2} $unit' : l.any, textDirection: TextDirection.ltr, style: context.type.bodySmall.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Switch(value: on, onChanged: (x) => onChanged(x ? v : null)),
        ]),
        if (on)
          RangeSlider(
            values: RangeValues(v.$1.toDouble(), v.$2.toDouble()),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            labels: RangeLabels('${v.$1}', '${v.$2}'),
            onChanged: (r) => onChanged((r.start.round(), r.end.round())),
          ),
      ]),
    );
  }
}

// ───────────── religion & sect ─────────────

String religionLabel(BuildContext context, String? key) => religionByKey(key)?.label(langOf(context)) ?? '';
String sectLabel(BuildContext context, String? religion, String? sect) => sectOf(religion, sect)?.label(langOf(context)) ?? '';

/// Religion, then the sects of THAT religion (the list follows the choice),
/// plus the explicit consent the law requires for this kind of data.
/// "Prefer not to say" needs no consent and hides the sect.
class ReligionSectFields extends StatelessWidget {
  const ReligionSectFields({super.key, required this.religion, required this.sect, required this.consent, required this.onReligion, required this.onSect, required this.onConsent, this.error});
  final String? religion;
  final String? sect;
  final bool consent;
  final ValueChanged<String?> onReligion;
  final ValueChanged<String?> onSect;
  final ValueChanged<bool> onConsent;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final sects = religion == null ? const <Sect>[] : religionByKey(religion)?.sects ?? const <Sect>[];
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.religion, style: context.type.inputLabel),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: religion,
          isExpanded: true,
          hint: Text(l.select),
          decoration: InputDecoration(errorText: error),
          items: [for (final r in kReligions) DropdownMenuItem(value: r.key, child: Text(r.label(lang)))],
          onChanged: onReligion,
        ),
        if (sects.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(l.sect, style: context.type.inputLabel),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            // a sect from another religion is never kept (ProfileDraft.withReligion)
            value: sects.any((x) => x.key == sect) ? sect : null,
            isExpanded: true,
            hint: Text(l.sectOptional),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(l.sectOptional)),
              for (final x in sects) DropdownMenuItem<String?>(value: x.key, child: Text(x.label(lang))),
            ],
            onChanged: onSect,
          ),
        ],
        if (religion != null && religion != 'undisclosed') ...[
          const SizedBox(height: 10),
          OlfaCheck(value: consent, onChanged: onConsent, label: l.religionConsent),
        ],
      ]),
    );
  }
}

/// Partner preference / search filter: religions (multi), and under each chosen
/// religion its sects. Nothing selected = any. Sects narrow only their religion.
class ReligionFilter extends StatelessWidget {
  const ReligionFilter({super.key, required this.religions, required this.sects, required this.onChanged});
  final Set<String> religions;
  final Set<String> sects; // "religion.sect"
  final void Function(Set<String> religions, Set<String> sects) onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final options = kReligions.where((r) => r.key != 'undisclosed').toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ChoiceWrap<Religion>(
        options: options,
        label: (r) => r.label(lang),
        isSelected: (r) => religions.contains(r.key),
        onTap: (r) {
          final next = {...religions};
          final nextSects = {...sects};
          if (!next.remove(r.key)) {
            next.add(r.key);
          } else {
            nextSects.removeWhere((s) => s.startsWith('${r.key}.')); // sects follow their religion
          }
          onChanged(next, nextSects);
        },
      ),
      for (final r in options.where((r) => religions.contains(r.key) && r.sects.isNotEmpty)) ...[
        const SizedBox(height: 12),
        Text(l.sectsOf(r.label(lang)), style: context.type.caption),
        const SizedBox(height: 6),
        ChoiceWrap<Sect>(
          options: r.sects.where((s) => s.key != 'other').toList(),
          label: (s) => s.label(lang),
          isSelected: (s) => sects.contains('${r.key}.${s.key}'),
          onTap: (s) {
            final k = '${r.key}.${s.key}';
            final next = {...sects};
            if (!next.remove(k)) next.add(k);
            onChanged(religions, next);
          },
        ),
      ],
      const SizedBox(height: 6),
      Text(religions.isEmpty ? l.religionAny : l.religionFilterNote, style: context.type.caption),
    ]);
  }
}

// ───────────── ethnicity ─────────────

String ethnicityLabel(BuildContext context, String? key) => ethnicityByKey(key)?.label(langOf(context)) ?? '';

List<_Option> _ethnicityOptions(String lang, {bool withUndisclosed = true}) => [
      for (final g in kEthnicityGroups)
        for (final e in g.items)
          if (withUndisclosed || e.key != 'undisclosed') _Option(e.key, e.label(lang), group: g.label(lang)),
    ];

/// Optional ethnic origin, grouped by region and searchable, with the explicit
/// consent the law requires for this kind of data. "Prefer not to say" needs
/// no consent; it is never used for compatibility — only as a filter others choose.
class EthnicityField extends StatelessWidget {
  const EthnicityField({super.key, required this.value, required this.consent, required this.onChanged, required this.onConsent, this.error});
  final String? value;
  final bool consent;
  final ValueChanged<String?> onChanged;
  final ValueChanged<bool> onConsent;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _PickerField(
        label: l.ethnicityOptional,
        text: ethnicityByKey(value)?.label(lang),
        error: error,
        onTap: () async {
          final v = await _pick(context, title: l.ethnicity, selected: value, options: [_Option(null, l.notSpecified), ..._ethnicityOptions(lang)]);
          if (v != null) onChanged(v.isEmpty ? null : v);
        },
      ),
      if (value != null && value != 'undisclosed')
        Padding(padding: const EdgeInsets.only(top: 0, bottom: 14), child: OlfaCheck(value: consent, onChanged: onConsent, label: l.ethnicityConsent)),
    ]);
  }
}

/// Search filter: any number of ethnicities (none = any). Opens a grouped,
/// searchable checklist.
class EthnicityFilter extends StatelessWidget {
  const EthnicityFilter({super.key, required this.selected, required this.onChanged});
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final names = [for (final k in selected) ethnicityByKey(k)?.label(lang)].whereType<String>().toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _PickerField(
        label: l.ethnicity,
        text: names.isEmpty ? l.ethnicityAny : (names.length <= 2 ? names.join(listSeparator(lang)) : l.nSelected(names.length)),
        onTap: () async {
          final next = await showModalBottomSheet<Set<String>>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => _MultiPickerSheet(title: l.ethnicity, options: _ethnicityOptions(lang, withUndisclosed: false), selected: selected),
          );
          if (next != null) onChanged(next);
        },
      ),
      if (selected.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(l.ethnicityFilterNote, style: context.type.caption)),
    ]);
  }
}

class _MultiPickerSheet extends StatefulWidget {
  const _MultiPickerSheet({required this.title, required this.options, required this.selected, this.anyLabel, this.max});
  final String title;
  final List<_Option> options;
  final Set<String> selected;

  /// Button text when nothing is chosen ("Any …"); defaults to the ethnicity wording.
  final String? anyLabel;

  /// Most items that can be ticked (profile languages: 8); null = no limit.
  final int? max;
  @override
  State<_MultiPickerSheet> createState() => _MultiPickerSheetState();
}

class _MultiPickerSheetState extends State<_MultiPickerSheet> {
  String _q = '';
  late final Set<String> _sel = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final q = _fold(_q.trim());
    final list = q.isEmpty ? widget.options : widget.options.where((o) => _fold(o.label).contains(q)).toList();
    return FractionallySizedBox(
      heightFactor: 0.88,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(widget.title, style: context.type.h3)),
              if (_sel.isNotEmpty) TextButton(onPressed: () => setState(_sel.clear), child: Text(l.clear)),
            ]),
            const SizedBox(height: 10),
            TextField(onChanged: (v) => setState(() => _q = v), decoration: InputDecoration(hintText: l.searchList, prefixIcon: const Icon(Icons.search_rounded))),
          ]),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text(l.noResults, style: context.type.bodyMedium.copyWith(color: OlfaColors.textMuted)))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final o = list[i];
                    final prevGroup = i == 0 ? null : list[i - 1].group;
                    final on = _sel.contains(o.value);
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (q.isEmpty && o.group != null && o.group != prevGroup)
                        Padding(padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 6), child: Text(o.group!, style: context.type.caption.copyWith(fontWeight: FontWeight.w700))),
                      CheckboxListTile(
                        value: on,
                        activeColor: OlfaColors.primary,
                        controlAffinity: ListTileControlAffinity.trailing,
                        title: Text(o.label, style: context.type.bodyMedium.copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
                        onChanged: !on && widget.max != null && _sel.length >= widget.max! ? null : (_) => setState(() => on ? _sel.remove(o.value) : _sel.add(o.value!)),
                      ),
                    ]);
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: PrimaryButton(label: _sel.isEmpty ? (widget.anyLabel ?? l.ethnicityAny) : l.applyN(_sel.length), onPressed: () => Navigator.of(context).pop(_sel)),
          ),
        ),
      ]),
    );
  }
}


// ───────────── v0.28: regions, languages, practice, occupation categories ─────────────

/// Opens the searchable checklist and returns the new selection (null = cancelled).
Future<Set<String>?> _pickMany(BuildContext context, {required String title, required List<_Option> options, required Set<String> selected, String? anyLabel, int? max}) =>
    showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _MultiPickerSheet(title: title, options: options, selected: selected, anyLabel: anyLabel, max: max),
    );

String _summary(BuildContext context, List<String> names, String any) {
  final l = AppLocalizations.of(context);
  if (names.isEmpty) return any;
  return names.length <= 2 ? names.join(listSeparator(langOf(context))) : l.nSelected(names.length);
}

String regionLabel(BuildContext context, String? code) => regionByCode(code)?.label(langOf(context)) ?? '';
String languageLabel(BuildContext context, String code) => languageByCode(code)?.label(langOf(context)) ?? code;

/// Emirate / province / state of the residence country (ISO 3166-2). Hidden for
/// countries without first-level regions.
class RegionField extends StatelessWidget {
  const RegionField({super.key, required this.country, required this.value, required this.onChanged, this.error});
  final String? country;
  final String? value;
  final String? error;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final list = [...regionsOf(country)]..sort((a, b) => a.label(lang).compareTo(b.label(lang)));
    if (list.isEmpty) return const SizedBox.shrink();
    return _PickerField(
      label: l.region,
      text: regionByCode(value)?.label(lang),
      error: error,
      onTap: () async {
        final v = await _pick(context, title: l.region, selected: value, options: [for (final r in list) _Option(r.code, r.label(lang))]);
        if (v != null) onChanged(v.isEmpty ? null : v);
      },
    );
  }
}

/// Languages the member speaks (up to 8), Arabic first, then the reference order.
class LanguagesField extends StatelessWidget {
  const LanguagesField({super.key, required this.selected, required this.onChanged});
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  static const max = 8;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    return _PickerField(
      label: l.languagesSpoken,
      text: selected.isEmpty ? null : _summary(context, [for (final c in selected) languageLabel(context, c)], ''),
      onTap: () async {
        final v = await _pickMany(context, title: l.languagesSpoken, selected: selected, max: max, anyLabel: l.select, options: [for (final x in kSpokenLanguages) _Option(x.code, x.label(lang))]);
        if (v != null) onChanged(v);
      },
    );
  }
}

/// Religious practice — shown only with a shared religion (same consent).
String religiosityLabel(AppLocalizations l, Religiosity r) => switch (r) {
      Religiosity.veryPracticing => l.relVeryPracticing,
      Religiosity.practicing => l.relPracticing,
      Religiosity.moderate => l.relModerate,
      Religiosity.notPracticing => l.relNotPracticing,
      Religiosity.preferNot => l.relPreferNot,
    };

/// Search: regions of the searched country (several).
class RegionFilter extends StatelessWidget {
  const RegionFilter({super.key, required this.country, required this.selected, required this.onChanged});
  final String? country;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final list = [...regionsOf(country)]..sort((a, b) => a.label(lang).compareTo(b.label(lang)));
    if (list.isEmpty) return const SizedBox.shrink();
    return _PickerField(
      label: l.region,
      text: _summary(context, [for (final c in selected) regionLabel(context, c)], l.anyRegion),
      onTap: () async {
        final v = await _pickMany(context, title: l.region, selected: selected, anyLabel: l.anyRegion, options: [for (final r in list) _Option(r.code, r.label(lang))]);
        if (v != null) onChanged(v);
      },
    );
  }
}

/// Search: speaks at least one of these languages.
class LanguageFilter extends StatelessWidget {
  const LanguageFilter({super.key, required this.selected, required this.onChanged});
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    return _PickerField(
      label: l.languagesSpoken,
      text: _summary(context, [for (final c in selected) languageLabel(context, c)], l.anyLanguage),
      onTap: () async {
        final v = await _pickMany(context, title: l.languagesSpoken, selected: selected, anyLabel: l.anyLanguage, options: [for (final x in kSpokenLanguages) _Option(x.code, x.label(lang))]);
        if (v != null) onChanged(v);
      },
    );
  }
}

/// Search (Plus / Premium): fields of work.
class OccupationCategoryFilter extends StatelessWidget {
  const OccupationCategoryFilter({super.key, required this.selected, required this.onChanged, this.locked = false, this.onLockedTap});
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  final bool locked;
  final VoidCallback? onLockedTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    return _PickerField(
      label: l.fieldOfWork,
      locked: locked,
      text: _summary(context, [for (final c in selected) occupationCategoryByKey(c)?.label(lang) ?? c], l.anyField),
      onTap: () async {
        if (locked) return onLockedTap?.call();
        final v = await _pickMany(context, title: l.fieldOfWork, selected: selected, anyLabel: l.anyField, options: [for (final c in kOccupationCategories) _Option(c.key, c.label(lang))]);
        if (v != null) onChanged(v);
      },
    );
  }
}


// ───────────── v0.30: several countries / language groups (Plus · Premium) ─────────────

/// The chosen search area: whole language groups (Arabic-, English-,
/// French-speaking) plus single countries. The server expands the groups.
class CountrySelection {
  const CountrySelection({this.groups = const {}, this.countries = const {}});
  final Set<String> groups;
  final Set<String> countries;
  bool get isEmpty => groups.isEmpty && countries.isEmpty;

  /// Every country the search covers (groups expanded).
  Set<String> get covered => {
        for (final g in kCountryGroups)
          if (groups.contains(g.key)) ...g.countries,
        ...countries,
      };

  /// Regions only make sense for exactly one country.
  String? get single => groups.isEmpty && countries.length == 1 ? countries.first : null;
}

String countrySelectionSummary(BuildContext context, CountrySelection s) {
  final l = AppLocalizations.of(context);
  final lang = langOf(context);
  final names = [
    for (final g in kCountryGroups)
      if (s.groups.contains(g.key)) g.label(lang),
    for (final c in s.countries) countryByIso(c).label(lang),
  ];
  if (names.isEmpty) return l.chooseCountries;
  final n = s.covered.length;
  return names.length <= 2 ? '${names.join(listSeparator(lang))} · ${l.nCountries(n)}' : l.nCountries(n);
}

/// Search in one or several countries, or a whole language group.
class CountriesFilter extends StatelessWidget {
  const CountriesFilter({super.key, required this.value, required this.onChanged});
  final CountrySelection value;
  final ValueChanged<CountrySelection> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _PickerField(
      label: l.countriesToSearch,
      text: value.isEmpty ? null : countrySelectionSummary(context, value),
      leading: value.single == null ? null : countryByIso(value.single!).flag,
      onTap: () async {
        final v = await showModalBottomSheet<CountrySelection>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _CountriesSheet(initial: value),
        );
        if (v != null) onChanged(v);
      },
    );
  }
}

class _CountriesSheet extends StatefulWidget {
  const _CountriesSheet({required this.initial});
  final CountrySelection initial;
  @override
  State<_CountriesSheet> createState() => _CountriesSheetState();
}

class _CountriesSheetState extends State<_CountriesSheet> {
  static const _maxCountries = 60; // the API's limit for single countries
  String _q = '';
  late final Set<String> _groups = {...widget.initial.groups};
  late final Set<String> _countries = {...widget.initial.countries};

  Set<String> get _inGroups => {
        for (final g in kCountryGroups)
          if (_groups.contains(g.key)) ...g.countries,
      };

  void _toggleGroup(String key) => setState(() {
        if (!_groups.remove(key)) {
          _groups.add(key);
          // countries now covered by the group need not be listed one by one
          _countries.removeAll(kCountryGroups.firstWhere((g) => g.key == key).countries);
        }
      });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final lang = langOf(context);
    final inGroups = _inGroups;
    final q = _fold(_q.trim());
    final all = [...kCountries]..sort((a, b) => a.label(lang).compareTo(b.label(lang)));
    // chosen first, then the rest; search matches Arabic, English and French names
    final list = [
      for (final c in all)
        if (q.isEmpty || _fold(c.label(lang)).contains(q) || _fold(c.en).contains(q) || _fold(c.ar).contains(q) || c.iso.toLowerCase() == q) c,
    ]..sort((a, b) {
        final sa = _countries.contains(a.iso) || inGroups.contains(a.iso), sb = _countries.contains(b.iso) || inGroups.contains(b.iso);
        return sa == sb ? 0 : (sa ? -1 : 1);
      });
    final total = {...inGroups, ..._countries}.length;
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(l.countriesToSearch, style: context.type.h3)),
              if (total > 0)
                TextButton(
                    onPressed: () => setState(() {
                          _groups.clear();
                          _countries.clear();
                        }),
                    child: Text(l.clear)),
            ]),
            const SizedBox(height: 4),
            Text(l.countryGroupsHint, style: context.type.caption),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final g in kCountryGroups)
                FilterChip(
                  selected: _groups.contains(g.key),
                  showCheckmark: true,
                  checkmarkColor: OlfaColors.white,
                  selectedColor: OlfaColors.primary,
                  labelStyle: context.type.bodySmall.copyWith(fontWeight: FontWeight.w700, color: _groups.contains(g.key) ? OlfaColors.white : OlfaColors.black),
                  label: Text('${g.label(lang)} · ${g.countries.length}'),
                  onSelected: (_) => _toggleGroup(g.key),
                ),
            ]),
            const SizedBox(height: 12),
            TextField(onChanged: (v) => setState(() => _q = v), decoration: InputDecoration(hintText: l.searchCountry, prefixIcon: const Icon(Icons.search_rounded))),
          ]),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text(l.noResults, style: context.type.bodyMedium.copyWith(color: OlfaColors.textMuted)))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final c = list[i];
                    final viaGroup = inGroups.contains(c.iso);
                    final on = viaGroup || _countries.contains(c.iso);
                    final full = !on && _countries.length >= _maxCountries;
                    return CheckboxListTile(
                      value: on,
                      activeColor: OlfaColors.primary,
                      controlAffinity: ListTileControlAffinity.trailing,
                      secondary: Text(c.flag, style: const TextStyle(fontSize: 22)),
                      title: Text(c.label(lang), style: context.type.bodyMedium.copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
                      subtitle: viaGroup ? Text(l.inChosenGroup, style: context.type.caption) : null,
                      // a country inside a chosen group is already searched
                      onChanged: viaGroup || full ? null : (_) => setState(() => on ? _countries.remove(c.iso) : _countries.add(c.iso)),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: PrimaryButton(
              label: total == 0 ? l.chooseCountries : l.searchInNCountries(total),
              onPressed: total == 0 ? null : () => Navigator.of(context).pop(CountrySelection(groups: {..._groups}, countries: {..._countries})),
            ),
          ),
        ),
      ]),
    );
  }
}
