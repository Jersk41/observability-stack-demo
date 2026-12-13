import { config } from './config';
import { log } from './logger';
import { createApp } from './server';
import { startTelemetry, stopTelemetry } from './telemetry';

startTelemetry();

const server = createApp();
server.listen(config.port, () => log('info', `listening on :${config.port}`));

const shutdown = (): void => {
  server.close();
  stopTelemetry().finally(() => process.exit(0));
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
