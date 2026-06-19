# Exercise 3 — Lambda consumer (event source mapping)

> Firehose (Exercise 2) saves the stream but doesn't *do* anything with each event. When you need
> to **run code** for every event — count it, validate it, alert on it — without managing a server
> or a polling loop, you attach a **Lambda** to the stream. AWS pushes the records to you.

## What you'll learn

- What an **event source mapping** is and how it differs from the polling consumer in Exercise 1.
- That Lambda receives records in **batches**, and how batch size/window control that.
- Why this is the go-to "react to each event" pattern — serverless, auto-scaling, no loop to write.

## The concept in plain English

In Exercise 1, *you* kept walking up to the conveyor belt asking "anything new? anything new?" —
that's **polling**, and you have to keep a program running to do it.

With a Lambda, you flip the direction. You hand AWS a function and say *"whenever a batch of boxes
piles up on the belt, hand them to my function."* Now you don't poll — AWS **pushes** records to
you and starts your function only when there's work. When the stream is quiet, nothing runs (and
you pay nothing). When it's busy, AWS runs more copies of your function in parallel.

The invisible wiring that does this — "watch this stream, batch up records, invoke that function" —
is the **event source mapping**. You don't write it; you declare it once and AWS manages the polling
behind the scenes.

Your function receives an **event** object containing a *list* of records (a batch), not one record
at a time. So your handler loops over `event["Records"]`, decodes each one (they arrive
base64-encoded), and does its thing.

## Key terms

| Term | Meaning |
|---|---|
| **Lambda function** | A piece of code AWS runs on demand — no server to manage. |
| **Event source mapping** | The managed link that polls the stream and invokes your Lambda with batches. |
| **Batch** | A group of records delivered in one invocation (you set the max). |
| **Batch size** | Max records per invocation (e.g. up to 10,000). |
| **Batch window** | Max seconds to wait while filling a batch before invoking anyway. |
| **Starting position** | Like Exercise 1's iterator: `TRIM_HORIZON` or `LATEST`. |
| **Concurrency** | How many copies of your function run at once (scales with shards). |

## How it works

```
                     ┌──────────────────────────────┐
  (Ex 1 producer) ──►│   surfalytics-events-stream   │
                     └──────────────┬───────────────┘
                                    │  Event Source Mapping
                                    │  (AWS polls + batches for you)
                                    ▼
                     ┌──────────────────────────────┐
                     │  Lambda: surfalytics-kinesis- │  runs once per batch:
                     │  consumer (lambda_consumer.py)│  decode → count → log
                     └──────────────┬───────────────┘
                                    ▼
                          CloudWatch Logs (per-batch summary)
```

## When to use it / trade-offs

- **Use a Lambda consumer** when you need to *act* on events in near-real-time but the work per
  event is small and stateless-ish: filtering, enrichment, validation, writing to a database,
  firing alerts. It scales automatically and you pay only when events flow.
- **Trade-offs:**
  - Each invocation sees only its **own batch** — it has no built-in memory of previous batches.
    So "count events per minute across the whole stream" is awkward here (you'd need an external
    store). That kind of *stateful, windowed* math is what Exercise 4 (Flink) is for.
  - A poison record can stall a shard if you don't handle errors (AWS retries the batch). Real
    pipelines configure error handling / a dead-letter destination.
- **vs. Exercise 1:** same data, but you delete the polling loop, the server, and the scaling logic.
- **vs. Exercise 2:** Firehose *stores*; Lambda *reacts*. They're often used together (Firehose
  archives everything to S3 *and* a Lambda reacts to it).

## What we'll build (preview — no code yet)

In the lab you'll later add:

1. A **Lambda function** (`lambda_consumer.py`) whose handler loops over `event["Records"]`,
   base64-decodes each Kinesis record, parses the JSON event, and logs a per-batch summary
   (e.g. "got 37 records, 12 stars / 20 commits / 5 PRs").
2. An **event source mapping** wiring the function to `surfalytics-events-stream` with a small batch
   size and short batch window (so you see invocations quickly during the lab).
3. A dedicated **role** (`surfalytics-kinesis-lambda-role`) granting `kinesis:GetRecords` and
   CloudWatch Logs.

You'll run the Exercise 1 producer and tail the Lambda's CloudWatch logs to watch batches arrive.

## Further reading

- [Using Lambda with Kinesis Data Streams](https://docs.aws.amazon.com/lambda/latest/dg/with-kinesis.html)
- [Lambda event source mappings](https://docs.aws.amazon.com/lambda/latest/dg/invocation-eventsourcemapping.html)
- [Batching behavior & error handling](https://docs.aws.amazon.com/lambda/latest/dg/with-kinesis.html#services-kinesis-batchfailurereporting)

⬅️ Prev: [Exercise 2 — Data Firehose to S3](../02_data_firehose_to_s3/) ·
➡️ Next: [Exercise 4 — Managed Flink](../04_managed_flink/)
