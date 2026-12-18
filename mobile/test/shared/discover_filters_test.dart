import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/shared/models/models.dart';

/// Explore reloads only when the search really changed, and the chosen order
/// counts as a filter the member can see and reset.
void main() {
  test('equal filters are equal, whatever the set order', () {
    final a = const DiscoverFilters().copyWith(religions: {'islam', 'christianity'}, ethnicities: {'arab'});
    final b = const DiscoverFilters().copyWith(religions: {'christianity', 'islam'}, ethnicities: {'arab'});
    expect(a, b);
    expect(a.hashCode, b.hashCode);
  });

  test('any change makes a different search', () {
    const d = DiscoverFilters();
    expect(d.copyWith(sort: DiscoverySort.best) == d, isFalse);
    expect(d.copyWith(ageMin: 25) == d, isFalse);
    expect(d.copyWith(height: () => (160, 180)) == d, isFalse);
  });

  test('sort order counts as an active filter only when changed', () {
    const d = DiscoverFilters();
    expect(d.activeCount, 0);
    expect(d.copyWith(sort: DiscoverySort.best).activeCount, 1);
    expect(d.copyWith(sort: DiscoverySort.best).usesPaidFilters, isFalse);
  });

  test('regions belong to the searched country: a new country drops them', () {
    final f = const DiscoverFilters().copyWith(countryIso: () => 'AE', regions: {'AE-DU'});
    expect(f.copyWith(ageMin: 30).regions, {'AE-DU'});
    expect(f.copyWith(countryIso: () => 'SA').regions, isEmpty);
  });

  test('new filters count; only the field of work is paid', () {
    final f = const DiscoverFilters().copyWith(regions: {'AE-DU'}, languages: {'ar'}, religiosity: {Religiosity.practicing});
    expect(f.activeCount, 3);
    expect(f.usesPaidFilters, isFalse);
    expect(f.copyWith(occupationCategories: {'health'}).usesPaidFilters, isTrue);
  });
}
