// TCP echo server for tests/net_echo.sh.  Binds an ephemeral loopback port,
// prints "PORT <n>" for the shell to read, and exits 0 after echoing "ping".
import net from 'node:net';

const server = net.createServer((sock) => {
  let got = Buffer.alloc(0);
  sock.on('data', (chunk) => {
    got = Buffer.concat([got, chunk]);
    sock.write(chunk);
    if (got.length >= 4) {
      const ok = got.subarray(0, 4).toString('latin1') === 'ping';
      console.log((ok ? 'ECHOED ' : 'BAD ') + JSON.stringify(got.toString('latin1')));
      sock.end();
      setTimeout(() => server.close(() => process.exit(ok ? 0 : 1)), 20);
    }
  });
  sock.on('error', (e) => console.log('SOCKERR ' + e.message));
});
server.on('error', (e) => { console.log('SERVERERR ' + e.message); process.exit(1); });
server.listen(0, '127.0.0.1', () => console.log('PORT ' + server.address().port));
setTimeout(() => { console.log('TIMEOUT'); process.exit(1); }, 15000);
