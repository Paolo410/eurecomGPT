# Phase 6 — Review of PR #12 (an agent's Terraform)

---

## The three faults

For each: which resource and line, what is wrong relative to `SPEC.md`, what it would have
**cost or exposed** had you approved it, and the fix (the corrected HCL, verbatim).

**Fault A**

<!--answer:fault_a_where-->
`google_cloud_run_v2_service.chat`, the `scaling` block, line 125 (`min_instance_count = 1`).
<!--/answer-->

<!--answer:fault_a_what-->
The spec asks for `min_instance_count = 0`, because nothing may run while idle. With 1, one instance stays on and is billed day and night, even with no users. The comment about cold starts makes it look like a good idea, so it is easy to approve.
<!--/answer-->

<!--answer:fault_a_fix-->
```hcl
scaling {
  min_instance_count = 0
  max_instance_count = 3
}
```
<!--/answer-->

**Fault B**

<!--answer:fault_b_where-->
`google_project_iam_member.chat_roles`, line 69 (`"roles/bigquery.dataViewer"`).
<!--/answer-->

<!--answer:fault_b_what-->
The spec wants a custom role with exactly `bigquery.tables.get` and `bigquery.tables.getData`, instead of a broad viewer role. `dataViewer` on the project lets a public service read every dataset, including the request logs. If the service were compromised, all of that data would be exposed.
<!--/answer-->

<!--answer:fault_b_fix-->
```hcl
resource "google_project_iam_custom_role" "chat_bq_reader" {
  role_id     = "${replace(var.service_name, "-", "")}BigQueryReader"
  title       = "Chat BigQuery Reader (Terraform)"
  permissions = ["bigquery.tables.get", "bigquery.tables.getData"]
}

resource "google_project_iam_member" "chat_roles" {
  for_each = toset([
    "roles/bigquery.jobUser",
    "roles/datastore.user",
  ])
  project = var.project
  role    = each.key
  member  = "serviceAccount:${google_service_account.chat.email}"
}

resource "google_project_iam_member" "chat_custom_role" {
  project = var.project
  role    = google_project_iam_custom_role.chat_bq_reader.id
  member  = "serviceAccount:${google_service_account.chat.email}"
}
```
<!--/answer-->

**Fault C**

<!--answer:fault_c_where-->
`google_logging_project_sink.requests_to_bq`, lines 196-203: `unique_writer_identity = true` is missing, and so is the `google_bigquery_dataset_iam_member` that should follow it.
<!--/answer-->

<!--answer:fault_c_what-->
The sink writes to BigQuery as its own identity, and nobody gives that identity write access to `eurecomgpt_logs`. The apply succeeds and the service works, but no log row ever arrives. You only notice when you query the logs and find nothing.
<!--/answer-->

<!--answer:fault_c_fix-->
```hcl
resource "google_logging_project_sink" "requests_to_bq" {
  name                   = "${var.service_name}-requests-to-bq"
  destination            = "bigquery.googleapis.com/projects/${var.project}/datasets/${google_bigquery_dataset.logs.dataset_id}"
  filter                 = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${var.service_name}\" AND log_name = \"projects/${var.project}/logs/run.googleapis.com%2Frequests\""
  unique_writer_identity = true
  bigquery_options {
    use_partitioned_tables = true
  }
}

resource "google_bigquery_dataset_iam_member" "sink_writer" {
  dataset_id = google_bigquery_dataset.logs.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.requests_to_bq.writer_identity
}
```
<!--/answer-->

---

## Verdict

Would you approve this PR after the three fixes, or is there anything else you would change
before it reaches your project? Which of the three faults would have been hardest to notice
*after* apply, and how would you have found out? (~60 words)

<!--answer:verdict-->
Only after the three fixes. I would also set `cpu_idle = true`, so that CPU is billed only during requests, and add the `sink_writer_identity` output that the spec asks for. Fault C is the hardest to notice: A shows up on the bill and B in a review of the permissions, but C gives no error at all. I would find it by sending some traffic and checking that rows arrive in the logs dataset.
<!--/answer-->
