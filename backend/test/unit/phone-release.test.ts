import { test } from 'node:test';
import assert from 'node:assert/strict';
import { checkPhone, countryOfE164, PHONE_PLANS } from '../../src/domain/phone-plan';
import { releaseProblems, updateStatus } from '../../src/domain/app-release';

test('every country has a plan whose example passes its own check', () => {
  assert.equal(Object.keys(PHONE_PLANS).length, 244);
  for (const [iso, p] of Object.entries(PHONE_PLANS)) {
    const r = checkPhone(iso, '+' + p.d, p.x);
    assert.ok(r.ok, `${iso} ${p.x}`);
  }
});

test('UAE / Saudi / Egypt mobiles: spacing, trunk 0 and pasted country code', () => {
  assert.deepEqual(checkPhone('AE', '+971', '050 123 4567'), { ok: true, e164: '+971501234567', national: '501234567' });
  assert.deepEqual(checkPhone('AE', '+971', '+971 50 123 4567'), { ok: true, e164: '+971501234567', national: '501234567' });
  assert.deepEqual(checkPhone('AE', '+971', '00971501234567'), { ok: true, e164: '+971501234567', national: '501234567' });
  assert.equal(checkPhone('SA', '+966', '0551234567').ok, true);
  assert.equal(checkPhone('EG', '+20', '01012345678').ok, true);
});

test('wrong length, landline prefix and mismatched calling code are refused', () => {
  assert.deepEqual(checkPhone('AE', '+971', '50123456'), { ok: false, reason: 'length' });
  assert.deepEqual(checkPhone('AE', '+971', '41234567 8'), { ok: false, reason: 'prefix' });
  assert.deepEqual(checkPhone('AE', '+966', '501234567'), { ok: false, reason: 'dial' });
  assert.deepEqual(checkPhone('XX', '+1', '2015550123'), { ok: false, reason: 'country' });
  assert.deepEqual(checkPhone('US', '+1', '1015550123'), { ok: false, reason: 'prefix' });
});

test('NANP territories: 7 digits, or the full number with their area code', () => {
  assert.deepEqual(checkPhone('DO', '+1809', '5551234'), { ok: true, e164: '+18095551234', national: '5551234' });
  assert.deepEqual(checkPhone('DO', '+1809', '829 555 1234'), { ok: true, e164: '+18295551234', national: '8295551234' });
  assert.deepEqual(checkPhone('JM', '+1876', '876 555 1234'), { ok: true, e164: '+18765551234', national: '5551234' });
});

test('mobiles that start with 0 keep it (Côte d’Ivoire)', () => {
  assert.equal(checkPhone('CI', '+225', '0701234567').ok, true);
});

test('country of a number: longest code, shared codes go to their main owner', () => {
  assert.equal(countryOfE164('+971501234567'), 'AE');
  assert.equal(countryOfE164('+12015550123'), 'US');
  assert.equal(countryOfE164('+18765551234'), 'JM');
  assert.equal(countryOfE164('+447400123456'), 'GB');
  assert.equal(countryOfE164('+79161234567'), 'RU');
});

test('app releases: validation and update status', () => {
  const ok = { version: '1.4.0', build: 14, minBuild: 10, releasedAt: '2026-12-04', notes: { ar: 'تحسينات', en: 'Fixes', fr: 'Corrections' } };
  assert.deepEqual(releaseProblems(ok), []);
  assert.deepEqual(releaseProblems({ ...ok, minBuild: 15 }), ['minBuild']);
  assert.deepEqual(releaseProblems({ ...ok, version: '1.4' }), ['version']);
  assert.deepEqual(updateStatus(ok, 14), { updateAvailable: false, updateRequired: false });
  assert.deepEqual(updateStatus(ok, 12), { updateAvailable: true, updateRequired: false });
  assert.deepEqual(updateStatus(ok, 9), { updateAvailable: true, updateRequired: true });
});
