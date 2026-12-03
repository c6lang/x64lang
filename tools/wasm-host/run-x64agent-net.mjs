// Run an x64lang-lifted wasm32 guest with the real node network shim.
//
//   node tools/wasm-host/run-x64agent-net.mjs [--wasm <file>] [--trace]
//                                             [--env KEY=VALUE]... [--env-all]
//                                             [--] [guest argv...]
//
// The guest module must have been linked from wasm/x64_runtime.c with
// -DX64_ENABLE_NET=1.  That build imports the ten historical __x64_host_*
// services plus the eight __x64_host_net_* entry points.  This file provides
// exactly those imports; the net ones are one-line calls into the same
// makeImports({memory}).env.uya_wasm_syscall table that already implements
// SOCKET/CONNECT/SEND/RECV/SENDTO/RECVFROM/GETSOCKOPT on the guest's linear
// memory, via net-worker.mjs and dns.mjs.  No socket, DNS rule or proxy rule
// is duplicated here.
//
// argv[0] is "uya-agent" (the guest's documented process name); the remaining
// argv entries are the command line after the runner switches are removed.
// The guest environment is empty by default: static glibc's getenv() uses an
// SSE2 strncmp path outside the x64lang decoder subset, so inherited host
// variables (including UYA_AGENT_*) must not be passed implicitly.  Use
// --env KEY=VALUE (repeatable) for the few values a guest really needs, or
// --env-all to opt into the complete host environment at your own risk.

import { readFileSync } from 'node:fs';
import { makeImports, SYS } from './imports.mjs';

const SYSNAMES = Object.fromEntries(Object.entries(SYS).map(([k, v]) => [v, k]));

function usage() {
  console.error('usage: node tools/wasm-host/run-x64agent-net.mjs [--wasm <file>] [--trace] [--env KEY=VALUE]... [--env-all] [--] [guest argv...]');
}

let wasmPath = '/tmp/uya-agent-net.wasm';
let trace = process.env.UYA_WASM_TRACE === '1';
let envAll = false;
const guestArgs = [];
const guestEnv = [];
const raw = process.argv.slice(2);
for (let i = 0; i < raw.length; i++) {
  const a = raw[i];
  if (a === '--wasm') {
    if (i + 1 >= raw.length) { usage(); process.exit(2); }
    wasmPath = raw[++i];
  } else if (a === '--trace') {
    trace = true;
  } else if (a === '--env') {
    if (i + 1 >= raw.length || !raw[i + 1].includes('=')) { usage(); process.exit(2); }
    guestEnv.push(raw[++i]);
  } else if (a === '--env-all') {
    envAll = true;
  } else if (a === '--') {
    guestArgs.push(...raw.slice(i + 1));
    break;
  } else if (a === '-h' || a === '--help') {
    usage();
    process.exit(0);
  } else {
    guestArgs.push(a);
  }
}

const guestArgv = ['uya-agent', ...guestArgs];
const guestEnvp = envAll
  ? Object.entries(process.env).map(([k, v]) => k + '=' + v)
  : guestEnv.slice();

class ExitSignal extends Error {
  constructor(code) { super('guest exit ' + code); this.code = code; }
}

let instance = null;
let mem = null;
const syscallLog = [];
const seenEnosys = new Map();

function guestMemory() {
  if (!mem) throw new Error('guest memory not attached');
  return mem;
}

// Copy a host string into the guest's linear memory at an offset.  The runtime
// asks for a size query (cap == 0), then a copy of exactly len+1 bytes; it adds
// the NUL itself, so only the payload bytes are written here.
function copyArgString(str, dst, cap) {
  const bytes = Buffer.from(str, 'utf8');
  const len = bytes.length;
  if (cap === 0) return len;
  if (cap < len) return -2;
  const p = Number(dst) >>> 0;
  const buf = new Uint8Array(guestMemory().buffer);
  if (p + len > buf.length) return -2;
  buf.set(bytes, p);
  return len;
}

function i32(v) {
  return Number(BigInt.asIntN(32, BigInt(v)));
}

const host = makeImports({
  getMemory: () => (instance ? instance.exports.memory : null),
  trace,
  onWrite: (fd, buf) => {
    (fd === 2 ? process.stderr : process.stdout).write(buf);
  },
  onSyscall: (nr, a, r) => {
    const name = SYSNAMES[nr] || ('nr' + nr);
    if (trace) {
      console.error('[guest-syscall] ' + name + '(' + a.map(String).join(',') + ') -> ' + String(r));
    }
    if (!syscallLog.includes(name)) syscallLog.push(name);
    const value = Number(BigInt.asIntN(64, BigInt(r)));
    if (value === -38 && !seenEnosys.has(nr)) {
      seenEnosys.set(nr, a.map(String));
      console.error('[guest-syscall] ENOSYS ' + name + '(' + a.map(String).join(',') + ')');
    }
  },
});

function syscall(...args) {
  return i32(host.syscall(...args));
}

