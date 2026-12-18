import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/locale_provider.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_errors.dart';
import '../../../shared/models/models.dart';
import '../../../shared/services/api_mappers.dart';
import '../../../shared/services/demo_backend.dart';

abstract interface class NotificationsRepository {
  Future<List<AppNotification>> list({DateTime? before});
  Future<void> markAllRead();
  Future<void> markRead(String id);
  Future<void> remove(String id);
}

/// The server stores i18n keys; titles and bodies are rendered on the device
/// in the user's language (so switching language re-renders old ones too).
class ApiNotificationsRepository implements NotificationsRepository {
  ApiNotificationsRepository(this._api, this._lang);
  final ApiClient _api;
  final String _lang;

  @override
  Future<List<AppNotification>> list({DateTime? before}) => guard(() async {
        final r = await _api.dio.get<List<dynamic>>('/notifications', queryParameters: {if (before != null) 'before': before.toUtc().toIso8601String()});
        return r.data!.map((x) {
          final j = Map<String, dynamic>.from(x as Map);
          final key = (j['titleKey'] as String).replaceAll(RegExp(r'\.title$'), '');
          final (title, body) = notificationText(_lang, key);
          return AppNotification(
            id: j['id'] as String,
            kind: ApiMappers.notificationKind(j['type'] as String),
            title: title,
            body: body,
            data: {...Map<String, dynamic>.from(j['data'] as Map? ?? const {}).map((k, v) => MapEntry(k, '$v')), '_type': j['type'] as String},
            createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
            read: j['readAt'] != null,
          );
        }).toList();
      });

  @override
  Future<void> markAllRead() => guard(() => _api.dio.post<void>('/notifications/read-all'));
  @override
  Future<void> markRead(String id) => guard(() => _api.dio.post<void>('/notifications/$id/read'));
  @override
  Future<void> remove(String id) => guard(() => _api.dio.delete<void>('/notifications/$id'));
}

class DemoNotificationsRepository implements NotificationsRepository {
  DemoNotificationsRepository(this._b);
  final DemoBackend _b;
  @override
  Future<List<AppNotification>> list({DateTime? before}) => _b.notifications();
  @override
  Future<void> markAllRead() => _b.markAllNotificationsRead();
  @override
  Future<void> markRead(String id) => _b.markNotificationRead(id);
  @override
  Future<void> remove(String id) => _b.removeNotification(id);
}

