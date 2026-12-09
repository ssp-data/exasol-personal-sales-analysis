-- A stand-in for an operational CRM: the customer master, living in PostgreSQL.
--
-- The orders CSV knows a customer only by number. Where each customer came
-- from, and whether they joined the loyalty programme, sits in this other
-- system. Exasol does not copy it: `make federate` connects this database as a
-- virtual schema (VS_CRM), and every query reads it live.
--
-- Runs once, when the container starts with an empty data directory.
-- Deterministic, so every reader gets the same numbers.

CREATE TABLE customers (
    customer_id          INTEGER PRIMARY KEY,
    acquisition_channel  VARCHAR(20) NOT NULL,
    signup_date          DATE        NOT NULL,
    loyalty_member       BOOLEAN     NOT NULL
);

COMMENT ON TABLE  customers                     IS 'CRM customer master, one row per customer. Same customer_id as the orders.';
COMMENT ON COLUMN customers.acquisition_channel IS 'How the customer first found the shop: Organic, Paid Search, Social, Referral, Email';
COMMENT ON COLUMN customers.signup_date         IS 'Date the customer account was created';
COMMENT ON COLUMN customers.loyalty_member      IS 'Member of the loyalty programme';

-- The orders use customer ids 1000-1999.
INSERT INTO customers
SELECT id,
       CASE WHEN (id * 7919) % 100 < 35 THEN 'Organic'
            WHEN (id * 7919) % 100 < 60 THEN 'Paid Search'
            WHEN (id * 7919) % 100 < 75 THEN 'Social'
            WHEN (id * 7919) % 100 < 90 THEN 'Referral'
            ELSE 'Email' END,
       DATE '2021-01-01' + (id * 37) % 365,
       (id * 13) % 10 < 3
FROM generate_series(1000, 1999) AS id;
