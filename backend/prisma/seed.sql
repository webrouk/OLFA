-- Reference data (idempotent). Not demo users: plans, entitlements, interests,
-- roles/permissions and system settings that the platform needs to run.

INSERT INTO subscription_plans (code, name_ar, name_en, sort_order) VALUES
  ('FREE', 'مجاني', 'Free', 0), ('PREMIUM', 'Premium', 'Premium', 1)
ON CONFLICT (code) DO NOTHING;

WITH v(code, key, value) AS (VALUES
  -- the plan ladder (src/domain/plan-tiers.ts)
  ('FREE','daily_likes','25'),
  ('FREE','daily_messages','3'),
  ('FREE','daily_undos','-1'),
  ('FREE','monthly_compliments','5'),
  ('FREE','visible_conversations','-1'),
  ('FREE','voice_notes_per_conversation','-1'),
  ('FREE','boost_interval_hours','48'),
  ('FREE','daily_exposure','60'),
  ('FREE','advanced_filters','false'),
  ('FREE','search_outside_country','false'),
  ('FREE','see_who_liked_you','false'),
  ('FREE','see_profile_viewers','false'),
  ('FREE','incognito','false'),
  ('FREE','priority_visibility','false'),
  ('PREMIUM','daily_likes','150'),
  ('PREMIUM','daily_messages','50'),
  ('PREMIUM','daily_undos','-1'),
  ('PREMIUM','monthly_compliments','30'),
  ('PREMIUM','visible_conversations','-1'),
  ('PREMIUM','voice_notes_per_conversation','-1'),
  ('PREMIUM','boost_interval_hours','24'),
  ('PREMIUM','daily_exposure','150'),
  ('PREMIUM','advanced_filters','true'),
  ('PREMIUM','search_outside_country','true'),
  ('PREMIUM','see_who_liked_you','true'),
  ('PREMIUM','see_profile_viewers','true'),
  ('PREMIUM','incognito','true'),
  ('PREMIUM','priority_visibility','true')
)
INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, v.key, v.value::jsonb FROM v JOIN subscription_plans p ON p.code = v.code::plan_code
ON CONFLICT (plan_id, feature_key) DO NOTHING;

INSERT INTO interests (key, name_ar, name_en, category, is_basic) VALUES
  ('reading','القراءة','Reading','culture',true), ('travel','السفر','Travel','lifestyle',true),
  ('cooking','الطبخ','Cooking','lifestyle',true), ('fitness','الرياضة','Fitness','health',true),
  ('nature','الطبيعة','Nature','lifestyle',true), ('volunteering','العمل التطوعي','Volunteering','community',false),
  ('technology','التقنية','Technology','work',false), ('languages','اللغات','Languages','culture',false),
  ('arts','الفنون','Arts','culture',false), ('photography','التصوير','Photography','culture',false),
  ('family','الأسرة','Family time','lifestyle',false), ('hiking','المشي','Hiking','health',false)
ON CONFLICT (key) DO NOTHING;

