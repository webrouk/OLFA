import { Injectable, Logger } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../../common/infra';
import { AppLocaleCode, asLocale } from '../../domain/locale';
import { AutoAnswer, CaseSource, escalate, Severity, SLA_HOURS, triage, TriageInput } from '../../domain/triage';
import { NotificationsService } from '../notifications/notifications.module';
import { AlertsService } from './alerts.service';

/** Ready answers for simple questions (the member can always write again: a person then takes it). */
const ANSWERS: Record<AutoAnswer, Record<AppLocaleCode, string>> = {
  OTP_NOT_RECEIVED: {
    ar: 'تأكد من أن الرقم مكتوب كاملًا مع رمز الدولة، وانتظر دقيقة قبل طلب رمز جديد. إن لم يصل بعد 3 محاولات جرّب «الاتصال بدلًا من الرسالة» أو انتظر 15 دقيقة. إن استمرت المشكلة ردّ على هذه الرسالة وسيتابع معك فريقنا.',
    en: 'Check the number is complete with the country code and wait a minute before asking for a new code. If it still doesn’t arrive after 3 tries, use "call me instead" or wait 15 minutes. If it keeps failing, reply here and our team will help.',
    fr: 'Vérifiez que le numéro est complet avec l’indicatif et attendez une minute avant de redemander un code. Après 3 essais, choisissez « m’appeler » ou attendez 15 minutes. Si le problème persiste, répondez ici et notre équipe vous aidera.',
    es: 'Comprueba que el número esté completo con el prefijo del país y espera un minuto antes de pedir un código nuevo. Si tras 3 intentos sigue sin llegar, usa «llamarme» o espera 15 minutos. Si sigue fallando, responde aquí y nuestro equipo te ayudará.',
  },
  VERIFICATION_STATUS: {
    ar: 'نراجع الملفات بالترتيب خلال 24 ساعة عادةً. ستصلك رسالة عند الاعتماد أو إن احتجنا تعديلًا. تأكد من أن صورك واضحة وأن السيلفي يُظهر وجهك. إن مرّ أكثر من يومين ردّ على هذه الرسالة.',
    en: 'Profiles are reviewed in order, usually within 24 hours. You’ll be told when it’s approved or if something needs changing. Make sure your photos are clear and the selfie shows your face. If it has been more than two days, reply here.',
    fr: 'Les profils sont examinés dans l’ordre, en général sous 24 heures. Vous serez prévenu(e) de l’approbation ou d’une modification nécessaire. Si plus de deux jours sont passés, répondez ici.',
    es: 'Los perfiles se revisan por orden, normalmente en menos de 24 horas. Te avisaremos cuando se apruebe o si hay que cambiar algo. Asegúrate de que tus fotos sean nítidas y de que el selfie muestre tu cara. Si han pasado más de dos días, responde aquí.',
  },
  CANCEL_SUBSCRIPTION: {
    ar: 'يُلغى التجديد من المتجر الذي اشتركت منه: في iPhone من الإعدادات › اسمك › الاشتراكات، وفي Android من Google Play › الاشتراكات. تبقى مزاياك حتى نهاية الفترة المدفوعة. لأي مشكلة في الدفع ردّ هنا.',
    en: 'Renewal is cancelled in the store you subscribed from: on iPhone, Settings › your name › Subscriptions; on Android, Google Play › Subscriptions. You keep your plan until the end of the paid period. For a payment problem, reply here.',
    fr: 'Le renouvellement s’annule dans la boutique d’achat : sur iPhone, Réglages › votre nom › Abonnements ; sur Android, Google Play › Abonnements. Vous gardez votre offre jusqu’à la fin de la période payée. Pour un problème de paiement, répondez ici.',
    es: 'La renovación se cancela en la tienda donde te suscribiste: en iPhone, Ajustes › tu nombre › Suscripciones; en Android, Google Play › Suscripciones. Conservas tu plan hasta el final del periodo pagado. Si tienes un problema con el pago, responde aquí.',
  },
  CHANGE_PHONE: {
    ar: 'من الإعدادات › الحساب › رقم الجوال، أدخل الرقم الجديد وسيصلك رمز للتأكيد عليه. إن لم يعد الرقم القديم معك وتعذّر الدخول ردّ على هذه الرسالة.',
    en: 'Go to Settings › Account › Mobile number, enter the new number and confirm it with the code we send to it. If you no longer have the old number and can’t sign in, reply here.',
    fr: 'Allez dans Réglages › Compte › Numéro de mobile, saisissez le nouveau numéro et confirmez-le avec le code reçu. Si vous n’avez plus l’ancien numéro et ne pouvez pas vous connecter, répondez ici.',
    es: 'Ve a Ajustes › Cuenta › Número de móvil, introduce el nuevo número y confírmalo con el código que te enviaremos. Si ya no tienes el número antiguo y no puedes entrar, responde aquí.',
  },
  DELETE_ACCOUNT: {
    ar: 'من الإعدادات › إجراءات الحساب › حذف الحساب. يُخفى حسابك فورًا ويُحذف نهائيًا بعد 30 يومًا، ويمكنك التراجع خلالها بتسجيل الدخول. يمكنك أيضًا «تجميد الحساب» مؤقتًا بدل الحذف.',
    en: 'Settings › Account actions › Delete account. Your account is hidden at once and deleted for good after 30 days; signing in within that time cancels it. You can also freeze it for a while instead.',
    fr: 'Réglages › Actions du compte › Supprimer le compte. Il est masqué immédiatement et supprimé définitivement après 30 jours ; vous connecter entre-temps annule la suppression. Vous pouvez aussi le geler temporairement.',
    es: 'Ajustes › Acciones de la cuenta › Eliminar cuenta. Tu cuenta se oculta al instante y se elimina definitivamente a los 30 días; si inicias sesión antes, se cancela. También puedes congelarla un tiempo en su lugar.',
  },
};
const ACK: Record<AppLocaleCode, string> = {
  ar: 'وصلت رسالتك وصُنّفت عاجلة — سيتابعها أحد أعضاء فريقنا في أقرب وقت. إن كنت في خطر الآن فاتصل بالطوارئ في بلدك.',
  en: 'We have your message and marked it urgent — a member of our team will follow up as soon as possible. If you are in danger right now, call your local emergency number.',
  fr: 'Nous avons bien reçu votre message, marqué comme urgent — un membre de l’équipe vous répondra au plus vite. Si vous êtes en danger, appelez les urgences.',
  es: 'Hemos recibido tu mensaje y lo marcamos como urgente: alguien de nuestro equipo te responderá lo antes posible. Si estás en peligro ahora mismo, llama al número de emergencias local.',
};
const PERM: Record<CaseSource, string> = { TICKET: 'support.manage', REPORT: 'reports.manage' };
const SYSTEM_AUTHOR = '00000000-0000-0000-0000-000000000000';

