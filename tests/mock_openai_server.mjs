// Deterministic OpenAI-compatible mock for tests/agent_probe.sh.
// Binds an ephemeral loopback port, prints "PORT <n>", logs the exact request
// line/body, and answers a valid chat.completion JSON document.
import http from 'node:http';

const BODY = JSON.stringify({
  id: 'chatcmpl-mock',
  object: 'chat.completion',
  created: 1,
  model: 'mock',
  choices: [{
    index: 0,
    message: { role: 'assistant', content: 'pong' },
    finish_reason: 'stop',
  }],
  usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 },
});

const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (d) => { body += d; });
  req.on('end', () => {
    console.log('REQ ' + req.method + ' ' + req.url);
    console.log('REQ-BODY ' + body.replace(/\s+/g, ' ').slice(0, 1000));
    res.writeHead(200, {
      'content-type': 'application/json',
      'content-length': Buffer.byteLength(BODY),
    });
    res.end(BODY);
    setTimeout(() => server.close(() => process.exit(0)), 100);
  });
});
server.on('error', (e) => { console.log('SERVERERR ' + e.message); process.exit(1); });
server.listen(0, '127.0.0.1', () => console.log('PORT ' + server.address().port));
setTimeout(() => { console.log('TIMEOUT'); process.exit(1); }, 60000);
