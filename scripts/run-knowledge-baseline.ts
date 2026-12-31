// Lookup only: no provider requests, message rows, activation or webhook calls.
import {
  behaviorSchema,
  knowledgeContext,
  knowledgeLookupPlan,
  responseLanguage,
} from "../supabase/functions/knowledge-ai/context.ts";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const staging = Deno.args.includes("--staging");
const scoped = true;
const project = "acifbsuxmpdtlhbsvhlj";
const org = staging
  ? "e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4"
  : "10000000-0000-4000-8000-000000000111";
const owner = staging
  ? "2416bd23-dd17-4d0a-abff-44b76a78d645"
  : "30000000-0000-4000-8000-000000000111";
const agent = staging
  ? "10310b93-0785-4b24-80a9-a60031f0e3bd"
  : "70000000-0000-4000-8000-000000000111";
type Case = {
  question: string;
  expected: string | null;
  prior?: string[];
  language?: string;
};
const cases: Case[] = JSON.parse(
  await Deno.readTextFile(
    join(root, "docs/knowledge/optica-baseline-cases.json"),
  ),
);
const facts = JSON.parse(
  await Deno.readTextFile(
    join(root, "docs/knowledge/optica-faq-baseline.json"),
  ),
);
const quote = (value: string) => "'" + value.replaceAll("'", "''") + "'";
const claims = `perform set_config('request.jwt.claims',${
  quote(JSON.stringify({ sub: owner, role: "authenticated" }))
},true);`;
const planned = cases.map((item) => ({
  ...item,
  queries: knowledgeLookupPlan(item.question, item.prior ?? []).queries,
}));
const lookup =
  `select coalesce(jsonb_agg(jsonb_build_object('case_index',c.i,'lookups',coalesce((
 select jsonb_object_agg(q.value,coalesce((
 select jsonb_agg(to_jsonb(h)||jsonb_build_object('source_key',coalesce(
   (select f->>'key' from jsonb_array_elements(${
    quote(JSON.stringify(facts))
  }::jsonb) f where f->>'question'=h.question limit 1),e.source_key)))
 from public.match_knowledge('${org}',q.value,false${
    scoped ? `, '${agent}'` : ""
  }) h
 join public.knowledge_entries e on e.id=h.entry_id and e.organization_id='${org}'
 ),'[]'::jsonb)) from jsonb_array_elements_text(c.value->'queries') q
 ),'{}'::jsonb)) order by c.i),'[]'::jsonb) as cases
 from jsonb_array_elements(${
    quote(JSON.stringify(planned))
  }::jsonb) with ordinality c(value,i);`;
let output: string;
if (staging) {
  const linked = JSON.parse(
    await Deno.readTextFile(join(root, "supabase/.temp/linked-project.json")),
  );
  if (linked.ref !== project) {
    throw Error("Not linked to the approved staging project");
  }
  // No writes, including fixture creation, are permitted in this path.
  const sql =
    `begin read only; do $identity$ begin ${claims} end $identity$; ${lookup} commit;`;
  const file = await Deno.makeTempFile({ suffix: ".sql" });
  try {
    await Deno.writeTextFile(file, sql);
    const result = await new Deno.Command("node", {
      args: [
        join(root, "node_modules/supabase/dist/supabase.js"),
        "db",
        "query",
        "--linked",
        "--file",
        file,
        "--workdir",
        root,
        "-o",
        "json",
      ],
      stdout: "piped",
      stderr: "piped",
    }).output();
    if (!result.success) {
      throw Error("Staging read-only baseline query failed (details omitted)");
    }
    const data = JSON.parse(new TextDecoder().decode(result.stdout));
    output = JSON.stringify(data.rows?.[0]?.cases);
  } finally {
    await Deno.remove(file);
  }
} else {
  const sql = `begin;
update public.integration_catalogue set default_enabled=true where id='ai';
insert into public.organizations(id,name,extra) values('${org}','Isolated FAQ baseline','{}');
insert into auth.users(id,email) values('${owner}','baseline111@example.test');
insert into public.agents(organization_id,user_id,name,ai,extra) values('${org}','${owner}','Owner',false,'{"role":"owner"}');
insert into public.agents(id,organization_id,name,ai,extra) values('${agent}','${org}','FAQ baseline',true,'{"mode":"inactive"}');
do $seed$ declare row jsonb; eid uuid; begin ${claims}
for row in select value from jsonb_array_elements(${
    quote(JSON.stringify(facts))
  }::jsonb) loop
 eid:=public.change_knowledge_entry('${org}','save',0,null,row-'key',null,row->>'key');
 perform public.change_knowledge_entry('${org}','publish',1,eid);
end loop; end $seed$;
${lookup}
rollback;`;
  const child = new Deno.Command("docker", {
    args: [
      "exec",
      "-i",
      "supabase_db_open-bsp-api",
      "psql",
      "-U",
      "postgres",
      "-d",
      "postgres",
      "-qAt",
      "-v",
      "ON_ERROR_STOP=1",
    ],
    stdin: "piped",
    stdout: "piped",
    stderr: "piped",
  }).spawn();
  const writer = child.stdin.getWriter();
  await writer.write(new TextEncoder().encode(sql));
  await writer.close();
  const result = await child.output();
  if (!result.success) throw Error(new TextDecoder().decode(result.stderr));
  output = new TextDecoder().decode(result.stdout).trim().split(/\r?\n/).at(
    -1,
  )!;
}
const retrieved = JSON.parse(output) as Array<
  {
    case_index: number;
    lookups: Record<
      string,
      Array<{
        entry_id: string;
        version: number;
        question: string;
        answer: string;
        branch: string;
        source: string;
        exact_match: boolean;
        score: number;
        source_key: string;
      }>
    >;
  }
