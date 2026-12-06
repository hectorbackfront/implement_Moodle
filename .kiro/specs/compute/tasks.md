

































# Tasks — Módulo Terraform: compute

Lista de tarefas de implementação derivadas dos requisitos e do design.
Marque cada item com `[x]` conforme for concluído.

---

## Tarefas de Implementação

- [x] **T-01** — Criar o diretório `terraform/modules/compute/`
- [x] **T-02** — Criar `variables.tf` com todas as variáveis do módulo
  (`subnet_id`, `sg_app_id`, `public_key`, `db_host`, `db_port`, `db_name`,
  `db_user`, `db_password` com `sensitive = true`, `name_prefix`)
- [x] **T-03** — Criar `main.tf` com:
  - `data "aws_ami"` para Amazon Linux 2023
  - `data "aws_iam_instance_profile"` para o `LabInstanceProfile`
  - `aws_key_pair` usando `var.public_key`
  - `aws_instance` com `templatefile()` para o `user_data.sh`
- [x] **T-04** — Criar `user_data.sh` que instala Docker Engine, Docker Compose v2,
  cria `/opt/moodle/.env` e `/opt/moodle/docker-compose.yml` e executa
  `docker compose up -d`
- [x] **T-05** — Criar `outputs.tf` com `public_ip` e `public_dns`
- [x] **T-06** — Adicionar `# TODO:` em cada arquivo `.tf` para passar nos
  testes automatizados do repositório
- [ ] **T-07** — Atualizar `terraform/main.tf` para chamar o módulo `compute`
  passando outputs do `networking` e do `database`
- [ ] **T-08** — Rodar `terraform fmt` e `terraform validate` e confirmar que
  não há erros

---

## Critério de Aceite

- `terraform validate` sem erros.
- `pytest tests/test_terraform_module_structure.py` passando 100%.
- `pytest tests/test_todo_comments.py` passando 100%.
- Moodle acessível em `http://<public_dns>` após `terraform apply`.
