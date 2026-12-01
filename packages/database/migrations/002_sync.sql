SET search_path = moneyflow, pg_catalog;

CREATE FUNCTION post_transaction(uid uuid, payload jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = moneyflow, pg_catalog AS $$
DECLARE bid uuid := (payload->>'book_id')::uuid;
  tid uuid := (payload->>'id')::uuid;
  source uuid := (payload->>'source_id')::uuid;
  counterpart uuid := (payload->>'counterpart_id')::uuid;
  operation text := payload->>'operation';
  source_kind text;
  destination_kind text;
  cross_book boolean;
  reversal uuid := (payload->>'reversal_of')::uuid;
  wrong_entries integer;
  posting_amount bigint := (payload->>'amount')::bigint;
  posted_debit bigint;
  posted_credit bigint;
  source_delta bigint;
  existing jsonb;
BEGIN
  SELECT a.kind INTO STRICT source_kind FROM accounts a WHERE a.user_id=uid AND a.id=source AND a.book_id=bid;
  IF counterpart IS NOT NULL THEN
    SELECT a.kind INTO STRICT destination_kind FROM accounts a
      WHERE a.user_id=uid AND a.id=counterpart AND (a.book_id=bid OR operation='transfer');
  END IF;
  IF posting_amount NOT BETWEEN 1 AND 100000000000000 OR (payload->>'revision')::int <> 1
    OR payload->>'replaced_by' IS NOT NULL
    OR jsonb_array_length(payload->'entries') NOT BETWEEN 2 AND 100 THEN
    RAISE EXCEPTION 'Invalid posting' USING ERRCODE='22023';
  END IF;
  SELECT count(*) FILTER (WHERE a.id IS NULL OR (a.book_id<>bid AND
          (operation<>'transfer' OR a.id IS DISTINCT FROM counterpart))),
    coalesce(bool_or(a.book_id<>bid),false), sum((x.line->>'debit')::bigint),
    sum((x.line->>'credit')::bigint),
    coalesce(sum((x.line->>'debit')::bigint-(x.line->>'credit')::bigint) FILTER (WHERE a.id=source),0)
  INTO wrong_entries,cross_book,posted_debit,posted_credit,source_delta
  FROM jsonb_array_elements(payload->'entries') x(line)
  LEFT JOIN accounts a ON a.user_id=uid AND a.id=(x.line->>'account_id')::uuid;
  IF wrong_entries > 0 OR posted_debit IS DISTINCT FROM posted_credit OR source_delta=0
    OR (cross_book AND operation<>'transfer') THEN
    RAISE EXCEPTION 'Invalid ledger accounts or balance' USING ERRCODE='22023';
  END IF;
  IF reversal IS NULL THEN
    IF source=counterpart OR abs(source_delta)<posting_amount OR NOT (
      CASE operation
        WHEN 'income' THEN source_kind IN ('cash','bank','wallet','savings','investment','custom') AND source_delta=posting_amount
        WHEN 'expense' THEN source_kind IN ('cash','bank','wallet','savings','investment','custom','card') AND source_delta=-posting_amount
        WHEN 'refund' THEN source_kind IN ('cash','bank','wallet','savings','investment','custom','card') AND source_delta=posting_amount
        WHEN 'transfer' THEN destination_kind IN ('cash','bank','wallet','savings','investment','custom')
          AND source_kind IN ('cash','bank','wallet','savings','investment','custom') AND source_delta<=-posting_amount
        WHEN 'borrow' THEN destination_kind='payable' AND source_delta=posting_amount
        WHEN 'repay' THEN destination_kind='payable' AND source_delta=-posting_amount
        WHEN 'borrowingInterest' THEN source_delta=-posting_amount
        WHEN 'lend' THEN destination_kind='receivable' AND source_delta=-posting_amount
        WHEN 'collect' THEN destination_kind='receivable' AND source_delta=posting_amount
        WHEN 'lendingInterest' THEN source_delta=posting_amount
        WHEN 'payCard' THEN destination_kind='card' AND source_delta=-posting_amount
        WHEN 'buyAsset' THEN destination_kind='asset' AND source_delta=-posting_amount
        WHEN 'sellAsset' THEN destination_kind='asset' AND source_delta=posting_amount
        WHEN 'revalue' THEN source_kind='asset' AND abs(source_delta)=posting_amount
        WHEN 'adjustment' THEN length(trim(payload->>'note'))>0 AND abs(source_delta)=posting_amount
        WHEN 'opening' THEN abs(source_delta)=posting_amount
        ELSE false
      END
    ) IS TRUE THEN RAISE EXCEPTION 'Invalid operation' USING ERRCODE='22023';
    END IF;

    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(payload->'entries') x(line)
      JOIN accounts a ON a.user_id=uid AND a.id=(x.line->>'account_id')::uuid
      WHERE NOT (
        (a.id=source AND sign((x.line->>'debit')::bigint-(x.line->>'credit')::bigint)=sign(source_delta))
        OR (a.id=counterpart AND CASE WHEN operation='sellAsset' THEN (x.line->>'credit')::bigint>0
          ELSE (x.line->>'debit')::bigint-(x.line->>'credit')::bigint =
            CASE WHEN source_delta<0 THEN posting_amount ELSE -posting_amount END END)
        OR (a.book_id=bid AND CASE operation
          WHEN 'income' THEN a.kind='income' AND (x.line->>'credit')::bigint>0
          WHEN 'lendingInterest' THEN a.kind='income' AND (x.line->>'credit')::bigint>0
          WHEN 'expense' THEN a.kind='expense' AND (x.line->>'debit')::bigint>0
          WHEN 'borrowingInterest' THEN a.kind='expense' AND (x.line->>'debit')::bigint>0
          WHEN 'refund' THEN a.kind='expense' AND (x.line->>'credit')::bigint>0
          WHEN 'transfer' THEN a.kind='expense' AND (x.line->>'debit')::bigint>0
          WHEN 'opening' THEN a.kind='equity'
          WHEN 'adjustment' THEN a.kind='equity'
          WHEN 'revalue' THEN a.kind='equity'
          WHEN 'sellAsset' THEN a.kind IN ('income','expense')
          ELSE false END)
      ) IS TRUE
    ) THEN RAISE EXCEPTION 'Unexpected posting row' USING ERRCODE='22023';
    END IF;
  ELSE
    SELECT t.data INTO STRICT existing FROM transactions t WHERE t.user_id=uid AND t.id=reversal;
    IF (payload - 'id' - 'created_at' - 'reversal_of' - 'occurrence' - 'entries') <>
        (existing - 'id' - 'created_at' - 'reversal_of' - 'occurrence' - 'entries') OR
        (SELECT jsonb_agg(jsonb_build_object('account_id',account_id,'debit',credit,'credit',debit) ORDER BY line)
          FROM ledger_entries WHERE user_id=uid AND transaction_id=reversal) IS DISTINCT FROM payload->'entries'
    THEN RAISE EXCEPTION 'Invalid reversal' USING ERRCODE='22023';
    END IF;
  END IF;

  INSERT INTO transactions VALUES (uid,tid,bid,(payload->>'business_date')::date,
    (payload->>'created_at')::timestamptz,(payload->>'occurrence')::uuid,reversal,NULL,1,payload);
  INSERT INTO ledger_entries
    SELECT uid,tid,ordinality-1,(entry->>'account_id')::uuid,(entry->>'debit')::bigint,(entry->>'credit')::bigint
    FROM jsonb_array_elements(payload->'entries') WITH ORDINALITY AS data(entry,ordinality);
