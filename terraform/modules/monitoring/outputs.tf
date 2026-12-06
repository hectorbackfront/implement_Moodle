# TODO: Exponha aqui outros ARNs caso integre mais consumidores de alerta

output "sns_topic_arn" {
  description = "ARN do tópico SNS de alertas do Moodle"
  value       = aws_sns_topic.alerts.arn
}

output "aiops_lambda_name" {
  description = "Nome da Lambda que analisa os alarmes com IA"
  value       = aws_lambda_function.aiops.function_name
}

output "alarm_names" {
  description = "Nomes dos alarmes criados"
  value = [
    aws_cloudwatch_metric_alarm.ec2_status_check.alarm_name,
    aws_cloudwatch_metric_alarm.ec2_cpu_high.alarm_name,
    aws_cloudwatch_metric_alarm.ec2_cpu_anomaly.alarm_name,
    aws_cloudwatch_metric_alarm.rds_cpu_high.alarm_name,
    aws_cloudwatch_metric_alarm.rds_free_storage_low.alarm_name,
  ]
}
