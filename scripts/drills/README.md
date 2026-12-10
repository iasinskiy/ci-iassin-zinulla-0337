# Bike sharing database drills

Use the EC2 IDs and private endpoints in the `database_instances` Terraform output. Open database sessions through AWS Systems Manager. Bootstrap status is available with `sudo cloud-init status --long`.

The PostgreSQL application database is `bike_sharing`. Use `app_rw` and `DB_PASSWORD_FILE` for the application, with PostgreSQL TLS required. Use the ClickHouse user and password from the platform secret and port 8123 with the `bike_sharing` database for `CLICKHOUSE_URL`.

Review Ubuntu and ClickHouse package updates before a lab session. Apply updates during a maintenance window, starting with the replica, and confirm replication and backups resume after any database restart.

## Restore from S3

On the writable PostgreSQL node, run:

```bash
sudo -u postgres /usr/local/sbin/pg_backup_restore_drill.sh
```

The script uploads a fresh backup, downloads it from S3, restores it into a new database, and compares the row count for each application table against counts captured in the dump's transaction snapshot. It drops the verification database after the test. Record the object key, row counts, and elapsed restore seconds. The restore clock begins when the script starts retrieving the archive.

Check that the gap between successful logical backups stays below four hours. The scheduled job runs every two hours and logs to `/var/log/bike-postgresql/backup.log`. DLM snapshots the two PostgreSQL data disks every four hours. Both schedules use 14-day retention.

## Promote the replica

1. On the primary, confirm `pg_stat_replication` shows a streaming standby. Capture the time and the WAL position after a committed test write with `SELECT clock_timestamp(), pg_current_wal_flush_lsn();`. Record when that write appears on the replica.
2. Record the outage start as Unix epoch seconds. Stop the primary EC2 instance and confirm its state is `stopped`. Leave it stopped until its data directory has been reseeded as a standby of the new writer.
3. On the replica, pass the recorded time to the drill.

   ```bash
   sudo -u postgres /usr/local/sbin/pg_failover_drill.sh --primary-fenced <outage-start-epoch-seconds>
   ```

4. Save the last replayed WAL position, the two permission denials, and the database recovery time. Compare the WAL position and the committed test data with the pre-outage observations.
5. Once the application tier is available, change the application database host to the promoted instance. Record the first successful application write and calculate the full outage duration from the same start time. The RTO target is one hour.

The promoted instance takes over scheduled logical backups. Before bringing the old primary back, reseed and verify it as a standby or tear down the lab stack. For teardown, export any evidence or backups you intend to retain before destroying the stack. Destroying the storage bucket also deletes its contents. After removing the DLM policy, check for retained snapshots tagged `PostgresData=ci-iassin-zinulla-0337` and remove any that are no longer needed.
