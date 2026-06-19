# Week 11 — AWS Athena over the Discord Data Lake

Query the Discord message exports in `s3://surfalytics-data-lake-raw/discord/` with
**Amazon Athena**, backed by a **Glue Data Catalog** database + table defined in
CloudFormation.

## The one thing you must know first

The raw files under `discord/YYYY-MM-DD/messages.json` are **pretty-printed JSON
arrays** — one `[ {...}, {...} ]` document per file, spread across many lines.

Athena's JSON SerDe reads **one JSON object per line (NDJSON)** and cannot parse a
top-level array. So before Athena can read anything, the data is reshaped to NDJSON
under a parallel prefix `discord_ndjson/YYYY-MM-DD/messages.json`. The Glue table
points at `discord_ndjson/`, **not** `discord/`.

`src/convert_discord_to_ndjson.py` does the reshaping. Its per-line output is also
the reference format your ETL should emit directly going forward (write
`json.dumps(message)` per line instead of a pretty-printed array).

## What gets created

| Resource | Name | Defined in |
|---|---|---|
| Glue database | `surfalytics_discord` | `infrastructure/cloudformation/athena.yaml` |
| Glue table | `discord_messages` | `infrastructure/cloudformation/athena.yaml` |
| Athena workgroup | `surfalytics-athena` | `infrastructure/cloudformation/athena.yaml` |
| Query results | `s3://surfalytics-data-lake-raw/athena-results/` | (workgroup output location) |
| IAM (query perms) | `surfalytics-iam-athena-access` on `surfalytics-s3-ingestion` | `infrastructure/cloudformation/iam.yaml` |

The table uses **partition projection** on a `dt` date column, so new days under
`discord_ndjson/<date>/` are queryable immediately — no crawler, no `MSCK REPAIR`,
no `ALTER TABLE ADD PARTITION`.

> **Region:** the `surfalytics-data-lake-raw` bucket is in **us-west-2**, so the
> Athena workgroup + Glue catalog live in us-west-2 (Athena requires the results
> bucket to be in the query region) — unlike the rest of the repo, which is
> us-east-1. The Week 11 scripts default to us-west-2; the `surfalytics-iam` stack
> stays in us-east-1 but its `AthenaRegion` parameter scopes the query permissions
> to us-west-2.

## Table schema

| Column | Type |
|---|---|
| `message_id`, `channel_name`, `channel_id` | `string` |
| `thread_name`, `thread_id` | `string` (nullable; numeric `thread_id` coerced by the SerDe) |
| `author`, `author_id`, `content` | `string` |
| `timestamp` | `string` (ISO-8601; parse with `from_iso8601_timestamp`) |
| `attachments` | `array<string>` (URLs) |
| `reactions` | `array<struct<emoji:string,count:int>>` |
| `dt` (partition) | `string` (`YYYY-MM-DD`) |

## Run it

```bash
cd 11_aws_athena_data_lake

# 0. (one-time) Grant the ingestion user Athena perms — re-deploy IAM for the new policy.
bash ../infrastructure/scripts/deploy-stack.sh iam

# 1. Convert existing data to NDJSON + deploy the Athena stack (database/table/workgroup).
#    Uses the `local` admin profile by default.
bash deploy.sh
#    Already NDJSON? Skip the conversion:
#    bash deploy.sh --skip-convert

# 2. Query as the restricted ingestion user (profile surfalytics-lab).
bash run_query.sh --query 'SELECT count(*) FROM surfalytics_discord.discord_messages'
bash run_query.sh sql/sample_queries.sql   # runs the FIRST statement in the file
```

`run_query.sh` runs one statement per call (Athena executes a single statement per
execution), waits for it to finish, prints the rows, and echoes the results CSV
path in S3.

### Converter usage

```bash
python3 src/convert_discord_to_ndjson.py --dry-run          # list work, write nothing
python3 src/convert_discord_to_ndjson.py                    # convert every day
python3 src/convert_discord_to_ndjson.py --date 2023-11-13  # one day only
```

## Not using CloudFormation?

`sql/create_database.sql` and `sql/create_table_discord_messages.sql` are the manual
equivalents of the Glue database + table — paste them into the Athena console. They
include the same OpenX SerDe and partition-projection `TBLPROPERTIES`.

## Troubleshooting

- **All columns come back `NULL`** — you are pointing at the pretty-printed arrays
  (`discord/`) instead of the NDJSON copy (`discord_ndjson/`), or the conversion
  hasn't run. Re-run `convert_discord_to_ndjson.py` and confirm the table `LOCATION`
  is `discord_ndjson/`.
- **`No output location provided`** — query outside the `surfalytics-athena`
  workgroup. Pass `--work-group surfalytics-athena` (run_query.sh does this).
- **`AccessDenied` on Glue/S3/Athena** — re-deploy the IAM stack so the
  `surfalytics-iam-athena-access` policy is attached to `surfalytics-s3-ingestion`.
- **A new day isn't showing up** — partition projection only covers
  `projection.dt.range` (`2023-10-28,NOW`). Days before the start date won't appear;
  lower `PartitionStartDate` and redeploy if needed.
```bash
# Stream nothing — Athena has no log tail; inspect a failed query instead:
aws athena get-query-execution --query-execution-id <id> \
  --query 'QueryExecution.Status.StateChangeReason' --profile surfalytics-lab
```
