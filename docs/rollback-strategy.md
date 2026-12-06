# Estratégia de Rollback e AIOps do Moodle (Aula 12)

Este documento registra como o Moodle volta para um estado bom quando algo dá errado, e como os alertas chegam já com uma análise inicial. Tudo aqui foi testado no ambiente real (EC2 + RDS no Learner Lab). As saídas estão em [`docs/evidencias/aula-12/`](evidencias/aula-12/).

## 1. Estratégia de deploy escolhida: Recreate + rollback automático

| Estratégia | Serve para o Moodle hoje? | Motivo |
|---|---|---|
| **Recreate** | **Sim (adotada)** | Uma única EC2 (`t3.micro`, ~900 MB de RAM). Não cabem duas cópias do Moodle ao mesmo tempo. |
| Blue-Green | Não, por enquanto | Exige uma segunda EC2 e um balanceador para trocar o tráfego. É o próximo passo se o Moodle for para produção. |
| Canary | Não | Exige balanceador com divisão de tráfego por peso e mais de uma instância. |

O custo do Recreate é um pequeno downtime a cada deploy. Para compensar, o `scripts/deploy.sh` volta sozinho para a versão anterior se a nova não passar no health check.

### Como o `deploy.sh` decide

1. Guarda a imagem atual como referência de rollback (`.deploy/last_good_image`).
2. Troca a imagem no `docker-compose.yml` e sobe o contêiner.
3. Confere se a imagem **rodando** é a imagem pedida. Sem isso, um pull que falha deixa o contêiner antigo de pé e o deploy pareceria ter dado certo (bug encontrado no teste do cenário 4).
4. Espera HTTP 200 com a palavra "Moodle" na página de login, até `--timeout` segundos.
5. Se falhar: volta para a última imagem boa, confere de novo e registra o MTTR no `.deploy/history.log`.

Códigos de saída: `0` deploy ok, `1` falhou mas o rollback restaurou, `2` o rollback também falhou (seguir o [RB-03](runbooks/RB-03-deploy-com-falha.md)).

## 2. MTTR medido

| Teste | Onde | Detecção | Rollback | Downtime total |
|---|---|---|---|---|
| Versão que sobe mas não serve o Moodle (`httpd`) | local | 20 s (timeout) | 8 s | ~30 s |
| Tag inexistente (`nginx:9.9-nao-existe`) | local | imediata (imagem rodando ≠ pedida) | 1 s | 0 s (o contêiner antigo nem caiu) |
| Release quebrada (`nginx` no lugar do Moodle) | **EC2 real** | 65 s (timeout 60 s) | **12 s** | ~77 s |

**Conclusão:** o rollback em si é rápido (12 s com o Moodle real). O que domina o MTTR é a **janela de detecção**. Baixar o `--timeout` reduz o downtime, mas o Moodle real leva alguns segundos para subir. O ponto de equilíbrio é um timeout um pouco acima do tempo de boot normal da versão boa.

## 3. Banco de dados: por que trocar a imagem não basta

O upgrade do Moodle (`admin/cli/upgrade.php`) altera o schema do PostgreSQL e **não tem downgrade**. Voltar a imagem depois de um upgrade deixa o código antigo com um banco novo. Por isso:

- **Expand-contract** não se aplica ao core do Moodle (o schema é controlado pelo próprio Moodle). Aplica-se a plugins próprios, se houver.
- A regra adotada é: **snapshot do RDS antes de todo upgrade** (comando no [RB-02](runbooks/RB-02-banco-indisponivel.md)). Rollback de upgrade = restaurar o snapshot + voltar a imagem.
- Deploys que **não** mudam a versão do Moodle (correções de configuração, extensões PHP) podem usar o rollback automático sem snapshot.

## 4. "Feature flags" no Moodle

O Moodle não tem feature flags como a API da TechNova, mas tem chaves que desligam comportamento sem redeploy, pela CLI:

| Situação | Comando |
|---|---|
| Conter carga / manutenção | `php admin/cli/maintenance.php --enable` |
| Cron pesado concorrendo com usuários | `php admin/cli/cfg.php --name=cron_enabled --set=0` |
| Plugin novo quebrado | desabilitar o plugin em vez de voltar a imagem inteira |

## 5. AIOps: alarmes + análise automática

```
CloudWatch Alarms ──► SNS moodle-alerts ──► Lambda moodle-aiops-analyzer ──► Bedrock (Converse)
                                                     │                          │ negado no Lab
                                                     └──── análise por regras ◄─┘
                                                     └──► CloudWatch Logs (JSON por alarme)
```

Módulo Terraform: [`terraform/modules/monitoring`](../terraform/modules/monitoring).

| Alarme | Tipo | Runbook |
|---|---|---|
| `moodle-ec2-status-check-failed` | estático | RB-01 |
| `moodle-ec2-cpu-high` | estático (> 80%) | RB-01 |
| `moodle-ec2-cpu-anomaly` | **detecção de anomalia** (`ANOMALY_DETECTION_BAND`, 2 desvios) | RB-01 |
| `moodle-rds-cpu-high` | estático (> 80%) | RB-02 |
| `moodle-rds-free-storage-low` | estático (< 2 GiB) | RB-02 |

A Lambda recebe o alarme, busca a última hora da métrica no CloudWatch e devolve severidade (P1 a P4), causa provável, evidências, ação imediata, se rollback é recomendado e o link do runbook.

**Limitação encontrada no Learner Lab:** tanto o usuário do Lab quanto a `LabRole` (usada pela Lambda, porque o Lab não permite criar roles) recebem `AccessDeniedException` em `bedrock:InvokeModel`. Os modelos Anthropic mais antigos que passavam da permissão estão descontinuados (`end of its life`). Por isso a Lambda tem uma **análise por regras com o mesmo formato de saída**, que foi a que rodou de verdade. O erro do Bedrock fica registrado em `bedrock_error` em cada análise. Em uma conta AWS comum, basta dar `bedrock:InvokeModel` à role da Lambda para a análise passar a ser feita pelo modelo, sem mudar o código. O caminho com Bedrock está coberto por testes com um cliente simulado (`tests/test_aiops_analyzer.py`).

## 6. Incidente real durante a aula: wwwroot com IP antigo

Ao religar o Lab, a EC2 ganhou outro IP público (`44.208.21.168` → `54.196.14.249`), mas o `MOODLE_URL` continuou com o antigo. O Moodle redirecionava **todo acesso** para um IP que não existia mais: site fora do ar, mesmo com o contêiner saudável. O status check da EC2 e o `docker compose ps` diziam que estava tudo bem.

- **Correção:** [`scripts/sync-wwwroot.sh`](../scripts/sync-wwwroot.sh) lê o IP atual pelo IMDSv2, atualiza o `.env` e recria o contêiner.
- **Prevenção:** o script foi instalado na EC2 como serviço systemd ([`moodle-sync-wwwroot.service`](../scripts/moodle-sync-wwwroot.service)) e roda a cada boot.
- **Lição:** um health check que só olha o contêiner não pega esse tipo de falha. O teste que importa é o do ponto de vista do usuário (URL pública → página de login com HTTP 200), que é o que o `deploy.sh` usa.
- **Pendente:** a solução definitiva é um Elastic IP (ou um nome DNS fixo) no Terraform, para o endereço não mudar. Ficou para depois porque associar um EIP à EC2 da prova muda o IP que está nas evidências.
