# Observability as code: an alerting policy, a log-based metric and a log sink.
#
# Core Services M4 showed you these in the console. Here they are resources, created and
# destroyed with the service they watch — which is the only way a fleet of services stays
# monitored. You fill the two TODO blocks; the notification channel and the IAM plumbing
# that lets the sink write to BigQuery are provided.

# ---- Where alerts go ------------------------------------------------------------------- #
resource "google_monitoring_notification_channel" "email" {
  display_name = "EurecomGPT on-call (${var.alert_email})"
  type         = "email"
  labels       = { email_address = var.alert_email }
  depends_on   = [google_project_service.apis]
}

# ---- Alerting policy: the service is returning errors ----------------------------------- #
resource "google_monitoring_alert_policy" "chat_5xx" {
  display_name = "${var.service_name}: 5xx responses"
  combiner     = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]

  conditions {
    display_name = "5xx rate above threshold"
    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${var.service_name}\" AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code_class = \"5xx\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0.1     # errors per second, i.e. about 6 per minute
      duration        = "60s"   # must hold for a minute: a single blip does not page

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"   # request_count is a counter: compare a rate, not a raw count
      }

      trigger {
        count = 1
      }
    }
  }

  documentation {
    content   = "The ${var.service_name} Cloud Run service is returning 5xx. Check Logs Explorer for the revision, then `terraform apply` a fix."
    mime_type = "text/markdown"
  }
}

# ---- Log-based metric: count server errors in the application log ----------------------- #
resource "google_logging_metric" "chat_errors" {
  name   = "${var.service_name}_errors"
  filter = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${var.service_name}\" AND severity >= ERROR"
  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
  }
}

# ---- Log sink: request logs to BigQuery, queryable with SQL ----------------------------- #
resource "google_logging_project_sink" "requests_to_bq" {
  name        = "${var.service_name}-requests-to-bq"
  destination = "bigquery.googleapis.com/projects/${var.project}/datasets/${google_bigquery_dataset.logs.dataset_id}"
  # Only this service's request log, not its application logs.
  filter                 = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${var.service_name}\" AND log_name = \"projects/${var.project}/logs/run.googleapis.com%2Frequests\""
  unique_writer_identity = true   # its own service account, granted write access below

  bigquery_options {
    use_partitioned_tables = true
  }
}

# The sink writes as its own identity; without this binding every export silently fails.
resource "google_bigquery_dataset_iam_member" "sink_writer" {
  dataset_id = google_bigquery_dataset.logs.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.requests_to_bq.writer_identity
}
