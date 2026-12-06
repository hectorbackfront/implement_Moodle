'use strict';

const express = require('express');
const { validateEvent, EVENT_TYPES } = require('../services/eventStore');

function createEventsRouter({ store, token, logger }) {
  const router = express.Router();

  // Escrita protegida por token compartilhado (opcional, mas ligado em produção)
  function requireToken(req, res, next) {
    if (!token) return next();
    if (req.get('x-notifier-token') === token) return next();
    return res.status(401).json({ error: 'token inválido ou ausente (header X-Notifier-Token)' });
  }

  router.post('/', requireToken, (req, res) => {
    const errors = validateEvent(req.body);
    if (errors.length > 0) {
      return res.status(400).json({ error: 'evento inválido', details: errors });
    }
    const event = store.add(req.body);
    logger.info({ msg: 'evento recebido', id: event.id, type: event.type, source: event.source, severity: event.severity });
    return res.status(201).json(event);
  });

  router.get('/', (req, res) => {
    const { type } = req.query;
    if (type && !EVENT_TYPES.includes(type)) {
      return res.status(400).json({ error: `type deve ser um de: ${EVENT_TYPES.join(', ')}` });
    }
    const limit = Math.min(Math.max(parseInt(req.query.limit, 10) || 50, 1), 500);
    const events = store.list({ type, limit });
    return res.json({ total: events.length, events });
  });

  router.get('/summary', (req, res) => res.json(store.summary()));

  return router;
}

module.exports = { createEventsRouter };
