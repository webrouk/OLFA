import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { approximatePoint, cellCentre, cellSize } from '../../src/domain/people-map';
import { DEFAULT_PRIVACY, privacyOf, sharesDistance } from '../../src/domain/privacy';
import { haversineKm } from '../../src/domain/proximity';

describe('people map: approximate points', () => {
  const S = 'test-secret';
  test('a point stays inside its ~2 km cell, away from the stored position, and is stable', () => {
    for (const [lat, lng] of [[25.2, 55.27], [24.47, 54.37], [30.04, 31.24], [51.5, -0.12], [-33.87, 151.21]] as const) {
      const a = approximatePoint(S, 'u1', lat, lng, 2);
      const b = approximatePoint(S, 'u1', lat, lng, 2);
      assert.deepEqual(a, b, 'same member, same cell → same point');
      const km = haversineKm(lat, lng, a.lat, a.lng);
      assert.ok(km < 2 * Math.SQRT2 + 0.01, `stays within the cell (${km.toFixed(2)} km)`);
      const { dLat, dLng } = cellSize(lat, 2);
      assert.equal(Math.floor(a.lat / dLat), Math.floor(lat / dLat), 'same row');
      assert.ok(Math.abs(a.lng - lng) < dLng * 1.01, 'same column');
    }
  });
  test('moving inside the cell does not move the point; another member gets another point', () => {
    const { dLat } = cellSize(25.2, 2);
    const base = Math.floor(25.2 / dLat) * dLat;
    const p1 = approximatePoint(S, 'u1', base + dLat * 0.2, 55.27, 2);
    const p2 = approximatePoint(S, 'u1', base + dLat * 0.7, 55.27, 2);
    assert.deepEqual(p1, p2);
    assert.notDeepEqual(approximatePoint(S, 'u2', 25.2, 55.27, 2), approximatePoint(S, 'u1', 25.2, 55.27, 2));
  });
  test('without the server secret the offset cannot be undone', () => {
    assert.notDeepEqual(approximatePoint('other', 'u1', 25.2, 55.27, 2), approximatePoint(S, 'u1', 25.2, 55.27, 2));
  });
  test('the viewer is centred on their own cell', () => {
    const c = cellCentre(25.2, 55.27, 2);
    assert.ok(haversineKm(25.2, 55.27, c.lat, c.lng) < 1.5);
  });
});

describe('people map: visibility', () => {
  test('defaults to nearby; unknown values fall back', () => {
    assert.equal(DEFAULT_PRIVACY.mapVisibility, 'NEARBY');
    assert.equal(privacyOf({ mapVisibility: 'MAP' }).mapVisibility, 'MAP');
    assert.equal(privacyOf({ mapVisibility: 'EVERYWHERE' as never }).mapVisibility, 'NEARBY');
  });
  test('hidden members show no distance anywhere', () => {
    assert.equal(sharesDistance(true, privacyOf({ mapVisibility: 'HIDDEN' })), false);
    assert.equal(sharesDistance(true, privacyOf({ mapVisibility: 'NEARBY' })), true);
    assert.equal(sharesDistance(false, privacyOf({ mapVisibility: 'MAP' })), false);
  });
});
