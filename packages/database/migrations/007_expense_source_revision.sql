SET search_path = moneyflow, pg_catalog;

-- Permit funding corrections for ordinary expenses, preserving immutable revisions.
CREATE OR REPLACE FUNCTION sync_push_impl(uid uuid, did uuid, mutations jsonb, debt_scope uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = moneyflow, pg_catalog AS $$
DECLARE m jsonb; p jsonb; old jsonb; responses jsonb := '[]'; entity text;
  current_revision integer; mid uuid; eid uuid; bid uuid; base integer;
  before_batch bigint; balance_before numeric; balance_after numeric; child_result jsonb; batch_ids uuid[];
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
        WHEN 'debt_batch' THEN
          IF debt_scope IS NOT NULL OR base<>0 OR
            jsonb_array_length(p->'mutations') NOT BETWEEN 1 AND 30 THEN
            RAISE EXCEPTION 'Invalid debt batch' USING ERRCODE='22023';
          END IF;
          SELECT array_agg((child->>'id')::uuid) INTO batch_ids
            FROM jsonb_array_elements(p->'mutations') c(child);
          IF mid=ANY(batch_ids) OR cardinality(batch_ids) <>
            (SELECT count(DISTINCT child) FROM unnest(batch_ids) c(child)) OR
            EXISTS (SELECT 1 FROM sync_events WHERE user_id=uid AND mutation_id=ANY(batch_ids)) THEN
            RAISE EXCEPTION 'Reused child mutation' USING ERRCODE='22023';
          END IF;
          SELECT debt_balance(uid,eid) INTO balance_before;
          SELECT cursor INTO before_batch FROM users WHERE id=uid;
          child_result := sync_push_impl(uid,did,p->'mutations',eid)->-1;
          IF child_result->>'status' <> 'accepted' THEN
            RAISE EXCEPTION 'Debt batch rejected' USING ERRCODE='MF001';
          END IF;
          IF NOT EXISTS (SELECT 1 FROM accounts WHERE user_id=uid AND id=eid
            AND kind IN ('payable','receivable','card')) THEN
            RAISE EXCEPTION 'Invalid debt scope' USING ERRCODE='22023';
          END IF;
          SELECT debt_balance(uid,eid) INTO balance_after;
          IF (balance_after<0 AND balance_after<>balance_before) OR (
            SELECT count(*) FROM transactions
            WHERE user_id=uid AND data->>'source_id'=eid::text AND data->>'operation'='opening'
              AND reversal_of IS NULL AND revision=1
          )>1 THEN
            RAISE EXCEPTION 'Invalid debt balance or opening' USING ERRCODE='22023';
          END IF;
          DELETE FROM sync_events WHERE user_id=uid AND mutation_id=ANY(batch_ids);
          UPDATE users SET cursor=before_batch WHERE id=uid;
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
            IF scope IS DISTINCT FROM bid OR (old->>'operation'='opening' AND (
                debt_scope IS DISTINCT FROM (old->>'source_id')::uuid OR NOT EXISTS (
                  SELECT 1 FROM accounts WHERE user_id=uid AND id=debt_scope
                    AND kind IN ('payable','receivable','card')
                )
              ))
              OR old->>'reversal_of' IS NOT NULL OR (p->'reversal'->>'reversal_of')::uuid IS DISTINCT FROM eid THEN
              RAISE EXCEPTION 'Invalid revision' USING ERRCODE='22023';
            END IF;
            PERFORM post_transaction(uid,p->'reversal');
            replacement := (p->>'replacement_id')::uuid;
            IF replacement IS NOT NULL THEN
              IF (p->'replacement'->>'id')::uuid IS DISTINCT FROM replacement OR
                (p->'replacement'->>'book_id')::uuid IS DISTINCT FROM bid OR
                ((p->'replacement'->>'source_id') IS DISTINCT FROM old->>'source_id' AND (
                  old->>'operation' IS DISTINCT FROM 'expense' OR
                  coalesce((old->>'input')::jsonb->'cardPlan','null'::jsonb) <> 'null'::jsonb OR
                  NOT EXISTS (
                    SELECT 1 FROM accounts a WHERE a.user_id=uid AND a.book_id=bid
                      AND a.id=(p->'replacement'->>'source_id')::uuid
                      AND a.kind IN ('cash','bank','wallet','savings','investment','custom','card')
                      AND a.data->>'archived'='0' AND a.data->>'icon'<>'__deleted__'
                  )
                )) OR
                (p->'replacement'->>'operation') IS DISTINCT FROM old->>'operation' OR
                p->'replacement'->>'reversal_of' IS NOT NULL OR
                (old->>'operation'='opening' AND
                  p->'replacement'->>'business_date' IS DISTINCT FROM old->>'business_date') THEN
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
    EXCEPTION WHEN SQLSTATE 'MF001' THEN
      RETURN responses || jsonb_build_array(child_result || jsonb_build_object('id',mid));
    WHEN data_exception OR integrity_constraint_violation OR no_data_found THEN
      RETURN responses || jsonb_build_array(jsonb_build_object('id',mid,'status','invalid'));
    END;
  END LOOP;
  RETURN responses;
END;
$$;

