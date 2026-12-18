#!/usr/bin/env python3
"""Single source → app, backend and live preview.

Inputs : countries.tsv (ISO, dial code, nationality), occupations.tsv (+ occupation_categories.tsv),
         religions.tsv, ethnicities.tsv, languages.tsv, regions_names.tsv (+ ISO 3166-2
         from the system iso-codes package: /usr/share/iso-codes/json/iso_3166-2.json),
         and the French columns: nationalities_fr.tsv, occupations_fr.tsv, religions_fr.tsv,
         and the Spanish ones (v0.61): nationalities_es.tsv, occupations_es.tsv, religions_es.tsv,
         ethnicities_es.tsv, occupation_categories_es.tsv, country_language_groups_es.tsv
Names  : country names in Arabic/English/French/Spanish from CLDR (Babel), so they stay
         correct and consistent across platforms.
Outputs: mobile/lib/shared/reference/reference_data.dart
         backend/src/reference/reference.json
         preview/index.html (block between REFERENCE-DATA markers)
Run    : python3 shared/reference/generate.py   (requires `pip install babel`)
"""
import itertools, json, os, re
from babel import Locale

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
here = lambda *p: os.path.join(ROOT, *p)
EN, AR, FR, ES = Locale('en').territories, Locale('ar').territories, Locale('fr').territories, Locale('es').territories

def rows(name):
    for line in open(here('shared/reference', name), encoding='utf-8'):
        line = line.rstrip('\n')
        if line and not line.startswith('#'):
            yield line.split('\t')

def fr_rows(name):
    return {r[0]: r[1:] for r in rows(name)}
NAT_FR = fr_rows('nationalities_fr.tsv')     # iso → [masculine, feminine]
OCC_FR = fr_rows('occupations_fr.tsv')       # key → [french]
REL_FR = fr_rows('religions_fr.tsv')         # key / religion.sect → [french]
NAT_ES = fr_rows('nationalities_es.tsv')     # iso → [masculino, femenino]
OCC_ES = fr_rows('occupations_es.tsv')       # key → [español]
REL_ES = fr_rows('religions_es.tsv')         # key / religion.sect → [español]
ETH_ES = fr_rows('ethnicities_es.tsv')       # group or ethnicity key → [español]
CAT_ES = fr_rows('occupation_categories_es.tsv')
GRP_ES = fr_rows('country_language_groups_es.tsv')

countries, nationalities = [], {}
for iso, dial, nat in rows('countries.tsv'):
    if nat.startswith('='):
        nat_iso = nat[1:]
    else:
        en, ar = nat.split('|')
        assert iso in NAT_FR, f'missing French nationality for {iso}'
        assert iso in NAT_ES, f'missing Spanish nationality for {iso}'
        nationalities[iso] = {'iso': iso, 'en': en, 'ar': ar, 'fr': NAT_FR[iso][0], 'frF': NAT_FR[iso][1], 'es': NAT_ES[iso][0], 'esF': NAT_ES[iso][1]}
        nat_iso = iso
    countries.append({'iso': iso, 'dial': dial, 'en': EN[iso], 'ar': AR[iso], 'fr': FR[iso], 'es': ES[iso], 'nationality': nat_iso})
for c in countries:
    assert c['nationality'] in nationalities, c
countries.sort(key=lambda c: c['en'])
nats = sorted(nationalities.values(), key=lambda n: n['en'])
occupations = [{'key': k, 'category': cat, 'en': en, 'ar': ar, 'fr': OCC_FR[k][0], 'es': OCC_ES[k][0]} for k, cat, en, ar in rows('occupations.tsv')]
assert set(OCC_FR) == {o['key'] for o in occupations}, 'occupations_fr.tsv out of sync'
assert set(OCC_ES) == {o['key'] for o in occupations}, 'occupations_es.tsv out of sync'
assert len({o['key'] for o in occupations}) == len(occupations), 'duplicate occupation key'
religions, sects = [], []
for kind, key, en, ar in rows('religions.tsv'):
    if kind == 'R':
        religions.append({'key': key, 'en': en, 'ar': ar, 'fr': REL_FR[key][0], 'es': REL_ES[key][0]})
    else:
        rel, sk = key.split('.', 1)
        assert any(r['key'] == rel for r in religions), key
        sects.append({'key': sk, 'religion': rel, 'en': en, 'ar': ar, 'fr': REL_FR[key][0], 'es': REL_ES[key][0]})
