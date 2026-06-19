# Week 17 — Change Data Capture (CDC) from RDS with AWS DMS

> **Tutorial week.** This folder teaches **CDC** — how to keep a data lake/warehouse in sync with a
> live operational database *as rows change*, instead of re-exporting the whole table every night.
> The tool is **AWS DMS** (Database Migration Service). Read first, build later — nothing is created
> just by reading.

## Why this week exists

Every week so far *pulled* data from an API (GitHub) on a schedule — full batch extracts. But most
real DE work starts from an **operational database** (orders, users, payments in PostgreSQL/MySQL on
**RDS**). You can't just `SELECT *` a 500M-row table every hour.

**CDC** solves this: after one **full load**, you only ship the **changes** — every INSERT, UPDATE,
and DELETE — by reading the database's **transaction log** (the WAL in Postgres, the binlog in
MySQL). Low load on the source, near-real-time freshness downstream.

| | Full batch extract (earlier weeks) | CDC (this week) |
|---|---|---|
| What moves | The whole table, every run | Only the rows that changed |
| Source load | Heavy (full scan each time) | Light (reads the transaction log) |
| Freshness | As often as you schedule | Seconds to minutes, continuous |
| Tool | Glue / Lambda / Batch | **AWS DMS** |

## How it works

```
  ┌────────────────────┐     full load + ongoing changes      ┌──────────────────────┐
  │  RDS PostgreSQL     │  (reads the WAL transaction log)     │  DMS replication       │
  │  source table       │ ───────────────────────────────────►│  instance + task       │
  │  (e.g. public.orders)│                                     └───────────┬───────────┘
  └────────────────────┘                                                   │ writes change files
                                                                            ▼
                                                       S3 target  s3://…/cdc/orders/
                                                       (Parquet/CSV; I/U/D + an Op column)
                                                                            │
                                                                            ▼
                                                  query with Athena (Week 11) / load to Redshift
```

DMS has three core pieces: **source endpoint** (how to reach RDS), **target endpoint** (where data
lands — here, S3), and a **replication task** (what to copy and in which mode).

## Key terms

| Term | Plain meaning |
|---|---|
| **CDC** | Change Data Capture — shipping only inserts/updates/deletes, not full tables. |
| **Full load** | The one-time initial copy of existing rows before CDC begins. |
| **Transaction log** | The DB's write-ahead log (Postgres WAL / MySQL binlog) DMS reads to find changes. |
| **Replication instance** | The DMS compute that runs the migration/replication task. |
| **Endpoint** | A connection definition — `source` (RDS) or `target` (S3). |
| **Replication task** | The job that moves data: *full load*, *CDC only*, or *full load + CDC*. |
| **Op column** | DMS marks each change row `I` (insert), `U` (update), or `D` (delete). |

## Simple steps (the exercise we'll build later)

> No resources yet — these are the steps the lab will follow.

1. **Stand up a source.** Deploy a small **RDS PostgreSQL** instance (own stack `surfalytics-dms`)
   and create a demo table, e.g. `public.orders`, seeded with a few rows.
2. **Enable logical replication** on RDS (`rds.logical_replication = 1` parameter group) so DMS can
   read the WAL.
3. **Create the DMS pieces:** a replication instance, a **source endpoint** (RDS) and a **target
   endpoint** (the `surfalytics-data-lake-raw` S3 bucket, prefix `cdc/`).
4. **Run a `full load + CDC` task.** Watch the initial rows land in S3 as files.
5. **Generate change.** `INSERT` / `UPDATE` / `DELETE` rows in RDS and watch DMS write new change
   files (each row tagged with the `Op` column).
6. **Query the result.** Point an Athena table (Week 11 pattern) at `s3://…/cdc/orders/` and see the
   change history.
7. **Tear down the same day** — `aws cloudformation delete-stack --stack-name surfalytics-dms`
   (RDS + the replication instance both bill hourly).

## ⚠️ Cost & teardown

DMS replication instances **and** the RDS instance bill **per hour while they exist**, idle or not.
Reading this costs nothing; the build pass does. Always delete the `surfalytics-dms` stack the same
day you create it.

## Further reading

- [What is AWS DMS?](https://docs.aws.amazon.com/dms/latest/userguide/Welcome.html)
- [Using a PostgreSQL database as a DMS source](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Source.PostgreSQL.html)
- [Using Amazon S3 as a DMS target](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.S3.html)
