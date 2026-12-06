# Dívida técnica

Atalhos conscientes, com o motivo e quando pagar. Revisar a cada aula/sprint.

| # | Dívida | Por que existe | Risco de não pagar | Prioridade |
|---|---|---|---|---|
| TD-01 | IP público da EC2 muda a cada sessão do Lab (sem Elastic IP) | Associar um EIP agora muda o IP das evidências da prova | Moodle fora do ar a cada religada; mitigado pelo `sync-wwwroot.service` (Aula 12) | Alta |
| TD-02 | Estado do Terraform local (`terraform.tfstate` na máquina) | O Lab apaga buckets entre cursos; o backend S3 não foi configurado neste projeto | Perder o state = perder o controle dos recursos; só uma pessoa pode aplicar | Alta |
| TD-03 | `user_data.sh` usa `oksigenia/moodle:latest`, mas a EC2 roda `:4.5` (ajustada à mão na prova) | Mudar o `user_data` para/religa a EC2 | Recriar a EC2 sobe outra versão do Moodle (drift de configuração) | Média |
| TD-04 | Lambda de AIOps e agente Guardian sem Bedrock no Lab | `bedrock:InvokeModel` negado para o usuário e para a `LabRole` | Análises por regras, sem a parte de IA generativa | Média (depende de conta fora do Lab) |
| TD-05 | Eventos do notifier só em memória | Escopo pequeno da Aula 13 | Restart apaga o histórico de deploys/rollbacks | Média |
| TD-06 | Secrets AWS estáticos no GitHub (vencem a cada sessão) | Lab não permite criar o provedor OIDC/role | Jobs de push/plan falham até atualizar os secrets | Baixa |
| TD-07 | RDS sem Multi-AZ e sem backup automático configurado | Custo e limites do Lab | Reboot/falha do RDS = Moodle fora (medido no Game Day, E5) | Média |
