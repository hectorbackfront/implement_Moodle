# Requirements — Módulo Terraform: compute

## Contexto

O módulo `compute` provisiona a instância EC2 que executa o Moodle em contêiner
Docker na AWS. Ele depende dos outputs do módulo `networking` (subnet pública,
security group da aplicação) e dos outputs do módulo `database` (host, porta,
nome, usuário e senha do RDS).

O ambiente é o **AWS Academy Learner Lab**, que tem restrições importantes:
não é permitido criar IAM roles, usuários ou instance profiles — deve-se
referenciar o `LabInstanceProfile` já existente via data source.

---

## Requisitos Funcionais

### RF-01 — Instância EC2
- DEVE provisionar uma instância EC2 do tipo `t3.micro`.
- DEVE usar AMI Amazon Linux 2023 (buscada via data source `aws_ami`, filtro
  `al2023-ami-*-x86_64`).
- DEVE ficar na subnet pública passada como variável.
- DEVE associar o security group `sg-app` passado como variável.
- DEVE receber um IP público automático (`associate_public_ip_address = true`).

### RF-02 — IAM Instance Profile
- DEVE referenciar o `LabInstanceProfile` via `data "aws_iam_instance_profile"`.
- NÃO DEVE criar nenhum recurso `aws_iam_role`, `aws_iam_user` ou
  `aws_iam_instance_profile` — isso causa `AccessDenied` no Learner Lab.

### RF-03 — Key Pair SSH
- DEVE criar um recurso `aws_key_pair` usando a chave pública passada via
  variável `public_key`.
- DEVE associar o key pair à instância EC2.

### RF-04 — Script user_data.sh
- DEVE renderizar o arquivo `user_data.sh` via `templatefile()`, injetando as
  variáveis de conexão com o banco (host, porta, nome, usuário, senha).
- O script DEVE:
  - Instalar o Docker Engine via `dnf` (Amazon Linux 2023).
  - Instalar o Docker Compose v2 plugin.
  - Habilitar e iniciar o serviço Docker.
  - Criar o arquivo `/opt/moodle/.env` com as variáveis do banco.
  - Criar o arquivo `/opt/moodle/docker-compose.yml` referenciando a imagem
    Moodle e o banco RDS externo.
  - Executar `docker compose up -d` para subir o Moodle no boot.

### RF-05 — Outputs obrigatórios
- DEVE exportar `public_ip` (IP público da instância).
- DEVE exportar `public_dns` (DNS público da instância).

---

## Requisitos Não Funcionais

### RNF-01 — Restrições do Learner Lab
- Região fixa: `us-east-1`.
- Sem Route 53, ACM ou CloudFront.
- Acesso ao Moodle por HTTP na porta 80 via DNS público da EC2.

### RNF-02 — Segurança
- A senha do banco DEVE ser marcada como `sensitive = true` na variável.
- Nenhuma credencial pode aparecer em texto simples no código.
- O key pair usa apenas a chave pública — a chave privada nunca entra no
  repositório.

### RNF-03 — Formatação e validação
- Todos os arquivos `.tf` DEVEM passar em `terraform fmt -check`.
- O módulo DEVE passar em `terraform validate` sem erros.
- Cada arquivo `.tf` DEVE conter ao menos um comentário `# TODO:` (exigência
  dos testes automatizados do repositório).
