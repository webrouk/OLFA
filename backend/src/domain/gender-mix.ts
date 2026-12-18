/**
 * "Interested in" (v0.61): whom a member wants to meet.
 *
 *  - WOMEN → about 75 % women and 25 % men in Explore;
 *  - MEN   → about 75 % men and 25 % women;
 *  - BOTH  → a random mix of both.
 *
 * It is a balance, not a wall: every member can meet members of any gender
 * (marriage, a relationship or friendship). The mix is applied to a page that
 * is already ranked, so the order inside each gender is kept; when one gender
 * runs out the page is filled with the other.
 */
export type InterestedIn = 'WOMEN' | 'MEN' | 'BOTH';
export type Sex = 'MALE' | 'FEMALE';

/** The share of the page that should be women (0..1). */
export function womenShare(i: InterestedIn): number {
  return i === 'WOMEN' ? 0.75 : i === 'MEN' ? 0.25 : 0.5;
}

/** What a member who has not chosen yet means (the app always asks; older accounts were migrated). */
export function defaultInterest(gender: Sex | null | undefined): InterestedIn {
  return gender === 'MALE' ? 'WOMEN' : gender === 'FEMALE' ? 'MEN' : 'BOTH';
}

/** How many candidates to read from each gender's pool for a pool of `total`. */
export function poolSplit(i: InterestedIn, total: number): { FEMALE: number; MALE: number } {
  const min = Math.max(20, Math.ceil(total * 0.2)); // always enough of the smaller side to fill its share
  const f = Math.max(min, Math.ceil(total * womenShare(i)));
  const m = Math.max(min, Math.ceil(total * (1 - womenShare(i))));
  return { FEMALE: f, MALE: m };
}

/**
 * Interleave a ranked list so that, page by page, women make up `womenShare`
 * of it. Each slot is chosen by an error-diffusion rule: if women are behind
 * their share by a whole slot, take a woman; if ahead, a man; in between, a
 * woman with the probability of the remaining gap — so 75/25 holds exactly over
 * a page while the pattern is not fixed (BOTH becomes a random 50/50 mix).
 */
export function mixByGender<T>(items: T[], genderOf: (t: T) => Sex, interestedIn: InterestedIn, limit: number, rand: () => number = Math.random): T[] {
  const women = items.filter((x) => genderOf(x) === 'FEMALE');
  const men = items.filter((x) => genderOf(x) !== 'FEMALE');
  const share = womenShare(interestedIn);
  const out: T[] = [];
  let wi = 0;
  let mi = 0;
  let wCount = 0;
  while (out.length < limit && (wi < women.length || mi < men.length)) {
    const gap = share * (out.length + 1) - wCount; // women still owed after this slot
    let pickWoman = gap >= 1 ? true : gap <= 0 ? false : rand() < gap;
    if (pickWoman && wi >= women.length) pickWoman = false;
    if (!pickWoman && mi >= men.length) pickWoman = true;
    if (pickWoman) {
      out.push(women[wi++]);
      wCount++;
    } else out.push(men[mi++]);
  }
  return out;
}
