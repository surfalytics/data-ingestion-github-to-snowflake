# Week 9 — AWS Glue (PySpark)

Run the GitHub ingestion as an **AWS Glue Spark (ETL) job**. Same 17 fields, same S3 bucket as every other week — but the data is materialized as a Spark DataFrame and written with Spark's native CSV writer on a fully managed Spark cluster.

The GitHub `/repositories` endpoint is paginated and single-node, so the script fetches on the Spark **driver** (reusing the Lambda logic from Week 3), then builds a DataFrame and writes it out. This is the educational contrast with Week 8 (Glue *Python Shell*, non-Spark): same data, real Spark session and Glue job.

## Why AWS Glue (Spark)?

| Topic | Week 3 (Lambda) | Week 9 (Glue Spark) |
|---|---|---|
| Where it runs | Lambda (single function) | Managed Spark cluster (Glue workers) |
| Runtime model | One process | Spark driver + executors |
| Max runtime | 15 min | Hours (job `Timeout`, default 20 min here) |
| IAM | Shared `surfalytics-lambda-github-role` | **Dedicated** `surfalytics-glue-role` (Glue can't assume the shared role) |
| Output | Single `github_repos_*.csv` (boto3) | Spark-native folder `run_<ts>/part-*.csv` |
| Code location | Zipped + uploaded to Lambda | PySpark script in S3, read at run time |

## Prerequisites

- AWS CLI v2 with admin profile `local` (deploys CloudFormation) and `surfalytics-lab` profile (`surfalytics-s3-ingestion` user, starts the job)
- S3 bucket `surfalytics-raw-csv-<account>` already exists (Week 1–4 prerequisite)
- GitHub token stored in Secrets Manager (`surfalytics/data-ingestion/github-token`)
- IAM stack `surfalytics-iam` deployed (the ingestion user needs Glue run permissions — see step 1)

## Files

| File | Purpose |
|---|---|
| `src/extract_github_data_spark.py` | PySpark Glue job — fetch on driver, write DataFrame to S3 |
| `deploy.sh` | Upload script to S3 → deploy/update the `surfalytics-glue` stack |
| `submit_job.sh` | Start a Glue job run with `--target-rows`, optional `--wait` |
| `.env.example` | Local env vars for the scripts (not injected into the job) |
| `requirements.txt` | Local-reference deps; Glue provides the runtime |

## One-time Setup

### 1. Update the IAM stack

`iam.yaml` now grants the `surfalytics-s3-ingestion` user Glue run permissions (`glue:StartJobRun`, `GetJobRun`, etc.) so `submit_job.sh` works under the `surfalytics-lab` profile. The dedicated Glue **service** role is created by the Glue stack itself (next step).

```bash
bash infrastructure/scripts/deploy-stack.sh iam
```

### 2. Deploy the Glue stack (handled by `deploy.sh`)

`deploy.sh` uploads the PySpark script to S3 first, then deploys the stack — the Glue job's `ScriptLocation` points at that S3 object. Run from this folder:

```bash
cd 09_aws_glue_pyspark_query_github_api
bash deploy.sh
```

This creates:
- IAM role `surfalytics-glue-role` (trusted by `glue.amazonaws.com`, `AWSGlueServiceRole` + scoped S3/Secrets access)
- Glue job `surfalytics-github-ingest-glue` (Glue 4.0, `G.1X`, 2 workers)
- Script object `s3://surfalytics-raw-csv-<account>/glue-scripts/extract_github_data_spark.py`

Re-running `deploy.sh` re-uploads the script; Glue reads it fresh from S3 at the next run (no re-register needed).

## Submit a Job

```bash
bash submit_job.sh                            # 1000 repos
bash submit_job.sh --target-rows 100          # quick smoke test
bash submit_job.sh --target-rows 100 --wait   # block until the run finishes
```

## Monitor

```bash
# Run state
aws glue get-job-run --job-name surfalytics-github-ingest-glue --run-id <RUN_ID> \
  --profile surfalytics-lab --query 'JobRun.JobRunState'

# Stream logs
aws logs tail /aws-glue/jobs/output --follow --profile surfalytics-lab
aws logs tail /aws-glue/jobs/error  --follow --profile surfalytics-lab
```

## Verify S3 Output

```bash
aws s3 ls s3://surfalytics-raw-csv-<account>/github-data/ --recursive --profile surfalytics-lab
# expect: github-data/run_YYYYMMDD_HHMMSS/part-00000-*.csv  (with a 17-column header)
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `AccessDeniedException` on `start-job-run` | Re-deploy `surfalytics-iam` so the user has the `GlueRun` policy statement |
| `EntityNotFoundException` / script not found | Run `deploy.sh` — it uploads the script to S3 before the job can run |
| `ModuleNotFoundError: requests` | Confirm `--additional-python-modules requests==2.32.3` is in the job's default arguments (set in `glue.yaml`) |
| Run `FAILED` with token errors | Verify the secret exists: `aws secretsmanager describe-secret --secret-id surfalytics/data-ingestion/github-token --profile surfalytics-lab`. Without a token the job still runs at 60 req/hour |
| Glue job can't read/write S3 | The `surfalytics-glue-role` S3 policy is scoped to `surfalytics-raw-csv-<account>` — check the bucket name matches your account |
| Many null columns in output | Expected — the GitHub `/repositories` listing returns a minimal object; `stargazers_count`, `language`, `*_at`, etc. are not populated on the list endpoint (same as the Lambda) |
