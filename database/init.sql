-- Job Application Readiness Platform: MVP schema (PostgreSQL 15+)
-- Rules: every private row carries user_id; composite foreign keys stop one
-- user's data linking to another's; deleting a users row removes everything.

BEGIN;

CREATE TYPE experience_type    AS ENUM ('WORK','PROJECT','EDUCATION','CERTIFICATION','ACHIEVEMENT');
CREATE TYPE evidence_source    AS ENUM ('RESUME','MANUAL','CLARIFICATION');
CREATE TYPE skill_status       AS ENUM ('VERIFIED','CONFIRMED_MISSING');
CREATE TYPE requirement_level  AS ENUM ('MUST_HAVE','NICE_TO_HAVE');
CREATE TYPE match_status       AS ENUM ('MATCHED','PARTIAL','UNCLEAR','NOT_FOUND','CONFIRMED_MISSING');
CREATE TYPE application_status AS ENUM ('SAVED','APPLIED','INTERVIEWING','OFFER','REJECTED');
CREATE TYPE review_status      AS ENUM ('PENDING','APPROVED','REJECTED');
CREATE TYPE severity           AS ENUM ('WARNING','BLOCKER');

-- ---------- Accounts and consent ----------
CREATE TABLE users (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email             text NOT NULL,
  password_hash     text,                      -- NULL for Google-only users
  google_sub        text UNIQUE,
  email_verified_at timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  CHECK (password_hash IS NOT NULL OR google_sub IS NOT NULL)
);
CREATE UNIQUE INDEX users_email_uq ON users (lower(email));

