import { Body, Controller, Delete, Get, Global, HttpCode, Inject, Injectable, Logger, Module, OnModuleInit, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { ApiPropertyOptional } from '@nestjs/swagger';
import { IsBoolean, IsOptional } from 'class-validator';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { NotificationType, Prisma } from '@prisma/client';
import { App, cert, initializeApp } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { ENV, Env } from '../../config/env';
import { AllowPending, AuthUser, CurrentUser } from '../../common/http';
import { PrismaService } from '../../common/infra';
import { AppLocaleCode, asLocale } from '../../domain/locale';
import { EventEmitter } from 'node:events';
import { previewText, SyncTopic, syncTopicsOf } from '../../domain/push-preview';

/**
 * Live updates for the open app (v0.60): "something changed, fetch it again".
 * The chat socket forwards each event to the member's devices as `sync`;
 * nothing private travels in it — only which part of the app to refresh.
 */
@Injectable()
export class SyncEvents extends EventEmitter {
  /** Tell these members' open apps to refresh the given parts. */
  touch(userIds: string[], topics: SyncTopic[]) {
    if (userIds.length && topics.length) this.emit('sync', { userIds: [...new Set(userIds)], topics: [...new Set(topics)] });
  }
}

/** Server-rendered push texts (the in-app list is rendered client-side from keys). */
const PUSH_TEXT: Record<string, Record<AppLocaleCode, [string, string]>> = {
  'push.support_reply': { ar: ['رد من الدعم', 'وصل رد جديد على طلب الدعم الخاص بك'], en: ['Support replied', 'There is a new reply to your support request'], fr: ['Réponse du support', 'Votre demande d’assistance a reçu une réponse'], es: ['Respuesta de soporte', 'Hay una nueva respuesta a tu solicitud de soporte'] },
  'push.new_match': { ar: ['توافق جديد', 'أعجب كلٌّ منكما بالآخر — المحادثة مفتوحة الآن'], en: ["It's a match", 'You both liked each other — your chat is open'], fr: ['C’est réciproque', 'Vous vous plaisez mutuellement — la conversation est ouverte'], es: ['¡Es un match!', 'Os habéis gustado mutuamente: tu chat está abierto'] },
  'push.new_suggestion': { ar: ['عضو جديد يناسبك', 'انضم شخص يطابق تفضيلاتك — اطّلع على ملفه'], en: ['Someone new for you', 'A new member matches what you are looking for'], fr: ['Quelqu’un de nouveau pour vous', 'Un nouveau membre correspond à vos critères'], es: ['Alguien nuevo para ti', 'Un nuevo miembro encaja con lo que buscas'] },
  'push.profile_dormant': { ar: ['ملفك متوقف مؤقتًا', 'لم تزر ميتيديا منذ فترة، فأخفينا ملفك. افتح التطبيق ليظهر من جديد'], en: ['Your profile is paused', 'You have been away, so your profile is hidden. Open the app to show it again'], fr: ['Votre profil est en pause', 'Vous étiez absent(e) : votre profil est masqué. Ouvrez l’app pour le réafficher'], es: ['Tu perfil está en pausa', 'Llevas un tiempo sin entrar, así que ocultamos tu perfil. Abre la app para volver a mostrarlo'] },
  'push.account_restricted': { ar: ['ملفك قيد المراجعة', 'أخفينا ملفك مؤقتًا حتى يراجعه فريقنا — يمكنك استخدام التطبيق كالمعتاد'], en: ['Your profile is under review', 'It is hidden until our team reviews it — you can keep using the app'], fr: ['Votre profil est en cours d’examen', 'Il est masqué jusqu’à l’examen de notre équipe — vous pouvez utiliser l’app'], es: ['Tu perfil está en revisión', 'Está oculto hasta que nuestro equipo lo revise: puedes seguir usando la app'] },
  'push.new_like': { ar: ['إعجاب جديد', 'أعجب شخص بملفك'], en: ['New like', 'Someone liked your profile'], fr: ['Nouveau j’aime', 'Quelqu’un a aimé votre profil'], es: ['Nuevo me gusta', 'A alguien le gustó tu perfil'] },
  'push.new_message': { ar: ['رسالة جديدة', 'لديك رسالة جديدة'], en: ['New message', 'You have a new message'], fr: ['Nouveau message', 'Vous avez un nouveau message'], es: ['Mensaje nuevo', 'Tienes un mensaje nuevo'] },
  'push.new_photo': { ar: ['صورة جديدة', 'أرسل إليك صورة'], en: ['New photo', 'You received a photo'], fr: ['Nouvelle photo', 'Vous avez reçu une photo'], es: ['Foto nueva', 'Has recibido una foto'] },
  'push.new_voice': { ar: ['رسالة صوتية', 'وصلتك رسالة صوتية'], en: ['Voice message', 'You received a voice message'], fr: ['Message vocal', 'Vous avez reçu un message vocal'], es: ['Mensaje de voz', 'Has recibido un mensaje de voz'] },
  'push.new_share': { ar: ['مشاركة جديدة', 'شارك معك موقعاً أو جهة اتصال أو بيانات'], en: ['Something shared', 'You received a location, a contact or details'], fr: ['Nouveau partage', 'Vous avez reçu un lieu, un contact ou des coordonnées'], es: ['Algo compartido', 'Has recibido una ubicación, un contacto o unos datos'] },
  'push.new_file': { ar: ['مستند جديد', 'وصلك مستند'], en: ['New document', 'You received a document'], fr: ['Nouveau document', 'Vous avez reçu un document'], es: ['Documento nuevo', 'Has recibido un documento'] },
  'push.verification_approved': { ar: ['تم اعتماد ملفك', 'ملفك ظاهر الآن لمن يناسبك'], en: ['Profile approved', 'Your profile is now live'], fr: ['Profil approuvé', 'Votre profil est maintenant en ligne'], es: ['Perfil aprobado', 'Tu perfil ya está publicado'] },
  'push.verification_rejected': { ar: ['نحتاج بعض التعديلات', 'راجع سبب الرفض وأعد الإرسال'], en: ['Changes needed', 'See why and resubmit'], fr: ['Modifications nécessaires', 'Voyez pourquoi et renvoyez-le'], es: ['Hacen falta cambios', 'Mira el motivo y vuelve a enviarlo'] },
  'push.new_compliment': { ar: ['رسالة إطراء', 'وصلك إطراء مع إعجاب — اطّلع عليه'], en: ['A compliment for you', 'Someone liked you and left a compliment'], fr: ['Un compliment pour vous', 'Quelqu’un vous a aimé(e) et a laissé un compliment'], es: ['Un cumplido para ti', 'A alguien le gustaste y te dejó un cumplido'] },
  'push.message_request': { ar: ['طلب مراسلة', 'وصلك طلب مراسلة — اطّلع عليه'], en: ['Message request', 'You have a new message request'], fr: ['Demande de message', 'Vous avez une nouvelle demande de message'], es: ['Solicitud de mensaje', 'Tienes una nueva solicitud de mensaje'] },
  'push.nearby_request': { ar: ['شخص بالقرب منك', 'شخص في نفس المكان يريد التحدث معك'], en: ['Someone nearby', 'Someone in the same place would like to talk to you'], fr: ['Quelqu’un près de vous', 'Quelqu’un au même endroit aimerait vous parler'], es: ['Alguien cerca', 'Alguien en el mismo lugar quiere hablar contigo'] },
  'push.nearby_connect': { ar: ['تعارف جديد', 'التقيتما عبر «بالجوار»'], en: ['New connection', 'You connected through Nearby'], fr: ['Nouvelle connexion', 'Vous vous êtes connectés via À proximité'], es: ['Nueva conexión', 'Os conectasteis con Cerca'] },
  'push.rematch_request': { ar: ['طلب إعادة تطابق', 'يرغب شخص في إعادة التطابق معك'], en: ['Re-match request', 'Someone would like to match again'], fr: ['Demande de reprise', 'Quelqu’un souhaite renouer l’affinité'], es: ['Solicitud de nuevo match', 'Alguien quiere volver a hacer match'] },
  'push.rematch_accepted': { ar: ['تمت إعادة التطابق', 'المحادثة مفتوحة من جديد'], en: ['Matched again', 'Your chat is open again'], fr: ['Affinité rétablie', 'Votre conversation est de nouveau ouverte'], es: ['Match de nuevo', 'Tu chat vuelve a estar abierto'] },
  'push.compat_started': { ar: ['أسئلة التوافق', 'بدأ الطرف الآخر أسئلة التوافق في محادثتكما'], en: ['Compatibility questions', 'Your match started the compatibility questions in your chat'], fr: ['Questions de compatibilité', 'Votre affinité a commencé les questions de compatibilité'], es: ['Preguntas de afinidad', 'Tu match empezó las preguntas de afinidad en vuestro chat'] },
  'push.compat_new_round': { ar: ['أسئلة توافق جديدة', 'مجموعة جديدة من أسئلة التوافق جاهزة في محادثتكما — لن تتكرر أي أسئلة سابقة'], en: ['New compatibility questions', 'A new set is ready in your chat — no earlier question is repeated'], fr: ['Nouvelles questions de compatibilité', 'Une nouvelle série est prête dans votre conversation — aucune question ne se répète'], es: ['Nuevas preguntas de afinidad', 'Hay una nueva ronda lista en vuestro chat; no se repite ninguna pregunta anterior'] },
  'push.compat_ready': { ar: ['نتيجة التوافق جاهزة', 'أكملتما الأسئلة — النتيجة في المحادثة'], en: ['Compatibility result ready', 'You both finished — the result is in your chat'], fr: ['Résultat de compatibilité prêt', 'Vous avez terminé tous les deux — le résultat est dans la conversation'], es: ['Resultado de afinidad listo', 'Los dos habéis terminado: el resultado está en el chat'] },
  'push.conversation_expiring': { ar: ['محادثة ستُحذف قريبًا', 'أرسل رسالة لتبقى المحادثة'], en: ['A chat expires soon', 'Send a message to keep it'], fr: ['Une conversation expire bientôt', 'Envoyez un message pour la garder'], es: ['Un chat caduca pronto', 'Envía un mensaje para conservarlo'] },
  'push.subscription_billing_issue': { ar: ['مشكلة في تجديد الاشتراك', 'حدّث طريقة الدفع في المتجر لتستمر مزاياك'], en: ['Subscription payment issue', 'Update your payment method in the store to keep your plan'], fr: ['Problème de paiement de l’abonnement', 'Mettez à jour votre moyen de paiement dans la boutique pour garder votre offre'], es: ['Problema con el pago de la suscripción', 'Actualiza tu método de pago en la tienda para conservar tu plan'] },
  'push.subscription_expired': { ar: ['انتهى اشتراكك', 'يمكنك التجديد في أي وقت من صفحة الخطط'], en: ['Your subscription ended', 'Renew any time from Plans'], fr: ['Votre abonnement a pris fin', 'Renouvelez à tout moment depuis les Offres'], es: ['Tu suscripción terminó', 'Renueva cuando quieras desde Planes'] },
};

/** Which preference switch silences a push (the in-app list always keeps the notification). */
export type PushCategory = 'matches' | 'likes' | 'messages' | 'suggestions';
export function categoryOf(key: string): PushCategory | null {
  if (key === 'push.new_message' || key === 'push.new_photo' || key === 'push.new_voice' || key === 'push.new_file' || key === 'push.new_share' || key === 'push.message_request' || key === 'push.nearby_request' || key === 'push.nearby_connect') return 'messages';
  if (key === 'push.new_like' || key === 'push.new_compliment') return 'likes';
  if (key === 'push.new_match' || key === 'push.rematch_request' || key === 'push.rematch_accepted') return 'matches';
  if (key === 'push.new_suggestion') return 'suggestions';
  return null; // account, safety, payments: always sent
}

/** "Don't repeat" windows: an alert of the same kind inside the window is dropped. */
export interface Dedupe {
  key: string;
  seconds: number;
}

/** Message sounds vs. everything else; a match / compliment gets the warm chime. */
export function soundFor(key: string): { ios: string; android: string; channel: string } {
  if (key === 'push.new_message' || key === 'push.new_photo' || key === 'push.new_voice' || key === 'push.new_file' || key === 'push.new_share') return { ios: 'olfa_message.wav', android: 'olfa_message', channel: 'olfa_messages' };
  if (key === 'push.new_match' || key === 'push.new_compliment' || key === 'push.rematch_accepted') return { ios: 'olfa_match.wav', android: 'olfa_match', channel: 'olfa_matches' };
  return { ios: 'olfa_notification.wav', android: 'olfa_notification', channel: 'olfa_general' };
}

@Injectable()
export class NotificationsService implements OnModuleInit {
  private readonly log = new Logger('Notifications');
  private fcm: App | null = null;

  constructor(private readonly prisma: PrismaService, @Inject(ENV) private readonly env: Env, private readonly sync: SyncEvents) {}

  onModuleInit() {
    if (this.env.FCM_CREDENTIALS_JSON) {
      this.fcm = initializeApp({ credential: cert(JSON.parse(this.env.FCM_CREDENTIALS_JSON)) }, 'olfa');
    } else {
      this.log.warn('FCM not configured: notifications are stored but not pushed');
    }
  }

  /**
   * Claims the right to send an alert of this kind now: true only when the
   * last one is older than the window (one atomic statement — two workers can
   * never both win). A dropped repeat is counted, for the admin stats.
   */
  async claim(userId: string, d: Dedupe, tx?: Prisma.TransactionClient): Promise<boolean> {
    const db = tx ?? this.prisma;
    const won = await db.$queryRaw<{ ok: number }[]>`
      INSERT INTO notification_throttle (user_id, key, last_sent_at) VALUES (${userId}::uuid, ${d.key.slice(0, 80)}, now())
      ON CONFLICT (user_id, key) DO UPDATE SET last_sent_at = now(), suppressed = 0
        WHERE notification_throttle.last_sent_at < now() - make_interval(secs => ${d.seconds})
      RETURNING 1 AS ok`;
    if (won.length) return true;
    await db.$executeRaw`UPDATE notification_throttle SET suppressed = suppressed + 1 WHERE user_id = ${userId}::uuid AND key = ${d.key.slice(0, 80)}`;
    return false;
  }

  /**
   * Stores the notification and pushes it to the user's active devices.
   * With `dedupe`, a repeat inside the window is dropped (nothing stored or sent);
   * returns whether it went out.
   */
  async notify(userId: string, type: NotificationType, key: string, data: Record<string, string> = {}, tx?: Prisma.TransactionClient, opts: { dedupe?: Dedupe } = {}): Promise<boolean> {
    const db = tx ?? this.prisma;
    if (opts.dedupe && !(await this.claim(userId, opts.dedupe, tx))) return false;
    await db.notification.create({ data: { userId, type, titleKey: `${key}.title`, bodyKey: `${key}.body`, data } });
    if (!tx) {
      // the open app refreshes the badge and the affected page at once
      this.sync.touch([userId], syncTopicsOf(type));
      await this.push(userId, key, data);
    }
    return true;
  }

  /** The member's push switches (all on until they change one). */
  async prefs(userId: string) {
    const p = await this.prisma.notificationPreference.findUnique({ where: { userId } });
    return { matches: p?.matches ?? true, likes: p?.likes ?? true, messages: p?.messages ?? true, suggestions: p?.suggestions ?? true, previews: p?.previews ?? false };
  }

  async setPrefs(userId: string, v: Partial<Record<PushCategory | 'previews', boolean>>) {
    const data = Object.fromEntries(Object.entries(v).filter(([k, x]) => ['matches', 'likes', 'messages', 'suggestions', 'previews'].includes(k) && typeof x === 'boolean'));
    await this.prisma.notificationPreference.upsert({ where: { userId }, create: { userId, ...data }, update: { ...data, updatedAt: new Date() } });
    return this.prefs(userId);
  }

  /**
   * Call after the surrounding transaction commits. With `dedupe`, a repeat inside the window is not pushed.
   * `preview` (messages): the sender's name and the first words — shown only when the member turned
   * previews on, and never for disappearing messages (the caller leaves it out then).
   */
  async push(userId: string, key: string, data: Record<string, string>, opts: { dedupe?: Dedupe; preview?: { name: string; text: string } } = {}) {
    if (!this.fcm) return;
    const cat = categoryOf(key);
    const prefs = await this.prefs(userId);
    if (cat && !prefs[cat]) return; // switched off by the member
    if (opts.dedupe && !(await this.claim(userId, opts.dedupe))) return;
    const [user, sessions] = await Promise.all([
      this.prisma.user.findUnique({ where: { id: userId }, select: { locale: true } }),
      this.prisma.userSession.findMany({ where: { userId, revokedAt: null, fcmToken: { not: null } }, select: { id: true, fcmToken: true } }),
    ]);
    if (sessions.length === 0) return;
    const lang = asLocale(user?.locale);
    const generic = PUSH_TEXT[key]?.[lang];
    const shown = opts.preview && prefs.previews ? [opts.preview.name.slice(0, 60), previewText(key, opts.preview.text, lang)] : generic;
    const res = await getMessaging(this.fcm).sendEachForMulticast({
      tokens: sessions.map((s) => s.fcmToken!),
      notification: shown ? { title: shown[0], body: shown[1] } : undefined,
      data: { type: key, ...data },
      // Delivered at once even when the app is closed (high priority), grouped per chat;
      // Meetedia's own sounds (bundled in the app): one for messages, one for everything else.
      apns: {
        headers: { 'apns-priority': '10', 'apns-push-type': 'alert', ...(data.conversationId ? { 'apns-collapse-id': data.conversationId.slice(0, 64) } : {}) },
        payload: { aps: { sound: soundFor(key).ios, 'thread-id': data.conversationId ?? key, 'mutable-content': 1 } },
      },
      android: { priority: 'high', ttl: 86_400_000, notification: { channelId: soundFor(key).channel, sound: soundFor(key).android, tag: data.conversationId, priority: 'high', visibility: 'private' } },
    });
    // Drop tokens FCM reports as invalid.
    const dead = res.responses.map((r, i) => (!r.success && /registration-token-not-registered|invalid-argument/.test(r.error?.code ?? '') ? sessions[i].id : null)).filter(Boolean) as string[];
    if (dead.length) await this.prisma.userSession.updateMany({ where: { id: { in: dead } }, data: { fcmToken: null } });
  }

  list(userId: string, before?: Date) {
    return this.prisma.notification.findMany({
      where: { userId, ...(before ? { createdAt: { lt: before } } : {}) },
      orderBy: { createdAt: 'desc' },
      take: 30,
      select: { id: true, type: true, titleKey: true, bodyKey: true, params: true, data: true, readAt: true, createdAt: true },
    });
  }

  markAllRead(userId: string) {
    return this.prisma.notification.updateMany({ where: { userId, readAt: null }, data: { readAt: new Date() } });
  }

  markRead(userId: string, id: string) {
    return this.prisma.notification.updateMany({ where: { id, userId, readAt: null }, data: { readAt: new Date() } });
  }

  remove(userId: string, id: string) {
    return this.prisma.notification.deleteMany({ where: { id, userId } });
  }

  unreadCount(userId: string) {
    return this.prisma.notification.count({ where: { userId, readAt: null } });
  }
}

export class NotificationPrefsDto {
  @ApiPropertyOptional() @IsOptional() @IsBoolean() matches?: boolean;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() likes?: boolean;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() messages?: boolean;
  @ApiPropertyOptional() @IsOptional() @IsBoolean() suggestions?: boolean;
  /** Sender's name and the first words in message alerts (off by default). */
  @ApiPropertyOptional() @IsOptional() @IsBoolean() previews?: boolean;
}

@ApiTags('notifications')
@ApiBearerAuth()
@Controller('v1/notifications')
export class NotificationsController {
  constructor(private readonly n: NotificationsService) {}

  @AllowPending() @Get()
  list(@CurrentUser() u: AuthUser, @Query('before') before?: string) {
    return this.n.list(u.id, before ? new Date(before) : undefined);
  }

  @AllowPending() @Get('unread-count')
  async unread(@CurrentUser() u: AuthUser) {
    return { count: await this.n.unreadCount(u.id) };
  }

  @AllowPending() @Post('read-all') @HttpCode(204)
  async readAll(@CurrentUser() u: AuthUser) {
    await this.n.markAllRead(u.id);
  }

  @AllowPending() @Post(':id/read') @HttpCode(204)
  async readOne(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.n.markRead(u.id, id);
  }

  /** Push switches: matches · likes · messages · suggestions (the in-app list keeps everything). */
  @AllowPending() @Get('preferences')
  prefs(@CurrentUser() u: AuthUser) {
    return this.n.prefs(u.id);
  }

  @AllowPending() @Put('preferences')
  setPrefs(@CurrentUser() u: AuthUser, @Body() body: NotificationPrefsDto) {
    return this.n.setPrefs(u.id, body);
  }

  @AllowPending() @Delete(':id') @HttpCode(204)
  async remove(@CurrentUser() u: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.n.remove(u.id, id);
  }
}

@Global()
@Module({ controllers: [NotificationsController], providers: [NotificationsService, SyncEvents], exports: [NotificationsService, SyncEvents] })
export class NotificationsModule {}
