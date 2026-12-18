import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { defaultInterest, mixByGender, poolSplit, womenShare, Sex } from '../../src/domain/gender-mix';

type C = { id: string; g: Sex };
const people = (n: number, g: Sex): C[] => Array.from({ length: n }, (_, i) => ({ id: `${g[0]}${i}`, g }));
// a small seeded generator so the tests are reproducible
const seeded = (seed: number) => () => ((seed = (seed * 1103515245 + 12345) % 2 ** 31) / 2 ** 31);
const women = (xs: C[]) => xs.filter((x) => x.g === 'FEMALE').length;

describe('interested in (v0.61)', () => {
  test('shares: women 75 %, men 25 %, both 50 %', () => {
    assert.equal(womenShare('WOMEN'), 0.75);
    assert.equal(womenShare('MEN'), 0.25);
    assert.equal(womenShare('BOTH'), 0.5);
  });
  test('older accounts: a man meant women, a woman meant men', () => {
    assert.equal(defaultInterest('MALE'), 'WOMEN');
    assert.equal(defaultInterest('FEMALE'), 'MEN');
    assert.equal(defaultInterest(null), 'BOTH');
  });
  test('WOMEN → 75 % women on every page of 20, order kept inside each gender', () => {
    for (let s = 1; s <= 50; s++) {
      const page = mixByGender([...people(40, 'MALE'), ...people(40, 'FEMALE')], (x) => x.g, 'WOMEN', 20, seeded(s));
      assert.equal(page.length, 20);
      assert.equal(women(page), 15);
      const w = page.filter((x) => x.g === 'FEMALE').map((x) => x.id);
      assert.deepEqual(w, people(15, 'FEMALE').map((x) => x.id));
    }
  });
  test('MEN → 75 % men', () => {
    for (let s = 1; s <= 50; s++) {
      const page = mixByGender([...people(40, 'FEMALE'), ...people(40, 'MALE')], (x) => x.g, 'MEN', 20, seeded(s));
      assert.equal(20 - women(page), 15);
    }
  });
  test('the share holds at every point of the page, not only at the end', () => {
    const page = mixByGender([...people(40, 'MALE'), ...people(40, 'FEMALE')], (x) => x.g, 'WOMEN', 40, seeded(7));
    for (let k = 1; k <= page.length; k++) {
      const w = women(page.slice(0, k));
      assert.ok(Math.abs(w - 0.75 * k) < 1, `after ${k}: ${w} women`);
    }
  });
  test('BOTH → a random mix of both (about half, and not always the same order)', () => {
    const a = mixByGender([...people(30, 'MALE'), ...people(30, 'FEMALE')], (x) => x.g, 'BOTH', 20, seeded(3));
    const b = mixByGender([...people(30, 'MALE'), ...people(30, 'FEMALE')], (x) => x.g, 'BOTH', 20, seeded(11));
    assert.equal(women(a), 10);
    assert.notDeepEqual(a.map((x) => x.g), b.map((x) => x.g));
  });
  test('when one gender runs out the page is filled with the other', () => {
    const page = mixByGender([...people(3, 'FEMALE'), ...people(30, 'MALE')], (x) => x.g, 'WOMEN', 20, seeded(5));
    assert.equal(page.length, 20);
    assert.equal(women(page), 3);
  });
  test('pool split reads enough of both genders', () => {
    assert.deepEqual(poolSplit('WOMEN', 400), { FEMALE: 300, MALE: 100 });
    assert.deepEqual(poolSplit('BOTH', 400), { FEMALE: 200, MALE: 200 });
    assert.deepEqual(poolSplit('MEN', 40), { FEMALE: 20, MALE: 30 });
  });
});
