# Exercise 2 — Amazon Data Firehose → S3

> In Exercise 1 you wrote your own consumer to read the stream. That's a lot of work just to save
> data. **Amazon Data Firehose** (formerly Kinesis Data Firehose) is the "I just want this landed
> in S3" button — a fully managed consumer that you configure instead of code.

## What you'll learn

- How Firehose acts as a **managed consumer** that needs **zero consumer code**.
- What **buffering** is, and how it controls how often files appear in S3.
- Why this is the standard way to turn a stream into a **data lake** you can later query.

## The concept in plain English

Back to the conveyor belt. In Exercise 1 *you* stood at the end of the belt picking up every box.
Firehose is a **robot you hire** to stand there instead. You tell the robot:

> "Watch this belt. Collect boxes into a crate. When the crate hits **5 MB** *or* **60 seconds**
> pass — whichever comes first — tape it shut and drop it in the S3 warehouse."

That "collect until size-or-time" rule is **buffering**. It's why Firehose writes *batched files*
rather than one tiny file per record (millions of tiny files would be slow and expensive to query).

You write no loop, no iterator logic, no scaling code. You point Firehose at the stream, point it at
an S3 bucket, set the buffer, and it runs forever.

## Key terms

| Term | Meaning |
|---|---|
| **Delivery stream** | A Firehose pipeline: one source → one destination. |
| **Source** | Where Firehose reads from — here, the Exercise 1 Kinesis Data Stream. |
| **Destination** | Where it writes — here, an S3 bucket prefix. |
| **Buffer (size / interval)** | Collect records until *N* MB or *N* seconds, then write one file. |
| **Buffering hint** | The size/time thresholds you set (smaller = more, smaller files, lower latency). |
| **Dynamic partitioning** | *(advanced)* Folder layout in S3 based on record contents (e.g. by date). |

## How it works

```
                     ┌──────────────────────────────┐
  (Ex 1 producer) ──►│   surfalytics-events-stream   │
                     └──────────────┬───────────────┘
                                    │  Firehose reads as a consumer
                                    ▼
                     ┌──────────────────────────────┐
                     │   Amazon Data Firehose        │  buffers: 5 MB or 60s
                     │   (delivery stream)           │
                     └──────────────┬───────────────┘
                                    │  writes batched files
                                    ▼
                     s3://surfalytics-raw-csv-<acct>/kinesis-events/YYYY/MM/DD/...
```

Note this is the *same* stream from Exercise 1 — Firehose is just a second consumer attached to it.
Your Exercise 1 polling consumer could still run at the same time and see the same records.

## When to use it / trade-offs

- **Use Firehose** when your goal is simply "capture the stream into storage (S3) for later
  querying" and you don't need custom per-record logic. It's the easiest, cheapest-to-operate path
  to a data lake. No servers, no code, automatic retries.
- **Trade-offs:**
  - It's **not instant** — records appear in S3 only after the buffer flushes (seconds to minutes).
  - It only *delivers*; it doesn't *react*. If you need to run logic on each event (send an alert,
    update a counter), that's Exercise 3 (Lambda) or Exercise 4 (Flink).
- This pairs naturally with **Athena** (Week 11): once events land as JSON in S3, you can put a
  table over them and run SQL.

## What we'll build (preview — no code yet)

In the lab you'll later add:

1. A **Firehose delivery stream** (CloudFormation) whose **source** is the Exercise 1 stream and
   whose **destination** is `s3://surfalytics-raw-csv-<acct>/kinesis-events/`, with a small buffer
   (e.g. 5 MB / 60 s) so files land quickly during the lab.
2. A **delivery role** (`surfalytics-kinesis-firehose-role`) that lets Firehose read the stream and
   write to S3.
3. *(Optional)* A Glue/Athena table over `kinesis-events/` so you can `SELECT` the events — a direct
   callback to Week 11.

You'll run the Exercise 1 producer, wait a minute, then list the S3 prefix and watch files appear
without having written a single line of consumer code.

## Further reading

- [What is Amazon Data Firehose?](https://docs.aws.amazon.com/firehose/latest/dev/what-is-this-service.html)
- [Buffering hints](https://docs.aws.amazon.com/firehose/latest/dev/buffering-hints.html)
- [Source: Kinesis Data Stream → Firehose](https://docs.aws.amazon.com/firehose/latest/dev/writing-with-kinesis-streams.html)

⬅️ Prev: [Exercise 1 — Kinesis Data Streams](../01_kinesis_data_streams/) ·
➡️ Next: [Exercise 3 — Lambda consumer](../03_lambda_consumer/)
