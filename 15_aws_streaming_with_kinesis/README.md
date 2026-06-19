# Week 15 — Streaming on AWS with Kinesis

> **Tutorial week.** This folder teaches the *concepts* of real-time streaming on AWS before
> you write any code. Read the four exercise tutorials in order — each one explains a service,
> shows how the data flows, and previews the hands-on lab you'll build later. No AWS resources
> are created just by reading.

## Batch vs. streaming — why this week is different

Everything you've done so far in this repo has been **batch**: you run a job, it grabs a chunk of
data (1,000 GitHub repos), writes a file, and exits. The data sits still and you process it on a
schedule.

**Streaming** flips that. Data arrives *continuously*, one small event at a time — clicks, sensor
readings, log lines, app events — and you process it as it flows, often within seconds. There's no
"end of file." The pipeline is always on.

| | Batch (Weeks 1–14) | Streaming (this week) |
|---|---|---|
| Data shape | Big files, processed in chunks | Many tiny records, processed continuously |
| Trigger | Schedule / manual run | Always-on; reacts to each event |
| Latency | Minutes to hours | Seconds |
| Example | "Extract 1,000 repos to CSV" | "Count events as they happen" |
| AWS service | Glue, Batch, Lambda (one-shot) | **Kinesis** + Firehose + Lambda + Flink |

## The learning path

Work through these in order — each builds on the one before it. They all read from a single
**synthetic event generator** (a tiny program that invents fake events like
`{repo, actor, event_type, timestamp}`), so there's no GitHub token, no API rate limit, and the
data is the same every time you run it.

| # | Exercise | Service | One-line idea |
|---|----------|---------|---------------|
| 1 | [`01_kinesis_data_streams`](01_kinesis_data_streams/) | Kinesis Data Streams | Put events onto a stream and read them back yourself. |
| 2 | [`02_data_firehose_to_s3`](02_data_firehose_to_s3/) | Amazon Data Firehose | Let AWS automatically save the stream to S3 — no consumer code. |
| 3 | [`03_lambda_consumer`](03_lambda_consumer/) | Lambda event source mapping | Have events *trigger* a function automatically as they arrive. |
| 4 | [`04_managed_flink`](04_managed_flink/) | Managed Service for Apache Flink | *(stretch)* Do real-time math over the stream (windowed counts). |
| 5 | [`05_msk_managed_kafka`](05_msk_managed_kafka/) | Amazon MSK (Managed Kafka) | *(stretch)* Run the same producer/consumer idea on Apache Kafka instead of Kinesis. |

A good mental model for the whole week:

```
                         ┌─────────────► (Ex 1) You read it yourself with a polling consumer
                         │
 synthetic   ┌────────┐  ├─────────────► (Ex 2) Firehose auto-saves it to S3
 events ───► │ STREAM │ ─┤
 generator   └────────┘  ├─────────────► (Ex 3) Lambda runs for each batch of events
                         │
                         └─────────────► (Ex 4) Flink computes live aggregates
```

The same stream (Exercise 1) feeds three different ways of *consuming* it (Exercises 2–4). That's
the key insight: **one stream, many consumers.** Exercise 5 then re-runs the producer/consumer idea
on a *different engine* — Apache Kafka via MSK — so you can compare the two.

## Glossary (the words you'll keep seeing)

| Term | Plain meaning |
|---|---|
| **Event / Record** | One small piece of data (e.g. "user X starred repo Y at 10:32"). |
| **Stream** | An always-on, ordered pipe that holds recent records (a conveyor belt). |
| **Producer** | Anything that *puts* records onto the stream (our generator). |
| **Consumer** | Anything that *reads* records off the stream (your script, Firehose, Lambda, Flink). |
| **Shard** | One "lane" of a stream. More shards = more throughput. |
| **Partition key** | A label on each record that decides which shard it goes to. |
| **Iterator** | A bookmark that says "start reading from here" (oldest record, or newest). |
| **Buffer** | Firehose's waiting room — it collects records until enough size/time passes, then writes one S3 file. |
| **Event source mapping** | The AWS wiring that pushes stream records into a Lambda automatically. |
| **Window** | In Flink, a slice of time you aggregate over (e.g. "events per 1-minute window"). |

## Prerequisites (for the later build pass — not needed just to read)

- An AWS account and the AWS CLI configured. This repo uses two profiles:
  - `local` — admin, deploys infrastructure.
  - `surfalytics-lab` — restricted user, runs the producer/consumer.
- Python 3.11 + `boto3` (for the producer/consumer you'll write later).
- Region `us-east-1`, consistent with the rest of the repo.

## ⚠️ Cost & teardown

Kinesis Data Streams and Firehose **bill while they exist**, even when idle (a stream is "always
on" by definition). These tutorials cost nothing to *read*. When you later build and run the labs,
**delete the stacks the same day**:

```bash
aws cloudformation delete-stack --stack-name surfalytics-kinesis
```

## Further reading

- [What is Amazon Kinesis Data Streams?](https://docs.aws.amazon.com/streams/latest/dev/introduction.html)
- [Streaming data on AWS (overview)](https://aws.amazon.com/streaming-data/)
