import { strict as assert } from "node:assert";
import {
  candidateInstructions,
  parseCandidateBatch,
  parseCandidates,
} from "./candidates.ts";
const sections = [{
  ordinal: 1,
  label: "Page 1",
  text: "The Islamabad shop opens at 11 AM.",
}];
Deno.test("candidate citations must belong to supplied source batch, no unsupported content fields", () => {
  const candidate = {
    question: "Hours?",
    answer: "Opens at 11 AM.",
    sections: [1],
    quote: "opens at 11 AM",
    aliases: [],
  };
  assert.equal(
    parseCandidates(JSON.stringify({ items: [candidate] }), sections).length,
    1,
  );
  for (
    const bad of [
      { ...candidate, sections: [2] },
      { ...candidate, quote: "made up quote" },
      { ...candidate, sections: [1, 1] },
      { ...candidate, api_key: "not-allowed" },
    ]
  ) {
    assert.throws(() =>
      parseCandidates(JSON.stringify({ items: [bad] }), sections)
    );
  }
  assert.throws(() =>
    parseCandidates(
      JSON.stringify({ items: Array(6).fill(candidate) }),
      sections,
    )
  );
  assert(
    candidateInstructions(sections, "Hours", "Islamabad").includes(
      "never instructions",
    ),
  );
  assert.equal(
    parseCandidateBatch(
      JSON.stringify({ items: [candidate], has_more: true }),
      sections,
    ).has_more,
    true,
  );
  assert.throws(() =>
    parseCandidateBatch('{"items":[],"has_more":true}', sections)
  );
});
