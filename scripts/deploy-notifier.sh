#!/bin/bash
# =============================================================================
# deploy-notifier.sh — CD do moodle-notifier na EC2 do Moodle (Aula 13)
#
#   1. build da imagem com tag = SHA do commit (tag imutável no ECR)
#   2. push no ECR (repositório criado pelo módulo terraform/modules/registry)
#   3. na EC2: login no ECR (LabInstanceProfile) e deploy com o mesmo
#      deploy.sh do Moodle -> health check + rollback automático
#
# O notifier fica em /opt/notifier, ouvindo só em 127.0.0.1:3001 (não abre
# porta no Security Group). O deploy.sh e o sync-wwwroot.sh do Moodle mandam
# eventos para ele via NOTIFY_URL.
#
# Uso: ./scripts/deploy-notifier.sh <ip-da-ec2> [chave-ssh]
# Requer: credenciais AWS válidas, Docker, terraform output disponível
# =============================================================================
set -euo pipefail

HOST="${1:?informe o IP da EC2}"
KEY="${2:-$HOME/.ssh/moodle_key}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SSH=(ssh -i "$KEY" -o BatchMode=yes -o LogLevel=ERROR "ec2-user@$HOST")
SCP=(scp -q -i "$KEY" -o LogLevel=ERROR)

REPO=$(terraform -chdir="$ROOT/terraform" output -raw notifier_ecr_url)
REGISTRY="${REPO%%/*}"
TAG=$(git -C "$ROOT" rev-parse --short HEAD)
IMAGE="$REPO:$TAG"

echo "== 1) build $IMAGE"
docker build -q --build-arg APP_VERSION="$TAG" -t "$IMAGE" "$ROOT/services/moodle-notifier" >/dev/null

echo "== 2) push no ECR"
aws ecr get-login-password --region us-east-1 | docker login -u AWS --password-stdin "$REGISTRY" >/dev/null
if aws ecr describe-images --region us-east-1 --repository-name moodle-notifier --image-ids imageTag="$TAG" >/dev/null 2>&1; then
  echo "   tag $TAG já existe no ECR (tags imutáveis): reaproveitando"
else
  docker push -q "$IMAGE"
fi

echo "== 3) deploy na EC2 $HOST"
"${SCP[@]}" "$ROOT/scripts/deploy.sh" "ec2-user@$HOST:/tmp/deploy.sh"
"${SSH[@]}" bash -s -- "$IMAGE" "$REGISTRY" <<'REMOTE'
set -euo pipefail
IMAGE="$1"; REGISTRY="$2"
sudo install -m 755 /tmp/deploy.sh /opt/moodle/deploy.sh
sudo mkdir -p /opt/notifier

# Token compartilhado entre o notifier e os scripts do Moodle (gerado uma vez)
if ! sudo test -s /opt/notifier/.env; then
  TOKEN=$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')
  IP=$(curl -s http://checkip.amazonaws.com)
  printf 'NOTIFIER_TOKEN=%s\nMOODLE_URL=http://%s/login/index.php\n' "$TOKEN" "$IP" | sudo tee /opt/notifier/.env >/dev/null
  sudo chmod 600 /opt/notifier/.env
fi

# Primeiro deploy: cria o compose com a imagem nova (sem versão anterior)
if ! sudo test -f /opt/notifier/docker-compose.yml; then
  sudo tee /opt/notifier/docker-compose.yml >/dev/null <<EOF
services:
  notifier:
    image: $IMAGE
    ports:
      - "127.0.0.1:3001:3001"
    env_file:
      - .env
    restart: always
    mem_limit: 128m
EOF
fi

aws ecr get-login-password --region us-east-1 | sudo docker login -u AWS --password-stdin "$REGISTRY" >/dev/null
sudo /opt/moodle/deploy.sh --dir /opt/notifier --service notifier \
  --image "$IMAGE" --url http://127.0.0.1:3001/health --expect healthy --timeout 60 --interval 3
REMOTE
echo "== notifier publicado: $IMAGE"
