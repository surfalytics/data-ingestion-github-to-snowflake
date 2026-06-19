"""
Extract public GitHub repositories and write them to S3 as CSV — AWS Glue (Spark) job.

This is the PySpark / Glue ETL counterpart of 03_aws_lambda/src/extract_github_data.py.
The GitHub /repositories endpoint is paginated and single-node, so we fetch on the
Spark driver (reusing the proven Lambda logic), build a Spark DataFrame from the rows,
and write it out with Spark's native CSV writer.

Output layout (Spark-native, partitioned): a folder of part-*.csv files at
  s3://<bucket>/<prefix>/run_<YYYYMMDD_HHMMSS>/

Job arguments (Glue DefaultArguments / --arguments, read via getResolvedOptions):
  --S3_BUCKET                 destination bucket (required)
  --S3_PREFIX                 key prefix (default github-data)
  --TARGET_ROWS               repos to collect (default 1000)
  --GITHUB_TOKEN_SECRET_NAME  Secrets Manager secret name for the GitHub PAT
"""

import json
import logging
import os
import sys
import time
from datetime import datetime, timezone

import boto3
import requests

from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from pyspark.sql.types import (
    BooleanType,
    LongType,
    StringType,
    StructField,
    StructType,
)

# --- Settings ---

GITHUB_API = "https://api.github.com/repositories"
DEFAULT_SECRET_NAME = "surfalytics/data-ingestion/github-token"
DEFAULT_S3_PREFIX = "github-data"
DEFAULT_TARGET_ROWS = 1000

# --- Logging (plain — rich is not available on Glue) ---

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
logger = logging.getLogger("github-glue-ingest")


# --- Output schema (17 fields, in CSV column order) ---
# Explicit schema avoids Spark type-inference failures on None / mixed columns.
# Note: the GitHub /repositories listing returns a minimal object, so several of
# these (e.g. stargazers_count, language, *_at) are commonly null — matching the
# Lambda's behaviour exactly.

SCHEMA = StructType([
    StructField("id", LongType(), False),
    StructField("name", StringType(), True),
    StructField("full_name", StringType(), True),
    StructField("owner_login", StringType(), True),
    StructField("html_url", StringType(), True),
    StructField("description", StringType(), True),
    StructField("fork", BooleanType(), True),
    StructField("language", StringType(), True),
    StructField("stargazers_count", LongType(), True),
    StructField("forks_count", LongType(), True),
    StructField("open_issues_count", LongType(), True),
    StructField("size", LongType(), True),
    StructField("created_at", StringType(), True),
    StructField("updated_at", StringType(), True),
    StructField("pushed_at", StringType(), True),
    StructField("archived", BooleanType(), True),
    StructField("default_branch", StringType(), True),
])

FIELD_ORDER = [f.name for f in SCHEMA.fields]


# --- GitHub Token ---


def get_github_token():
    """
    Get the GitHub API token.

    Checks environment variables (GITHUB_TOKEN / GH_TOKEN) first, then falls back
    to AWS Secrets Manager (secret named in GITHUB_TOKEN_SECRET_NAME). The secret
    may be a plain token string or a JSON object.

    Returns:
        str or None: The token string, or None if no token was found.
    """
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        return token.strip()

    secret_name = os.environ.get("GITHUB_TOKEN_SECRET_NAME", DEFAULT_SECRET_NAME)
    logger.info("Looking for token in Secrets Manager: %s", secret_name)
    try:
        client = boto3.client("secretsmanager")
        resp = client.get_secret_value(SecretId=secret_name)
        secret = resp["SecretString"].strip()
    except Exception as e:  # noqa: BLE001 — log and continue unauthenticated
        logger.warning("Could not get token from Secrets Manager: %s", e)
        return None

    if secret.startswith("{"):
        try:
            data = json.loads(secret)
            for key in ("github_token", "token", "GITHUB_TOKEN", "gh_token"):
                if key in data:
                    return data[key].strip()
        except json.JSONDecodeError:
            pass

    return secret


# --- GitHub API ---


def create_session(token):
    """Create a requests.Session with the GitHub Accept header and optional Bearer token."""
    session = requests.Session()
    session.headers["Accept"] = "application/vnd.github+json"
    if token:
        session.headers["Authorization"] = f"Bearer {token}"
    return session


