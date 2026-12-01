CREATE SCHEMA moneyflow;
REVOKE ALL ON SCHEMA moneyflow FROM PUBLIC;
SET search_path = moneyflow, pg_catalog;

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  subject text NOT NULL UNIQUE,
  cursor bigint NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp()
);
CREATE TABLE devices (
  user_id uuid NOT NULL REFERENCES users(id),
  id uuid NOT NULL,
  name text NOT NULL,
  token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[a-f0-9]{64}$'),
  expires_at timestamptz NOT NULL,
  last_seen_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  revoked_at timestamptz,
  PRIMARY KEY (user_id, id)
);
CREATE TABLE books (
  user_id uuid NOT NULL REFERENCES users(id),
  id uuid NOT NULL,
  name text NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (user_id,id)
);
CREATE TABLE accounts (
  user_id uuid NOT NULL,
  id uuid NOT NULL,
  book_id uuid NOT NULL,
  name text NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
  kind text NOT NULL CHECK (kind IN ('cash','bank','wallet','savings','investment','custom','card','receivable',
    'payable','asset','income','expense','equity')),
  revision integer NOT NULL CHECK (revision > 0),
  data jsonb NOT NULL,
  PRIMARY KEY (user_id,id),
  FOREIGN KEY (user_id,book_id) REFERENCES books(user_id,id)
);
CREATE INDEX accounts_book ON accounts(user_id,book_id);
CREATE TABLE transactions (
  user_id uuid NOT NULL,
  id uuid NOT NULL,
  book_id uuid NOT NULL,
  business_date date NOT NULL,
  created_at timestamptz NOT NULL,
  occurrence uuid,
  reversal_of uuid,
  replaced_by uuid,
  revision integer NOT NULL CHECK (revision IN (1,2)),
  data jsonb NOT NULL,
  PRIMARY KEY (user_id,id),
  UNIQUE (user_id,occurrence),
  UNIQUE (user_id,reversal_of),
  FOREIGN KEY (user_id,book_id) REFERENCES books(user_id,id),
  FOREIGN KEY (user_id,reversal_of) REFERENCES transactions(user_id,id),
  FOREIGN KEY (user_id,replaced_by) REFERENCES transactions(user_id,id) DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX transactions_book_date ON transactions(user_id,book_id,business_date);
CREATE TABLE ledger_entries (
  user_id uuid NOT NULL,
  transaction_id uuid NOT NULL,
  line integer NOT NULL CHECK (line >= 0),
  account_id uuid NOT NULL,
  debit bigint NOT NULL CHECK (debit BETWEEN 0 AND 100000000000000),
  credit bigint NOT NULL CHECK (credit BETWEEN 0 AND 100000000000000),
  CHECK ((debit > 0) <> (credit > 0)),
  PRIMARY KEY (user_id,transaction_id,line),
  FOREIGN KEY (user_id,transaction_id) REFERENCES transactions(user_id,id),
  FOREIGN KEY (user_id,account_id) REFERENCES accounts(user_id,id)
);
CREATE INDEX ledger_entries_account ON ledger_entries(user_id,account_id);
CREATE TABLE financial_items (
  user_id uuid NOT NULL,
  id uuid NOT NULL,
  book_id uuid NOT NULL,
  type text NOT NULL CHECK (type IN ('account_details','budget','saving','recurring')),
  revision integer NOT NULL CHECK (revision > 0),
  data jsonb NOT NULL,
  PRIMARY KEY (user_id,id),
  FOREIGN KEY (user_id,book_id) REFERENCES books(user_id,id)
);
CREATE INDEX financial_items_type ON financial_items(user_id,book_id,type);
CREATE TABLE sync_events (
  user_id uuid NOT NULL REFERENCES users(id),
  cursor bigint NOT NULL CHECK (cursor > 0),
  mutation_id uuid NOT NULL,
  device_id uuid NOT NULL,
  mutation jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (user_id,cursor),
  UNIQUE (user_id,mutation_id)
);
CREATE TABLE rate_limits (
  key text NOT NULL,
  window_at timestamptz NOT NULL,
  count integer NOT NULL,
  PRIMARY KEY (key,window_at)
);

CREATE FUNCTION verify_balance() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = moneyflow, pg_catalog AS $$
DECLARE uid uuid; tid uuid;
BEGIN
  uid := NEW.user_id;
  IF TG_TABLE_NAME = 'transactions' THEN tid := NEW.id;
  ELSE tid := NEW.transaction_id;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM ledger_entries e WHERE e.user_id=uid AND e.transaction_id=tid
    GROUP BY e.user_id,e.transaction_id HAVING count(*) >= 2 AND sum(e.debit-e.credit)=0
  ) THEN
    RAISE EXCEPTION 'Posting is unbalanced' USING ERRCODE='23514';
  END IF;
  RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER balanced_transaction AFTER INSERT ON transactions
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION verify_balance();
CREATE CONSTRAINT TRIGGER balanced_entry AFTER INSERT ON ledger_entries
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION verify_balance();

CREATE FUNCTION immutable_entry() RETURNS trigger LANGUAGE plpgsql
SET search_path = moneyflow, pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'Ledger entries are immutable' USING ERRCODE='23514';
END;
$$;
CREATE TRIGGER immutable_ledger_entries BEFORE UPDATE OR DELETE ON ledger_entries
FOR EACH ROW EXECUTE FUNCTION immutable_entry();
CREATE TRIGGER preserve_transactions BEFORE DELETE ON transactions
FOR EACH ROW EXECUTE FUNCTION immutable_entry();

REVOKE ALL ON ALL TABLES IN SCHEMA moneyflow FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA moneyflow FROM PUBLIC;
