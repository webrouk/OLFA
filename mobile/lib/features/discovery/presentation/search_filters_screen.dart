import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/reference_pickers.dart';
import '../../../shared/models/models.dart';
import '../../location/data/location_service.dart';
import '../../profile/application/profile_controllers.dart';
import '../../subscriptions/application/entitlements_controller.dart';
import '../application/discover_controller.dart';

/// 14 — Search & filters. Paid sections follow server entitlements; the
/// server also rejects paid filters for free plans, so hiding is not the only
/// protection.
class SearchFiltersScreen extends ConsumerStatefulWidget {
  const SearchFiltersScreen({super.key});
  @override
  ConsumerState<SearchFiltersScreen> createState() => _SearchFiltersScreenState();
}

class _SearchFiltersScreenState extends ConsumerState<SearchFiltersScreen> {
  late DiscoverFilters _f = ref.read(filtersProvider);
  late final _city = TextEditingController(text: _f.city);

  @override
  void dispose() {
    _city.dispose();
    super.dispose();
  }

  void _upsell() => context.push(Routes.plans);

  void _apply() {
    ref.read(filtersProvider.notifier).set(_f.copyWith(city: _city.text.trim()));
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ent = ref.watch(entitlementsProvider).valueOrNull;
    final paid = ent?.advancedFilters ?? false;
    final lang = langOf(context);
    final outside = ent?.searchOutsideCountry ?? false;
    final me = ref.watch(myProfileProvider).valueOrNull;
    final home = ref.watch(detectedLocationProvider)?.countryIso ?? me?.countryIso;

    Set<T> toggle<T>(Set<T> s, T v) => s.contains(v) ? ({...s}..remove(v)) : {...s, v};
    void set(DiscoverFilters f) => setState(() => _f = f);
    const d = DiscoverFilters();
    final f = _f.copyWith(city: _city.text.trim());
    // the country the regions belong to: my country, or the one chosen outside it
    final regionCountry = _f.scope == DiscoveryScope.nearby ? null : _f.countryIso;

    // active filters per section (the badge on each header)
    final nPlace = [f.scope != d.scope, f.countryIso != null && f.scope == DiscoveryScope.otherCountry, f.regions.isNotEmpty, f.city.isNotEmpty].where((x) => x).length;
    final nBasics = [f.ageMin != d.ageMin || f.ageMax != d.ageMax, f.height != null, f.weight != null].where((x) => x).length;
    final nFaith = [f.religions.isNotEmpty || f.sects.isNotEmpty, f.religiosity.isNotEmpty, f.ethnicities.isNotEmpty, f.nationality != null].where((x) => x).length;
    final nWork = [f.educations.isNotEmpty, f.occupationCategories.isNotEmpty, f.profession.isNotEmpty, f.languages.isNotEmpty].where((x) => x).length;
    final nFamily = [f.maritalStatuses.isNotEmpty, f.interests.isNotEmpty].where((x) => x).length;
    final nMatch = [f.minCompatibility != null].where((x) => x).length;

    Widget lockedLabel(String text) => Row(children: [
          Expanded(child: Text(text, style: context.type.inputLabel)),
          if (!paid) const Icon(Icons.lock_outline_rounded, size: 16, color: OlfaColors.primary),
        ]);

    return FormPage(
      title: l.screenSearch,
      actions: [
        TextButton(
          onPressed: () => setState(() {
            _f = const DiscoverFilters();
            _city.clear();
          }),
          child: Text(l.reset),
        ),
      ],
      action: PrimaryButton(label: f.activeCount == 0 ? l.showResults : '${l.showResults} · ${l.filtersCount(f.activeCount)}', onPressed: _apply),
      children: [
        // order of Explore (free)
        Text(l.sortExplore, style: context.type.inputLabel),
        const SizedBox(height: 8),
        ChoiceWrap<DiscoverySort>(
          options: DiscoverySort.values,
          label: (v) => v == DiscoverySort.nearest ? l.sortNearest : l.sortBestMatch,
          isSelected: (v) => _f.sort == v,
          onTap: (v) => set(_f.copyWith(sort: v)),
        ),
        const SizedBox(height: 16),
        if (!paid) ...[
          InfoBanner(text: l.paidFiltersNote, icon: Icons.workspace_premium_outlined, accent: true, trailing: PrimaryButton(label: l.upgrade, expand: false, onPressed: _upsell)),
          const SizedBox(height: 12),
        ],
        FilterSection(
          icon: Icons.place_outlined,
          title: l.fsPlace,
          sub: l.fsPlaceSub,
          active: nPlace,
          initiallyOpen: true,
          onClear: () => setState(() {
            _f = _f.copyWith(scope: d.scope, countryIso: () => null, regions: const {});
            _city.clear();
          }),
          children: [
            Text(l.searchWhere, style: context.type.inputLabel),
            const SizedBox(height: 8),
            ChoiceWrap<DiscoveryScope>(
              options: DiscoveryScope.values,
              label: (s) => switch (s) {
                DiscoveryScope.nearby => l.scopeNearby,
                DiscoveryScope.myCountry => home == null ? l.scopeMyCountry : '${l.scopeMyCountry} · ${countryByIso(home).label(lang)}',
                DiscoveryScope.otherCountry => outside ? l.scopeOtherCountry : '${l.scopeOtherCountry} · Plus',
              },
              isSelected: (s) => _f.scope == s,
              onTap: (s) {
                if (s == DiscoveryScope.otherCountry && !outside) return _upsell();
                set(_f.copyWith(
                  scope: s,
                  regions: s == DiscoveryScope.nearby ? const {} : null, // nearby crosses borders: no regions
                  countryIso: () => switch (s) {
                    DiscoveryScope.nearby => null,
                    DiscoveryScope.myCountry => home,
                    DiscoveryScope.otherCountry => _f.countryIso != home ? _f.countryIso : null,
                  },
                ));
              },
            ),
            const SizedBox(height: 6),
            Text(outside ? l.scopeNoteOutside : l.scopeNoteFree, style: context.type.caption),
            const SizedBox(height: 14),
            if (_f.scope == DiscoveryScope.otherCountry) CountryField(label: l.country, value: _f.countryIso, onChanged: (v) => set(_f.copyWith(countryIso: () => v))),
            if (regionCountry != null) RegionFilter(country: regionCountry, selected: _f.regions, onChanged: (v) => set(_f.copyWith(regions: v))),
            OlfaTextField(label: l.cityOrArea, hint: l.allCities, controller: _city, onChanged: (_) => setState(() {})),
          ],
        ),
        FilterSection(
          icon: Icons.tune_rounded,
          title: l.fsBasics,
          sub: l.fsBasicsSub,
          active: nBasics,
          initiallyOpen: true,
          onClear: () => set(_f.copyWith(ageMin: d.ageMin, ageMax: d.ageMax, height: () => null, weight: () => null)),
          children: [
            Text(l.ageRange, style: context.type.inputLabel),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OlfaStepper(semanticLabel: l.ageMin, value: _f.ageMin, max: _f.ageMax, onChanged: (v) => set(_f.copyWith(ageMin: v)))),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(l.to, style: context.type.caption)),
              Expanded(child: OlfaStepper(semanticLabel: l.ageMax, value: _f.ageMax, min: _f.ageMin, onChanged: (v) => set(_f.copyWith(ageMax: v)))),
            ]),
            const SizedBox(height: 18),
            RangeFilter(label: l.height, unit: l.cm, min: 140, max: 220, defaultRange: (155, 185), value: _f.height, onChanged: (v) => set(_f.copyWith(height: () => v))),
            RangeFilter(label: l.weight, unit: l.kg, min: 40, max: 160, defaultRange: (50, 90), value: _f.weight, onChanged: (v) => set(_f.copyWith(weight: () => v))),
          ],
        ),
        FilterSection(
          icon: Icons.diversity_3_outlined,
          title: l.secFaith,
          sub: l.fsFaithSub,
          active: nFaith,
          onClear: () => set(_f.copyWith(religions: const {}, sects: const {}, religiosity: const {}, ethnicities: const {}, nationality: () => null)),
          children: [
            Text(l.religion, style: context.type.inputLabel),
            const SizedBox(height: 8),
            ReligionFilter(religions: _f.religions, sects: _f.sects, onChanged: (r, x) => set(_f.copyWith(religions: r, sects: x))),
            const SizedBox(height: 18),
            Text(l.religiosity, style: context.type.inputLabel),
            const SizedBox(height: 8),
            ChoiceWrap<Religiosity>(
              options: Religiosity.values.where((r) => r != Religiosity.preferNot).toList(),
              label: (r) => religiosityLabel(l, r),
              isSelected: _f.religiosity.contains,
              onTap: (r) => set(_f.copyWith(religiosity: toggle(_f.religiosity, r))),
            ),
            if (_f.religiosity.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(l.religiosityFilterNote, style: context.type.caption)),
            const SizedBox(height: 18),
            EthnicityFilter(selected: _f.ethnicities, onChanged: (v) => set(_f.copyWith(ethnicities: v))),
            NationalityField(label: l.nationality, value: _f.nationality, allowAny: true, locked: !paid, onLockedTap: _upsell, onChanged: (v) => set(_f.copyWith(nationality: () => v))),
          ],
        ),
        FilterSection(
          icon: Icons.work_outline_rounded,
          title: l.secWork,
          sub: l.fsWorkSub,
          active: nWork,
          onClear: () => set(_f.copyWith(educations: const {}, occupationCategories: const {}, profession: '', languages: const {})),
          children: [
            lockedLabel(l.education),
            const SizedBox(height: 8),
            ChoiceWrap<Education>(
              options: Education.values,
              locked: !paid,
              label: l.educationLabel,
              isSelected: _f.educations.contains,
              onTap: (e) => paid ? set(_f.copyWith(educations: toggle(_f.educations, e))) : _upsell(),
            ),
            const SizedBox(height: 18),
            OccupationCategoryFilter(selected: _f.occupationCategories, locked: !paid, onLockedTap: _upsell, onChanged: (v) => set(_f.copyWith(occupationCategories: v))),
            OccupationField(label: l.occupation, value: _f.profession.isEmpty ? null : _f.profession, allowAny: true, locked: !paid, onLockedTap: _upsell, onChanged: (v) => set(_f.copyWith(profession: v ?? ''))),
            LanguageFilter(selected: _f.languages, onChanged: (v) => set(_f.copyWith(languages: v))),
          ],
        ),
        FilterSection(
          icon: Icons.family_restroom_rounded,
          title: l.fsFamily,
          sub: l.fsFamilySub,
          active: nFamily,
          onClear: () => set(_f.copyWith(maritalStatuses: const {}, interests: const {})),
          children: [
            lockedLabel(l.maritalStatus),
            const SizedBox(height: 8),
            ChoiceWrap<MaritalStatus>(
              options: MaritalStatus.values,
              locked: !paid,
              label: l.maritalLabel,
              isSelected: _f.maritalStatuses.contains,
              onTap: (m) => paid ? set(_f.copyWith(maritalStatuses: toggle(_f.maritalStatuses, m))) : _upsell(),
            ),
            const SizedBox(height: 18),
            Text(l.interests, style: context.type.inputLabel),
            const SizedBox(height: 4),
            Text(paid ? l.multiInterests : l.oneBasicInterest, style: context.type.caption),
            const SizedBox(height: 8),
            ChoiceWrap<Interest>(
              options: paid ? kInterests : kInterests.where((i) => i.basic).toList(),
              label: (i) => i.label(lang),
              isSelected: (i) => _f.interests.contains(i.key),
              onTap: (i) => set(paid
                  ? _f.copyWith(interests: toggle(_f.interests, i.key))
                  // Free: a single basic interest.
                  : _f.copyWith(interests: _f.interests.contains(i.key) ? <String>{} : {i.key})),
            ),
          ],
        ),
        FilterSection(
          icon: Icons.people_alt_outlined,
          title: l.fsMatch,
          sub: l.fsMatchSub,
          active: nMatch,
          onClear: () => set(_f.copyWith(minCompatibility: () => null)),
          children: [
            lockedLabel(l.minCompatibility),
            const SizedBox(height: 8),
            ChoiceWrap<int?>(
              options: const [null, 70, 80, 90],
              locked: !paid,
              label: (v) => v == null ? l.any : '$v%',
              isSelected: (v) => _f.minCompatibility == v,
              onTap: (v) => paid ? set(_f.copyWith(minCompatibility: () => v)) : _upsell(),
            ),
          ],
        ),
      ],
    );
  }
}

