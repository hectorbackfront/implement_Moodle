## O que muda

<!-- Uma ou duas frases. O título do PR segue Conventional Commits: tipo(escopo): descrição -->

## Por que

<!-- Problema ou objetivo. Link da issue, se houver. -->

## Tipo de mudança

- [ ] `feat` nova funcionalidade
- [ ] `fix` correção
- [ ] `docs` documentação
- [ ] `ci` / `chore` pipeline ou manutenção
- [ ] `refactor` sem mudança de comportamento

## Impacto na infraestrutura

- [ ] Não mexe em `terraform/`
- [ ] Mexe em `terraform/` e o `terraform plan` do PR mostra **0 to destroy**
- [ ] Destrói ou recria recurso (explique abaixo e combine uma janela)

## Como foi testado

- [ ] `python -m pytest -q`
- [ ] `npm test` em `services/moodle-notifier` (se mexeu no notifier)
- [ ] Teste manual / evidência (cole a saída ou o print)

## Rollback

<!-- Como desfazer se der errado: reverter o PR, deploy.sh --rollback, snapshot do RDS... -->

## Checklist

- [ ] Nenhum segredo, `.env`, `*.tfvars` ou `terraform.tfstate` no diff
- [ ] Runbooks em `docs/runbooks/` atualizados, se o comportamento operacional mudou
- [ ] O DevOps Guardian (comentário automático) não apontou risco alto, ou o risco foi justificado acima
