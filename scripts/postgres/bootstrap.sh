#!/bin/bash
# Shared PostgreSQL 16 setup on both nodes.
pg_bin=/usr/lib/postgresql/16/bin
pg_data=/var/lib/postgresql/16/main
pg_conf=/etc/bike-postgresql
pg_secrets=/var/lib/postgresql/credentials

mount_postgres_volume() {
    local serial device fstype uuid
    serial=$(printf '%s' "$DATA_VOLUME_ID" | tr -d '-')
    device=/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_$serial
    for ((attempt = 0; attempt < 180; attempt++)); do
        [[ -b "$device" ]] && break
        sleep 2
    done
    [[ -b "$device" ]]

    fstype=$(lsblk -dn -o FSTYPE "$device")
    if [[ -z "$fstype" ]]; then
        mkfs.ext4 -q "$device"
    fi
    uuid=$(blkid -s UUID -o value "$device")
    install -d -m 0755 /var/lib/postgresql
    if ! grep -q "^UUID=$uuid /var/lib/postgresql " /etc/fstab; then
        printf 'UUID=%s /var/lib/postgresql ext4 defaults 0 2\n' "$uuid" >> /etc/fstab
    fi
    mountpoint -q /var/lib/postgresql || mount /var/lib/postgresql
    test "$(findmnt -n -o UUID /var/lib/postgresql)" = "$uuid"
    chown postgres:postgres /var/lib/postgresql
    chmod 0750 /var/lib/postgresql
    install -d -o postgres -g postgres -m 0700 /var/lib/postgresql/16
}

write_postgres_credentials() {
    install -d -o postgres -g postgres -m 0700 "$pg_secrets"
    local writer
    writer=$(cat <<'PYTHON'
import json
import os
import sys
from pathlib import Path

data = json.load(sys.stdin)
directory = Path(sys.argv[1])
for key in sys.argv[2:]:
    value = data[key]
    if not isinstance(value, str) or len(value) < 12 or any(c in value for c in "\r\n\0"):
        sys.exit(f"Invalid secret field {key}")
    path = directory / (key + "_FILE")
    pending = path.with_suffix(".pending")
    pending.write_text(value, encoding="utf-8")
    pending.chmod(0o400)
    os.replace(pending, path)
PYTHON
)
    read_secret "$DATABASE_SECRET_ARN" | runuser -u postgres -- python3 -c "$writer" \
        "$pg_secrets" POSTGRES_ADMIN_PASSWORD POSTGRES_APP_RO_PASSWORD POSTGRES_REPLICATION_PASSWORD
    read_secret "$PLATFORM_SECRET_ARN" | runuser -u postgres -- python3 -c "$writer" \
        "$pg_secrets" DB_PASSWORD

    runuser -u postgres -- python3 - "$pg_secrets" "$POSTGRES_PORT" "$PRIMARY_IP" <<'PYTHON'
import os
import sys
from pathlib import Path

directory, port, primary = sys.argv[1:]
directory = Path(directory)
entries = [
    ("127.0.0.1", "bike_sharing", "admin", "POSTGRES_ADMIN_PASSWORD_FILE"),
    ("127.0.0.1", "bike_sharing", "app_rw", "DB_PASSWORD_FILE"),
    ("127.0.0.1", "bike_sharing", "app_ro", "POSTGRES_APP_RO_PASSWORD_FILE"),
    (primary, "replication", "repl", "POSTGRES_REPLICATION_PASSWORD_FILE"),
]
pending = directory / "PGPASSFILE.pending"
with pending.open("w", encoding="utf-8") as output:
    for host, database, role, filename in entries:
        password = (directory / filename).read_text(encoding="utf-8")
        escaped = password.replace("\\", "\\\\").replace(":", "\\:")
        print(host, port, database, role, escaped, sep=":", file=output)
pending.chmod(0o400)
os.replace(pending, directory / "PGPASSFILE")
PYTHON
}

