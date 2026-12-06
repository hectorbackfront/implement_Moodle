# Runbook RB-01: Moodle fora do ar ou lento

## Trigger
- Alarme `moodle-ec2-status-check-failed`, `moodle-ec2-cpu-high` ou `moodle-ec2-cpu-anomaly` no SNS `moodle-alerts`
- `scripts/health-check.sh` falhando
- Usuários relatando erro 5xx ou lentidão

## Severidade: P1 (fora do ar) / P3 (lento, mas respondendo)

## Diagnóstico (< 2 min)
1. O Moodle responde?
   ```bash
   ./scripts/health-check.sh "http://$(terraform -chdir=terraform output -raw moodle_public_dns)"
   ```
2. A EC2 está de pé e passando nos status checks?
   ```bash
   aws ec2 describe-instance-status --include-all-instances \
     --instance-ids "$(aws ec2 describe-instances --filters Name=tag:Name,Values=moodle-ec2 \
       --query 'Reservations[0].Instances[0].InstanceId' --output text)"
   ```
3. O contêiner está rodando? Houve deploy recente?
   ```bash
   ssh ec2-user@<ip> 'cd /opt/moodle && sudo docker compose ps && sudo docker stats --no-stream && tail -5 .deploy/history.log'
   ```
4. O que a IA disse sobre o alarme (Lambda de AIOps)?
   ```bash
   aws logs tail /aws/lambda/moodle-aiops-analyzer --since 30m
   ```
5. Confirmar a causa: se houve deploy nos últimos 30 min e o problema começou logo depois, a causa é o deploy (seguir **RB-03**). Se a EC2 falha no status check, é infraestrutura. Se a CPU está alta sem deploy, é carga.

## Ação Imediata
- **Status check falhou:** `aws ec2 reboot-instances --instance-ids <id>`. Se não voltar em 5 min: `terraform -chdir=terraform apply -replace=module.compute.aws_instance.this` (o Moodle sobe de novo pelo `user_data.sh`; os dados estão no RDS).
- **Contêiner parado:** `sudo docker compose up -d` em `/opt/moodle`.
- **CPU alta sem deploy:** colocar o site em manutenção para conter a carga e investigar:
  ```bash
  sudo docker compose exec moodle php /var/www/html/admin/cli/maintenance.php --enable
  ```

## Ação via Feature Flag (se aplicável)
O Moodle não tem feature flags como o código da TechNova, mas tem chaves equivalentes via CLI, que desligam funcionalidades sem redeploy:
```bash
# desliga o cron pesado temporariamente (o cron roda fora do horário de pico)
sudo docker compose exec moodle php /var/www/html/admin/cli/cfg.php --name=cron_enabled --set=0
# modo manutenção (só admins entram) — liga e desliga sem trocar imagem
sudo docker compose exec moodle php /var/www/html/admin/cli/maintenance.php --enable
sudo docker compose exec moodle php /var/www/html/admin/cli/maintenance.php --disable
```

## Verificação
- [ ] `./scripts/health-check.sh <url>` retorna `[✓] Moodle está respondendo`
- [ ] Alarmes voltaram para `OK`: `aws cloudwatch describe-alarms --alarm-name-prefix moodle- --query 'MetricAlarms[].[AlarmName,StateValue]' --output table`
- [ ] Modo manutenção e `cron_enabled` restaurados, se foram alterados
- [ ] Registrar início, detecção e recuperação para calcular o MTTR

## Escalação
- 15 min sem diagnóstico: responsável pela infraestrutura (dono do repositório, ver `CODEOWNERS`)
- 30 min fora do ar: avisar a coordenação do curso que o Moodle está indisponível
