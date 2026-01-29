-- load_test.sql
-- Stress test for TimeQL Standalone
-- Purpose: Verify performance and correctness under high-volume operations.

-- 1. Setup Table
DROP TABLE IF EXISTS public.heavy_table CASCADE;
CREATE TABLE public.heavy_table (
    id SERIAL PRIMARY KEY,
    data TEXT,
    val NUMERIC,
    created_at TIMESTAMP WITHOUT TIME ZONE DEFAULT (NOW() AT TIME ZONE 'UTC')
);

-- 2. Enable Temporal Tracking
SELECT timeql.create_history_table('public', 'heavy_table');
SELECT timeql.enable_temporal('public', 'heavy_table');

-- 3. Bulk Insert (10,000 rows)
SELECT 'Starting bulk insert of 10,000 rows...' as status;
INSERT INTO heavy_table (data, val)
SELECT 
    'Sample data ' || i,
    (random() * 1000)::numeric
FROM generate_series(1, 10000) i;

-- Capture timestamp after insert
SELECT (NOW() AT TIME ZONE 'UTC') as ts_after_insert \gset

-- 4. Bulk Update (Change every row to version 2)
SELECT 'Starting bulk update of 10,000 rows (Version 2)...' as status;
UPDATE heavy_table SET val = val * 1.1;

-- Capture timestamp after first update
SELECT (NOW() AT TIME ZONE 'UTC') as ts_after_update1 \gset

-- 5. Random Updates (Simulate scattered changes)
SELECT 'Starting random updates on 5,000 rows (Version 3)...' as status;
UPDATE heavy_table SET val = val + 100 
WHERE id % 2 = 0;

-- 6. Bulk Delete (Remove 2,000 rows)
SELECT 'Starting bulk delete of 2,000 rows...' as status;
DELETE FROM heavy_table WHERE id <= 2000;

-- 7. Performance Benchmarking
SELECT 'Performance: Point-in-time query at ts_after_insert...' as benchmark;
EXPLAIN ANALYZE
SELECT count(*) FROM timeql.tql_at('heavy_table', :'ts_after_insert') t(id int, data text, val numeric, created_at timestamp, valid_period tsrange, version int, operation varchar);

SELECT 'Performance: History search for a specific hot row (id=5000)...' as benchmark;
EXPLAIN ANALYZE
SELECT * FROM heavy_table_history WHERE id = 5000 ORDER BY version DESC;

-- 8. Integrity Check
SELECT 'Final count check...' as integrity;
SELECT 
    (SELECT count(*) FROM heavy_table) as current_rows,
    (SELECT count(*) FROM heavy_table_history) as total_history_versions,
    (SELECT count(*) FROM heavy_table_history WHERE operation = 'DELETE') as deleted_record_history;

SELECT 'STRESS TEST COMPLETE' as status;
