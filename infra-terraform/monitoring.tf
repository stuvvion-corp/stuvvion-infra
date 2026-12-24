# Monitor externo: Route 53 consulta desde fuera de AWS us-east-1 y avisa por correo si el servicio no responde UP.
# Vacío (por defecto): no crea nada. Actívalo después de desplegar; antes solo mandaría alarmas.
# Las métricas de Route 53 solo existen en us-east-1, que es la región de este proveedor.
resource "aws_route53_health_check" "service" {
  for_each          = var.monitored_hosts
  type              = "HTTPS_STR_MATCH"
  fqdn              = each.value
  port              = 443
  resource_path     = "/actuator/health"
  search_string     = "\"status\":\"UP\""
  request_interval  = 30
  failure_threshold = 3
  tags              = { Name = "${var.project}-${each.key}" }
}

resource "aws_sns_topic" "monitoring" {
  count = length(var.monitored_hosts) > 0 ? 1 : 0
  name  = "${var.project}-monitoring"
}

# AWS envía un correo para confirmar la suscripción: sin confirmarlo no llega ninguna alarma.
resource "aws_sns_topic_subscription" "monitoring" {
  count     = length(var.monitored_hosts) > 0 ? 1 : 0
  topic_arn = aws_sns_topic.monitoring[0].arn
  protocol  = "email"
  endpoint  = var.monitoring_alert_email
}

resource "aws_cloudwatch_metric_alarm" "service_down" {
  for_each            = var.monitored_hosts
  alarm_name          = "${var.project}-${each.key}-down"
  alarm_description   = "https://${each.value}/actuator/health no responde UP"
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  dimensions          = { HealthCheckId = aws_route53_health_check.service[each.key].id }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.monitoring[0].arn]
  ok_actions          = [aws_sns_topic.monitoring[0].arn]

  lifecycle {
    precondition {
      condition     = var.monitoring_alert_email != ""
      error_message = "monitoring_alert_email es obligatorio si monitored_hosts tiene algo."
    }
  }
}