/**
 * Complaint management: every support request and member report is classified (kind · severity · SLA). Simple questions get a ready
 * answer at once; everything else — and anything sensitive or about money — is
 * assigned to the least busy team member who can handle it. Cases past their
 * SLA without a reply move up one level and are re-announced.
 */
@Injectable()
export class TriageService {
  private readonly log = new Logger('Triage');
  constructor(
    private readonly prisma: PrismaService,
    private readonly notifications: NotificationsService,
    private readonly alerts: AlertsService,
  ) {}

  private async recentCases(memberId: string | null) {
    return memberId ? this.prisma.caseTriage.count({ where: { memberId, createdAt: { gt: new Date(Date.now() - 7 * 86_400_000) } } }) : 0;
  }

  /** Least busy active admin with the permission for this source. */
  private async assignee(source: CaseSource): Promise<string | null> {
    const rows = await this.prisma.$queryRaw<{ id: string }[]>`
      SELECT a.id FROM admin_users a
      WHERE a.is_active AND EXISTS (
        SELECT 1 FROM admin_user_roles ur JOIN role_permissions rp ON rp.role_id = ur.role_id JOIN permissions p ON p.id = rp.permission_id
        WHERE ur.admin_id = a.id AND p.key = ${PERM[source]})
      ORDER BY (SELECT count(*) FROM case_triage c WHERE c.assigned_to = a.id AND c.status = 'OPEN'), a.id
      LIMIT 1`;
    return rows[0]?.id ?? null;
  }

