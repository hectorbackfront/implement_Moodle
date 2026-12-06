# Runbook RB-03: Deploy com falha / rollback

## Trigger
- `scripts/deploy.sh` terminou com código 1 (falhou, rollback automático restaurou) ou 2 (rollback também falhou)
- Problema começou logo após um deploy (ver `.deploy/history.log`)
- A Lambda de AIOps indicou `rollback_recommended: true`

## Severidade: P2 (rollback automático funcionou) / P1 (código 2: serviço fora do ar)

## Diagnóstico (< 2 min)
1. O que aconteceu no deploy:
   ```bash
   ssh ec2-user@<ip> 'tail -30 /opt/moodle/.deploy/history.log'
   ```
2. Qual imagem está rodando e qual é a última boa:
   ```bash
   ssh ec2-user@<ip> 'cd /opt/moodle && sudo docker compose ps --format "{{.Image}}" && cat .deploy/last_good_image'
   ```
3. Logs da versão que falhou: `sudo docker compose logs --tail=100 moodle`

## Ação Imediata
- **Código 1:** nada urgente, o serviço já voltou. Abrir issue com o trecho do `history.log` e corrigir antes de tentar de novo.
- **Código 2 / rollback manual:**
  ```bash
  ssh ec2-user@<ip> 'sudo /opt/moodle/deploy.sh --dir /opt/moodle --rollback'
  ```
- **Mudança de banco (upgrade do Moodle):** o upgrade do Moodle altera o schema e **não é reversível** só trocando a imagem. Por isso todo upgrade exige snapshot antes (RB-02). Rollback de upgrade = restaurar o snapshot + voltar a imagem.

## Ação via Feature Flag (se aplicável)
Se só uma funcionalidade nova está quebrada (plugin novo, por exemplo), desabilitar o plugin em vez de voltar a imagem inteira:
```bash
sudo docker compose exec moodle php /var/www/html/admin/cli/uninstall_plugins.php --plugins=<plugin> --show-contents
```

## Verificação
- [ ] `docker compose ps` mostra a imagem de `last_good_image`
- [ ] `./scripts/health-check.sh <url>` ok
- [ ] Linha `ROLLBACK OK ... MTTR=` registrada no `history.log`

## Escalação
- Código 2 e sem recuperação em 10 min: seguir RB-01 (recriar a EC2) e avisar o responsável
