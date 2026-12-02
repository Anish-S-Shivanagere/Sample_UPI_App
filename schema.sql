-- Sample UPI : run this whole file in pgAdmin's Query Tool
-- (first create an empty database called sample_upi and connect to it)

DROP TABLE IF EXISTS log;
DROP TABLE IF EXISTS balance;
DROP TABLE IF EXISTS bank;
DROP TABLE IF EXISTS users;
DROP FUNCTION IF EXISTS check_daily_limit();

-- ---------- TABLES ----------
CREATE TABLE users (
    user_id  SERIAL PRIMARY KEY,
    name     VARCHAR(60) NOT NULL,
    dob      DATE NOT NULL
);

-- one row = one bank account of a user (bank_id identifies that account)
CREATE TABLE bank (
    bank_id    SERIAL PRIMARY KEY,
    user_id    INT NOT NULL REFERENCES users(user_id),
    bank_name  VARCHAR(40) NOT NULL,
    UNIQUE (user_id, bank_name)
);

CREATE TABLE balance (
    bank_id      INT PRIMARY KEY REFERENCES bank(bank_id),
    user_id      INT NOT NULL REFERENCES users(user_id),
    balance_amt  NUMERIC(12,2) NOT NULL CHECK (balance_amt >= 0)   -- can never go negative
);

CREATE TABLE log (
    log_id        SERIAL PRIMARY KEY,
    bank_id       INT NOT NULL,                 -- the account whose balance changed
    user_id       INT NOT NULL,
    txn_type      VARCHAR(10) NOT NULL CHECK (txn_type IN ('PAY','RECEIVE')),
    amount        NUMERIC(12,2) NOT NULL,
    balance_after NUMERIC(12,2) NOT NULL,
    peer_bank_id  INT,                          -- the other account in the transfer
    txn_time      TIMESTAMP NOT NULL DEFAULT now()      -- date + time
);

-- ---------- TRIGGER 1: daily outgoing limit (BEFORE the balance changes) ----------
CREATE OR REPLACE FUNCTION check_daily_outgoing_limit() RETURNS trigger AS $$
DECLARE
    sent_today NUMERIC;
BEGIN
    IF NEW.balance_amt < OLD.balance_amt THEN          -- money is going out
        SELECT COALESCE(SUM(amount), 0) INTO sent_today
        FROM log
        WHERE bank_id = NEW.bank_id
          AND txn_type = 'PAY'
          AND txn_time::date = CURRENT_DATE;

        IF sent_today + (OLD.balance_amt - NEW.balance_amt) > 50000 THEN
            RAISE EXCEPTION 'Daily outgoing limit of Rs.50,000 exceeded. You can still send Rs.% today',
                            ROUND(50000 - sent_today, 2);
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER daily_outgoing_limit_trigger
BEFORE UPDATE OF balance_amt ON balance
FOR EACH ROW EXECUTE FUNCTION check_daily_outgoing_limit();

-- ---------- TRIGGER 2: write every balance change into log (AFTER it changes) ----------
CREATE OR REPLACE FUNCTION write_log() RETURNS trigger AS $$
BEGIN
    INSERT INTO log (bank_id, user_id, txn_type, amount, balance_after, peer_bank_id)
    VALUES (NEW.bank_id,
            NEW.user_id,
            CASE WHEN NEW.balance_amt > OLD.balance_amt THEN 'RECEIVE' ELSE 'PAY' END,
            ABS(NEW.balance_amt - OLD.balance_amt),
            NEW.balance_amt,
            NULLIF(current_setting('upi.peer_bank', true), '')::int);  -- set by transfer_money()
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER log_trigger
AFTER UPDATE OF balance_amt ON balance
FOR EACH ROW
WHEN (OLD.balance_amt IS DISTINCT FROM NEW.balance_amt)
EXECUTE FUNCTION write_log();