  private async save(source: CaseSource, sourceId: string, memberId: string | null, subjectUserId: string | null, input: TriageInput) {
    const r = triage({ ...input, recentCases: await this.recentCases(memberId) });
    const assignedTo = r.route === 'HUMAN' ? await this.assignee(source) : null;
    const data = {
      kind: r.kind, severity: r.severity, route: r.route, autoAnswer: r.autoAnswer, reasons: r.reasons as unknown as Prisma.InputJsonValue,
      slaDueAt: new Date(Date.now() + r.slaHours * 3_600_000), assignedTo, status: 'OPEN', updatedAt: new Date(),
    };
    const row = await this.prisma.caseTriage.upsert({ where: { source_sourceId: { source, sourceId } }, create: { source, sourceId, memberId, subjectUserId, ...data }, update: data });
    if (r.severity === 'CRITICAL') await this.alerts.send(`🚨 critical ${source.toLowerCase()} (${r.kind}) — first reply due within ${SLA_HOURS.CRITICAL} h`);
    return { row, result: r };
  }

  /** A new support request: classify; a simple question gets its answer, an urgent one an acknowledgement. */
  async onTicket(ticketId: string) {
    const t = await this.prisma.supportTicket.findUnique({ where: { id: ticketId }, include: { messages: { orderBy: { createdAt: 'asc' }, take: 1 }, user: { select: { locale: true } } } });
    if (!t) return;
    const { result } = await this.save('TICKET', t.id, t.userId, null, { source: 'TICKET', category: t.category, text: `${t.subject}\n${t.messages[0]?.body ?? ''}` });
    const lang = asLocale(t.user.locale);
    const body = result.autoAnswer ? ANSWERS[result.autoAnswer][lang] : result.severity === 'CRITICAL' ? ACK[lang] : null;
    if (body) {
      await this.prisma.ticketMessage.create({ data: { ticketId: t.id, authorType: 'SYSTEM', authorId: SYSTEM_AUTHOR, body } });
      if (result.autoAnswer) await this.prisma.supportTicket.updateMany({ where: { id: t.id, status: 'OPEN' }, data: { status: 'PENDING_USER' } });
      await this.notifications.push(t.userId, 'push.support_reply', { ticketId: t.id }).catch(() => undefined);
    }
  }

  /** The member wrote again after the ready answer: it didn't help — a person takes it. */
  async onTicketReply(ticketId: string) {
    const c = await this.prisma.caseTriage.findUnique({ where: { source_sourceId: { source: 'TICKET', sourceId: ticketId } } });
    if (!c || c.route !== 'AUTO') return;
    const t = await this.prisma.supportTicket.findUnique({ where: { id: ticketId }, include: { messages: { where: { authorType: 'USER' }, orderBy: { createdAt: 'desc' }, take: 1 } } });
    if (!t) return;
    await this.save('TICKET', ticketId, t.userId, null, { source: 'TICKET', category: t.category, text: `${t.subject}\n${t.messages[0]?.body ?? ''}`, afterAutoAnswer: true });
  }

  /** A person answered: the SLA is met. */
  async onStaffReply(source: CaseSource, sourceId: string) {
    await this.prisma.caseTriage.updateMany({ where: { source, sourceId, firstResponseAt: null }, data: { firstResponseAt: new Date(), updatedAt: new Date() } });
  }

  async onReport(reportId: string) {
    const r = await this.prisma.report.findUnique({ where: { id: reportId } });
    if (!r) return;
    const reporters = await this.prisma.report.findMany({ where: { reportedUserId: r.reportedUserId, createdAt: { gt: new Date(Date.now() - 7 * 86_400_000) } }, distinct: ['reporterId'], select: { reporterId: true } });
    await this.save('REPORT', r.id, r.reporterId, r.reportedUserId, { source: 'REPORT', category: r.reason, text: r.details ?? '', reporters: reporters.length });
  }

