# Week 8 — AWS Glue (Python Shell)

This exercise runs the **same plain Python script** as Week 1/3 (`extract_github_data.py`) on a
fully managed **AWS Glue Python Shell** job — no Spark, no containers, no servers. Glue reads the
script from S3, runs it on a 1/16-DPU worker, and the script uploads the CSV to S3 just like the
other weeks.

| Week | Compute | You manage |
|---|---|---|
| 3 | Lambda | function package + layer |
| 5 | Batch on Fargate | Docker image + ECR |
| **8** | **Glue Python Shell** | **just a `.py` file in S3** |
| 9 | Glue PySpark (`glueetl`) | a Spark `.py` file in S3 |

Infrastructure lives in the shared CloudFormation folder:
[`infrastructure/cloudformation/glue-python-shell.yaml`](../infrastructure/cloudformation/glue-python-shell.yaml).
It is separate from Week 9's `glue.yaml` (PySpark) so both Glue scenarios can coexist — this one
owns `surfalytics-glue-pyshell-role` and the job `surfalytics-github-ingest-glue-pyshell`.

## Why a separate copy of the script?

Glue Python Shell preinstalls `boto3` / `pandas` / `numpy` but **not** `rich`. This week's copy of
`src/extract_github_data.py` therefore uses standard-library `logging` instead of `rich`, and
`parse_args()` uses `parse_known_args()` so the reserved arguments Glue injects into `sys.argv`
(e.g. `--job-name`) don't crash argparse. `requests` is installed at run time via the job's
`--additional-python-modules` argument.

## Prerequisites

1. **IAM stack** deployed (grants the `surfalytics-s3-ingestion` user `glue:StartJobRun` /
   `glue:GetJobRun` and `/aws-glue/*` log read).
2. **GitHub token** stored in Secrets Manager
   (`AWS_PROFILE=local bash infrastructure/scripts/push-github-token-to-secrets-manager.sh <token>`).

## Deploy (one-time, admin `local` profile)

```bash
# Pick up Glue run permissions for surfalytics-s3-ingestion (idempotent)
AWS_PROFILE=local bash infrastructure/scripts/deploy-stack.sh iam

# Create the dedicated Glue role + Python Shell job
AWS_PROFILE=local bash infrastructure/scripts/deploy-stack.sh glue-pyshell
```

## Upload the script (restricted `surfalytics-lab` profile)

Glue reads the script from S3 on every run, so re-run this after each edit:

```bash
cd 08_aws_glue_python_shell_query_github_api
bash deploy.sh
```

## Run a job

```bash
bash submit_job.sh                          # uses the job's default target rows (1000)
bash submit_job.sh --target-rows 100 --wait # smaller run, block until it finishes
```

## Monitor

```bash
aws logs tail /aws-glue/python-jobs/output --follow --profile surfalytics-lab
aws logs tail /aws-glue/python-jobs/error  --follow --profile surfalytics-lab

# Confirm the CSV landed
aws s3 ls s3://surfalytics-raw-csv-<account-id>/github-data/ --profile surfalytics-lab
```

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| `EntityNotFoundException` on start | Job not deployed — run `deploy-stack.sh glue-pyshell`. |
| Run fails immediately reading the script | Script not uploaded — run `bash deploy.sh`. |
| `ModuleNotFoundError: requests` | The `--additional-python-modules requests` arg was removed from the job. |
| `AccessDenied` writing to S3 | Token secret/bucket name mismatch, or the Glue role's S3/Secrets policy was edited. |
| `No token found` in logs | GitHub token missing from Secrets Manager (see Prerequisites). |
