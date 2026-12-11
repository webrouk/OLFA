-- v0.51 — compatibility questions: core vs secondary, question packs released over
-- time, and rounds (a new set of never-asked questions after each result).

-- ═════════════ 1. Packs (released over time) and tiers ═════════════
CREATE TABLE compat_packs (
  id          smallint    PRIMARY KEY CHECK (id BETWEEN 1 AND 999),
  title       jsonb       NOT NULL CHECK (jsonb_typeof(title) = 'object' AND title ? 'ar' AND title ? 'en' AND title ? 'fr'),
  released_at timestamptz NOT NULL DEFAULT now(),
  created_at  timestamptz NOT NULL DEFAULT now()
);
INSERT INTO compat_packs (id, title, released_at) VALUES
  (1, '{"ar": "الأساسيات", "en": "The essentials", "fr": "L’essentiel"}', '2026-11-26'),
  (2, '{"ar": "الحياة اليومية والأسرة", "en": "Everyday life and family", "fr": "Vie quotidienne et famille"}', '2026-12-09'),
  (3, '{"ar": "المستقبل معًا", "en": "The future together", "fr": "L’avenir ensemble"}', '2026-12-23');

-- CORE: what a marriage rests on — counts for 70 % of the score; SECONDARY: everyday preferences.
ALTER TABLE compat_questions
  ADD COLUMN tier varchar(9) NOT NULL DEFAULT 'SECONDARY' CHECK (tier IN ('CORE', 'SECONDARY')),
  ADD COLUMN pack smallint NOT NULL DEFAULT 1 REFERENCES compat_packs(id);
UPDATE compat_questions SET tier = 'CORE'
 WHERE topic IN ('fin_contribution', 'fut_children', 'fut_work', 'fam_decisions', 'fam_inlaws', 'life_religion', 'mar_timeline');

-- a topic lives in one pack (and, as before, is one question or a men's + women's pair in one domain)
CREATE OR REPLACE FUNCTION olfa_compat_question_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM compat_questions q WHERE q.topic = NEW.topic AND q.id <> NEW.id
             AND (q.audience = 'ALL' OR NEW.audience = 'ALL' OR q.domain <> NEW.domain OR q.pack <> NEW.pack)) THEN
    RAISE EXCEPTION 'a topic is one question for everyone or a men''s and women''s pair in the same domain and pack' USING ERRCODE = 'P0073';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(NEW.options) o
             WHERE NOT (o ? 'key' AND o ? 'value' AND o ? 'label')
                OR jsonb_typeof(o->'value') <> 'number' OR (o->>'value')::numeric NOT BETWEEN 0 AND 10 OR (o->>'value')::numeric <> trunc((o->>'value')::numeric)
                OR NOT (o->'label' ? 'ar' AND o->'label' ? 'en' AND o->'label' ? 'fr'))
     OR (SELECT count(DISTINCT o->>'key') FROM jsonb_array_elements(NEW.options) o) <> jsonb_array_length(NEW.options) THEN
    RAISE EXCEPTION 'invalid answer options' USING ERRCODE = 'P0073';
  END IF;
  -- once answered, options, tier and pack are frozen (results stay comparable): add a new question instead
  IF TG_OP = 'UPDATE' AND (NEW.options IS DISTINCT FROM OLD.options OR NEW.pack <> OLD.pack OR NEW.topic <> OLD.topic)
     AND EXISTS (SELECT 1 FROM compat_answers a WHERE a.question_id = NEW.id) THEN
    RAISE EXCEPTION 'answered questions keep their options, topic and pack; deactivate it and add a new one' USING ERRCODE = 'P0073';
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;

-- ═════════════ 2. Rounds ═════════════
-- A conversation can go through several rounds; each round has its own fixed
-- question set (never a topic asked in an earlier round of the same chat),
-- its own answers and its own result. Earlier results are kept.
ALTER TABLE compat_answers DROP CONSTRAINT compat_answers_conversation_id_fkey;
ALTER TABLE compat_results DROP CONSTRAINT compat_results_conversation_id_fkey;