INSERT INTO system_settings (key, value, description) VALUES
  ('plans.freeWelcome', '{"days":14,"daily_likes":50,"daily_messages":5,"daily_undos":3,"monthly_compliments":8}', 'Welcome period for new Free accounts: days and the raised daily limits'),
  ('matching.weights', '{"version":1,"interests":30,"timeline":20,"location":15,"lifestyle":15,"education":10,"preferenceFit":10}', 'Compatibility weights (0–100 each)'),
  ('matching.passResurfaceDays', '30', 'Days before a passed profile may be shown again (0 = never)'),
  ('matching.shownCooldownHours', '24', 'Do not re-show a profile that was shown but not acted on within this window'),
  ('profile.minPhotos', '2', 'Minimum approved photos for discovery'),
  ('profile.minAge', '18', 'Minimum age'),
  ('profile.reReviewOnNameOrPhotoChange', 'true', 'Send the profile back to review on name/photo change'),
  ('otp.ttlSeconds', '180', 'OTP validity (3 minutes; at most 300)'),
  ('otp.resendCooldownSeconds', '45', 'Minimum gap between OTP requests for one phone'),
  ('otp.maxVerifyAttempts', '5', 'Wrong attempts before the challenge locks'),
  ('chat.continuationDailyLimit', '200', 'Max messages per user per conversation per day (anti-spam)'),
  ('chat.messagesConsumeCredit', '"start_only"', 'start_only = credits only start conversations; every_message = each message consumes'),
  ('chat.attachmentsEnabled', 'false', 'Allow attachments in chat'),
  ('matching.defaultSort', '"nearest"', 'nearest = closest first, then own country; best = highest compatibility first'),
  ('boost.expiryHours', '72', 'A boost credit expires this many hours after it is earned; unused credits add up until then'),
  ('boost.durationMinutes', '30', 'How long one boost keeps a profile at the top of Explore'),
  ('boost.maxPerPage', '3', 'At most this many boosted profiles lead one Explore page; the rest keep their normal place'),
  ('auth.biometricMaxIdleDays', '90', 'Face ID / fingerprint sign-in lapses after this many days without use; the SMS code is needed again'),
  ('chat.inboxRetentionDays', '15', 'Inactive conversations in Messages are deleted after N days'),
  ('chat.inboxWarnAfterDays', '10', 'Warn after N days of inactivity in Messages'),
  ('chat.archiveRetentionDays', '30', 'Archived conversations are deleted after N days'),
  ('chat.archiveWarnBeforeDays', '7', 'Warn N days before an archived conversation is deleted'),
  ('chat.unmatchedRetentionDays', '30', 'Unmatched conversations are deleted after N days without a re-match')
ON CONFLICT (key) DO NOTHING;

INSERT INTO roles (key, name) VALUES
  ('super_admin','Super admin'), ('admin','Admin'), ('moderator','Content moderator'),
  ('support','Support agent'), ('finance','Finance'), ('viewer','Read-only')
ON CONFLICT (key) DO NOTHING;

INSERT INTO permissions (key, description) VALUES
  ('users.read','View users'), ('users.manage','Suspend / restrict / reactivate users'),
  ('verification.review','Approve or reject profiles and photos'), ('reports.manage','Handle reports'),
  ('chat.moderate','View reported messages'), ('plans.manage','Edit plans and quotas'),
  ('payments.read','View payments'), ('payments.refund','Issue refunds'),
  ('settings.manage','Edit system settings and matching weights'), ('admins.manage','Manage admin accounts and roles'),
  ('support.manage','Handle tickets and FAQ'), ('notifications.send','Send broadcast notifications'), ('audit.read','Read audit logs'),
  ('integrity.manage','Ban accounts and lift bans')
ON CONFLICT (key) DO NOTHING;

INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r JOIN permissions p ON
  r.key = 'super_admin'
  OR (r.key = 'admin' AND p.key <> 'admins.manage')
  OR (r.key = 'moderator' AND p.key IN ('users.read','verification.review','reports.manage','chat.moderate','integrity.manage'))
  OR (r.key = 'support' AND p.key IN ('users.read','support.manage'))
  OR (r.key = 'finance' AND p.key IN ('users.read','payments.read','payments.refund','plans.manage'))
  OR (r.key = 'viewer' AND p.key IN ('users.read','payments.read','audit.read'))
ON CONFLICT DO NOTHING;

-- Native ads in Discovery: Free plan only (a trigger refuses true on paid plans).
INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, 'show_ads', (p.code = 'FREE')::text::jsonb FROM subscription_plans p
ON CONFLICT (plan_id, feature_key) DO NOTHING;

