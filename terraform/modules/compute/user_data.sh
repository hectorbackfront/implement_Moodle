#!/bin/bash
set -euo pipefail

# TODO: Customize the Moodle image version or add extra configuration steps as needed

# Install Docker Engine
dnf install -y docker

# Install Docker Compose v2 plugin
mkdir -p /usr/local/lib/docker/cli-plugins
curl -SL https://github.com/docker/compose/releases/latest/download/docker-compose-linux-x86_64 \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# Enable and start Docker
systemctl enable --now docker

# Create Moodle directory
mkdir -p /opt/moodle

# Write environment file
cat > /opt/moodle/.env <<EOF
MOODLE_DATABASE_HOST=${db_host}
MOODLE_DATABASE_PORT_NUMBER=${db_port}
MOODLE_DATABASE_NAME=${db_name}
MOODLE_DATABASE_USER=${db_user}
MOODLE_DATABASE_PASSWORD=${db_password}
EOF

# Write docker-compose.yml
cat > /opt/moodle/docker-compose.yml <<'COMPOSE'
services:
  moodle:
    image: oksigenia/moodle:latest
    ports:
      - "80:8080"
    env_file:
      - .env
    restart: always
COMPOSE

# Start Moodle
cd /opt/moodle && docker compose up -d
