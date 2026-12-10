#!/bin/bash
set -euo pipefail
umask 077

set -a
source /etc/bike-postgresql/operations.env
set +a
export AWS_PAGER=

[[ $(id -un) == postgres ]] || { echo 'Run as postgres on the writable DB node.' >&2; exit 1; }
[[ $# == 0 ]] || exit 2

archive_uri=$(/usr/local/sbin/pg_backup.sh)
printf 'Backup object %s\n' "$archive_uri"
scratch=$(mktemp -d)
verification_db="bike_verify_$(date +%s)_$$"
created=false
cleanup() {
    if [[ "$created" == true ]]; then
        dropdb -w --if-exists "$verification_db"
    fi
    rm -rf -- "$scratch"
}
trap cleanup EXIT

# Time the recovery from the archived object through data verification.
SECONDS=0
aws s3 cp --only-show-errors "$archive_uri" "$scratch/backup.tar"
tar -xOf "$scratch/backup.tar" database.dump > "$scratch/database.dump"
tar -xOf "$scratch/backup.tar" counts.txt > "$scratch/expected.tsv"
createdb -w --template=template0 "$verification_db"
created=true
pg_restore -w --exit-on-error --single-transaction --dbname="$verification_db" "$scratch/database.dump"
psql -XAtqw -v ON_ERROR_STOP=1 --dbname="$verification_db" \
    --file=/etc/bike-postgresql/counts.sql > "$scratch/restored.tsv"
diff -u "$scratch/expected.tsv" "$scratch/restored.tsv"
cat "$scratch/restored.tsv"
printf 'Restore RTO %s seconds (target 3600)\n' "$SECONDS"
(( SECONDS <= 3600 ))