assert len({r['key'] for r in religions}) == len(religions)
eth_groups, ethnicities = [], []
for kind, key, en, ar, fr in rows('ethnicities.tsv'):
    if kind == 'G':
        eth_groups.append({'key': key, 'en': en, 'ar': ar, 'fr': fr, 'es': ETH_ES[key][0]})
    else:
        assert eth_groups, key
        ethnicities.append({'key': key, 'group': eth_groups[-1]['key'], 'en': en, 'ar': ar, 'fr': fr, 'es': ETH_ES[key][0]})
assert len({e['key'] for e in ethnicities}) == len(ethnicities), 'duplicate ethnicity key'
# Occupation categories (display order + names)
occ_cats = [{'key': k, 'en': en, 'ar': ar, 'fr': fr, 'es': CAT_ES[k][0]} for k, en, ar, fr in rows('occupation_categories.tsv')]
assert {o['category'] for o in occupations} <= {c['key'] for c in occ_cats}, 'occupation without a category'
cat_order = {c['key']: i for i, c in enumerate(occ_cats)}
occupations.sort(key=lambda o: (cat_order[o['category']], o['en']))

# Spoken languages: CLDR names, with overrides in languages.tsv
LA, LE, LF, LS = Locale('ar').languages, Locale('en').languages, Locale('fr').languages, Locale('es').languages
languages = []
for r in rows('languages.tsv'):
    code = r[0]
    en, ar, fr = (r[1], r[2], r[3]) if len(r) == 4 else (LE[code], LA[code], LF[code])
    es = LS.get(code) or en
    languages.append({'code': code, 'en': en, 'ar': ar, 'fr': fr[:1].upper() + fr[1:], 'es': es[:1].upper() + es[1:]})
assert len({l['code'] for l in languages}) == len(languages), 'duplicate language'

# Country groups by language (Arabic / English / French-speaking).
country_groups = []
for key, en, ar, fr, codes in rows('country_language_groups.tsv'):
    cs = codes.split()
    assert set(cs) <= {c['iso'] for c in countries}, f'unknown country in group {key}: {set(cs) - {c["iso"] for c in countries}}'
    assert len(set(cs)) == len(cs), f'duplicate country in group {key}'
    country_groups.append({'key': key, 'en': en, 'ar': ar, 'fr': fr, 'es': GRP_ES[key][0], 'countries': cs})

# First-level regions (ISO 3166-2). Territories that are countries of their own in
# countries.tsv (Guadeloupe, Puerto Rico, Hong Kong…) are left out of their parent.
ISO2 = json.load(open('/usr/share/iso-codes/json/iso_3166-2.json', encoding='utf-8'))['3166-2']
NOT_REGIONS = {'FR-BL', 'FR-MF', 'FR-PF', 'FR-PM', 'FR-WF', 'FR-971', 'FR-972', 'FR-973', 'FR-974', 'FR-976', 'FR-NC', 'FR-TF', 'FR-CP',
               'US-AS', 'US-GU', 'US-MP', 'US-PR', 'US-UM', 'US-VI', 'NL-AW', 'NL-CW', 'NL-SX', 'NL-BQ1', 'NL-BQ2', 'NL-BQ3',
               'CN-HK', 'CN-MO', 'CN-TW', 'NO-21', 'NO-22'}
