import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { isSealed, openBody, parseMasterKeys, sealBody } from '../../src/domain/message-crypto';
import { locationProblem, publicDistanceKm, trustedCountry } from '../../src/domain/proximity';

const C1 = '11111111-1111-4111-8111-111111111111';
const C2 = '22222222-2222-4222-8222-222222222222';
const A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

describe('chat messages sealed at rest', () => {
  const k = parseMasterKeys(`1:${randomBytes(32).toString('base64')}`)!;
  test('round trip, Arabic included; the stored form is not the text', () => {
    const s = sealBody(k.keys, k.current, C1, A, 'السلام عليكم 👋');
    assert.ok(isSealed(s));
    assert.ok(!s.includes('السلام'));
    assert.equal(openBody(k.keys, C1, A, s), 'السلام عليكم 👋');
  });
  test('the same text seals differently every time (random IV)', () => {
    assert.notEqual(sealBody(k.keys, k.current, C1, A, 'hello'), sealBody(k.keys, k.current, C1, A, 'hello'));
  });
  test('a sealed body moved to another conversation or sender does not open', () => {
    const s = sealBody(k.keys, k.current, C1, A, 'private');
    assert.equal(openBody(k.keys, C2, A, s), null);
    assert.equal(openBody(k.keys, C1, B, s), null);
  });
  test('tampering is detected', () => {
    const s = sealBody(k.keys, k.current, C1, A, 'private');
    const parts = s.split('.');
    parts[3] = Buffer.from('xxxxxxx').toString('base64url');
    assert.equal(openBody(k.keys, C1, A, parts.join('.')), null);
  });
  test('rotation: the newest key seals, old bodies keep opening', () => {
    const old = sealBody(k.keys, k.current, C1, A, 'before');
    const both = parseMasterKeys(`1:${k.keys['1'].toString('base64')},2:${randomBytes(32).toString('base64')}`)!;
    assert.equal(both.current, '2');
    assert.ok(sealBody(both.keys, both.current, C1, A, 'after').startsWith('e2.'));
    assert.equal(openBody(both.keys, C1, A, old), 'before');
  });
  test('plain text from before sealing stays readable; empty stays empty', () => {
    assert.equal(openBody(k.keys, C1, A, 'old plain text'), 'old plain text');
    assert.equal(sealBody(k.keys, k.current, C1, A, ''), '');
  });
  test('malformed keys are refused', () => {
    assert.throws(() => parseMasterKeys('1:short'));
    assert.equal(parseMasterKeys(undefined), null);
  });
});

describe('location is checked on the server', () => {
  const now = new Date('2026-12-02T12:00:00Z');
  const dubai = { lat: 25.2, lng: 55.27, at: new Date('2026-12-02T11:00:00Z') };
  test('mock positions and (0,0) are refused', () => {
    assert.equal(locationProblem({ lat: 25.2, lng: 55.27, mocked: true }, null, now), 'mocked');
    assert.equal(locationProblem({ lat: 0, lng: 0 }, null, now), 'null_island');
  });
  test('Dubai → Cairo within one hour is impossible; after 5 hours it is a flight', () => {
    assert.equal(locationProblem({ lat: 30.04, lng: 31.24 }, dubai, now), 'impossible_travel');
    assert.equal(locationProblem({ lat: 30.04, lng: 31.24 }, { ...dubai, at: new Date('2026-12-02T07:00:00Z') }, now), null);
  });
  test('moving across town is fine', () => {
    assert.equal(locationProblem({ lat: 25.08, lng: 55.14 }, dubai, now), null);
  });
  test('the device country counts only when another signal agrees', () => {
    assert.equal(trustedCountry('AE', { ip: 'AE' }), 'AE');
    assert.equal(trustedCountry('AE', { phone: 'AE' }), 'AE');
    assert.equal(trustedCountry('FR', { ip: 'AE', phone: 'AE', previous: 'AE' }), null);
    assert.equal(trustedCountry(undefined, { ip: 'AE' }), null);
  });
  test('distances are shown in steps (no triangulation)', () => {
    assert.deepEqual([0.4, 1.9, 4, 9, 11, 26, 51, 199, 201, 499].map((k) => publicDistanceKm(k, true)), [2, 2, 5, 10, 15, 30, 60, 200, 250, 500]);
  });
});
