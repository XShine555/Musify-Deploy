#!/usr/bin/env node
// Exposes the local WSL development stack on the LAN, for testing Native on a phone.
//
//   node Deploy/scripts/lan-forward.mjs            (requires LAN_HOST_IP)
//
// It binds only the LAN address, so it never collides with the loopback listeners that WSL publishes. node.exe
// already has an inbound firewall rule, so no elevation is needed. Zitadel is reached through the instance
// domain `host.docker.internal` and told the public host with `x-zitadel-public-host` (the LAN address must be
// a trusted domain of the instance). Redirects, login pages and API answers that still name
// `host.docker.internal` are rewritten to the LAN address, because the phone cannot resolve that name.
import http from 'node:http';
import net from 'node:net';

const LAN_HOST_IP = process.env.LAN_HOST_IP;
if (!LAN_HOST_IP) {
  console.error('LAN_HOST_IP is required.');
  process.exit(1);
}
const INSTANCE_HOST = 'host.docker.internal';
const UPSTREAM_ADDRESS = '127.0.0.1';

const ZITADEL_PORT = 8080;
const LOGIN_PORT = 3900;
const STORAGE_PORT = 8333;
const API_PORT = 5111;
const GATEWAY_PORT = 8081;

// Only URLs are rewritten: the instance domain also appears inside login names (admin@zitadel.host.docker.internal),
// which must stay as Zitadel knows them. Covers plain, JSON-escaped and percent-encoded URLs.
const INSTANCE_URL_PATTERN = /(https?(?::|%3A)(?:\\?\/|%2F){2})host\.docker\.internal/gi;

// The same routes that config/edge/development-edge.conf lets through the tunnel. Keep both in line.
const IDENTITY_PATHS = /^\/(\.well-known|oauth\/v2|oidc\/v1|ui\/login|ui\/v2\/login|assets\/v1)\//;
const ASSET_PATHS = /^\/assets\/v1\//;
const STORAGE_PATHS = /^\/webapi-storage\/./;
const READ_METHODS = ['GET', 'HEAD'];

// Encoded or repeated separators and dot segments could mean another path to the service behind.
const AMBIGUOUS_PATH = /%(2e|2f|5c)|\\|\/\/|\/\.{1,2}(\/|$)/i;

function allowIdentity(method, path) {
  return IDENTITY_PATHS.test(path) && (!ASSET_PATHS.test(path) || READ_METHODS.includes(method));
}

function allowSignedStorage(method, path, query) {
  return STORAGE_PATHS.test(path) && [...READ_METHODS, 'PUT'].includes(method) && /(^|&)X-Amz-Signature=/i.test(query);
}

function isAllowed(request, allow) {
  const [path, query = ''] = request.url.split(/\?(.*)/s);
  return !AMBIGUOUS_PATH.test(path) && allow(request.method, path, query);
}

function toLan(text) {
  return text.replace(INSTANCE_URL_PATTERN, `$1${LAN_HOST_IP}`);
}

function toInstance(text) {
  return text.replaceAll(LAN_HOST_IP, INSTANCE_HOST);
}

function startHttpProxy(port, { upstreamHost, extraHeaders = {}, allow, rewriteTypes, presentAsInstance }) {
  const server = http.createServer((request, response) => {
    if (allow && !isAllowed(request, allow)) {
      response.writeHead(404).end();
      return;
    }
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
        if (!rewriteTypes?.test(contentType) || request.method === 'HEAD') {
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
  return server;
}

function connectUpstream(port, client) {
  const upstream = net.connect(port, UPSTREAM_ADDRESS);
  const close = () => {
    client.destroy();
    upstream.destroy();
  };
  client.on('error', close);
  upstream.on('error', close);
  client.pipe(upstream).pipe(client);
  return upstream;
}

// The playback hub. Node hands over the bare connection, so the request that opened it is written again.
function forwardWebSockets(server, port) {
  server.on('upgrade', (request, client, head) => {
    const headers = [];
    for (let index = 0; index < request.rawHeaders.length; index += 2) {
      headers.push(`${request.rawHeaders[index]}: ${request.rawHeaders[index + 1]}\r\n`);
    }
    client.unshift(head);
    client.unshift(`${request.method} ${request.url} HTTP/1.1\r\n${headers.join('')}\r\n`);
    connectUpstream(port, client);
  });
}

function startTcpProxy(port) {
  const server = net.createServer((client) => connectUpstream(port, client));
  server.listen(port, LAN_HOST_IP, () => console.log(`tcp  ${LAN_HOST_IP}:${port} -> ${UPSTREAM_ADDRESS}:${port}`));
}

startHttpProxy(ZITADEL_PORT, {
  upstreamHost: `${INSTANCE_HOST}:${ZITADEL_PORT}`,
  extraHeaders: { 'x-zitadel-public-host': `${LAN_HOST_IP}:${ZITADEL_PORT}` },
  allow: allowIdentity,
});
startHttpProxy(LOGIN_PORT, {
  upstreamHost: `${INSTANCE_HOST}:${LOGIN_PORT}`,
  allow: allowIdentity,
  rewriteTypes: /^(text\/|application\/json|application\/x-component)/i,
  presentAsInstance: true,
});
// Uploads. The signature covers the host the API signed for, so that is the one storage has to see.
startHttpProxy(STORAGE_PORT, { upstreamHost: `${INSTANCE_HOST}:${STORAGE_PORT}`, allow: allowSignedStorage });
forwardWebSockets(startHttpProxy(API_PORT, { rewriteTypes: /^application\/json/i }), API_PORT);
startTcpProxy(GATEWAY_PORT);
