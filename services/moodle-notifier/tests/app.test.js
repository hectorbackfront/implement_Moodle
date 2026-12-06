'use strict';

const request = require('supertest');
const { createApp } = require('../src/app');
const { createEventStore } = require('../src/services/eventStore');
const { createMoodleStatusChecker } = require('../src/services/moodleStatus');

const silent = { info: () => {}, error: () => {} };
const upChecker = { check: async () => ({ configured: true, up: true, httpStatus: 200 }) };
const downChecker = { check: async () => ({ configured: true, up: false, httpStatus: 303 }) };

function build(overrides = {}) {
  return createApp({ store: createEventStore(), statusChecker: upChecker, token: undefined, logger: silent, version: 'test', ...overrides });
}

describe('GET /health', () => {
  test('responde healthy mesmo com o Moodle fora', async () => {
    const res = await request(build({ statusChecker: downChecker })).get('/health');
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({ status: 'healthy', service: 'moodle-notifier', version: 'test' });
    expect(res.headers['x-powered-by']).toBeUndefined();
  });
});

describe('GET /status', () => {
  test('200 quando o Moodle está de pé', async () => {
    const res = await request(build()).get('/status');
    expect(res.status).toBe(200);
    expect(res.body.moodle.up).toBe(true);
  });

  test('503 quando o Moodle está fora', async () => {
    const res = await request(build({ statusChecker: downChecker })).get('/status');
    expect(res.status).toBe(503);
  });
});

describe('/events', () => {
  const event = { type: 'ROLLBACK_OK', source: 'deploy.sh', severity: 'P2', message: 'voltou', metadata: { mttrSeconds: 12 } };

  test('POST cria e GET lista', async () => {
    const app = build();
    const created = await request(app).post('/events').send(event);
    expect(created.status).toBe(201);
    expect(created.body.id).toBe(1);

    const list = await request(app).get('/events?type=ROLLBACK_OK&limit=10');
    expect(list.body.total).toBe(1);
    expect(list.body.events[0].metadata.mttrSeconds).toBe(12);
  });

  test('POST inválido devolve 400 com detalhes', async () => {
    const res = await request(build()).post('/events').send({ type: 'X' });
    expect(res.status).toBe(400);
    expect(res.body.details.length).toBeGreaterThanOrEqual(3);
  });

  test('JSON malformado devolve 400 sem stack trace', async () => {
    const res = await request(build()).post('/events').set('Content-Type', 'application/json').send('{quebrado');
    expect(res.status).toBe(400);
    expect(res.body).toEqual({ error: 'JSON inválido' });
  });

  test('GET com type desconhecido devolve 400', async () => {
    const res = await request(build()).get('/events?type=NADA');
    expect(res.status).toBe(400);
  });

  test('com token configurado, POST sem token devolve 401 e com token passa', async () => {
    const app = build({ token: 's3gredo' });
    expect((await request(app).post('/events').send(event)).status).toBe(401);
    expect((await request(app).post('/events').set('X-Notifier-Token', 's3gredo').send(event)).status).toBe(201);
  });

  test('GET /events/summary resume os eventos', async () => {
    const app = build();
    await request(app).post('/events').send({ ...event, type: 'DEPLOY_FAILED' });
    await request(app).post('/events').send(event);
    const res = await request(app).get('/events/summary');
    expect(res.body).toMatchObject({ changeFailureRate: 1, meanTimeToRecoverySeconds: 12 });
  });

  test('rota inexistente devolve 404 em JSON', async () => {
    const res = await request(build()).get('/nada');
    expect(res.status).toBe(404);
    expect(res.body.error).toBeDefined();
  });

  test('erro inesperado devolve 500 sem vazar detalhes', async () => {
    const broken = { add: () => { throw new Error('disco cheio'); }, list: () => [], summary: () => ({}) };
    const res = await request(build({ store: broken })).post('/events').send(event);
    expect(res.status).toBe(500);
    expect(res.body).toEqual({ error: 'erro interno' });
  });
});

describe('createMoodleStatusChecker', () => {
  const response = (status, body = '', headers = {}) => ({
    status,
    text: async () => body,
    headers: { get: (h) => headers[h] || null },
  });

  test('sem URL configurada não tenta acessar', async () => {
    const result = await createMoodleStatusChecker({ url: '' }).check();
    expect(result).toMatchObject({ configured: false, up: null });
  });

  test('up quando 200 e a página fala Moodle', async () => {
    const fetchImpl = async () => response(200, '<title>Moodle: Log in</title>');
    const result = await createMoodleStatusChecker({ url: 'http://x', fetchImpl }).check();
    expect(result.up).toBe(true);
  });

  test('down quando redireciona (caso do wwwroot com IP antigo)', async () => {
    const fetchImpl = async () => response(303, '', { location: 'http://44.208.21.168/' });
    const result = await createMoodleStatusChecker({ url: 'http://x', fetchImpl }).check();
    expect(result).toMatchObject({ up: false, httpStatus: 303, location: 'http://44.208.21.168/' });
  });

  test('down com mensagem de timeout', async () => {
    const fetchImpl = (url, { signal }) =>
      new Promise((resolve, reject) => {
        signal.addEventListener('abort', () => {
          const err = new Error('aborted');
          err.name = 'AbortError';
          reject(err);
        });
      });
    const result = await createMoodleStatusChecker({ url: 'http://x', fetchImpl, timeoutMs: 20 }).check();
    expect(result).toMatchObject({ up: false, message: 'timeout após 20 ms' });
  });

  test('down quando a conexão é recusada', async () => {
    const fetchImpl = async () => { throw new Error('ECONNREFUSED'); };
    const result = await createMoodleStatusChecker({ url: 'http://x', fetchImpl }).check();
    expect(result).toMatchObject({ up: false, message: 'ECONNREFUSED' });
  });
});
