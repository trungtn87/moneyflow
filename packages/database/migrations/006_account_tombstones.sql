SET search_path = moneyflow, pg_catalog;

-- Use the existing versioned account envelope so older clients can replay
-- deletion without understanding a new entity. The tombstone is irreversible.
CREATE FUNCTION guard_account_catalog() RETURNS trigger
LANGUAGE plpgsql SET search_path = moneyflow, pg_catalog AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.data->>'icon' = '__deleted__' THEN
    IF NEW IS DISTINCT FROM OLD THEN
      RAISE EXCEPTION 'Deleted account is immutable' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.data->>'icon' = '__deleted__' THEN
    -- sync_push uses INSERT ... ON CONFLICT UPDATE; the UPDATE trigger
    -- checks the existing record again before committing.
    IF TG_OP = 'INSERT' AND EXISTS (SELECT 1 FROM accounts WHERE user_id=NEW.user_id AND id=NEW.id) THEN
      RETURN NEW;
    END IF;
    IF TG_OP <> 'UPDATE' OR NEW.data->>'archived' IS DISTINCT FROM '1'
      OR NEW.kind NOT IN ('cash','bank','wallet','savings','investment','custom','asset','income','expense')
      OR (NEW.kind IN ('income','expense') AND NEW.name IN ('Khác','Lãi vay','Lãi cho vay','Phí chuyển tiền','Lãi lỗ bán tài sản'))
      OR EXISTS (SELECT 1 FROM ledger_entries WHERE user_id=NEW.user_id AND account_id=NEW.id)
      OR EXISTS (SELECT 1 FROM transactions WHERE user_id=NEW.user_id AND
        (data->>'source_id'=NEW.id::text OR data->>'counterpart_id'=NEW.id::text))
      OR EXISTS (SELECT 1 FROM financial_items WHERE user_id=NEW.user_id AND id<>NEW.id
        AND strpos(data::text, NEW.id::text)>0) THEN
      RAISE EXCEPTION 'Account has history or references, or cannot be deleted' USING ERRCODE='22023';
    END IF;
  ELSIF NEW.kind IN ('income','expense') THEN
    IF EXISTS (SELECT 1 FROM accounts a WHERE a.user_id=NEW.user_id AND a.book_id=NEW.book_id
      AND a.kind=NEW.kind AND lower(a.name)=lower(NEW.name) AND a.id<>NEW.id
      AND a.data->>'icon' IS DISTINCT FROM '__deleted__') THEN
      RAISE EXCEPTION 'Duplicate category' USING ERRCODE='22023';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER guard_account_catalog_before_write
BEFORE INSERT OR UPDATE ON accounts FOR EACH ROW EXECUTE FUNCTION guard_account_catalog();

CREATE FUNCTION reject_deleted_posting() RETURNS trigger
LANGUAGE plpgsql SET search_path = moneyflow, pg_catalog AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM accounts WHERE user_id=NEW.user_id AND id=NEW.account_id
    AND data->>'icon'='__deleted__') THEN
    RAISE EXCEPTION 'Cannot post to deleted account' USING ERRCODE='22023';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER reject_deleted_posting_before_insert
BEFORE INSERT ON ledger_entries FOR EACH ROW EXECUTE FUNCTION reject_deleted_posting();
