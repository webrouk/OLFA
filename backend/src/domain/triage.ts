/**
 * Complaint triage — one set of rules for support requests, member reports and
 * consultation disputes. Rule-based and explainable (every decision lists its
 * reasons); it never decides money or punishes anyone: it sorts, sets an SLA,
 * answers simple questions, and sends everything sensitive or complex to a person.
 */
import { foldForSearch } from './text-fold';

export type CaseSource = 'TICKET' | 'REPORT' | 'DISPUTE';
export type Severity = 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL';
export type Route = 'AUTO' | 'HUMAN';
export type CaseKind =
  | 'SAFETY' // threats, violence, self-harm, extortion, a minor
  | 'HARASSMENT'
  | 'FRAUD' // scams, asking for money, fake profiles
  | 'PAYMENT' // charged, refund, subscription money
  | 'CONSULTATION_DISPUTE'
  | 'ACCOUNT_ACCESS' // can't sign in, hacked, code not received
  | 'VERIFICATION'
  | 'PRIVACY' // data, deletion, photos shared
  | 'BUG'
  | 'HOW_TO'
  | 'FEEDBACK'
  | 'OTHER';

export const SEVERITY_RANK: Record<Severity, number> = { LOW: 0, MEDIUM: 1, HIGH: 2, CRITICAL: 3 };
/** First response due within … */
export const SLA_HOURS: Record<Severity, number> = { CRITICAL: 1, HIGH: 4, MEDIUM: 24, LOW: 72 };

/** Keywords per kind, in Arabic, English and French; matched on folded text (أ=ا, ة=ه, …). */
const KEYWORDS: [CaseKind, string[]][] = [
  ['SAFETY', ['تهديد', 'يهددني', 'هددني', 'ابتزاز', 'يبتزني', 'قتل', 'انتحار', 'اذي نفسي', 'عنف', 'اعتداء', 'قاصر', 'طفل', 'قاصره', 'threat', 'blackmail', 'extort', 'kill', 'suicide', 'self harm', 'violence', 'assault', 'minor', 'underage', 'child', 'menace', 'chantage', 'suicide', 'mineur', 'violence']],
  ['HARASSMENT', ['تحرش', 'يتحرش', 'مضايقه', 'يضايقني', 'شتم', 'سب', 'الفاظ', 'صور فاضحه', 'harass', 'insult', 'abuse', 'explicit', 'stalk', 'harcel', 'insulte']],
  ['FRAUD', ['احتيال', 'نصب', 'نصاب', 'طلب مني فلوس', 'طلب مال', 'تحويل مبلغ', 'حساب مزيف', 'وهمي', 'scam', 'fraud', 'asked for money', 'fake profile', 'catfish', 'arnaque', 'escroquer', 'faux profil']],
  ['PAYMENT', ['خصم', 'سحب مبلغ', 'مرتين', 'استرداد', 'استرجاع', 'فلوسي', 'دفعت', 'الاشتراك', 'فاتوره', 'refund', 'charged', 'charge twice', 'double charge', 'payment', 'subscription', 'invoice', 'rembourse', 'prélev', 'paiement', 'abonnement']],
  ['ACCOUNT_ACCESS', ['لا استطيع الدخول', 'ما اقدر ادخل', 'الرمز لا يصل', 'لم يصل الرمز', 'كود التحقق', 'اخترق', 'سرق حسابي', 'تسجيل الدخول', "can't log", 'cannot log', 'login', 'sign in', 'code not', 'otp', 'hacked', 'locked out', 'connexion', 'code non reçu', 'piraté']],
  ['VERIFICATION', ['التوثيق', 'التحقق', 'سيلفي', 'رفض ملفي', 'مراجعه ملفي', 'verification', 'verify', 'selfie', 'rejected', 'vérification']],
  ['PRIVACY', ['خصوصيه', 'حذف حسابي', 'حذف بياناتي', 'نشر صوري', 'صوري', 'privacy', 'delete my account', 'delete my data', 'my photos', 'confidentialit', 'supprimer mon compte']],
  ['BUG', ['خطا', 'لا يعمل', 'يتوقف', 'يعلق', 'مشكله تقنيه', 'bug', 'crash', 'not working', "doesn't work", 'error', 'freeze', 'plante', 'ne marche pas', 'erreur']],
  ['HOW_TO', ['كيف', 'طريقه', 'اين اجد', 'how do i', 'how to', 'where is', 'comment', 'où trouver']],
  ['FEEDBACK', ['اقتراح', 'اقترح', 'ملاحظه', 'suggest', 'feedback', 'idea', 'suggestion', 'avis']],
];

/** Questions with a ready answer (sent automatically; the member can still ask a person). */
export type AutoAnswer = 'OTP_NOT_RECEIVED' | 'VERIFICATION_STATUS' | 'CANCEL_SUBSCRIPTION' | 'CHANGE_PHONE' | 'DELETE_ACCOUNT';
const AUTO_ANSWERS: [AutoAnswer, string[]][] = [
  ['OTP_NOT_RECEIVED', ['الرمز لا يصل', 'لم يصل الرمز', 'ما وصلني الرمز', 'ما وصل الكود', 'code not', 'didn\'t get the code', 'no code', 'otp', 'code non reçu', 'pas reçu le code']],
  ['VERIFICATION_STATUS', ['متى يتم توثيق', 'متى يقبل', 'مراجعه ملفي', 'تحت المراجعه', 'when will my profile', 'still under review', 'pending review', 'en attente de validation']],
  ['CANCEL_SUBSCRIPTION', ['الغاء الاشتراك', 'الغي الاشتراك', 'ايقاف التجديد', 'cancel subscription', 'cancel my subscription', 'stop renewal', 'résilier', 'annuler mon abonnement']],
  ['CHANGE_PHONE', ['تغيير رقم', 'غيرت رقمي', 'رقم جديد', 'change my number', 'change phone', 'new number', 'changer de numéro']],
  ['DELETE_ACCOUNT', ['حذف حسابي', 'احذف حسابي', 'delete my account', 'remove my account', 'supprimer mon compte']],
];