  /**
   * Every 10 minutes: triage anything that slipped through (e.g. created while
   * the API was restarting), close cases whose source is closed, assign
   * unassigned human cases, and escalate cases past their SLA.
   */
  async sweep() {
    const since = new Date(Date.now() - 7 * 86_400_000);
    const [tickets, reports] = await Promise.all([
      this.prisma.$queryRaw<{ id: string }[]>`SELECT t.id FROM support_tickets t WHERE t.created_at > ${since} AND NOT EXISTS (SELECT 1 FROM case_triage c WHERE c.source = 'TICKET' AND c.source_id = t.id) LIMIT 200`,
      this.prisma.$queryRaw<{ id: string }[]>`SELECT r.id FROM reports r WHERE r.created_at > ${since} AND NOT EXISTS (SELECT 1 FROM case_triage c WHERE c.source = 'REPORT' AND c.source_id = r.id) LIMIT 200`,
    ]);
    for (const { id } of tickets) await this.onTicket(id).catch((e) => this.log.warn(String(e)));
    for (const { id } of reports) await this.onReport(id).catch((e) => this.log.warn(String(e)));
    // close cases whose source was closed
    const closed = await this.prisma.$executeRaw`
      UPDATE case_triage c SET status = 'CLOSED', updated_at = now() WHERE c.status = 'OPEN' AND (
        (c.source = 'TICKET' AND EXISTS (SELECT 1 FROM support_tickets t WHERE t.id = c.source_id AND t.status IN ('RESOLVED', 'CLOSED'))) OR
        (c.source = 'REPORT' AND EXISTS (SELECT 1 FROM reports r WHERE r.id = c.source_id AND r.status IN ('ACTION_TAKEN', 'DISMISSED')))))`;
    // a moderator picked up a report (or resolved it): that is its first response
    await this.prisma.$executeRaw`
      UPDATE case_triage c SET first_response_at = COALESCE(r.resolved_at, now()), updated_at = now()
      FROM reports r WHERE c.source = 'REPORT' AND c.source_id = r.id AND c.first_response_at IS NULL AND (r.status <> 'OPEN' OR r.handled_by IS NOT NULL)`;
    // assign + escalate
    let escalated = 0;
    const open = await this.prisma.caseTriage.findMany({ where: { status: 'OPEN', route: 'HUMAN' }, take: 1000, orderBy: { slaDueAt: 'asc' } });
    for (const c of open) {
      if (!c.assignedTo) {
        const a = await this.assignee(c.source as CaseSource);
        if (a) await this.prisma.caseTriage.update({ where: { id: c.id }, data: { assignedTo: a } });
      }
      const up = escalate(c.severity as Severity, new Date(c.slaDueAt.getTime() - SLA_HOURS[c.severity as Severity] * 3_600_000), c.firstResponseAt);
      if (up) {
        await this.prisma.caseTriage.update({ where: { id: c.id }, data: { severity: up, slaDueAt: new Date(Date.now() + SLA_HOURS[up] * 3_600_000), escalations: { increment: 1 }, updatedAt: new Date() } });
        escalated++;
      }
    }
    if (escalated) await this.alerts.send(`⏱ ${escalated} complaint(s) passed their reply time without an answer and were raised one level`);
    return { triaged: tickets.length + reports.length + disputes.length, closed, escalated };
  }

  /** The team's queue: only what this admin can handle. */
  async list(perms: string[], f: { status?: string; severity?: string; mine?: string; adminId: string }) {
    const sources = (Object.entries(PERM) as [CaseSource, string][]).filter(([, p]) => perms.includes(p)).map(([s]) => s);
    const rows = await this.prisma.caseTriage.findMany({
      where: { source: { in: sources }, status: f.status ?? 'OPEN', ...(f.severity ? { severity: f.severity } : {}), ...(f.mine === 'true' ? { assignedTo: f.adminId } : {}) },
      orderBy: [{ slaDueAt: 'asc' }],
      take: 200,
      include: { assignee: { select: { id: true, name: true } }, member: { select: { id: true, profile: { select: { displayName: true } } } }, subjectUser: { select: { id: true, profile: { select: { displayName: true } } } } },
    });
    const rank: Record<string, number> = { CRITICAL: 0, HIGH: 1, MEDIUM: 2, LOW: 3 };
    return { sources, items: rows.sort((a, b) => rank[a.severity] - rank[b.severity] || a.slaDueAt.getTime() - b.slaDueAt.getTime()) };
  }

  async take(adminId: string, perms: string[], id: string) {
    const c = await this.prisma.caseTriage.findUnique({ where: { id } });
    if (!c || !perms.includes(PERM[c.source as CaseSource])) return { ok: false };
    await this.prisma.caseTriage.update({ where: { id }, data: { assignedTo: adminId, updatedAt: new Date() } });
    return { ok: true };
  }
}
