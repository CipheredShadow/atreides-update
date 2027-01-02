# What it costs: nothing, and how far that goes

Limits of the Workers Free plan as Cloudflare's documentation had them on 2027-01-02:
[pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/),
[Durable Objects limits](https://developers.cloudflare.com/durable-objects/platform/limits/),
[Workers limits](https://developers.cloudflare.com/workers/platform/limits/).

The estimates use what the tests measured: 4 rows written and 3 read for each change, and up to 2 more written when its
answer is cleared after 30 days. An ordinary day is 5 members with 60 changes and 40 connections each. A heavy one is
2,000 changes and 200 connections each.

| | Free each day | Ordinary day | Heavy day |
|---|---|---|---|
| Worker requests | 100,000 | 200 | 1,000 |
| Durable Object requests (20 messages count as 1) | 100,000 | 225 | 1,550 |
| Rows written | 100,000 | 1,800 | 60,000 |
| Rows read | 5,000,000 | under 100,000 | under 1,000,000 |
| Time awake | 13,000 GB-s | under 11,100 even if it never slept | the same |

Storage is 1 GB for one object. At 1 KB a record, 300 new ones every day would take about nine years to fill it, and
most changes replace a record instead of adding one.

## When a limit is reached

Cloudflare refuses requests until 00:00 UTC. It doesn't charge on the free plan. The app goes on offline, keeps what was
written and tries again later and later. Nothing is lost.

## What keeps it low

- The server sleeps while connections stay open, and pings don't wake it.
- Only what changed is sent. Reading progress is sent after a pause, not while scrolling.
- No polling and no timers, other than one alarm for the next comment with a date.
- No pictures, chapters or books are ever stored.
- A phone can't send more than 5 changes a second for long.

**Never add a card or move to a paid plan for this.** Nothing here needs it, and the free plan then can't cost anything.
Check the limits again before changing what is stored or sent.
