#!/usr/bin/env node
// Exposes the local WSL development stack on the LAN, for testing Native on a phone.
//
//   node Deploy/scripts/lan-forward.mjs            (requires LAN_HOST_IP)
//
// It binds only the LAN address, so it never collides with the loopback listeners that WSL publishes. node.exe
// already has an inbound firewall rule, so no elevation is needed. Zitadel is reached through the instance
// domain `host.docker.internal` and told the public host with `x-zitadel-public-host` (the LAN address must be
// a trusted domain of the instance). Redirects and login pages that still name `host.docker.internal` are
// rewritten to the LAN address, because the phone cannot resolve that name.
import http from 'node:http';
import net from 'node:net';

const LAN_HOST_IP = process.env.LAN_HOST_IP;
if (!LAN_HOST_IP) {
  console.error('LAN_HOST_IP is required.');
  process.exit(1);
}
const INSTANCE_HOST = 'host.docker.internal';
const UPSTREAM_ADDRESS = '127.0.0.1';
const REWRITABLE_CONTENT_TYPES = /^(text\/|application\/json|application\/x-component)/i;

const ZITADEL_PORT = 8080;
const LOGIN_PORT = 3900;
const TCP_PORTS = [5111, 8081];

// Only URLs are rewritten: the instance domain also appears inside login names (admin@zitadel.host.docker.internal),
// which must stay as Zitadel knows them. Covers plain, JSON-escaped and percent-encoded URLs.
const INSTANCE_URL_PATTERN = /(https?(?::|%3A)(?:\\?\/|%2F){2})host\.docker\.internal/gi;

function toLan(text) {
  return text.replace(INSTANCE_URL_PATTERN, `$1${LAN_HOST_IP}`);
}

function toInstance(text) {
  return text.replaceAll(LAN_HOST_IP, INSTANCE_HOST);
}

function startHttpProxy(port, { upstreamHost, extraHeaders = {}, rewriteBody, presentAsInstance }) {
  const server = http.createServer((request, response) => {
    const headers = {
      ...request.headers,
      host: upstreamHost ?? request.headers.host,
      'accept-encoding': 'identity',
      ...extraHeaders,
    };
    if (presentAsInstance) {
      // The login UI forwards the host it sees to Zitadel, which only knows the instance domain.
      for (const name of ['origin', 'referer']) {
        if (typeof headers[name] === 'string') headers[name] = toInstance(headers[name]);
      }
    }
    const upstream = http.request(
      { host: UPSTREAM_ADDRESS, port, method: request.method, path: request.url, headers },
      (upstreamResponse) => {
        const responseHeaders = { ...upstreamResponse.headers };
        for (const name of ['location', 'x-action-redirect']) {
          if (typeof responseHeaders[name] === 'string') responseHeaders[name] = toLan(responseHeaders[name]);
        }
        const contentType = upstreamResponse.headers['content-type'] ?? '';
        if (!rewriteBody || !REWRITABLE_CONTENT_TYPES.test(contentType)) {
          response.writeHead(upstreamResponse.statusCode ?? 502, responseHeaders);
          upstreamResponse.pipe(response);
          return;
        }
        const chunks = [];
        upstreamResponse.on('data', (chunk) => chunks.push(chunk));
        upstreamResponse.on('end', () => {
          const body = Buffer.from(toLan(Buffer.concat(chunks).toString('utf8')), 'utf8');
          delete responseHeaders['transfer-encoding'];
          responseHeaders['content-length'] = body.length;
          response.writeHead(upstreamResponse.statusCode ?? 502, responseHeaders);
          response.end(body);
        });
      },
    );
    upstream.on('error', (error) => {
      console.error(`[${port}] upstream error: ${error.message}`);
      if (!response.headersSent) response.writeHead(502);
      response.end();
    });
    request.pipe(upstream);
  });
  server.listen(port, LAN_HOST_IP, () => console.log(`http ${LAN_HOST_IP}:${port} -> ${UPSTREAM_ADDRESS}:${port}`));
}

function startTcpProxy(port) {
  const server = net.createServer((client) => {
    const upstream = net.connect(port, UPSTREAM_ADDRESS);
    client.pipe(upstream).pipe(client);
    const close = () => {
      client.destroy();
      upstream.destroy();
    };
    client.on('error', close);
    upstream.on('error', close);
  });
  server.listen(port, LAN_HOST_IP, () => console.log(`tcp  ${LAN_HOST_IP}:${port} -> ${UPSTREAM_ADDRESS}:${port}`));
}

startHttpProxy(ZITADEL_PORT, {
  upstreamHost: `${INSTANCE_HOST}:${ZITADEL_PORT}`,
  extraHeaders: { 'x-zitadel-public-host': `${LAN_HOST_IP}:${ZITADEL_PORT}` },
});
startHttpProxy(LOGIN_PORT, { upstreamHost: `${INSTANCE_HOST}:${LOGIN_PORT}`, rewriteBody: true, presentAsInstance: true });
for (const port of TCP_PORTS) startTcpProxy(port);
