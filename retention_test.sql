-- retention_test.sql
-- Test for TimeQL History Retention Policies

-- 0. Dependencies
CREATE EXTENSION IF NOT EXISTS hstore;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 1. Setup Table
DROP TABLE IF EXISTS public.short_lived CASCADE;
CREATE TABLE public.short_lived (
    id SERIAL PRIMARY KEY,
    msg TEXT
);

-- 2. Setup History with 5-second retention
SELECT 'Setting up 1-second retention policy...' as status;
SELECT timeql.create_history_table('public', 'short_lived', '1 second'::interval);
SELECT timeql.enable_temporal('public', 'short_lived');

-- 3. Create history
INSERT INTO short_lived (msg) VALUES ('Initial');
UPDATE short_lived SET msg = 'Updated once';
UPDATE short_lived SET msg = 'Updated twice';

SELECT count(*) as initial_history_count FROM short_lived_history;

-- 4. Wait for it to expire
SELECT 'Waiting 2 seconds for history to expire...' as status;
SELECT pg_sleep(2);

-- 5. Create a new version (should not expire immediately)
UPDATE short_lived SET msg = 'Current Version';

-- 6. Purge
SELECT 'Running history purge...' as status;
SELECT timeql.purge_all_history();

-- 7. Verification
SELECT count(*) as final_history_count FROM short_lived_history;
SELECT msg, version, upper(valid_period) as expires_at FROM short_lived_history;

SELECT 'RETENTION TEST COMPLETE' as status;
