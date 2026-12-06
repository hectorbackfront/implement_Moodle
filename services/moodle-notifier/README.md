# moodle-notifier

Microserviço de **notificações e status** do Moodle, criado na Aula 13. Ele recebe os eventos operacionais (deploys, rollbacks, alertas, troca de wwwroot), guarda o histórico recente e responde se o Moodle está no ar do ponto de vista do usuário.

## Por que um serviço separado

| Princípio | Como aparece aqui |
|---|---|
| Responsabilidade única | Só registra eventos e checa o Moodle. Não sabe fazer deploy nem rollback. |
| Deploy independente | Imagem própria no ECR, compose próprio em `/opt/notifier`. Dá para atualizar sem tocar no Moodle. |
| Comunicação por contrato | API HTTP abaixo. `deploy.sh` e `sync-wwwroot.sh` só conhecem `POST /events`. |
| Falha isolada | Se o notifier cai, o deploy segue (o `curl` tem timeout de 3 s e nunca derruba o script). Se o Moodle cai, o `/health` do notifier continua 200. |
| Observabilidade | Logs em JSON (uma linha por evento) e `/health` usado pelo `HEALTHCHECK` do Docker. |

```
deploy.sh ─────────┐
sync-wwwroot.sh ───┼── POST /events ──► moodle-notifier ──GET /login──► Moodle (URL pública)
(futuro) Lambda ───┘                         ▲
                                  GET /events, /events/summary, /status
```

## API

| Método e rota | Descrição | Respostas |
|---|---|---|
| `GET /health` | Liveness do próprio serviço | 200 |
| `GET /status` | Checa o Moodle em `MOODLE_URL` (HTTP 200 + "Moodle" na página, sem seguir redirect) | 200 no ar, 503 fora |
| `POST /events` | Registra um evento (header `X-Notifier-Token` se `NOTIFIER_TOKEN` estiver definido) | 201, 400, 401 |
| `GET /events?type=&limit=` | Lista do mais novo para o mais antigo (limite 1 a 500) | 200, 400 |
| `GET /events/summary` | Contagem por tipo, change failure rate, MTTR médio, alertas P1/P2 | 200 |

Corpo do `POST /events`:

```json
{
  "type": "ROLLBACK_OK",
  "source": "deploy.sh",
  "severity": "P2",
  "message": "servico restaurado em oksigenia/moodle:4.5",
  "metadata": { "image": "oksigenia/moodle:4.5", "mttrSeconds": 12 }
}
```

`type`: `DEPLOY_STARTED`, `DEPLOY_OK`, `DEPLOY_FAILED`, `ROLLBACK_OK`, `ROLLBACK_FAILED`, `ALERT`, `WWWROOT_CHANGED`.
`severity` (opcional, padrão `INFO`): `P1`, `P2`, `P3`, `P4`, `INFO`.

O `/status` não segue redirect de propósito: o incidente do wwwroot (Aula 12) era justamente um 303 para um IP que não existia mais.

## Variáveis de ambiente

| Variável | Padrão | Uso |
|---|---|---|
| `PORT` | `3001` | Porta HTTP |
| `MOODLE_URL` | (vazio) | URL checada pelo `/status`. Use a página de login pública. |
| `NOTIFIER_TOKEN` | (vazio) | Se definido, exigido no `POST /events` |
| `APP_VERSION` | `dev` | Exposto no `/health` (o build usa o SHA do commit) |

## Rodar e testar

```bash
npm ci
npm run lint
NODE_ENV=test npm test          # 29 testes, cobertura mínima de 80% (está em 97%)
npm start

# E2E com Docker: deploy.sh -> notifier -> Moodle simulado
../../scripts/test-e2e-notifier.sh
```

## Pipeline

- **CI** ([`.github/workflows/notifier-ci.yml`](../../.github/workflows/notifier-ci.yml)): lint → testes → build + smoke test (contêiner `healthy` e rodando como `node`) → push no ECR com tag = SHA.
- **Infra** ([`terraform/modules/registry`](../../terraform/modules/registry)): repositório ECR com tags imutáveis, scan on push e retenção das 10 últimas imagens.
- **CD** ([`scripts/deploy-notifier.sh`](../../scripts/deploy-notifier.sh)): build, push e deploy na EC2 pelo mesmo `deploy.sh` do Moodle, com health check e rollback automático.

Na EC2 o serviço ouve só em `127.0.0.1:3001` (nenhuma porta nova no Security Group) e tem `mem_limit: 128m`, porque divide uma `t3.micro` com o Moodle.

## Limitações conhecidas

- Os eventos ficam **em memória**: um restart do contêiner apaga o histórico. Próximo passo: persistir numa tabela própria (um banco por serviço).
- A Lambda de AIOps (Aula 12) ainda não manda eventos `ALERT` para cá: ela roda fora da VPC e o notifier não é exposto. Precisaria de um endpoint privado (Lambda na VPC) ou de uma fila (SQS) no meio.
- No Learner Lab os secrets AWS do GitHub vencem a cada sessão. Com eles vencidos, o job de push no ECR avisa e é pulado.
