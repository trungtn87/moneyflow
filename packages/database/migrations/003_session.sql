SET search_path=moneyflow,pg_catalog;

CREATE FUNCTION create_session(subject_id text, device_id uuid, device_name text, digest text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=moneyflow,pg_catalog AS $$
DECLARE uid uuid;
BEGIN
  INSERT INTO users(subject) VALUES(subject_id) ON CONFLICT(subject) DO UPDATE SET subject=excluded.subject
    RETURNING id INTO uid;
  INSERT INTO devices(user_id,id,name,token_hash,expires_at)
    VALUES(uid,device_id,device_name,digest,statement_timestamp()+interval '30 days')
    ON CONFLICT(user_id,id) DO UPDATE SET name=excluded.name,token_hash=excluded.token_hash,
      expires_at=excluded.expires_at,last_seen_at=statement_timestamp(),revoked_at=NULL;
  RETURN uid;
END;
$$;

CREATE FUNCTION authenticate(digest text) RETURNS TABLE (user_id uuid,id uuid)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path=moneyflow,pg_catalog AS $$
  SELECT d.user_id,d.id FROM devices d
    WHERE d.token_hash=digest AND d.revoked_at IS NULL AND d.expires_at>statement_timestamp();
$$;

CREATE FUNCTION list_devices(uid uuid) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER STABLE SET search_path=moneyflow,pg_catalog AS $$
  SELECT coalesce(jsonb_agg(to_jsonb(d)-'token_hash'-'user_id' ORDER BY d.last_seen_at DESC),'[]')
    FROM devices d WHERE d.user_id=uid;
$$;

CREATE FUNCTION revoke_device(uid uuid,did uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path=moneyflow,pg_catalog AS $$
  UPDATE devices SET revoked_at=statement_timestamp() WHERE user_id=uid AND id=did;
$$;

CREATE FUNCTION check_rate(rate_key text, max_count integer, width_seconds integer) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=moneyflow,pg_catalog AS $$
DECLARE bucket timestamptz := to_timestamp(floor(extract(epoch from statement_timestamp())/width_seconds)*width_seconds);
  hit integer;
BEGIN
  INSERT INTO rate_limits(key,window_at,count) VALUES(rate_key,bucket,1)
    ON CONFLICT(key,window_at) DO UPDATE SET count=least(rate_limits.count+1,1000000)
    RETURNING count INTO hit;
  IF hit=1 THEN
    DELETE FROM rate_limits WHERE window_at < statement_timestamp()-interval '2 days';
  END IF;
  RETURN hit<=max_count;
END;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA moneyflow FROM PUBLIC;