CREATE TABLE sessions (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  token_hash  text NOT NULL UNIQUE,
  expires_at  timestamptz NOT NULL,
  revoked_at  timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sessions_user_idx    ON sessions (user_id);
CREATE INDEX sessions_expires_idx ON sessions (expires_at);

CREATE TABLE auth_tokens (                     -- email verify / password reset
  token_hash  text PRIMARY KEY,
  user_id     uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  purpose     text NOT NULL CHECK (purpose IN ('VERIFY_EMAIL','RESET_PASSWORD')),
  expires_at  timestamptz NOT NULL,
  used_at     timestamptz
);
CREATE INDEX auth_tokens_user_idx ON auth_tokens (user_id);

CREATE TABLE consent_records (                 -- one row per purpose and grant
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  purpose        text NOT NULL CHECK (purpose IN ('RESUME_PARSING','AI_ANALYSIS')),
  notice_version text NOT NULL,
  granted_at     timestamptz NOT NULL DEFAULT now(),
  withdrawn_at   timestamptz
);
CREATE UNIQUE INDEX consent_active_uq ON consent_records (user_id, purpose)
  WHERE withdrawn_at IS NULL;

-- ---------- Master profile ----------
CREATE TABLE career_profiles (
  user_id    uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
  full_name  text,
  email      text,                             -- as printed on the resume
  phone      text,
  location   text,
  links      jsonb NOT NULL DEFAULT '[]',
  summary    text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE resume_uploads (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  file_name      text NOT NULL,
  file_sha256    text NOT NULL,
  extracted_text text,                         -- the file itself is not kept
  parse_status   text NOT NULL DEFAULT 'PENDING'
                 CHECK (parse_status IN ('PENDING','PARSED','FAILED')),
  error_message  text,
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX resume_uploads_user_idx ON resume_uploads (user_id, created_at DESC);

CREATE TABLE experience_items (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  type         experience_type NOT NULL,
  title        text NOT NULL,
  organization text,
  degree       text,
  start_date   date,
  end_date     date,                           -- NULL = ongoing
  sort_order   int NOT NULL DEFAULT 0,
  UNIQUE (id, user_id),
  CHECK (end_date IS NULL OR start_date IS NULL OR end_date >= start_date)
);
CREATE INDEX experience_user_idx ON experience_items (user_id, type, sort_order);

CREATE TABLE job_applications (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  company_name   text NOT NULL,
  job_title      text NOT NULL,
  raw_jd_text    text NOT NULL CHECK (length(raw_jd_text) <= 30000),
  company_notes  text,
  status         application_status NOT NULL DEFAULT 'SAVED',
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, user_id)
);
CREATE INDEX job_user_status_idx ON job_applications (user_id, status, created_at DESC);

-- One row per citable fact (a bullet, a skill proof, a clarification answer).
CREATE TABLE evidence (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  experience_id uuid,
  source        evidence_source NOT NULL,
  content       text NOT NULL CHECK (btrim(content) <> ''),
  verified_at   timestamptz,                   -- only verified rows go to the AI
  superseded_at timestamptz,                   -- edit = new row, old one retired
  in_master_profile boolean NOT NULL DEFAULT true,  -- false = this job only
  created_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, user_id),
  FOREIGN KEY (experience_id, user_id) REFERENCES experience_items (id, user_id)
);
CREATE INDEX evidence_active_idx ON evidence (user_id, experience_id)
  WHERE superseded_at IS NULL;
CREATE INDEX evidence_experience_idx ON evidence (experience_id);

CREATE TABLE skills (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  name            text NOT NULL,
  normalized_name text NOT NULL,
  category        text,
  status          skill_status NOT NULL,
  UNIQUE (id, user_id),
  UNIQUE (user_id, normalized_name)
);

CREATE TABLE skill_evidence (
  skill_id    uuid NOT NULL,
  evidence_id uuid NOT NULL,
  user_id     uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  PRIMARY KEY (skill_id, evidence_id),
  FOREIGN KEY (skill_id, user_id)    REFERENCES skills (id, user_id) ON DELETE CASCADE,
  FOREIGN KEY (evidence_id, user_id) REFERENCES evidence (id, user_id) ON DELETE CASCADE
);
CREATE INDEX skill_evidence_evidence_idx ON skill_evidence (evidence_id);

-- ---------- Job analysis ----------
CREATE TABLE job_requirements (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id            uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  job_id             uuid NOT NULL,
  text               text NOT NULL,
  level              requirement_level NOT NULL,
  is_eligibility     boolean NOT NULL DEFAULT false,
  sort_order         int NOT NULL DEFAULT 0,
  UNIQUE (id, user_id),
  UNIQUE (id, job_id),
  FOREIGN KEY (job_id, user_id) REFERENCES job_applications (id, user_id) ON DELETE CASCADE
);
CREATE INDEX requirement_job_idx ON job_requirements (job_id, sort_order);

CREATE TABLE clarifications (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  requirement_id uuid NOT NULL,
  has_experience boolean NOT NULL,
  evidence_id    uuid,                         -- proof, only when "yes"
  created_at     timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (requirement_id, user_id) REFERENCES job_requirements (id, user_id) ON DELETE CASCADE,
  FOREIGN KEY (evidence_id, user_id)    REFERENCES evidence (id, user_id),
  CHECK (has_experience = (evidence_id IS NOT NULL))
);
CREATE INDEX clarification_req_idx ON clarifications (requirement_id, created_at DESC);
CREATE INDEX clarification_evidence_idx ON clarifications (evidence_id);

CREATE TABLE readiness_reports (               -- versioned: re-score after answers
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id           uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  job_id            uuid NOT NULL,
  version           int  NOT NULL CHECK (version > 0),
  score             numeric(5,2) NOT NULL CHECK (score BETWEEN 0 AND 100),
  scoring_version   text NOT NULL,
  created_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, user_id),
  UNIQUE (id, job_id),
  UNIQUE (job_id, version),
  FOREIGN KEY (job_id, user_id) REFERENCES job_applications (id, user_id) ON DELETE CASCADE
);

CREATE TABLE requirement_assessments (
  report_id      uuid NOT NULL,
  requirement_id uuid NOT NULL,
  job_id         uuid NOT NULL,
  user_id        uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  status         match_status NOT NULL,
  evidence_id    uuid,
  quote          text,
  explanation    text,
  PRIMARY KEY (report_id, requirement_id),
  FOREIGN KEY (report_id, user_id) REFERENCES readiness_reports (id, user_id) ON DELETE CASCADE,
  FOREIGN KEY (report_id, job_id)  REFERENCES readiness_reports (id, job_id) ON DELETE CASCADE,
  FOREIGN KEY (requirement_id, job_id) REFERENCES job_requirements (id, job_id) ON DELETE CASCADE,
  FOREIGN KEY (evidence_id, user_id) REFERENCES evidence (id, user_id),
  CHECK (status NOT IN ('MATCHED','PARTIAL')
         OR (evidence_id IS NOT NULL AND btrim(coalesce(quote,'')) <> ''))
);
CREATE INDEX assessment_requirement_idx ON requirement_assessments (requirement_id);
CREATE INDEX assessment_evidence_idx    ON requirement_assessments (evidence_id);

