# Exercise 4 — Managed Service for Apache Flink (stretch)

> **Stretch exercise — the most advanced of the week.** Exercises 1–3 *move* data (read it, store
> it, react to it). This one *computes* over the stream as it flows: live aggregations like
> "events per type per minute." This is **stream processing**, and the tool is **Apache Flink**,
> run for you by **Amazon Managed Service for Apache Flink**.

## What you'll learn

- The difference between **transporting** a stream and **processing** it.
- What a **window** is — how you do math over an endless stream that never "ends."
- What **state** means in streaming, and why Flink can do things a single Lambda batch can't.

## The concept in plain English

Everything so far treated records one at a time, or in a small batch, and then forgot them. But
many real questions span *many* records over *time*:

- "How many stars per minute, per repo?"
- "Which repo is trending in the last 5 minutes?"
- "Alert me if commits drop to zero for 10 minutes."

You can't answer those by looking at one record. And the stream never ends, so you can't "wait for
all the data." The fix is a **window**: you slice the endless belt into chunks of *time* and compute
within each chunk.

- **Tumbling window** — fixed, back-to-back slices: `[0–1min] [1–2min] [2–3min]…`. Each record lands
  in exactly one window. (Great for "count per minute.")
- **Sliding window** — overlapping slices that move forward (e.g. "last 5 min, recomputed every
  1 min"). Each record can be in several windows.

To count across records, Flink has to *remember* running totals between records — that memory is
called **state**. Flink manages this state reliably (even across failures, via checkpoints), which
is exactly what a plain Lambda batch *can't* do on its own.

**Managed Service for Apache Flink** runs this engine for you — you supply the Flink application
(SQL or PyFlink) and AWS handles the servers, scaling, and checkpoints.

## Key terms

| Term | Meaning |
|---|---|
| **Stream processing** | Computing results continuously over data in motion (vs. storing it). |
| **Apache Flink** | The open-source engine that does stateful stream processing. |
| **Window** | A time slice you aggregate over (tumbling = fixed; sliding = overlapping). |
| **Tumbling window** | Non-overlapping, back-to-back time buckets (e.g. every 1 minute). |
| **State** | The running data Flink remembers between records (e.g. a running count). |
| **Checkpoint** | A saved snapshot of state so processing survives a restart. |
| **Event time** | Using the timestamp *inside* the record, not when it arrived (handles late data). |

## How it works

```
                     ┌──────────────────────────────┐
  (Ex 1 producer) ──►│   surfalytics-events-stream   │
                     └──────────────┬───────────────┘
                                    │  Flink app reads the stream
                                    ▼
                     ┌──────────────────────────────┐
                     │  Managed Apache Flink         │  GROUP BY event_type,
                     │  (tumbling 1-min windows)     │  TUMBLE(ts, 1 min)
                     └──────────────┬───────────────┘
                                    │  emits one row per window per type
                                    ▼
                       S3 / CloudWatch  (e.g. "10:31 star=42 commit=88")
```

## When to use it / trade-offs

- **Use Flink** when you need **real-time analytics** — aggregations, joins, pattern detection,
  anomaly alerts — computed continuously over the stream, with correct handling of time and late
  data.
- **Trade-offs:**
  - It's the **heaviest** option here: more concepts (windows, state, event time, checkpoints), and
    Managed Flink runs always-on compute, so it costs more than Lambda/Firehose at rest.
  - Overkill if you only need to store data (use Firehose) or react per-event (use Lambda).
- **vs. Exercise 3:** a Lambda sees one batch and forgets it; Flink remembers state across the whole
  stream, which is what makes windowed aggregation possible.

## What we'll build (preview — no code yet)

In the lab you'll later add:

1. A **Flink application** (`flink_app.py`, PyFlink — or equivalent Flink SQL) that reads
   `surfalytics-events-stream`, groups by `event_type` over a **1-minute tumbling window**, and
   counts events per type.
2. A **Managed Service for Apache Flink** application (CloudFormation, kept in its own
   `surfalytics-kinesis-flink` stack because it's optional and heavier) with a dedicated role.
3. A **sink** that writes the per-window counts to S3 or CloudWatch.

You'll run the Exercise 1 producer and watch one row of counts appear per minute, per event type.

## Further reading

- [What is Amazon Managed Service for Apache Flink?](https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html)
- [Apache Flink — windows](https://nightlies.apache.org/flink/flink-docs-stable/docs/dev/datastream/operators/windows/)
- [Flink SQL tumbling windows (TUMBLE)](https://nightlies.apache.org/flink/flink-docs-stable/docs/dev/table/sql/queries/window-tvf/)

⬅️ Prev: [Exercise 3 — Lambda consumer](../03_lambda_consumer/) ·
➡️ Next: [Exercise 5 — Amazon MSK](../05_msk_managed_kafka/) ·
🏁 Back to [Week 15 overview](../)
