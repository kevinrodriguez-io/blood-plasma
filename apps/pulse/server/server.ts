import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  PLASMA_ABI_HASH,
  PulseModule,
  PulseError,
} from "../bindings/ts/pulse.ts";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, "../../..");
const WASM_PATH = path.join(ROOT, "target/pulse_plasma.wasm");
const WEB_INDEX = path.join(ROOT, "apps/pulse/web/index.html");
const BROWSER_MJS = path.join(ROOT, "apps/pulse/bindings/ts/pulse.mjs");

const PORT = Number(process.env.PULSE_PORT ?? 8787);

const wasmBytes = fs.readFileSync(WASM_PATH);
const pulse = await PulseModule.load(wasmBytes);
const board = pulse.createPulseBoard("Blood Plasma Pulse");

// Seed one welcome task via Blood core so the board is immediately alive
board.addTask("Bootstrap Blood Plasma WASM Core", 8, 9);

const sseClients = new Set<http.ServerResponse>();

function broadcastSnapshot(): void {
  const json = board.snapshotJson();
  const frame = `event: snapshot\ndata: ${json}\n\n`;
  for (const res of sseClients) {
    res.write(frame);
  }
}

function sendJson(res: http.ServerResponse, status: number, body: unknown): void {
  const payload = typeof body === "string" ? body : JSON.stringify(body);
  res.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "access-control-allow-origin": "*",
  });
  res.end(payload);
}

async function readJsonBody(req: http.IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(Buffer.from(chunk));
  const text = Buffer.concat(chunks).toString("utf8").trim();
  return text ? (JSON.parse(text) as Record<string, unknown>) : {};
}

const server = http.createServer(async (req, res) => {
  try {
    const url = new URL(req.url ?? "/", `http://127.0.0.1:${PORT}`);

    if (req.method === "OPTIONS") {
      res.writeHead(204, {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "GET,POST,OPTIONS",
        "access-control-allow-headers": "content-type",
      });
      res.end();
      return;
    }

    // Static Web app + Browser-native Blood Plasma WASM artifacts
    if (req.method === "GET" && (url.pathname === "/" || url.pathname === "/index.html")) {
      res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
      res.end(fs.readFileSync(WEB_INDEX));
      return;
    }
    if (req.method === "GET" && url.pathname === "/pulse.mjs") {
      res.writeHead(200, { "content-type": "application/javascript; charset=utf-8" });
      res.end(fs.readFileSync(BROWSER_MJS));
      return;
    }
    if (req.method === "GET" && url.pathname === "/pulse_plasma.wasm") {
      res.writeHead(200, { "content-type": "application/wasm" });
      res.end(wasmBytes);
      return;
    }

    // Health + ABI verification endpoint
    if (req.method === "GET" && url.pathname === "/api/health") {
      sendJson(res, 200, {
        ok: true,
        runtime: "node-wasm32",
        abiHash: `0x${PLASMA_ABI_HASH.toString(16)}`,
        revision: Number(board.revision()),
        taskCount: Number(board.taskCount()),
      });
      return;
    }

    // Live Blood JSON snapshot
    if (req.method === "GET" && url.pathname === "/api/snapshot") {
      sendJson(res, 200, board.snapshotJson());
      return;
    }

    // Server-Sent Events stream for Web / Swift / Kotlin live updates
    if (req.method === "GET" && url.pathname === "/api/events") {
      res.writeHead(200, {
        "content-type": "text/event-stream",
        "cache-control": "no-cache",
        connection: "keep-alive",
        "access-control-allow-origin": "*",
      });
      sseClients.add(res);
      res.write(`event: snapshot\ndata: ${board.snapshotJson()}\n\n`);
      req.on("close", () => sseClients.delete(res));
      return;
    }

    // Create task via Blood WASM `PulseBoard.add_task`
    if (req.method === "POST" && url.pathname === "/api/tasks") {
      const body = await readJsonBody(req);
      const title = String(body.title ?? "");
      const urgency = Number(body.urgency ?? 5);
      const impact = Number(body.impact ?? 5);
      try {
        const item = board.addTask(title, urgency, impact);
        const badge = pulse.formatBadge(item.title, urgency, impact);
        broadcastSnapshot();
        sendJson(res, 201, {
          id: Number(item.id),
          title: item.title,
          priority: item.priority,
          badge,
          revision: Number(board.revision()),
        });
      } catch (err) {
        if (err instanceof PulseError) {
          sendJson(res, 400, { error: err.detail });
          return;
        }
        throw err;
      }
      return;
    }

    // Rust worker claims highest-priority Todo task via Blood WASM `PulseBoard.claim_next`
    if (req.method === "POST" && url.pathname === "/api/claim") {
      const body = await readJsonBody(req);
      const worker = String(body.worker ?? "rust-worker");
      const task = board.claimNext(worker);
      if (!task) {
        sendJson(res, 200, { task: null });
        return;
      }
      broadcastSnapshot();
      sendJson(res, 200, {
        task: {
          id: Number(task.id),
          title: task.title,
          priority: task.priority,
          assignee: task.assignee,
        },
      });
      return;
    }

    // Rust worker posts completion + telemetry via Blood WASM `PulseBoard.complete_task`
    if (req.method === "POST" && url.pathname === "/api/complete") {
      const body = await readJsonBody(req);
      const id = BigInt(Number(body.id ?? 0));
      const latencyUs = Number(body.latency_us ?? 0);
      try {
        const done = board.completeTask(id, latencyUs);
        broadcastSnapshot();
        sendJson(res, 200, {
          id: Number(done.id),
          status: "Done",
          latency_us: done.latencyUs,
          revision: Number(board.revision()),
        });
      } catch (err) {
        if (err instanceof PulseError) {
          sendJson(res, 404, { error: err.detail });
          return;
        }
        throw err;
      }
      return;
    }

    sendJson(res, 404, { error: "not_found" });
  } catch (err) {
    sendJson(res, 500, { error: String(err) });
  }
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(
    `[pulse-server] listening on http://127.0.0.1:${PORT} | Blood WASM ABI 0x${PLASMA_ABI_HASH.toString(16)} (${(wasmBytes.length / 1024).toFixed(1)} KB)`
  );
});

process.on("SIGINT", () => {
  board.close();
  server.close(() => process.exit(0));
});
process.on("SIGTERM", () => {
  board.close();
  server.close(() => process.exit(0));
});
