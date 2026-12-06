# Runbook: Reboot/reinício do RDS derruba o Moodle por alguns segundos

> Gerado pelo DevOps Guardian a partir de Game Day de 06/12/2026, experimento E5 (docs/evidencias/aula-14/gameday-2026-12-06.md). Revisar antes de usar em produção.

## Trigger
- Página de login do Moodle com erro de banco por alguns segundos
- Evento do RDS `DB instance shutdown` (aws rds describe-events)
- Manutenção do RDS, reboot manual ou fim/início de sessão do Learner Lab

## Severidade: P2

## Diagnóstico (< 2 min)
1. Ver os eventos recentes do RDS (o evento pode chegar com atraso de alguns segundos)
   ```bash
   aws rds describe-events --source-type db-instance --source-identifier moodle-db --duration 30
   ```
2. Checar o Moodle do ponto de vista do usuário (formulário de login)
   ```bash
   curl -s http://<ip>/login/index.php | grep -c 'name="username"'
   ```
3. Não confiar só no status do painel: no Game Day o RDS ainda mostrava `rebooting` mais de 1 minuto depois de o Moodle já ter voltado

## Ação Imediata
- Se foi reboot/manutenção: aguardar. No Game Day o Moodle voltou sozinho em 16 s (o banco ficou fora ~7 s), sem reiniciar o contêiner.
- Se passar de 5 min: seguir o RB-02 (banco indisponível).
- Comunicar aos usuários se acontecer em horário de aula.

## Ação via Feature Flag (se aplicável)
Não se aplica: o Moodle não funciona sem o banco. Para manutenções planejadas, ligar o modo manutenção antes (`php admin/cli/maintenance.php --enable`) para os usuários verem uma mensagem em vez de erro.

## Verificação
- [ ] Formulário de login aparece 3 vezes seguidas
- [ ] `aws rds describe-db-instances` mostra `available`
- [ ] Nenhum erro de banco nos logs do contêiner: `sudo docker compose logs --since 10m moodle | grep -i database`

## Escalação
- Mais de 5 min fora: P1, seguir RB-02 e acionar o responsável da infraestrutura
- Se acontecer com frequência: avaliar Multi-AZ (TD-07 em docs/tech-debt.md)

## Evidência
E5: falha injetada 13:32:26, primeira falha 13:32:35, recuperação estável 13:32:42 (RTO 16 s). Eventos AWS: shutdown 13:32:34, restarted 13:32:48.
