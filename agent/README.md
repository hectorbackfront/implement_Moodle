# DevOps Guardian

Agente de governança do projeto Moodle (Aula 14). Revisa Pull Requests, detecta drift da infraestrutura e gera runbooks.

## Arquitetura

```
GitHub Actions (PR) ──► python -m agent.guardian review
                               │
                               ▼
                     DevOpsGuardian (agent.py)
                      │                    │
       Bedrock Converse + tool use     sem Bedrock: chama a ferramenta
       (o modelo escolhe a ferramenta)      direto ("modo regras")
                      │                    │
                      ▼                    ▼
               tools.py — action groups
               ├── analyze_pr        riscos do diff
               ├── detect_drift      terraform show -json → drift / destruição
               └── generate_runbook  incidente → runbook no template do projeto
```

O contrato das três ações para um **Bedrock Agent** está em [`openapi.yaml`](openapi.yaml). Cada operação aponta para uma função de `tools.py`, então a Lambda de um action group só precisa desserializar o corpo e chamar a função.

## Por que existe um "modo regras"

No Learner Lab o Bedrock está bloqueado: tanto o usuário do Lab quanto a `LabRole` recebem `AccessDeniedException` em `bedrock:InvokeModel` (testado em 06/12/2026 com os modelos Amazon Nova e Anthropic Claude). O Lab também não permite criar a role de serviço que um Bedrock Agent exige. Por isso:

- o **loop de tool use** (`agent.py`) está implementado e testado com um Bedrock simulado (`tests/test_guardian.py`);
- as **ferramentas** são determinísticas e funcionam sozinhas: foram elas que rodaram de verdade;
- a saída sempre diz qual modo foi usado e por que o Bedrock não foi.

Em uma conta AWS com acesso ao Bedrock, o mesmo código passa a usar o modelo sem nenhuma mudança.

## Regras do `analyze_pr`

| Regra | Severidade | O que pega |
|---|---|---|
| `SECRET` | alta | chave AWS, chave privada, senha em texto (ignora placeholders como `changeme`) |
| `FORBIDDEN_FILE` | alta | `terraform.tfstate`, `*.tfvars`, `.env` |
| `EC2_RESTART` | alta | mudança no `user_data.sh`: para e religa a EC2 e troca o IP |
| `PUBLIC_DB` | alta | `publicly_accessible = true` |
| `OPEN_CIDR` | média | `0.0.0.0/0` em arquivo `.tf` |
| `DESTRUCTIVE_SETTING` | média | `skip_final_snapshot = true`, `force_destroy = true`... |
| `LATEST_TAG` | média | imagem `:latest` (impede rollback previsível) |
| `NO_TESTS` | baixa | código alterado sem teste alterado |
| `LARGE_PR` | baixa | mais de 500 linhas adicionadas |
| `PIPELINE_CHANGE` | info | mudança em `.github/workflows/` |

Risco alto faz o check do PR falhar.

**Exceções:** uma linha com a marca `guardian:ignore` é ignorada pelas regras de conteúdo (como o `# noqa` do Python). Serve para casos propositais, como o próprio padrão de uma regra. Não vale para `FORBIDDEN_FILE`: state, tfvars e `.env` são bloqueados sempre. A marca nasceu de um caso real: no primeiro PR que levou estas aulas para o `main`, o Guardian bloqueou o próprio PR acusando o padrão `PRIVATE KEY` do seu teste e o `:latest` da sua regra.

## Uso

```bash
git diff main > pr.diff
python -m agent.guardian review  --diff pr.diff

terraform -chdir=terraform plan -out=tfplan
terraform -chdir=terraform show -json tfplan > plan.json
python -m agent.guardian drift   --plan plan.json --fail-on-drift

python -m agent.guardian runbook --incident chaos/incidents/rds-reboot.json --out docs/runbooks/RB-04-reboot-do-rds.md
```

`--no-bedrock` pula a tentativa do Bedrock.

## Validação no ambiente real

- **Drift:** alterei à mão a tag e o `DisplayName` do tópico SNS `moodle-alerts`. O Guardian apontou `display_name, tags` em `module.monitoring.aws_sns_topic.alerts` e saiu com código 1, e o `terraform apply` restaurou o estado do código ([evidência](../docs/evidencias/aula-14/guardian-drift-detectado.md)).
- **Runbook:** o [RB-04](../docs/runbooks/RB-04-reboot-do-rds.md) foi gerado a partir dos dados do Game Day.
- **Revisão de PR:** roda em todo PR para o `main` pelo workflow [`devops-guardian.yml`](../.github/workflows/devops-guardian.yml).
