/**
 * Relay local confiable: la PC publica frames JPEG; el celular los ve por el mismo link.
 * Sin PeerJS / sin WebRTC (evita peer-unavailable detrás del túnel).
 */
const http = require("http");
const fs = require("fs");
const path = require("path");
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
const viewers = new Set();
const pubs = new Set();
const mjpegClients = new Set();

function broadcastJson(obj) {
  const raw = JSON.stringify(obj);
  for (const ws of [...pubs, ...viewers]) {
    if (ws.readyState === 1) ws.send(raw);
  }
}

function pushFrame(buf) {
  latestJpeg = buf;
  lastFrameAt = Date.now();
  for (const ws of viewers) {
    if (ws.readyState === 1) ws.send(buf);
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

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname === "/health") {
    res.writeHead(200, { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*" });
    res.end(JSON.stringify({
      ok: true,
      live: !!(latestJpeg && Date.now() - lastFrameAt < 5000),
      paused,
      viewers: viewers.size,
      pubs: pubs.size,
      ageMs: latestJpeg ? Date.now() - lastFrameAt : null
    }));
    return;
  }

  if (url.pathname === "/status") {
    res.writeHead(200, { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*" });
    res.end(JSON.stringify({ paused, live: !!(latestJpeg && Date.now() - lastFrameAt < 5000) }));
    return;
  }

  if (url.pathname === "/stream.mjpg" || url.pathname === "/stream") {
    res.writeHead(200, {
      "Content-Type": "multipart/x-mixed-replace; boundary=frame",
      "Cache-Control": "no-cache, no-store, must-revalidate",
      "Connection": "close",
      "Access-Control-Allow-Origin": "*"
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
    res.writeHead(200, { "Content-Type": mime[ext] || "application/octet-stream", "Cache-Control": "no-cache" });
    res.end(data);
  });
});

const wss = new WebSocketServer({ server, path: "/ws" });

wss.on("connection", (ws, req) => {
  const u = new URL(req.url, "http://127.0.0.1");
  const role = u.searchParams.get("role") || "view";
  ws.role = role;
  if (role === "pub") pubs.add(ws); else viewers.add(ws);

  ws.send(JSON.stringify({ type: "hello", paused, live: !!(latestJpeg && Date.now() - lastFrameAt < 5000) }));
  if (role === "view" && latestJpeg && !paused) ws.send(latestJpeg);

  ws.on("message", (data, isBinary) => {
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
      broadcastJson({ type: "alert", at: msg.at || Date.now() });
    }
    if (msg.type === "ping") {
      ws.send(JSON.stringify({ type: "pong" }));
    }
  });

  ws.on("close", () => {
    pubs.delete(ws);
    viewers.delete(ws);
  });
});

server.listen(PORT, "0.0.0.0", () => {
  console.log("Camara relay en http://127.0.0.1:" + PORT);
});
