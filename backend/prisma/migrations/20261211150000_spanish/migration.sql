-- v0.61 — Spanish, the fourth language.
-- The app, push notifications, sign-in texts, help and policies now come in Spanish
-- too. Members whose phone is in Spanish (or who choose it) get it everywhere; any
-- text not yet written in Spanish falls back to English, as for other languages.
-- The admin dashboard stays in Arabic, English and French (it is for the team).

ALTER TYPE app_locale ADD VALUE IF NOT EXISTS 'es';

-- Help: the Spanish of the built-in questions (entries written later by the team
-- without Spanish are shown in English to Spanish-speaking members).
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

-- Compatibility questions: Spanish text (prompt and each option, by position) and pack titles.
UPDATE compat_questions q
   SET prompt = q.prompt || jsonb_build_object('es', v.p),
       options = (SELECT jsonb_agg(jsonb_set(o, '{label,es}', to_jsonb(v.o->>(ord::int - 1))) ORDER BY ord)
                    FROM jsonb_array_elements(q.options) WITH ORDINALITY AS t(o, ord))
  FROM (VALUES
  ('fin_budget', 'ALL', '¿Cómo debería gestionarse el dinero del hogar?', '["Todo en común", "Mayormente en común", "A partes iguales", "Mayormente separado", "Todo separado"]'::jsonb),
  ('fin_contribution', 'MALE', '¿Esperas que tu esposa contribuya a los gastos del hogar?', '["No, es mi responsabilidad", "Solo si ella quiere", "Con una pequeña parte", "A partes iguales"]'::jsonb),
  ('fin_contribution', 'FEMALE', '¿Piensas contribuir a los gastos del hogar?', '["No, espero que mi marido los cubra", "Solo si yo lo decido", "Con una pequeña parte", "A partes iguales"]'::jsonb),
  ('fin_saving', 'ALL', 'Ahorrar o gastar: ¿dónde te sitúas?', '["Ahorro la mayor parte de los ingresos", "Ahorro una parte fija", "Ahorro lo que sobra", "Disfruto del presente"]'::jsonb),
  ('fut_children', 'ALL', '¿Cuándo te gustaría tener hijos?', '["Poco después de casarnos", "En dos años", "Dentro de tres años o más", "Aún no lo sé"]'::jsonb),
  ('fut_home', 'ALL', '¿Dónde te gustaría vivir?', '["Cerca de mi familia", "Me adapto", "En cualquier lugar, incluso en el extranjero"]'::jsonb),
  ('fut_work', 'MALE', '¿Te gustaría que tu esposa trabajara después de casaros?', '["Prefiero que no", "A tiempo parcial o desde casa", "Es decisión suya", "Sí, a tiempo completo"]'::jsonb),
  ('fut_work', 'FEMALE', '¿Quieres seguir trabajando después de casarte?', '["No", "A tiempo parcial o desde casa", "No lo he decidido", "Sí, a tiempo completo"]'::jsonb),
  ('fam_chores', 'ALL', '¿Cómo deberían repartirse las tareas de casa?', '["Sobre todo la esposa", "La esposa, con ayuda del marido", "A partes iguales"]'::jsonb),
  ('fam_inlaws', 'ALL', 'Convivencia con la familia del marido', '["En la misma casa", "Cerca de ellos", "Una casa independiente"]'::jsonb),
  ('fam_decisions', 'ALL', 'Las grandes decisiones familiares', '["Decide el marido tras consultar", "Decidimos juntos, a partes iguales"]'::jsonb),
  ('life_weekend', 'ALL', '¿Cómo te gusta pasar los fines de semana?', '["En casa", "Un poco de todo", "Fuera, con familia o amigos"]'::jsonb),
  ('life_travel', 'ALL', 'Viajar', '["Casi nunca", "Una vez al año", "Varias veces al año"]'::jsonb),
  ('life_religion', 'ALL', 'La práctica religiosa en el día a día', '["Esencial", "Importante", "Un asunto personal"]'::jsonb),
  ('mar_wedding', 'ALL', 'Tamaño de la boda', '["Pequeña, solo la familia", "Mediana", "Grande"]'::jsonb),
  ('mar_timeline', 'ALL', 'Si sale bien, ¿cuándo te gustaría casarte?', '["En seis meses", "En un año", "En uno o dos años"]'::jsonb),
  ('mar_conflict', 'ALL', 'Cuando no estáis de acuerdo, ¿cómo prefieres resolverlo?', '["Hablarlo enseguida", "Calmarnos primero y luego hablar", "Pedir ayuda a la familia"]'::jsonb),
  ('fin_debt', 'ALL', '¿Qué opinas de los préstamos y las deudas?', '["Los evito por completo", "Solo para una vivienda", "Solo cuando hace mucha falta", "No me importan"]'::jsonb),
  ('fin_parents_support', 'ALL', '¿Ayudar económicamente a los padres después de casarse?', '["Una prioridad fija", "Con regularidad, según acordemos", "Cuando lo necesiten", "Pocas veces"]'::jsonb),
  ('fut_kids_timing', 'ALL', '¿Cuándo te gustaría tener el primer hijo?', '["El primer año", "Al cabo de uno o dos años", "Dentro de tres años o más", "Aún no está decidido"]'::jsonb),
  ('fut_study', 'ALL', '¿Seguir estudiando después de casarse?', '["Lo tengo previsto", "Quizá más adelante", "No lo tengo previsto"]'::jsonb),
  ('fam_parenting', 'ALL', '¿Qué estilo de crianza esperas?', '["Firme, con normas claras", "Equilibrado", "Flexible, con diálogo"]'::jsonb),
  ('fam_help', 'ALL', '¿Contratar ayuda en casa?', '["Imprescindible", "Cuando haga falta", "Prefiero que lo hagamos nosotros"]'::jsonb),
  ('life_social', 'ALL', '¿Cuánto disfrutas de las reuniones sociales?', '["Mucho, cada semana", "A veces", "Prefiero la tranquilidad"]'::jsonb),
  ('life_screens', 'ALL', '¿Móviles y redes sociales en casa?', '["Sin límites", "Con moderación", "Momentos sin pantallas"]'::jsonb),
  ('mar_privacy', 'ALL', '¿Compartir con la familia los asuntos de pareja?', '["Siempre queda entre nosotros", "Solo si hace falta, de común acuerdo", "Consultar a la familia está bien"]'::jsonb),
  ('mar_time', 'ALL', '¿Tiempo solo para los dos cada semana?', '["Imprescindible y planificado", "Importante, sin horario", "Surge de forma natural"]'::jsonb),
  ('fin_big_purchase', 'ALL', '¿Las compras grandes?', '["Siempre las decidimos juntos", "Consulto y luego decido", "Cada uno con su dinero"]'::jsonb),
  ('fin_charity', 'ALL', '¿Donar a la caridad parte de los ingresos del hogar?', '["Una parte fija", "Según podamos", "Una decisión personal de cada uno"]'::jsonb),
  ('fut_ambition', 'ALL', '¿Ambición profesional o tiempo en familia?', '["La familia siempre primero", "Un equilibrio", "Primero construir el futuro"]'::jsonb),
  ('fut_settle', 'ALL', '¿Dónde establecerse a largo plazo?', '["Cerca de la familia", "Donde haya oportunidades", "En otro país"]'::jsonb),
  ('fam_elders', 'ALL', '¿Cuidar de los padres en la vejez?', '["Viven con nosotros", "Cerca de nosotros", "Cuidarlos a distancia"]'::jsonb),
  ('fam_schooling', 'ALL', '¿La escolarización de los hijos?', '["Colegios públicos", "Privados", "Internacionales"]'::jsonb),
  ('life_friends', 'ALL', '¿Amistades con el otro sexo después de casarse?', '["No me parece aceptable", "Solo en el trabajo o los estudios", "Bien, con transparencia y confianza"]'::jsonb),
  ('life_health', 'ALL', '¿Ejercicio y alimentación sana?', '["Un estilo de vida diario", "Lo intento", "No me preocupa mucho"]'::jsonb),
  ('mar_affection', 'ALL', '¿Demostrar el cariño?', '["Con palabras, cada día", "Más con hechos", "Con regalos y en ocasiones especiales"]'::jsonb),
  ('mar_help', 'ALL', '¿Un desacuerdo que no logramos resolver?', '["Un orientador familiar", "Un familiar sensato", "Lo resolvemos solos, cueste lo que cueste"]'::jsonb)
) AS v(topic, audience, p, o)
 WHERE q.topic = v.topic AND q.audience::text = v.audience AND NOT (q.prompt ? 'es')
   AND jsonb_array_length(q.options) = jsonb_array_length(v.o);
UPDATE compat_packs SET title = title || jsonb_build_object('es', v.t)
  FROM (VALUES (1, 'Lo esencial'), (2, 'Vida diaria y familia'), (3, 'El futuro juntos')) AS v(pack, t)
 WHERE compat_packs.id = v.pack AND NOT (title ? 'es');
