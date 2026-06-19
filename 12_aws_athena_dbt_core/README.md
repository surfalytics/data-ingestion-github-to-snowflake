# Week 12 — dbt-core + Athena (Iceberg) on the Discord Lakehouse

Turns the Week 11 ad-hoc queries (`11_aws_athena_data_lake/sql/sample_queries.sql`) into a
maintainable **dbt-core** star schema whose **fact + dim tables are Apache Iceberg** in the
Athena lakehouse. The dbt project is packaged into a **Docker image pushed to ECR** so it can
later run from the Week 10 **MWAA** environment on ECS Fargate.

## Architecture

```
surfalytics_discord.discord_messages   (Week 11 EXTERNAL table, NDJSON, us-west-2)
        │  dbt source
        ▼
stg_discord_messages (view)            cleaned / typed, reactions kept for unnest
        ▼
dims (Iceberg)            facts (Iceberg)
  dim_channel               fct_messages                 grain: message
  dim_author                fct_message_reactions        grain: message + emoji
  dim_date                  fct_daily_channel_activity   grain: day + channel
        └──────────► surfalytics_discord_marts  @  s3://surfalytics-data-lake-raw/iceberg/
```

**Region split:** the data lake / Athena / Glue are in **us-west-2**. The container infra
(ECR repo, ECS task def) lives in **us-east-1** with the rest of the repo + MWAA; the dbt
container reaches Athena/Glue/S3 in us-west-2 via `DBT_AWS_REGION=us-west-2`.

**Iceberg warehouse:** Iceberg data lands under `s3://surfalytics-data-lake-raw/iceberg/`.
This is intentionally separate from `lakehouse/main/`, which holds an unrelated **DuckLake**
dataset — do not point dbt there.

## Sample-query → model mapping

| Week 11 query | Where it lives now |
|---|---|
| #1 total messages | `fct_messages` (count) |
| #2 messages per day | `fct_daily_channel_activity` / `fct_messages.message_date` |
| #3 messages per channel | `dim_channel` + `fct_daily_channel_activity` |
| #4 top authors | `dim_author` + `fct_messages` |
| #5 reactions per emoji | `fct_message_reactions` (unnested) |
| #6 messages with attachments | `fct_messages.has_attachment` / `num_attachments` |
| #7 monthly volume | `fct_messages.message_ts` + `dim_date` |
| #8 date-range scan | `fct_messages` partitioned by `partition_month` |

## Run it

```bash
cd 12_aws_athena_dbt_core

# 0. One-time: deploy IAM so the ingestion user + dbt task role get write perms.
bash ../infrastructure/scripts/deploy-stack.sh iam

# 1. Deploy the dbt stack (ECR repo + ECS task def) + build & push the image.
bash deploy.sh

# 2. Build the Iceberg marts by running dbt locally against us-west-2
#    (uses the surfalytics-lab profile's creds inside the container).
bash run_dbt_local.sh                          # dbt build (run + test)
bash run_dbt_local.sh run --select fct_messages
bash run_dbt_local.sh build --full-refresh

# 3. Query the results with the Week 11 runner.
bash ../11_aws_athena_data_lake/run_query.sh \
  --query 'SELECT count(*) FROM surfalytics_discord_marts.fct_messages'
```

dbt creates the `surfalytics_discord_marts` Glue database itself on first run (it has
`glue:CreateDatabase`); the CloudFormation stack does not pre-create it.

## Running from MWAA (later)

`10_aws_managed_airflow/dags/discord_dbt_dag.py` is a ready DAG (`EcsRunTaskOperator`) that
runs `surfalytics-dbt-athena-task` on ECS Fargate. It ships **paused** and needs three things
before it can run, all documented in the DAG header:
1. The image + ECS task def deployed (`bash deploy.sh`).
2. The MWAA execution role granted `ecs:RunTask` + `iam:PassRole` (+ `ecs:DescribeTasks`).
3. An ECS cluster + the `dbt_ecs_subnets` / `dbt_ecs_security_grp` Airflow Variables set.

## Files

| Path | Purpose |
|---|---|
| `dbt_discord/` | dbt project (profiles, sources, staging, marts, tests) |
| `Dockerfile`, `requirements.txt` | dbt-core + dbt-athena-community image |
| `deploy.sh` | deploy `surfalytics-dbt` stack + build/push image |
| `run_dbt_local.sh` | run the image locally against us-west-2 |
| `../infrastructure/cloudformation/dbt.yaml` | ECR repo + ECS task def + log group |
| `../infrastructure/cloudformation/iam.yaml` | `DbtTaskRole` + `DbtAccessPolicy` (write perms) |
| `../10_aws_managed_airflow/dags/discord_dbt_dag.py` | MWAA DAG (scaffold, paused) |

## Troubleshooting

- **`AccessDenied` on Glue/S3** — re-deploy IAM (`deploy-stack.sh iam`) so `surfalytics-iam-dbt-access`
  is attached to your user / task role.
- **`NoCredentialsError` in the container** — `run_dbt_local.sh` injects creds from `surfalytics-lab`;
  make sure that profile is configured (`configure-lab-ingestion-profile.sh`).
- **Iceberg `CREATE TABLE` fails on engine version** — the `surfalytics-athena` workgroup must be
  Athena engine v3 (it is, from Week 11). Iceberg is unsupported on v2.
- **Wrong region** — dbt must target us-west-2 (`DBT_AWS_REGION`); the Glue catalog/source table only
  exist there.