-- ---------- TRANSFER: debit sender + credit recipient's default account atomically ----------
-- The recipient's lowest bank_id is the default account. If anything fails, both updates roll back.
CREATE OR REPLACE FUNCTION transfer_money(p_from_bank INT, p_to_user INT, p_amount NUMERIC)
RETURNS NUMERIC AS $$
DECLARE
    from_user INT;
    to_bank   INT;
    sent_today NUMERIC;
    new_bal   NUMERIC;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Amount must be greater than zero';
    END IF;

    SELECT user_id INTO from_user FROM bank WHERE bank_id = p_from_bank;
    IF from_user IS NULL THEN
        RAISE EXCEPTION 'Account not found';
    END IF;
    SELECT bank_id INTO to_bank
    FROM bank
    WHERE user_id = p_to_user
    ORDER BY bank_id
    LIMIT 1;
    IF to_bank IS NULL THEN
        RAISE EXCEPTION 'Recipient has no bank account';
    END IF;
    IF from_user = p_to_user THEN
        RAISE EXCEPTION 'Choose a different user to pay';
    END IF;

    -- Lock the sender row before reading today's total so simultaneous payments
    -- from this account cannot exceed the daily cap.
    PERFORM 1 FROM balance WHERE bank_id = p_from_bank FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Account not found';
    END IF;
    SELECT COALESCE(SUM(amount), 0) INTO sent_today
    FROM log
    WHERE bank_id = p_from_bank
      AND txn_type = 'PAY'
      AND txn_time::date = CURRENT_DATE;
    IF sent_today + p_amount > 50000 THEN
        RAISE EXCEPTION 'Daily outgoing limit of Rs.50,000 exceeded. You can still send Rs.% today',
                        ROUND(50000 - sent_today, 2);
    END IF;

    -- 1) debit the sender (refused if the balance is too low)
    PERFORM set_config('upi.peer_bank', to_bank::text, true);
    UPDATE balance SET balance_amt = balance_amt - p_amount
    WHERE bank_id = p_from_bank AND balance_amt >= p_amount
    RETURNING balance_amt INTO new_bal;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Insufficient balance';
    END IF;

    -- 2) credit the recipient's default account; receiving has no daily cap
    PERFORM set_config('upi.peer_bank', p_from_bank::text, true);
    UPDATE balance SET balance_amt = balance_amt + p_amount WHERE bank_id = to_bank;

    PERFORM set_config('upi.peer_bank', '', true);
    RETURN new_bal;
END;
$$ LANGUAGE plpgsql;

-- ---------- SEED DATA ----------
INSERT INTO users (name, dob) VALUES
    ('Aarav Sharma',   '1998-04-12'),
    ('Priya Nair',     '2000-09-23'),
    ('Rohan Mehta',    '1995-01-30'),
    ('Ananya Iyer',    '2002-06-17'),
    ('Karthik Reddy',  '1997-11-05'),
    ('Sneha Kulkarni', '1999-03-08'),
    ('Vikram Singh',   '1994-12-19'),
    ('Meera Pillai',   '2001-07-26'),
    ('Arjun Das',      '1996-02-14'),
    ('Diya Kapoor',    '2003-10-01');

-- Every user gets a random number (1-4) of distinct random bank accounts
WITH user_account_counts AS MATERIALIZED (
    SELECT user_id, (1 + floor(random() * 4))::int AS account_count
    FROM users
), randomized_banks AS (
    SELECT u.user_id,
           b.bank_name,
           u.account_count,
           row_number() OVER (PARTITION BY u.user_id ORDER BY random()) AS bank_order
    FROM user_account_counts u
    CROSS JOIN unnest(ARRAY['SBI', 'HDFC Bank', 'ICICI Bank', 'Axis Bank']) AS b(bank_name)
)
INSERT INTO bank (user_id, bank_name)
SELECT user_id, bank_name
FROM randomized_banks
WHERE bank_order <= account_count;

-- Random opening balance from Rs.5,000 through Rs.1,50,000 for every account
INSERT INTO balance (bank_id, user_id, balance_amt)
SELECT bank_id, user_id, (5000 + floor(random() * 145001))::numeric
FROM bank;
