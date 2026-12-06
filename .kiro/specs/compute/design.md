# Design — Módulo Terraform: compute

## Visão Geral

O módulo `compute` cria uma única instância EC2 `t3.micro` com Amazon Linux 2023
em uma subnet pública da VPC provisionada pelo módulo `networking`. No boot, o
script `user_data.sh` instala Docker, cria os arquivos de configuração do Moodle
e executa `docker compose up -d`. A instância usa o `LabInstanceProfile`
pré-existente no Learner Lab — nenhuma role IAM é criada pelo Terraform.

---

## Decisões de Arquitetura

### AMI — data source dinâmico
Usar `data "aws_ami"` com filtro `al2023-ami-*-x86_64` e `owners = ["amazon"]`
em vez de hardcodar o ID da AMI. Isso evita que o módulo quebre quando a AMI
é atualizada pela AWS, o que ocorre com frequência no Learner Lab.

### IAM — data source, não resource
O Learner Lab bloqueia criação de qualquer recurso IAM. A solução é:
```hcl
data "aws_iam_instance_profile" "lab" {
  name = "LabInstanceProfile"
}
```
E referenciá-lo na EC2 com `iam_instance_profile = data.aws_iam_instance_profile.lab.name`.

### user_data.sh — templatefile()
O script é um template HCL renderizado em tempo de `plan`:
```hcl
user_data = templatefile("${path.module}/user_data.sh", {
  db_host     = var.db_host
  db_port     = var.db_port
  db_name     = var.db_name
  db_user     = var.db_user
  db_password = var.db_password
})
```
Isso mantém o script legível e evita here-docs inline no `main.tf`.

### docker-compose.yml no user_data
O script cria o `docker-compose.yml` em `/opt/moodle/` usando `cat > arquivo << 'EOF'`.
A imagem usada é `bitnami/moodle:latest` (mesma base do `docker/Dockerfile` local),
configurada para apontar para o RDS externo em vez de um container PostgreSQL local.

### Variáveis sensíveis
`db_password` é declarada com `sensitive = true`. O Terraform não exibe o valor
em logs de `plan`/`apply`, e o `user_data` que contém a senha é marcado como
`sensitive` no output para evitar vazamento nos logs do GitHub Actions.

---

## Estrutura de Arquivos do Módulo

```
terraform/modules/compute/
├── main.tf          # EC2, key pair, data sources (AMI e LabInstanceProfile)
├── variables.tf     # subnet_id, sg_app_id, public_key, db_*, name_prefix
├── outputs.tf       # public_ip, public_dns
└── user_data.sh     # script de boot: instala Docker, sobe Moodle
```

---

## Interface do Módulo

### Inputs

| Variável | Tipo | Sensível | Descrição |
|---|---|---|---|
| `subnet_id` | string | não | ID da subnet pública onde a EC2 será criada |
| `sg_app_id` | string | não | ID do security group sg-app |
| `public_key` | string | não | Chave pública SSH para o key pair |
| `db_host` | string | não | Endpoint do RDS |
| `db_port` | number | não | Porta do RDS (5432) |
| `db_name` | string | não | Nome do banco de dados |
| `db_user` | string | não | Usuário do banco |
| `db_password` | string | **sim** | Senha do banco |
| `name_prefix` | string | não | Prefixo para nomes dos recursos (default: `moodle`) |

### Outputs

| Output | Descrição |
|---|---|
| `public_ip` | IP público da instância EC2 |
| `public_dns` | DNS público da instância EC2 |

---

## Integração com os Outros Módulos

O `main.tf` raiz passa os outputs do `networking` e do `database` para o `compute`:

```hcl
module "compute" {
  source = "./modules/compute"

  subnet_id   = module.networking.public_subnet_ids[0]
  sg_app_id   = module.networking.sg_app_id
  public_key  = var.public_key
  db_host     = module.database.db_host
  db_port     = module.database.db_port
  db_name     = module.database.db_name
  db_user     = module.database.db_user
  db_password = var.db_password
}
```
