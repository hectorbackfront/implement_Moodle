# Game Day — Moodle na AWS (06/12/2026)

> **Rodada 1 — sonda fraca (HTTP 200 + a palavra "Moodle"), refeita na rodada 2.** No E5 esta rodada declarou recuperação às 13:29:37, antes do evento `DB instance restarted` do RDS (13:29:48), e eu suspeitei de falso positivo. A rodada 2, com uma sonda mais rígida (formulário de login + 3 sucessos seguidos, o que exige o banco funcionando), mostrou o mesmo padrão: recuperação ~6 s antes do evento "restarted". Conclusão corrigida: a medição da rodada 1 era plausível; quem atrasa é o evento/status do RDS no painel da AWS, não a sonda. A rodada 2 é a medição oficial. Esta fica como registro do processo.

Ambiente: EC2 `54.196.14.249` (t3.micro, Moodle `oksigenia/moodle:4.5` + `moodle-notifier`), RDS PostgreSQL `moodle-db`.
Sondas do ponto de vista do usuário: página de login pública do Moodle (HTTP 200 + "Moodle") e `/health` do notifier.

### E1 — crash do processo do notifier (kill -9)

| Métrica | Valor |
|---|---|
| Falha injetada | `ssh ec2-user@<ec2> 'sudo kill -9 $(sudo docker inspect -f {{.State.Pid}} notifier-notifier-1)'` |
| Hora da falha | 13:27:56 |
| Primeira falha observada | 13:27:56 |
| Hora da recuperação | 13:27:58 |
| RTO medido | 2 s |
| Hipótese (RTO ≤ 30 s) validada? | Sim |
| Amostras com falha | 1 de 2 |

### E2 — operador derruba o notifier (docker kill)

| Métrica | Valor |
|---|---|
| Falha injetada | `ssh ec2-user@<ec2> 'sudo docker kill notifier-notifier-1'` |
| Hora da falha | 13:27:58 |
| Primeira falha observada | 13:27:59 |
| Hora da recuperação | - |
| RTO medido | > 60 s |
| Hipótese (RTO ≤ 30 s) validada? | Não |
| Amostras com falha | 45 de 45 |

### E3 — crash do processo do Moodle (kill -9)

| Métrica | Valor |
|---|---|
| Falha injetada | `ssh ec2-user@<ec2> 'sudo kill -9 $(sudo docker inspect -f {{.State.Pid}} moodle-moodle-1)'` |
| Hora da falha | 13:29:05 |
| Primeira falha observada | 13:29:06 |
| Hora da recuperação | 13:29:12 |
| RTO medido | 7 s |
| Hipótese (RTO ≤ 90 s) validada? | Sim |
| Amostras com falha | 4 de 5 |

### E4 — notifier fora durante um deploy do Moodle

Hipótese: o deploy do Moodle termina com sucesso mesmo sem o notifier (degradação graciosa).

```
[2026-12-06T16:29:13Z] DEPLOY iniciado: oksigenia/moodle:4.5 -> oksigenia/moodle:4.5 (rollback para: oksigenia/moodle:4.5)
[2026-12-06T16:29:13Z] DEPLOY OK: oksigenia/moodle:4.5 saudável em http://54.196.14.249/login/index.php
exit=0
[2026-12-06T16:29:13Z] aviso: notifier indisponível em http://127.0.0.1:3001
[2026-12-06T16:29:13Z] aviso: notifier indisponível em http://127.0.0.1:3001
```

### E5 — reboot do RDS

| Métrica | Valor |
|---|---|
| Falha injetada | `aws rds reboot-db-instance --region us-east-1 --db-instance-identifier moodle-db` |
| Hora da falha | 13:29:14 |
| Primeira falha observada | 13:29:28 |
| Hora da recuperação | 13:29:37 |
| RTO medido | 23 s |
| Hipótese (RTO ≤ 300 s) validada? | Sim |
| Amostras com falha | 7 de 16 |