>;
if (retrieved.length !== cases.length) {
  throw Error("Incomplete baseline results");
}
const behavior = behaviorSchema.parse({
  brand: "Optica",
  name: "FAQ",
  tone: "friendly",
  topics: "",
  greeting: "Hello",
  fallback: "Unknown",
  enabled: false,
  languages: ["English", "Urdu", "Roman Urdu"],
  default_language: "English",
});
const results = await Promise.all(cases.map(async (item, i) => {
  const queries: string[] = [];
  const client = {
    rpc: (name: string, args: Record<string, unknown>) => {
      if (
        name !== "match_knowledge" || args.p_organization_id !== org ||
        args.p_drafts !== false || args.p_agent_id !== agent
      ) {
        throw Error("Unexpected baseline RPC scope");
      }
      const query = String(args.p_question);
      const lookups = retrieved[i].lookups;
      if (!Object.hasOwn(lookups, query)) {
        throw Error("Unplanned baseline query");
      }
      queries.push(query);
      return { throwOnError: () => ({ data: lookups[query] }) };
    },
  } as unknown as Parameters<typeof knowledgeContext>[0];
  const evidence = await knowledgeContext(
    client,
    org,
    behavior,
    item.question,
    item.prior ?? [],
    false,
    agent,
  );
  const actual = (evidence.hits[0] as
    | typeof retrieved[number]["lookups"][string][number]
    | undefined)
    ?.source_key ?? null;
  const language = responseLanguage(item.question, behavior);
  return {
    ...item,
    actual,
    reason: evidence.reason,
    queries,
    policy_answer: evidence.policyAnswer ?? null,
    language_actual: language,
    pass: actual === item.expected &&
      (!item.language || item.language === language),
    evidence: evidence.hits.map((h) => ({
      id: h.entry_id,
      version: h.version,
    })),
  };
}));
const report = {
  environment: staging ? project : "local-transaction-rolled-back",
  scoped,
  pipeline: "knowledgeContext (real scoped DB candidates, no provider)",
  at: new Date().toISOString(),
  total: results.length,
  passed: results.filter((r) => r.pass).length,
  failed: results.filter((r) => !r.pass).length,
  paid_calls: 0,
  messages_sent: 0,
  results,
};
const target = join(
  Deno.env.get("LOCALAPPDATA") ?? await Deno.makeTempDir(),
  "Codex",
  "artifacts",
  "knowledge-reliability",
);
await Deno.mkdir(target, { recursive: true });
const file = join(
  target,
  `baseline-${staging ? "staging" : "local"}-${Date.now()}.json`,
);
await Deno.writeTextFile(file, JSON.stringify(report, null, 2));
console.log(JSON.stringify(
  {
    environment: report.environment,
    total: report.total,
    passed: report.passed,
    failed: report.failed,
    report: file,
    gaps: results.filter((r) => !r.pass).map((
      { question, expected, actual, language, language_actual },
    ) => ({ question, expected, actual, language, language_actual })),
  },
  null,
  2,
));
if (Deno.args.includes("--assert") && report.failed) Deno.exit(1);
