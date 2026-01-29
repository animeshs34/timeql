-- test_extension.sql

-- Enable extension dependencies
CREATE EXTENSION IF NOT EXISTS "hstore";
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- Enable extension
CREATE EXTENSION IF NOT EXISTS "timeql";

-- Step 1: Create production-like table
DROP TABLE IF EXISTS public.users CASCADE;
CREATE TABLE public.users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  email TEXT,
  balance NUMERIC DEFAULT 0,
  created_at TIMESTAMP WITHOUT TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC')
);

-- Step 2: Setup temporal tracking
SELECT timeql.create_history_table('public', 'users');
SELECT timeql.enable_temporal('public', 'users');

-- Step 3: Insert data
INSERT INTO users (name, email, balance) VALUES
  ('Alice', 'alice@example.com', 1000),
  ('Bob', 'bob@example.com', 500);

SELECT pg_sleep(1);

-- Step 4: Make changes
UPDATE users SET balance = 1200 WHERE name = 'Alice';
SELECT pg_sleep(1);
UPDATE users SET email = 'alice.new@example.com' WHERE name = 'Alice';
SELECT pg_sleep(1);
DELETE FROM users WHERE name = 'Bob';

-- Step 5: Test Custom TQL Syntax

-- Search by point in time (using tql_at)
SELECT 'Alice state 2 seconds ago (using tql_at):' as label;
SELECT * FROM timeql.tql_at('public.users', (NOW() AT TIME ZONE 'UTC' - INTERVAL '2 seconds')::timestamp)
AS t(id UUID, name TEXT, email TEXT, balance NUMERIC, created_at TIMESTAMP, valid_period TSRANGE, version INTEGER, operation VARCHAR);

-- Search for all changes within a time range (using tql_between)
SELECT 'All changes to Alice in the last 10 seconds (using tql_between):' as label;
SELECT * FROM timeql.tql_between('public.users', (NOW() AT TIME ZONE 'UTC' - INTERVAL '10 seconds')::timestamp, (NOW() AT TIME ZONE 'UTC')::timestamp)
AS t(id UUID, name TEXT, email TEXT, balance NUMERIC, created_at TIMESTAMP, valid_period TSRANGE, version INTEGER, operation VARCHAR);


-- Step 6: Test Restoration
SELECT 'Restoring Alice to state 1.5 seconds ago...' as label;
SELECT timeql.restore_at('public.users', (SELECT id FROM users WHERE name = 'Alice'), (NOW() AT TIME ZONE 'UTC' - INTERVAL '1.5 seconds')::TIMESTAMP);

SELECT 'Alice after restore:' as label;
SELECT * FROM users WHERE name = 'Alice';

-- Step 7: Test Production Safety (Disable tracking)
SELECT timeql.disable_temporal('public', 'users');
UPDATE users SET balance = 9999 WHERE name = 'Alice';

SELECT 'Confirming no new history was recorded during Alice balance jump:' as label;
SELECT version, balance, valid_period FROM users_history WHERE name = 'Alice' ORDER BY version DESC;