-- Voice notes per conversation (-1 = unlimited).
INSERT INTO feature_entitlements (plan_id, feature_key, value)
SELECT p.id, v.k, v.val::jsonb FROM subscription_plans p
JOIN (VALUES ('FREE','voice_notes_per_conversation','-1'), ('PREMIUM','voice_notes_per_conversation','-1')) v(code, k, val) ON v.code = p.code::text
ON CONFLICT (plan_id, feature_key) DO NOTHING;

-- Plan presentation (migration 20261128090000): French names, "most popular".
UPDATE subscription_plans SET name_fr = CASE code::text WHEN 'FREE' THEN 'Gratuit' ELSE name_en END WHERE name_fr IS NULL;
UPDATE subscription_plans SET highlight = true WHERE code = 'PREMIUM';

-- Store products (App Store subscription group "OLFA": Premium — 1 month, 3 months, 1 year;
-- Play: one subscription per duration). Product ids must match
-- App Store Connect / Play Console and mobile/lib/features/subscriptions/data/store_products.dart.
-- Reference prices in AED for the dashboard (each storefront's price is set in the store
-- consoles; recommended table per country: docs/PRICING.md).
INSERT INTO plan_products (plan_id, provider, product_id, duration_days, reference_price_minor, currency, base_country)
SELECT p.id, v.provider::payment_provider, v.product_id, v.days, v.minor, 'AED', 'AE'
FROM (VALUES ('APPLE','olfa.premium.monthly',30,5499), ('APPLE','olfa.premium.quarterly',90,12999), ('APPLE','olfa.premium.yearly',365,32999),
             ('GOOGLE','olfa_premium',30,5499), ('GOOGLE','olfa_premium_quarterly',90,12999), ('GOOGLE','olfa_premium_yearly',365,32999)) v(provider, product_id, days, minor)
JOIN subscription_plans p ON p.code = 'PREMIUM'
ON CONFLICT (provider, product_id) DO NOTHING;

