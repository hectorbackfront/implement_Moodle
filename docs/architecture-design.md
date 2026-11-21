# Design de Arquitetura — Moodle na AWS

## Visão Geral

Esta solução provisiona, com Terraform, uma infraestrutura na região `us-east-1` do AWS Academy Learner Lab para executar o Moodle 4.1 em contêiner Docker. O Moodle roda em uma instância EC2 `t3.micro` (Amazon Linux 2023) dentro de uma subnet pública e usa um banco gerenciado RDS PostgreSQL 15 (`db.t3.micro`) hospedado em subnets privadas. O acesso do usuário é feito por HTTP (porta 80) no DNS público da EC2.

A EC2 é configurada no boot por um script `user_data.sh`, que instala o Docker Engine e o Docker Compose v2 e executa `docker compose up -d`. O contêiner do Moodle recebe host, porta, nome, usuário e senha do RDS por variáveis de ambiente e conecta ao banco pela rede privada da VPC. O banco nunca é exposto à internet.

As decisões de alto nível foram: separar a rede em camada pública (aplicação) e privada (dados), usar o menor custo possível compatível com o Learner Lab, respeitar as restrições do ambiente (sem criar IAM roles, sem Route 53, ACM ou CloudFront) e manter toda a infraestrutura reproduzível por código, dividida em três módulos: `networking`, `compute` e `database`.

> **Estado atual da implementação:** o módulo `networking` já está escrito em `terraform/modules/networking/`. Os módulos `compute` e `database` e o `user_data.sh` estão desenhados neste documento, mas ainda não implementados.

## Diagrama de Arquitetura

```
                              Internet
                                 |
                                 | HTTP :80  /  SSH :22 (IP restrito)
                                 v
                       +--------------------+
                       |  Internet Gateway  |
                       +---------+----------+
                                 |
+--------------------------------+-----------------------------------------+
| VPC 10.0.0.0/16 (us-east-1)    |                                         |
|                                v                                         |
|              Route Table pública: 0.0.0.0/0 -> IGW                       |
|                                |                                         |
|   +----------------------------+--------------------------------+        |
|   |                                                             |        |
|   v                                                             v        |
| Subnet pública A 10.0.1.0/24 (us-east-1a)   Subnet pública B 10.0.2.0/24 |
| +---------------------------------------+   (us-east-1b, reservada p/    |
| | sg-app: 80 (0.0.0.0/0), 22 (meu IP)   |    expansão futura)            |
| |  +---------------------------------+  |                                |
| |  | EC2 t3.micro / AL2023           |  |                                |
| |  | Docker + Moodle (porta 80)      |  |                                |
| |  | LabInstanceProfile              |  |                                |
| |  +----------------+----------------+  |                                |
| +-------------------|-------------------+                                |
|                     | PostgreSQL :5432 (somente origem sg-app)           |
|                     v                                                    |
| Subnet privada A 10.0.11.0/24 (1a)    Subnet privada B 10.0.12.0/24 (1b) |
| +---------------------------------------------------------------------+  |
| | sg-db: 5432 apenas a partir do sg-app                               |  |
| |  DB Subnet Group (A + B)  ->  RDS PostgreSQL 15 db.t3.micro         |  |
| |  publicly_accessible = false                                        |  |
| +---------------------------------------------------------------------+  |
+--------------------------------------------------------------------------+
```

Fluxo de dados do usuário até o banco: **Navegador → Internet → Internet Gateway → Route Table pública → EC2 (sg-app, porta 80) → RDS (sg-db, porta 5432)**.

## Decisões de Design

| Componente | Escolha | Justificativa |
|---|---|---|
| Tipo de instância EC2 | `t3.micro` | É o tipo exigido pelo enunciado da prova e tem custo mínimo. Para carga de estudo (poucos usuários) basta; em produção seria necessário um tipo maior, pois o Moodle consome mais memória que 1 GB. |
| Engine do banco de dados | RDS PostgreSQL 15 | Mesma versão do `postgres:15` usado no Docker local, o que evita diferenças de comportamento entre os ambientes. É gerenciado (backup, patches) e está disponível no Learner Lab. |
| Classe da instância RDS | `db.t3.micro` | Menor classe disponível, suficiente para a carga do desafio e com o menor consumo do crédito do Lab. |
| AMI da EC2 | Amazon Linux 2023 | Mantida pela AWS, atualizada e com Docker disponível via `dnf`. |
| Topologia de rede | 2 subnets públicas + 2 privadas em 2 AZs | O `aws_db_subnet_group` exige subnets em pelo menos 2 AZs. A EC2 fica em subnet pública para receber HTTP; o banco fica em subnets privadas por segurança. |
| Acesso IAM na EC2 | `LabInstanceProfile` | O Learner Lab não permite criar roles; o profile pré-existente é apenas referenciado. |
| Credenciais do banco | Variáveis Terraform `sensitive` | Evita senha em texto no código. Os valores vêm de `terraform.tfvars` (ignorado pelo Git) ou de `TF_VAR_*`. |
| HTTPS | Não utilizado | ACM e CloudFront não estão disponíveis no Learner Lab. O acesso é HTTP no DNS público da EC2. |
| Estado do Terraform | Arquivo local | Suficiente para uso individual no Lab. Em equipe, o ideal seria backend S3 com lock. |

## Componentes

### VPC

VPC `10.0.0.0/16` na região `us-east-1`, com `enable_dns_support` e `enable_dns_hostnames` habilitados, para que a EC2 receba um DNS público (`ec2-...compute-1.amazonaws.com`). O bloco `/16` oferece espaço para dividir em várias subnets `/24`.

