// Read only the versioned pilot JSON, never the agent's credentials.
// Run with an Owner/Admin access token in STAGING_USER_JWT. Dry run by default.
const questions: Record<string, string[]> = {
  hours: [
    "What are your shop timings?",
    "Friday prayer break",
    "Are you open on Sunday?",
    "shop timing",
    "opening hours",
    "dukan kab khulti hai",
    "دکان کے اوقات",
  ],
  doctor: [
    "What are the doctor timings?",
    "Do I need an appointment?",
    "eye exam",
    "doctor kab hain",
    "ڈاکٹر کے اوقات",
  ],
  preparation: [
    "When will my glasses be ready?",
    "glasses ready in how many days",
  ],
  glasses: ["What kinds of glasses do you sell?", "sunglasses", "eyeglasses"],
  "spectacle-lenses": [
    "Which spectacle lenses do you use?",
    "lenses for glasses",
  ],
  prices: [
    "What are the starting prices of frames and lenses?",
    "starting price",
    "frame cost",
  ],
  "product-enquiry": [
    "Can you identify this product from a photo?",
    "website product inquiry",
  ],
  "colored-contacts": [
    "Which color contact lens brands do you have?",
    "coloured contacts",
  ],
  "transparent-contacts": [
    "Which transparent contact lenses do you have?",
    "clear contacts",
  ],
  "powered-colored-contacts": [
    "Do you have powered colored contact lenses?",
    "color powered lenses",
  ],
  branches: [
    "Where are your branches?",
    "Where are your shops in Lahore?",
    "Lahore location addresses",
    "Any branch outside Lahore?",
    "Where is your Islamabad branch?",
    "Islamabad",
    "DHA Phase 3",
    "DHA Phase 6",
    "Gulberg",
    "Packages Mall",
    "Liberty",
    "Kasoori Road",
    "Islamabad branch kahan hai",
    "اسلام آباد برانچ",
  ],
  support: ["How do I contact you?", "email", "WhatsApp number"],
};
const org = "e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4";
const api =
  "https://acifbsuxmpdtlhbsvhlj.supabase.co/rest/v1/rpc/change_knowledge_entry";
const seed = JSON.parse(await Deno.readTextFile(Deno.args[0]));
if (
  seed.name !== "shop_optica_staging" ||
  seed.version !== "2026-12-17-draft-3" || seed.nodes.length !== 12 ||
  new Set(seed.nodes.map((n: { id: string }) => n.id)).size !== 12
) throw Error("Verify pilot file");

const jobs = seed.nodes.map(
  (
    node: {
      id: string;
      topic: string;
      answer: string;
      question_ids: string[];
      review_status: string;
      facts: Record<string, string>;
      source_urls: string[];
    },
  ) => {
    if (!node.id.startsWith("optica.")) throw Error("Unexpected source");
    const [question, ...aliases] = questions[node.id.substring(7)];
    const facts = Object.entries(node.facts).map(([key, value]) =>
      key + ": " + value
    ).join("\n");
    const answer = [node.answer, facts].filter(Boolean).join("\n");
    if (answer.length > 4000) throw Error("Review " + node.id);
    return {
      p_organization_id: org,
      p_action: "save",
      p_version: 0,
      p_source_key: node.id,
      p_content: {
        question,
        aliases,
        answer,
        category: node.topic,
        tags: node.question_ids,
        source: [
          seed.version,
          node.review_status,
          ...node.source_urls,
          seed.source_document_url,
        ].join(" · "),
      },
    };
  },
);
if (Deno.args[1] === "--plan-json") {
  console.log(JSON.stringify(jobs));
} else if (Deno.args[1] === "--apply") {
  const token = Deno.env.get("STAGING_USER_JWT");
  const key = Deno.env.get("STAGING_ANON_KEY");
  if (!token || !key) throw Error("Missing staging user session");
  for (const body of jobs) {
    const result = await fetch(api, {
      method: "POST",
      redirect: "error",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer " + token,
        apikey: key,
      },
      body: JSON.stringify(body),
    });
    if (!result.ok) {
      throw Error(
        "Draft import failed: " + body.p_source_key + " (" + result.status +
          ")",
      );
    }
    await result.text();
  }
  console.log("Draft import finished; existing entries kept.");
} else {console.log(
    "Dry run:",
    jobs.length,
    "drafts;",
    jobs.flatMap((j: { p_content: { tags: string[] } }) => j.p_content.tags)
      .length,
    "FAQ references",
  );}
