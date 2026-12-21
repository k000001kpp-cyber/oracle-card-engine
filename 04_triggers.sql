CREATE OR REPLACE TRIGGER trg_card_status_audit
AFTER UPDATE OF card_status ON card_accounts
FOR EACH ROW
WHEN (OLD.card_status <> NEW.card_status)
BEGIN
    INSERT INTO card_status_audit (card_id, old_status, new_status, changed_by)
    VALUES (:NEW.card_id, :OLD.card_status, :NEW.card_status, USER);
END;
/
