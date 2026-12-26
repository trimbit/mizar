import { execFile, spawn } from 'node:child_process';
import { resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { randomUUID } from 'node:crypto';

const binary = resolve('build/toolbox/source');
export function toolbox(port) {
  const origin = 'http://127.0.0.1:' + port;
  let run;
  function stop() {
    if (!run) return;
    clearTimeout(run.timer);
    if (run.child.exitCode === null) run.child.kill();
    run = undefined;
  }
  function feed() {
    clearTimeout(run.timer);
    run.timer = setTimeout(stop, 8000);
  }
  return {
    name: 'mizar-local-tools',
    apply: 'serve',
    configureServer(server) {
      server.httpServer?.once('close', stop);
      server.middlewares.use(async (req, res, next) => {
        const url = new URL(req.url, origin);
        if (url.pathname !== '/toolbox' && url.pathname !== '/__source') return next();
        res.setHeader('Cache-Control', 'no-store');
        res.setHeader('X-Frame-Options', 'DENY');
        res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
        function send(data, status = 200) {
          res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(data));
        }
        if (req.headers.host !== '127.0.0.1:' + port || req.socket.remoteAddress !== '127.0.0.1')
          return send({}, 403);
        if (url.pathname === '/toolbox') {
          res.setHeader('Content-Type', 'text/html; charset=utf-8');
          return res.end(
            await server.transformIndexHtml(
              '/toolbox',
              `<!doctype html>
            <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
            <title>Mizar · Toolbox</title></head><body style="margin:0"><div id="lab"></div>
            <script type="module" src="/@fs/${resolve('tools/toolbox/main.ts')}"></script></body></html>`,
            ),
          );
        }
        // This local developer process has no access to the Mizar admin token.
        if (req.method !== 'POST' || req.headers.origin !== origin || req.headers['x-mizar-toolbox'] !== '1')
          return send({}, 403);
        const params = url.searchParams;
        const action = params.get('action');
        if (action === 'list') {
          return execFile(binary, ['list'], { timeout: 3000 }, (error, out) => {
            if (error) return send({}, 503);
            try {
              send(JSON.parse(out));
            } catch {
              send({}, 503);
            }
          });
        }
        if (action === 'start') {
          if (run) return send({}, 409);
          const args = ['screen', 'duration', 'mode', 'fps'].map((k) => params.get(k));
          if (
            args.some((v) => !/^\d{1,10}$/.test(v)) ||
            ![10, 30, 300].includes(+args[1]) ||
            +args[2] > 6 ||
            +args[3] < 1 ||
            +args[3] > 240
          )
            return send({}, 400);
          const child = spawn(binary, args, { stdio: ['pipe', 'pipe', 'ignore'] });
          const current = (run = { id: randomUUID(), child, times: [], ready: false, done: false });
          feed();
          const lines = createInterface({ input: child.stdout });
          lines.on('line', (line) => {
            try {
              const data = JSON.parse(line);
              if (data.ready) {
                current.ready = { width: data.width, height: data.height };
                current.readyAt = performance.now();
              }
              if (data.times) current.times.push(...data.times);
              if (data.done) current.done = true;
            } catch {
              child.kill();
            }
          });
          child.on('error', () => {
            current.failed = true;
          });
          child.on('close', () => {
            current.failed = !current.done;
          });
          return send({ id: current.id });
        }
        if (!run || run.id !== params.get('id')) return send({}, 404);
        if (action === 'stop') {
          stop();
          return send({});
        }
        if (action !== 'poll') return send({}, 400);
        feed();
        const { ready, done, failed, times } = run;
        return send({
          ready,
          done,
          failed,
          age: ready ? performance.now() - run.readyAt : 0,
          times: times.splice(0),
        });
      });
    },
  };
}
