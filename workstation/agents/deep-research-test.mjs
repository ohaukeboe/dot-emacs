// Run: node workstation/agents/deep-research-test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("./skills-pi-only/deep-research/research.js", import.meta.url), "utf8");
const AsyncFunction = (async () => {}).constructor;
const ok = (structuredOutput) => ({ ok: true, structuredOutput });

// verdicts: claim text -> one verdict for each vote, or null for a failed check
async function run({ claims, groups, verdicts, args }) {
  const keys = [];
  const all = async (items) => items.map(({ key }) => {
    assert(!keys.includes(key), "duplicate key " + key);
    keys.push(key);
    const [kind, index, lens] = key.split("-");
    if (kind === "research") return claims[index] ? ok({ claims: claims[index], gaps: [] }) : { ok: false };
    if (kind === "merge") return groups ? ok({ groups }) : { ok: false };
    const verdict = verdicts[index][lens];
    return verdict ? ok({ verdict, evidence: "", urls: [], correction: "" }) : { ok: false };
  });
  const result = await new AsyncFunction("args", "runs", source)(
    { question: "q", angles: ["a", "b"], ...args }, { all });
  return { ...result, keys };
}
const claim = (name) => ({ claim: name, quote: "", url: "https://" + name, sourceType: "primary", published: "unknown" });

let r = await run({
  claims: [[claim("a"), claim("b")], [claim("c"), claim("d"), claim("e")]],
  // Id 99 does not exist, and id 4 is left out.
  groups: [
    { claim: "A", ids: [0, 99], disputed: false },
    { claim: "B", ids: [1], disputed: true },
    { claim: "C", ids: [2], disputed: false },
    { claim: "D", ids: [3], disputed: false },
  ],
  verdicts: [
    ["supported"],
    ["supported", "refuted", "refuted"],
    [null, "supported", "supported"],
    ["refuted", "supported", "unconfirmed"],
    ["supported"],
  ],
});
assert.deepEqual(r.claims.map((c) => c.status), ["supported", "refuted", "supported", "unconfirmed", "supported"]);
assert.deepEqual(r.claims[0].sources.map((s) => s.url), ["https://a"]);
assert.equal(r.claims[4].claim, "e");
assert.equal(r.failures.length, 1);
assert(!r.keys.includes("verify-0-1"));

// A failed angle and a failed merge do not stop the run; the rest goes to `unchecked`.
r = await run({ claims: [[claim("a"), claim("b")]], verdicts: [["supported"]], args: { maxClaims: 1 } });
assert.equal(r.failures.length, 2);
assert.deepEqual(r.unchecked, [{ claim: "b", urls: ["https://b"] }]);

// Only failed checks: never supported.
r = await run({ claims: [[claim("a")]], verdicts: [[null, "supported", null]] });
assert.equal(r.claims[0].status, "unconfirmed");

await assert.rejects(run({ claims: [], verdicts: [] }), /No claims found/);
await assert.rejects(run({ claims: [], verdicts: [], args: { angles: [] } }), /args.angles/);
console.log("ok");