ALTER TABLE compat_sessions
  ADD COLUMN round smallint NOT NULL DEFAULT 1 CHECK (round BETWEEN 1 AND 100),
  ADD COLUMN pack smallint NOT NULL DEFAULT 1 REFERENCES compat_packs(id);
ALTER TABLE compat_sessions DROP CONSTRAINT compat_sessions_pkey, ADD PRIMARY KEY (conversation_id, round);
ALTER TABLE compat_sessions ALTER COLUMN round DROP DEFAULT, ALTER COLUMN pack DROP DEFAULT;

ALTER TABLE compat_answers ADD COLUMN round smallint NOT NULL DEFAULT 1;
ALTER TABLE compat_answers DROP CONSTRAINT compat_answers_pkey, ADD PRIMARY KEY (conversation_id, round, user_id, question_id),
  ADD CONSTRAINT compat_answers_session_fkey FOREIGN KEY (conversation_id, round) REFERENCES compat_sessions (conversation_id, round) ON DELETE CASCADE;
ALTER TABLE compat_answers ALTER COLUMN round DROP DEFAULT;

ALTER TABLE compat_results ADD COLUMN round smallint NOT NULL DEFAULT 1;
ALTER TABLE compat_results DROP CONSTRAINT compat_results_pkey, ADD PRIMARY KEY (conversation_id, round),
  ADD CONSTRAINT compat_results_session_fkey FOREIGN KEY (conversation_id, round) REFERENCES compat_sessions (conversation_id, round) ON DELETE CASCADE;
ALTER TABLE compat_results ALTER COLUMN round DROP DEFAULT;

-- The questions a member answers in one round (by their gender).
CREATE FUNCTION olfa_compat_round_questions(p_conversation uuid, p_round int, p_user uuid) RETURNS uuid[] LANGUAGE sql STABLE AS $$
  SELECT CASE p.gender WHEN 'MALE' THEN s.male_questions ELSE s.female_questions END
  FROM compat_sessions s JOIN user_profiles p ON p.user_id = p_user
  WHERE s.conversation_id = p_conversation AND s.round = p_round
$$;

-- Progress per member in one round, without revealing anybody's answers.
CREATE FUNCTION olfa_compat_round_progress(p_conversation uuid, p_round int)
RETURNS TABLE (user_id uuid, answered int, total int) LANGUAGE sql STABLE AS $$
  SELECT cm.user_id,
         (SELECT count(*)::int FROM compat_answers a WHERE a.conversation_id = p_conversation AND a.round = p_round AND a.user_id = cm.user_id
            AND a.question_id = ANY (olfa_compat_round_questions(p_conversation, p_round, cm.user_id))),
         cardinality(olfa_compat_round_questions(p_conversation, p_round, cm.user_id))
  FROM conversation_members cm WHERE cm.conversation_id = p_conversation
$$;

CREATE OR REPLACE FUNCTION olfa_compat_answer_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM conversation_members WHERE conversation_id = NEW.conversation_id AND user_id = NEW.user_id) THEN
    RAISE EXCEPTION 'not a member of this conversation' USING ERRCODE = 'P0074';
  END IF;
  IF EXISTS (SELECT 1 FROM compat_results WHERE conversation_id = NEW.conversation_id AND round = NEW.round) THEN
    RAISE EXCEPTION 'answers are final once the result is shown' USING ERRCODE = 'P0074';
  END IF;
  IF NOT (NEW.question_id = ANY (olfa_compat_round_questions(NEW.conversation_id, NEW.round, NEW.user_id))) THEN
    RAISE EXCEPTION 'this question is not in your set' USING ERRCODE = 'P0074';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM compat_questions q, jsonb_array_elements(q.options) o WHERE q.id = NEW.question_id AND o->>'key' = NEW.option_key) THEN
    RAISE EXCEPTION 'unknown answer' USING ERRCODE = 'P0074';
  END IF;
  NEW.answered_at := now();
  RETURN NEW;
END $$;

-- No result for a round before BOTH have answered all of that round's questions.
CREATE OR REPLACE FUNCTION olfa_compat_result_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (SELECT count(*) FROM olfa_compat_round_progress(NEW.conversation_id, NEW.round) WHERE answered = total AND total > 0) < 2 THEN
    RAISE EXCEPTION 'both people must finish before the result exists' USING ERRCODE = 'P0075';
  END IF;
  RETURN NEW;
