-- Provision moneyflow_runtime as a SQL LOGIN with no inherited Neon roles.
GRANT USAGE ON SCHEMA moneyflow TO moneyflow_runtime;
GRANT EXECUTE ON FUNCTION
  moneyflow.create_session(text,uuid,text,text),
  moneyflow.authenticate(text),
  moneyflow.list_devices(uuid),
  moneyflow.revoke_device(uuid,uuid),
  moneyflow.check_rate(text,integer,integer),
  moneyflow.sync_push(uuid,uuid,jsonb),
  moneyflow.sync_pull(uuid,uuid,bigint,integer),
  moneyflow.effective_transaction(uuid,uuid,uuid)
TO moneyflow_runtime;