names = {r[0]: r[1:] for r in rows('regions_names.tsv')}
iso_codes = {c['iso'] for c in countries}
clean = lambda n: re.sub(r'\s*\[.*?\]', '', n).strip()
regions = []
for x in ISO2:
    if 'parent' in x or x['code'] in NOT_REGIONS or x['code'][:2] not in iso_codes:
        continue
    n = names.get(x['code'])
    en = n[0] if n else clean(x['name'])
    ar = n[1] if n else ''
    fr = (n[2] if n and len(n) > 2 else '') if n else ''
    regions.append({'code': x['code'], 'country': x['code'][:2], 'en': en, 'ar': ar, 'fr': fr})
assert set(names) <= {r['code'] for r in regions}, f'unknown region codes: {set(names) - {r["code"] for r in regions}}'
regions.sort(key=lambda r: (r['country'], r['en']))
# ISO alpha-3 (App Store territories use it) and the local currency of each country
import datetime
from babel.core import get_global
from babel.numbers import get_territory_currencies
ALPHA3 = {a3: a2 for a3, a2 in get_global('territory_aliases').items() if len(a3) == 3 and a3.isalpha() and isinstance(a2, list) and len(a2) == 1 and len(a2[0]) == 2}
ALPHA3 = {a3: a2[0] for a3, a2 in ALPHA3.items()}
def currency_of(iso):
    cur = get_territory_currencies(iso, datetime.date(2026, 1, 1))
    return cur[0] if cur else None
assert len({(x['religion'], x['key']) for x in sects}) == len(sects)

flag = lambda iso: ''.join(chr(0x1F1E6 + ord(ch) - 65) for ch in iso)
q = lambda s: "'" + s.replace('\\', '\\\\').replace("'", "\\'") + "'"

