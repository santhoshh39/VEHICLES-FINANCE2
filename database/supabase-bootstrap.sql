-- Supabase bootstrap for a fresh database. Generated from database/migrations/*.sql.
-- Do not run against a database containing application tables or data.
-- For an existing database, use `npm run migrate` so only unapplied migrations run.
BEGIN;
CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now());
DO $bootstrap_guard$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE' AND table_name <> 'schema_migrations') THEN
    RAISE EXCEPTION 'Supabase bootstrap refused: public tables already exist; use npm run migrate for an existing database';
  END IF;
  IF EXISTS (SELECT 1 FROM schema_migrations) THEN
    RAISE EXCEPTION 'Supabase bootstrap refused: migration history already exists; use npm run migrate';
  END IF;
END;
$bootstrap_guard$;

-- Migration: 001_identity.sql

-- Identity, RBAC and audit foundation.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS schema_migrations (
  name        text PRIMARY KEY,
  applied_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE branches (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL UNIQUE,
  name        text NOT NULL,
  address     text,
  manager     text,
  phone       text,
  email       text,
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE users (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  username              text NOT NULL,
  full_name             text NOT NULL,
  email                 text,
  role                  text NOT NULL CHECK (role IN (
                          'super_admin','company_admin','branch_manager',
                          'accountant','finance_officer','collection_agent','auditor')),
  password_hash         text NOT NULL,
  must_change_password  boolean NOT NULL DEFAULT false,
  is_active             boolean NOT NULL DEFAULT true,
  failed_attempts       integer NOT NULL DEFAULT 0,
  locked_until          timestamptz,
  last_login_at         timestamptz,
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX users_username_lower_idx ON users (lower(username));

CREATE TABLE user_branches (
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  branch_id  uuid NOT NULL REFERENCES branches(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, branch_id)
);

-- Sessions are stored server-side; the cookie holds only a random token.
-- Only the SHA-256 of the token is kept, so a database leak cannot be replayed.
CREATE TABLE sessions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token_hash   text NOT NULL UNIQUE,
  ip           text,
  user_agent   text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  expires_at   timestamptz NOT NULL,
  revoked_at   timestamptz
);
CREATE INDEX sessions_user_idx ON sessions (user_id);

-- Append-only audit trail.
CREATE TABLE audit_logs (
  id           bigserial PRIMARY KEY,
  at           timestamptz NOT NULL DEFAULT now(),
  user_id      uuid REFERENCES users(id),
  branch_id    uuid REFERENCES branches(id),
  action       text NOT NULL,
  entity       text NOT NULL,
  entity_id    text,
  before_data  jsonb,
  after_data   jsonb,
  ip           text
);
CREATE INDEX audit_logs_entity_idx ON audit_logs (entity, entity_id);
CREATE INDEX audit_logs_user_idx ON audit_logs (user_id, at DESC);

CREATE OR REPLACE FUNCTION forbid_audit_mutation() RETURNS trigger AS $$
BEGIN
  RAISE EXCEPTION 'audit_logs is append-only';
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER audit_logs_no_update
  BEFORE UPDATE OR DELETE ON audit_logs
  FOR EACH ROW EXECUTE FUNCTION forbid_audit_mutation();

INSERT INTO schema_migrations (name) VALUES ('001_identity.sql');

-- Migration: 002_audit_truncate_guard.sql

-- Row-level triggers do not fire on TRUNCATE, so the audit trail needs its own guard.
CREATE TRIGGER audit_logs_no_truncate
  BEFORE TRUNCATE ON audit_logs
  FOR EACH STATEMENT EXECUTE FUNCTION forbid_audit_mutation();

INSERT INTO schema_migrations (name) VALUES ('002_audit_truncate_guard.sql');

-- Migration: 003_master_data.sql

-- Master / reference data. Codes are unique case-insensitively.

CREATE TABLE lines (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  name        text NOT NULL,
  description text,
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX lines_code_idx ON lines (lower(code));

CREATE TABLE account_groups (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  name        text NOT NULL,
  description text,
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX account_groups_code_idx ON account_groups (lower(code));

CREATE TABLE dealers (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code            text NOT NULL,
  name            text NOT NULL,
  contact_person  text,
  phone           text,
  address         text,
  status          text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX dealers_code_idx ON dealers (lower(code));

-- Receipt books are issued per branch.
CREATE TABLE book_numbers (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id     uuid NOT NULL REFERENCES branches(id),
  code          text NOT NULL,
  description   text,
  receipt_from  integer NOT NULL CHECK (receipt_from > 0),
  receipt_to    integer NOT NULL,
  status        text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CHECK (receipt_to >= receipt_from)
);
CREATE UNIQUE INDEX book_numbers_code_idx ON book_numbers (branch_id, lower(code));

CREATE TABLE messages (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  title       text NOT NULL,
  body        text NOT NULL,
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX messages_code_idx ON messages (lower(code));

CREATE TABLE narrations (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  narration   text NOT NULL,
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX narrations_code_idx ON narrations (lower(code));

INSERT INTO schema_migrations (name) VALUES ('003_master_data.sql');

-- Migration: 004_customers.sql

-- Customers and guarantors. Identity numbers are stored encrypted; only a blind index and the last 4
-- characters are kept in clear, for duplicate detection and masked display.

CREATE SEQUENCE customer_no_seq START 1;

CREATE TABLE customers (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id           uuid NOT NULL REFERENCES branches(id),
  customer_no         text NOT NULL UNIQUE,
  party_type          text NOT NULL CHECK (party_type IN ('individual','proprietorship','partnership','company')),
  party_name          text NOT NULL,
  relation_name       text,
  dob                 date,
  occupation          text,
  gender              text CHECK (gender IN ('male','female','other')),
  door_no             text,
  street              text,
  village_town        text NOT NULL,
  mandal              text,
  district            text NOT NULL,
  state               text NOT NULL,
  pin_code            text NOT NULL CHECK (pin_code ~ '^[1-9][0-9]{5}$'),
  phone_residential   text,
  phone_office        text,
  mobile              text NOT NULL CHECK (mobile ~ '^[6-9][0-9]{9}$'),

  aadhaar_enc         text,
  aadhaar_idx         text,
  aadhaar_last4       text,
  pan_enc             text,
  pan_idx             text,
  pan_last4           text,
  other_kyc_type      text CHECK (other_kyc_type IN ('voter_id','driving_licence','passport','ration_card','other')),
  other_kyc_enc       text,
  other_kyc_idx       text,
  other_kyc_last4     text,

  status              text NOT NULL DEFAULT 'active' CHECK (status IN ('active','inactive')),
  created_by          uuid REFERENCES users(id),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),

  CHECK ((aadhaar_enc IS NULL) = (aadhaar_idx IS NULL)),
  CHECK ((pan_enc IS NULL) = (pan_idx IS NULL)),
  CHECK ((other_kyc_enc IS NULL) = (other_kyc_idx IS NULL)),
  CHECK (aadhaar_enc IS NOT NULL OR pan_enc IS NOT NULL OR other_kyc_enc IS NOT NULL)
);

-- One customer record per identity document, company-wide. Prevents the same person being registered twice.
CREATE UNIQUE INDEX customers_aadhaar_idx ON customers (aadhaar_idx) WHERE aadhaar_idx IS NOT NULL;
CREATE UNIQUE INDEX customers_pan_idx ON customers (pan_idx) WHERE pan_idx IS NOT NULL;
CREATE UNIQUE INDEX customers_other_kyc_idx ON customers (other_kyc_type, other_kyc_idx) WHERE other_kyc_idx IS NOT NULL;

CREATE INDEX customers_branch_idx ON customers (branch_id, created_at DESC);
CREATE INDEX customers_mobile_idx ON customers (mobile);
CREATE INDEX customers_name_idx ON customers (lower(party_name));

CREATE TABLE guarantors (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id   uuid NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  name          text NOT NULL,
  relationship  text,
  occupation    text,
  address       text,
  mobile        text NOT NULL CHECK (mobile ~ '^[6-9][0-9]{9}$'),
  id_type       text CHECK (id_type IN ('aadhaar','pan','voter_id','driving_licence','passport','ration_card','other')),
  id_enc        text,
  id_last4      text,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CHECK ((id_type IS NULL) = (id_enc IS NULL))
);
CREATE INDEX guarantors_customer_idx ON guarantors (customer_id);

INSERT INTO schema_migrations (name) VALUES ('004_customers.sql');

-- Migration: 005_vehicles.sql

-- Vehicles. Registration, engine and chassis numbers are unique company-wide so one vehicle can never be
-- financed twice by mistake. Customer and dealer links are RESTRICT: referenced records cannot be deleted.

CREATE SEQUENCE vehicle_no_seq START 1;

CREATE TABLE vehicles (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id           uuid NOT NULL REFERENCES branches(id),
  vehicle_no          text NOT NULL UNIQUE,
  customer_id         uuid REFERENCES customers(id) ON DELETE RESTRICT,
  dealer_id           uuid REFERENCES dealers(id) ON DELETE RESTRICT,
  category            text NOT NULL CHECK (category IN ('two_wheeler','three_wheeler','car','lcv','hcv','tractor','other')),
  manufacturer        text NOT NULL,
  model               text NOT NULL,
  wheels              smallint NOT NULL CHECK (wheels BETWEEN 2 AND 18),
  vehicle_type        text NOT NULL CHECK (vehicle_type IN ('transport','non_transport')),
  condition           text NOT NULL CHECK (condition IN ('new','used')),
  registration_no     text CHECK (registration_no IS NULL OR registration_no ~ '^([A-Z]{2}[0-9]{1,2}[A-Z]{1,3}[0-9]{1,4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$'),
  engine_no           text NOT NULL CHECK (engine_no ~ '^[A-Z0-9]{5,25}$'),
  chassis_no          text NOT NULL CHECK (chassis_no ~ '^[A-Z0-9]{5,25}$'),
  insurance_due_date  date,
  status              text NOT NULL DEFAULT 'active' CHECK (status IN ('active','inactive')),
  created_by          uuid REFERENCES users(id),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX vehicles_registration_idx ON vehicles (registration_no) WHERE registration_no IS NOT NULL;
CREATE UNIQUE INDEX vehicles_engine_idx ON vehicles (engine_no);
CREATE UNIQUE INDEX vehicles_chassis_idx ON vehicles (chassis_no);

CREATE INDEX vehicles_branch_idx ON vehicles (branch_id, created_at DESC);
CREATE INDEX vehicles_customer_idx ON vehicles (customer_id);
CREATE INDEX vehicles_insurance_idx ON vehicles (branch_id, insurance_due_date) WHERE insurance_due_date IS NOT NULL;

INSERT INTO schema_migrations (name) VALUES ('005_vehicles.sql');

-- Migration: 006_finance.sql

-- Finance accounts and their installment schedules.
-- Money is stored as integer paise (bigint). Once an account leaves 'pending' the database itself refuses
-- changes to its financial terms and schedule: corrections must go through reversal/adjustment workflows,
-- not edits. 'Overdue' is derived at read time and is not a stored status.

CREATE TABLE interest_methods (
  code        text PRIMARY KEY,
  name        text NOT NULL,
  description text NOT NULL DEFAULT '',
  is_active   boolean NOT NULL DEFAULT true
);
INSERT INTO interest_methods (code, name, description) VALUES
  ('flat', 'Flat rate', 'Interest on the original amount for the whole term; equal installments.'),
  ('reducing_balance', 'Reducing balance', 'Interest each period on the balance still owed; equal installments (EMI).');

CREATE SEQUENCE finance_account_no_seq START 1;

CREATE TABLE finance_accounts (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_no              text NOT NULL UNIQUE,
  branch_id               uuid NOT NULL REFERENCES branches(id),
  customer_id             uuid NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  vehicle_id              uuid NOT NULL REFERENCES vehicles(id) ON DELETE RESTRICT,
  finance_date            date NOT NULL,
  initial_payment         bigint NOT NULL DEFAULT 0 CHECK (initial_payment >= 0),
  down_payment            bigint NOT NULL DEFAULT 0 CHECK (down_payment >= 0),
  finance_amount          bigint NOT NULL CHECK (finance_amount > 0),
  doc_charges             bigint NOT NULL DEFAULT 0 CHECK (doc_charges >= 0),
  rto_charges             bigint NOT NULL DEFAULT 0 CHECK (rto_charges >= 0),
  hp_charges              bigint NOT NULL DEFAULT 0 CHECK (hp_charges >= 0),
  charges_financed        boolean NOT NULL DEFAULT false,
  interest_rate_milli     integer NOT NULL CHECK (interest_rate_milli BETWEEN 0 AND 60000),
  interest_method         text NOT NULL REFERENCES interest_methods(code),
  frequency               text NOT NULL CHECK (frequency IN ('monthly','fortnightly','weekly')),
  installment_count       integer NOT NULL CHECK (installment_count BETWEEN 1 AND 360),
  emi                     bigint NOT NULL CHECK (emi >= 0),
  first_installment_date  date NOT NULL,
  last_installment_date   date NOT NULL,
  total_interest          bigint NOT NULL CHECK (total_interest >= 0),
  total_payable           bigint NOT NULL CHECK (total_payable > 0),
  payment_mode            text NOT NULL CHECK (payment_mode IN ('cash','cheque','ecs_nach','upi','bank_transfer')),
  bank_name               text,
  bank_ifsc               text CHECK (bank_ifsc IS NULL OR bank_ifsc ~ '^[A-Z]{4}0[A-Z0-9]{6}$'),
  bank_account_enc        text,
  bank_account_last4      text,
  remarks                 text,
  finance_officer_id      uuid REFERENCES users(id),
  status                  text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','active','closed','defaulted','seized')),
  created_by              uuid REFERENCES users(id),
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  activated_at            timestamptz,
  closed_at               timestamptz,
  CHECK (first_installment_date >= finance_date),
  CHECK (last_installment_date >= first_installment_date),
  CHECK (total_payable >= finance_amount)
);

-- A vehicle can be in only one open (not closed) account at a time.
CREATE UNIQUE INDEX finance_accounts_open_vehicle_idx ON finance_accounts (vehicle_id) WHERE status <> 'closed';
CREATE INDEX finance_accounts_branch_idx ON finance_accounts (branch_id, created_at DESC);
CREATE INDEX finance_accounts_customer_idx ON finance_accounts (customer_id);
CREATE INDEX finance_accounts_status_idx ON finance_accounts (branch_id, status);

CREATE TABLE finance_installments (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id   uuid NOT NULL REFERENCES finance_accounts(id) ON DELETE RESTRICT,
  seq          integer NOT NULL CHECK (seq >= 1),
  due_date     date NOT NULL,
  principal    bigint NOT NULL CHECK (principal >= 0),
  interest     bigint NOT NULL CHECK (interest >= 0),
  amount       bigint NOT NULL,
  -- Only receipts (Phase 8) change this column.
  paid_amount  bigint NOT NULL DEFAULT 0,
  UNIQUE (account_id, seq),
  CHECK (amount = principal + interest),
  CHECK (paid_amount >= 0 AND paid_amount <= amount)
);
CREATE INDEX finance_installments_due_idx ON finance_installments (due_date) WHERE paid_amount < amount;

CREATE TABLE finance_status_history (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id  uuid NOT NULL REFERENCES finance_accounts(id) ON DELETE RESTRICT,
  from_status text,
  to_status   text NOT NULL,
  reason      text,
  changed_by  uuid REFERENCES users(id),
  changed_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX finance_status_history_idx ON finance_status_history (account_id, changed_at);

-- History is append-only.
CREATE FUNCTION finance_history_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'finance_status_history is append-only' USING ERRCODE = '23514';
END $$;
CREATE TRIGGER finance_history_no_update BEFORE UPDATE OR DELETE ON finance_status_history
  FOR EACH ROW EXECUTE FUNCTION finance_history_guard();
CREATE TRIGGER finance_history_no_truncate BEFORE TRUNCATE ON finance_status_history
  FOR EACH STATEMENT EXECUTE FUNCTION finance_history_guard();

-- Financial terms are frozen once an account is no longer pending. The activation step additionally proves the
-- stored schedule adds up to the stated totals, so an account cannot go live with an inconsistent schedule.
CREATE FUNCTION finance_account_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  n int; sp bigint; sa bigint; basis bigint;
BEGIN
  IF OLD.status <> 'pending' THEN
    IF (NEW.customer_id, NEW.vehicle_id, NEW.branch_id, NEW.account_no, NEW.finance_date, NEW.initial_payment, NEW.down_payment,
        NEW.finance_amount, NEW.doc_charges, NEW.rto_charges, NEW.hp_charges, NEW.charges_financed, NEW.interest_rate_milli,
        NEW.interest_method, NEW.frequency, NEW.installment_count, NEW.emi, NEW.first_installment_date, NEW.last_installment_date,
        NEW.total_interest, NEW.total_payable)
       IS DISTINCT FROM
       (OLD.customer_id, OLD.vehicle_id, OLD.branch_id, OLD.account_no, OLD.finance_date, OLD.initial_payment, OLD.down_payment,
        OLD.finance_amount, OLD.doc_charges, OLD.rto_charges, OLD.hp_charges, OLD.charges_financed, OLD.interest_rate_milli,
        OLD.interest_method, OLD.frequency, OLD.installment_count, OLD.emi, OLD.first_installment_date, OLD.last_installment_date,
        OLD.total_interest, OLD.total_payable) THEN
      RAISE EXCEPTION 'Financial terms cannot be changed once the account has left Pending' USING ERRCODE = '23514';
    END IF;
    IF OLD.status = 'closed' AND NEW.status <> 'closed' THEN
      RAISE EXCEPTION 'A closed account cannot be reopened' USING ERRCODE = '23514';
    END IF;
  END IF;

  IF OLD.status = 'pending' AND NEW.status = 'active' THEN
    SELECT count(*), COALESCE(sum(principal),0), COALESCE(sum(amount),0) INTO n, sp, sa
      FROM finance_installments WHERE account_id = NEW.id;
    basis := NEW.finance_amount;
    IF NEW.charges_financed THEN basis := basis + NEW.doc_charges + NEW.rto_charges + NEW.hp_charges; END IF;
    IF n <> NEW.installment_count OR sp <> basis OR sa <> NEW.total_payable THEN
      RAISE EXCEPTION 'Installment schedule does not match the account terms' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER finance_accounts_guard BEFORE UPDATE ON finance_accounts
  FOR EACH ROW EXECUTE FUNCTION finance_account_guard();

-- The schedule's dates, principal and interest are frozen once the parent account is not pending; installments can
-- never be deleted or added after that. paid_amount stays writable for receipts.
CREATE FUNCTION finance_installment_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE st text;
BEGIN
  SELECT status INTO st FROM finance_accounts WHERE id = COALESCE(NEW.account_id, OLD.account_id);
  IF TG_OP = 'INSERT' THEN
    IF st <> 'pending' THEN RAISE EXCEPTION 'Cannot add installments to an account that is not Pending' USING ERRCODE = '23514'; END IF;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    IF st IS NOT NULL AND st <> 'pending' THEN RAISE EXCEPTION 'Cannot delete installments of an account that is not Pending' USING ERRCODE = '23514'; END IF;
    RETURN OLD;
  END IF;
  IF st <> 'pending' AND (NEW.account_id, NEW.seq, NEW.due_date, NEW.principal, NEW.interest, NEW.amount)
      IS DISTINCT FROM (OLD.account_id, OLD.seq, OLD.due_date, OLD.principal, OLD.interest, OLD.amount) THEN
    RAISE EXCEPTION 'The installment schedule cannot be changed once the account has left Pending' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER finance_installments_guard BEFORE INSERT OR UPDATE OR DELETE ON finance_installments
  FOR EACH ROW EXECUTE FUNCTION finance_installment_guard();

INSERT INTO schema_migrations (name) VALUES ('006_finance.sql');

-- Migration: 007_recovery.sql

-- Vehicle recovery (seizing). Cases are never deleted: a case that ends is Released or Settled, and every step is
-- kept in an append-only event history.

CREATE SEQUENCE recovery_case_no_seq START 1;

CREATE TABLE recovery_cases (
  id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  case_no                  text NOT NULL UNIQUE,
  branch_id                uuid NOT NULL REFERENCES branches(id),
  account_id               uuid NOT NULL REFERENCES finance_accounts(id) ON DELETE RESTRICT,
  status                   text NOT NULL DEFAULT 'notice_issued'
                           CHECK (status IN ('notice_issued','recovery_pending','seized','in_yard','released','auctioned','settled')),
  notice_date              date NOT NULL,
  reason                   text NOT NULL,
  recovery_officer_id      uuid REFERENCES users(id),
  vehicle_location         text,
  remarks                  text,
  outstanding_at_notice    bigint NOT NULL CHECK (outstanding_at_notice >= 0),
  overdue_at_notice        bigint NOT NULL CHECK (overdue_at_notice >= 0),
  overdue_count_at_notice  integer NOT NULL CHECK (overdue_count_at_notice >= 0),
  seized_date              date,
  yard_name                text,
  yard_in_date             date,
  released_date            date,
  auction_date             date,
  auction_amount           bigint CHECK (auction_amount IS NULL OR auction_amount > 0),
  settled_date             date,
  settlement_amount        bigint CHECK (settlement_amount IS NULL OR settlement_amount >= 0),
  created_by               uuid REFERENCES users(id),
  created_at               timestamptz NOT NULL DEFAULT now(),
  updated_at               timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX recovery_open_account_idx ON recovery_cases (account_id) WHERE status NOT IN ('released','settled');
CREATE INDEX recovery_branch_idx ON recovery_cases (branch_id, created_at DESC);
CREATE INDEX recovery_account_idx ON recovery_cases (account_id);

CREATE TABLE recovery_events (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  case_id     uuid NOT NULL REFERENCES recovery_cases(id) ON DELETE RESTRICT,
  from_status text,
  to_status   text NOT NULL,
  event_date  date NOT NULL,
  note        text,
  location    text,
  amount      bigint,
  by_user     uuid REFERENCES users(id),
  at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX recovery_events_idx ON recovery_events (case_id, at);

CREATE FUNCTION recovery_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_TABLE_NAME = 'recovery_events' THEN
    RAISE EXCEPTION 'recovery_events is append-only' USING ERRCODE = '23514';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Recovery cases cannot be deleted; release or settle the case instead' USING ERRCODE = '23514';
  END IF;
  IF OLD.status IN ('released','settled') AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'A closed recovery case cannot be reopened' USING ERRCODE = '23514';
  END IF;
  IF (NEW.account_id, NEW.case_no, NEW.branch_id, NEW.notice_date, NEW.outstanding_at_notice, NEW.overdue_at_notice, NEW.overdue_count_at_notice)
     IS DISTINCT FROM (OLD.account_id, OLD.case_no, OLD.branch_id, OLD.notice_date, OLD.outstanding_at_notice, OLD.overdue_at_notice, OLD.overdue_count_at_notice) THEN
    RAISE EXCEPTION 'The notice details of a recovery case cannot be changed' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER recovery_cases_guard BEFORE UPDATE OR DELETE ON recovery_cases FOR EACH ROW EXECUTE FUNCTION recovery_guard();
CREATE TRIGGER recovery_events_guard BEFORE UPDATE OR DELETE ON recovery_events FOR EACH ROW EXECUTE FUNCTION recovery_guard();
CREATE TRIGGER recovery_events_truncate BEFORE TRUNCATE ON recovery_events FOR EACH STATEMENT EXECUTE FUNCTION recovery_guard();

INSERT INTO schema_migrations (name) VALUES ('007_recovery.sql');

-- Migration: 008_receipts.sql

-- Receipts (installment collection). A receipt is never edited or deleted: a mistake is corrected by reversing it,
-- which restores the installments and keeps both records. The database enforces this, not just the API.

CREATE SEQUENCE receipt_no_seq START 1;

CREATE TABLE receipts (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_no       text NOT NULL UNIQUE,
  branch_id        uuid NOT NULL REFERENCES branches(id),
  account_id       uuid NOT NULL REFERENCES finance_accounts(id) ON DELETE RESTRICT,
  customer_id      uuid NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  receipt_date     date NOT NULL,
  amount           bigint NOT NULL CHECK (amount > 0),
  payment_mode     text NOT NULL CHECK (payment_mode IN ('cash','cheque','ecs_nach','upi','bank_transfer')),
  bank_name        text,
  instrument_no    text,
  narration        text,
  book_id          uuid REFERENCES book_numbers(id),
  book_receipt_no  integer CHECK (book_receipt_no IS NULL OR book_receipt_no > 0),
  collected_by     uuid NOT NULL REFERENCES users(id),
  balance_after    bigint NOT NULL CHECK (balance_after >= 0),
  status           text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted','reversed')),
  idempotency_key  uuid NOT NULL UNIQUE,
  reversed_at      timestamptz,
  reversed_by      uuid REFERENCES users(id),
  reversal_reason  text,
  created_by       uuid REFERENCES users(id),
  created_at       timestamptz NOT NULL DEFAULT now(),
  CHECK ((book_id IS NULL) = (book_receipt_no IS NULL)),
  CHECK ((status = 'reversed') = (reversed_at IS NOT NULL)),
  CHECK (status = 'posted' OR (reversal_reason IS NOT NULL AND reversed_by IS NOT NULL))
);
-- A reversed receipt keeps its book number: the number was used and cannot be issued again.
CREATE UNIQUE INDEX receipts_book_no_idx ON receipts (book_id, book_receipt_no) WHERE book_id IS NOT NULL;
-- The same cheque / reference cannot be posted twice for an account; after a reversal (e.g. a bounced cheque) it can.
CREATE UNIQUE INDEX receipts_instrument_idx ON receipts (account_id, payment_mode, lower(instrument_no)) WHERE instrument_no IS NOT NULL AND status = 'posted';
CREATE INDEX receipts_branch_date_idx ON receipts (branch_id, receipt_date DESC, created_at DESC);
CREATE INDEX receipts_account_idx ON receipts (account_id);
CREATE INDEX receipts_collector_idx ON receipts (collected_by, receipt_date);

CREATE TABLE receipt_allocations (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_id      uuid NOT NULL REFERENCES receipts(id) ON DELETE RESTRICT,
  installment_id  uuid NOT NULL REFERENCES finance_installments(id) ON DELETE RESTRICT,
  amount          bigint NOT NULL CHECK (amount > 0),
  UNIQUE (receipt_id, installment_id)
);
CREATE INDEX receipt_allocations_installment_idx ON receipt_allocations (installment_id);

-- ---- receipts: validate on insert, freeze afterwards
CREATE FUNCTION receipts_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE a record;
BEGIN
  IF TG_OP = 'TRUNCATE' OR TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Receipts cannot be deleted; reverse the receipt instead' USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' THEN
    SELECT branch_id, customer_id, status, finance_date INTO a FROM finance_accounts WHERE id = NEW.account_id;
    IF a.status IS NULL OR a.status NOT IN ('active','defaulted','seized') THEN
      RAISE EXCEPTION 'Receipts can only be taken on an active, defaulted or seized account' USING ERRCODE = '23514';
    END IF;
    IF a.branch_id <> NEW.branch_id OR a.customer_id <> NEW.customer_id THEN
      RAISE EXCEPTION 'Receipt does not match the account''s branch and customer' USING ERRCODE = '23514';
    END IF;
    IF NEW.receipt_date < a.finance_date THEN
      RAISE EXCEPTION 'Receipt date cannot be before the finance date' USING ERRCODE = '23514';
    END IF;
    IF NEW.status <> 'posted' THEN
      RAISE EXCEPTION 'A new receipt must be posted' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  -- UPDATE: the only change allowed is posted -> reversed with its reversal details.
  IF OLD.status <> 'posted' OR NEW.status <> 'reversed' THEN
    RAISE EXCEPTION 'A receipt can only be reversed, never edited' USING ERRCODE = '23514';
  END IF;
  IF (NEW.receipt_no, NEW.branch_id, NEW.account_id, NEW.customer_id, NEW.receipt_date, NEW.amount, NEW.payment_mode, NEW.bank_name, NEW.instrument_no,
      NEW.narration, NEW.book_id, NEW.book_receipt_no, NEW.collected_by, NEW.balance_after, NEW.idempotency_key, NEW.created_by, NEW.created_at)
     IS DISTINCT FROM
     (OLD.receipt_no, OLD.branch_id, OLD.account_id, OLD.customer_id, OLD.receipt_date, OLD.amount, OLD.payment_mode, OLD.bank_name, OLD.instrument_no,
      OLD.narration, OLD.book_id, OLD.book_receipt_no, OLD.collected_by, OLD.balance_after, OLD.idempotency_key, OLD.created_by, OLD.created_at) THEN
    RAISE EXCEPTION 'A receipt can only be reversed, never edited' USING ERRCODE = '23514';
  END IF;
  IF (SELECT status FROM finance_accounts WHERE id = OLD.account_id) = 'closed' THEN
    RAISE EXCEPTION 'A receipt on a closed account cannot be reversed' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER receipts_guard_row BEFORE INSERT OR UPDATE OR DELETE ON receipts FOR EACH ROW EXECUTE FUNCTION receipts_guard();
CREATE TRIGGER receipts_guard_truncate BEFORE TRUNCATE ON receipts FOR EACH STATEMENT EXECUTE FUNCTION receipts_guard();

-- ---- reversal gives the money back to the installments
CREATE FUNCTION receipts_reverse_apply() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE finance_installments i SET paid_amount = i.paid_amount - a.amount
    FROM receipt_allocations a WHERE a.receipt_id = NEW.id AND i.id = a.installment_id;
  RETURN NULL;
END $$;
CREATE TRIGGER receipts_after_reverse AFTER UPDATE ON receipts FOR EACH ROW WHEN (OLD.status = 'posted' AND NEW.status = 'reversed')
  EXECUTE FUNCTION receipts_reverse_apply();

-- ---- allocations: append-only, must belong to the receipt's account; they move paid_amount
CREATE FUNCTION allocations_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE r record; inst_account uuid;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    RAISE EXCEPTION 'Receipt allocations cannot be changed' USING ERRCODE = '23514';
  END IF;
  SELECT account_id, status INTO r FROM receipts WHERE id = NEW.receipt_id;
  SELECT account_id INTO inst_account FROM finance_installments WHERE id = NEW.installment_id;
  IF r.status IS DISTINCT FROM 'posted' THEN
    RAISE EXCEPTION 'Allocations can only be added to a posted receipt' USING ERRCODE = '23514';
  END IF;
  IF inst_account IS DISTINCT FROM r.account_id THEN
    RAISE EXCEPTION 'Installment does not belong to the receipt''s account' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER allocations_guard_row BEFORE INSERT OR UPDATE OR DELETE ON receipt_allocations FOR EACH ROW EXECUTE FUNCTION allocations_guard();
CREATE TRIGGER allocations_guard_truncate BEFORE TRUNCATE ON receipt_allocations FOR EACH STATEMENT EXECUTE FUNCTION allocations_guard();

CREATE FUNCTION allocations_apply() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE finance_installments SET paid_amount = paid_amount + NEW.amount WHERE id = NEW.installment_id;
  RETURN NULL;
END $$;
CREATE TRIGGER allocations_after_insert AFTER INSERT ON receipt_allocations FOR EACH ROW EXECUTE FUNCTION allocations_apply();

-- ---- at commit, a receipt's allocations must add up to its amount exactly
CREATE FUNCTION receipts_totals_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE total bigint;
BEGIN
  SELECT COALESCE(sum(amount), 0) INTO total FROM receipt_allocations WHERE receipt_id = NEW.id;
  IF total <> NEW.amount THEN
    RAISE EXCEPTION 'Receipt allocations (%) do not add up to the receipt amount (%)', total, NEW.amount USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER receipts_totals AFTER INSERT ON receipts DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION receipts_totals_check();

-- paid_amount can no longer be set by hand on installments of a live account: it must equal the posted allocations.
-- (Checked by tests and by the consistency query in the README; kept as a query rather than a trigger so that
-- reversal, which touches two tables, stays a single simple step.)

INSERT INTO schema_migrations (name) VALUES ('008_receipts.sql');

-- Migration: 009_accounting.sql

-- Accounting: chart of accounts (ledger accounts), vouchers and their debit/credit lines.
-- Money is integer paise. Every voucher balances (enforced at commit by the database), vouchers and their lines can never be
-- edited or deleted, and a wrong voucher is reversed with a reason: it stays on record and drops out of every balance.

CREATE TABLE ledger_accounts (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL UNIQUE CHECK (code ~ '^[A-Z0-9][A-Z0-9-]{0,19}$'),
  name        text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 100),
  nature      text NOT NULL CHECK (nature IN ('asset','liability','capital','income','expense')),
  -- 'cash' and 'bank' accounts feed the Cash Book and Bank Book and are the only accounts a Contra entry may use.
  kind        text NOT NULL DEFAULT 'general' CHECK (kind IN ('general','cash','bank')),
  -- Accounts the application itself posts to. They cannot be deleted, deactivated or re-typed.
  system_key  text UNIQUE CHECK (system_key IN ('cash','bank','hp_receivable')),
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active','inactive')),
  created_by  uuid REFERENCES users(id),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CHECK (kind = 'general' OR nature = 'asset')
);
CREATE UNIQUE INDEX ledger_accounts_name_idx ON ledger_accounts (lower(btrim(name)));

CREATE FUNCTION ledger_accounts_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.system_key IS NOT NULL THEN RAISE EXCEPTION 'System accounts cannot be deleted' USING ERRCODE = '23514'; END IF;
    RETURN OLD;
  END IF;
  IF OLD.system_key IS NOT NULL AND (NEW.system_key IS DISTINCT FROM OLD.system_key OR NEW.nature <> OLD.nature OR NEW.kind <> OLD.kind OR NEW.status <> 'active') THEN
    RAISE EXCEPTION 'A system account cannot be re-typed or made inactive' USING ERRCODE = '23514';
  END IF;
  -- Once postings exist the nature and kind are part of what the numbers mean.
  IF (NEW.nature <> OLD.nature OR NEW.kind <> OLD.kind) AND EXISTS (SELECT 1 FROM voucher_lines WHERE account_id = OLD.id) THEN
    RAISE EXCEPTION 'The type of an account that has entries cannot be changed' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;

CREATE SEQUENCE payment_voucher_seq START 1;
CREATE SEQUENCE receipt_voucher_seq START 1;
CREATE SEQUENCE journal_voucher_seq START 1;
CREATE SEQUENCE contra_voucher_seq START 1;

CREATE TABLE vouchers (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  voucher_no      text NOT NULL UNIQUE,
  -- 'collection' vouchers are posted by the application for each customer receipt (voucher_no = receipt no).
  voucher_type    text NOT NULL CHECK (voucher_type IN ('payment','receipt','journal','contra','collection')),
  branch_id       uuid NOT NULL REFERENCES branches(id),
  voucher_date    date NOT NULL,
  narration       text,
  total           bigint NOT NULL CHECK (total > 0),
  receipt_id      uuid UNIQUE REFERENCES receipts(id) ON DELETE RESTRICT,
  idempotency_key uuid UNIQUE,
  status          text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted','reversed')),
  reversal_reason text,
  reversed_at     timestamptz,
  reversed_by     uuid REFERENCES users(id),
  created_by      uuid REFERENCES users(id),
  created_at      timestamptz NOT NULL DEFAULT now(),
  CHECK ((voucher_type = 'collection') = (receipt_id IS NOT NULL)),
  CHECK ((status = 'reversed') = (reversal_reason IS NOT NULL AND reversed_at IS NOT NULL))
);
CREATE INDEX vouchers_branch_date_idx ON vouchers (branch_id, voucher_date DESC, voucher_no);
CREATE INDEX vouchers_type_idx ON vouchers (branch_id, voucher_type, voucher_date DESC);

CREATE TABLE voucher_lines (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  voucher_id         uuid NOT NULL REFERENCES vouchers(id) ON DELETE RESTRICT,
  seq                integer NOT NULL CHECK (seq >= 1),
  account_id         uuid NOT NULL REFERENCES ledger_accounts(id) ON DELETE RESTRICT,
  debit              bigint NOT NULL DEFAULT 0 CHECK (debit >= 0),
  credit             bigint NOT NULL DEFAULT 0 CHECK (credit >= 0),
  -- Set on customer lines (hire-purchase receivable) so the customer ledger can be traced to the books.
  finance_account_id uuid REFERENCES finance_accounts(id) ON DELETE RESTRICT,
  narration          text,
  UNIQUE (voucher_id, seq),
  CHECK ((debit > 0) <> (credit > 0))
);
CREATE INDEX voucher_lines_account_idx ON voucher_lines (account_id);

CREATE FUNCTION vouchers_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP IN ('DELETE','TRUNCATE') THEN RAISE EXCEPTION 'Vouchers cannot be deleted; reverse the voucher instead' USING ERRCODE = '23514'; END IF;
  IF OLD.status = 'posted' AND NEW.status = 'reversed' AND
     (NEW.voucher_no, NEW.voucher_type, NEW.branch_id, NEW.voucher_date, NEW.narration, NEW.total, NEW.receipt_id, NEW.idempotency_key, NEW.created_by, NEW.created_at)
     IS NOT DISTINCT FROM
     (OLD.voucher_no, OLD.voucher_type, OLD.branch_id, OLD.voucher_date, OLD.narration, OLD.total, OLD.receipt_id, OLD.idempotency_key, OLD.created_by, OLD.created_at) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'A voucher can only be reversed, not changed' USING ERRCODE = '23514';
END $$;
CREATE TRIGGER vouchers_guard_row BEFORE UPDATE OR DELETE ON vouchers FOR EACH ROW EXECUTE FUNCTION vouchers_guard();
CREATE TRIGGER vouchers_guard_truncate BEFORE TRUNCATE ON vouchers FOR EACH STATEMENT EXECUTE FUNCTION vouchers_guard();

-- Lines may only be written in the same transaction that created their voucher, and never changed afterwards.
CREATE FUNCTION voucher_lines_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE vx bigint;
BEGIN
  IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Voucher lines cannot be changed or deleted' USING ERRCODE = '23514'; END IF;
  SELECT xmin::text::bigint INTO vx FROM vouchers WHERE id = NEW.voucher_id;
  IF vx IS DISTINCT FROM (txid_current() % 4294967296) THEN
    RAISE EXCEPTION 'Lines cannot be added to a voucher that has already been posted' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER voucher_lines_guard_row BEFORE INSERT OR UPDATE OR DELETE ON voucher_lines FOR EACH ROW EXECUTE FUNCTION voucher_lines_guard();
CREATE TRIGGER voucher_lines_guard_truncate BEFORE TRUNCATE ON voucher_lines FOR EACH STATEMENT EXECUTE FUNCTION voucher_lines_guard();

-- At commit every voucher must have at least two lines, debits equal credits, and both equal the stored total.
CREATE FUNCTION vouchers_balanced() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE vid uuid; n int; d bigint; c bigint; t bigint;
BEGIN
  IF TG_TABLE_NAME = 'vouchers' THEN vid := NEW.id; ELSE vid := NEW.voucher_id; END IF;
  SELECT count(*), COALESCE(sum(debit),0), COALESCE(sum(credit),0) INTO n, d, c FROM voucher_lines WHERE voucher_id = vid;
  SELECT total INTO t FROM vouchers WHERE id = vid;
  IF n < 2 OR d <> c OR d <> t THEN
    RAISE EXCEPTION 'Voucher does not balance: debits %, credits %, total %', d, c, t USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER vouchers_balanced_v AFTER INSERT ON vouchers DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION vouchers_balanced();
CREATE CONSTRAINT TRIGGER vouchers_balanced_l AFTER INSERT ON voucher_lines DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION vouchers_balanced();

CREATE TRIGGER ledger_accounts_guard_row BEFORE UPDATE OR DELETE ON ledger_accounts FOR EACH ROW EXECUTE FUNCTION ledger_accounts_guard();

-- Starting chart of accounts. The three system accounts are used by the application; the others are ordinary accounts that
-- can be renamed, added to or made inactive from Account Master.
INSERT INTO ledger_accounts (code, name, nature, kind, system_key) VALUES
  ('CASH',  'Cash in Hand',            'asset', 'cash', 'cash'),
  ('BANK',  'Bank Account',            'asset', 'bank', 'bank'),
  ('HPREC', 'Hire Purchase Receivable','asset', 'general', 'hp_receivable');
INSERT INTO ledger_accounts (code, name, nature) VALUES
  ('CAPITAL',   'Capital Account',            'capital'),
  ('INT-INC',   'Interest Income',            'income'),
  ('DOC-INC',   'Documentation Charges Income','income'),
  ('OFFICE-EXP','Office Expenses',            'expense'),
  ('SALARY-EXP','Salaries',                   'expense'),
  ('RENT-EXP',  'Rent',                       'expense'),
  ('CREDITORS', 'Sundry Creditors',           'liability');

-- Receipts taken before this migration are brought into the books: Dr cash (or bank) / Cr hire purchase receivable.
DO $$
DECLARE r record; vid uuid; cash_id uuid; bank_id uuid; hp_id uuid;
BEGIN
  SELECT id INTO cash_id FROM ledger_accounts WHERE system_key = 'cash';
  SELECT id INTO bank_id FROM ledger_accounts WHERE system_key = 'bank';
  SELECT id INTO hp_id   FROM ledger_accounts WHERE system_key = 'hp_receivable';
  FOR r IN SELECT * FROM receipts ORDER BY created_at LOOP
    INSERT INTO vouchers (voucher_no, voucher_type, branch_id, voucher_date, narration, total, receipt_id, status, reversal_reason, reversed_at, reversed_by, created_by, created_at)
    VALUES (r.receipt_no, 'collection', r.branch_id, r.receipt_date, 'Receipt ' || r.receipt_no, r.amount, r.id, r.status, r.reversal_reason, r.reversed_at, r.reversed_by, r.created_by, r.created_at)
    RETURNING id INTO vid;
    INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit) VALUES (vid, 1, CASE WHEN r.payment_mode = 'cash' THEN cash_id ELSE bank_id END, r.amount, 0);
    INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit, finance_account_id) VALUES (vid, 2, hp_id, 0, r.amount, r.account_id);
  END LOOP;
END $$;

INSERT INTO schema_migrations (name) VALUES ('009_accounting.sql');

-- Migration: 010_settings.sql

-- Company profile: one row, shown on the sidebar, printed receipts and vouchers, and report headings.
CREATE TABLE company_settings (
  id             boolean PRIMARY KEY DEFAULT true CHECK (id),
  company_name   text NOT NULL DEFAULT '' CHECK (length(company_name) <= 100),
  address        text NOT NULL DEFAULT '' CHECK (length(address) <= 300),
  phone          text NOT NULL DEFAULT '' CHECK (length(phone) <= 30),
  email          text NOT NULL DEFAULT '' CHECK (length(email) <= 120),
  receipt_footer text NOT NULL DEFAULT '' CHECK (length(receipt_footer) <= 200),
  updated_by     uuid REFERENCES users(id),
  updated_at     timestamptz NOT NULL DEFAULT now()
);
INSERT INTO company_settings (id) VALUES (true);

CREATE FUNCTION company_settings_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'The company profile is a single record; it can be edited but not deleted' USING ERRCODE = '23514';
END $$;
CREATE TRIGGER company_settings_no_delete BEFORE DELETE ON company_settings FOR EACH ROW EXECUTE FUNCTION company_settings_guard();
CREATE TRIGGER company_settings_no_truncate BEFORE TRUNCATE ON company_settings FOR EACH STATEMENT EXECUTE FUNCTION company_settings_guard();

INSERT INTO schema_migrations (name) VALUES ('010_settings.sql');

-- Migration: 011_session_idle.sql

-- Idle timeout: a session that has not been used for SESSION_IDLE_MINUTES ends, even if its fixed lifetime has not.
ALTER TABLE sessions ADD COLUMN last_seen_at timestamptz NOT NULL DEFAULT now();

INSERT INTO schema_migrations (name) VALUES ('011_session_idle.sql');

-- Migration: 012_documents_letters.sql

-- Uploaded documents and issued letters. Neither is ever deleted. A document that was attached by mistake is voided
-- (kept, hidden from normal lists, reason recorded). A letter is an immutable record of what was sent and the figures in it.
-- File bytes live in the database so that the ordinary backup covers them.

CREATE TABLE documents (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id     uuid NOT NULL REFERENCES branches(id),
  entity_type   text NOT NULL CHECK (entity_type IN ('customer','vehicle','finance_account','recovery_case')),
  entity_id     uuid NOT NULL,
  category      text NOT NULL CHECK (category IN ('identity','address_proof','income_proof','rc_book','insurance','agreement','invoice','notice','photo','other')),
  title         text NOT NULL CHECK (length(title) BETWEEN 1 AND 120),
  original_name text NOT NULL CHECK (length(original_name) BETWEEN 1 AND 200),
  mime_type     text NOT NULL CHECK (mime_type IN ('application/pdf','image/png','image/jpeg')),
  size_bytes    integer NOT NULL CHECK (size_bytes BETWEEN 1 AND 5242880),
  sha256        text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  content       bytea NOT NULL,
  uploaded_by   uuid REFERENCES users(id),
  uploaded_at   timestamptz NOT NULL DEFAULT now(),
  voided_at     timestamptz,
  voided_by     uuid REFERENCES users(id),
  void_reason   text CHECK (void_reason IS NULL OR length(void_reason) BETWEEN 3 AND 300),
  CHECK ((voided_at IS NULL) = (void_reason IS NULL)),
  CHECK (length(content) = size_bytes)
);
CREATE INDEX documents_entity_idx ON documents (entity_type, entity_id, uploaded_at DESC);
CREATE INDEX documents_branch_idx ON documents (branch_id, uploaded_at DESC);

CREATE FUNCTION documents_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.voided_at IS NULL AND NEW.voided_at IS NOT NULL
       AND (NEW.id, NEW.branch_id, NEW.entity_type, NEW.entity_id, NEW.category, NEW.title, NEW.original_name, NEW.mime_type, NEW.size_bytes, NEW.sha256, NEW.content, NEW.uploaded_by, NEW.uploaded_at)
           IS NOT DISTINCT FROM (OLD.id, OLD.branch_id, OLD.entity_type, OLD.entity_id, OLD.category, OLD.title, OLD.original_name, OLD.mime_type, OLD.size_bytes, OLD.sha256, OLD.content, OLD.uploaded_by, OLD.uploaded_at) THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'An uploaded document cannot be changed; it can only be voided once' USING ERRCODE = '23514';
  END IF;
  RAISE EXCEPTION 'An uploaded document cannot be deleted; void it instead' USING ERRCODE = '23514';
END $$;
CREATE TRIGGER documents_guard_row BEFORE UPDATE OR DELETE ON documents FOR EACH ROW EXECUTE FUNCTION documents_guard();
CREATE TRIGGER documents_guard_truncate BEFORE TRUNCATE ON documents FOR EACH STATEMENT EXECUTE FUNCTION documents_guard();

CREATE SEQUENCE letter_no_seq START 1;

CREATE TABLE letters (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  letter_no   text NOT NULL UNIQUE,
  branch_id   uuid NOT NULL REFERENCES branches(id),
  account_id  uuid NOT NULL REFERENCES finance_accounts(id) ON DELETE RESTRICT,
  case_id     uuid REFERENCES recovery_cases(id) ON DELETE RESTRICT,
  letter_type text NOT NULL CHECK (letter_type IN ('demand_notice','repossession_notice','noc')),
  letter_date date NOT NULL,
  snapshot    jsonb NOT NULL,
  issued_by   uuid REFERENCES users(id),
  issued_at   timestamptz NOT NULL DEFAULT now(),
  CHECK ((letter_type = 'repossession_notice') = (case_id IS NOT NULL))
);
CREATE INDEX letters_branch_idx ON letters (branch_id, issued_at DESC);
CREATE INDEX letters_account_idx ON letters (account_id, issued_at DESC);

CREATE FUNCTION letters_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'An issued letter cannot be changed or deleted; issue a new one' USING ERRCODE = '23514';
END $$;
CREATE TRIGGER letters_guard_row BEFORE UPDATE OR DELETE ON letters FOR EACH ROW EXECUTE FUNCTION letters_guard();
CREATE TRIGGER letters_guard_truncate BEFORE TRUNCATE ON letters FOR EACH STATEMENT EXECUTE FUNCTION letters_guard();

INSERT INTO schema_migrations (name) VALUES ('012_documents_letters.sql');

-- Migration: 013_year_end.sql

-- Opening balances, year-end closing and the period lock.
-- An opening-balance voucher carries a branch's balances at the start of its books. A year-end closing voucher moves the year's
-- profit or loss into Retained Earnings so income and expense accounts start the next year at nil. Once a year is closed,
-- nothing dated inside it can be posted or reversed until the closing is reopened (with a reason, by an administrator).

ALTER TABLE vouchers DROP CONSTRAINT vouchers_voucher_type_check;
ALTER TABLE vouchers ADD CONSTRAINT vouchers_voucher_type_check
  CHECK (voucher_type IN ('payment','receipt','journal','contra','collection','opening','closing'));

ALTER TABLE ledger_accounts DROP CONSTRAINT ledger_accounts_system_key_check;
ALTER TABLE ledger_accounts ADD CONSTRAINT ledger_accounts_system_key_check
  CHECK (system_key IN ('cash','bank','hp_receivable','retained_earnings'));
INSERT INTO ledger_accounts (code, name, nature, kind, system_key)
  VALUES ('RETAINED', 'Retained Earnings', 'capital', 'general', 'retained_earnings');

CREATE SEQUENCE opening_voucher_seq START 1;
CREATE SEQUENCE closing_voucher_seq START 1;

-- At most one opening-balance voucher stands in a branch at a time; a wrong one is reversed and entered again.
CREATE UNIQUE INDEX vouchers_one_opening_idx ON vouchers (branch_id) WHERE voucher_type = 'opening' AND status = 'posted';

CREATE TABLE year_closures (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id      uuid NOT NULL REFERENCES branches(id),
  fy_start       integer NOT NULL CHECK (fy_start BETWEEN 2000 AND 2100),   -- 2026 means 1 Apr 2026 to 31 Mar 2027
  closed_through date NOT NULL,
  voucher_id     uuid REFERENCES vouchers(id) ON DELETE RESTRICT,           -- null when the year had no income or expense to move
  net_profit     bigint NOT NULL,                                           -- negative for a loss
  closed_by      uuid REFERENCES users(id),
  closed_at      timestamptz NOT NULL DEFAULT now(),
  reopened_at    timestamptz,
  reopened_by    uuid REFERENCES users(id),
  reopen_reason  text CHECK (reopen_reason IS NULL OR length(reopen_reason) BETWEEN 3 AND 300),
  CHECK (closed_through = make_date(fy_start + 1, 3, 31)),
  CHECK ((reopened_at IS NULL) = (reopen_reason IS NULL))
);
CREATE UNIQUE INDEX year_closures_open_idx ON year_closures (branch_id, fy_start) WHERE reopened_at IS NULL;

CREATE FUNCTION year_closures_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.reopened_at IS NULL AND NEW.reopened_at IS NOT NULL
     AND (NEW.id, NEW.branch_id, NEW.fy_start, NEW.closed_through, NEW.voucher_id, NEW.net_profit, NEW.closed_by, NEW.closed_at)
         IS NOT DISTINCT FROM (OLD.id, OLD.branch_id, OLD.fy_start, OLD.closed_through, OLD.voucher_id, OLD.net_profit, OLD.closed_by, OLD.closed_at) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'A year closing can only be reopened, once; it cannot be changed or deleted' USING ERRCODE = '23514';
END $$;
CREATE TRIGGER year_closures_guard_row BEFORE UPDATE OR DELETE ON year_closures FOR EACH ROW EXECUTE FUNCTION year_closures_guard();
CREATE TRIGGER year_closures_guard_truncate BEFORE TRUNCATE ON year_closures FOR EACH STATEMENT EXECUTE FUNCTION year_closures_guard();

-- The lock itself, enforced by the database so no route can forget it.
CREATE FUNCTION vouchers_period_lock() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE locked integer;
BEGIN
  IF NEW.voucher_type = 'closing' THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NOT (OLD.status = 'posted' AND NEW.status = 'reversed') THEN RETURN NEW; END IF;
  SELECT fy_start INTO locked FROM year_closures
   WHERE branch_id = NEW.branch_id AND reopened_at IS NULL AND NEW.voucher_date <= closed_through LIMIT 1;
  IF locked IS NOT NULL THEN
    RAISE EXCEPTION 'The financial year %-% is closed for this branch', locked, lpad(((locked + 1) % 100)::text, 2, '0') USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER vouchers_period_lock_row BEFORE INSERT OR UPDATE ON vouchers FOR EACH ROW EXECUTE FUNCTION vouchers_period_lock();

INSERT INTO schema_migrations (name) VALUES ('013_year_end.sql');

-- Migration: 014_autoposting.sql

-- Automatic postings from the finance module.
--   * Activating a finance account posts a Loan Disbursement voucher: Dr Hire Purchase Receivable (the principal),
--     Cr Bank (the finance amount paid out), and the documentation, RTO and hypothecation charges to their own accounts.
--     Charges collected up front are received into cash or bank; financed charges are added to the receivable.
--   * Each customer receipt now splits between principal and interest: Dr Cash or Bank, Cr Hire Purchase Receivable (principal),
--     Cr Interest Income (the interest earned on the installments the receipt pays). Interest is recognised as it is collected.
-- Down payment and initial payment are paid by the customer to the dealer and do not pass through these books.
-- Existing accounts and receipts are brought into line below.

ALTER TABLE ledger_accounts DROP CONSTRAINT ledger_accounts_system_key_check;
ALTER TABLE ledger_accounts ADD CONSTRAINT ledger_accounts_system_key_check
  CHECK (system_key IN ('cash','bank','hp_receivable','retained_earnings','interest_income','doc_income','hp_charges_income','rto_payable'));

UPDATE ledger_accounts SET system_key = 'interest_income' WHERE code = 'INT-INC' AND nature = 'income' AND system_key IS NULL;
UPDATE ledger_accounts SET system_key = 'doc_income'      WHERE code = 'DOC-INC' AND nature = 'income' AND system_key IS NULL;

DO $$
DECLARE k record; c text; nm text;
BEGIN
  FOR k IN SELECT * FROM (VALUES
      ('interest_income',  'INT-INC', 'Interest Income',               'income'),
      ('doc_income',       'DOC-INC', 'Documentation Charges Income',  'income'),
      ('hp_charges_income','HP-INC',  'Hypothecation Charges Income',  'income'),
      ('rto_payable',      'RTO-PAY', 'RTO Charges Payable',           'liability')) AS t(key, code, name, nature) LOOP
    IF NOT EXISTS (SELECT 1 FROM ledger_accounts WHERE system_key = k.key) THEN
      c := k.code; nm := k.name;
      WHILE EXISTS (SELECT 1 FROM ledger_accounts WHERE code = c) LOOP c := left(c || 'X', 20); END LOOP;
      WHILE EXISTS (SELECT 1 FROM ledger_accounts WHERE lower(btrim(name)) = lower(nm)) LOOP nm := left(nm || ' (system)', 100); END LOOP;
      INSERT INTO ledger_accounts (code, name, nature, kind, system_key) VALUES (c, nm, k.nature, 'general', k.key);
    END IF;
  END LOOP;
END $$;

ALTER TABLE vouchers DROP CONSTRAINT vouchers_voucher_type_check;
ALTER TABLE vouchers ADD CONSTRAINT vouchers_voucher_type_check
  CHECK (voucher_type IN ('payment','receipt','journal','contra','collection','opening','closing','disbursement'));
ALTER TABLE vouchers ADD COLUMN finance_account_id uuid REFERENCES finance_accounts(id) ON DELETE RESTRICT;
ALTER TABLE vouchers ADD CONSTRAINT vouchers_disbursement_link CHECK ((voucher_type = 'disbursement') = (finance_account_id IS NOT NULL));
-- One disbursement per account, ever.
CREATE UNIQUE INDEX vouchers_one_disbursement_idx ON vouchers (finance_account_id) WHERE voucher_type = 'disbursement';
CREATE SEQUENCE disbursement_voucher_seq START 1;

CREATE OR REPLACE FUNCTION vouchers_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP IN ('DELETE','TRUNCATE') THEN RAISE EXCEPTION 'Vouchers cannot be deleted; reverse the voucher instead' USING ERRCODE = '23514'; END IF;
  IF OLD.status = 'posted' AND NEW.status = 'reversed' AND
     (NEW.voucher_no, NEW.voucher_type, NEW.branch_id, NEW.voucher_date, NEW.narration, NEW.total, NEW.receipt_id, NEW.finance_account_id, NEW.idempotency_key, NEW.created_by, NEW.created_at)
     IS NOT DISTINCT FROM
     (OLD.voucher_no, OLD.voucher_type, OLD.branch_id, OLD.voucher_date, OLD.narration, OLD.total, OLD.receipt_id, OLD.finance_account_id, OLD.idempotency_key, OLD.created_by, OLD.created_at) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'A voucher can only be reversed, not changed' USING ERRCODE = '23514';
END $$;

-- ------------------------------ bring existing data into line ------------------------------
-- This rewrites the lines of existing customer-receipt vouchers once (the totals do not change), which the line guard would
-- normally forbid, so the guard is switched off for the duration of this migration only.
ALTER TABLE voucher_lines DISABLE TRIGGER voucher_lines_guard_row;

DO $$
DECLARE
  a record; r record; vch uuid; s int; P bigint; C bigint; tot bigint; interest bigint; principal bigint;
  cash_id uuid; bank_id uuid; hp_id uuid; int_id uuid; doc_id uuid; hpc_id uuid; rto_id uuid; upfront_id uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM year_closures WHERE reopened_at IS NULL) THEN
    RAISE EXCEPTION 'A financial year is closed. Reopen closed years before applying this migration, then close them again afterwards, so their profit includes the interest now recognised.';
  END IF;
  SELECT id INTO cash_id FROM ledger_accounts WHERE system_key = 'cash';
  SELECT id INTO bank_id FROM ledger_accounts WHERE system_key = 'bank';
  SELECT id INTO hp_id   FROM ledger_accounts WHERE system_key = 'hp_receivable';
  SELECT id INTO int_id  FROM ledger_accounts WHERE system_key = 'interest_income';
  SELECT id INTO doc_id  FROM ledger_accounts WHERE system_key = 'doc_income';
  SELECT id INTO hpc_id  FROM ledger_accounts WHERE system_key = 'hp_charges_income';
  SELECT id INTO rto_id  FROM ledger_accounts WHERE system_key = 'rto_payable';

  -- 1. Disbursement vouchers for every account that has left 'pending'. Loans financed before a branch's opening-balance date
  --    belong to its opening balances and are not posted again.
  FOR a IN SELECT f.* FROM finance_accounts f
            WHERE f.status <> 'pending'
              AND NOT EXISTS (SELECT 1 FROM vouchers o WHERE o.branch_id = f.branch_id AND o.voucher_type = 'opening' AND o.status = 'posted' AND o.voucher_date > f.finance_date)
            ORDER BY COALESCE(f.activated_at, f.created_at), f.created_at LOOP
    C := a.doc_charges + a.rto_charges + a.hp_charges;
    P := a.finance_amount + CASE WHEN a.charges_financed THEN C ELSE 0 END;
    tot := P + CASE WHEN a.charges_financed THEN 0 ELSE C END;
    upfront_id := CASE WHEN a.payment_mode = 'cash' THEN cash_id ELSE bank_id END;
    INSERT INTO vouchers (voucher_no, voucher_type, branch_id, voucher_date, narration, total, finance_account_id, created_by, created_at)
    VALUES ('DV' || lpad(nextval('disbursement_voucher_seq')::text, 6, '0'), 'disbursement', a.branch_id, a.finance_date,
            'Finance disbursed on account ' || a.account_no, tot, a.id, a.created_by, COALESCE(a.activated_at, a.created_at))
    RETURNING id INTO vch;
    s := 1; INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit, finance_account_id) VALUES (vch, s, hp_id, P, 0, a.id);
    s := s + 1; INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit) VALUES (vch, s, bank_id, 0, a.finance_amount);
    IF NOT a.charges_financed AND C > 0 THEN s := s + 1; INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit) VALUES (vch, s, upfront_id, C, 0); END IF;
    IF a.doc_charges > 0 THEN s := s + 1; INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit) VALUES (vch, s, doc_id, 0, a.doc_charges); END IF;
    IF a.hp_charges  > 0 THEN s := s + 1; INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit) VALUES (vch, s, hpc_id, 0, a.hp_charges); END IF;
    IF a.rto_charges > 0 THEN s := s + 1; INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit) VALUES (vch, s, rto_id, 0, a.rto_charges); END IF;
  END LOOP;

  -- 2. Split every existing customer-receipt voucher into principal and interest, using the receipt's own allocations.
  --    The interest on an installment is recognised in proportion to what has been paid of it (exact when it is paid in full).
  FOR r IN SELECT v.id AS vid, v.receipt_id, rc.amount, rc.created_at AS rcat FROM vouchers v JOIN receipts rc ON rc.id = v.receipt_id WHERE v.voucher_type = 'collection' LOOP
    SELECT COALESCE(sum(round(((x.prior + x.amt) * x.ir)::numeric / x.iamt) - round((x.prior * x.ir)::numeric / x.iamt)), 0)::bigint INTO interest
      FROM (SELECT ra.amount AS amt, i.interest AS ir, i.amount AS iamt,
                   COALESCE((SELECT sum(ra2.amount) FROM receipt_allocations ra2 JOIN receipts r2 ON r2.id = ra2.receipt_id
                              WHERE ra2.installment_id = ra.installment_id AND r2.created_at < r.rcat AND (r2.reversed_at IS NULL OR r2.reversed_at > r.rcat)), 0) AS prior
              FROM receipt_allocations ra JOIN finance_installments i ON i.id = ra.installment_id WHERE ra.receipt_id = r.receipt_id) x;
    IF interest > 0 THEN
      principal := r.amount - interest;
      DELETE FROM voucher_lines WHERE voucher_id = r.vid AND seq = 2 RETURNING finance_account_id INTO vch;
      -- v now holds the finance account id of the removed receivable line (reused as a scratch variable)
      IF principal > 0 THEN
        INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit, finance_account_id) VALUES (r.vid, 2, hp_id, 0, principal, vch);
        INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit, finance_account_id) VALUES (r.vid, 3, int_id, 0, interest, vch);
      ELSE
        INSERT INTO voucher_lines (voucher_id, seq, account_id, debit, credit, finance_account_id) VALUES (r.vid, 2, int_id, 0, interest, vch);
      END IF;
    END IF;
  END LOOP;
END $$;

-- Run the deferred balance checks on what was just written, then switch the guard back on.
SET CONSTRAINTS ALL IMMEDIATE;
ALTER TABLE voucher_lines ENABLE TRIGGER voucher_lines_guard_row;

INSERT INTO schema_migrations (name) VALUES ('014_autoposting.sql');

-- Migration: 015_two_factor.sql

-- Two-step sign-in (time-based one-time codes, RFC 6238) with single-use backup codes.
-- The secret is encrypted at rest like the other sensitive fields. totp_last_step stops a code being used twice.
ALTER TABLE users
  ADD COLUMN totp_secret_enc  text,
  ADD COLUMN totp_enabled     boolean NOT NULL DEFAULT false,
  ADD COLUMN totp_enabled_at  timestamptz,
  ADD COLUMN totp_last_step   bigint,
  ADD CONSTRAINT users_totp_consistent CHECK (totp_enabled = false OR (totp_secret_enc IS NOT NULL AND totp_enabled_at IS NOT NULL));

-- Only a hash of each backup code is kept; a code works once.
CREATE TABLE user_backup_codes (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  code_hash   text NOT NULL,
  used_at     timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, code_hash)
);
CREATE INDEX user_backup_codes_user_idx ON user_backup_codes (user_id) WHERE used_at IS NULL;

-- Between the password and the second step the person holds only this short-lived, single-purpose challenge (no session yet).
CREATE TABLE login_challenges (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  token_hash  text NOT NULL UNIQUE,
  user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  attempts    integer NOT NULL DEFAULT 0,
  ip          text,
  expires_at  timestamptz NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX login_challenges_expiry_idx ON login_challenges (expires_at);

INSERT INTO schema_migrations (name) VALUES ('015_two_factor.sql');

COMMIT;
