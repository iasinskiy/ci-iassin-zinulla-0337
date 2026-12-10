#!/bin/bash
prepare_postgres
if [[ ! -s "$pg_data/PG_VERSION" ]]; then
    staging=/var/lib/postgresql/16/basebackup
    # Keep a partial base backup separate from the live data directory.
    rm -rf -- "$staging"
    install -d -o postgres -g postgres -m 0700 "$staging"
    upstream="host=$PRIMARY_IP port=$POSTGRES_PORT user=repl sslmode=require connect_timeout=5 passfile=$pg_secrets/PGPASSFILE"
    for ((attempt = 0; attempt < 120; attempt++)); do
        if runuser -u postgres -- timeout 20 psql -XAtw "$upstream dbname=replication replication=true" \
                -c 'READ_REPLICATION_SLOT bike_replica' | grep -q '^physical|'; then
            break
        fi
        sleep 5
    done
    runuser -u postgres -- timeout 1200 "$pg_bin/pg_basebackup" --dbname="$upstream" \
        --pgdata="$staging" --wal-method=stream --slot=bike_replica --write-recovery-conf --no-password
    test -f "$staging/standby.signal"
    mv -T "$staging" "$pg_data"
fi

start_postgres
install_postgres_operations
