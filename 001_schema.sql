CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

CREATE TABLE organizations (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  name text NOT NULL,
  org_type text,
  email text,
  phone text,
  website text,
  address_line1 text,
  address_line2 text,
  city text,
  region text,
  postal_code text,
  country_code text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE patients (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  organization_id uuid REFERENCES organizations(id) ON DELETE SET NULL,
  user_id uuid UNIQUE,
  display_name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE caregivers (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  organization_id uuid REFERENCES organizations(id) ON DELETE SET NULL,
  email text UNIQUE,
  display_name text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX patients_org_idx ON patients (organization_id);
CREATE INDEX caregivers_org_idx ON caregivers (organization_id);

CREATE TABLE rotas (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  caregiver_id uuid REFERENCES caregivers(id) ON DELETE SET NULL,
  start_at timestamptz NOT NULL,
  end_at timestamptz NOT NULL,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (end_at > start_at)
);

CREATE INDEX rotas_patient_start_idx ON rotas (patient_id, start_at DESC);

CREATE TABLE devices (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  device_type text NOT NULL,       -- phone/tablet/other
  platform text NOT NULL,          -- android
  model text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sessions (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  device_id uuid REFERENCES devices(id) ON DELETE SET NULL,
  started_at timestamptz NOT NULL,
  ended_at timestamptz,
  trigger text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb
);

CREATE TABLE events (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  device_id uuid REFERENCES devices(id) ON DELETE SET NULL,
  session_id uuid REFERENCES sessions(id) ON DELETE SET NULL,

  occurred_at timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),

  event_type text NOT NULL,         -- e.g. pecs.selection, app.foreground_changed
  actor_type text NOT NULL,         -- child/caregiver/system
  actor_id uuid,                    -- caregiver id if applicable

  payload jsonb NOT NULL DEFAULT '{}'::jsonb
);

CREATE INDEX events_patient_time_idx ON events (patient_id, occurred_at DESC);
CREATE INDEX events_patient_type_time_idx ON events (patient_id, event_type, occurred_at DESC);
CREATE INDEX events_payload_gin_idx ON events USING GIN (payload);

CREATE TABLE model_suggestions (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  device_id uuid REFERENCES devices(id) ON DELETE SET NULL,
  session_id uuid REFERENCES sessions(id) ON DELETE SET NULL,

  created_at timestamptz NOT NULL DEFAULT now(),
  model_version text NOT NULL,

  input_event_ids uuid[] NOT NULL DEFAULT '{}'::uuid[],
  suggestions jsonb NOT NULL DEFAULT '[]'::jsonb  -- [{intent_code, confidence, reason}]
);

CREATE INDEX model_suggestions_patient_time_idx ON model_suggestions (patient_id, created_at DESC);

CREATE TABLE patient_carers (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE RESTRICT,
  carer_user_id uuid NOT NULL,
  relationship text NOT NULL CHECK (relationship IN ('PRIMARY', 'STANDARD')),
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  deleted_at timestamptz,
  deleted_by uuid
);

CREATE INDEX patient_carers_patient_idx ON patient_carers (patient_id);
CREATE INDEX patient_carers_carer_idx ON patient_carers (carer_user_id);
CREATE UNIQUE INDEX patient_carers_active_unique_idx
  ON patient_carers (patient_id, carer_user_id)
  WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX patient_carers_primary_unique_idx
  ON patient_carers (patient_id)
  WHERE relationship = 'PRIMARY' AND deleted_at IS NULL;

DO $$ BEGIN
  CREATE TYPE insight_job_status AS ENUM ('queued', 'running', 'done', 'failed');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE insight_jobs (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,

  created_at timestamptz NOT NULL DEFAULT now(),
  range_start timestamptz NOT NULL,
  range_end timestamptz NOT NULL,

  status insight_job_status NOT NULL DEFAULT 'queued',

  model_provider text NOT NULL DEFAULT 'rule_based',   -- rule_based | openai
  model_name text,                                    -- e.g. gpt-5, gpt-4.1-mini, etc.
  prompt_version text NOT NULL DEFAULT 'v1',

  input_event_ids uuid[] NOT NULL DEFAULT '{}'::uuid[],
  error text
);

CREATE INDEX insight_jobs_patient_time_idx
  ON insight_jobs (patient_id, created_at DESC);

CREATE TABLE insights (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  job_id uuid NOT NULL REFERENCES insight_jobs(id) ON DELETE CASCADE,
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,

  created_at timestamptz NOT NULL DEFAULT now(),

  insight_type text NOT NULL,          -- e.g. PREFERENCE, ROUTINE, REQUEST_INTERPRETATION
  severity int,                        -- 1-5 optional
  confidence double precision,          -- 0-1

  summary text NOT NULL,
  commentary text,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,

  evidence_event_ids uuid[] NOT NULL DEFAULT '{}'::uuid[]
);

CREATE INDEX insights_patient_time_idx
  ON insights (patient_id, created_at DESC);

CREATE INDEX insights_type_idx
  ON insights (patient_id, insight_type);

CREATE INDEX insights_details_gin_idx
  ON insights USING GIN (details);

CREATE TABLE patient_profiles (
  patient_id uuid PRIMARY KEY REFERENCES patients(id) ON DELETE CASCADE,
  profile jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE locations (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  name text NOT NULL,
  location_type text NOT NULL DEFAULT 'other',
  description text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX locations_patient_idx ON locations (patient_id);

CREATE TABLE food_entries (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  occurred_at timestamptz NOT NULL,
  offered_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  eaten_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  outcome text NOT NULL DEFAULT 'unknown',
  reaction_text text,
  refusal_reason text,
  meal_type text,
  location_id uuid REFERENCES locations(id) ON DELETE SET NULL,
  caregiver_id uuid REFERENCES caregivers(id) ON DELETE SET NULL,
  duration_minutes int,
  texture_notes text,
  temperature_served text,
  allergens jsonb NOT NULL DEFAULT '[]'::jsonb,
  tags jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX food_entries_patient_time_idx
  ON food_entries (patient_id, occurred_at DESC);

CREATE TABLE toileting_entries (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  occurred_at timestamptz NOT NULL,
  toileting_type text NOT NULL DEFAULT 'unknown', -- urine | bowel | both | unknown
  outcome text NOT NULL DEFAULT 'unknown',        -- success | accident | attempted | unknown
  method text,                                    -- toilet | diaper | bedpan | other
  consistency text,                               -- optional notes for bowel movements
  notes text,
  location_id uuid REFERENCES locations(id) ON DELETE SET NULL,
  caregiver_id uuid REFERENCES caregivers(id) ON DELETE SET NULL,
  duration_minutes int,
  tags jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX toileting_entries_patient_time_idx
  ON toileting_entries (patient_id, occurred_at DESC);

CREATE TABLE session_reports (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  carer_user_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL,
  report text NOT NULL,
  observations text,
  mood int NOT NULL CHECK (mood >= 1 AND mood <= 5),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX session_reports_patient_time_idx
  ON session_reports (patient_id, occurred_at DESC);

CREATE INDEX session_reports_carer_idx
  ON session_reports (carer_user_id);

DO $$ BEGIN
  CREATE TYPE med_dose_status AS ENUM ('TAKEN', 'SKIPPED', 'NOT_GIVEN');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE med_schedule (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  name text NOT NULL,
  instructions text,
  dose_amount text,
  unit text,
  is_active boolean NOT NULL DEFAULT true,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX med_schedule_patient_idx ON med_schedule (patient_id);

CREATE TABLE med_schedule_time (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  schedule_id uuid NOT NULL REFERENCES med_schedule(id) ON DELETE CASCADE,
  time_of_day time NOT NULL,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX med_schedule_time_schedule_idx ON med_schedule_time (schedule_id);

CREATE TABLE med_dose_log (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  schedule_id uuid NOT NULL REFERENCES med_schedule(id),
  schedule_time_id uuid NOT NULL REFERENCES med_schedule_time(id),
  date date NOT NULL,
  status med_dose_status NOT NULL,
  taken_at timestamptz,
  signed_off_by_user_id uuid,
  signed_off_at timestamptz NOT NULL DEFAULT now(),
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX med_dose_log_unique_idx
  ON med_dose_log (patient_id, schedule_time_id, date);

CREATE INDEX med_dose_log_patient_date_idx
  ON med_dose_log (patient_id, date);

CREATE INDEX med_dose_log_schedule_idx
  ON med_dose_log (schedule_id);

CREATE TABLE clinical_checklist_item (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  name text NOT NULL,
  description text,
  is_active boolean NOT NULL DEFAULT true,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX clinical_checklist_item_patient_idx
  ON clinical_checklist_item (patient_id);

CREATE TABLE clinical_checklist_log (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  checklist_item_id uuid NOT NULL REFERENCES clinical_checklist_item(id) ON DELETE CASCADE,
  date date NOT NULL,
  checked_at timestamptz,
  checked_by_user_id uuid,
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX clinical_checklist_log_unique_idx
  ON clinical_checklist_log (patient_id, checklist_item_id, date);

CREATE INDEX clinical_checklist_log_patient_date_idx
  ON clinical_checklist_log (patient_id, date);

DO $$ BEGIN
  CREATE TYPE routine_category AS ENUM (
    'DRINK',
    'FOOD',
    'MEDICINE',
    'TOILETING',
    'PERSONAL_CARE',
    'ACTIVITY',
    'SLEEP',
    'OTHER'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE routine_log_status AS ENUM (
    'COMPLETED',
    'COMPLETED_LATE',
    'SKIPPED',
    'NOT_APPLICABLE'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE routine_templates (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  name text NOT NULL,
  is_default_weekday boolean NOT NULL DEFAULT false,
  is_default_weekend boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX routine_templates_patient_idx
  ON routine_templates (patient_id);

CREATE UNIQUE INDEX routine_templates_default_weekday_idx
  ON routine_templates (patient_id)
  WHERE is_default_weekday = true;

CREATE UNIQUE INDEX routine_templates_default_weekend_idx
  ON routine_templates (patient_id)
  WHERE is_default_weekend = true;

CREATE TABLE routine_template_item (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  routine_template_id uuid NOT NULL REFERENCES routine_templates(id) ON DELETE CASCADE,
  sort_order int NOT NULL DEFAULT 0,
  scheduled_time time,
  title text NOT NULL,
  description text,
  category routine_category NOT NULL,
  integrations jsonb NOT NULL DEFAULT '[]'::jsonb,
  rules jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX routine_template_item_template_idx
  ON routine_template_item (routine_template_id);
CREATE INDEX routine_template_item_category_idx
  ON routine_template_item (category);

CREATE TABLE routine_template_event (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  routine_template_id uuid NOT NULL REFERENCES routine_templates(id) ON DELETE CASCADE,
  date date NOT NULL,
  precedence int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX routine_template_event_unique_idx
  ON routine_template_event (patient_id, date, routine_template_id);

CREATE INDEX routine_template_event_patient_date_idx
  ON routine_template_event (patient_id, date);

CREATE TABLE routine_log (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  date date NOT NULL,
  day_note text,
  day_note_updated_by_user_id uuid,
  day_note_updated_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX routine_log_patient_date_idx
  ON routine_log (patient_id, date);

CREATE TABLE routine_log_item (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  routine_log_id uuid NOT NULL REFERENCES routine_log(id) ON DELETE CASCADE,
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  routine_template_item_id uuid REFERENCES routine_template_item(id) ON DELETE SET NULL,
  sort_order int NOT NULL DEFAULT 0,
  scheduled_time time,
  title text NOT NULL,
  description text,
  category routine_category NOT NULL,
  status routine_log_status NOT NULL,
  actual_start_at timestamptz,
  actual_end_at timestamptz,
  note text,
  note_updated_by_user_id uuid,
  note_updated_at timestamptz,
  logged_by_user_id uuid,
  logged_at timestamptz NOT NULL DEFAULT now(),
  integrations jsonb NOT NULL DEFAULT '[]'::jsonb,
  integration_records jsonb NOT NULL DEFAULT '[]'::jsonb,
  rules jsonb NOT NULL DEFAULT '[]'::jsonb,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX routine_log_item_unique_idx
  ON routine_log_item (routine_log_id, routine_template_item_id);

CREATE INDEX routine_log_item_patient_idx
  ON routine_log_item (patient_id, routine_log_id);

CREATE INDEX routine_log_item_template_idx
  ON routine_log_item (routine_template_item_id);

CREATE INDEX routine_log_item_status_idx
  ON routine_log_item (status);
