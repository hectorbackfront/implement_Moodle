'use strict';

const { createApp, createLogger } = require('./app');

const port = Number(process.env.PORT) || 3001;
const logger = createLogger();
const server = createApp({ logger }).listen(port, () => {
  logger.info({ msg: `ouvindo na porta ${port}`, moodleUrl: process.env.MOODLE_URL || null });
});

// Encerramento limpo: o Docker manda SIGTERM no stop/rollback
for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    logger.info({ msg: `${signal} recebido, encerrando` });
    server.close(() => process.exit(0));
  });
}