-- ---------- Tailored resume ----------
CREATE TABLE tailored_resumes (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  job_id     uuid NOT NULL,
  version    int  NOT NULL CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, user_id),
  UNIQUE (job_id, version),
  FOREIGN KEY (job_id, user_id) REFERENCES job_applications (id, user_id) ON DELETE CASCADE
);

CREATE TABLE tailored_bullets (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  resume_id     uuid NOT NULL,
  experience_id uuid,
  position      int  NOT NULL,
  text          text NOT NULL,
  review        review_status NOT NULL DEFAULT 'PENDING',
  reviewed_at   timestamptz,
  UNIQUE (id, user_id),
  UNIQUE (resume_id, position),
  FOREIGN KEY (resume_id, user_id)     REFERENCES tailored_resumes (id, user_id) ON DELETE CASCADE,
  FOREIGN KEY (experience_id, user_id) REFERENCES experience_items (id, user_id)
);
CREATE INDEX bullet_experience_idx ON tailored_bullets (experience_id);

CREATE TABLE bullet_sources (
  bullet_id   uuid NOT NULL,
  evidence_id uuid NOT NULL,
  user_id     uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  PRIMARY KEY (bullet_id, evidence_id),
  FOREIGN KEY (bullet_id, user_id)   REFERENCES tailored_bullets (id, user_id) ON DELETE CASCADE,
  FOREIGN KEY (evidence_id, user_id) REFERENCES evidence (id, user_id)
);
CREATE INDEX bullet_sources_evidence_idx ON bullet_sources (evidence_id);

CREATE TABLE validation_warnings (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  bullet_id   uuid NOT NULL,
  rule        text NOT NULL,                   -- NEW_NUMBER, NEW_SKILL, ...
  severity    severity NOT NULL,
  detail      text NOT NULL,
  resolved_at timestamptz,
  FOREIGN KEY (bullet_id, user_id) REFERENCES tailored_bullets (id, user_id) ON DELETE CASCADE
);
CREATE INDEX warnings_open_idx ON validation_warnings (bullet_id) WHERE resolved_at IS NULL;

CREATE TABLE prep_questions (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  job_id         uuid NOT NULL,
  requirement_id uuid,
  question       text NOT NULL,
  guidance       text,
  sort_order     int NOT NULL DEFAULT 0,
  FOREIGN KEY (job_id, user_id) REFERENCES job_applications (id, user_id) ON DELETE CASCADE,
  FOREIGN KEY (requirement_id, job_id) REFERENCES job_requirements (id, job_id) ON DELETE CASCADE
);
CREATE INDEX prep_job_idx ON prep_questions (job_id, sort_order);

CREATE TABLE ai_calls (                        -- cost control; never store prompts
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id       uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  job_id        uuid,
  purpose       text NOT NULL,
  model         text NOT NULL,
  input_tokens  int NOT NULL CHECK (input_tokens >= 0),
  output_tokens int NOT NULL CHECK (output_tokens >= 0),
  cost_usd      numeric(10,6) NOT NULL CHECK (cost_usd >= 0),
  succeeded     boolean NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (job_id, user_id) REFERENCES job_applications (id, user_id) ON DELETE CASCADE
);
CREATE INDEX ai_calls_user_idx ON ai_calls (user_id, created_at);
CREATE INDEX ai_calls_job_idx  ON ai_calls (job_id);

-- ---------- Guard triggers ----------
CREATE FUNCTION check_quote() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.quote IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM evidence e
       WHERE e.id = NEW.evidence_id AND e.verified_at IS NOT NULL
         AND position(NEW.quote IN e.content) > 0) THEN
    RAISE EXCEPTION 'quote not found in verified evidence';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER assessment_quote_check BEFORE INSERT OR UPDATE ON requirement_assessments
  FOR EACH ROW EXECUTE FUNCTION check_quote();

