# Phase 6 — Capstone Post-mortem

---

## 1. Facts from your runs

Numbers only.

| | Value |
|---|---|
| Resources Terraform created (`terraform.resource_count`) | <!--answer:tf_resource_count-->23<!--/answer--> |
| Load test: requests sent (`loadtest.requests`) | <!--answer:load_requests-->912<!--/answer--> |
| Load test: p50 latency, ms (`loadtest.latency_ms.p50`) | <!--answer:load_p50_ms-->493.1<!--/answer--> |
| Load test: p99 latency, ms (`loadtest.latency_ms.p99`) | <!--answer:load_p99_ms-->59601.7<!--/answer--> |
| Peak Cloud Run instances during the test (`loadtest.max_instances`) | <!--answer:load_max_instances-->3<!--/answer--> |
| Resources left in state after destroy (`destroyed.resources_remaining`) | <!--answer:tf_remaining-->TODO<!--/answer--> |

---

## 2. Infrastructure as code

**From zero, and back.** What did `terraform apply` create that you had built by hand across
Phases 4 and 5, and what did it *not* create (and why not)? After `terraform destroy`, what
still exists in your project, and why is that the right split? (~80 words)

<!--answer:iac_scope-->
`terraform apply` rebuilt what I had made by hand in Phases 4 and 5: the service account with its roles, the custom BigQuery role, the TF-IDF table and the public Cloud Run service. It also added what I never had: the alert, the log metric and the log sink. It did not create the bucket with the model and the Parquet, the Firestore database or the image. After the destroy those remain, together with the enabled APIs. The split is right because infrastructure can be rebuilt from code in minutes, while data can't.
<!--/answer-->

**Something broke.** Every capstone hits at least one apply or destroy error — a missing API, a
permission the sink needed, a name already taken, an ordering problem. Describe one you hit,
what the error said, how you diagnosed it, and what the fix was. (~70 words)

<!--answer:what_broke-->
The first apply could not create the Cloud Run service: `Error 403: Permission 'artifactregistry.repositories.downloadArtifacts' denied`. This was not the planned 403 on IAM. Whoever deploys a service must be able to read its image, and the role list of Task 1 has nothing for Artifact Registry. The agent had suspected it before the apply, when it tried to read `chat:v2` and was refused. The fix was `artifactregistry.reader` on that one repository. The 18 resources already created stayed in place. A first retry failed because I had not granted the role yet, and the next one added the other 5.
<!--/answer-->

---

## 3. Elasticity, measured

**Explain the scale-out.** Using your numbers from section 1: why did Cloud Run reach the peak
instance count it did — which setting in `main.tf` decided that, and what would have happened
with Cloud Run's default concurrency of 80? Where does the p99 latency come from? (~90 words)

<!--answer:elasticity_explanation-->
My first test, with 20 clients for 120 s, failed: 54% of the 214 requests were errors. One `/chat` keeps a CPU busy for over 20 s, so 20 at once are too many for 3 instances. The numbers above come from 8 clients for 300 s, with 3.95% errors.

Cloud Run went up to 3 instances because each one takes at most 5 requests (`max_instance_request_concurrency = 5`), so 8 clients don't fit in one, and `max_instance_count = 3` is the cap. With the default of 80, all 8 could have stayed on one instance, sharing one CPU. The p99 comes from `/chat`: it is only about 5% of the requests, but it takes about 30 s.
<!--/answer-->

**The log sink.** Paste the query you wrote yourself against the request-log table in BigQuery
— not the worked example from Task 6 — and one line of its result. (verbatim)

<!--answer:log_sink_query-->
```sql
SELECT
  CASE WHEN httpRequest.requestUrl LIKE '%/chat' THEN '/chat'
       WHEN httpRequest.requestUrl LIKE '%/health' THEN '/health'
       ELSE '/sessions/.../messages' END AS endpoint,
  COUNT(*) AS n,
  COUNTIF(httpRequest.status = 429) AS rejected_429,
  ROUND(APPROX_QUANTILES(IF(httpRequest.status = 200, httpRequest.latency, NULL), 100)[OFFSET(50)], 3) AS p50_s,
  ROUND(APPROX_QUANTILES(IF(httpRequest.status = 200, httpRequest.latency, NULL), 100)[OFFSET(99)], 3) AS p99_s
FROM `malugani-eurecomgpt.eurecomgpt_logs.run_googleapis_com_requests`
WHERE timestamp BETWEEN '2026-12-22 16:55:40' AND '2026-12-22 17:01:30'
GROUP BY endpoint
ORDER BY p99_s DESC
```

Result, first line: `/chat | n = 43 | rejected_429 = 2 | p50_s = 29.335 | p99_s = 74.061`

The other two endpoints have a p99 under 0.3 s, so the slow tail of the whole test comes from `/chat`. In my table `latency` is already a `FLOAT`, not a string like `0.153s`, so it needs no conversion.
<!--/answer-->

---

## 4. At 1,000× scale

**What breaks first.** If a thousand times more users arrived tomorrow, which component of the
stack you built — the Cloud Run service, Firestore, the BigQuery retrieval query, the model
download at startup, the single region — fails first, how would you know (which metric or alert),
and what is the first change you would make? (~100 words)

<!--answer:scale_1000x-->
The Cloud Run service fails first, and I have already seen it happen with 20 clients. Each `/chat` runs the model on one CPU for over 20 s, and there are at most 3 instances, so new requests are rejected.

I would see `instance_count` stuck at 3, latency going up and many 429s in `request_count`. My alert would probably miss it: it only watches 5xx, and in the second test every rejection was a 429, so I would add those too.

The first change would be to move the model to a separate service with a GPU. More instances alone would only multiply the cost. After that I would look at the BigQuery query made on every message, and at the single region.
<!--/answer-->