### Subnets

| Nome | Tipo | CIDR | AZ | Hospeda |
|---|---|---|---|---|
| public-a | Pública | `10.0.1.0/24` | us-east-1a | EC2 do Moodle |
| public-b | Pública | `10.0.2.0/24` | us-east-1b | Reserva (expansão futura) |
| private-a | Privada | `10.0.11.0/24` | us-east-1a | RDS (subnet group) |
| private-b | Privada | `10.0.12.0/24` | us-east-1b | RDS (subnet group, exigência de 2 AZs) |

As subnets públicas usam `map_public_ip_on_launch = true`. As privadas não têm rota para a internet.

### Internet Gateway e Route Table

Um Internet Gateway é anexado à VPC. Uma Route Table pública possui a rota `0.0.0.0/0 → IGW` e está associada às duas subnets públicas. As subnets privadas usam a route table principal da VPC, que só tem a rota local, então não há saída nem entrada pela internet.

### Security Group — EC2 (`sg-app`)

- Ingresso: TCP 80 de `0.0.0.0/0` (acesso ao Moodle); TCP 22 apenas do CIDR informado em `ssh_allowed_cidr` (o IP do aluno, nunca `0.0.0.0/0`).
- Egresso: todo o tráfego liberado (necessário para baixar pacotes e imagens Docker).

### Security Group — RDS (`sg-db`)

- Ingresso: TCP 5432 **somente** com origem no `sg-app` (referência de Security Group, não CIDR).
- Nenhuma origem externa. Egresso padrão.

### Instância EC2

`t3.micro`, AMI Amazon Linux 2023, na subnet pública A, com `iam_instance_profile = "LabInstanceProfile"` e key pair para SSH. O `user_data.sh`, renderizado por `templatefile()`, instala Docker e Docker Compose v2, grava o `docker-compose.yml` e o `.env` com os dados de conexão do RDS e executa `docker compose up -d`. Saídas: `public_ip` e `public_dns`.

### RDS PostgreSQL

PostgreSQL 15, `db.t3.micro`, 20 GB, Multi-AZ desativado (custo), `publicly_accessible = false`, associado ao DB Subnet Group com `private-a` e `private-b` e protegido pelo `sg-db`. Usuário, senha e nome do banco chegam por variáveis; host e porta são exportados como outputs para o módulo `compute`.

## Segurança

- **Isolamento de rede:** o RDS fica só em subnets privadas, sem IP público e sem rota para a internet.
- **Menor privilégio nos Security Groups:** o banco aceita apenas a porta 5432 e apenas a partir do `sg-app`. A EC2 expõe só 80 e 22.
- **SSH restrito:** a porta 22 é limitada ao IP do aluno por variável (`ssh_allowed_cidr`).
- **Credenciais:** senhas são variáveis `sensitive = true`, fornecidas por `terraform.tfvars` ou `TF_VAR_*`. `.env`, `*.tfvars` e `terraform.tfstate` estão no `.gitignore`. Nenhum segredo é commitado.
- **IAM:** nenhuma role ou usuário é criado; usa-se o `LabInstanceProfile` existente.
- **Limitação conhecida:** o tráfego é HTTP sem TLS, por restrição do Learner Lab. O estado local do Terraform pode conter a senha do banco e por isso não pode ser versionado.

## Escalabilidade

**Limitações atuais:** uma única EC2 `t3.micro` em uma AZ (ponto único de falha), RDS `db.t3.micro` sem Multi-AZ, armazenamento do Moodle (`moodledata`) no disco local da instância e ausência de balanceador de carga. O Learner Lab também limita serviços e tipos de instância.

**Em produção:**
- Application Load Balancer + Auto Scaling Group em várias AZs nas subnets públicas (a `public-b` já existe para isso).
- RDS Multi-AZ e, se necessário, réplicas de leitura.
- `moodledata` compartilhado em EFS (ou S3), pois instâncias efêmeras não podem guardar arquivos localmente; sessões e cache em Redis (ElastiCache).
- HTTPS com ACM no ALB e DNS no Route 53.

**Mudanças no Terraform:** adicionar recursos `aws_lb`, `aws_launch_template` e `aws_autoscaling_group` no módulo `compute`, `multi_az = true` no módulo `database` e um módulo novo de armazenamento (EFS).

## Custo Estimado

Valores aproximados, calculados com preços on-demand públicos da região `us-east-1` (730 h/mês). No Learner Lab o consumo sai do crédito do curso, não de cobrança real.

| Serviço | Tipo/Configuração | Custo estimado (USD/mês) |
|---|---|---|
| EC2 | `t3.micro`, On-Demand, 730h (≈ US$ 0,0104/h) | 7,59 |
| RDS PostgreSQL | `db.t3.micro`, 20 GB SSD gp2, 730h (≈ US$ 0,017/h + US$ 0,115/GB) | 14,71 |
| Armazenamento EBS (EC2) | 8 GB gp3 (≈ US$ 0,08/GB) | 0,64 |
| IPv4 público | 1 endereço (≈ US$ 0,005/h) | 3,65 |
| Transferência de dados | ≈ 10 GB de saída (primeiros 100 GB/mês são gratuitos) | 0,00 |
| VPC, subnets, IGW, Security Groups | Sem custo | 0,00 |
| **Total estimado** | | **≈ 26,59** |

> Estimativa feita manualmente com os preços listados acima; ela não foi gerada na AWS Pricing Calculator, então não há link compartilhável. Os valores podem variar conforme o uso real.
