# Chaos Engineering e Game Day do Moodle (Aula 14)

Game Day feito em 06/12/2026 contra o ambiente real (EC2 `t3.micro` + RDS PostgreSQL no Learner Lab). Relatório completo: [`evidencias/aula-14/gameday-2026-12-06.md`](evidencias/aula-14/gameday-2026-12-06.md). Ferramentas: [`chaos/run-experiment.sh`](../chaos/run-experiment.sh) e [`chaos/gameday.sh`](../chaos/gameday.sh).

## Estado estável

O Moodle está saudável quando a **página de login pública** responde HTTP 200 **com o formulário de login** (`name="username"`). A recuperação só conta depois de **3 sucessos seguidos**. A sonda mede do ponto de vista do usuário, não pelo status do contêiner nem pelo painel da AWS (o incidente do wwwroot da Aula 12 mostrou que o contêiner pode estar `healthy` com o site fora do ar).

## Resultados (rodada 2)

| # | Falha injetada | Hipótese | RTO medido | Validada? |
|---|---|---|---|---|
| E1 | `kill -9` no processo do notifier | RTO ≤ 30 s | **2 s** | Sim |
| E2 | `docker kill` no notifier (operador) | RTO ≤ 30 s | **não voltou em 60 s** | **Não** |
| E3 | `kill -9` no processo do Moodle | RTO ≤ 90 s | **5 s** | Sim |
| E4 | notifier fora durante um deploy do Moodle | deploy segue | deploy OK, 2 avisos no log | Sim |
| E5 | reboot do RDS | RTO ≤ 300 s | **16 s** (banco fora ~7 s) | Sim |

## O que aprendemos

1. **`restart: always` não cobre parada manual (E2).** O Docker só reinicia o contêiner quando o processo morre sozinho (E1, E3). `docker kill` e `docker stop` contam como decisão do operador, e o contêiner fica parado até alguém subir de novo. Correção: [`scripts/watchdog.sh`](../scripts/watchdog.sh) + `moodle-watchdog.timer` (a cada 30 s faz `docker compose up -d` nas stacks com contêiner parado e respeita um arquivo `.maintenance` para paradas intencionais). Testado localmente ([`watchdog-local.txt`](evidencias/aula-14/watchdog-local.txt)). **Ainda não instalado na EC2** (ver "Pendências").
2. **A integração com o notifier degrada bem (E4).** O deploy do Moodle terminou normalmente com o notifier fora, e a falha ficou registrada no `history.log`. Isso valida a decisão da Aula 13 de nunca deixar o `curl` do notifier derrubar o deploy.
3. **O Moodle se reconecta ao banco sozinho (E5).** Não foi preciso reiniciar o contêiner depois do reboot do RDS.
4. **O painel da AWS atrasa em relação ao usuário.** Nas duas rodadas, o Moodle voltou ~6 a 10 s antes do evento `DB instance restarted`, e o status do RDS continuava `rebooting` mais de 1 minuto depois. Na rodada 1 eu achei que a sonda tinha dado falso positivo. Endureci a sonda e repeti: o padrão se manteve, então quem atrasa é o painel. Runbook gerado a partir disso: [RB-04](runbooks/RB-04-reboot-do-rds.md).
5. **Métrica de RTO inclui a detecção.** No E5, 8 s dos 16 s foram o próprio RDS demorando para começar a desligar depois do comando.

## RTO e RPO

| Cenário | RTO medido | RPO |
|---|---|---|
| Crash do Moodle | 5 s | 0 (estado no RDS e nos volumes) |
| Reboot do RDS | 16 s | 0 (reboot não perde dados confirmados) |
| Perda da EC2 | não medido (recriar via Terraform, ~5 min estimados) | 0 para o banco; arquivos em `moodledata` se perdem (sem backup: dívida a registrar) |

## Pendências

- Instalar o watchdog na EC2 e repetir o E2 (comandos no topo de [`scripts/moodle-watchdog.service`](../scripts/moodle-watchdog.service)).
- Experimento de perda total da EC2 (`terraform apply -replace`): não feito, porque troca o IP público da EC2 da prova.
- Backup do volume `moodledata`.