# ── Dart ──
dart = ['// GENERATED by shared/reference/generate.py — do not edit by hand.', '// ignore_for_file: lines_longer_than_80_chars', '',
'/// Picks the Arabic, French, Spanish or English text; any other language (or a missing translation) gets English.',
"String pickLang(String lang, String ar, String en, String fr, [String es = '']) => switch (lang) { 'ar' => ar, 'fr' => fr.isEmpty ? en : fr, 'es' => es.isEmpty ? en : es, _ => en };", '',
'class Country {',
"  const Country(this.iso, this.dial, this.flag, this.ar, this.en, this.nationality, [this.fr = '', this.es = '']);",
'  final String iso;', '  final String dial;', '  final String flag;', '  final String ar;', '  final String en;', '  final String fr;', '  final String es;',
'  /// Default nationality for residents (territories map to their sovereign state).',
'  final String nationality;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);", '}', '',
'class Nationality {',
"  const Nationality(this.iso, this.en, this.ar, this.fr, this.frFemale, [this.es = '', this.esFemale = '']);", '  final String iso;', '  final String en;', '  final String ar;', '  final String fr;', '  final String frFemale;', '  final String es;', '  final String esFemale;',
'  /// Arabic demonyms are stored masculine; the feminine adds ة (مصري → مصرية).',
'  /// French and Spanish store both forms (Marocain / Marocaine, Alemán / Alemana).',
"  String label(String lang, {bool female = false}) => switch (lang) {",
"        'ar' => female && ar.endsWith('ي') && !ar.contains(' ') ? '${ar}ة' : ar,",
"        'fr' => female ? frFemale : fr,",
"        'es' => (female ? esFemale : es).isEmpty ? en : (female ? esFemale : es),",
"        _ => en,",
"      };",
'}', '',
'class Occupation {',
"  const Occupation(this.key, this.category, this.en, this.ar, this.fr, [this.es = '']);", '  final String key;', '  final String category;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);", '}', '',
'const kCountries = <Country>[']
dart += [f"  Country({q(c['iso'])}, {q(c['dial'])}, {q(flag(c['iso']))}, {q(c['ar'])}, {q(c['en'])}, {q(c['nationality'])}, {q(c['fr'])}, {q(c['es'])})," for c in countries]
dart += ['];', '', 'const kNationalities = <Nationality>[']
dart += [f"  Nationality({q(n['iso'])}, {q(n['en'])}, {q(n['ar'])}, {q(n['fr'])}, {q(n['frF'])}, {q(n['es'])}, {q(n['esF'])})," for n in nats]
dart += ['];', '', 'const kOccupations = <Occupation>[']
dart += [f"  Occupation({q(o['key'])}, {q(o['category'])}, {q(o['en'])}, {q(o['ar'])}, {q(o['fr'])}, {q(o['es'])})," for o in occupations]
dart += ['];', '',
'class Religion {',
"  const Religion(this.key, this.en, this.ar, this.fr, [this.es = '']);", '  final String key;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);",
'  List<Sect> get sects => [for (final s in kSects) if (s.religion == key) s];', '}', '',
'class Sect {',
"  const Sect(this.religion, this.key, this.en, this.ar, this.fr, [this.es = '']);", '  final String religion;', '  final String key;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);", '}', '',
'const kReligions = <Religion>[']
dart += [f"  Religion({q(r['key'])}, {q(r['en'])}, {q(r['ar'])}, {q(r['fr'])}, {q(r['es'])})," for r in religions]
dart += ['];', '', 'const kSects = <Sect>[']
dart += [f"  Sect({q(x['religion'])}, {q(x['key'])}, {q(x['en'])}, {q(x['ar'])}, {q(x['fr'])}, {q(x['es'])})," for x in sects]
dart += ['];', '',
'/// Region heading for the ethnicity list.',
'class EthnicityGroup {',
"  const EthnicityGroup(this.key, this.en, this.ar, this.fr, [this.es = '']);", '  final String key;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);",
'  List<Ethnicity> get items => [for (final e in kEthnicities) if (e.group == key) e];', '}', '',
'class Ethnicity {',
"  const Ethnicity(this.key, this.group, this.en, this.ar, this.fr, [this.es = '']);", '  final String key;', '  final String group;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);", '}', '',
'const kEthnicityGroups = <EthnicityGroup>[']
dart += [f"  EthnicityGroup({q(g['key'])}, {q(g['en'])}, {q(g['ar'])}, {q(g['fr'])}, {q(g['es'])})," for g in eth_groups]
dart += ['];', '', 'const kEthnicities = <Ethnicity>[']
dart += [f"  Ethnicity({q(e['key'])}, {q(e['group'])}, {q(e['en'])}, {q(e['ar'])}, {q(e['fr'])}, {q(e['es'])})," for e in ethnicities]
dart += ['];', '',
'class OccupationCategory {',
"  const OccupationCategory(this.key, this.en, this.ar, this.fr, [this.es = '']);", '  final String key;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);",
'  List<Occupation> get items => [for (final o in kOccupations) if (o.category == key) o];', '}', '',
'const kOccupationCategories = <OccupationCategory>[']
dart += [f"  OccupationCategory({q(c['key'])}, {q(c['en'])}, {q(c['ar'])}, {q(c['fr'])}, {q(c['es'])})," for c in occ_cats]
dart += ['];', '',
'/// A spoken language (ISO 639 code) with CLDR names.',
'class SpokenLanguage {',
"  const SpokenLanguage(this.code, this.en, this.ar, this.fr, [this.es = '']);", '  final String code;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);", '}', '',
'const kSpokenLanguages = <SpokenLanguage>[']
dart += [f"  SpokenLanguage({q(x['code'])}, {q(x['en'])}, {q(x['ar'])}, {q(x['fr'])}, {q(x['es'])})," for x in languages]
dart += ['];', '',
'/// Countries grouped by language, for searching several countries at once.',
'class CountryGroup {',
"  const CountryGroup(this.key, this.en, this.ar, this.fr, this.countries, [this.es = '']);", '  final String key;', '  final String en;', '  final String ar;', '  final String fr;', '  final String es;',
'  final List<String> countries;',
"  String label(String lang) => pickLang(lang, ar, en, fr, es);", '}', '',
'const kCountryGroups = <CountryGroup>[']
dart += [f"  CountryGroup({q(g['key'])}, {q(g['en'])}, {q(g['ar'])}, {q(g['fr'])}, [{', '.join(q(c) for c in g['countries'])}], {q(g['es'])})," for g in country_groups]
dart += ['];', '',
'/// First-level region of a country (ISO 3166-2: emirate, province, state…).',
'/// Arabic/French names exist where they differ; otherwise the local name is used.',
'class Region {',
"  const Region(this.code, this.en, [this.ar = '', this.fr = '']);", '  final String code;', '  final String en;', '  final String ar;', '  final String fr;',
'  String get country => code.substring(0, 2);',
"  String label(String lang) => switch (lang) { 'ar' => ar.isEmpty ? en : ar, 'fr' => fr.isEmpty ? en : fr, _ => en };", '}', '',
'/// Regions by country code.',
'const kRegions = <String, List<Region>>{']
import itertools
for cc, grp in itertools.groupby(regions, key=lambda r: r['country']):
    items = ', '.join("Region(" + ', '.join([q(r['code']), q(r['en'])] + ([q(r['ar'])] if r['ar'] or r['fr'] else []) + ([q(r['fr'])] if r['fr'] else [])) + ")" for r in grp)
    dart.append(f"  {q(cc)}: [{items}],")
