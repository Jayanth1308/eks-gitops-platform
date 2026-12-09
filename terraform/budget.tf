# A cost guardrail that lives with the cluster: email at 50% of the monthly
# budget spent, and when the forecast passes 100%. It covers the whole
# account, not just these resources: a tag filter only works once the tag is
# activated for cost allocation, which takes up to a day, and a guardrail
# that is blind for the first day of a test run is not much of a guardrail.

resource "aws_budgets_budget" "this" {
  count = var.budget_email == "" ? 0 : 1

  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}
