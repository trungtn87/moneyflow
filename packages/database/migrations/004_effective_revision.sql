SET search_path=moneyflow,pg_catalog;

CREATE FUNCTION effective_transaction(uid uuid, did uuid, tid uuid) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER STABLE SET search_path=moneyflow,pg_catalog AS $$
  WITH RECURSIVE revisions AS (
    SELECT t.id,t.data,t.replaced_by,t.revision,0 AS depth
    FROM transactions t
    WHERE t.user_id=uid AND t.id=tid AND EXISTS (
      SELECT 1 FROM devices d WHERE d.user_id=uid AND d.id=did
        AND d.revoked_at IS NULL AND d.expires_at > statement_timestamp()
    )
    UNION ALL
    SELECT t.id,t.data,t.replaced_by,t.revision,r.depth+1
    FROM revisions r JOIN transactions t ON t.user_id=uid AND t.id=r.replaced_by
  )
  SELECT CASE WHEN revision=2 THEN jsonb_build_object('state','cancelled','id',id)
    ELSE data END
  FROM revisions ORDER BY depth DESC LIMIT 1;
$$;

REVOKE EXECUTE ON FUNCTION effective_transaction(uuid,uuid,uuid) FROM PUBLIC;