dart += ['};', '',
'final _regionIndex = {for (final l in kRegions.values) for (final r in l) r.code: r};',
'Region? regionByCode(String? code) => code == null ? null : _regionIndex[code];',
'List<Region> regionsOf(String? iso) => iso == null ? const [] : kRegions[iso.toUpperCase()] ?? const [];',
'final _languageIndex = {for (final l in kSpokenLanguages) l.code: l};',
'SpokenLanguage? languageByCode(String? code) => code == null ? null : _languageIndex[code];',
'final _occCatIndex = {for (final c in kOccupationCategories) c.key: c};',
'OccupationCategory? occupationCategoryByKey(String? key) => key == null ? null : _occCatIndex[key];', '',
'Ethnicity? ethnicityByKey(String? key) => key == null ? null : _ethnicityIndex[key];',
'final _ethnicityIndex = {for (final e in kEthnicities) e.key: e};', '',
'Religion? religionByKey(String? key) => key == null ? null : _religionIndex[key];',
'Sect? sectOf(String? religion, String? key) => religion == null || key == null ? null : _sectIndex[\'$religion.$key\'];',
'final _religionIndex = {for (final r in kReligions) r.key: r};',
"final _sectIndex = {for (final s in kSects) '${s.religion}.${s.key}': s};", '',
'final _countryIndex = {for (final c in kCountries) c.iso: c};',
'final _nationalityIndex = {for (final n in kNationalities) n.iso: n};',
'final _occupationIndex = {for (final o in kOccupations) o.key: o};', '',
"Country countryByIso(String iso) => _countryIndex[iso.toUpperCase()] ?? _countryIndex['AE']!;",
'Country? countryOrNull(String? iso) => iso == null ? null : _countryIndex[iso.toUpperCase()];',
'Nationality? nationalityByIso(String? iso) => iso == null ? null : _nationalityIndex[iso.toUpperCase()];',
'Occupation? occupationByKey(String? key) => key == null ? null : _occupationIndex[key];',
'', '/// Longest-prefix match of a dial code, e.g. +9715… → AE.',
'Country? countryForDial(String e164) {',
'  Country? best;',
'  for (final c in kCountries) {',
'    if (e164.startsWith(c.dial) && (best == null || c.dial.length > best.dial.length)) best = c;',
'  }',
'  return best;', '}', '']
os.makedirs(here('mobile/lib/shared/reference'), exist_ok=True)
open(here('mobile/lib/shared/reference/reference_data.dart'), 'w', encoding='utf-8').write('\n'.join(dart))

