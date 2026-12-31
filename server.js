/**
 * Relay local blindado: la PC publica frames JPEG; el celular los ve por HTTP + WS.
 * Soporta control por HTTP (/api/pause, /status) además de WebSocket para no depender de WS.
 */
const http = require("http");
const fs = require("fs");
const path = require("path");
const { spawn } = require("child_process");
const { WebSocketServer } = require("ws");

const PORT = Number(process.env.PORT || 8765);
const ROOT = __dirname;

const mime = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".txt": "text/plain; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".ico": "image/x-icon"
};

let latestJpeg = null;
let paused = false;
let lastFrameAt = 0;
let lastAlertAt = 0;
let cameraOn = false;
let alarmOn = false;
let alarmAt = 0;
let pubProc = null;
const viewers = new Set();
const pubs = new Set();
const mjpegClients = new Set();
const EDGE = "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe";
const EDGE_PROFILE = path.join(ROOT, "edge-cam-profile");

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, bypass-tunnel-reminder"
};

function broadcastJson(obj) {
  const raw = JSON.stringify(obj);
  for (const ws of [...pubs, ...viewers]) {
    if (ws.readyState === 1) {
      try { ws.send(raw); } catch (_) {}
    }
  }
}

function pushFrame(buf) {
  latestJpeg = buf;
  lastFrameAt = Date.now();
  for (const ws of viewers) {
    if (ws.readyState === 1 && ws.bufferedAmount < 512 * 1024) {
      try { ws.send(buf); } catch (_) {}
    }
  }
  for (const res of mjpegClients) {
    try {
      res.write("--frame\r\nContent-Type: image/jpeg\r\nContent-Length: " + buf.length + "\r\n\r\n");
      res.write(buf);
      res.write("\r\n");
    } catch (_) {
      mjpegClients.delete(res);
    }
  }
}

function readJsonBody(req) {
  return new Promise((resolve) => {
    let raw = "";
    req.on("data", (chunk) => {
      raw += chunk;
      if (raw.length > 16384) req.destroy();
    });
    req.on("end", () => {
      try { resolve(JSON.parse(raw || "{}")); } catch { resolve({}); }
    });
    req.on("error", () => resolve({}));
  });
}

function isLive() {
  return !!(latestJpeg && Date.now() - lastFrameAt < 6000);
}

function statusPayload() {
  return {
    ok: true,
    live: isLive(),
    paused,
    lastAlertAt,
    viewers: viewers.size,
    pubs: pubs.size,
    ageMs: latestJpeg ? Date.now() - lastFrameAt : null,
    cameraOn,
    alarmOn,
    alarmAt,
    graceMs: 480000
  };
}

function stopPublisher() {
  cameraOn = false;
  alarmOn = false;
  alarmAt = 0;
  paused = false;
  latestJpeg = null;
  lastFrameAt = 0;
  if (pubProc && pubProc.pid) {
    try { process.kill(pubProc.pid); } catch (_) {}
  }
  pubProc = null;
  spawn("powershell.exe", [
    "-NoProfile", "-Command",
    "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'edge-cam-profile' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"
  ], { windowsHide: true, stdio: "ignore" });
}

