-- timeql_standalone.sql
-- TimeQL: High-Performance Temporal Tracking for PostgreSQL (Standalone version)
-- Use this script if you cannot install formal PostgreSQL extensions.
-- License: MIT

-- 0. Setup and Safety
\set ON_ERROR_STOP on
BEGIN;

-- 1. Dependencies
-- TimeQL requires hstore and uuid-ossp.
CREATE EXTENSION IF NOT EXISTS hstore;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 2. Metadata and Versioning
CREATE OR REPLACE FUNCTION timeql_version() RETURNS text AS $$
  SELECT '1.1-standalone';
$$ LANGUAGE SQL;

-- 3. Schema and History Table Management
CREATE SCHEMA IF NOT EXISTS timeql;

-- Retention policies storage
CREATE TABLE IF NOT EXISTS timeql.retention_policies (
    schema_name TEXT,
    table_name TEXT,
    retention_period INTERVAL NOT NULL,
    PRIMARY KEY (schema_name, table_name)
);

/**
 * timeql.create_history_table
 * Automatically creates a versioned history table for a given source table.
 * Uses TSRANGE and GiST for high-performance temporal indexing.
 * Optional: p_retention_period (e.g., '1 year')
 */
CREATE OR REPLACE FUNCTION timeql.create_history_table(
  p_schema TEXT,
  p_table TEXT,
  p_retention_period INTERVAL DEFAULT NULL
) RETURNS void AS $$
DECLARE
  v_history_table TEXT;
  v_columns TEXT;
  v_pk_column TEXT;
  v_full_table_name TEXT;
BEGIN
  v_history_table := p_table || '_history';
  v_full_table_name := p_schema || '.' || p_table;
  
  -- Extract Primary Key column name
  SELECT a.attname INTO v_pk_column
  FROM pg_index i
  JOIN pg_attribute a ON a.attrelid = i.indrelid
    AND a.attnum = ANY(i.indkey)
  WHERE i.indrelid = v_full_table_name::regclass
    AND i.indisprimary
  LIMIT 1;
  
  IF v_pk_column IS NULL THEN
    RAISE EXCEPTION 'Table % does not have a primary key', v_full_table_name;
  END IF;
  
  -- Generate column list from the source table
  SELECT string_agg(
    quote_ident(attname) || ' ' || format_type(atttypid, atttypmod),
    ', '
  ) INTO v_columns
  FROM pg_attribute
  WHERE attrelid = v_full_table_name::regclass
    AND attnum > 0
    AND NOT attisdropped;
  
  -- Create the history table with the TSRANGE valid_period column
  EXECUTE format(
    'CREATE TABLE IF NOT EXISTS %I.%I (
      %s,
      valid_period TSRANGE DEFAULT tsrange((NOW() AT TIME ZONE ''UTC''), NULL, ''[)''),
      version INTEGER DEFAULT 1,
      operation VARCHAR(10)
    )',
    p_schema,
    v_history_table,
    v_columns
  );

  -- Indexing for performance:
  -- GiST index on valid_period enables fast range overlap and inclusion queries.
  EXECUTE format(
    'CREATE INDEX IF NOT EXISTS %I ON %I.%I USING GIST (valid_period)', 
    v_history_table || '_period_gist', p_schema, v_history_table
  );
  
  -- B-Tree index on the Primary Key column for fast row identification.
  EXECUTE format(
    'CREATE INDEX IF NOT EXISTS %I ON %I.%I (%I)', 
    v_history_table || '_id_idx', p_schema, v_history_table, v_pk_column
  );

  -- Store retention policy if provided
  IF p_retention_period IS NOT NULL THEN
    INSERT INTO timeql.retention_policies (schema_name, table_name, retention_period)
    VALUES (p_schema, p_table, p_retention_period)
    ON CONFLICT (schema_name, table_name) DO UPDATE 
    SET retention_period = EXCLUDED.retention_period;
  END IF;
  
  RAISE NOTICE 'Created history table %.% with TSRANGE and GiST index', p_schema, v_history_table;
END;
$$ LANGUAGE plpgsql;

-- Backwards compatibility for exact 2-arg calls
CREATE OR REPLACE FUNCTION timeql.create_history_table(
  p_schema TEXT,
  p_table TEXT
) RETURNS void AS $$
BEGIN
  PERFORM timeql.create_history_table(p_schema, p_table, NULL);
END;
$$ LANGUAGE plpgsql;

-- 4. Tracking Triggers (Lightweight)

/**
 * timeql.track_insert
 * Records a new row into history table on INSERT.
 */
CREATE OR REPLACE FUNCTION timeql.track_insert() RETURNS TRIGGER AS $$
DECLARE
  v_history_table TEXT;
BEGIN
  v_history_table := TG_TABLE_NAME || '_history';
  EXECUTE format(
    'INSERT INTO %I.%I SELECT ($1).*, tsrange((NOW() AT TIME ZONE ''UTC''), NULL, ''[)''), 1, %L',
    TG_TABLE_SCHEMA, v_history_table, 'INSERT'
  ) USING NEW;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