/// Server key (push.new_match …) → (title, body) in the user's language.
/// Generated from PUSH_TEXT in backend/src/modules/notifications (same 25 keys).
(String, String?) notificationText(String lang, String key) {
  const ar = <String, (String, String)>{
    'push.new_match': ('توافق جديد', 'أعجب كلٌّ منكما بالآخر — ابدأ المحادثة'),
    'push.new_like': ('إعجاب جديد', 'أعجب شخص بملفك'),
    'push.new_message': ('رسالة جديدة', 'لديك رسالة جديدة'),
    'push.new_photo': ('صورة جديدة', 'أرسل إليك صورة'),
    'push.new_voice': ('رسالة صوتية', 'وصلتك رسالة صوتية'),
    'push.verification_approved': ('تم اعتماد ملفك', 'ملفك ظاهر الآن لمن يناسبك'),
    'push.verification_rejected': ('نحتاج بعض التعديلات', 'راجع سبب الرفض وأعد الإرسال'),
    'push.new_compliment': ('رسالة إطراء', 'وصلك إطراء مع إعجاب — اطّلع عليه'),
    'push.rematch_request': ('طلب إعادة تطابق', 'يرغب شخص في إعادة التطابق معك'),
    'push.rematch_accepted': ('تمت إعادة التطابق', 'المحادثة مفتوحة من جديد'),
    'push.conversation_expiring': ('محادثة ستُحذف قريبًا', 'أرسل رسالة لتبقى المحادثة'),
    'push.subscription_billing_issue': ('مشكلة في تجديد الاشتراك', 'حدّث طريقة الدفع في المتجر لتستمر مزاياك'),
    'push.subscription_expired': ('انتهى اشتراكك', 'يمكنك التجديد في أي وقت من صفحة الخطط'),
  };
  const en = <String, (String, String)>{
    'push.new_match': ('It\'s a match', 'You both liked each other — say hello'),
    'push.new_like': ('New like', 'Someone liked your profile'),
    'push.new_message': ('New message', 'You have a new message'),
    'push.new_photo': ('New photo', 'You received a photo'),
    'push.new_voice': ('Voice message', 'You received a voice message'),
    'push.verification_approved': ('Profile approved', 'Your profile is now live'),
    'push.verification_rejected': ('Changes needed', 'See why and resubmit'),
    'push.new_compliment': ('A compliment for you', 'Someone liked you and left a compliment'),
    'push.rematch_request': ('Re-match request', 'Someone would like to match again'),
    'push.rematch_accepted': ('Matched again', 'Your chat is open again'),
    'push.conversation_expiring': ('A chat expires soon', 'Send a message to keep it'),
    'push.subscription_billing_issue': ('Subscription payment issue', 'Update your payment method in the store to keep your plan'),
    'push.subscription_expired': ('Your subscription ended', 'Renew any time from Plans'),
  };
  const fr = <String, (String, String)>{
    'push.new_match': ('C’est réciproque', 'Vous vous plaisez mutuellement — dites bonjour'),
    'push.new_like': ('Nouveau j’aime', 'Quelqu’un a aimé votre profil'),
    'push.new_message': ('Nouveau message', 'Vous avez un nouveau message'),
    'push.new_photo': ('Nouvelle photo', 'Vous avez reçu une photo'),
    'push.new_voice': ('Message vocal', 'Vous avez reçu un message vocal'),
    'push.verification_approved': ('Profil approuvé', 'Votre profil est maintenant en ligne'),
    'push.verification_rejected': ('Modifications nécessaires', 'Voyez pourquoi et renvoyez-le'),
    'push.new_compliment': ('Un compliment pour vous', 'Quelqu’un vous a aimé(e) et a laissé un compliment'),
    'push.rematch_request': ('Demande de reprise', 'Quelqu’un souhaite renouer l’affinité'),
    'push.rematch_accepted': ('Affinité rétablie', 'Votre conversation est de nouveau ouverte'),
    'push.conversation_expiring': ('Une conversation expire bientôt', 'Envoyez un message pour la garder'),
    'push.subscription_billing_issue': ('Problème de paiement de l’abonnement', 'Mettez à jour votre moyen de paiement dans la boutique pour garder votre offre'),
    'push.subscription_expired': ('Votre abonnement a pris fin', 'Renouvelez à tout moment depuis les Offres'),
  };
  const es = <String, (String, String)>{
    'push.new_match': ('¡Es un match!', 'Os habéis gustado mutuamente: saluda'),
    'push.new_like': ('Nuevo me gusta', 'A alguien le gustó tu perfil'),
    'push.new_message': ('Mensaje nuevo', 'Tienes un mensaje nuevo'),
    'push.new_photo': ('Foto nueva', 'Has recibido una foto'),
    'push.new_voice': ('Mensaje de voz', 'Has recibido un mensaje de voz'),
    'push.verification_approved': ('Perfil aprobado', 'Tu perfil ya está publicado'),
    'push.verification_rejected': ('Hacen falta cambios', 'Mira el motivo y vuelve a enviarlo'),
    'push.new_compliment': ('Un cumplido para ti', 'A alguien le gustaste y te dejó un cumplido'),
    'push.rematch_request': ('Solicitud de nuevo match', 'Alguien quiere volver a hacer match'),
    'push.rematch_accepted': ('Match de nuevo', 'Tu chat vuelve a estar abierto'),
    'push.conversation_expiring': ('Un chat caduca pronto', 'Envía un mensaje para conservarlo'),
    'push.subscription_billing_issue': ('Problema con el pago de la suscripción', 'Actualiza tu método de pago en la tienda para conservar tu plan'),
    'push.subscription_expired': ('Tu suscripción terminó', 'Renueva cuando quieras desde Planes'),
  };
  final t = (switch (lang) { 'ar' => ar, 'fr' => fr, 'es' => es, _ => en })[key] ?? en[key];
  return t == null ? (key, null) : (t.$1, t.$2);
}

final notificationsRepositoryProvider = Provider<NotificationsRepository>((ref) {
  if (!useApi) return DemoNotificationsRepository(ref.watch(demoBackendProvider));
  return ApiNotificationsRepository(ref.watch(apiClientProvider), ref.watch(localeProvider).languageCode);
});

final notificationsProvider = FutureProvider<List<AppNotification>>((ref) => ref.watch(notificationsRepositoryProvider).list());

final unreadNotificationsProvider = Provider<int>((ref) => ref.watch(notificationsProvider).valueOrNull?.where((n) => !n.read).length ?? 0);
