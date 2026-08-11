#!/usr/bin/env node

import { execFileSync } from "node:child_process";
import { chmod, mkdir, readFile, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";

const KEYCHAIN_SERVICE = "com.piagent.gateway";
const LAUNCHD_LABEL = "com.piagent.wechat";

function requireEnv(name) {
  const value = process.env[name]?.trim();
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

function shellQuote(value) {
  return `'${value.replaceAll("'", `'\\''`)}'`;
}

function xml(value) {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&apos;");
}

function readKeychainToken(account) {
  try {
    return execFileSync(
      "/usr/bin/security",
      ["find-generic-password", "-a", account, "-s", KEYCHAIN_SERVICE, "-w"],
      { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] },
    ).trim();
  } catch (error) {
    const stderr = error?.stderr?.toString().trim();
    throw new Error(`Gateway token is not available in macOS Keychain${stderr ? `: ${stderr}` : "."}`);
  }
}

async function fetchModelIds(baseUrl, token) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 10_000);
  try {
    const response = await fetch(`${baseUrl.replace(/\/$/, "")}/models`, {
      headers: { Authorization: `Bearer ${token}` },
      signal: controller.signal,
    });
    if (!response.ok) {
      throw new Error(`Gateway /models returned HTTP ${response.status}: ${await response.text()}`);
    }
    const body = await response.json();
    const ids = [...new Set((body.data ?? []).map((item) => item?.id).filter((id) => typeof id === "string" && id))];
    if (!ids.length) throw new Error("Gateway /models returned no model IDs.");
    return ids.sort();
  } finally {
    clearTimeout(timer);
  }
}

async function writeModels(config) {
  const token = readKeychainToken(config.user);
  const modelIds = await fetchModelIds(config.gatewayBaseUrl, token);
  if (!modelIds.includes(config.defaultModel)) {
    throw new Error(
      `Configured model '${config.defaultModel}' is not advertised by the gateway. Available: ${modelIds.join(", ")}`,
    );
  }

  const models = modelIds.map((id) => {
    const model = {
      id,
      name: `Local Codex · ${id}`,
      reasoning: /(codex|gpt-5|o[134])/i.test(id),
      input: ["text"],
    };
    if (/^gpt-5\.6-(luna|sol|terra)$/.test(id)) {
      model.input = ["text", "image"];
      model.contextWindow = 1_050_000;
      model.maxTokens = 128_000;
    }
    return model;
  });

  const keyCommand = `!/usr/bin/security find-generic-password -a ${shellQuote(config.user)} -s ${shellQuote(KEYCHAIN_SERVICE)} -w`;
  const output = {
    providers: {
      "local-codex": {
        baseUrl: config.gatewayBaseUrl,
        api: "openai-responses",
        apiKey: keyCommand,
        authHeader: true,
        models,
      },
    },
  };
  const modelsPath = path.join(config.agentDir, "models.json");
  await writeFile(modelsPath, `${JSON.stringify(output, null, 2)}\n`, "utf8");
  await chmod(modelsPath, 0o600);
  return modelIds;
}

async function patchWechatState(agentDir) {
  const sourceDir = path.join(agentDir, "npm", "node_modules", "pi-wechat-assistant", "src");
  const patches = [
    {
      file: "auth.ts",
      from: "const STATE_DIR = path.join(os.homedir(), '.pi', 'agent', 'wechat-assistant')",
      to: "const AGENT_DIR = process.env.PI_CODING_AGENT_DIR ?? path.join(os.homedir(), '.pi', 'agent')\nconst STATE_DIR = path.join(AGENT_DIR, 'wechat-assistant')",
      marker: "const AGENT_DIR = process.env.PI_CODING_AGENT_DIR",
    },
    {
      file: "logger.ts",
      from: "?? path.join(os.homedir(), '.pi', 'agent', 'wechat-assistant', 'debug.log')",
      to: "?? path.join(process.env.PI_CODING_AGENT_DIR ?? path.join(os.homedir(), '.pi', 'agent'), 'wechat-assistant', 'debug.log')",
      marker: "process.env.PI_CODING_AGENT_DIR ?? path.join(os.homedir()",
    },
  ];

  for (const patch of patches) {
    const filePath = path.join(sourceDir, patch.file);
    let content;
    try {
      content = await readFile(filePath, "utf8");
    } catch {
      console.warn(`Warning: WeChat compatibility target was not found: ${filePath}`);
      continue;
    }
    if (content.includes(patch.marker)) continue;
    if (!content.includes(patch.from)) {
      console.warn(`Warning: pi-wechat-assistant changed; ${patch.file} was not patched automatically.`);
      continue;
    }
    await writeFile(filePath, content.replace(patch.from, patch.to), "utf8");
  }
}

function makePlist(config) {
  const pathParts = [
    path.dirname(config.nodeBin),
    path.dirname(config.codexBin),
    "/opt/homebrew/bin",
    "/usr/local/bin",
    "/usr/bin",
    "/bin",
    "/usr/sbin",
    "/sbin",
  ];
  const launchPath = [...new Set(pathParts)].join(":");
  const environment = {
    HOME: config.home,
    PATH: launchPath,
    PI_AGENT_ROOT: config.root,
    PI_CODING_AGENT_DIR: config.agentDir,
    PI_CODEX_BIN: config.codexBin,
    PI_WECHAT_DEBUG: "1",
    PI_WECHAT_DEBUG_FILE: path.join(config.logsDir, "wechat-debug.log"),
    NO_PROXY: "localhost,127.0.0.1,::1",
    no_proxy: "localhost,127.0.0.1,::1",
  };
  if (config.httpProxy) {
    environment.HTTP_PROXY = config.httpProxy;
    environment.HTTPS_PROXY = config.httpProxy;
    environment.http_proxy = config.httpProxy;
    environment.https_proxy = config.httpProxy;
  }
  if (config.socksProxy) {
    environment.ALL_PROXY = config.socksProxy;
    environment.all_proxy = config.socksProxy;
  }

  const envXml = Object.entries(environment)
    .map(([key, value]) => `      <key>${xml(key)}</key>\n      <string>${xml(value)}</string>`)
    .join("\n");

  const args = [config.nodeBin, path.join(config.root, "bin", "supervisor.mjs"), path.join(config.root, "config", "config.json")];
  const argsXml = args.map((arg) => `      <string>${xml(arg)}</string>`).join("\n");

  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>${LAUNCHD_LABEL}</string>
    <key>ProgramArguments</key>
    <array>
${argsXml}
    </array>
    <key>WorkingDirectory</key>
    <string>${xml(config.workspace)}</string>
    <key>EnvironmentVariables</key>
    <dict>
${envXml}
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>ProcessType</key>
    <string>Background</string>
    <key>StandardOutPath</key>
    <string>${xml(path.join(config.logsDir, "pi.stdout.log"))}</string>
    <key>StandardErrorPath</key>
    <string>${xml(path.join(config.logsDir, "pi.stderr.log"))}</string>
  </dict>
</plist>
`;
}

async function loadConfig(root) {
  return JSON.parse(await readFile(path.join(root, "config", "config.json"), "utf8"));
}

async function main() {
  const syncOnly = process.argv.includes("--sync-only");
  const rootArg = process.argv.indexOf("--root");
  const requestedRoot = rootArg >= 0 ? process.argv[rootArg + 1] : undefined;

  if (syncOnly) {
    if (!requestedRoot) throw new Error("--sync-only requires --root <path>.");
    const config = await loadConfig(path.resolve(requestedRoot));
    const ids = await writeModels(config);
    console.log(`Synchronized ${ids.length} gateway model(s). Default: ${config.defaultModel}`);
    return;
  }

  const root = path.resolve(requireEnv("PI_AGENT_ROOT"));
  const config = {
    schemaVersion: 1,
    platform: "darwin",
    label: LAUNCHD_LABEL,
    user: requireEnv("PI_AGENT_USER"),
    uid: Number(requireEnv("PI_AGENT_UID")),
    home: requireEnv("PI_AGENT_HOME"),
    root,
    agentDir: path.resolve(requireEnv("PI_CODING_AGENT_DIR")),
    workspace: path.resolve(requireEnv("PI_AGENT_WORKSPACE")),
    logsDir: path.resolve(requireEnv("PI_AGENT_LOGS")),
    nodeBin: path.resolve(requireEnv("PI_NODE_BIN")),
    piCli: path.resolve(requireEnv("PI_CLI")),
    codexBin: path.resolve(requireEnv("PI_CODEX_BIN")),
    gatewayBaseUrl: requireEnv("PI_GATEWAY_BASE_URL").replace(/\/$/, ""),
    defaultModel: requireEnv("PI_DEFAULT_MODEL"),
    httpProxy: process.env.PI_HTTP_PROXY?.trim() ?? "",
    socksProxy: process.env.PI_SOCKS_PROXY?.trim() ?? "",
    installedAt: new Date().toISOString(),
  };

  await Promise.all([
    mkdir(path.join(root, "config"), { recursive: true }),
    mkdir(config.agentDir, { recursive: true }),
    mkdir(config.workspace, { recursive: true }),
    mkdir(config.logsDir, { recursive: true }),
  ]);
  await patchWechatState(config.agentDir);
  const ids = await writeModels(config);

  const configPath = path.join(root, "config", "config.json");
  await writeFile(configPath, `${JSON.stringify(config, null, 2)}\n`, "utf8");
  await chmod(configPath, 0o600);

  const launchAgentsDir = path.join(os.homedir(), "Library", "LaunchAgents");
  await mkdir(launchAgentsDir, { recursive: true });
  const plistPath = path.join(launchAgentsDir, `${LAUNCHD_LABEL}.plist`);
  await writeFile(plistPath, makePlist(config), "utf8");
  await chmod(plistPath, 0o600);

  console.log(`Configured ${ids.length} gateway model(s).`);
  console.log(`Configuration: ${configPath}`);
  console.log(`LaunchAgent: ${plistPath}`);
}

main().catch((error) => {
  console.error(`Configuration failed: ${error.message}`);
  process.exitCode = 1;
});