/**
 * timeql.track_update
 * Closes the current history record and opens a new version on UPDATE.
 */
CREATE OR REPLACE FUNCTION timeql.track_update() RETURNS TRIGGER AS $$
DECLARE
  v_history_table TEXT;
  v_version INTEGER;
  v_pk_column TEXT;
  v_pk_value TEXT;
  v_now TIMESTAMP WITHOUT TIME ZONE;
BEGIN
  v_history_table := TG_TABLE_NAME || '_history';
  v_now := (NOW() AT TIME ZONE 'UTC');
  
  -- Get Primary Key
  SELECT a.attname INTO v_pk_column
  FROM pg_index i
  JOIN pg_attribute a ON a.attrelid = i.indrelid
    AND a.attnum = ANY(i.indkey)
  WHERE i.indrelid = (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME)::regclass
    AND i.indisprimary
  LIMIT 1;

  EXECUTE format('SELECT ($1).%I::text', v_pk_column) INTO v_pk_value USING NEW;
  
  -- Close the previous version range
  EXECUTE format(
    'UPDATE %I.%I SET valid_period = tsrange(lower(valid_period), $2, ''[)'') 
     WHERE %I::text = $1 AND upper_inf(valid_period) RETURNING version',
    TG_TABLE_SCHEMA, v_history_table, v_pk_column
  ) INTO v_version USING v_pk_value, v_now;
  
  -- Insert the new version
  EXECUTE format(
    'INSERT INTO %I.%I SELECT ($1).*, tsrange($2, NULL, ''[)''), $3, $4',
    TG_TABLE_SCHEMA, v_history_table
  ) USING NEW, v_now, COALESCE(v_version, 0) + 1, 'UPDATE';
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

/**
 * timeql.track_delete
 * Closes the current history record and marks it as DELETED in valid_period.
 */
CREATE OR REPLACE FUNCTION timeql.track_delete() RETURNS TRIGGER AS $$
DECLARE
  v_pk_column TEXT;
  v_pk_value TEXT;
BEGIN
  SELECT a.attname INTO v_pk_column
  FROM pg_index i
  JOIN pg_attribute a ON a.attrelid = i.indrelid
    AND a.attnum = ANY(i.indkey)
  WHERE i.indrelid = (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME)::regclass
    AND i.indisprimary
  LIMIT 1;

  EXECUTE format('SELECT ($1).%I::text', v_pk_column) INTO v_pk_value USING OLD;

  -- End the valid range
  EXECUTE format(
    'UPDATE %I.%I SET valid_period = tsrange(lower(valid_period), (NOW() AT TIME ZONE ''UTC''), ''[)''), operation = $1 
     WHERE %I::text = $2 AND upper_inf(valid_period)',
    TG_TABLE_SCHEMA, TG_TABLE_NAME || '_history', v_pk_column
  ) USING 'DELETE', v_pk_value;
  
  RETURN OLD;
END;
$$ LANGUAGE plpgsql;

-- 5. Enable/Disable Controls

CREATE OR REPLACE FUNCTION timeql.enable_temporal(
  p_schema TEXT,
  p_table TEXT
) RETURNS void AS $$
BEGIN
  PERFORM timeql.disable_temporal(p_schema, p_table);
  
  EXECUTE format(
    'CREATE TRIGGER %I_insert_trigger AFTER INSERT ON %I.%I
     FOR EACH ROW EXECUTE FUNCTION timeql.track_insert()',
    p_table, p_schema, p_table
  );
  
  EXECUTE format(
    'CREATE TRIGGER %I_update_trigger AFTER UPDATE ON %I.%I
     FOR EACH ROW EXECUTE FUNCTION timeql.track_update()',
    p_table, p_schema, p_table
  );
  
  EXECUTE format(
    'CREATE TRIGGER %I_delete_trigger AFTER DELETE ON %I.%I
     FOR EACH ROW EXECUTE FUNCTION timeql.track_delete()',
    p_table, p_schema, p_table
  );
  
  RAISE NOTICE 'Enabled temporal tracking for %.%', p_schema, p_table;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION timeql.disable_temporal(
  p_schema TEXT,
  p_table TEXT
) RETURNS void AS $$
BEGIN
  EXECUTE format('DROP TRIGGER IF EXISTS %I_insert_trigger ON %I.%I',
    p_table, p_schema, p_table);
  EXECUTE format('DROP TRIGGER IF EXISTS %I_update_trigger ON %I.%I',
    p_table, p_schema, p_table);
  EXECUTE format('DROP TRIGGER IF EXISTS %I_delete_trigger ON %I.%I',
    p_table, p_schema, p_table);
  
  RAISE NOTICE 'Disabled temporal tracking for %.%', p_schema, p_table;
END;
$$ LANGUAGE plpgsql;

-- 6. Retention Policy Management

