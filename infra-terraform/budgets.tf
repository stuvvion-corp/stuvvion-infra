# 4 staged alerts on the monthly cost against the $200 credit (the $185 one triggers the Month-4 audit).
resource "aws_budgets_budget" "credit" {
  provider     = aws.use1
  for_each     = { for t in var.budget_thresholds_usd : tostring(t) => t }
  name         = "${var.project}-spend-${each.key}usd"
  budget_type  = "COST"
  limit_amount = tostring(each.value)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_alert_email]
  }
}