END $$;

DROP FUNCTION olfa_compat_progress(uuid);
DROP FUNCTION olfa_compat_my_questions(uuid, uuid);

-- A new round: the next number, only after the previous round's result, and
-- never a topic already asked in this conversation.
CREATE FUNCTION olfa_compat_session_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE last int;
BEGIN
  SELECT max(round) INTO last FROM compat_sessions WHERE conversation_id = NEW.conversation_id;
  IF NEW.round <> COALESCE(last, 0) + 1 THEN
    RAISE EXCEPTION 'rounds go one after another' USING ERRCODE = 'P0076';
  END IF;
  IF last IS NOT NULL AND NOT EXISTS (SELECT 1 FROM compat_results WHERE conversation_id = NEW.conversation_id AND round = last) THEN
    RAISE EXCEPTION 'finish the current round first' USING ERRCODE = 'P0076';
  END IF;
  IF EXISTS (
    SELECT 1 FROM compat_questions n JOIN compat_questions o ON o.topic = n.topic
    WHERE n.id = ANY (NEW.male_questions || NEW.female_questions)
      AND o.id IN (SELECT unnest(s.male_questions || s.female_questions) FROM compat_sessions s WHERE s.conversation_id = NEW.conversation_id)) THEN
    RAISE EXCEPTION 'a question topic is never asked twice in the same conversation' USING ERRCODE = 'P0076';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER compat_sessions_guard BEFORE INSERT ON compat_sessions FOR EACH ROW EXECUTE FUNCTION olfa_compat_session_guard();

INSERT INTO system_settings (key, value, description) VALUES
  ('compat.roundGapDays', '7', 'Days after a compatibility result before the next round can start'),
  ('compat.minTopicsPerRound', '4', 'A pack is offered as a new round only with at least this many unasked topics')
ON CONFLICT (key) DO NOTHING;

