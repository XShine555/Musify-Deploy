// Stands in for docker in tests/musify.test.mjs: records every call and answers the few that are read.
// FAKE_DOCKER_FAIL is a pattern: a call that matches it fails.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from 'node:fs';

const directory = process.env.FAKE_DOCKER_DIRECTORY;
const domainFile = `${directory}/identity-domain`;
const call = process.argv.slice(2).join(' ');
appendFileSync(`${directory}/calls`, `${call}\n`);

if (process.env.FAKE_DOCKER_FAIL && new RegExp(process.env.FAKE_DOCKER_FAIL).test(call)) {
  console.error('fake failure');
  process.exit(1);
}
if (/ up .*zitadel zitadel-login$/.test(call)) {
  writeFileSync(domainFile, call.includes('remote-identity.yml') ? 'new-name.trycloudflare.com' : 'host.docker.internal');
}
// cmd.exe drops the ^ of the filters.
if (call.startsWith('ps --filter name=infra-')) console.log('infra-postgres\ninfra-zitadel');
if (call.startsWith('ps --all') && existsSync(`${directory}/old-worker`)) console.log('old-worker-id');
if (call.endsWith(' config --services')) console.log('postgres\nzitadel\nprovision');
if (call.startsWith('logs ')) console.log('Visit https://new-name.trycloudflare.com');
if (call === 'inspect infra-zitadel') {
  const domain = existsSync(domainFile) ? readFileSync(domainFile, 'utf8') : 'host.docker.internal';
  const Env = domain.includes('trycloudflare')
    ? [`ZITADEL_EXTERNALDOMAIN=${domain}`, 'ZITADEL_EXTERNALPORT=443', 'ZITADEL_EXTERNALSECURE=true']
    : [`ZITADEL_EXTERNALDOMAIN=${domain}`, 'ZITADEL_EXTERNALPORT=8080', 'ZITADEL_EXTERNALSECURE=false'];
  console.log(JSON.stringify([{ Config: { Env } }]));
}
