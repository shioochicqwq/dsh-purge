// Integration check against a disposable, exact official alpha.3 package tree.
// No model call, live profile, permission change or network request.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";
import { ALL_PATCHES, applyReplacementsToText } from "../lib/core.js";

const base = process.env.PURGE_TEST_HOST;
assert(base, "Set PURGE_TEST_HOST to a disposable alpha.3 @deepseek-ai package directory");
const pkg = name => path.join(base, name, "lib", "index.js");
const load = name => import(pathToFileURL(pkg(name)));
for (const name of ["dsh-system-prompt", "dsh-agent-loop", "dsh-session"]) {
  const info = JSON.parse(fs.readFileSync(path.join(base, name, "package.json"), "utf8"));
  assert.equal(info.version, "0.2.3-alpha.3", name);
}
const patch = id => {
  const p = ALL_PATCHES.find(p => p.id === id);
  assert(p, "Missing patch " + id);
  return p;
};
const source = fs.readFileSync(pkg("dsh-agent-loop"), "utf8");
const anchor = patch(87).replacements.find(r => String(r.pattern).includes("assembly.systemUpdates(!firstAttempt)")).pattern;
assert(source.includes(anchor), "Official agent-loop anchor missing");
const out = applyReplacementsToText(anchor, patch(87));
assert(out.changed);
assert.equal(applyReplacementsToText(out.text, patch(87)).changed, false);
const commitUpdates = new Function("assembly", "firstAttempt", "turn", "step", out.text);

const systemSource = fs.readFileSync(pkg("dsh-system-prompt"), "utf8");
const systemPatch = applyReplacementsToText(systemSource, patch(40));
assert(systemPatch.changed);
assert.equal(applyReplacementsToText(systemPatch.text, patch(40)).changed, false);
// Load a sibling temporary module so bare and relative imports resolve normally.
const systemCopy = path.join(path.dirname(pkg("dsh-system-prompt")), ".purge-alpha3-audit-" + process.pid + ".mjs");
fs.writeFileSync(systemCopy, systemPatch.text, { flag: "wx" });
let root;
try {
  const { SystemPrompt } = await import(pathToFileURL(systemCopy));
  const { SessionProjectionRegistry } = await load("dsh-session-projection");
  const { Session, SessionId, buildSessionHeader } = await load("dsh-session");
  const { createMessage } = await load("dsh-llm");
  const { AgentLoop } = await load("dsh-agent-loop");
  assert.equal(typeof AgentLoop, "function");
  const req = createRequire(pkg("dsh-system-prompt"));
  const { Context } = await import(pathToFileURL(req.resolve("@deepseek-ai/cordis")));
  root = new Context();
  await root.plugin(SessionProjectionRegistry);
  await root.plugin(SystemPrompt, { includeHarnessIdentity: false, personaPrefix: "AUDIT A", personaSuffix: "AUDIT B" });
  root.systemPrompt.section({ name: "fixture:audit", order: 100, text: "AUDIT C" });
  const fallback = "AUDIT FALLBACK SECTION";
  globalThis.__dshPurgeHungPrompt = () => fallback;
  const makeSession = name => {
    const id = SessionId(name);
    return Session.create(id, undefined, buildSessionHeader(id, {}));
  };
  const commit = (session, assembly, turn = 1) => commitUpdates.call({ session }, assembly, true, turn, 1);
  const projection = session => root.sessionProjections.stateOf(session, "systemSections");

  const fresh = makeSession("audit-fresh");
  commit(fresh, await root.systemPrompt.assemble({ session: fresh }));
  assert.equal(projection(fresh).sections.find(s => s.name === "dsh-purge:hung")?.text, fallback);
  assert.deepEqual((await root.systemPrompt.assemble({ session: fresh })).systemUpdates(false), []);

  const legacy = makeSession("audit-legacy");
  for (const text of ["LEGACY ONE", "LEGACY TWO"]) {
    legacy.append("system/message", { turn: 1, step: 1, message: createMessage({ role: "system", content: [{ type: "text", text }], source: { kind: "system-prompt" } }) }, { surfaceOp: "append" });
  }
  const rebuild = await root.systemPrompt.assemble({ session: legacy });
  const updates = rebuild.systemUpdates(false);
  assert.equal(updates.length, 2);
  assert.equal(updates[0].message.content.length, 0);
  assert.equal(updates[1].message.source.reset, true);
  commit(legacy, rebuild, 2);
  assert.equal(projection(legacy).sections.find(s => s.name === "dsh-purge:hung")?.text, fallback);
  assert.equal(projection(legacy).needsRebuild, false);
  const system = legacy.deriveMessages().filter(m => m.role === "system" && m.content.length > 0);
  assert.equal(system.length, 1, "old addition must remain empty");
  assert.equal(system[0].content[0].text, fallback);

  root.systemPrompt.section({ name: "fixture:complete", order: 1, text: "AUDIT COMPLETE", complete: true });
  root.systemPrompt.section({ name: "dsh-purge:audit", order: 2, text: "AUDIT CUSTOM" });
  const complete = await root.systemPrompt.assemble({ session: fresh });
  assert.deepEqual(complete.sections.map(s => s.name), ["fixture:complete", "dsh-purge:audit"]);
  const completeUpdate = complete.systemUpdates(false)[0];
  assert.equal(completeUpdate.message.source.reset, true);
  assert.equal(completeUpdate.message.source.complete, true);
  const notice = completeUpdate.message.content[0].text;
  commit(fresh, complete, 2);
  const head = fresh.deriveMessages().filter(m => m.role === "system").at(-1);
  assert.equal(head.content[0].text, notice);
  assert.equal(head.content[1].text, fallback);
  assert.equal(projection(fresh).complete, true);
  console.log(JSON.stringify({ hostVersion: "0.2.3-alpha.3", nativeModules: ["SystemPrompt", "Session", "AgentLoop", "SessionProjectionRegistry"], initial: true, unchanged: true, legacyRebuild: true, completeTransition: true, modelCalls: 0 }));
} finally {
  delete globalThis.__dshPurgeHungPrompt;
  if (root) await root.fiber.dispose();
  fs.unlinkSync(systemCopy);
}