-- ═════════════ 3. Packs 2 and 3 (pack 3 is released two weeks later) ═════════════
INSERT INTO compat_questions (topic, domain, audience, weight, scoring, tier, pack, prompt, options, sort_order) VALUES
  ('fin_debt', 'FINANCE', 'ALL', 4, 'SCALE', 'CORE', 2, '{"ar": "ما رأيك في القروض والديون؟", "en": "How do you feel about loans and debt?", "fr": "Que pensez-vous des prêts et des dettes ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "أتجنبها تمامًا", "en": "I avoid them completely", "fr": "Je les évite totalement"}}, {"key": "o1", "value": 1, "label": {"ar": "فقط للبيت", "en": "Only for a home", "fr": "Seulement pour un logement"}}, {"key": "o2", "value": 2, "label": {"ar": "عند الحاجة فقط", "en": "Only when really needed", "fr": "Seulement en cas de besoin"}}, {"key": "o3", "value": 3, "label": {"ar": "لا مانع منها", "en": "I’m fine with them", "fr": "Cela ne me dérange pas"}}]', 200),
  ('fin_parents_support', 'FINANCE', 'ALL', 5, 'SCALE', 'CORE', 2, '{"ar": "دعم الأهل ماليًا بعد الزواج؟", "en": "Supporting parents financially after marriage?", "fr": "Soutenir financièrement ses parents après le mariage ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "أولوية ثابتة", "en": "A fixed priority", "fr": "Une priorité fixe"}}, {"key": "o1", "value": 1, "label": {"ar": "بانتظام وباتفاقنا", "en": "Regularly, as we agree", "fr": "Régulièrement, d’un commun accord"}}, {"key": "o2", "value": 2, "label": {"ar": "عند الحاجة", "en": "When they need it", "fr": "Quand ils en ont besoin"}}, {"key": "o3", "value": 3, "label": {"ar": "نادرًا", "en": "Rarely", "fr": "Rarement"}}]', 210),
  ('fut_kids_timing', 'FUTURE', 'ALL', 5, 'SCALE', 'CORE', 2, '{"ar": "متى تتمنى أول طفل؟", "en": "When would you like a first child?", "fr": "Quand aimeriez-vous un premier enfant ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "في السنة الأولى", "en": "In the first year", "fr": "La première année"}}, {"key": "o1", "value": 1, "label": {"ar": "بعد سنة أو سنتين", "en": "After a year or two", "fr": "Après un ou deux ans"}}, {"key": "o2", "value": 2, "label": {"ar": "بعد ثلاث سنوات أو أكثر", "en": "After three years or more", "fr": "Après trois ans ou plus"}}, {"key": "o3", "value": 3, "label": {"ar": "لم أقرر بعد", "en": "Not decided yet", "fr": "Pas encore décidé"}}]', 220),
  ('fut_study', 'FUTURE', 'ALL', 2, 'SCALE', 'SECONDARY', 2, '{"ar": "مواصلة الدراسة بعد الزواج؟", "en": "Continuing studies after marriage?", "fr": "Poursuivre ses études après le mariage ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "أخطط لها", "en": "I plan to", "fr": "Je le prévois"}}, {"key": "o1", "value": 1, "label": {"ar": "ربما لاحقًا", "en": "Maybe later", "fr": "Peut-être plus tard"}}, {"key": "o2", "value": 2, "label": {"ar": "لا أخطط لها", "en": "Not planned", "fr": "Pas prévu"}}]', 230),
  ('fam_parenting', 'FAMILY_ROLES', 'ALL', 4, 'SCALE', 'CORE', 2, '{"ar": "أسلوبك المتوقع في تربية الأبناء؟", "en": "Your expected parenting style?", "fr": "Votre style d’éducation attendu ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "حازم بقواعد واضحة", "en": "Firm, clear rules", "fr": "Ferme, règles claires"}}, {"key": "o1", "value": 1, "label": {"ar": "متوازن", "en": "Balanced", "fr": "Équilibré"}}, {"key": "o2", "value": 2, "label": {"ar": "مرن ويعتمد على الحوار", "en": "Flexible, through dialogue", "fr": "Souple, par le dialogue"}}]', 240),
  ('fam_help', 'FAMILY_ROLES', 'ALL', 2, 'SCALE', 'SECONDARY', 2, '{"ar": "الاستعانة بمساعدة منزلية؟", "en": "Hiring help at home?", "fr": "Faire appel à une aide à domicile ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "ضرورية", "en": "Essential", "fr": "Indispensable"}}, {"key": "o1", "value": 1, "label": {"ar": "عند الحاجة", "en": "When needed", "fr": "Si nécessaire"}}, {"key": "o2", "value": 2, "label": {"ar": "أفضّل الاعتماد على أنفسنا", "en": "I prefer we do it ourselves", "fr": "Je préfère que nous nous débrouillions"}}]', 250),
  ('life_social', 'LIFESTYLE', 'ALL', 2, 'SCALE', 'SECONDARY', 2, '{"ar": "كم تحب التجمعات الاجتماعية؟", "en": "How much do you enjoy social gatherings?", "fr": "Aimez-vous les réunions sociales ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "كثيرًا، كل أسبوع", "en": "A lot, every week", "fr": "Beaucoup, chaque semaine"}}, {"key": "o1", "value": 1, "label": {"ar": "أحيانًا", "en": "Sometimes", "fr": "Parfois"}}, {"key": "o2", "value": 2, "label": {"ar": "أفضّل الهدوء", "en": "I prefer quiet", "fr": "Je préfère le calme"}}]', 260),
  ('life_screens', 'LIFESTYLE', 'ALL', 2, 'SCALE', 'SECONDARY', 2, '{"ar": "الجوال ووسائل التواصل في البيت؟", "en": "Phones and social media at home?", "fr": "Téléphones et réseaux sociaux à la maison ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "بلا قيود", "en": "No limits", "fr": "Sans limites"}}, {"key": "o1", "value": 1, "label": {"ar": "باعتدال", "en": "In moderation", "fr": "Avec modération"}}, {"key": "o2", "value": 2, "label": {"ar": "أوقات بلا شاشات", "en": "Screen-free times", "fr": "Des moments sans écran"}}]', 270),
  ('mar_privacy', 'MARRIAGE', 'ALL', 4, 'SCALE', 'CORE', 2, '{"ar": "مشاركة أمور الزوجين مع الأهل؟", "en": "Sharing a couple’s matters with family?", "fr": "Partager les affaires du couple avec la famille ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "تبقى بيننا دائمًا", "en": "Always stays between us", "fr": "Reste toujours entre nous"}}, {"key": "o1", "value": 1, "label": {"ar": "فقط عند الضرورة وبالاتفاق", "en": "Only if needed, agreed together", "fr": "Seulement si nécessaire, d’un commun accord"}}, {"key": "o2", "value": 2, "label": {"ar": "لا مانع من استشارة الأهل", "en": "Asking family is fine", "fr": "Consulter la famille ne pose pas de problème"}}]', 280),
  ('mar_time', 'MARRIAGE', 'ALL', 3, 'SCALE', 'SECONDARY', 2, '{"ar": "وقت خاص بالزوجين أسبوعيًا؟", "en": "Time just for the two of you each week?", "fr": "Du temps rien qu’à deux chaque semaine ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "ضروري ومخطط له", "en": "Essential and planned", "fr": "Indispensable et prévu"}}, {"key": "o1", "value": 1, "label": {"ar": "مهم بلا جدول", "en": "Important, no schedule", "fr": "Important, sans planning"}}, {"key": "o2", "value": 2, "label": {"ar": "يأتي وحده", "en": "It comes naturally", "fr": "Ça vient tout seul"}}]', 290),
  ('fin_big_purchase', 'FINANCE', 'ALL', 3, 'SCALE', 'SECONDARY', 3, '{"ar": "المشتريات الكبيرة؟", "en": "Big purchases?", "fr": "Les gros achats ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "نقرر معًا دائمًا", "en": "Always decided together", "fr": "Toujours décidés ensemble"}}, {"key": "o1", "value": 1, "label": {"ar": "أستشير ثم أقرر", "en": "I consult, then decide", "fr": "Je consulte, puis je décide"}}, {"key": "o2", "value": 2, "label": {"ar": "كلٌّ بماله", "en": "Each with their own money", "fr": "Chacun avec son argent"}}]', 300),
  ('fin_charity', 'FINANCE', 'ALL', 2, 'SCALE', 'SECONDARY', 3, '{"ar": "الصدقة والتبرع من دخل الأسرة؟", "en": "Giving to charity from the household income?", "fr": "Donner aux œuvres sur le revenu du foyer ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "نسبة ثابتة", "en": "A fixed share", "fr": "Une part fixe"}}, {"key": "o1", "value": 1, "label": {"ar": "حسب القدرة", "en": "As we can", "fr": "Selon nos moyens"}}, {"key": "o2", "value": 2, "label": {"ar": "قرار شخصي لكلٍّ منا", "en": "A personal choice for each", "fr": "Un choix personnel"}}]', 310),
  ('fut_ambition', 'FUTURE', 'ALL', 3, 'SCALE', 'SECONDARY', 3, '{"ar": "الطموح المهني مقابل وقت الأسرة؟", "en": "Career ambition vs family time?", "fr": "Ambition professionnelle ou temps en famille ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "الأسرة أولًا دائمًا", "en": "Family always first", "fr": "La famille toujours d’abord"}}, {"key": "o1", "value": 1, "label": {"ar": "توازن", "en": "A balance", "fr": "Un équilibre"}}, {"key": "o2", "value": 2, "label": {"ar": "مرحلة بناء المستقبل أولًا", "en": "Building the future first", "fr": "Construire l’avenir d’abord"}}]', 320),
  ('fut_settle', 'FUTURE', 'ALL', 2, 'SCALE', 'SECONDARY', 3, '{"ar": "أين تستقر على المدى البعيد؟", "en": "Where to settle in the long run?", "fr": "Où s’installer à long terme ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "قرب الأهل", "en": "Near family", "fr": "Près de la famille"}}, {"key": "o1", "value": 1, "label": {"ar": "حيث تكون الفرصة", "en": "Where the opportunity is", "fr": "Là où sont les opportunités"}}, {"key": "o2", "value": 2, "label": {"ar": "في بلد آخر", "en": "In another country", "fr": "Dans un autre pays"}}]', 330),
  ('fam_elders', 'FAMILY_ROLES', 'ALL', 5, 'SCALE', 'CORE', 3, '{"ar": "رعاية الوالدين عند الكِبَر؟", "en": "Caring for parents in old age?", "fr": "S’occuper des parents âgés ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "يعيشون معنا", "en": "They live with us", "fr": "Ils vivent avec nous"}}, {"key": "o1", "value": 1, "label": {"ar": "بالقرب منا", "en": "Close to us", "fr": "Près de chez nous"}}, {"key": "o2", "value": 2, "label": {"ar": "رعاية متابعة من بعيد", "en": "Care from a distance", "fr": "Soins à distance"}}]', 340),
  ('fam_schooling', 'FAMILY_ROLES', 'ALL', 3, 'SCALE', 'SECONDARY', 3, '{"ar": "تعليم الأبناء؟", "en": "Children’s schooling?", "fr": "La scolarité des enfants ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "مدارس حكومية", "en": "Public schools", "fr": "Écoles publiques"}}, {"key": "o1", "value": 1, "label": {"ar": "خاصة", "en": "Private", "fr": "Privées"}}, {"key": "o2", "value": 2, "label": {"ar": "دولية", "en": "International", "fr": "Internationales"}}]', 350),
  ('life_friends', 'LIFESTYLE', 'ALL', 4, 'SCALE', 'CORE', 3, '{"ar": "الصداقات مع الجنس الآخر بعد الزواج؟", "en": "Friendships with the opposite sex after marriage?", "fr": "Amitiés avec l’autre sexe après le mariage ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "لا أقبلها", "en": "Not acceptable to me", "fr": "Inacceptables pour moi"}}, {"key": "o1", "value": 1, "label": {"ar": "في حدود العمل والدراسة", "en": "Only at work or study", "fr": "Seulement au travail ou aux études"}}, {"key": "o2", "value": 2, "label": {"ar": "مقبولة بوضوح وثقة", "en": "Fine, openly and with trust", "fr": "Acceptables, en confiance"}}]', 360),
  ('life_health', 'LIFESTYLE', 'ALL', 2, 'SCALE', 'SECONDARY', 3, '{"ar": "الرياضة والأكل الصحي؟", "en": "Exercise and healthy eating?", "fr": "Sport et alimentation saine ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "أسلوب حياة يومي", "en": "A daily way of life", "fr": "Un mode de vie quotidien"}}, {"key": "o1", "value": 1, "label": {"ar": "أحاول", "en": "I try", "fr": "J’essaie"}}, {"key": "o2", "value": 2, "label": {"ar": "لا يشغلني كثيرًا", "en": "Not a big concern", "fr": "Pas une priorité"}}]', 370),
  ('mar_affection', 'MARRIAGE', 'ALL', 2, 'SCALE', 'SECONDARY', 3, '{"ar": "التعبير عن المحبة؟", "en": "Showing love?", "fr": "Exprimer son amour ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "بالكلام كل يوم", "en": "Words, every day", "fr": "Par des mots, chaque jour"}}, {"key": "o1", "value": 1, "label": {"ar": "بالأفعال أكثر", "en": "More through actions", "fr": "Surtout par des actes"}}, {"key": "o2", "value": 2, "label": {"ar": "بالهدايا والمناسبات", "en": "Gifts and occasions", "fr": "Cadeaux et occasions"}}]', 380),
  ('mar_help', 'MARRIAGE', 'ALL', 3, 'SCALE', 'SECONDARY', 3, '{"ar": "عند خلاف لا نستطيع حلّه؟", "en": "A disagreement we can’t solve?", "fr": "Un désaccord qu’on ne résout pas ?"}', '[{"key": "o0", "value": 0, "label": {"ar": "مستشار أسري مختص", "en": "A family counselor", "fr": "Un conseiller conjugal"}}, {"key": "o1", "value": 1, "label": {"ar": "حكيم من العائلة", "en": "A wise family member", "fr": "Un sage de la famille"}}, {"key": "o2", "value": 2, "label": {"ar": "نحله وحدنا مهما طال", "en": "We solve it alone, however long", "fr": "Nous le réglons seuls"}}]', 390);