CREATE FUNCTION lock_evidence_text() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.content IS DISTINCT FROM OLD.content THEN
    RAISE EXCEPTION 'evidence is immutable: insert a new row and supersede this one';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER evidence_immutable BEFORE UPDATE ON evidence
  FOR EACH ROW EXECUTE FUNCTION lock_evidence_text();

-- An edited bullet must be approved again.
CREATE FUNCTION reset_review() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.text IS DISTINCT FROM OLD.text THEN
    NEW.review := 'PENDING';
    NEW.reviewed_at := NULL;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER bullet_reset_review BEFORE UPDATE ON tailored_bullets
  FOR EACH ROW EXECUTE FUNCTION reset_review();

CREATE FUNCTION touch_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.updated_at := now(); RETURN NEW; END $$;
CREATE TRIGGER profile_touch BEFORE UPDATE ON career_profiles
  FOR EACH ROW EXECUTE FUNCTION touch_updated_at();
CREATE TRIGGER job_touch BEFORE UPDATE ON job_applications
  FOR EACH ROW EXECUTE FUNCTION touch_updated_at();

-- ---------- Views (always filter by user_id in the API) ----------
CREATE VIEW v_master_profile WITH (security_invoker = true) AS
SELECT e.user_id, e.id AS evidence_id, e.source, e.content,
       x.id AS experience_id, x.type, x.title, x.organization, x.start_date, x.end_date
FROM evidence e
LEFT JOIN experience_items x ON x.id = e.experience_id
WHERE e.verified_at IS NOT NULL AND e.superseded_at IS NULL AND e.in_master_profile;

CREATE VIEW v_latest_report WITH (security_invoker = true) AS
SELECT DISTINCT ON (job_id) *
FROM readiness_reports
ORDER BY job_id, version DESC;

CREATE VIEW v_requirement_gaps WITH (security_invoker = true) AS
SELECT r.user_id, r.job_id, q.id AS requirement_id, q.text, q.level,
       q.is_eligibility, a.status
FROM v_latest_report r
JOIN requirement_assessments a ON a.report_id = r.id
JOIN job_requirements q ON q.id = a.requirement_id
WHERE a.status <> 'MATCHED';

CREATE VIEW v_application_dashboard WITH (security_invoker = true) AS
SELECT j.user_id, j.id AS job_id, j.company_name, j.job_title, j.status,
       r.score, r.version AS report_version, j.created_at,
       (SELECT count(*) FROM v_requirement_gaps g
         WHERE g.job_id = j.id AND g.level = 'MUST_HAVE') AS must_have_gaps
FROM job_applications j
LEFT JOIN v_latest_report r ON r.job_id = j.id;

-- Exportable = has bullets, all reviewed, approved ones sourced, no open blocker.
CREATE VIEW v_export_ready WITH (security_invoker = true) AS
SELECT t.user_id, t.job_id, t.id AS resume_id, t.version,
  EXISTS (SELECT 1 FROM tailored_bullets b
           WHERE b.resume_id = t.id AND b.review = 'APPROVED')
  AND NOT EXISTS (SELECT 1 FROM tailored_bullets b
    WHERE b.resume_id = t.id AND (
         b.review = 'PENDING'
      OR (b.review = 'APPROVED' AND (
            NOT EXISTS (SELECT 1 FROM bullet_sources s WHERE s.bullet_id = b.id)
         OR EXISTS (SELECT 1 FROM validation_warnings w
                     WHERE w.bullet_id = b.id AND w.severity = 'BLOCKER'
                       AND w.resolved_at IS NULL))))) AS is_exportable
FROM tailored_resumes t;

CREATE VIEW v_monthly_ai_cost WITH (security_invoker = true) AS
SELECT user_id, date_trunc('month', created_at, 'Asia/Kolkata') AS month,
       count(*) AS calls, sum(cost_usd) AS cost_usd
FROM ai_calls
GROUP BY 1, 2;

COMMIT;
