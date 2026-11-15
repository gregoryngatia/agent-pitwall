import { appendFileSync, existsSync, mkdirSync, writeFileSync } from "node:fs";

const ROOT = "/Users/user/PROJECTS/agent-huddle";
const FIX = `${ROOT}/fixtures`;
const LOG = `${ROOT}/spike/log.jsonl`;
const MODE = process.env.MODE ?? "passthrough";
const HOLD = Number(process.env.HOLD_SECONDS ?? 20);
const PORT = Number(process.env.PORT ?? 47899);
mkdirSync(FIX, { recursive: true });

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const save = (name: string, body: unknown) => {
  const p = `${FIX}/${name}.json`;
  if (!existsSync(p)) writeFileSync(p, JSON.stringify(body, null, 2) + "\n");
};
const json = (o: unknown) =>
  new Response(JSON.stringify(o), { headers: { "content-type": "application/json" } });
const empty = () => new Response("", { status: 200 });

Bun.serve({
  hostname: "127.0.0.1",
  port: PORT,
  idleTimeout: 0,
  async fetch(req) {
    const url = new URL(req.url);
    if (req.method !== "POST" || url.pathname !== "/hook") return new Response("nf", { status: 404 });
    const text = await req.text();
    let b: any;
    try { b = JSON.parse(text); } catch { console.log(new Date().toISOString(), "BAD JSON", text.slice(0, 100)); return empty(); }
    const ev = b.hook_event_name, tool = b.tool_name;
    console.log(new Date().toISOString(), ev, tool ?? "");
    appendFileSync(LOG, text.replace(/\n/g, " ") + "\n");
    save(ev, b);
    if (ev === "PreToolUse" && tool === "AskUserQuestion") save("PreToolUse-AskUserQuestion", b);
    req.signal.addEventListener("abort", () => console.log(new Date().toISOString(), "CLIENT DISCONNECTED before response:", ev, tool ?? ""));

    if (ev === "PermissionRequest") {
      if (MODE === "allow") return json({ hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "allow" } } });
      if (MODE === "deny") return json({ hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "deny", message: "Denied from Agent Huddle" } } });
      if (MODE === "hold") {
        await sleep(HOLD * 1000);
        console.log(new Date().toISOString(), "HOLD done, allowing");
        return json({ hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "allow" } } });
      }
    }
    if (MODE === "answer" && ev === "PreToolUse" && tool === "AskUserQuestion") {
      const questions = b.tool_input?.questions ?? [];
      const answers: Record<string, string> = {};
      for (const q of questions) answers[q.question] = q.options?.[0]?.label;
      return json({ hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "allow", updatedInput: { questions, answers } } });
    }
    return empty();
  },
});
console.log(`spike server on 127.0.0.1:${PORT} MODE=${MODE}`);
