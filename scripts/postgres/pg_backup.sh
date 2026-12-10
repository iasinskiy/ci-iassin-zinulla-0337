#!/bin/bash
set -euo pipefail
umask 077

set -a
source /etc/bike-postgresql/operations.env
set +a
export AWS_PAGER=

[[ $(id -un) == postgres ]] || { echo 'Run as postgres.' >&2; exit 1; }
[[ $# == 0 || ( $# == 1 && $1 == --scheduled ) ]] || exit 2
psql_local=(psql -XAtqw -v ON_ERROR_STOP=1)
if [[ $("${psql_local[@]}" -c 'SELECT pg_is_in_recovery()') == t ]]; then
    [[ $# == 0 ]] || exit 0
    echo 'Run backups on the writable instance.' >&2
    exit 1
fi

exec 9>/var/lib/postgresql/backup.lock
flock 9
scratch=$(mktemp -d)
snapshot_pid=
cleanup() {
    if [[ -n "$snapshot_pid" ]]; then
        kill "$snapshot_pid" 2>/dev/null || true
        wait "$snapshot_pid" 2>/dev/null || true
    fi
    rm -rf -- "$scratch"
}
trap cleanup EXIT

# Export a single snapshot for both the dump and its row-count manifest.
coproc EXPORTER { exec "${psql_local[@]}"; }
snapshot_pid=$EXPORTER_PID
printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;' \
    'SELECT pg_export_snapshot();' >&"${EXPORTER[1]}"
IFS= read -r snapshot <&"${EXPORTER[0]}"
[[ "$snapshot" =~ ^[A-Fa-f0-9-]+$ ]]

{
    printf "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;\nSET TRANSACTION SNAPSHOT '%s';\n" "$snapshot"
    cat /etc/bike-postgresql/counts.sql
    printf 'COMMIT;\n'
} | "${psql_local[@]}" > "$scratch/counts.txt"
test -s "$scratch/counts.txt"
pg_dump --no-password --format=custom --compress=6 --snapshot="$snapshot" --file="$scratch/database.dump"

printf 'COMMIT;\n\\q\n' >&"${EXPORTER[1]}"
wait "$snapshot_pid"
snapshot_pid=

# The dump is already compressed. Upload the archive and its manifest together.
tar -cf "$scratch/backup.tar" -C "$scratch" database.dump counts.txt
key="$BACKUP_PREFIX/$(date -u +%Y%m%dT%H%M%SZ)-$(basename "$scratch").tar"
aws s3 cp --only-show-errors "$scratch/backup.tar" "$key"
printf '%s\n' "$key"
