# Runbook RB-02: Banco de dados (RDS) indisponível ou degradado

## Trigger
- Alarme `moodle-rds-cpu-high` ou `moodle-rds-free-storage-low`
- Moodle exibindo "Error reading from database" / "Database connection failed"

## Severidade: P1 (sem conexão) / P2 (lento ou disco acabando)

## Diagnóstico (< 2 min)
1. Estado da instância RDS:
   ```bash
   aws rds describe-db-instances --db-instance-identifier moodle-db \
     --query 'DBInstances[0].[DBInstanceStatus,AllocatedStorage,Endpoint.Address]' --output table
   ```
2. Espaço livre e CPU da última hora:
   ```bash
   aws cloudwatch get-metric-statistics --namespace AWS/RDS --metric-name FreeStorageSpace \
     --dimensions Name=DBInstanceIdentifier,Value=moodle-db --statistics Minimum --period 300 \
     --start-time "$(date -u -d '-1 hour' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)"
   ```
3. A EC2 alcança o banco? (o RDS é privado, só a EC2 chega nele)
   ```bash
   ssh ec2-user@<ip> 'sudo docker compose -f /opt/moodle/docker-compose.yml exec moodle \
     bash -c "timeout 3 bash -c \"</dev/tcp/\$MOODLE_DATABASE_HOST/5432\" && echo porta-ok"'
   ```
4. Confirmar a causa: status diferente de `available` = problema no RDS; disponível mas sem porta = Security Group; CPU alta = carga/consultas.

## Ação Imediata
- **RDS parado (o Learner Lab para tudo ao fim da sessão):** `aws rds start-db-instance --db-instance-identifier moodle-db` e aguardar `available` (~5 min).
- **Disco acabando:** aumentar `allocated_storage` em `terraform/modules/database/main.tf` e `terraform apply` (aumento é online, não derruba).
- **CPU alta:** desligar o cron do Moodle (ver RB-01, feature flag) e conferir relatórios pesados em execução.
- **Antes de qualquer mudança arriscada:** snapshot
  ```bash
  aws rds create-db-snapshot --db-instance-identifier moodle-db --db-snapshot-identifier moodle-db-$(date +%Y%m%d%H%M)
  ```

## Ação via Feature Flag (se aplicável)
`cron_enabled=0` e modo manutenção (comandos em RB-01) reduzem a carga no banco sem redeploy.

## Verificação
- [ ] `DBInstanceStatus` = `available`
- [ ] Moodle abre a página de login (`./scripts/health-check.sh <url>`)
- [ ] Alarmes `moodle-rds-*` em `OK`

## Escalação
- 10 min com o banco fora: P1, acionar o responsável da infraestrutura
- Perda de dados suspeita: restaurar o último snapshot em instância nova e comparar antes de trocar
