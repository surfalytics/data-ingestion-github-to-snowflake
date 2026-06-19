# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Context

This is a **GitHub repository metadata extraction pipeline** built as part of the [Surfalytics async project 06](https://github.com/surfalytics/data-projects/tree/main/async-projects/06-data-ingestion-patterns). It demonstrates five progressive deployment patterns: local Python → Docker → AWS Lambda (CLI) → AWS Lambda (Serverless Framework) → AWS Batch (Fargate).

**Data flow**: GitHub API → 17 selected fields → CSV → S3 bucket (`github-data/github_repos_YYYYMMDD_HHMMSS.csv`)

**Design principle**: All weeks share the same IAM role (`surfalytics-lambda-github-role`) and user (`surfalytics-s3-ingestion`). CloudFormation templates are organized by AWS service, not by week number. IAM lives in `iam.yaml`; Batch infrastructure in `batch.yaml`; Serverless Framework extras in `serverless.yaml`.

## CloudFormation Templates

Templates are in `infrastructure/cloudformation/`, organized by service:

| Template | Stack name | What it creates |
|---|---|---|
| `iam.yaml` | `surfalytics-iam` | S3 policy, Secrets Manager policy, Lambda/ECR/Batch/Glue deploy+run policy, shared execution role |
| `serverless.yaml` | `surfalytics-serverless` | Extra CF + S3 + Lambda permissions for Serverless Framework deploys |
| `batch.yaml` | `surfalytics-batch` | ECR repo, Fargate compute environment, job queue, job definition |
| `glue.yaml` | `surfalytics-glue` | Glue Spark (glueetl) job + dedicated `surfalytics-glue-role` (Glue can't assume the shared role) |
| `glue-python-shell.yaml` | `surfalytics-glue-python-shell` | Glue Python Shell job + dedicated `surfalytics-glue-pyshell-role` (Week 8, plain Python — no Spark) |
| `mwaa.yaml` | `surfalytics-mwaa` | Week 10: self-contained MWAA env (`mw1.micro`) + own VPC (2 public/2 private subnets, 1 NAT), versioned DAGs bucket, `surfalytics-mwaa-execution-role` (MWAA needs airflow-trusted role + private subnets — doesn't import from `surfalytics-iam`) |
| `athena.yaml` | `surfalytics-athena` | Week 11: Glue catalog database (`surfalytics_discord`) + EXTERNAL table (`discord_messages`) over the NDJSON Discord data lake, Athena workgroup (`surfalytics-athena`). Query perms for the ingestion user live in `iam.yaml` (`IngestionAthenaPolicy`) |
| `dbt.yaml` | `surfalytics-dbt` | Week 12: ECR repo (`surfalytics-dbt-athena`) + ECS Fargate task def for the dbt-core image (us-east-1; targets Athena us-west-2). dbt write perms (`DbtTaskRole` + `DbtAccessPolicy`) live in `iam.yaml` |

Deploy order: `iam` first (exports the execution role ARN), then `batch`.

```bash
# Deploy IAM stack (required first)
bash infrastructure/scripts/deploy-stack.sh iam

# Deploy Batch stack (requires iam stack to exist)
BATCH_SUBNET_ID=$(aws ec2 describe-subnets --filters Name=default-for-az,Values=true \
  --query 'Subnets[0].SubnetId' --output text --profile local)
BATCH_SG_ID=$(aws ec2 describe-security-groups --filters Name=group-name,Values=default \
  --query 'SecurityGroups[0].GroupId' --output text --profile local)
BATCH_SUBNET_ID=$BATCH_SUBNET_ID BATCH_SG_ID=$BATCH_SG_ID \
  bash infrastructure/scripts/deploy-stack.sh batch

# Deploy Serverless permissions (only if using Week 4 Serverless Framework)
bash infrastructure/scripts/deploy-stack.sh serverless
```

Stack requires `CAPABILITY_NAMED_IAM` (handled in the deploy script).

## AWS Setup

Infrastructure is managed via CloudFormation using the AWS CLI profile `local` (admin rights). The `local` profile creates the CF stacks. The restricted `surfalytics-s3-ingestion` IAM user (profile `surfalytics-lab`) runs the actual data ingestion.

**Store GitHub token in Secrets Manager:**
```bash
AWS_PROFILE=local bash infrastructure/scripts/push-github-token-to-secrets-manager.sh <token>
```

**Configure ingestion AWS profile from stack outputs:**
```bash
DEPLOY_PROFILE=local bash infrastructure/scripts/configure-lab-ingestion-profile.sh us-east-1
```

## Running the Pipeline

### Week 1 — Local Python
```bash
cd 01_local_python_development
source venv/bin/activate
python src/extract_github_data.py --dry-run --target-rows 100   # test without S3 upload
python src/extract_github_data.py --target-rows 1000            # full run
```

### Week 2 — Docker
```bash
cd 02_docker_container
cp .env.example .env   # fill in credentials
docker build -t surfalytics-github-ingest .
docker run --rm --env-file .env surfalytics-github-ingest --target-rows 1000
```

### Week 3 — AWS Lambda
```bash
cd 03_aws_lambda
bash deploy.sh   # packages + creates/updates Lambda function

aws --profile surfalytics-lab lambda invoke \
  --cli-binary-format raw-in-base64-out \
  --function-name surfalytics-github-ingest \
  --payload '{"target_rows": 1000}' response.json
```

### Week 4 — AWS Lambda (Serverless Framework)
```bash
cd 04_aws_lambda_serverless_deploy
npm install
npm run deploy

aws --profile surfalytics-lab lambda invoke \
  --cli-binary-format raw-in-base64-out \
  --function-name surfalytics-github-ingest-sls-dev \
  --payload '{"target_rows": 1000}' response.json
```

See [`04_aws_lambda_serverless_deploy/README.md`](04_aws_lambda_serverless_deploy/README.md) for `SLS_CF_STACK` config and removal instructions.

### Week 5 — AWS Batch (Fargate)
```bash
# One-time: deploy IAM + Batch stacks (see CloudFormation section above)

# Build + push container image + register job definition
cd 05_aws_batch_for_docker_container
bash deploy.sh

# Submit a job
bash submit_job.sh --target-rows 1000 --wait

# Monitor logs
aws logs tail /aws/batch/surfalytics-github-ingest --follow --profile surfalytics-lab
```

### Week 8 — AWS Glue (Python Shell)
```bash
# One-time: deploy IAM (grants user Glue run perms), then create the role + job
AWS_PROFILE=local bash infrastructure/scripts/deploy-stack.sh iam
AWS_PROFILE=local bash infrastructure/scripts/deploy-stack.sh glue-pyshell

# Upload the plain Python script to S3 (re-run after each edit)
cd 08_aws_glue_python_shell_query_github_api
bash deploy.sh

# Start a job run
bash submit_job.sh --target-rows 1000 --wait

# Monitor logs
aws logs tail /aws-glue/python-jobs/output --follow --profile surfalytics-lab
```
Runs the plain `extract_github_data.py` (no Spark) on a 1/16-DPU Python Shell job. The Week 8 copy
strips `rich` (not preinstalled) and uses `parse_known_args()` so Glue's injected args don't crash
argparse; `requests` is installed via the job's `--additional-python-modules`. Separate from Week 9
(`glue.yaml`): its own role `surfalytics-glue-pyshell-role` and job `surfalytics-github-ingest-glue-pyshell`.
Output is the standard single CSV: `github-data/github_repos_YYYYMMDD_HHMMSS.csv`.

### Week 9 — AWS Glue (PySpark)
```bash
# One-time: deploy IAM (grants user Glue run perms) — see CloudFormation section above
bash infrastructure/scripts/deploy-stack.sh iam

# Upload PySpark script to S3 + deploy the Glue stack (creates surfalytics-glue-role + job)
cd 09_aws_glue_pyspark_query_github_api
bash deploy.sh

# Start a job run
bash submit_job.sh --target-rows 1000 --wait

# Monitor logs
aws logs tail /aws-glue/jobs/output --follow --profile surfalytics-lab
```
Glue can't assume the shared `surfalytics-lambda-github-role`, so `glue.yaml` creates its own
`surfalytics-glue-role`. Output is Spark-native: `github-data/run_YYYYMMDD_HHMMSS/part-*.csv`.

### Week 10 — Amazon MWAA (Managed Airflow)
```bash
# 1. Create the MWAA env + its own VPC (~20–30 min — MWAA is slow to create)
bash infrastructure/scripts/deploy-stack.sh mwaa

# 2. Upload the DAG + requirements.txt to the DAGs bucket (re-run after each edit)
bash infrastructure/scripts/upload-mwaa-dags.sh

# 3. Open the WebserverUrl stack output, unpause + trigger the DAGs
# Monitor logs in the Airflow UI or CloudWatch log group airflow-surfalytics-github-mwaa-Task
```
Two DAGs (both `schedule="@daily"`):
- `github_to_s3_daily` runs `dags/github_ingest.py` in-process — an adaptation of
  `extract_github_data.py` that swaps `rich`→stdlib `logging` and `pandas`→stdlib `csv` (so the only
  MWAA dependency is `requests`). Output: single CSV `github-data/github_repos_*.csv`. Tunable via
  Airflow Variables (`github_target_rows`, `github_s3_bucket`, etc.).
- `glue_spark_to_s3_daily` (`dags/glue_spark_to_s3_dag.py`) only *orchestrates*: boto3
  `StartJobRun` on the Week 9 Glue job `surfalytics-github-ingest-glue`, then polls to completion
  (needs the `surfalytics-glue` stack deployed). The MWAA role's `RunGlueJobs` statement grants
  `glue:StartJobRun`/`GetJobRun`. Output: Spark-native `github-data/run_*/part-*.csv`.

MWAA requires private subnets, so `mwaa.yaml` builds its own VPC + 1 NAT gateway (always-on cost —
see week README for teardown).

### Week 11 — AWS Athena (Discord data lake)
```bash
# 0. One-time: re-deploy IAM so the ingestion user gets Athena query perms
bash infrastructure/scripts/deploy-stack.sh iam

# 1. Convert pretty-printed JSON arrays -> NDJSON, then deploy the Athena stack
cd 11_aws_athena_data_lake
bash deploy.sh                 # add --skip-convert if data is already NDJSON

# 2. Query as the restricted ingestion user (profile surfalytics-lab)
bash run_query.sh --query 'SELECT count(*) FROM surfalytics_discord.discord_messages'
bash run_query.sh sql/sample_queries.sql   # runs the FIRST statement in the file
```
Queries `s3://surfalytics-data-lake-raw/discord/` (Discord message exports, one file per day).
The raw files are **pretty-printed JSON arrays**, which Athena's JSON SerDe can't read (it needs
NDJSON — one object per line), so `src/convert_discord_to_ndjson.py` rewrites them under
`discord_ndjson/<date>/messages.json` and the table points there. The table uses **partition
projection** on a `dt` date column (no crawler / `MSCK` / `ALTER TABLE`). Query results land in
`s3://surfalytics-data-lake-raw/athena-results/`. `sql/create_*.sql` are manual DDL equivalents of
the CloudFormation-managed database/table for running directly in the Athena console.

**Region gotcha:** the `surfalytics-data-lake-raw` bucket is in **us-west-2**, so the Athena
workgroup + Glue catalog (and the Week 11 scripts) run in **us-west-2** — unlike the rest of the
repo (us-east-1). The `surfalytics-iam` stack stays in us-east-1 (IAM is global) but its
`AthenaRegion` param (default `us-west-2`) scopes the `IngestionAthenaPolicy` ARNs to where the
workgroup/catalog actually live.

### Week 12 — dbt-core + Athena (Iceberg)
```bash
# 0. One-time: deploy IAM so the ingestion user + dbt task role get write perms
bash infrastructure/scripts/deploy-stack.sh iam

# 1. Deploy the dbt stack (ECR repo + ECS task def) + build & push the image
cd 12_aws_athena_dbt_core
bash deploy.sh

# 2. Build the Iceberg marts (runs dbt locally against us-west-2 with surfalytics-lab creds)
bash run_dbt_local.sh                       # dbt build
bash run_dbt_local.sh run --select fct_messages

# 3. Query the marts with the Week 11 runner
bash ../11_aws_athena_data_lake/run_query.sh \
  --query 'SELECT count(*) FROM surfalytics_discord_marts.fct_messages'
```
Turns the Week 11 `sample_queries.sql` into a dbt star schema: a staging **view**
(`stg_discord_messages`) over `surfalytics_discord.discord_messages`, then **Iceberg** dims
(`dim_channel`, `dim_author`, `dim_date`) + facts (`fct_messages`, `fct_message_reactions`,
`fct_daily_channel_activity`) in `surfalytics_discord_marts`. dbt uses the **dbt-athena-community**
adapter, the Week 11 engine-v3 workgroup `surfalytics-athena`, and writes Iceberg data to
`s3://surfalytics-data-lake-raw/iceberg/` (separate from the unrelated DuckLake data in
`lakehouse/main/`). dbt creates the marts database itself on first run.

**Region split:** ECR repo + ECS task def (`dbt.yaml`, stack `surfalytics-dbt`) are in **us-east-1**
with the rest of the repo + MWAA; the dbt container targets Athena/Glue/S3 in **us-west-2** via
`DBT_AWS_REGION`. dbt **write** perms live in `iam.yaml` (`DbtTaskRole` + `DbtAccessPolicy`, attached
to both the ingestion user for local runs and the ECS task role). The MWAA DAG
(`10_aws_managed_airflow/dags/discord_dbt_dag.py`, `EcsRunTaskOperator`) is a **paused scaffold** —
enabling it needs `ecs:RunTask`/`iam:PassRole` added to the MWAA role (see DAG header).

## Lambda Deployment — Week 3 (`deploy.sh`)

1. Installs `requests` + `rich` into `package/` folder
2. Zips `package/` + `extract_github_data.py` → `function.zip`
3. Constructs role ARN from account ID (`surfalytics-lambda-github-role`)
4. Creates or updates function `surfalytics-github-ingest`:
   - Runtime: Python 3.11, Handler: `extract_github_data.lambda_handler`
   - Timeout: 300s, Memory: 512 MB
   - Layer: `AWSSDKPandas-Python311:23` (provides pandas/numpy — do NOT bundle them)

## Batch Deployment — Week 5 (`deploy.sh`)

1. Detects account ID via STS
2. Builds Docker image with `--platform linux/amd64` (required for Fargate on Apple Silicon)
3. Pushes to ECR `surfalytics-github-ingest`
4. Registers new job definition revision with the real image URI

## Core Script Architecture

`src/extract_github_data.py` is shared logic across all weeks (each week keeps its own copy):
- **`main()`** — CLI entry point, parses `argparse` args + env vars
- **`lambda_handler(event, context)`** — Lambda entry point, reads config from env vars + event dict overrides
- Both call the same extraction functions

**GitHub token resolution order**: `GITHUB_TOKEN` env var → `GH_TOKEN` env var → AWS Secrets Manager (`surfalytics/data-ingestion/github-token`)

**Rate limit handling**: On 403, script reads `X-RateLimit-Reset` header and sleeps until reset.

## Key Environment Variables

| Variable | Default | Notes |
|---|---|---|
| `AWS_REGION` | `us-east-1` | |
| `S3_BUCKET` | `surfalytics-raw-csv-180795190369` | Set from CF stack output |
| `TARGET_ROWS` | `1000` | Repos to collect |
| `S3_PREFIX` | `github-data` | S3 object prefix |
| `GITHUB_TOKEN_SECRET_NAME` | `surfalytics/data-ingestion/github-token` | Secrets Manager key |

Week 1 uses `AWS_PROFILE`; Week 2/3 use `AWS_ACCESS_KEY_ID` + `AWS_SECRET_ACCESS_KEY` directly; Week 5 uses IAM role assumed by Fargate.

## Currently Deployed Stacks

| Stack | Contents |
|---|---|
| `surfalytics-raw-csv` | S3 bucket, IAM user, access key (base infrastructure) |
| `surfalytics-iam` | S3 policy, Secrets Manager policy, Lambda/ECR/Batch deploy policy, shared execution role |
| `surfalytics-batch` | ECR repo, Fargate compute environment, job queue, job definition |
| `surfalytics-serverless` | Serverless Framework deploy permissions |
| `surfalytics-github-serverless-dev` | Lambda function deployed by Serverless Framework (Week 4) |
| `surfalytics-glue` | Glue Spark job + dedicated `surfalytics-glue-role` (Week 9) |
| `surfalytics-athena` | Glue catalog DB/table over the Discord data lake + Athena workgroup (Week 11) |
| `surfalytics-dbt` | ECR repo + ECS task def for the dbt-core Athena/Iceberg image (Week 12) |
