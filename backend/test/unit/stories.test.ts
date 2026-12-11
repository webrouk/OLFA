import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { storyCountsAgainstLimit, storyStatusAfterScan, storyVisible, storyWindow } from '../../src/domain/stories';

const now = new Date('2026-12-11T20:00:00Z');
const h = (n: number) => new Date(now.getTime() + n * 3_600_000);

describe('stories (v0.68)', () => {
  it('a clean automated scan goes live; flagged or unscanned (manual) stays hidden for review', () => {
    assert.equal(storyStatusAfterScan({ flagged: false, provider: 'rekognition' }), 'LIVE');
    assert.equal(storyStatusAfterScan({ flagged: true, provider: 'rekognition' }), 'HIDDEN');
    assert.equal(storyStatusAfterScan({ flagged: false, provider: 'manual' }), 'HIDDEN');
    assert.equal(storyStatusAfterScan({ flagged: false }), 'HIDDEN');
  });
  it('lives 24 hours by default, within 1–72', () => {
    assert.equal(storyWindow(now).expiresAt.toISOString(), h(24).toISOString());
    assert.equal(storyWindow(now, 500).expiresAt.toISOString(), h(72).toISOString());
    assert.equal(storyWindow(now, 0).expiresAt.toISOString(), h(1).toISOString());
  });
  it('only live, unexpired, not deleted stories are visible', () => {
    assert.equal(storyVisible({ status: 'LIVE', deletedAt: null, expiresAt: h(1) }, now), true);
    assert.equal(storyVisible({ status: 'LIVE', deletedAt: null, expiresAt: h(-1) }, now), false);
    assert.equal(storyVisible({ status: 'HIDDEN', deletedAt: null, expiresAt: h(1) }, now), false);
    assert.equal(storyVisible({ status: 'LIVE', deletedAt: now, expiresAt: h(1) }, now), false);
  });
  it('the limit counts uploads in progress (for an hour) and live or hidden ones', () => {
    assert.equal(storyCountsAgainstLimit({ status: 'UPLOADING', deletedAt: null, expiresAt: null, createdAt: h(-0.5) }, now), true);
    assert.equal(storyCountsAgainstLimit({ status: 'PROCESSING', deletedAt: null, expiresAt: null, createdAt: h(-2) }, now), false);
    assert.equal(storyCountsAgainstLimit({ status: 'HIDDEN', deletedAt: null, expiresAt: h(3), createdAt: h(-1) }, now), true);
    assert.equal(storyCountsAgainstLimit({ status: 'REJECTED', deletedAt: null, expiresAt: null, createdAt: h(-1) }, now), false);
  });
});
