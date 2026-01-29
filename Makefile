EXTENSION = timeql
DATA = timeql--1.0.sql
REGRESS = timeql_test

# postgres build system
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