prepare_postgres() {
    install_base_packages
    apt-get -y --no-install-recommends install postgresql-common
    sed -i '/^#\?create_main_cluster[[:space:]]*=/d' /etc/postgresql-common/createcluster.conf
    printf '\ncreate_main_cluster = false\n' >> /etc/postgresql-common/createcluster.conf
    apt-get -y --no-install-recommends install \
        postgresql-16 postgresql-server-dev-16 gcc cron ssl-cert
    assert_ssm_running
    mount_postgres_volume
    write_postgres_credentials

    gcc -Wall -Wextra -fPIC -shared -I"$("$pg_bin/pg_config" --includedir-server)" \
        -o "$assets/passwordcheck.so" "$assets/passwordcheck.c"
    install -d -m 0755 "$pg_conf"
    install -m 0644 "$assets/passwordcheck.so" "$pg_conf/passwordcheck.so"
    adduser postgres ssl-cert
    cat > "$pg_conf/postgresql.conf" <<CONF
data_directory = '$pg_data'
hba_file = '$pg_conf/pg_hba.conf'
listen_addresses = '127.0.0.1,$NODE_IP'
port = $POSTGRES_PORT
unix_socket_directories = '/run/bike-postgresql'
shared_preload_libraries = '$pg_conf/passwordcheck'
password_encryption = 'scram-sha-256'
ssl = on
ssl_cert_file = '/etc/ssl/certs/ssl-cert-snakeoil.pem'
ssl_key_file = '/etc/ssl/private/ssl-cert-snakeoil.key'
wal_level = replica
max_wal_senders = 4
max_replication_slots = 2
max_slot_wal_keep_size = '1GB'
hot_standby = on
CONF
    {
        printf 'local all postgres peer\n'
        printf 'hostssl bike_sharing admin,app_rw,app_ro 127.0.0.1/32 scram-sha-256\n'
        for cidr in $APP_CIDRS; do
            printf 'hostssl bike_sharing app_rw,app_ro %s scram-sha-256\n' "$cidr"
        done
        printf 'hostssl replication repl %s/32 scram-sha-256\n' "$REPLICA_IP"
    } > "$pg_conf/pg_hba.conf"
    chmod 0644 "$pg_conf"/pg*.conf "$pg_conf/postgresql.conf"

    cat > /etc/systemd/system/bike-postgresql.service <<UNIT
[Unit]
Description=Bike sharing PostgreSQL
After=network-online.target
Wants=network-online.target
RequiresMountsFor=/var/lib/postgresql

[Service]
User=postgres
Group=postgres
RuntimeDirectory=bike-postgresql
ExecStart=$pg_bin/postgres -D $pg_data -c config_file=$pg_conf/postgresql.conf
KillSignal=SIGINT
TimeoutStopSec=120
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
    cat > "$pg_conf/operations.env" <<CONF
PGHOST=/run/bike-postgresql
PGPORT=$POSTGRES_PORT
PGDATABASE=bike_sharing
PGCONNECT_TIMEOUT=5
PGPASSFILE=$pg_secrets/PGPASSFILE
PGSSLMODE=require
PRIMARY_IP=$PRIMARY_IP
NODE_ROLE=$NODE_ROLE
BACKUP_PREFIX=s3://$BACKUP_BUCKET/backups/postgres
AWS_DEFAULT_REGION=$AWS_DEFAULT_REGION
CONF
    chmod 0644 "$pg_conf/operations.env"
    systemctl daemon-reload
}

start_postgres() {
    systemctl enable --now bike-postgresql.service
    for ((attempt = 0; attempt < 60; attempt++)); do
        if runuser -u postgres -- pg_isready -q -h /run/bike-postgresql -p "$POSTGRES_PORT" -d postgres; then
            return 0
        fi
        sleep 2
    done
    return 1
}

install_postgres_operations() {
    install -m 0755 "$assets/pg_backup.sh" /usr/local/sbin/pg_backup.sh
    install -m 0755 "$assets/pg_backup_restore_drill.sh" /usr/local/sbin/pg_backup_restore_drill.sh
    install -m 0755 "$assets/pg_failover_drill.sh" /usr/local/sbin/pg_failover_drill.sh
    install -m 0644 "$assets/counts.sql" "$pg_conf/counts.sql"
    install -d -o postgres -g postgres -m 0750 /var/log/bike-postgresql
    cat > /etc/cron.d/bike-postgresql <<'CRON'
PATH=/usr/local/bin:/usr/bin:/bin
0 */2 * * * postgres /usr/local/sbin/pg_backup.sh --scheduled >> /var/log/bike-postgresql/backup.log 2>&1
CRON
    chmod 0644 /etc/cron.d/bike-postgresql
    systemctl enable --now cron.service
}