/// A collapsible group of filters: icon, title, what it filters, how many are on,
/// and a clear button for just this group. Open by default when something in it is set.
class FilterSection extends StatefulWidget {
  const FilterSection({super.key, required this.icon, required this.title, required this.sub, required this.active, required this.children, required this.onClear, this.initiallyOpen = false});
  final IconData icon;
  final String title;
  final String sub;
  final int active;
  final bool initiallyOpen;
  final VoidCallback onClear;
  final List<Widget> children;

  @override
  State<FilterSection> createState() => _FilterSectionState();
}

class _FilterSectionState extends State<FilterSection> {
  late bool _open = widget.initiallyOpen || widget.active > 0;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(20), border: Border.all(color: widget.active > 0 ? OlfaColors.primary.withValues(alpha: 0.35) : OlfaColors.gray)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            button: true,
            expanded: _open,
            child: InkWell(
              borderRadius: OlfaRadius.all(20),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(12)),
                    child: Icon(widget.icon, size: 20, color: OlfaColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.title, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700)),
                      Text(widget.sub, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                  if (widget.active > 0)
                    Container(
                      margin: const EdgeInsetsDirectional.only(start: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(10)),
                      child: Text('${widget.active}', textDirection: TextDirection.ltr, style: t.caption.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w700)),
                    ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: motion(context, const Duration(milliseconds: 180)),
                    child: const Icon(Icons.expand_more_rounded, color: OlfaColors.textMuted),
                  ),
                ]),
              ),
            ),
          ),
          AnimatedSize(
            duration: motion(context, const Duration(milliseconds: 200)),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: !_open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Divider(height: 1, color: OlfaColors.gray),
                      const SizedBox(height: 14),
                      ...widget.children,
                      if (widget.active > 0)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: TextButton.icon(onPressed: widget.onClear, icon: const Icon(Icons.close_rounded, size: 16), label: Text(l.clearSection)),
                        ),
                    ]),
                  ),
          ),
        ]),
      ),
    );
  }
}