CREATE OR REPLACE FUNCTION timeql.set_retention_policy(
  p_schema TEXT,
  p_table TEXT,
  p_retention_period INTERVAL
) RETURNS void AS $$
BEGIN
  INSERT INTO timeql.retention_policies (schema_name, table_name, retention_period)
  VALUES (p_schema, p_table, p_retention_period)
  ON CONFLICT (schema_name, table_name) DO UPDATE 
  SET retention_period = EXCLUDED.retention_period;
  
  RAISE NOTICE 'Set retention policy for %.% to %', p_schema, p_table, p_retention_period;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION timeql.purge_history(
  p_schema TEXT,
  p_table TEXT
) RETURNS void AS $$
DECLARE
  v_retention INTERVAL;
  v_history_table TEXT;
BEGIN
  SELECT retention_period INTO v_retention
  FROM timeql.retention_policies
  WHERE schema_name = p_schema AND table_name = p_table;
  
  IF v_retention IS NULL THEN
    RETURN;
  END IF;
  
  v_history_table := p_table || '_history';
  
  -- Delete records where upper(valid_period) is older than retention period
  EXECUTE format(
    'DELETE FROM %I.%I 
     WHERE NOT upper_inf(valid_period) 
     AND upper(valid_period) < (NOW() AT TIME ZONE ''UTC'') - %L::interval',
    p_schema, v_history_table, v_retention
  );
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION timeql.purge_all_history() RETURNS void AS $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN SELECT schema_name, table_name FROM timeql.retention_policies LOOP
    PERFORM timeql.purge_history(r.schema_name, r.table_name);
  END LOOP;
END;
$$ LANGUAGE plpgsql;

-- 7. Public TQL Interface

/**
 * timeql.tql_at
 * Point-in-time point lookup.
 */
CREATE OR REPLACE FUNCTION timeql.tql_at(
  p_table_reg regclass,
  p_timestamp TIMESTAMP WITHOUT TIME ZONE
) RETURNS SETOF record AS $$
DECLARE
  v_schema TEXT;
  v_table TEXT;
BEGIN
  SELECT n.nspname, c.relname INTO v_schema, v_table
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.oid = p_table_reg;

  RETURN QUERY EXECUTE format(
    'SELECT * FROM %I.%I 
     WHERE valid_period @> %L::timestamp
     ORDER BY version DESC',
    v_schema,
    v_table || '_history',
    p_timestamp
  );
END;
$$ LANGUAGE plpgsql;

/**
 * timeql.tql_between
 * Time window lookup using range overlap.
 */
CREATE OR REPLACE FUNCTION timeql.tql_between(
  p_table_reg regclass,
  p_start TIMESTAMP WITHOUT TIME ZONE,
  p_end TIMESTAMP WITHOUT TIME ZONE
) RETURNS SETOF record AS $$
DECLARE
  v_schema TEXT;
  v_table TEXT;
BEGIN
  SELECT n.nspname, c.relname INTO v_schema, v_table
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.oid = p_table_reg;

  RETURN QUERY EXECUTE format(
    'SELECT * FROM %I.%I 
     WHERE valid_period && tsrange(%L, %L, ''[)'')
     ORDER BY version DESC',
    v_schema,
    v_table || '_history',
    p_start,
    p_end
  );
END;
$$ LANGUAGE plpgsql;

/**
 * timeql.restore_at
 * Restores a specific row to its historical state at a given timestamp.
 */
CREATE OR REPLACE FUNCTION timeql.restore_at(
  p_table_reg regclass,
  p_pk_value ANYELEMENT,
  p_timestamp TIMESTAMP WITHOUT TIME ZONE
) RETURNS void AS $$
DECLARE
  v_schema TEXT;
  v_table TEXT;
  v_pk_column TEXT;
  v_data RECORD;
BEGIN
  SELECT n.nspname, c.relname INTO v_schema, v_table
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.oid = p_table_reg;

  SELECT a.attname INTO v_pk_column
  FROM pg_index i
  JOIN pg_attribute a ON a.attrelid = i.indrelid
    AND a.attnum = ANY(i.indkey)
  WHERE i.indrelid = p_table_reg
    AND i.indisprimary
  LIMIT 1;

  -- Fetch the state
  EXECUTE format(
    'SELECT * FROM %I.%I 
     WHERE %I::text = $1::text AND valid_period @> $2::timestamp
     LIMIT 1',
    v_schema, v_table || '_history', v_pk_column
  ) INTO v_data USING p_pk_value, p_timestamp;
  
  IF v_data IS NULL THEN
    RAISE EXCEPTION 'No history found for % at %', p_pk_value, p_timestamp;
  END IF;
  
  -- Update original table, stripping temporal metadata columns using hstore
  EXECUTE format('UPDATE %I.%I SET %s WHERE %I::text = $1::text',
    v_schema,
    v_table,
    (SELECT string_agg(quote_ident(key) || ' = ' || quote_literal(value), ', ')
     FROM each(hstore(v_data) - ARRAY['valid_period', 'version', 'operation'])),
    v_pk_column
  ) USING p_pk_value;
END;
$$ LANGUAGE plpgsql;

COMMIT;
