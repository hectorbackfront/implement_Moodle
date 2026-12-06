# moodle-notifier — imagem de produção (Aula 13)
# Multi-stage: o estágio "deps" instala só as dependências de produção; a
# imagem final não tem npm cache, testes nem devDependencies.

FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && npm cache clean --force

FROM node:22-alpine
ENV NODE_ENV=production \
    PORT=3001
WORKDIR /app

# Código e dependências pertencem ao root e são só leitura para o usuário node
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION}

# Nunca rodar como root
USER node
EXPOSE 3001

# Usa o fetch nativo do Node: não precisa instalar curl/wget na imagem
HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "src/server.js"]
