# TODO: Em produção, troque a LabRole por uma role dedicada com menor privilégio
#
# Módulo de monitoramento (Aula 12 — Rollback Strategies e AIOps)
#
#   CloudWatch Alarms ──► SNS (moodle-alerts) ──► Lambda aiops-analyzer ──► Bedrock
#                                         └─────► e-mail (opcional)
#
# - Alarmes estáticos: status check da EC2, CPU da EC2, CPU e disco do RDS
# - Alarme de anomalia (AIOps): banda aprendida pelo CloudWatch para a CPU da EC2
# - A Lambda recebe o alarme, busca o histórico da métrica e pede ao Bedrock
#   severidade, causa provável e ação sugerida. Sem Bedrock, cai numa análise
#   por regras (mesmo formato de saída).
#
# O Learner Lab não permite criar roles IAM, por isso a Lambda usa a LabRole.

data "aws_iam_role" "lab" {
  name = "LabRole"
}

# -----------------------------------------------------------------------------
# SNS — canal único de alertas
# -----------------------------------------------------------------------------
resource "aws_sns_topic" "alerts" {
  name = "${var.name_prefix}-alerts"

  tags = {
    Name = "${var.name_prefix}-alerts"
  }
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# -----------------------------------------------------------------------------
# Alarmes estáticos
# -----------------------------------------------------------------------------

# A EC2 falhou no status check (hardware/rede/SO): Moodle fora do ar.
resource "aws_cloudwatch_metric_alarm" "ec2_status_check" {
  alarm_name          = "${var.name_prefix}-ec2-status-check-failed"
  alarm_description   = "EC2 do Moodle falhou no status check. Runbook: docs/runbooks/RB-01-moodle-fora-do-ar.md"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "breaching"
  dimensions          = { InstanceId = var.instance_id }
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "ec2_cpu_high" {
  alarm_name          = "${var.name_prefix}-ec2-cpu-high"
  alarm_description   = "CPU da EC2 do Moodle acima de ${var.cpu_threshold}% por 10 min. Runbook: docs/runbooks/RB-01-moodle-fora-do-ar.md"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.cpu_threshold
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
  dimensions          = { InstanceId = var.instance_id }
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "rds_cpu_high" {
  alarm_name          = "${var.name_prefix}-rds-cpu-high"
  alarm_description   = "CPU do RDS acima de 80% por 10 min. Runbook: docs/runbooks/RB-02-banco-indisponivel.md"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
  dimensions          = { DBInstanceIdentifier = var.db_identifier }
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "rds_free_storage_low" {
  alarm_name          = "${var.name_prefix}-rds-free-storage-low"
  alarm_description   = "Pouco espaço livre no RDS. Runbook: docs/runbooks/RB-02-banco-indisponivel.md"
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 1
  threshold           = var.db_free_storage_threshold_bytes
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "missing"
  dimensions          = { DBInstanceIdentifier = var.db_identifier }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

# -----------------------------------------------------------------------------
# AIOps — alarme por detecção de anomalia
# O CloudWatch aprende o padrão da métrica (hora do dia, dia da semana) e
# dispara quando o valor sai da banda esperada, sem limiar fixo.
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "ec2_cpu_anomaly" {
  alarm_name          = "${var.name_prefix}-ec2-cpu-anomaly"
  alarm_description   = "CPU da EC2 fora da banda esperada (detecção de anomalia). Runbook: docs/runbooks/RB-01-moodle-fora-do-ar.md"
  comparison_operator = "GreaterThanUpperThreshold"
  evaluation_periods  = 3
  threshold_metric_id = "band"
  treat_missing_data  = "missing"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]

  metric_query {
    id          = "cpu"
    return_data = true

    metric {
      namespace   = "AWS/EC2"
      metric_name = "CPUUtilization"
      period      = 300
      stat        = "Average"
      dimensions  = { InstanceId = var.instance_id }
    }
  }

  metric_query {
    id          = "band"
    expression  = "ANOMALY_DETECTION_BAND(cpu, ${var.anomaly_band_width})"
    label       = "CPUUtilization (esperado)"
    return_data = true
  }
}

# -----------------------------------------------------------------------------
# Lambda aiops-analyzer
# -----------------------------------------------------------------------------
data "archive_file" "aiops" {
  type        = "zip"
  source_file = "${path.module}/lambda/aiops_analyzer.py"
  output_path = "${path.module}/lambda/aiops_analyzer.zip"
}

resource "aws_cloudwatch_log_group" "aiops" {
  name              = "/aws/lambda/${var.name_prefix}-aiops-analyzer"
  retention_in_days = 7
}

resource "aws_lambda_function" "aiops" {
  function_name    = "${var.name_prefix}-aiops-analyzer"
  role             = data.aws_iam_role.lab.arn
  runtime          = "python3.12"
  handler          = "aiops_analyzer.lambda_handler"
  filename         = data.archive_file.aiops.output_path
  source_code_hash = data.archive_file.aiops.output_base64sha256
  timeout          = 60
  memory_size      = 256

  environment {
    variables = {
      BEDROCK_MODEL_ID = var.bedrock_model_id
      ENABLE_BEDROCK   = tostring(var.enable_bedrock)
      RUNBOOK_BASE_URL = "https://github.com/hectorbackfront/implement_Moodle/blob/main/docs/runbooks"
    }
  }

  depends_on = [aws_cloudwatch_log_group.aiops]
}

resource "aws_lambda_permission" "sns" {
  statement_id  = "AllowSNSInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.aiops.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alerts.arn
}

resource "aws_sns_topic_subscription" "aiops" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.aiops.arn
}
