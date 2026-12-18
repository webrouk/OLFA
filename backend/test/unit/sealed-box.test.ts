import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { open, seal } from '../../src/domain/sealed-box';

describe('sealed box (secrets at rest)', () => {
  const key = randomBytes(32);
  test('round trip', () => {
    assert.equal(open(key, seal(key, 'JBSWY3DPEHPK3PXP', 'olfa:admin-totp'), 'olfa:admin-totp'), 'JBSWY3DPEHPK3PXP');
  });
  test('another purpose, another key or a changed byte cannot open it', () => {
    const b = seal(key, 'secret', 'olfa:admin-totp');
    assert.throws(() => open(key, b, 'olfa:other'));
    assert.throws(() => open(randomBytes(32), b, 'olfa:admin-totp'));
    const t = Buffer.from(b); t[t.length - 1] ^= 1;
    assert.throws(() => open(key, t, 'olfa:admin-totp'));
  });
  test('only 32-byte keys', () => {
    assert.throws(() => seal(randomBytes(16), 'x', 'a'));
  });
});
