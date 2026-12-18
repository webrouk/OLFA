/** ISO-4217 exponents for the store currencies Meetedia records (minor units). */
const EXPONENT: Record<string, number> = { AED: 2, SAR: 2, QAR: 2, OMR: 3, KWD: 3, BHD: 3, JOD: 3, EGP: 2, MAD: 2, USD: 2, EUR: 2, GBP: 2 };
export const currencyExponent = (c: string) => {
  const e = EXPONENT[c];
  if (e == null) throw new Error(`unsupported currency ${c}`);
  return e;
};
export const SUPPORTED_CURRENCIES = Object.keys(EXPONENT);