END;
$$;

CREATE FUNCTION sync_push(uid uuid, did uuid, mutations jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = moneyflow, pg_catalog AS $$
DECLARE m jsonb; p jsonb; old jsonb; responses jsonb := '[]'; entity text;
  current_revision integer; mid uuid; eid uuid; bid uuid; base integer;
  next_cursor bigint; old_cursor bigint; replacement uuid; scope uuid;
BEGIN
  IF jsonb_array_length(mutations) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Invalid batch' USING ERRCODE='22023';
  END IF;
  PERFORM id FROM users WHERE id=uid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown user' USING ERRCODE='22023'; END IF;
  PERFORM 1 FROM devices d WHERE d.user_id=uid AND d.id=did
    AND d.revoked_at IS NULL AND d.expires_at > statement_timestamp();
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown device' USING ERRCODE='22023'; END IF;
  FOR m IN SELECT value FROM jsonb_array_elements(mutations) LOOP
    mid := (m->>'id')::uuid;
    entity := m->>'entity'; eid := (m->>'entityId')::uuid; base := (m->>'base')::integer;
    p := m->'data'; bid := (p->>'book_id')::uuid;
    old := NULL;
    SELECT e.cursor,e.mutation INTO old_cursor,old FROM sync_events e WHERE e.user_id=uid AND e.mutation_id=mid;
    IF FOUND THEN
      IF old IS DISTINCT FROM m THEN
        RETURN responses || jsonb_build_array(jsonb_build_object('id',mid,'status','conflict','current',old->'data'));
      END IF;
      responses := responses || jsonb_build_array(jsonb_build_object('id',mid,'status','accepted','cursor',old_cursor::text));
      CONTINUE;
    END IF;

    BEGIN
      IF eid IS DISTINCT FROM (p->>'id')::uuid THEN
        RAISE EXCEPTION 'Mismatched id' USING ERRCODE='22023';
      END IF;
      current_revision := NULL;
      scope := NULL;
      CASE entity
        WHEN 'book' THEN
          SELECT to_jsonb(b)-'user_id',1 INTO old,current_revision FROM books b WHERE b.user_id=uid AND b.id=eid;
          IF old IS NOT NULL AND old->>'name'=p->>'name' AND (old->>'created_at')::timestamptz=(p->>'created_at')::timestamptz THEN
            current_revision := NULL;
          END IF;
          IF base=0 AND current_revision IS NULL THEN
            INSERT INTO books VALUES(uid,eid,p->>'name',(p->>'created_at')::timestamptz) ON CONFLICT DO NOTHING;
          END IF;
        WHEN 'account' THEN
          SELECT a.data,a.revision,a.book_id INTO old,current_revision,scope FROM accounts a WHERE a.user_id=uid AND a.id=eid;
          IF base=0 AND old=p THEN current_revision := NULL; END IF;
          IF coalesce(current_revision,0)=base THEN
            IF (p->>'revision')::int <> base+1 OR (scope IS NOT NULL AND
              (scope IS DISTINCT FROM bid OR old->>'kind' IS DISTINCT FROM p->>'kind')) THEN
              RAISE EXCEPTION 'Invalid account' USING ERRCODE='22023';
            END IF;
            INSERT INTO accounts VALUES(uid,eid,bid,p->>'name',p->>'kind',base+1,p)
            ON CONFLICT (user_id,id) DO UPDATE SET name=excluded.name,revision=excluded.revision,data=excluded.data;
          END IF;
        WHEN 'item' THEN
          SELECT i.data,i.revision,i.book_id INTO old,current_revision,scope FROM financial_items i WHERE i.user_id=uid AND i.id=eid;
          IF coalesce(current_revision,0)=base THEN
            IF (p->>'revision')::int <> base+1 OR (scope IS NOT NULL AND
              (scope IS DISTINCT FROM bid OR old->>'type' IS DISTINCT FROM p->>'type')) THEN
              RAISE EXCEPTION 'Invalid item' USING ERRCODE='22023';
            END IF;
            INSERT INTO financial_items VALUES(uid,eid,bid,p->>'type',base+1,p)
            ON CONFLICT (user_id,id) DO UPDATE SET revision=excluded.revision,data=excluded.data;
          END IF;
        WHEN 'transaction' THEN
          SELECT t.data,t.revision INTO old,current_revision FROM transactions t WHERE t.user_id=uid AND t.id=eid;
          IF base=0 AND current_revision IS NULL THEN
            IF p->>'reversal_of' IS NOT NULL THEN RAISE EXCEPTION 'Invalid reversal request' USING ERRCODE='22023'; END IF;
            PERFORM post_transaction(uid,p);
          ELSIF p->>'occurrence' IS NOT NULL AND old - 'created_at' = p - 'created_at' THEN
            SELECT min(e.cursor) INTO old_cursor FROM sync_events e WHERE e.user_id=uid AND e.mutation->>'entity'='transaction'
              AND e.mutation->>'entityId'=eid::text;
            responses := responses || jsonb_build_array(jsonb_build_object('id',mid,'status','accepted','cursor',old_cursor::text));
            CONTINUE;
          END IF;
        WHEN 'revision' THEN
          SELECT t.data,t.revision,t.book_id INTO old,current_revision,scope FROM transactions t WHERE t.user_id=uid AND t.id=eid;
          IF current_revision=1 AND base=1 THEN
            IF scope IS DISTINCT FROM bid OR old->>'operation'='opening'
              OR old->>'reversal_of' IS NOT NULL OR (p->'reversal'->>'reversal_of')::uuid IS DISTINCT FROM eid THEN
              RAISE EXCEPTION 'Invalid revision' USING ERRCODE='22023';
            END IF;
            PERFORM post_transaction(uid,p->'reversal');
            replacement := (p->>'replacement_id')::uuid;
            IF replacement IS NOT NULL THEN
              IF (p->'replacement'->>'id')::uuid IS DISTINCT FROM replacement OR
                (p->'replacement'->>'book_id')::uuid IS DISTINCT FROM bid OR
                (p->'replacement'->>'source_id') IS DISTINCT FROM old->>'source_id' OR
                (p->'replacement'->>'operation') IS DISTINCT FROM old->>'operation' OR
                p->'replacement'->>'reversal_of' IS NOT NULL THEN
                RAISE EXCEPTION 'Invalid replacement' USING ERRCODE='22023';
              END IF;
              PERFORM post_transaction(uid,p->'replacement');
            ELSIF p->'replacement' IS DISTINCT FROM 'null'::jsonb THEN
              RAISE EXCEPTION 'Unexpected replacement' USING ERRCODE='22023';
            END IF;
            UPDATE transactions SET revision=2,replaced_by=replacement WHERE user_id=uid AND id=eid;
          END IF;
        ELSE RAISE EXCEPTION 'Invalid entity' USING ERRCODE='22023';
      END CASE;

      IF coalesce(current_revision,0)<>base OR (entity IN ('transaction','book') AND base<>0)
        OR (entity='revision' AND base<>1) THEN
        RETURN responses || jsonb_build_array(jsonb_build_object('id',mid,'status','conflict',
          'current',old,'revision',coalesce(current_revision,0)));
      END IF;

      UPDATE users SET cursor=cursor+1 WHERE id=uid RETURNING cursor INTO next_cursor;
      INSERT INTO sync_events(user_id,cursor,mutation_id,device_id,mutation) VALUES(uid,next_cursor,mid,did,m);
      responses := responses || jsonb_build_array(jsonb_build_object('id',mid,'status','accepted','cursor',next_cursor::text));
    EXCEPTION WHEN data_exception OR integrity_constraint_violation OR no_data_found THEN
      RETURN responses || jsonb_build_array(jsonb_build_object('id',mid,'status','invalid'));
    END;
  END LOOP;
  RETURN responses;
END;
$$;

CREATE FUNCTION sync_pull(uid uuid, did uuid, after_cursor bigint, page_size integer) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = moneyflow, pg_catalog AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('cursor',c.cursor::text,'mutation',c.mutation) ORDER BY c.cursor),'[]')
  FROM (
    SELECT e.cursor,e.mutation FROM sync_events e
    WHERE e.user_id=uid AND e.cursor>after_cursor AND EXISTS (
      SELECT 1 FROM devices d WHERE d.user_id=uid AND d.id=did AND d.revoked_at IS NULL AND d.expires_at>statement_timestamp()
    )
    ORDER BY e.cursor LIMIT least(page_size,101)
  ) c;
$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA moneyflow FROM PUBLIC;
