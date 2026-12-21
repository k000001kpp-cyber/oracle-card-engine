CREATE OR REPLACE PACKAGE pkg_card_engine AS
    FUNCTION fn_check_card_eligibility(
        p_card_id IN NUMBER,
        p_amount  IN NUMBER
    ) RETURN VARCHAR2;

    PROCEDURE sp_authorize_txn(
        p_idempotency_key IN  VARCHAR2,
        p_card_id         IN  NUMBER,
        p_merchant_code   IN  VARCHAR2,
        p_amount          IN  NUMBER,
        o_status          OUT VARCHAR2,
        o_auth_id         OUT NUMBER
    );

    PROCEDURE sp_reverse_auth(
        p_auth_id IN NUMBER
    );

    PROCEDURE sp_settle_batch(
        p_batch_id IN VARCHAR2
    );
END pkg_card_engine;
/

CREATE OR REPLACE PACKAGE BODY pkg_card_engine AS

    FUNCTION fn_check_card_eligibility(
        p_card_id IN NUMBER,
        p_amount  IN NUMBER
    ) RETURN VARCHAR2 IS
        v_status     card_accounts.card_status%TYPE;
        v_expiry     card_accounts.expiry_date%TYPE;
        v_limit      card_accounts.daily_limit%TYPE;
        v_available  card_accounts.available_balance%TYPE;
        v_daily_used NUMBER(14,2);
    BEGIN
        SELECT card_status, expiry_date, daily_limit, available_balance
          INTO v_status, v_expiry, v_limit, v_available
          FROM card_accounts
         WHERE card_id = p_card_id;

        IF v_status <> 'ACTIVE' THEN
            RETURN 'CARD_' || v_status;
        ELSIF v_expiry < TRUNC(SYSDATE) THEN
            RETURN 'CARD_EXPIRED';
        ELSIF p_amount > v_available THEN
            RETURN 'INSUFFICIENT_FUNDS';
        END IF;

        SELECT NVL(SUM(auth_amount), 0)
          INTO v_daily_used
          FROM card_auth_holds
         WHERE card_id = p_card_id
           AND txn_ts >= TRUNC(SYSTIMESTAMP)
           AND auth_status IN ('APPROVED', 'CAPTURED');

        IF (v_daily_used + p_amount) > v_limit THEN
            RETURN 'DAILY_LIMIT_EXCEEDED';
        END IF;

        RETURN 'OK';
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RETURN 'CARD_NOT_FOUND';
    END fn_check_card_eligibility;

    PROCEDURE sp_authorize_txn(
        p_idempotency_key IN  VARCHAR2,
        p_card_id         IN  NUMBER,
        p_merchant_code   IN  VARCHAR2,
        p_amount          IN  NUMBER,
        o_status          OUT VARCHAR2,
        o_auth_id         OUT NUMBER
    ) IS
        v_check  VARCHAR2(32);
        v_dummy  NUMBER;
    BEGIN
        BEGIN
            SELECT auth_id, auth_status
              INTO o_auth_id, o_status
              FROM card_auth_holds
             WHERE idempotency_key = p_idempotency_key;

            pkg_rca_logger.sp_log_error(
                'sp_authorize_txn', 'DUPLICATE_AUTH', p_idempotency_key,
                'Idempotent replay returned existing auth_id=' || o_auth_id
            );
            RETURN;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                NULL;
        END;

        SELECT card_id
          INTO v_dummy
          FROM card_accounts
         WHERE card_id = p_card_id
           FOR UPDATE;

        v_check := fn_check_card_eligibility(p_card_id, p_amount);

        IF v_check <> 'OK' THEN
            INSERT INTO card_auth_holds (
                idempotency_key, card_id, merchant_code, auth_amount, auth_status, expires_at
            ) VALUES (
                p_idempotency_key, p_card_id, p_merchant_code, p_amount, 'DECLINED', SYSTIMESTAMP
            )
            RETURNING auth_id INTO o_auth_id;

            o_status := v_check;
            COMMIT;
            RETURN;
        END IF;

        UPDATE card_accounts
           SET available_balance = available_balance - p_amount,
               hold_amount       = hold_amount + p_amount,
               updated_at        = SYSTIMESTAMP
         WHERE card_id = p_card_id;

        INSERT INTO card_auth_holds (
            idempotency_key, card_id, merchant_code, auth_amount, auth_status, expires_at
        ) VALUES (
            p_idempotency_key, p_card_id, p_merchant_code, p_amount, 'APPROVED',
            SYSTIMESTAMP + INTERVAL '72' HOUR
        )
        RETURNING auth_id INTO o_auth_id;

        o_status := 'APPROVED';
        COMMIT;
    END sp_authorize_txn;

    PROCEDURE sp_reverse_auth(
        p_auth_id IN NUMBER
    ) IS
        v_card_id NUMBER;
        v_amount  NUMBER(14,2);
        v_status  VARCHAR2(15);
    BEGIN
        SELECT card_id, auth_amount, auth_status
          INTO v_card_id, v_amount, v_status
          FROM card_auth_holds
         WHERE auth_id = p_auth_id
           FOR UPDATE;

        IF v_status <> 'APPROVED' THEN
            pkg_rca_logger.sp_log_error(
                'sp_reverse_auth', 'INVALID_STATE', TO_CHAR(p_auth_id),
                'Cannot reverse hold in status ' || v_status
            );
            ROLLBACK;
            RETURN;
        END IF;

        UPDATE card_accounts
           SET available_balance = available_balance + v_amount,
               hold_amount       = hold_amount - v_amount,
               updated_at        = SYSTIMESTAMP
         WHERE card_id = v_card_id;

        UPDATE card_auth_holds
           SET auth_status = 'REVERSED'
         WHERE auth_id = p_auth_id;

        COMMIT;
    END sp_reverse_auth;

    PROCEDURE sp_settle_batch(
        p_batch_id IN VARCHAR2
    ) IS
        CURSOR c_lines IS
            SELECT line_id, idempotency_key, settled_amount
              FROM settlement_batch_lines
             WHERE batch_id = p_batch_id
               AND match_status = 'PENDING';

        TYPE t_lines IS TABLE OF c_lines%ROWTYPE;
        v_rows t_lines;

        v_auth_id     NUMBER;
        v_card_id     NUMBER;
        v_auth_amount NUMBER(14,2);
        v_auth_status VARCHAR2(15);
    BEGIN
        OPEN c_lines;
        LOOP
            FETCH c_lines BULK COLLECT INTO v_rows LIMIT 500;
            EXIT WHEN v_rows.COUNT = 0;

            FOR i IN 1 .. v_rows.COUNT LOOP
                BEGIN
                    SELECT auth_id, card_id, auth_amount, auth_status
                      INTO v_auth_id, v_card_id, v_auth_amount, v_auth_status
                      FROM card_auth_holds
                     WHERE idempotency_key = v_rows(i).idempotency_key
                       FOR UPDATE;

                    IF v_auth_status <> 'APPROVED' THEN
                        UPDATE settlement_batch_lines
                           SET match_status = 'EXCEPTION'
                         WHERE line_id = v_rows(i).line_id;
                        pkg_rca_logger.sp_log_error(
                            'sp_settle_batch', 'AUTH_NOT_OPEN',
                            v_rows(i).idempotency_key, 'Status=' || v_auth_status
                        );
                    ELSIF v_rows(i).settled_amount <> v_auth_amount THEN
                        UPDATE settlement_batch_lines
                           SET match_status = 'EXCEPTION'
                         WHERE line_id = v_rows(i).line_id;
                        pkg_rca_logger.sp_log_error(
                            'sp_settle_batch', 'AMOUNT_MISMATCH',
                            v_rows(i).idempotency_key,
                            'Auth=' || v_auth_amount || ', Settled=' || v_rows(i).settled_amount
                        );
                    ELSE
                        UPDATE card_accounts
                           SET hold_amount = hold_amount - v_auth_amount,
                               updated_at  = SYSTIMESTAMP
                         WHERE card_id = v_card_id;

                        UPDATE card_auth_holds
                           SET auth_status = 'CAPTURED'
                         WHERE auth_id = v_auth_id;

                        INSERT INTO card_ledger_entries (card_id, auth_id, entry_type, amount)
                        VALUES (v_card_id, v_auth_id, 'DEBIT', v_rows(i).settled_amount);

                        UPDATE settlement_batch_lines
                           SET match_status = 'SETTLED'
                         WHERE line_id = v_rows(i).line_id;
                    END IF;
                EXCEPTION
                    WHEN NO_DATA_FOUND THEN
                        UPDATE settlement_batch_lines
                           SET match_status = 'EXCEPTION'
                         WHERE line_id = v_rows(i).line_id;
                        pkg_rca_logger.sp_log_error(
                            'sp_settle_batch', 'ORPHAN_SETTLEMENT',
                            v_rows(i).idempotency_key, 'No matching authorization'
                        );
                END;
            END LOOP;
            COMMIT;
        END LOOP;
        CLOSE c_lines;
    END sp_settle_batch;

END pkg_card_engine;
/
