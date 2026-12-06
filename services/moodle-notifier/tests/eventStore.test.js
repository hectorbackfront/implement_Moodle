'use strict';

const { createEventStore, validateEvent } = require('../src/services/eventStore');

const valid = { type: 'DEPLOY_OK', source: 'deploy.sh', message: 'ok' };

describe('validateEvent', () => {
  test('aceita um evento válido', () => {
    expect(validateEvent(valid)).toEqual([]);
  });

  test.each([
    [{ ...valid, type: 'QUALQUER' }, 'type'],
    [{ ...valid, source: ' ' }, 'source'],
    [{ ...valid, message: '' }, 'message'],
    [{ ...valid, message: 'x'.repeat(1001) }, 'message'],
    [{ ...valid, severity: 'P9' }, 'severity'],
    [{ ...valid, metadata: [] }, 'metadata'],
  ])('rejeita %o', (input, field) => {
    expect(validateEvent(input).join(' ')).toContain(field);
  });

  test('rejeita corpo que não é objeto', () => {
    expect(validateEvent(null)).toHaveLength(1);
  });
});

describe('createEventStore', () => {
  const fixedNow = () => new Date('2026-12-06T12:00:00Z');

  test('guarda, lista do mais novo para o mais antigo e filtra por tipo', () => {
    const store = createEventStore({ now: fixedNow });
    store.add(valid);
    store.add({ ...valid, type: 'ALERT', severity: 'P1' });
    const all = store.list();
    expect(all.map((e) => e.id)).toEqual([2, 1]);
    expect(all[1]).toMatchObject({ severity: 'INFO', receivedAt: '2026-12-06T12:00:00.000Z', metadata: {} });
    expect(store.list({ type: 'ALERT' })).toHaveLength(1);
  });

  test('descarta os eventos mais antigos quando passa do limite', () => {
    const store = createEventStore({ maxEvents: 3 });
    for (let i = 0; i < 5; i++) store.add({ ...valid, message: `m${i}` });
    expect(store.list().map((e) => e.message)).toEqual(['m4', 'm3', 'm2']);
  });

  test('summary calcula change failure rate, MTTR e alertas abertos', () => {
    const store = createEventStore();
    store.add(valid);
    store.add(valid);
    store.add({ ...valid, type: 'DEPLOY_FAILED' });
    store.add({ ...valid, type: 'ROLLBACK_OK', metadata: { mttrSeconds: 12 } });
    store.add({ ...valid, type: 'ROLLBACK_OK', metadata: { mttrSeconds: '8' } });
    store.add({ ...valid, type: 'ALERT', severity: 'P2' });
    store.add({ ...valid, type: 'ALERT', severity: 'P4' });
    const s = store.summary();
    expect(s.changeFailureRate).toBe(0.33);
    expect(s.meanTimeToRecoverySeconds).toBe(10);
    expect(s.openAlerts).toBe(1);
    expect(s.lastRollback.metadata.mttrSeconds).toBe('8');
  });

  test('summary sem deploys devolve null em vez de dividir por zero', () => {
    const s = createEventStore().summary();
    expect(s.changeFailureRate).toBeNull();
    expect(s.meanTimeToRecoverySeconds).toBeNull();
  });

  test('clear zera eventos e ids', () => {
    const store = createEventStore();
    store.add(valid);
    store.clear();
    expect(store.add(valid).id).toBe(1);
  });
});
