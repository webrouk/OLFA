import { test } from 'node:test';
import assert from 'node:assert/strict';
import { choosePicks, decideAccount, DEFAULT_ACCOUNT_RULES, localDayHour, parseAccountRules, parsePicksRules } from '../../src/domain/automation';

const day = (s: string) => new Date(s + 'T09:00:00Z');

test('picks: never shown first, then seen, ranking kept', () => {
  const p = choosePicks(['a', 'b', 'c', 'd'], { count: 3, rotationDays: 30, today: day('2026-12-09'), lastPicked: new Map(), shownBefore: new Set(['a']) });
  assert.deepEqual(p, ['b', 'c', 'd']);
});

test('picks: rotation skips anyone picked within the window', () => {
  const lastPicked = new Map([['b', day('2026-12-01')], ['c', day('2026-10-01')]]);
  const p = choosePicks(['a', 'b', 'c', 'd'], { count: 3, rotationDays: 30, today: day('2026-12-09'), lastPicked, shownBefore: new Set() });
  assert.deepEqual(p, ['a', 'd', 'c']); // b picked 8 days ago is out; c (70 days ago) is back after the fresh ones
});

test('picks: a small pool still gives a full set — oldest picks first', () => {
  const lastPicked = new Map([['a', day('2026-12-08')], ['b', day('2026-12-02')]]);
  assert.deepEqual(choosePicks(['a', 'b'], { count: 2, rotationDays: 30, today: day('2026-12-09'), lastPicked, shownBefore: new Set() }), ['b', 'a']);
});

test('picks: duplicates in the input never repeat', () => {
  assert.deepEqual(choosePicks(['a', 'a', 'b'], { count: 5, rotationDays: 30, today: day('2026-12-09'), lastPicked: new Map(), shownBefore: new Set() }), ['a', 'b']);
});

test('local day/hour follows the member time zone', () => {
  const now = new Date('2026-12-08T21:30:00Z');
  assert.deepEqual(localDayHour(now, 'Asia/Dubai'), { dayKey: '2026-12-09', hour: 1 });
  assert.deepEqual(localDayHour(now, 'America/New_York'), { dayKey: '2026-12-08', hour: 16 });
  assert.equal(localDayHour(now, 'Not/AZone').dayKey, '2026-12-08');
});

test('rules: parsing keeps safe defaults', () => {
  assert.deepEqual(parsePicksRules({ count: 99, hour: 7 }), { count: 7, rotationDays: 30, hour: 7 });
  assert.equal(parseAccountRules({ maxAccountsPerDevice: 0 }).maxAccountsPerDevice, 2);
});

const facts = { status: 'ACTIVE', devicePeers: 0, deviceBanned: false, duplicatePhoto: false };

test('account: the device of a banned account → hold; many accounts on one device → flag only', () => {
  assert.deepEqual(decideAccount({ ...facts, devicePeers: 1, deviceBanned: true }, DEFAULT_ACCOUNT_RULES), { hold: true, flags: ['BANNED_DEVICE'], reason: 'banned_device' });
  assert.deepEqual(decideAccount({ ...facts, devicePeers: 2 }, DEFAULT_ACCOUNT_RULES), { hold: false, flags: ['DUPLICATE_DEVICE'], reason: null });
  assert.deepEqual(decideAccount({ ...facts, devicePeers: 1 }, DEFAULT_ACCOUNT_RULES).flags, []);
});

test('account: a copied photo → hold (can be turned off)', () => {
  assert.equal(decideAccount({ ...facts, duplicatePhoto: true }, DEFAULT_ACCOUNT_RULES).reason, 'duplicate_photo');
  assert.deepEqual(decideAccount({ ...facts, duplicatePhoto: true }, { ...DEFAULT_ACCOUNT_RULES, holdOnDuplicatePhoto: false }), { hold: false, flags: ['DUPLICATE_PHOTO'], reason: null });
});

test('account: closed accounts are only flagged', () => {
  assert.equal(decideAccount({ ...facts, status: 'SUSPENDED', deviceBanned: true }, DEFAULT_ACCOUNT_RULES).hold, false);
});
