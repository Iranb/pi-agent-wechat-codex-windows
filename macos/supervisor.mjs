#!/usr/bin/env node

import { spawn } from "node:child_process";
import { readFile } from "node:fs/promises";

const configPath = process.argv[2];
if (!configPath) {
  console.error("Usage: supervisor.mjs <config.json>");
  process.exit(2);
}

const config = JSON.parse(await readFile(configPath, "utf8"));
const args = [
  config.piCli,
  "--mode",
  "rpc",
  "--provider",
  "local-codex",
  "--model",
  config.defaultModel,
  "--thinking",
  "max",
  "--tools",
  "read,grep,find,ls,codex_delegate",
  "--approve",
  "--session-id",
  "pi-wechat-launchagent",
];

const child = spawn(config.nodeBin, args, {
  cwd: config.workspace,
  env: process.env,
  shell: false,
  stdio: ["pipe", "inherit", "inherit"],
});

// RPC mode normally reads newline-delimited requests from stdin. Keeping this
// writable pipe open prevents launchd's null stdin from making Pi exit at EOF;
// the WeChat extension can then keep serving messages in the background.
child.stdin.on("error", (error) => {
  if (error.code !== "EPIPE") console.error(`Pi stdin error: ${error.message}`);
});

let stopping = false;
let exited = false;
function stop(signal) {
  if (stopping) return;
  stopping = true;
  if (!child.killed) child.kill(signal);
  const timer = setTimeout(() => {
    if (!exited) child.kill("SIGKILL");
  }, 8_000);
  timer.unref();
}

process.on("SIGTERM", () => stop("SIGTERM"));
process.on("SIGINT", () => stop("SIGINT"));
child.on("error", (error) => {
  console.error(`Unable to start Pi: ${error.message}`);
  process.exitCode = 1;
});
child.on("close", (code, signal) => {
  exited = true;
  if (signal && !stopping) console.error(`Pi exited from signal ${signal}.`);
  process.exitCode = code ?? (stopping ? 0 : 1);
});
