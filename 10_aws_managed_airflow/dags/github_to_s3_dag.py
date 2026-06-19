"""
Week 10 — MWAA DAG: extract GitHub repositories daily and save to S3.

Runs once a day (@daily). A single PythonOperator task calls
github_ingest.run_ingestion(), which fetches public repos from the GitHub API and
uploads a timestamped CSV to s3://<bucket>/github-data/. All logging from the task
goes to CloudWatch via the MWAA Task log group.

Tunable from the Airflow UI (Admin -> Variables), all optional:
    github_target_rows  number of repos to collect   (default 1000)
    github_s3_bucket    destination bucket            (default surfalytics-raw-csv)
    github_s3_prefix    S3 key prefix                 (default github-data)
    github_aws_region   AWS region                    (default us-east-1)
"""

from datetime import datetime

from airflow import DAG
from airflow.models import Variable
from airflow.operators.python import PythonOperator

import github_ingest


def extract_github_to_s3(**context):
    """Task callable: read config from Airflow Variables and run the ingestion."""
    target_rows = int(Variable.get("github_target_rows", default_var=1000))
    # Empty/unset bucket -> let run_ingestion derive surfalytics-raw-csv-<account> via STS.
    s3_bucket = Variable.get("github_s3_bucket", default_var="") or None
    s3_prefix = Variable.get("github_s3_prefix", default_var="github-data")
    aws_region = Variable.get("github_aws_region", default_var="us-east-1")

    key = github_ingest.run_ingestion(
        target_rows=target_rows,
        s3_bucket=s3_bucket,
        s3_prefix=s3_prefix,
        aws_region=aws_region,
    )
    # Push the written key to XCom so it's visible in the UI / downstream tasks.
    return key


default_args = {
    "owner": "surfalytics",
    "retries": 1,
}

with DAG(
    dag_id="github_to_s3_daily",
    description="Extract public GitHub repositories and save a CSV to S3, daily.",
    schedule="@daily",
    start_date=datetime(2026, 1, 1),
    catchup=False,
    max_active_runs=1,
    default_args=default_args,
    tags=["github", "ingestion", "s3"],
) as dag:
    extract = PythonOperator(
        task_id="extract_github_to_s3",
        python_callable=extract_github_to_s3,
    )