# ── Backend ──
os.makedirs(here('backend/src/reference'), exist_ok=True)
json.dump({'countries': [c['iso'] for c in countries],
           'countryNationality': {c['iso']: c['nationality'] for c in countries},
           'nationalities': [n['iso'] for n in nats],
           'occupations': [o['key'] for o in occupations],
           'religions': [r['key'] for r in religions],
           'sects': {r['key']: [x['key'] for x in sects if x['religion'] == r['key']] for r in religions},
           'ethnicities': [e['key'] for e in ethnicities],
           'languages': [x['code'] for x in languages],
           'regions': [r['code'] for r in regions],
           'countryGroups': {g['key']: g['countries'] for g in country_groups},
           'occupationCategories': {o['key']: o['category'] for o in occupations},
           'alpha3': {a3: a2 for a3, a2 in sorted(ALPHA3.items()) if a2 in {c['iso'] for c in countries}},
           'currency': {c['iso']: currency_of(c['iso']) for c in countries if currency_of(c['iso'])}},
          open(here('backend/src/reference/reference.json'), 'w'), indent=0)

# ── Preview ──
p = here('preview/index.html'); s = open(p, encoding='utf-8').read()
block = ('/*REFERENCE-DATA:BEGIN*/const REF=' + json.dumps({'countries': [[c['iso'], c['dial'], flag(c['iso']), c['ar'], c['en'], c['nationality'], c['fr'], c['es']] for c in countries],
         'nationalities': [[n['iso'], n['en'], n['ar'], n['fr'], n['frF'], n['es'], n['esF']] for n in nats], 'occupations': [[o['key'], o['category'], o['en'], o['ar'], o['fr'], o['es']] for o in occupations],
         'religions': [[r['key'], r['en'], r['ar'], [[x['key'], x['en'], x['ar'], x['fr'], x['es']] for x in sects if x['religion'] == r['key']], r['fr'], r['es']] for r in religions],
         'ethnicities': [[g['key'], g['en'], g['ar'], g['fr'], [[e['key'], e['en'], e['ar'], e['fr'], e['es']] for e in ethnicities if e['group'] == g['key']], g['es']] for g in eth_groups],
         'occCats': [[c['key'], c['en'], c['ar'], c['fr'], c['es']] for c in occ_cats],
         'languages': [[x['code'], x['en'], x['ar'], x['fr'], x['es']] for x in languages],
         'countryGroups': [[g['key'], g['en'], g['ar'], g['fr'], g['countries'], g['es']] for g in country_groups],
         'regions': {cc: [[r['code'][3:], r['en']] + ([r['ar']] if r['ar'] or r['fr'] else []) + ([r['fr']] if r['fr'] else []) for r in grp] for cc, grp in itertools.groupby(regions, key=lambda r: r['country'])}},
         ensure_ascii=False, separators=(',', ':')) + ';/*REFERENCE-DATA:END*/')
if '/*REFERENCE-DATA:BEGIN*/' in s:
    s = re.sub(r'/\*REFERENCE-DATA:BEGIN\*/.*?/\*REFERENCE-DATA:END\*/', lambda _: block, s, flags=re.S)
    open(p, 'w', encoding='utf-8').write(s)