// The ten historical host services, unchanged in meaning.  fd_read/fd_write/
// fd_close go through the same descriptor table as the sockets, so a socket
// created by SYS.SOCKET is readable/writable/closeable exactly like a file.
const env = {
  __x64_host_fd_write: (fd, ptr, len) =>
    syscall(SYS.WRITE, fd | 0, Number(ptr) >>> 0, Number(len) | 0),
  __x64_host_fd_read: (fd, ptr, len) =>
    syscall(SYS.READ, fd | 0, Number(ptr) >>> 0, Number(len) | 0),
  __x64_host_fd_close: (fd) => syscall(SYS.CLOSE, fd | 0),
  __x64_host_clock_gettime: (clk, sec, nsec) => {
    // The runtime passes &timespec.tv_sec and &timespec.tv_nsec separately;
    // the host syscall writes the whole 16-byte timespec from the first one.
    if ((Number(nsec) >>> 0) !== ((Number(sec) >>> 0) + 8)) return -22;
    return syscall(SYS.CLOCK_GETTIME, clk | 0, Number(sec) >>> 0);
  },
  __x64_host_getpid: () => process.pid | 0,
  __x64_host_exit: (code) => { throw new ExitSignal(Number(code) & 0xff); },
  __x64_host_argc: () => guestArgv.length,
  __x64_host_envc: () => guestEnvp.length,
  __x64_host_arg: (index, dst, cap) => {
    const i = Number(index) | 0;
    if (i < 0 || i >= guestArgv.length) return -1;
    return copyArgString(guestArgv[i], dst, Number(cap) >>> 0);
  },
  __x64_host_env: (index, dst, cap) => {
    const i = Number(index) | 0;
    if (i < 0 || i >= guestEnvp.length) return -1;
    return copyArgString(guestEnvp[i], dst, Number(cap) >>> 0);
  },

  // The eight net services.  Every argument is the guest offset the runtime
  // received; makeImports' table already knows how to parse sockaddr and how
  // to move payload bytes through the same Memory instance.
  __x64_host_net_socket: (domain, type, protocol) =>
    syscall(SYS.SOCKET, domain | 0, type | 0, protocol | 0),
  __x64_host_net_connect: (fd, addr, addrlen) =>
    syscall(SYS.CONNECT, fd | 0, Number(addr) >>> 0, Number(addrlen) | 0),
  __x64_host_net_send: (fd, buf, len, flags) =>
    syscall(SYS.SEND, fd | 0, Number(buf) >>> 0, Number(len) | 0, flags | 0),
  __x64_host_net_recv: (fd, buf, len, flags) =>
    syscall(SYS.RECV, fd | 0, Number(buf) >>> 0, Number(len) | 0, flags | 0),
  __x64_host_net_sendto: (fd, buf, len, flags, addr, addrlen) =>
    syscall(SYS.SENDTO, fd | 0, Number(buf) >>> 0, Number(len) | 0, flags | 0,
      Number(addr) >>> 0, Number(addrlen) | 0),
  __x64_host_net_recvfrom: (fd, buf, len, flags, addr, addrlenp) =>
    syscall(SYS.RECVFROM, fd | 0, Number(buf) >>> 0, Number(len) | 0, flags | 0,
      Number(addr) >>> 0, Number(addrlenp) >>> 0),
  __x64_host_net_close: (fd) => syscall(SYS.CLOSE, fd | 0),
  __x64_host_net_getsockopt: (fd, level, optname, optval, optlenp) =>
    syscall(SYS.GETSOCKOPT, fd | 0, level | 0, optname | 0,
      Number(optval) >>> 0, 0, Number(optlenp) >>> 0),
};

if (trace) {
  for (const name of Object.keys(env)) {
    const fn = env[name];
    env[name] = (...args) => {
      console.error('[host-import] ' + name + '(' + args.map(String).join(',') + ')');
      return fn(...args);
    };
  }
}
const imports = { env };
const bytes = readFileSync(wasmPath);
if (bytes.subarray(0, 4).toString('hex') !== '0061736d') {
  console.error('run-x64agent-net: not a wasm module: ' + wasmPath);
  process.exit(2);
}
const module = new WebAssembly.Module(bytes);
const needed = WebAssembly.Module.imports(module).map((i) => i.name);
if (trace) {
  console.error('[run-x64agent-net] wasm=' + wasmPath + ' bytes=' + bytes.length);
  console.error('[run-x64agent-net] imports=' + needed.join(','));
}

const instantiated = await WebAssembly.instantiate(module, imports);
instance = instantiated instanceof WebAssembly.Instance ? instantiated : instantiated.instance;
mem = instance.exports.memory;
host.setMemory(mem);

let rc = 0;
try {
  const entry = instance.exports._start || instance.exports.main;
  if (typeof entry !== 'function') throw new Error('guest exports neither _start nor main');
  entry();
} catch (e) {
  if (e instanceof ExitSignal) {
    rc = e.code;
  } else {
    console.error('run-x64agent-net: guest trapped: ' + (e && e.stack || e));
    rc = 134;
  }
} finally {
  try { host.close(); } catch { /* ignore */ }
}

if (trace) console.error('[run-x64agent-net] syscalls=' + syscallLog.join(','));
process.exitCode = rc;
