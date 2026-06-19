# Week 10 — Amazon MWAA (Managed Workflows for Apache Airflow)

Run the same GitHub → S3 extraction as the other weeks, but orchestrated by Apache
Airflow on **Amazon MWAA**. A single DAG (`github_to_s3_daily`) runs once a day,
fetches public repositories from the GitHub API, and writes a timestamped CSV to
`s3://surfalytics-raw-csv-<account>/github-data/`. All task logging goes to CloudWatch.

This is the **smallest viable MWAA setup**: environment class `mw1.micro`, a single
scheduler and one worker, a public Airflow web UI, and a minimal VPC with one NAT
gateway.

## Architecture

```
                       ┌──────────────────────── MWAA VPC (10.192.0.0/16) ───────────────────────┐
                       │                                                                          │
  GitHub API  ◀────────┼──  NAT gateway  ◀──  private subnets (MWAA workers)  ──▶  Secrets Mgr    │
 api.github.com        │     (public subnet)        mw1.micro env                  (GitHub token) │
                       │           ▲                                                              │
                       └───────────┼──────────────────────────────────────────────────────────┬─┘
                                   │                                                            │
                          Internet Gateway                                          S3: surfalytics-raw-csv-<acct>
                                                                                       └─ github-data/github_repos_*.csv

  DAGs bucket: s3://surfalytics-mwaa-dags-<account>/{dags/, requirements.txt}  ──▶  MWAA auto-syncs
```

**Why a NAT gateway?** MWAA requires its workers to run in **private** subnets (public
subnets are rejected by AWS). The DAG calls the public GitHub API directly, so the
private workers need outbound internet — the single NAT gateway provides that. S3 and
Secrets Manager are also reached through it.

## Files

| File | Purpose |
|---|---|
| `dags/github_to_s3_dag.py` | DAG `github_to_s3_daily`: runs the Python extraction in-process (`PythonOperator`) |
| `dags/github_ingest.py` | Extraction logic (adapted from `03_aws_lambda` — stdlib `logging`/`csv`, no rich/pandas) |
| `dags/glue_spark_to_s3_dag.py` | DAG `glue_spark_to_s3_daily`: triggers the Week 9 Glue PySpark job and waits |
| `requirements.txt` | MWAA dependencies (`requests` only) |
| `../infrastructure/cloudformation/mwaa.yaml` | VPC + NAT + DAGs bucket + execution role + MWAA env |
| `../infrastructure/scripts/upload-mwaa-dags.sh` | Sync `dags/` + `requirements.txt` to the DAGs bucket |

Two DAGs ship here, showing two orchestration styles for the same goal:
- **`github_to_s3_daily`** runs the extraction Python *on the Airflow worker* — self-contained,
  writes one CSV (`github-data/github_repos_*.csv`).
- **`glue_spark_to_s3_daily`** is pure orchestration: it `StartJobRun`s the existing
  CloudFormation-managed Glue job `surfalytics-github-ingest-glue` (Week 9), waits for it, and
  the heavy lifting happens on Glue's Spark compute (output: `github-data/run_*/part-*.csv`).
  Requires the Week 9 `surfalytics-glue` stack to be deployed.

## Prerequisites

Store the GitHub token in Secrets Manager (likely already done in earlier weeks):

```bash
AWS_PROFILE=local bash ../infrastructure/scripts/push-github-token-to-secrets-manager.sh <token>
```

## Deploy

```bash
# 1. Create the MWAA environment + VPC. Takes ~20–30 minutes (MWAA is slow to create).
bash ../infrastructure/scripts/deploy-stack.sh mwaa

# 2. Upload the DAG + requirements to the DAGs bucket (re-run after each edit).
bash ../infrastructure/scripts/upload-mwaa-dags.sh
```

The `mwaa` deploy prints stack outputs including **`WebserverUrl`** (the Airflow UI) and
**`DagsBucketName`**.

> **`requirements.txt` is optional.** MWAA validates that the requirements file already
> exists in the bucket at create time — but the bucket is created by the same stack and is
> empty until it finishes. So the first deploy does **not** wire in `requirements.txt`.
> That's fine: `requests` ships with the MWAA base image, so the DAG runs as-is. If you
> later want to pin/add dependencies, upload the DAGs first (step 2) then redeploy with:
> ```bash
> MWAA_REQUIREMENTS_PATH=requirements.txt bash ../infrastructure/scripts/deploy-stack.sh mwaa
> ```

Optional overrides for the deploy:

```bash
MWAA_ENVIRONMENT_CLASS=mw1.small \
MWAA_AIRFLOW_VERSION=2.10.3 \
  bash ../infrastructure/scripts/deploy-stack.sh mwaa
```

## Run & monitor

1. Open the `WebserverUrl` from the stack outputs (IAM-authenticated — your `local`
   profile/console identity needs `airflow:CreateWebLoginToken`, or use the MWAA console
   "Open Airflow UI" button).
2. After uploading the DAGs (deploy step 2), `github_to_s3_daily` appears within a minute or
   two with no import errors. **Unpause** it and click **Trigger DAG** for a manual run.
3. Watch logs in the task's **Logs** tab, or in CloudWatch:
   `airflow-surfalytics-github-mwaa-Task`. Look for `Collected N rows` and
   `Uploaded s3://…`.
4. Confirm the object landed:
   ```bash
   aws s3 ls s3://surfalytics-raw-csv-<account>/github-data/ --profile surfalytics-lab
   ```

For `glue_spark_to_s3_daily`, do the same: unpause + trigger. Its task logs (the Glue run id
and state polling) are in the same Task log group; the Glue job's own PySpark logs are in
`/aws-glue/jobs/output`.

### Tuning (Airflow Variables)

Set these in the UI under **Admin → Variables** (all optional):

| Variable | Default | Meaning |
|---|---|---|
| `github_target_rows` | `1000` | `github_to_s3_daily`: repos to collect |
| `github_s3_bucket` | `surfalytics-raw-csv` | `github_to_s3_daily`: destination bucket (set to `surfalytics-raw-csv-<account>`) |
| `github_s3_prefix` | `github-data` | `github_to_s3_daily`: S3 key prefix |
| `github_aws_region` | `us-east-1` | `github_to_s3_daily`: AWS region |
| `glue_job_name` | `surfalytics-github-ingest-glue` | `glue_spark_to_s3_daily`: Glue job to run |
| `glue_target_rows` | _(job default)_ | `glue_spark_to_s3_daily`: `--TARGET_ROWS` override |
| `glue_aws_region` | `us-east-1` | `glue_spark_to_s3_daily`: AWS region |
| `glue_poll_seconds` | `30` | `glue_spark_to_s3_daily`: seconds between status polls |

> Set `github_s3_bucket` to your full bucket name (`surfalytics-raw-csv-<account>`) — the
> default omits the account suffix. The Glue DAG writes wherever the Week 9 job is configured,
> so it needs no bucket Variable.

## Cost & teardown

MWAA has an **always-on** baseline: `mw1.micro` (~$0.10–0.20/hr) **plus** the NAT gateway
(~$32/mo), running 24/7 regardless of how often the DAG fires. To stop charges when you're
done:

```bash
# Empty the versioned DAGs bucket first (delete-stack won't remove a non-empty bucket).
aws s3 rm s3://surfalytics-mwaa-dags-<account>/ --recursive --profile local

# Then delete the stack (removes the MWAA env, NAT gateway, VPC, role).
aws cloudformation delete-stack --stack-name surfalytics-mwaa --profile local
aws cloudformation wait stack-delete-complete --stack-name surfalytics-mwaa --profile local
```
