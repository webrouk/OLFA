// Texts of the public website (meetedia.com), in Arabic, English, French and Spanish.
// Rules kept here on purpose: no store badges or "download now" until the app
// is actually published, no invented numbers or testimonials. Contact addresses are the product's own
// role mailboxes on meetedia.com (see docs/DOMAIN.md).

export const LANGS = ['ar', 'en', 'fr', 'es'];

export const site = {
  ar: {
    dir: 'rtl',
    name: 'ميتيديا',
    metaTitle: 'ميتيديا — للتعارف الجاد بنيّة الزواج',
    metaDesc: 'ميتيديا مجتمع للبالغين الباحثين عن علاقة جادة بنيّة الزواج: حسابات موثّقة بصورة سيلفي، خصوصية أولاً، وخريطة للقريبين منك تختار فيها طريقة ظهورك.',
    nav: { how: 'كيف تعمل', safety: 'الأمان', map: 'الخريطة', faq: 'أسئلة', legal: 'السياسات' },
    hero: {
      kicker: 'تعارف جاد · بنيّة الزواج',
      title: 'تعارفٌ يبدأ بالاحترام،\nوينتهي بميتيديا.',
      body: 'تطبيق للبالغين الباحثين عن شريك حياة. كل حساب يمرّ بمراجعة وتحقّق بصورة سيلفي قبل ظهوره، والتواصل بإيقاع هادئ يحترم القيم والخصوصية.',
      status: 'التطبيق قيد الإعداد للإطلاق على iOS وAndroid — لم يُنشر في المتاجر بعد.',
    },
    pillars: [
      ['نيّة واضحة', 'زواج أو علاقة جادة أو صداقة — تختار من تودّ التعرّف عليه: إناث أو ذكور أو الاثنان. لا تصفّح بلا هدف ولا علاقات عابرة.'],
      ['حسابات موثّقة', 'تحقّق بصورة سيلفي حيّة بإيماءة عشوائية بعد رفع الصور، ثم مراجعة من فريقنا.'],
      ['خصوصيتك أولاً', 'خيار إخفاء صورك حتى التوافق، وحماية من لقطات الشاشة، وحذف حسابك متاح من داخل التطبيق.'],
    ],
    how: {
      title: 'كيف تعمل ميتيديا',
      steps: [
        ['أنشئ ملفك', 'رقم هاتفك، ثم صورك ونبذة صادقة عنك وعمّا تبحث عنه.'],
        ['تحقّق بصورة سيلفي', 'صورة حيّة بإيماءة نطلبها منك؛ تُراجع وفق ثمانية معايير مكتوبة، وتُحذف بعد 30 يومًا من القرار.'],
        ['أجب عن استبيان التوافق', 'أسئلة عن القيم ونمط الحياة والتوقعات من الزواج، تُستخدم لاقتراح الأنسب لك.'],
        ['تواصل باحترام', 'محادثة بعد الإعجاب المتبادل، مع خيار إخفاء صورك حتى التوافق.'],
      ],
    },
    safety: {
      title: 'الأمان ليس ميزة إضافية',
      items: [
        ['مراجعة بشرية', 'كل ملف وصورة يُراجعان قبل الظهور، ومراجِعة أنثى عند الطلب لصورة السيلفي.'],
        ['بلاغ وحظر بضغطة', 'يمكنك الإبلاغ عن أي حساب أو رسالة، وفريقنا يتابع البلاغات بأولوية.'],
        ['حماية المحادثات', 'منع لقطات الشاشة على Android وإخفاء المحتوى عند التسجيل على iOS — مع العلم أن أي نظام لا يمنع تصوير الشاشة بكاميرا أخرى.'],
        ['قواعد واضحة', 'حظر مؤقت أو دائم لمن يخالف الشروط، مع حق التظلّم.'],
      ],
    },
    map: {
      title: 'من بالقرب منك — كما يختارون هم',
      body: 'صفحة خريطة بحجم الشاشة تعرض الأعضاء القريبين منك الذين اختاروا الظهور. كل عضو يقرّر بضغطة: مخفي، أو ضمن الأقرب فقط بمسافة تقريبية، أو على الخريطة في منطقة تقريبية بحجم كيلومترين تقريبًا — وليس مكانه الحقيقي أبدًا.',
    },
    faq: {
      title: 'أسئلة شائعة',
      items: [
        ['هل التطبيق متاح الآن؟', 'ليس بعد. نعمل على إطلاقه في App Store وGoogle Play، وسنعلن هنا عند توفّره.'],
        ['لمن ميتيديا؟', 'للبالغين (18 عامًا فأكثر) من الجنسين، الباحثين بجدية عن الزواج أو علاقة أو صداقة. تختار من تودّ التعرّف عليه (إناث أو ذكور أو الاثنان) فيعرض لك التطبيق غالبًا هذا الجنس.'],
        ['هل التحقق بالسيلفي يعني التحقق من الهوية؟', 'لا. التحقق يؤكد أن صاحب الحساب شخص حقيقي يطابق صوره، ولا يُغني عن الحذر والتحقق الشخصي قبل أي ارتباط.'],
        ['كيف أحذف حسابي؟', 'من الإعدادات داخل التطبيق ← الحساب ← حذف الحساب. وإن لم يعد التطبيق لديك فاتبع الخطوات في صفحة «حذف الحساب». تفاصيل ما يُحذف ومتى في سياسة الخصوصية.'],
      ],
    },
    footer: { rights: 'جميع الحقوق محفوظة.', terms: 'شروط الاستخدام', privacy: 'سياسة الخصوصية',  community: 'إرشادات المجتمع', child: 'سلامة الأطفال', del: 'حذف الحساب', lang: 'اللغة' },
    back: 'العودة للرئيسية',
    skip: 'انتقل إلى المحتوى',
    mainNav: 'أقسام الصفحة',
  },
  en: {
    dir: 'ltr',
    name: 'Meetedia',
    metaTitle: 'Meetedia — Serious dating with marriage in mind',
    metaDesc: 'Meetedia is a community for adults looking for a serious relationship with marriage in mind: selfie-verified profiles, privacy first, and a map of people near you where you choose how you appear.',
    nav: { how: 'How it works', safety: 'Safety', map: 'The Map', faq: 'FAQ', legal: 'Policies' },
    hero: {
      kicker: 'Serious dating · Marriage in mind',
      title: 'Meeting that begins with respect,\nand grows into belonging.',
      body: 'An app for adults looking for a life partner. Every profile is reviewed and selfie-verified before it appears, and conversations move at a calm pace that respects values and privacy.',
      status: 'The app is being prepared for launch on iOS and Android — it is not in the stores yet.',
    },
    pillars: [
      ['Clear intentions', 'Marriage, a serious relationship or friendship — you choose who you’d like to meet: women, men or both. No endless swiping, no casual flings.'],
      ['Verified profiles', 'A live selfie with a random gesture after your photos, then a review by our team.'],
      ['Privacy first', 'You can blur your photos until a match, screenshots are blocked, and you can delete your account inside the app.'],
    ],
    how: {
      title: 'How Meetedia works',
      steps: [
        ['Create your profile', 'Your phone number, then your photos and an honest bio about you and what you are looking for.'],
        ['Verify with a selfie', 'A live photo with a gesture we ask for, reviewed against eight written criteria and deleted 30 days after the decision.'],
        ['Answer the compatibility questions', 'Values, lifestyle and expectations of marriage — used to suggest the people who suit you best.'],
        ['Connect respectfully', 'Chat after a mutual like, with the option to blur your photos until a match.'],
      ],
    },
    safety: {
      title: 'Safety is not an add-on',
      items: [
        ['Human review', 'Every profile and photo is reviewed before it appears, by a female reviewer on request for the selfie.'],
        ['Report and block in one tap', 'Report any profile or message; our team handles reports with priority.'],
        ['Protected conversations', 'Screenshots are blocked on Android and content is hidden during screen recording on iOS — no system can stop someone photographing a screen with another camera.'],
        ['Clear rules', 'Temporary or permanent bans for breaking the Terms, with the right to appeal.'],
      ],
    },
    map: {
      title: 'People near you — the way they choose',
      body: 'A full-screen map of members near you who chose to appear. Everyone decides in one tap: hidden, nearby only with an approximate distance, or on the map in an approximate area of about 2 km — never their real location.',
    },
    faq: {
      title: 'Questions',
      items: [
        ['Is the app available now?', 'Not yet. We are working on releasing it on the App Store and Google Play and will announce it here when it is available.'],
        ['Who is Meetedia for?', 'Adults (18+) of any gender who are serious about marriage, a relationship or friendship. You choose who you’d like to meet — women, men or both — and the app shows you mostly that.'],
        ['Is the selfie check an ID check?', 'No. It confirms the account belongs to a real person who matches their photos; it does not replace your own care and checks before any commitment.'],
        ['How do I delete my account?', 'In the app: Settings → Account → Delete account. No longer have the app? Follow the steps on the Delete account page. What is deleted and when is described in the Privacy Policy.'],
      ],
    },
    footer: { rights: 'All rights reserved.', terms: 'Terms of Use', privacy: 'Privacy Policy',  community: 'Community Guidelines', child: 'Child Safety', del: 'Delete account', lang: 'Language' },
    back: 'Back to home',
    skip: 'Skip to content',
    mainNav: 'On this page',
  },
  fr: {
    dir: 'ltr',
    name: 'Meetedia',
    metaTitle: 'Meetedia — Des rencontres sérieuses en vue du mariage',
    metaDesc: 'Meetedia est une communauté d’adultes qui cherchent une relation sérieuse en vue du mariage : profils vérifiés par selfie, confidentialité d’abord et une carte des personnes proches où vous choisissez comment apparaître.',
    nav: { how: 'Fonctionnement', safety: 'Sécurité', map: 'La carte', faq: 'FAQ', legal: 'Politiques' },
    hero: {
      kicker: 'Rencontres sérieuses · En vue du mariage',
      title: 'Une rencontre qui commence par le respect,\net grandit en complicité.',
      body: 'Une application pour les adultes qui cherchent un partenaire de vie. Chaque profil est examiné et vérifié par selfie avant d’apparaître, et les échanges avancent à un rythme serein, respectueux des valeurs et de la vie privée.',
      status: 'L’application est en préparation pour iOS et Android — elle n’est pas encore dans les stores.',
    },
    pillars: [
      ['Des intentions claires', 'Mariage, relation sérieuse ou amitié — vous choisissez qui rencontrer : des femmes, des hommes ou les deux. Pas de swipe sans fin, pas d’aventures.'],
      ['Des profils vérifiés', 'Un selfie en direct avec un geste aléatoire après vos photos, puis un examen par notre équipe.'],
      ['La confidentialité d’abord', 'Vous pouvez flouter vos photos jusqu’à un intérêt mutuel, les captures d’écran sont bloquées et vous pouvez supprimer votre compte dans l’application.'],
    ],
    how: {
      title: 'Comment fonctionne Meetedia',
      steps: [
        ['Créez votre profil', 'Votre numéro de téléphone, puis vos photos et une présentation sincère de vous et de ce que vous cherchez.'],
        ['Vérifiez-vous par selfie', 'Une photo en direct avec un geste demandé, examinée selon huit critères écrits et supprimée 30 jours après la décision.'],
        ['Répondez au questionnaire', 'Valeurs, mode de vie et attentes du mariage — pour vous proposer les personnes qui vous correspondent.'],
        ['Échangez avec respect', 'Discussion après un intérêt mutuel, avec l’option de flouter vos photos jusqu’à un intérêt mutuel.'],
      ],
    },
    safety: {
      title: 'La sécurité n’est pas une option',
      items: [
        ['Examen humain', 'Chaque profil et chaque photo sont examinés avant d’apparaître, par une examinatrice sur demande pour le selfie.'],
        ['Signaler et bloquer en un geste', 'Signalez un profil ou un message ; notre équipe traite les signalements en priorité.'],
        ['Conversations protégées', 'Captures bloquées sur Android et contenu masqué pendant l’enregistrement d’écran sur iOS — aucun système n’empêche de photographier un écran avec un autre appareil.'],
        ['Des règles claires', 'Suspension temporaire ou définitive en cas de manquement aux conditions, avec droit de recours.'],
      ],
    },
    map: {
      title: 'Les personnes proches — comme elles le choisissent',
      body: 'Une carte plein écran des membres proches de vous qui ont choisi d’y apparaître. Chacun décide d’un geste : masqué, à proximité seulement avec une distance approximative, ou sur la carte dans une zone approximative d’environ 2 km — jamais sa position réelle.',
    },
    faq: {
      title: 'Questions fréquentes',
      items: [
        ['L’application est-elle disponible ?', 'Pas encore. Nous préparons sa sortie sur l’App Store et Google Play et l’annoncerons ici.'],
        ['À qui s’adresse Meetedia ?', 'Aux adultes (18 ans et plus) de tout genre, sérieux dans leur recherche : mariage, relation ou amitié. Vous choisissez qui rencontrer — des femmes, des hommes ou les deux — et l’application vous montre surtout ce choix.'],
        ['Le selfie est-il une vérification d’identité ?', 'Non. Il confirme que le compte appartient à une personne réelle qui correspond à ses photos ; il ne remplace pas votre prudence avant tout engagement.'],
        ['Comment supprimer mon compte ?', 'Dans l’application : Réglages → Compte → Supprimer le compte. Vous n’avez plus l’application ? Suivez les étapes de la page Supprimer le compte. Ce qui est supprimé et quand est décrit dans la Politique de confidentialité.'],
      ],
    },
    footer: { rights: 'Tous droits réservés.', terms: 'Conditions d’utilisation', privacy: 'Politique de confidentialité',  community: 'Règles de la communauté', child: 'Sécurité des enfants', del: 'Supprimer le compte', lang: 'Langue' },
    back: 'Retour à l’accueil',
    skip: 'Aller au contenu',
    mainNav: 'Sur cette page',
  },  es: {
    dir: 'ltr',
    name: 'Meetedia',
    metaTitle: 'Meetedia — Conocer gente en serio, con respeto',
    metaDesc: 'Meetedia es una comunidad de adultos que quieren conocer gente en serio —para casarse, una relación o una amistad—: perfiles verificados con selfie, la privacidad primero y un mapa de personas cercanas en el que eliges cómo apareces.',
    nav: { how: 'Cómo funciona', safety: 'Seguridad', map: 'El mapa', faq: 'Preguntas', legal: 'Políticas' },
    hero: {
      kicker: 'Conocer gente en serio · Con respeto',
      title: 'Conocerse empieza con respeto\ny crece hasta sentirse en casa.',
      body: 'Una app para adultos que buscan pareja, una relación seria o una amistad. Cada perfil se revisa y se verifica con un selfie antes de aparecer, y las conversaciones avanzan con calma, respetando los valores y la privacidad.',
      status: 'La app se está preparando para su lanzamiento en iOS y Android; todavía no está en las tiendas.',
    },
    pillars: [
      ['Intenciones claras', 'Matrimonio, una relación seria o una amistad: tú eliges a quién te gustaría conocer, mujeres, hombres o ambos. Sin deslizar sin fin ni aventuras pasajeras.'],
      ['Perfiles verificados', 'Un selfie en directo con un gesto al azar tras subir tus fotos y, después, la revisión de nuestro equipo.'],
      ['La privacidad primero', 'Puedes difuminar tus fotos hasta el match, las capturas de pantalla están bloqueadas y puedes eliminar tu cuenta desde la propia app.'],
    ],
    how: {
      title: 'Cómo funciona Meetedia',
      steps: [
        ['Crea tu perfil', 'Tu número de teléfono y, después, tus fotos y una descripción sincera de ti y de lo que buscas.'],
        ['Verifícate con un selfie', 'Una foto en directo con un gesto que te pedimos, revisada según ocho criterios escritos y eliminada 30 días después de la decisión.'],
        ['Responde a las preguntas de afinidad', 'Valores, estilo de vida y expectativas: sirven para sugerirte a las personas que mejor encajan contigo.'],
        ['Conecta con respeto', 'Chatea tras un me gusta mutuo, con la opción de difuminar tus fotos hasta el match.'],
      ],
    },
    safety: {
      title: 'La seguridad no es un añadido',
      items: [
        ['Revisión humana', 'Cada perfil y cada foto se revisan antes de aparecer; si lo pides, el selfie lo revisa una mujer del equipo.'],
        ['Denunciar y bloquear con un toque', 'Denuncia cualquier perfil o mensaje; nuestro equipo atiende las denuncias con prioridad.'],
        ['Conversaciones protegidas', 'Las capturas están bloqueadas en Android y el contenido se oculta durante la grabación de pantalla en iOS; ningún sistema puede impedir que alguien fotografíe la pantalla con otra cámara.'],
        ['Normas claras', 'Expulsiones temporales o definitivas por incumplir las Condiciones, con derecho a recurrir.'],
      ],
    },
    map: {
      title: 'Gente cerca de ti, como ella decida',
      body: 'Un mapa a pantalla completa de los miembros cercanos que decidieron aparecer. Cada uno decide con un toque: oculto, solo cerca con una distancia aproximada, o en el mapa en una zona aproximada de unos 2 km, nunca su ubicación real.',
    },
    faq: {
      title: 'Preguntas',
      items: [
        ['¿La app ya está disponible?', 'Todavía no. Estamos trabajando para publicarla en App Store y Google Play y lo anunciaremos aquí cuando esté disponible.'],
        ['¿Para quién es Meetedia?', 'Para adultos (18+) de cualquier género que buscan en serio casarse, una relación o una amistad. Tú eliges a quién te gustaría conocer —mujeres, hombres o ambos— y la app te muestra sobre todo eso.'],
        ['¿El selfie es una comprobación de identidad?', 'No. Confirma que la cuenta pertenece a una persona real que coincide con sus fotos; no sustituye tu propia prudencia y tus comprobaciones antes de cualquier compromiso.'],
        ['¿Cómo elimino mi cuenta?', 'En la app: Ajustes → Cuenta → Eliminar cuenta. ¿Ya no tienes la app? Sigue los pasos de la página Eliminar cuenta. Qué se elimina y cuándo se explica en la Política de privacidad.'],
      ],
    },
    footer: { rights: 'Todos los derechos reservados.', terms: 'Condiciones de uso', privacy: 'Política de privacidad', community: 'Normas de la comunidad', child: 'Protección infantil', del: 'Eliminar cuenta', lang: 'Idioma' },
    back: 'Volver al inicio',
    skip: 'Ir al contenido',
    mainNav: 'En esta página',
  },
};

/** legal.json keys per page and language */
export const LEGAL = {
  terms: { ar: 'terms_ar', en: 'terms_en', fr: 'terms_fr', es: 'terms_es' },
  privacy: { ar: 'privacy_ar', en: 'privacy_en', fr: 'privacy_fr', es: 'privacy_es' },
  community: { ar: 'community_ar', en: 'community_en', fr: 'community_fr', es: 'community_es' },
  'child-safety': { ar: 'child_safety_ar', en: 'child_safety_en', fr: 'child_safety_fr', es: 'child_safety_es' },
  'delete-account': { ar: 'delete_account_ar', en: 'delete_account_en', fr: 'delete_account_fr', es: 'delete_account_es' },
};
