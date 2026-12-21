CREATE TABLE card_accounts (
    card_id            NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    masked_pan         VARCHAR2(19) NOT NULL UNIQUE,
    card_status        VARCHAR2(15) NOT NULL CHECK (card_status IN ('ACTIVE','BLOCKED','EXPIRED')),
    expiry_date        DATE NOT NULL,
    daily_limit        NUMBER(14,2) NOT NULL CHECK (daily_limit > 0),
    available_balance  NUMBER(14,2) NOT NULL CHECK (available_balance >= 0),
    hold_amount        NUMBER(14,2) DEFAULT 0 NOT NULL CHECK (hold_amount >= 0),
    updated_at         TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL
);

CREATE TABLE card_status_audit (
    audit_id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    card_id      NUMBER NOT NULL REFERENCES card_accounts(card_id),
    old_status   VARCHAR2(15),
    new_status   VARCHAR2(15),
    changed_by   VARCHAR2(64) NOT NULL,
    changed_at   TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL
);

CREATE TABLE card_auth_holds (
    auth_id          NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    idempotency_key  VARCHAR2(64) NOT NULL UNIQUE,
    card_id          NUMBER NOT NULL REFERENCES card_accounts(card_id),
    merchant_code    VARCHAR2(10) NOT NULL,
    auth_amount      NUMBER(14,2) NOT NULL CHECK (auth_amount > 0),
    auth_status      VARCHAR2(15) NOT NULL CHECK (auth_status IN ('APPROVED','DECLINED','REVERSED','CAPTURED')),
    txn_ts           TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    expires_at       TIMESTAMP NOT NULL
);

CREATE INDEX idx_auth_card_ts_status
    ON card_auth_holds (card_id, txn_ts, auth_status);

CREATE TABLE card_ledger_entries (
    ledger_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    card_id      NUMBER NOT NULL REFERENCES card_accounts(card_id),
    auth_id      NUMBER REFERENCES card_auth_holds(auth_id),
    entry_type   VARCHAR2(6) NOT NULL CHECK (entry_type IN ('DEBIT','CREDIT')),
    amount       NUMBER(14,2) NOT NULL CHECK (amount > 0),
    posted_at    TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL
);

CREATE TABLE settlement_batch_lines (
    line_id          NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_id         VARCHAR2(32) NOT NULL,
    idempotency_key  VARCHAR2(64) NOT NULL,
    settled_amount   NUMBER(14,2) NOT NULL,
    match_status     VARCHAR2(20) DEFAULT 'PENDING' NOT NULL
                     CHECK (match_status IN ('PENDING','SETTLED','EXCEPTION'))
);

CREATE TABLE rca_exception_log (
    exception_id  NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_unit   VARCHAR2(64) NOT NULL,
    error_code    VARCHAR2(32) NOT NULL,
    ref_key       VARCHAR2(64),
    detail_msg    VARCHAR2(400),
    logged_at     TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL
);
