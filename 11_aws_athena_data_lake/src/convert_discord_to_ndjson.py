#!/usr/bin/env python3
"""Convert pretty-printed Discord JSON arrays into NDJSON for Athena.

The raw exports under s3://<bucket>/<source-prefix>/<YYYY-MM-DD>/messages.json are
pretty-printed JSON *arrays* (one `[ {...}, {...} ]` document per file). Athena's
JSON SerDe reads one JSON object per line (NDJSON) and cannot parse a top-level
array, so it returns nulls/errors against the raw files.

This script reads each daily array and rewrites it as NDJSON (one message object
per line) under <dest-prefix>/<YYYY-MM-DD>/messages.json, which the Glue/Athena
table in infrastructure/cloudformation/athena.yaml points at.

The per-line layout (`json.dumps(obj)`) is exactly what a JSON-emitting ETL job
should write directly going forward — this converter is the reference for that.

Usage:
    python convert_discord_to_ndjson.py                 # convert every day
    python convert_discord_to_ndjson.py --dry-run       # list work, write nothing
    python convert_discord_to_ndjson.py --date 2023-11-13
"""
import argparse
import json
import re
import sys

import boto3

DATE_RE = re.compile(r"(\d{4}-\d{2}-\d{2})")


def parse_args():
    p = argparse.ArgumentParser(description="Convert Discord JSON arrays to NDJSON for Athena.")
    p.add_argument("--bucket", default="surfalytics-data-lake-raw", help="S3 bucket (default: surfalytics-data-lake-raw)")
    p.add_argument("--source-prefix", default="discord", help="Source prefix of pretty-printed arrays (default: discord)")
    p.add_argument("--dest-prefix", default="discord_ndjson", help="Destination prefix for NDJSON (default: discord_ndjson)")
    p.add_argument("--date", default=None, help="Only convert this single day (YYYY-MM-DD)")
    p.add_argument("--profile", default=None, help="AWS profile (default: environment/default chain)")
    p.add_argument("--dry-run", action="store_true", help="List what would be converted without writing")
    return p.parse_args()


def iter_source_keys(s3, bucket, source_prefix, only_date):
    """Yield (date, key) for every messages.json under the source prefix."""
    paginator = s3.get_paginator("list_objects_v2")
    prefix = source_prefix.rstrip("/") + "/"
    for page in paginator.paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            key = obj["Key"]
            if not key.endswith(".json"):
                continue
            match = DATE_RE.search(key)
            if not match:
                continue
            date = match.group(1)
            if only_date and date != only_date:
                continue
            yield date, key


def to_ndjson(records):
    """Serialize a list of objects as NDJSON text (one compact object per line)."""
    return "\n".join(json.dumps(rec, ensure_ascii=False, separators=(",", ":")) for rec in records) + "\n"


def main():
    args = parse_args()
    session = boto3.Session(profile_name=args.profile) if args.profile else boto3.Session()
    s3 = session.client("s3")

    keys = list(iter_source_keys(s3, args.bucket, args.source_prefix, args.date))
    if not keys:
        print(f"No source files found under s3://{args.bucket}/{args.source_prefix}/", file=sys.stderr)
        return 1

    dest_prefix = args.dest_prefix.rstrip("/")
    total_messages = 0
    print(f"Found {len(keys)} source file(s) under s3://{args.bucket}/{args.source_prefix}/")

    for date, key in sorted(keys):
        body = s3.get_object(Bucket=args.bucket, Key=key)["Body"].read()
        try:
            records = json.loads(body)
        except json.JSONDecodeError as exc:
            print(f"  SKIP  {key}: not valid JSON ({exc})", file=sys.stderr)
            continue
        if not isinstance(records, list):
            # Already NDJSON or a single object — wrap so we still produce valid output.
            records = [records]

        dest_key = f"{dest_prefix}/{date}/messages.json"
        total_messages += len(records)
        if args.dry_run:
            print(f"  DRY   {key} -> s3://{args.bucket}/{dest_key} ({len(records)} messages)")
            continue

        s3.put_object(
            Bucket=args.bucket,
            Key=dest_key,
            Body=to_ndjson(records).encode("utf-8"),
            ContentType="application/x-ndjson",
        )
        print(f"  OK    {key} -> s3://{args.bucket}/{dest_key} ({len(records)} messages)")

    verb = "Would convert" if args.dry_run else "Converted"
    print(f"\n{verb} {total_messages} messages across {len(keys)} day(s) into s3://{args.bucket}/{dest_prefix}/")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
