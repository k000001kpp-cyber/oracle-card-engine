SET SERVEROUTPUT ON;

BEGIN
    DELETE FROM card_ledger_entries;
    DELETE FROM card_status_audit;
    DELETE FROM settlement_batch_lines;
    DELETE FROM rca_exception_log;
    DELETE FROM card_auth_holds;
    DELETE FROM card_accounts;
    COMMIT;
END;
/

ALTER TABLE card_accounts MODIFY card_id GENERATED ALWAYS AS IDENTITY (START WITH 1);
ALTER TABLE card_auth_holds MODIFY auth_id GENERATED ALWAYS AS IDENTITY (START WITH 1);
ALTER TABLE card_ledger_entries MODIFY ledger_id GENERATED ALWAYS AS IDENTITY (START WITH 1);
ALTER TABLE card_status_audit MODIFY audit_id GENERATED ALWAYS AS IDENTITY (START WITH 1);
ALTER TABLE settlement_batch_lines MODIFY line_id GENERATED ALWAYS AS IDENTITY (START WITH 1);
ALTER TABLE rca_exception_log MODIFY exception_id GENERATED ALWAYS AS IDENTITY (START WITH 1);

INSERT INTO card_accounts (masked_pan, card_status, expiry_date, daily_limit, available_balance)
VALUES ('4111-XXXX-XXXX-1111', 'ACTIVE', ADD_MONTHS(TRUNC(SYSDATE), 24), 50000, 100000);
COMMIT;

DECLARE
    v_status  VARCHAR2(32);
    v_auth_id NUMBER;
BEGIN
    pkg_card_engine.sp_authorize_txn('TXN-001', 1, '5411', 4500, v_status, v_auth_id);
    DBMS_OUTPUT.PUT_LINE('TXN-001 first call: ' || v_status || ' auth_id=' || v_auth_id);

    pkg_card_engine.sp_authorize_txn('TXN-001', 1, '5411', 4500, v_status, v_auth_id);
    DBMS_OUTPUT.PUT_LINE('TXN-001 retry call: ' || v_status || ' auth_id=' || v_auth_id);

    pkg_card_engine.sp_authorize_txn('TXN-002', 1, '5541', 2000, v_status, v_auth_id);
    DBMS_OUTPUT.PUT_LINE('TXN-002 first call: ' || v_status || ' auth_id=' || v_auth_id);
END;
/

INSERT INTO settlement_batch_lines (batch_id, idempotency_key, settled_amount) VALUES ('BATCH-1', 'TXN-001', 4500);
INSERT INTO settlement_batch_lines (batch_id, idempotency_key, settled_amount) VALUES ('BATCH-1', 'TXN-002', 2350);
INSERT INTO settlement_batch_lines (batch_id, idempotency_key, settled_amount) VALUES ('BATCH-1', 'TXN-999', 900);
COMMIT;

BEGIN
    pkg_card_engine.sp_settle_batch('BATCH-1');
END;
/

UPDATE card_accounts SET card_status = 'BLOCKED' WHERE card_id = 1;
COMMIT;

SELECT error_code,
       COUNT(*) AS hits,
       LISTAGG(ref_key, ', ') WITHIN GROUP (ORDER BY logged_at) AS refs
  FROM rca_exception_log
 GROUP BY error_code
 ORDER BY error_code;

SELECT card_id, available_balance, hold_amount, card_status
  FROM card_accounts;

SELECT ledger_id, card_id, auth_id, entry_type, amount
  FROM card_ledger_entries;

SELECT audit_id, card_id, old_status, new_status, changed_by
  FROM card_status_audit;

EXPLAIN PLAN FOR
SELECT NVL(SUM(auth_amount), 0)
  FROM card_auth_holds
 WHERE card_id = 1
   AND txn_ts >= TRUNC(SYSTIMESTAMP)
   AND auth_status IN ('APPROVED', 'CAPTURED');

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY);