# ── SQL seed for the migration ──
sq = lambda v: "'" + v.replace("'", "''") + "'"
sql = ['-- GENERATED by shared/reference/generate.py from religions.tsv', 'INSERT INTO religions (key, name_en, name_ar, sort_order) VALUES']
sql += [',\n'.join(f"  ({sq(r['key'])}, {sq(r['en'])}, {sq(r['ar'])}, {i})" for i, r in enumerate(religions)) + '\nON CONFLICT (key) DO UPDATE SET name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, sort_order = EXCLUDED.sort_order;']
sql += ['INSERT INTO sects (religion_key, key, name_en, name_ar, sort_order) VALUES']
sql += [',\n'.join(f"  ({sq(x['religion'])}, {sq(x['key'])}, {sq(x['en'])}, {sq(x['ar'])}, {i})" for i, x in enumerate(sects)) + '\nON CONFLICT (religion_key, key) DO UPDATE SET name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, sort_order = EXCLUDED.sort_order;']
open(here('backend/prisma/reference_religions.sql'), 'w', encoding='utf-8').write('\n'.join(sql) + '\n')
esql = ['-- GENERATED by shared/reference/generate.py from ethnicities.tsv', 'INSERT INTO ethnicities (key, group_key, name_en, name_ar, sort_order) VALUES']
esql += [',\n'.join(f"  ({sq(e['key'])}, {sq(e['group'])}, {sq(e['en'])}, {sq(e['ar'])}, {i})" for i, e in enumerate(ethnicities)) + '\nON CONFLICT (key) DO UPDATE SET group_key = EXCLUDED.group_key, name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, sort_order = EXCLUDED.sort_order;']
open(here('backend/prisma/reference_ethnicities.sql'), 'w', encoding='utf-8').write('\n'.join(esql) + '\n')
rsql = ['-- GENERATED by shared/reference/generate.py (ISO 3166-2 first-level regions, languages, occupations)',
        'INSERT INTO regions (code, country_code, name_en, name_ar, name_fr) VALUES']
rsql += [',\n'.join(f"  ({sq(r['code'])}, {sq(r['country'])}, {sq(r['en'])}, {sq(r['ar'] or r['en'])}, {sq(r['fr'] or r['en'])})" for r in regions) + '\nON CONFLICT (code) DO UPDATE SET name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, name_fr = EXCLUDED.name_fr;']
rsql += ['INSERT INTO spoken_languages (code, name_en, name_ar, name_fr, sort_order) VALUES']
rsql += [',\n'.join(f"  ({sq(x['code'])}, {sq(x['en'])}, {sq(x['ar'])}, {sq(x['fr'])}, {i})" for i, x in enumerate(languages)) + '\nON CONFLICT (code) DO UPDATE SET name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, name_fr = EXCLUDED.name_fr, sort_order = EXCLUDED.sort_order;']
rsql += ['INSERT INTO occupation_categories (key, name_en, name_ar, name_fr, sort_order) VALUES']
rsql += [',\n'.join(f"  ({sq(c['key'])}, {sq(c['en'])}, {sq(c['ar'])}, {sq(c['fr'])}, {i})" for i, c in enumerate(occ_cats)) + '\nON CONFLICT (key) DO UPDATE SET name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, name_fr = EXCLUDED.name_fr, sort_order = EXCLUDED.sort_order;']
rsql += ['INSERT INTO occupations (key, category_key, name_en, name_ar, name_fr) VALUES']
rsql += [',\n'.join(f"  ({sq(o['key'])}, {sq(o['category'])}, {sq(o['en'])}, {sq(o['ar'])}, {sq(o['fr'])})" for o in occupations) + '\nON CONFLICT (key) DO UPDATE SET category_key = EXCLUDED.category_key, name_en = EXCLUDED.name_en, name_ar = EXCLUDED.name_ar, name_fr = EXCLUDED.name_fr;']
open(here('backend/prisma/reference_regions_languages_occupations.sql'), 'w', encoding='utf-8').write('\n'.join(rsql) + '\n')
# occupations only (categories first), for migrations that extend the list
osql = ['-- GENERATED by shared/reference/generate.py (occupation categories and occupations)'] + rsql[-4:]
open(here('backend/prisma/reference_occupations.sql'), 'w', encoding='utf-8').write('\n'.join(osql) + '\n')
print(f'{len(regions)} regions in {len({r["country"] for r in regions})} countries, {len(languages)} languages, {len(occ_cats)} occupation categories')
print(f'{len(eth_groups)} ethnicity groups, {len(ethnicities)} ethnicities')
print(f'{len(religions)} religions, {len(sects)} sects')
print(f'{len(country_groups)} country groups: ' + ', '.join(f"{g['key']} {len(g['countries'])}" for g in country_groups))
print(f'{len(countries)} countries, {len(nats)} nationalities, {len(occupations)} occupations')
