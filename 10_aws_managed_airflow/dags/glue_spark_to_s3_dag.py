"""
Week 10 — MWAA DAG: trigger the Week 9 Glue PySpark job and wait for it.

Runs once a day (@daily). A single task starts the existing Glue job
`surfalytics-github-ingest-glue` (created by infrastructure/cloudformation/glue.yaml,
Week 9), then polls until it finishes. The Glue job runs PySpark on Glue's own
compute under its own role (surfalytics-glue-role) and writes Spark-native CSV parts
to s3://<bucket>/github-data/run_YYYYMMDD_HHMMSS/part-*.csv.

This DAG only *runs* the job — it does not create or modify the job definition (that
stays CloudFormation-managed). The MWAA execution role is granted glue:StartJobRun /
glue:GetJobRun in mwaa.yaml.

Tunable from the Airflow UI (Admin -> Variables), all optional:
    glue_job_name       Glue job to run            (default surfalytics-github-ingest-glue)
    glue_target_rows    --TARGET_ROWS override     (default: use the job's own default)
    glue_aws_region     AWS region                 (default us-east-1)
    glue_poll_seconds   seconds between status polls (default 30)
"""

import logging
import time
from datetime import datetime

import boto3
from airflow import DAG
from airflow.exceptions import AirflowException
from airflow.models import Variable
from airflow.operators.python import PythonOperator

logger = logging.getLogger(__name__)

# Glue run states that mean the run has stopped.
TERMINAL_STATES = {"SUCCEEDED", "FAILED", "STOPPED", "TIMEOUT", "ERROR"}
# Safety cap so a stuck run can't pin the worker forever (Glue itself also has a timeout).
MAX_WAIT_SECONDS = 60 * 45


def run_glue_job(**context):
    """Start the existing Glue job and poll until it reaches a terminal state."""
    job_name = Variable.get("glue_job_name", default_var="surfalytics-github-ingest-glue")
    region = Variable.get("glue_aws_region", default_var="us-east-1")
    poll_seconds = int(Variable.get("glue_poll_seconds", default_var=30))
    target_rows = Variable.get("glue_target_rows", default_var=None)

    glue = boto3.client("glue", region_name=region)

    # Only override --TARGET_ROWS when the Variable is set; otherwise use the job's default.
    arguments = {}
    if target_rows:
        arguments["--TARGET_ROWS"] = str(int(target_rows))

    logger.info("Starting Glue job %s (region=%s, args=%s)", job_name, region, arguments)
    run_id = glue.start_job_run(JobName=job_name, Arguments=arguments)["JobRunId"]
    logger.info("Started Glue job run: %s", run_id)

    waited = 0
    while True:
        run = glue.get_job_run(JobName=job_name, RunId=run_id)["JobRun"]
        state = run["JobRunState"]
        logger.info("Glue run %s state: %s", run_id, state)
        if state in TERMINAL_STATES:
            break
        if waited >= MAX_WAIT_SECONDS:
            raise AirflowException(
                f"Glue job {job_name} run {run_id} did not finish within {MAX_WAIT_SECONDS}s "
                f"(last state {state})"
            )
        time.sleep(poll_seconds)
        waited += poll_seconds

    if state != "SUCCEEDED":
        error = run.get("ErrorMessage", "(no error message)")
        raise AirflowException(f"Glue job {job_name} run {run_id} ended in {state}: {error}")

    logger.info("Glue job %s run %s SUCCEEDED", job_name, run_id)
    return run_id


default_args = {
    "owner": "surfalytics",
    "retries": 1,
}

with DAG(
    dag_id="glue_spark_to_s3_daily",
    description="Trigger the Week 9 Glue PySpark job (surfalytics-github-ingest-glue) and wait, daily.",
    schedule="@daily",
    start_date=datetime(2026, 1, 1),
    catchup=False,
    max_active_runs=1,
    default_args=default_args,
    tags=["github", "ingestion", "s3", "glue", "spark"],
) as dag:
    run_glue = PythonOperator(
        task_id="run_glue_pyspark_job",
        python_callable=run_glue_job,
    )
