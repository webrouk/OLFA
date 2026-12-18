import { test } from 'node:test';
import assert from 'node:assert/strict';
import { distanceBand, clampRadius, metres, requestBodyOk, sealToken, openToken, tokenKey, connectLink, tokenFromLink, pickBumpPartner } from '../../src/domain/nearby';

const K = tokenKey('x'.repeat(40));

test('distance bands are coarse and capped at 500 m', () => {
  assert.equal(distanceBand(20), 100);
  assert.equal(distanceBand(100), 100);
  assert.equal(distanceBand(101), 250);
  assert.equal(distanceBand(420), 500);
  assert.equal(distanceBand(501), null);
  assert.equal(distanceBand(NaN), null);
});

test('radius is clamped to 50–500 m', () => {
  assert.equal(clampRadius(9999), 500);
  assert.equal(clampRadius(5), 50);
  assert.equal(clampRadius('abc'), 500);
  assert.equal(clampRadius(300.4), 300);
});

test('metres is accurate for short distances', () => {
  const d = metres(30.0, 31.0, 30.0009, 31.0);
  assert.ok(d > 95 && d < 105);
  assert.equal(Math.round(metres(1, 1, 1, 1)), 0);
});

test('request text rules', () => {
  assert.ok(requestBodyOk('Hi, I saw you at the cafe'));
  assert.ok(!requestBodyOk('x'));
  assert.ok(!requestBodyOk('a'.repeat(301)));
  assert.ok(!requestBodyOk('call +20 100 123 4567'));
  assert.ok(!requestBodyOk('insta @me'));
  assert.ok(!requestBodyOk('see https://x.io'));
  assert.ok(!requestBodyOk(5));
});

test('tokens: round trip, expiry, purpose, viewer binding, tamper', () => {
  const now = 1_000_000;
  const t = sealToken(K, 'n', 'user-1', now + 1000, 'viewer-9');
  assert.equal(openToken(K, 'n', t, now, 'viewer-9'), 'user-1');
  assert.equal(openToken(K, 'n', t, now + 2000, 'viewer-9'), null);
  assert.equal(openToken(K, 'c', t, now, 'viewer-9'), null);
  assert.equal(openToken(K, 'n', t, now, 'viewer-8'), null);
  assert.equal(openToken(K, 'n', t.slice(0, -2) + 'AA', now, 'viewer-9'), null);
  assert.equal(openToken(tokenKey('y'.repeat(40)), 'n', t, now, 'viewer-9'), null);
  assert.equal(openToken(K, 'n', 'junk', now), null);
  assert.notEqual(sealToken(K, 'n', 'u', now + 1), sealToken(K, 'n', 'u', now + 1));
});

test('connect link round trip', () => {
  const t = sealToken(K, 'c', 'user-1', Date.now() + 60000);
  assert.equal(tokenFromLink(connectLink(t)), t);
  assert.equal(tokenFromLink(t), t);
  assert.equal(tokenFromLink('https://evil.com/c/' + t), null);
});

test('bump pairing needs exactly one candidate in time and range', () => {
  const me = { userId: 'a', lat: 30, lng: 31, at: 10_000 };
  const b = { userId: 'b', lat: 30.0005, lng: 31, at: 12_000 };
  assert.equal(pickBumpPartner(me, [b]), 'b');
  assert.equal(pickBumpPartner(me, [{ ...b, at: 20_000 }]), null);
  assert.equal(pickBumpPartner(me, [{ ...b, lat: 30.01 }]), null);
  assert.equal(pickBumpPartner(me, [b, { ...b, userId: 'c' }]), null);
  assert.equal(pickBumpPartner(me, [b, { ...b, at: 11_000 }]), 'b');
  assert.equal(pickBumpPartner(me, [me]), null);
});