def fetch_repos_page(session, since_id):
    """
    Fetch one page (up to 100) of repositories using `since` pagination.
    On HTTP 403 rate-limit, waits until X-RateLimit-Reset and retries once.
    """
    params = {"per_page": 100}
    if since_id is not None:
        params["since"] = since_id

    response = session.get(GITHUB_API, params=params, timeout=30)

    if response.status_code == 403 and "rate limit" in response.text.lower():
        reset_time = float(response.headers.get("X-RateLimit-Reset", time.time() + 60))
        wait = max(reset_time - time.time(), 0) + 2
        logger.warning("Rate limited. Waiting %.0f seconds...", wait)
        time.sleep(wait)
        response = session.get(GITHUB_API, params=params, timeout=30)

    response.raise_for_status()
    return response.json()


def pick_fields(repo):
    """Pick the 17 fields we care about from a single GitHub repository object."""
    owner = repo.get("owner") or {}
    return {
        "id": repo["id"],
        "name": repo.get("name"),
        "full_name": repo.get("full_name"),
        "owner_login": owner.get("login"),
        "html_url": repo.get("html_url"),
        "description": (repo.get("description") or "")[:2000],
        "fork": repo.get("fork"),
        "language": repo.get("language"),
        "stargazers_count": repo.get("stargazers_count"),
        "forks_count": repo.get("forks_count"),
        "open_issues_count": repo.get("open_issues_count"),
        "size": repo.get("size"),
        "created_at": repo.get("created_at"),
        "updated_at": repo.get("updated_at"),
        "pushed_at": repo.get("pushed_at"),
        "archived": repo.get("archived"),
        "default_branch": repo.get("default_branch"),
    }


def collect_repos(session, target_rows):
    """Fetch repositories page by page until we reach target_rows."""
    rows = []
    since_id = None

    while len(rows) < target_rows:
        repos = fetch_repos_page(session, since_id)
        if not repos:
            logger.warning("No more repositories returned")
            break

        for repo in repos:
            rows.append(pick_fields(repo))

        since_id = repos[-1]["id"]
        logger.info("Collected %s rows (target %s)", len(rows), target_rows)

    return rows[:target_rows]


# --- Spark output ---


def write_to_s3(spark, rows, bucket, prefix):
    """
    Build a Spark DataFrame from the collected rows and write it as CSV.

    Writes Spark-native partitioned output (a folder of part-*.csv files) under a
    timestamped prefix: s3://<bucket>/<prefix>/run_<YYYYMMDD_HHMMSS>/
    """
    # Convert dicts to tuples in the schema's column order for a robust, typed DataFrame.
    tuples = [tuple(r[name] for name in FIELD_ORDER) for r in rows]
    df = spark.createDataFrame(tuples, schema=SCHEMA)

    timestamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
    out_path = f"s3://{bucket}/{prefix}/run_{timestamp}/"

    logger.info("Writing %s rows to %s ...", df.count(), out_path)
    (
        df.coalesce(1)
        .write.mode("overwrite")
        .option("header", "true")
        .csv(out_path)
    )
    logger.info("Wrote CSV to %s", out_path)
    return out_path


# --- Main ---


def main():
    args = getResolvedOptions(
        sys.argv,
        ["JOB_NAME", "S3_BUCKET", "S3_PREFIX", "TARGET_ROWS", "GITHUB_TOKEN_SECRET_NAME"],
    )

    # Make the secret name visible to get_github_token() (env-var lookup path).
    os.environ["GITHUB_TOKEN_SECRET_NAME"] = args["GITHUB_TOKEN_SECRET_NAME"]

    bucket = args["S3_BUCKET"]
    prefix = args.get("S3_PREFIX") or DEFAULT_S3_PREFIX
    target_rows = int(args.get("TARGET_ROWS") or DEFAULT_TARGET_ROWS)

    # Init Glue / Spark.
    sc = SparkContext.getOrCreate()
    glue_context = GlueContext(sc)
    spark = glue_context.spark_session
    job = Job(glue_context)
    job.init(args["JOB_NAME"], args)

    logger.info("Glue job start: target_rows=%s, bucket=%s, prefix=%s", target_rows, bucket, prefix)

    token = get_github_token()
    if token:
        logger.info("GitHub token found — 5,000 requests/hour")
    else:
        logger.warning("No token found — 60 requests/hour (unauthenticated)")

    session = create_session(token)
    rows = collect_repos(session, target_rows)
    logger.info("Collected %s rows total", len(rows))

    if not rows:
        raise RuntimeError("No rows collected")

    write_to_s3(spark, rows, bucket, prefix)

    job.commit()
    logger.info("Done.")


if __name__ == "__main__":
    main()
