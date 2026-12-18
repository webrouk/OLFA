-- Members only ever see and interact with the opposite gender: a man sees only
-- women and a woman only men. Discovery already filters by gender and likes are
-- checked in the app server; this makes it a database rule too, so no like (and
-- so no match or conversation) can ever join two members of the same gender.
CREATE FUNCTION olfa_like_opposite_gender() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE a gender; b gender;
BEGIN
  SELECT gender INTO a FROM user_profiles WHERE user_id = NEW.from_user_id;
  SELECT gender INTO b FROM user_profiles WHERE user_id = NEW.to_user_id;
  IF a IS NOT NULL AND b IS NOT NULL AND a = b THEN
    RAISE EXCEPTION 'likes are only between a man and a woman' USING ERRCODE = 'P0079';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER likes_opposite_gender BEFORE INSERT ON likes FOR EACH ROW EXECUTE FUNCTION olfa_like_opposite_gender();
CREATE TRIGGER passes_opposite_gender BEFORE INSERT ON passes FOR EACH ROW EXECUTE FUNCTION olfa_like_opposite_gender();
