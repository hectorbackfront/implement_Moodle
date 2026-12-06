'use strict';

const express = require('express');
const { createEventStore } = require('./services/eventStore');
const { createMoodleStatusChecker } = require('./services/moodleStatus');
const { createEventsRouter } = require('./routes/events');

const SERVICE = 'moodle-notifier';

function createLogger(silent = false) {
  const write = (level) => (fields) => {
    if (!silent) console.log(JSON.stringify({ level, service: SERVICE, time: new Date().toISOString(), ...fields }));
  };
  return { info: write('info'), error: write('error') };
}

function createApp({
  store = createEventStore(),
  statusChecker = createMoodleStatusChecker({ url: process.env.MOODLE_URL }),
  token = process.env.NOTIFIER_TOKEN,
  logger = createLogger(process.env.NODE_ENV === 'test'),
  version = process.env.APP_VERSION || 'dev',
} = {}) {
  const app = express();
  app.disable('x-powered-by');
  app.use(express.json({ limit: '32kb' }));

  // Liveness: o processo está de pé (usado pelo HEALTHCHECK do Docker)
  app.get('/health', (req, res) => {
    res.json({ status: 'healthy', service: SERVICE, version, uptimeSeconds: Math.round(process.uptime()) });
  });

  // Status do Moodle visto de fora (não derruba o /health se o Moodle cair)
  app.get('/status', async (req, res) => {
    const moodle = await statusChecker.check();
    res.status(moodle.up === false ? 503 : 200).json({ service: SERVICE, moodle });
  });

  app.use('/events', createEventsRouter({ store, token, logger }));

  app.use((req, res) => res.status(404).json({ error: 'rota não encontrada' }));

  // JSON malformado e erros inesperados viram respostas JSON, sem stack trace
  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    if (err.type === 'entity.parse.failed') {
      return res.status(400).json({ error: 'JSON inválido' });
    }
    logger.error({ msg: 'erro inesperado', error: err.message });
    return res.status(500).json({ error: 'erro interno' });
  });

  return app;
}

module.exports = { createApp, createLogger };
