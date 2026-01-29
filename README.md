# TimeQL: Temporal Queries for PostgreSQL

TimeQL is a PostgreSQL extension that provides native, high-performance temporal data tracking and "Point-in-Time" querying capabilities. It uses PostgreSQL's native Range Types (`tsrange`) and GiST indexing to ensure that tracking your data's history doesn't kill your performance.

## Key Features

- **Transparent Tracking**: Automatically track `INSERT`, `UPDATE`, and `DELETE` operations without changing your application code.
- **Zero Schema Mutation**: Your existing tables remain untouched; history is stored in a dedicated `_history` table.
- **History Retention**: Built-in policies to automatically purge old historical data (e.g., keep history for only 1 year).
- **High Performance**: Built on `tsrange` and GiST indexes for extremely fast temporal queries.
- **Readable TQL Syntax**: Simple functions like `tql_at` and `tql_between` make temporal queries intuitive.
- **Row Restoration**: Effortlessly restore any row to a previous state.
- **Portable Mode**: No extension installation? No problem. Use the `timeql_standalone.sql` script for managed databases (RDS, Cloud SQL).

## Installation

### Requirements
- PostgreSQL 13+
- `hstore` and `uuid-ossp` extensions (Standard in most PG distributions)

### Build and Install (Extension Mode)
```bash
make
sudo make install
```

### Standalone Installation (Portable Mode)
If you are using a managed database (like AWS RDS, Google Cloud SQL, or Azure) where you cannot install custom extensions, simply run the standalone script:
```bash
psql -h your-host -U your-user -d your-db -f timeql_standalone.sql
```

### Enable (Extension Mode)
If installed as an extension:
```sql
CREATE EXTENSION hstore;
CREATE EXTENSION "uuid-ossp";
CREATE EXTENSION timeql;
```

## Usage

### 1. Enable Tracking on a Table
```sql
-- Create your table
CREATE TABLE users (id UUID PRIMARY KEY, name TEXT);

-- Setup history table and triggers
-- Param 3 is optional retention period (e.g., '1 year')
SELECT timeql.create_history_table('public', 'users', '1 year'::interval);
SELECT timeql.enable_temporal('public', 'users');
```

### 2. TimeQL Queries (TQL)

#### Point-in-Time (TQL At)
Query the state of the table as it was at a specific timestamp:
```sql
SELECT * FROM timeql.tql_at('public.users', '2025-01-01 12:00:00')
AS t(id uuid, name text, valid_period tsrange, version int, operation varchar);
```

#### Time Range (TQL Between)
Find all changes made to a table within a time window:
```sql
SELECT * FROM timeql.tql_between('public.users', '2025-01-01', '2025-02-01')
AS t(id uuid, name text, valid_period tsrange, version int, operation varchar);
```

### 3. Retention Policies
To update a retention policy or manually purge data:
```sql
-- Update policy
SELECT timeql.set_retention_policy('public', 'users', '90 days'::interval);

-- Purge ALL tables based on their policies
SELECT timeql.purge_all_history();
```

### 4. Restoration
Restore a specific row (by ID) to its state at a past timestamp:
```sql
SELECT timeql.restore_at('public.users', 'user-uuid-here', '2025-01-01 12:00:00');
```

## Maintenance
To stop tracking a table:
```sql
SELECT timeql.disable_temporal('public', 'users');
```

## Testing
The project includes a full test suite:
```bash
# General features
psql -f test_extension.sql

# Stress test (10k+ rows)
psql -f load_test.sql

# Retention test
psql -f retention_test.sql
```

## License
MIT