-- ───────────── Help: frequently asked questions (ar / en / fr, then es below) — only when none exist yet ─────────────
INSERT INTO faq_entries (category, sort_order, question, answer)
SELECT v.category::ticket_category, v.sort_order, v.q::jsonb, v.a::jsonb FROM (VALUES
 ('ACCOUNT', 1,
  '{"ar":"لماذا أحتاج إلى التحقق من رقم هاتفي؟","en":"Why do I need to verify my phone number?","fr":"Pourquoi dois-je vérifier mon numéro de téléphone ?"}',
  '{"ar":"التحقق برمز يُرسل إلى هاتفك يضمن أن كل حساب يعود لشخص حقيقي ويحمي المجتمع من الحسابات الوهمية. لا نعرض رقمك لأي مستخدم.","en":"A code sent to your phone makes sure every account belongs to a real person and keeps fake accounts out. Your number is never shown to other members.","fr":"Un code envoyé sur votre téléphone garantit que chaque compte appartient à une personne réelle. Votre numéro n’est jamais montré aux autres membres."}'),
 ('ACCOUNT', 2,
  '{"ar":"ما الفرق بين تجميد الحساب وحذفه؟","en":"What is the difference between freezing and deleting my account?","fr":"Quelle différence entre geler et supprimer mon compte ?"}',
  '{"ar":"التجميد يخفي ملفك مؤقتاً ويمكنك إعادة تفعيله في أي وقت. الحذف يزيل حسابك وبياناتك نهائياً بعد مهلة الاسترجاع الموضحة في الإعدادات.","en":"Freezing hides your profile for now and you can reactivate any time. Deleting removes your account and data for good after the recovery period shown in Settings.","fr":"Le gel masque votre profil temporairement ; vous pouvez le réactiver à tout moment. La suppression efface définitivement votre compte après le délai indiqué dans les Réglages."}'),
 ('ACCOUNT', 3,
  '{"ar":"لماذا يظهر لي أن حسابي مغلق؟","en":"Why does it say my account is closed?","fr":"Pourquoi mon compte apparaît-il comme fermé ?"}',
  '{"ar":"تُغلق الحسابات التي تخالف سياسة المجتمع إما لمدة محددة (وتُفتح تلقائياً عند انتهائها) أو نهائياً. يظهر لك السبب والمدة على شاشة الحساب المغلق، ويمكنك التواصل مع الدعم.","en":"Accounts that break the community policy are closed either for a set period (they reopen by themselves when it ends) or permanently. The closed-account screen shows the reason and the period, and you can contact support.","fr":"Les comptes qui enfreignent la charte sont fermés pour une durée déterminée (réouverture automatique ensuite) ou définitivement. L’écran indique le motif et la durée ; vous pouvez contacter le support."}'),
 ('VERIFICATION', 1,
  '{"ar":"كيف تحمي ميتيديا صوري الشخصية؟","en":"How does Meetedia protect my photos?","fr":"Comment Meetedia protège-t-elle mes photos ?"}',
  '{"ar":"تُراجع الصور قبل ظهورها، ويمنع التطبيق لقطات الشاشة وتسجيلها على أندرويد، ويخفي المحتوى عند التسجيل أو في قائمة التطبيقات على iOS. لا يمكن لأي تطبيق منع تصوير الشاشة بكاميرا أخرى، لذا شارك ما ترتاح له فقط.","en":"Photos are reviewed before they appear. On Android the app blocks screenshots and screen recording; on iOS it hides content while the screen is recorded and in the app switcher. No app can stop someone photographing the screen with another camera, so share only what you are comfortable with.","fr":"Les photos sont vérifiées avant publication. Sur Android, l’app bloque captures et enregistrements d’écran ; sur iOS, elle masque le contenu pendant un enregistrement et dans le sélecteur d’apps. Aucune app ne peut empêcher de photographier l’écran avec un autre appareil : ne partagez que ce qui vous convient."}'),
 ('VERIFICATION', 2,
  '{"ar":"لماذا يُطلب مني سيلفي عند التسجيل؟","en":"Why do I need to take a selfie when I sign up?","fr":"Pourquoi dois-je prendre un selfie à l’inscription ?"}',
  '{"ar":"بعد رفع صورك نطلب سيلفي مباشرة مع إشارة يد عشوائية ليتأكد فريق التحقق أن الصور لك وأنك شخص حقيقي. السيلفي خاصة ولا تظهر في ملفك، وتُحذف بعد القرار. يمكنك طلب أن تراجعها موظفة.","en":"After your photos we ask for a live selfie with a random hand gesture, so the verification team can confirm the photos are you and that you are a real person. The selfie is private, never shown on your profile, and deleted after the decision. You can ask that a woman from the team reviews it.","fr":"Après vos photos, nous demandons un selfie en direct avec un geste aléatoire, afin que l’équipe confirme que les photos sont bien vous et que vous êtes une vraie personne. Le selfie est privé, n’apparaît jamais sur votre profil et est supprimé après la décision. Vous pouvez demander qu’une femme de l’équipe le vérifie."}'),
 ('ACCOUNT', 4,
  '{"ar":"من يرى مكاني على الخريطة؟","en":"Who can see where I am on the Map?","fr":"Qui peut voir où je suis sur la carte ?"}',
  '{"ar":"أنت تختار من الخريطة أو من «الخصوصية»: مخفي (لا تظهر على الخريطة ولا في «بالقرب» ولا تظهر مسافتك)، أو ضمن الأقرب فقط (يظهر بُعدك التقريبي دون نقطة على الخريطة)، أو على الخريطة (نقطة في منطقة تقريبية بحجم كيلومترين تقريبًا، وليست مكانك الحقيقي أبدًا). لا يظهر موقعك الدقيق لأحد.","en":"You choose, on the Map or in Privacy: Hidden (not on the map, not in Nearby, no distance on your profile), Nearby only (your approximate distance shows, never a point on the map), or On the map (a point in an approximate area of about 2 km — never your real spot). Nobody ever sees your exact location.","fr":"Vous choisissez, sur la carte ou dans Confidentialité : Masqué (ni sur la carte, ni dans « À proximité », sans distance sur votre profil), À proximité seulement (votre distance approximative s’affiche, jamais un point sur la carte) ou Sur la carte (un point dans une zone approximative d’environ 2 km — jamais votre position réelle). Personne ne voit jamais votre position exacte."}'),
 ('ACCOUNT', 5,
  '{"ar": "من سأرى في «استكشف»؟", "en": "Who will I see in Explore?", "fr": "Qui vais-je voir dans Explorer ?"}',
  '{"ar": "تختار من تودّ التعرّف عليه: إناث أو ذكور أو الاثنان. إن اخترت الإناث فنحو 3 من كل 4 ملفات تراها لإناث والباقي لذكور، وإن اخترت الذكور فالعكس، وإن اخترت الاثنين يظهر لك الجنسان بترتيب عشوائي. غيّر اختيارك متى شئت من «تفضيلات الشريك».", "en": "You choose who you would like to meet: women, men or both. With women, about 3 in 4 profiles you see are women and the rest men; with men, the other way round; with both, women and men are mixed at random. Change it any time in Partner preferences.", "fr": "Vous choisissez qui vous aimeriez rencontrer : des femmes, des hommes ou les deux. Avec « femmes », environ 3 profils sur 4 sont des femmes et les autres des hommes ; avec « hommes », l’inverse ; avec « les deux », femmes et hommes sont mélangés au hasard. Modifiable à tout moment dans les préférences."}'),
 ('PAYMENT', 2,
  '{"ar":"كيف أستعيد اشتراكي على جهاز جديد؟","en":"How do I restore my subscription on a new phone?","fr":"Comment restaurer mon abonnement sur un nouveau téléphone ?"}',
  '{"ar":"سجّل الدخول بنفس رقم الهاتف ثم افتح «الاشتراكات» واضغط «استعادة المشتريات». يُدار الاشتراك وإلغاؤه من متجر التطبيقات.","en":"Sign in with the same phone number, open Subscriptions and tap “Restore purchases”. Billing and cancellation are managed by the app store.","fr":"Connectez-vous avec le même numéro, ouvrez Abonnements et touchez « Restaurer les achats ». La facturation et la résiliation se gèrent dans le store."}'),
 ('TECHNICAL', 1,
  '{"ar":"لا تصلني الإشعارات، ماذا أفعل؟","en":"I am not getting notifications — what can I do?","fr":"Je ne reçois pas les notifications, que faire ?"}',
  '{"ar":"تأكد من السماح بإشعارات ميتيديا في إعدادات الهاتف ومن تفعيلها في «الإشعارات» داخل التطبيق، ثم أعد فتح التطبيق.","en":"Make sure Meetedia notifications are allowed in your phone settings and switched on under Notifications in the app, then reopen the app.","fr":"Vérifiez que les notifications d’Meetedia sont autorisées dans les réglages du téléphone et activées dans l’app, puis rouvrez l’app."}'),
 ('OTHER', 1,
  '{"ar":"كيف أتواصل مع الدعم؟","en":"How do I contact support?","fr":"Comment contacter le support ?"}',
  '{"ar":"من «المساعدة والدعم» اضغط «طلب جديد»، اكتب رسالتك وأرفق صورة أو ملف PDF إن لزم. تصلك ردود الفريق في نفس الصفحة وبإشعار.","en":"In Help & Support tap “New request”, write your message and attach an image or a PDF if needed. Replies arrive on the same page and as a notification.","fr":"Dans Aide et support, touchez « Nouvelle demande », écrivez votre message et joignez une image ou un PDF si besoin. Les réponses arrivent sur la même page et par notification."}')
) AS v(category, sort_order, q, a)
WHERE NOT EXISTS (SELECT 1 FROM faq_entries);
-- Spanish (v0.61; same as migration 20261211150000_spanish)
UPDATE faq_entries f SET question = f.question || jsonb_build_object('es', v.q), answer = f.answer || jsonb_build_object('es', v.a)
FROM (VALUES
  ('Why do I need to verify my phone number?', '¿Por qué tengo que verificar mi número de teléfono?', 'Un código enviado a tu teléfono garantiza que cada cuenta pertenece a una persona real y mantiene fuera las cuentas falsas. Tu número nunca se muestra a otros miembros.'),
  ('What is the difference between freezing and deleting my account?', '¿Qué diferencia hay entre congelar y eliminar mi cuenta?', 'Congelarla oculta tu perfil por ahora y puedes reactivarla cuando quieras. Eliminarla borra tu cuenta y tus datos definitivamente tras el periodo de recuperación indicado en Ajustes.'),
  ('Why does it say my account is closed?', '¿Por qué dice que mi cuenta está cerrada?', 'Las cuentas que incumplen la política de la comunidad se cierran durante un periodo determinado (se reabren solas al terminar) o de forma definitiva. La pantalla de cuenta cerrada muestra el motivo y el periodo, y puedes contactar con soporte.'),
  ('How does Meetedia protect my photos?', '¿Cómo protege Meetedia mis fotos?', 'Las fotos se revisan antes de aparecer. En Android la app bloquea las capturas y la grabación de pantalla; en iOS oculta el contenido mientras se graba la pantalla y en el selector de apps. Ninguna app puede impedir que alguien fotografíe la pantalla con otra cámara, así que comparte solo lo que te resulte cómodo.'),
  ('Why do I need to take a selfie when I sign up?', '¿Por qué tengo que hacerme un selfie al registrarme?', 'Después de tus fotos te pedimos un selfie en directo con un gesto de la mano al azar, para que el equipo de verificación confirme que las fotos son tuyas y que eres una persona real. El selfie es privado, nunca se muestra en tu perfil y se elimina tras la decisión. Puedes pedir que lo revise una mujer del equipo.'),
  ('Who can see where I am on the Map?', '¿Quién puede ver dónde estoy en el mapa?', 'Tú eliges, en el mapa o en Privacidad: Oculto (ni en el mapa ni en Cerca, sin distancia en tu perfil), Solo cerca (se muestra tu distancia aproximada, nunca un punto en el mapa) o En el mapa (un punto en una zona aproximada de unos 2 km, nunca tu lugar real). Nadie ve nunca tu ubicación exacta.'),
  ('Who will I see in Explore?', '¿A quién veré en Explorar?', 'Tú eliges a quién te gustaría conocer: mujeres, hombres o ambos. Con mujeres, unos 3 de cada 4 perfiles que veas serán de mujeres y el resto de hombres; con hombres, al revés; con ambos, mujeres y hombres se mezclan al azar. Puedes cambiarlo cuando quieras en Preferencias de pareja.'),
  ('How do I restore my subscription on a new phone?', '¿Cómo restauro mi suscripción en un teléfono nuevo?', 'Inicia sesión con el mismo número de teléfono, abre Suscripciones y toca «Restaurar compras». La facturación y la cancelación las gestiona la tienda de apps.'),
  ('I am not getting notifications — what can I do?', 'No me llegan las notificaciones, ¿qué hago?', 'Asegúrate de que las notificaciones de Meetedia estén permitidas en los ajustes del teléfono y activadas en Notificaciones dentro de la app; después vuelve a abrir la app.'),
  ('How do I contact support?', '¿Cómo contacto con soporte?', 'En Ayuda y soporte toca «Nueva solicitud», escribe tu mensaje y adjunta una imagen o un PDF si hace falta. Las respuestas llegan a la misma página y como notificación.')
) AS v(en, q, a)
WHERE f.question->>'en' = v.en AND NOT (f.question ? 'es');
