'use strict';

/**
 * Armazena os eventos operacionais do Moodle (deploys, rollbacks, alertas).
 *
 * Em memória e com limite de tamanho: o serviço é pequeno de propósito e
 * roda numa t3.micro junto com o Moodle. Quando passar a precisar de
 * histórico persistente, trocar por uma tabela própria (um banco por serviço).
 */

const EVENT_TYPES = Object.freeze([
  'DEPLOY_STARTED',
  'DEPLOY_OK',
  'DEPLOY_FAILED',
  'ROLLBACK_OK',
  'ROLLBACK_FAILED',
  'ALERT',
  'WWWROOT_CHANGED',
]);

const SEVERITIES = Object.freeze(['P1', 'P2', 'P3', 'P4', 'INFO']);

function validateEvent(input) {
  const errors = [];
  if (!input || typeof input !== 'object') {
    return ['corpo deve ser um objeto JSON'];
  }
  if (!EVENT_TYPES.includes(input.type)) {
    errors.push(`type deve ser um de: ${EVENT_TYPES.join(', ')}`);
  }
  if (typeof input.source !== 'string' || input.source.trim() === '') {
    errors.push('source é obrigatório (ex.: deploy.sh, aiops-lambda)');
  }
  if (typeof input.message !== 'string' || input.message.trim() === '') {
    errors.push('message é obrigatório');
  } else if (input.message.length > 1000) {
    errors.push('message deve ter no máximo 1000 caracteres');
  }
  if (input.severity !== undefined && !SEVERITIES.includes(input.severity)) {
    errors.push(`severity deve ser um de: ${SEVERITIES.join(', ')}`);
  }
  if (input.metadata !== undefined && (typeof input.metadata !== 'object' || Array.isArray(input.metadata))) {
    errors.push('metadata deve ser um objeto');
  }
  return errors;
}

function createEventStore({ maxEvents = 500, now = () => new Date() } = {}) {
  let events = [];
  let nextId = 1;

  function add(input) {
    const event = {
      id: nextId++,
      type: input.type,
      source: input.source.trim(),
      severity: input.severity || 'INFO',
      message: input.message.trim(),
      metadata: input.metadata || {},
      receivedAt: now().toISOString(),
    };
    events.push(event);
    if (events.length > maxEvents) {
      events = events.slice(events.length - maxEvents);
    }
    return event;
  }

  function list({ type, limit = 50 } = {}) {
    const filtered = type ? events.filter((e) => e.type === type) : events;
    return filtered.slice(-limit).reverse();
  }

  /**
   * Resumo no espírito das métricas DORA: quantos deploys, quantos falharam
   * (change failure rate) e quanto tempo os rollbacks levaram (MTTR).
   */
  function summary() {
    const count = (t) => events.filter((e) => e.type === t).length;
    const deploysFinished = count('DEPLOY_OK') + count('DEPLOY_FAILED');
    const mttrs = events
      .filter((e) => e.type === 'ROLLBACK_OK' && Number.isFinite(Number(e.metadata.mttrSeconds)))
      .map((e) => Number(e.metadata.mttrSeconds));
    const last = (t) => [...events].reverse().find((e) => e.type === t) || null;

    return {
      totalEvents: events.length,
      byType: Object.fromEntries(EVENT_TYPES.map((t) => [t, count(t)])),
      changeFailureRate: deploysFinished === 0 ? null : Number((count('DEPLOY_FAILED') / deploysFinished).toFixed(2)),
      meanTimeToRecoverySeconds: mttrs.length === 0 ? null : Math.round(mttrs.reduce((a, b) => a + b, 0) / mttrs.length),
      lastDeploy: last('DEPLOY_OK'),
      lastRollback: last('ROLLBACK_OK'),
      openAlerts: events.filter((e) => e.type === 'ALERT' && ['P1', 'P2'].includes(e.severity)).length,
    };
  }

  function clear() {
    events = [];
    nextId = 1;
  }

  return { add, list, summary, clear };
}

module.exports = { createEventStore, validateEvent, EVENT_TYPES, SEVERITIES };
