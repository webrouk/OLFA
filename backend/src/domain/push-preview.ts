/**
 * Push texts that carry a little of the message (only when the member turned
 * "previews" on) and the live-update topics of each notification type.
 */
import type { AppLocaleCode } from './locale';

export type SyncTopic = 'likes' | 'matches' | 'notifications' | 'profile' | 'plan' | 'map' | 'conversations';

/** Which parts of the open app refresh when a notification of this type is stored. */
export function syncTopicsOf(type: string): SyncTopic[] {
  const t: SyncTopic[] = ['notifications'];
  if (type === 'NEW_LIKE' || type === 'NEW_COMPLIMENT') t.push('likes');
  if (type === 'NEW_MATCH' || type === 'REMATCH_ACCEPTED' || type === 'REMATCH_REQUEST') t.push('matches', 'conversations');
  if (type === 'VERIFICATION_APPROVED' || type === 'VERIFICATION_REJECTED' || type === 'ACCOUNT_RESTRICTED') t.push('profile');
  if (type === 'SUBSCRIPTION') t.push('plan');
  if (type === 'CONVERSATION_EXPIRING' || type === 'MESSAGE_REQUEST' || type === 'NEARBY_CONNECT') t.push('conversations');
  return t;
}

const KIND: Record<string, Record<AppLocaleCode, string>> = {
  'push.new_photo': { ar: '📷 صورة', en: '📷 Photo', fr: '📷 Photo', es: '📷 Foto' },
  'push.new_voice': { ar: '🎤 رسالة صوتية', en: '🎤 Voice message', fr: '🎤 Message vocal', es: '🎤 Mensaje de voz' },
  'push.new_file': { ar: '📄 مستند', en: '📄 Document', fr: '📄 Document', es: '📄 Documento' },
  'push.new_share': { ar: '📎 مشاركة', en: '📎 Shared item', fr: '📎 Partage', es: '📎 Elemento compartido' },
};

/** The body of a message alert with previews on: the first 120 characters, or the kind of attachment. */
export function previewText(key: string, text: string, lang: AppLocaleCode): string {
  const clean = text.replace(/\s+/g, ' ').trim();
  const kind = KIND[key]?.[lang];
  if (!clean) return kind ?? '';
  const short = [...clean].length > 120 ? [...clean].slice(0, 119).join('') + '…' : clean;
  return kind ? `${kind} · ${short}` : short;
}