function startPublisher() {
  if (pubProc && !pubProc.killed) {
    cameraOn = true;
    return;
  }
  cameraOn = true;
  try { fs.mkdirSync(EDGE_PROFILE, { recursive: true }); } catch (_) {}
  pubProc = spawn(EDGE, [
    "--headless=new",
    "--disable-gpu",
    "--use-fake-ui-for-media-stream",
    "--autoplay-policy=no-user-gesture-required",
    "--user-data-dir=" + EDGE_PROFILE,
    "http://127.0.0.1:" + PORT + "/?mode=broadcast"
  ], { windowsHide: true, stdio: "ignore" });
  pubProc.on("exit", () => { pubProc = null; });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, "http://127.0.0.1");

  if (req.method === "OPTIONS") {
    res.writeHead(204, CORS);
    res.end();
    return;
  }

  if (url.pathname === "/health" || url.pathname === "/status") {
    res.writeHead(200, { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify(statusPayload()));
    return;
  }

  if (url.pathname === "/api/camera" && req.method === "POST") {
    const body = await readJsonBody(req);
    if (body.on === false) stopPublisher();
    else startPublisher();
    res.writeHead(200, { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify(statusPayload()));
    return;
  }

  if (url.pathname === "/api/alarm" && req.method === "POST") {
    const body = await readJsonBody(req);
    if (body.on === false) {
      alarmOn = false;
      alarmAt = 0;
    } else {
      if (!cameraOn) startPublisher();
      alarmOn = true;
      alarmAt = Date.now();
    }
    broadcastJson({ type: "alarm", alarmOn, alarmAt });
    res.writeHead(200, { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify(statusPayload()));
    return;
  }

  if (url.pathname === "/api/off" && req.method === "POST") {
    stopPublisher();
    broadcastJson({ type: "off" });
    res.writeHead(200, { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify(statusPayload()));
    return;
  }

  if (url.pathname === "/api/pause" && req.method === "POST") {
    const body = await readJsonBody(req);
    paused = !!body.paused;
    broadcastJson({ type: "pause", paused });
    res.writeHead(200, { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify({ ok: true, paused }));
    return;
  }

  if (url.pathname === "/api/alert" && req.method === "POST") {
    const body = await readJsonBody(req);
    lastAlertAt = Number(body.at) || Date.now();
    broadcastJson({ type: "alert", at: lastAlertAt });
    res.writeHead(200, { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify({ ok: true, lastAlertAt }));
    return;
  }

  if (url.pathname === "/frame.jpg" || url.pathname === "/frame") {
    if (!latestJpeg) {
      res.writeHead(503, { ...CORS, "Content-Type": "text/plain", "Cache-Control": "no-store" });
      res.end("no frame");
      return;
    }
    res.writeHead(200, {
      ...CORS,
      "Content-Type": "image/jpeg",
      "Content-Length": latestJpeg.length,
      "Cache-Control": "no-store, no-cache, must-revalidate",
      "X-Live": isLive() ? "1" : "0",
      "X-Paused": paused ? "1" : "0"
    });
    if (req.method === "HEAD") { res.end(); return; }
    res.end(latestJpeg);
    return;
  }

  if (url.pathname === "/stream.mjpg" || url.pathname === "/stream") {
    res.writeHead(200, {
      ...CORS,
      "Content-Type": "multipart/x-mixed-replace; boundary=frame",
      "Cache-Control": "no-cache, no-store, must-revalidate",
      "Connection": "close"
    });
    mjpegClients.add(res);
    req.on("close", () => mjpegClients.delete(res));
    if (latestJpeg && !paused) {
      try {
        res.write("--frame\r\nContent-Type: image/jpeg\r\nContent-Length: " + latestJpeg.length + "\r\n\r\n");
        res.write(latestJpeg);
        res.write("\r\n");
      } catch (_) {}
    }
    return;
  }

  let filePath = url.pathname === "/" ? "/index.html" : url.pathname;
  filePath = path.normalize(path.join(ROOT, decodeURIComponent(filePath)));
  if (!filePath.startsWith(ROOT)) {
    res.writeHead(403); res.end("Forbidden"); return;
  }
  fs.readFile(filePath, (err, data) => {
    if (err) { res.writeHead(404); res.end("Not found"); return; }
    const ext = path.extname(filePath).toLowerCase();
    res.writeHead(200, {
      ...CORS,
      "Content-Type": mime[ext] || "application/octet-stream",
      "Cache-Control": "no-cache"
    });
    res.end(data);
  });
});

const wss = new WebSocketServer({ server, path: "/ws" });

wss.on("connection", (ws, req) => {
  const u = new URL(req.url, "http://127.0.0.1");
  const role = u.searchParams.get("role") || "view";
  ws.role = role;
  ws.isAlive = true;
  if (role === "pub") pubs.add(ws); else viewers.add(ws);

  ws.on("pong", () => { ws.isAlive = true; });

  try {
    ws.send(JSON.stringify({ type: "hello", paused, live: isLive(), lastAlertAt, cameraOn, alarmOn, alarmAt }));
  } catch (_) {}

  ws.on("message", (data, isBinary) => {
    ws.isAlive = true;
    if (isBinary || data instanceof Buffer || data instanceof ArrayBuffer) {
      if (ws.role !== "pub" || paused) return;
      const buf = Buffer.isBuffer(data) ? data : Buffer.from(data);
      if (buf.length > 20) pushFrame(buf);
      return;
    }
    let msg;
    try { msg = JSON.parse(String(data)); } catch { return; }
    if (msg.type === "pause") {
      paused = !!msg.paused;
      broadcastJson({ type: "pause", paused });
    }
    if (msg.type === "alert") {
      lastAlertAt = Number(msg.at) || Date.now();
      broadcastJson({ type: "alert", at: lastAlertAt });
    }
    if (msg.type === "ping") {
      try { ws.send(JSON.stringify({ type: "pong" })); } catch (_) {}
    }
  });

  ws.on("close", () => {
    pubs.delete(ws);
    viewers.delete(ws);
  });
  ws.on("error", () => {
    pubs.delete(ws);
    viewers.delete(ws);
  });
});

// Keepalive: limpia sockets muertos y evita corte del túnel por inactividad
setInterval(() => {
  for (const ws of wss.clients) {
    if (ws.isAlive === false) {
      pubs.delete(ws);
      viewers.delete(ws);
      try { ws.terminate(); } catch (_) {}
      continue;
    }
    ws.isAlive = false;
    try { ws.ping(); } catch (_) {}
  }
}, 15000);

server.on("error", (err) => {
  console.error("server error", err);
});

process.on("uncaughtException", (err) => {
  console.error("uncaughtException", err);
});

server.listen(PORT, "0.0.0.0", () => {
  console.log("Camara relay en http://127.0.0.1:" + PORT);
});
