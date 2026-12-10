#!/bin/bash
prepare_postgres
if [[ ! -s "$pg_data/PG_VERSION" ]]; then
    runuser -u postgres -- "$pg_bin/initdb" -D "$pg_data" --auth-local=peer --auth-host=scram-sha-256
fi
[[ ! -f "$pg_data/standby.signal" ]]
start_postgres

# Build password-setting SQL inside the service account. The SQL travels by pipe.
# Disable statement logging in this session to keep password literals out of logs.
psql_local=(runuser -u postgres -- env "PGOPTIONS=-c log_statement=none -c log_min_error_statement=panic" \
    psql -Xq -v ON_ERROR_STOP=1 -h /run/bike-postgresql -p "$POSTGRES_PORT")
{
    cat "$assets/postgres_roles.sql"
    runuser -u postgres -- python3 - "$pg_secrets" <<'PYTHON'
import sys
from pathlib import Path

directory = Path(sys.argv[1])
roles = {
    "admin": "POSTGRES_ADMIN_PASSWORD_FILE",
    "app_rw": "DB_PASSWORD_FILE",
    "app_ro": "POSTGRES_APP_RO_PASSWORD_FILE",
    "repl": "POSTGRES_REPLICATION_PASSWORD_FILE",
}
print("SET standard_conforming_strings = on;")
for role, filename in roles.items():
    password = (directory / filename).read_text(encoding="utf-8").replace("'", "''")
    print(f"ALTER ROLE {role} PASSWORD '{password}';")
PYTHON
    printf 'COMMIT;\n'
} | "${psql_local[@]}" --dbname=postgres
"${psql_local[@]}" --dbname=postgres <<'SQL'
SELECT 'CREATE DATABASE bike_sharing' WHERE NOT EXISTS (
    SELECT FROM pg_database WHERE datname = 'bike_sharing'
) \gexec
REVOKE ALL ON DATABASE bike_sharing FROM PUBLIC;
GRANT CONNECT ON DATABASE bike_sharing TO admin, app_rw, app_ro;
SQL
"${psql_local[@]}" --dbname=bike_sharing < "$assets/postgres_schema.sql"
# Creating the slot last lets the standby wait for a complete initial schema.
"${psql_local[@]}" --dbname=postgres <<'SQL'
SELECT pg_create_physical_replication_slot('bike_replica')
WHERE NOT EXISTS (SELECT FROM pg_replication_slots WHERE slot_name = 'bike_replica');
SQL
install_postgres_operations
runuser -u postgres -- /usr/local/sbin/pg_backup.sh
