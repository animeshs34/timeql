# Contributing to TimeQL

Thank you for your interest in contributing to TimeQL!

## Development Workflow

1. **Fork and Clone**: Fork the repository and clone it locally.
2. **Environment**: Use the provided `docker-compose.yml` to spin up a compatible PostgreSQL instance.
   ```bash
   docker compose up -d
   ```
3. **Run Tests**:
   - For extension development: `make && make installcheck` (requires `pg_regress`).
   - For standalone development: Run `timeql_standalone.sql` followed by any of the `.sql` test files in the root.
4. **Coding Style**:
   - Use uppercase for SQL keywords.
   - Provide technical comments for complex PL/pgSQL logic.
   - Use meaningful variable names with `v_` prefix in functions.

## Performance Requirements
Any changes to the tracking triggers must be benchmarked using `load_test.sql`. We aim for zero visible impact on standard `INSERT/UPDATE` performance.

## Submitting Changes
1. Create a branch for your feature or fix.
2. Add a test case in the `sql/` directory if adding a feature.
3. Submit a Pull Request with a clear description of the change and performance impact.
