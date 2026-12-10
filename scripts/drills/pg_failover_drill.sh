#!/bin/bash
set -euo pipefail
umask 077

set -a
source /etc/bike-postgresql/operations.env
set +a
[[ $(id -un) == postgres && "$NODE_ROLE" == pg_replica ]] || {
    echo 'Run as postgres on the replica.' >&2
    exit 1
}
if [[ $# != 2 || $1 != --primary-fenced || ! $2 =~ ^[0-9]{1,10}$ ]]; then
    echo 'Usage: pg_failover_drill.sh --primary-fenced <outage-start-epoch-seconds>' >&2
    exit 2
fi
started_at=$((10#$2))
(( started_at > 0 && started_at <= $(date +%s) ))

exec 8>/var/lib/postgresql/failover.lock
flock -n 8
if pg_isready -q -t 5 -h "$PRIMARY_IP" || [[ $? != 2 ]]; then
    echo 'The former primary responded. Confirm it is stopped in EC2.' >&2
    exit 1
fi

psql_local=(psql -XAtqw -v ON_ERROR_STOP=1)
[[ $("${psql_local[@]}" -c 'SELECT pg_is_in_recovery()') == t ]] || {
    echo 'This instance is already writable.' >&2
    exit 1
}
"${psql_local[@]}" -c "SELECT 'Last replay LSN ' || pg_last_wal_replay_lsn()"
[[ $("${psql_local[@]}" -c 'SELECT pg_promote(true, 120)') == t ]]
[[ $("${psql_local[@]}" -c 'SELECT pg_is_in_recovery()') == f ]]

as_role() {
    local role=$1
    shift
    "${psql_local[@]}" -h 127.0.0.1 -U "$role" "$@"
}

expect_denied() {
    local role=$1 sql=$2 result
    if result=$(as_role "$role" -v VERBOSITY=verbose -c "BEGIN; $sql; ROLLBACK;" 2>&1); then
        echo "Unexpected permission for $role: $sql" >&2
        return 1
    fi
    if [[ "$result" != *"42501:"* ]]; then
        printf '%s\n' "$result" >&2
        return 1
    fi
    printf '%s denied %s\n' "$role" "$sql"
}

item_id=$(as_role app_rw -c \
    "INSERT INTO public.items (title, description, created_at)
     VALUES ('Failover verification', 'Bike sharing', now()) RETURNING id")
[[ "$item_id" =~ ^[0-9]+$ ]]
trap 'as_role app_rw -c "DELETE FROM public.items WHERE id = $item_id" >/dev/null' EXIT
as_role app_rw -c "UPDATE public.items SET description = 'Write verified' WHERE id = $item_id"
[[ $(as_role app_ro -c "SELECT description FROM public.items WHERE id = $item_id") == 'Write verified' ]]
expect_denied app_rw 'CREATE TABLE public.failover_schema_probe (id integer)'
expect_denied app_ro "UPDATE public.items SET description = 'denied' WHERE id = $item_id"
as_role app_rw -c "DELETE FROM public.items WHERE id = $item_id"
trap - EXIT

elapsed=$(($(date +%s) - started_at))
printf 'Database failover RTO %s seconds (target 3600)\n' "$elapsed"
(( elapsed <= 3600 ))
