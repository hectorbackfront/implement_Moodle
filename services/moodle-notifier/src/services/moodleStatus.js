'use strict';

/**
 * Verifica se o Moodle responde do ponto de vista do usuário: a página de
 * login com HTTP 200 e a palavra "Moodle". Foi esse teste que pegou o
 * incidente do wwwroot (Aula 12), que o status do contêiner não pegava.
 */
function createMoodleStatusChecker({ url, timeoutMs = 5000, fetchImpl = globalThis.fetch } = {}) {
  async function check() {
    if (!url) {
      return { configured: false, up: null, message: 'MOODLE_URL não configurada' };
    }
    const started = Date.now();
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const response = await fetchImpl(url, { redirect: 'manual', signal: controller.signal });
      const body = response.status === 200 ? await response.text() : '';
      const up = response.status === 200 && /moodle/i.test(body);
      return {
        configured: true,
        up,
        httpStatus: response.status,
        latencyMs: Date.now() - started,
        message: up ? 'Moodle respondendo' : `resposta inesperada (HTTP ${response.status})`,
        location: response.headers.get('location') || undefined,
      };
    } catch (error) {
      return {
        configured: true,
        up: false,
        httpStatus: null,
        latencyMs: Date.now() - started,
        message: error.name === 'AbortError' ? `timeout após ${timeoutMs} ms` : error.message,
      };
    } finally {
      clearTimeout(timer);
    }
  }

  return { check };
}

module.exports = { createMoodleStatusChecker };
