// A controlled HTTP peer for testing the real Bruno runner and its failure status.
// This is not a substitute for the Floci deployment test.
const http = require("node:http");
const fs = require("node:fs");

http.createServer((req, res) => {
  let body = "";
  req.on("data", chunk => { body += chunk; });
  req.on("end", () => {
    console.log(JSON.stringify({ method: req.method, path: req.url, body }));
    const prefix = req.url === "/updated" ? "updated" : "bundled";
    const response = req.url === "/wrong-body" ? "incorrect" : `${prefix}:${req.method}:${body}`;
    res.writeHead(req.url === "/wrong-status" ? 503 : 200, { "content-type": "text/plain" });
    res.end(response);
  });
}).listen(8080, "0.0.0.0", () => fs.writeFileSync("/tmp/ready", "ready"));
