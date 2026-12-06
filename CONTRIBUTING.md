# Como contribuir

Regras do repositório `implement_Moodle` (definidas na Aula 14). Valem para todo mundo, inclusive para o dono do projeto.

## Fluxo

1. Crie uma branch a partir do `main`:
   `feature/<assunto>`, `fix/<assunto>`, `docs/<assunto>` ou `chore/<assunto>`.
2. Faça commits pequenos no padrão abaixo.
3. Abra um Pull Request para o `main` usando o template. O PR roda:
   - **PR Governance**: título e commits no padrão, nenhum arquivo proibido no diff;
   - **DevOps Guardian**: análise de risco do diff, publicada como comentário;
   - **Terraform Validate / Plan**, se mexer em `terraform/`;
   - **Notifier CI**, se mexer em `services/moodle-notifier/`.
4. O PR precisa de 1 aprovação do dono do código (`.github/CODEOWNERS`) e de todos os checks verdes.
5. Merge por **squash**, com o título do PR como mensagem.

## Padrão de commits (Conventional Commits)

```
<tipo>(<escopo opcional>): <descrição no imperativo, minúscula>
```

| Tipo | Quando usar |
|---|---|
| `feat` | funcionalidade nova |
| `fix` | correção de bug ou incidente |
| `docs` | só documentação |
| `test` | só testes |
| `ci` | pipelines (`.github/workflows`) |
| `refactor` | muda código sem mudar comportamento |
| `chore` | manutenção (dependências, limpeza) |
| `perf` | desempenho |
| `revert` | reverte um commit anterior |

Exemplos reais do histórico: `feat(monitoring): alarmes CloudWatch, deteccao de anomalia e Lambda AIOps`, `fix(ec2): corrige wwwroot do Moodle quando o IP publico muda`.

## O que nunca entra no repositório

`.env`, `*.tfvars`, `terraform.tfstate*`, chaves (`*.pem`, `id_rsa*`), `node_modules/`. O `.gitignore` já cobre, e o workflow **PR Governance** bloqueia o PR se algum aparecer.

## Revisão de código: o que o revisor confere

- O `terraform plan` não destrói nada inesperado (EC2 e RDS da prova, principalmente).
- Mudança no `user_data.sh` **para e religa a EC2** (troca o IP público): só com janela combinada.
- Imagens Docker com tag fixa (nada de `:latest` em produção).
- Security Group sem `0.0.0.0/0` em porta que não seja 80.
- Comportamento novo tem teste; incidente novo ganha runbook.

## Branch protection do `main` (configurar em Settings → Branches)

- Require a pull request before merging, com 1 aprovação e **Require review from Code Owners**
- Require status checks: `PR Governance`, `Lint e testes`, `Validate Terraform`
- Require linear history (squash)
- Do not allow bypassing the above settings

## Dívida técnica

Registrada em [`docs/tech-debt.md`](docs/tech-debt.md). Ao criar um atalho consciente, registre lá com o motivo e o custo de não pagar.