export interface TriageInput {
  source: CaseSource;
  /** support ticket category, report reason, … */
  category?: string | null;
  text: string;
  /** same member's cases in the last 7 days (repeated complaints) */
  recentCases?: number;
  /** reports: distinct people reporting the same member in the last 7 days */
  reporters?: number;
  /** disputes: money is held */
  amountMinor?: number | null;
  /** a follow-up after an automatic answer (it didn't help) */
  afterAutoAnswer?: boolean;
}

export interface TriageResult {
  kind: CaseKind;
  severity: Severity;
  route: Route;
  slaHours: number;
  autoAnswer: AutoAnswer | null;
  reasons: string[];
}

const has = (text: string, words: string[]) => words.some((w) => text.includes(foldForSearch(w)));
const bump = (s: Severity, to: Severity): Severity => (SEVERITY_RANK[to] > SEVERITY_RANK[s] ? to : s);

const REPORT_KIND: Record<string, CaseKind> = { UNDERAGE: 'SAFETY', HARASSMENT: 'HARASSMENT', SPAM_SCAM: 'FRAUD', FAKE_PROFILE: 'FRAUD', INAPPROPRIATE_PHOTO: 'HARASSMENT', NOT_SERIOUS: 'OTHER', OTHER: 'OTHER' };
const TICKET_KIND: Record<string, CaseKind> = { PAYMENT: 'PAYMENT', ACCOUNT: 'ACCOUNT_ACCESS', VERIFICATION: 'VERIFICATION', TECHNICAL: 'BUG', OTHER: 'OTHER' };
const BASE: Record<CaseKind, Severity> = {
  SAFETY: 'CRITICAL', HARASSMENT: 'HIGH', FRAUD: 'HIGH', PAYMENT: 'HIGH', CONSULTATION_DISPUTE: 'HIGH', ACCOUNT_ACCESS: 'MEDIUM',
  VERIFICATION: 'MEDIUM', PRIVACY: 'MEDIUM', BUG: 'MEDIUM', HOW_TO: 'LOW', FEEDBACK: 'LOW', OTHER: 'LOW',
};

export function triage(i: TriageInput): TriageResult {
  const text = foldForSearch(i.text ?? '');
  const reasons: string[] = [];
  // 1 · kind: what the words say wins over the category the member picked (a "technical" ticket about a threat is a safety case)
  let kind: CaseKind =
    i.source === 'DISPUTE' ? 'CONSULTATION_DISPUTE' : i.source === 'REPORT' ? (REPORT_KIND[i.category ?? ''] ?? 'OTHER') : (TICKET_KIND[i.category ?? ''] ?? 'OTHER');
  const found = KEYWORDS.find(([, w]) => has(text, w))?.[0];
  if (found && (SEVERITY_RANK[BASE[found]] > SEVERITY_RANK[BASE[kind]] || kind === 'OTHER')) {
    reasons.push(`words:${found}`);
    kind = found;
  } else reasons.push(`category:${i.category ?? i.source}`);

  // 2 · severity
  let severity = BASE[kind];
  if ((i.recentCases ?? 0) >= 3) {
    severity = bump(severity, 'HIGH');
    reasons.push('repeated');
  }
  if ((i.reporters ?? 0) >= 2) {
    severity = bump(severity, 'HIGH');
    reasons.push('several_reporters');
  }
  if ((i.amountMinor ?? 0) > 0 && kind !== 'SAFETY') {
    severity = bump(severity, 'HIGH');
    reasons.push('money_held');
  }
  if (i.afterAutoAnswer) {
    severity = bump(severity, 'MEDIUM');
    reasons.push('auto_answer_not_enough');
  }

  // 3 · route: only simple, low-risk questions get an automatic answer
  const autoAnswer = i.source === 'TICKET' && !i.afterAutoAnswer && SEVERITY_RANK[severity] <= SEVERITY_RANK.MEDIUM && !['SAFETY', 'HARASSMENT', 'FRAUD', 'PAYMENT'].includes(kind)
    ? (AUTO_ANSWERS.find(([, w]) => has(text, w))?.[0] ?? null)
    : null;
  // everything without a ready answer — and anything sensitive — goes to a person
  const route: Route = autoAnswer ? 'AUTO' : 'HUMAN';
  if (autoAnswer) reasons.push(`answer:${autoAnswer}`);
  return { kind, severity, route, slaHours: SLA_HOURS[severity], autoAnswer, reasons };
}

/** Is a case past its first-response time? (escalated one level, at most to CRITICAL) */
export function escalate(sev: Severity, createdAt: Date, firstResponseAt: Date | null, now = new Date()): Severity | null {
  if (firstResponseAt) return null;
  if (now.getTime() - createdAt.getTime() <= SLA_HOURS[sev] * 3_600_000) return null;
  return sev === 'CRITICAL' ? null : (['LOW', 'MEDIUM', 'HIGH', 'CRITICAL'] as Severity[])[SEVERITY_RANK[sev] + 1];
}
