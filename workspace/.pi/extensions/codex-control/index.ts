import { spawn } from "node:child_process";
import { connect } from "node:net";
import { StringDecoder } from "node:string_decoder";
import { Type } from "typebox";
import type { AgentToolResult } from "@earendil-works/pi-agent-core";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type CodexMode = "read-only" | "workspace-write";

interface CodexDetails {
  command: string;
  cwd: string;
  mode: CodexMode;
  threadId?: string;
  exitCode: number;
  stderr: string;
}

const MAX_STDERR_CHARS = 12_000;
const MAX_FINAL_CHARS = 80_000;

function clip(text: string, max: number): string {
  if (text.length <= max) return text;
  return `${text.slice(0, max)}\n\n[truncated ${text.length - max} characters]`;
}

export default function (pi: ExtensionAPI) {
  pi.registerTool({
    name: "codex_delegate",
    label: "Delegate to Codex",
    description: [
      "Run the locally authenticated Codex CLI as a specialist coding agent.",
      "Use read-only for analysis, planning, and review.",
      "Use workspace-write only when the user explicitly asks Codex to modify files.",
      "The working directory is fixed to the current Pi workspace.",
    ].join(" "),
    parameters: Type.Object({
      task: Type.String({ description: "Self-contained task for Codex" }),
      mode: Type.Optional(
        Type.Union([Type.Literal("read-only"), Type.Literal("workspace-write")], {
          description: "Codex sandbox mode. Defaults to read-only.",
          default: "read-only",
        }),
      ),
      timeoutSeconds: Type.Optional(
        Type.Integer({
          description: "Maximum run time in seconds (30-1800). Defaults to 600.",
          minimum: 30,
          maximum: 1800,
          default: 600,
        }),
      ),
    }),

    async execute(_toolCallId, params, signal, onUpdate, ctx) {
      const mode: CodexMode = params.mode ?? "read-only";
      const timeoutSeconds = Math.max(30, Math.min(params.timeoutSeconds ?? 600, 1800));
      const codexBin = process.env.PI_CODEX_BIN || "codex";
      const args = [
        "--ask-for-approval",
        "never",
        "--sandbox",
        mode,
        "--cd",
        ctx.cwd,
        "exec",
        "--json",
        "--color",
        "never",
        "--ephemeral",
        "--ignore-user-config",
        "-",
      ];
      if (process.platform === "win32") {
        args.unshift("--config", 'windows.sandbox="unelevated"');
      }

      let threadId: string | undefined;
      let finalResponse = "";
      let stderr = "";
      let jsonBuffer = "";
      let settled = false;
      let timedOut = false;

      const partial = (text: string, exitCode = -1): AgentToolResult<CodexDetails> => ({
        content: [{ type: "text", text }],
        details: {
          command: `${codexBin} exec`,
          cwd: ctx.cwd,
          mode,
          threadId,
          exitCode,
          stderr: clip(stderr, MAX_STDERR_CHARS),
        },
      });

      const processLine = (line: string) => {
        if (!line.trim()) return;
        try {
          const event = JSON.parse(line);
          if (event.type === "thread.started" && typeof event.thread_id === "string") {
            threadId = event.thread_id;
            onUpdate?.(partial(`Codex thread ${threadId} started in ${mode} mode...`));
          }
          if (
            event.type === "item.completed" &&
            event.item?.type === "agent_message" &&
            typeof event.item.text === "string"
          ) {
            finalResponse = event.item.text;
            onUpdate?.(partial(clip(finalResponse, 4_000)));
          }
          if (event.type === "error" && typeof event.message === "string") {
            stderr += `${event.message}\n`;
          }
        } catch {
          stderr += `Unparsed Codex output: ${line}\n`;
        }
      };

      const brokerPipe = process.env.PI_CODEX_BROKER_PIPE;
      let exitCode: number;
      if (brokerPipe) {
        exitCode = await new Promise<number>((resolve) => {
          const socket = connect(brokerPipe);
          let responseBuffer = "";

          const finish = (code: number) => {
            if (settled) return;
            settled = true;
            clearTimeout(timer);
            signal?.removeEventListener("abort", abort);
            socket.destroy();
            resolve(code);
          };

          const abort = () => finish(130);
          const timer = setTimeout(() => {
            timedOut = true;
            finish(124);
          }, timeoutSeconds * 1000 + 15_000);

          socket.setEncoding("utf8");
          socket.on("connect", () => {
            const cwd = Buffer.from(ctx.cwd, "utf8").toString("base64");
            const task = Buffer.from(params.task, "utf8").toString("base64");
            socket.write(`${mode}\t${timeoutSeconds}\t${cwd}\t${task}\n`);
          });
          socket.on("data", (chunk) => {
            responseBuffer += chunk;
            const newline = responseBuffer.indexOf("\n");
            if (newline < 0) return;
            const fields = responseBuffer.slice(0, newline).split("\t");
            if (fields.length !== 3) {
              stderr += "Invalid response from the Codex broker.\n";
              finish(1);
              return;
            }
            const code = Number.parseInt(fields[0], 10);
            const stdout = Buffer.from(fields[1], "base64").toString("utf8");
            stderr += Buffer.from(fields[2], "base64").toString("utf8");
            for (const line of stdout.split("\n")) processLine(line);
            finish(Number.isFinite(code) ? code : 1);
          });
          socket.on("error", (error) => {
            stderr += `Codex broker error: ${error.message}\n`;
            finish(1);
          });
          socket.on("end", () => {
            if (!settled) {
              stderr += "Codex broker disconnected before returning a result.\n";
              finish(1);
            }
          });

          if (signal?.aborted) abort();
          else signal?.addEventListener("abort", abort, { once: true });
        });
      } else {
        exitCode = await new Promise<number>((resolve) => {
          const stdoutDecoder = new StringDecoder("utf8");
          const stderrDecoder = new StringDecoder("utf8");
          const proc = spawn(codexBin, args, {
            cwd: ctx.cwd,
            shell: false,
            stdio: ["pipe", "pipe", "pipe"],
            windowsHide: true,
          });

          const finish = (code: number) => {
            if (settled) return;
            settled = true;
            clearTimeout(timer);
            signal?.removeEventListener("abort", abort);
            resolve(code);
          };

          const abort = () => {
            proc.kill();
            finish(130);
          };

          const timer = setTimeout(() => {
            timedOut = true;
            proc.kill();
            finish(124);
          }, timeoutSeconds * 1000);

          proc.stdout.on("data", (chunk) => {
            jsonBuffer += stdoutDecoder.write(chunk);
            const lines = jsonBuffer.split("\n");
            jsonBuffer = lines.pop() ?? "";
            for (const line of lines) processLine(line);
          });

          proc.stderr.on("data", (chunk) => {
            stderr += stderrDecoder.write(chunk);
            if (stderr.length > MAX_STDERR_CHARS * 2) stderr = stderr.slice(-MAX_STDERR_CHARS);
          });

          proc.on("error", (error) => {
            stderr += `${error.message}\n`;
            finish(1);
          });

          proc.on("close", (code) => {
            jsonBuffer += stdoutDecoder.end();
            stderr += stderrDecoder.end();
            if (jsonBuffer.trim()) processLine(jsonBuffer);
            finish(code ?? 1);
          });

          proc.stdin.on("error", (error) => {
            if ((error as NodeJS.ErrnoException).code !== "EPIPE") stderr += `${error.message}\n`;
          });
          proc.stdin.end(Buffer.from(params.task, "utf8"));

          if (signal?.aborted) abort();
          else signal?.addEventListener("abort", abort, { once: true });
        });
      }

      const prefix = threadId ? `Codex thread: ${threadId}\n` : "";
      if (exitCode !== 0) {
        const reason = timedOut ? `timed out after ${timeoutSeconds}s` : `failed with exit code ${exitCode}`;
        return {
          ...partial(`${prefix}Codex ${reason}.\n\n${clip(stderr, MAX_STDERR_CHARS)}`, exitCode),
          isError: true,
        };
      }

      return partial(`${prefix}${clip(finalResponse || "Codex completed without a final text response.", MAX_FINAL_CHARS)}`, 0);
    },
  });
}
