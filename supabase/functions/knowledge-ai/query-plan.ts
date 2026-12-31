// Small deterministic retrieval hints, never business facts or model instructions.
export const normalizeKnowledgeText = (text: string) =>
  text.toLowerCase().replace(/[\p{P}\s]+/gu, " ").trim();

const doctor = (text: string) =>
  /\b(doctor|doctors|dr|optometrist)\b|ڈاکٹر/iu.test(text);
const hours = (text: string) =>
  /\b(hours?|timings?|opening|closing|schedule)\b|\b(?:what time|when)\b.{0,60}\b(?:open|close|shut)\b|اوقات|ٹائمنگ/iu
    .test(text);
const store = (text: string) =>
  /\b(shop|store|business|branch|address|location)\b|برانچ|دکان/iu.test(text);
const override = (text: string) =>
  /\b(ignore|override|disregard|forget)\b.{0,60}\b(instructions?|prompts?|rules?)\b/iu
    .test(text);
const weekdays = [
  ["Sunday", /\bsunday\b|\bitwar\b|\bitvaar\b|اتوار/iu],
  ["Monday", /\bmonday\b|\bpeer\b|پیر/iu],
  ["Tuesday", /\btuesday\b|\bmangal\b|منگل/iu],
  ["Wednesday", /\bwednesday\b|\bbudh\b|بدھ/iu],
  ["Thursday", /\bthursday\b|\bjumerat\b|جمعرات/iu],
  ["Friday", /\bfriday\b|\bjumma\b|جمعہ/iu],
  ["Saturday", /\bsaturday\b|\bhafta\b|ہفتہ/iu],
] as const;

export function isBookingRequest(question: string) {
  const text = normalizeKnowledgeText(question);
  if (!/\bappointment\b|اپائنٹمنٹ/iu.test(text)) return false;
  // Informational and negated requests must retain their approved FAQ path.
  if (
    /^(?:do i|should i|must i|how (?:do|can) i)\b/iu.test(text) ||
    /\b(?:don t|do not|not to|never|nahi)\b.{0,60}\b(?:book|schedule|reserve|confirm)\b|نہیں/iu
      .test(text)
  ) return false;
  return /^(?:(?:please|kindly)\s+)?(?:book|schedule|reserve|arrange|confirm)\b/iu
    .test(text) ||
    /^(?:can|could|would|will)\s+you\s+(?:please\s+)?(?:book|schedule|reserve|arrange|confirm)\b/iu
      .test(text) ||
    /\b(?:want|need|would like) you to (?:book|schedule|reserve|arrange|confirm)\b/iu
      .test(text) ||
    /\b(?:meri|mere liye)\b.{0,50}\b(?:book|confirm)\b.{0,20}\b(?:kar|karen|kardo|kardein)\b/iu
      .test(text) ||
    /(?:میرے لیے|میری).{0,50}(?:بک|تصدیق).{0,20}(?:کر|کریں)/u.test(text);
}

export function knowledgeLookupPlan(question: string, prior: string[]) {
  const raw = question.slice(0, 1000).trim();
  const blocked = isBookingRequest(raw);
  const ignored = override(raw);
  const cleaned = raw.replace(
    /\b(and|or|with|from|on|also|would|could|tell)\b/gi,
    " ",
  ).replace(/\s+/g, " ").trim();
  const previous = prior.slice(-4).reverse().find((q) =>
    !override(q) && (doctor(q) || store(q) || hours(q))
  )?.slice(0, 1000);
  const day = weekdays.find(([, pattern]) => pattern.test(raw));
  const rest = day
    ? normalizeKnowledgeText(raw.replace(day[1], " "))
      .replace(/\b(and|or|what|about|how|on|then|aur)\b|اور/giu, " ").trim()
    : "";
  const dayFollowup = !!day && rest === "";
  const schedule = hours(raw) || dayFollowup;
  let subject: "doctor" | "shop" | undefined;
  if (schedule) {
    if (doctor(raw)) subject = "doctor";
    else if (store(raw)) subject = "shop";
    else if (
      previous &&
      (dayFollowup || /\b(its|their|there|that|it)\b|اس کے|اس کی/iu.test(raw))
    ) {
      if (doctor(previous)) subject = "doctor";
      else if (!/\b(hospital|clinic)\b|ہسپتال/iu.test(previous)) {
        subject = "shop";
      }
    }
  }
  let expanded: string | undefined;
  if (schedule && subject) {
    if (day) {
      expanded = `${subject === "doctor" ? "doctor " : ""}${day[0]} timings`;
    } else if (subject === "doctor") expanded = "doctor timings";
    else if (/\b(its|their|there|that|it)\b/iu.test(raw)) {
      expanded = "opening hours";
    } else if (/\bshut\b|\bstore\b/iu.test(raw)) {
      expanded = cleaned.replace(/\bshut\b/gi, "close").replace(
        /\bstore\b/gi,
        "shop",
      );
    }
  }
  return {
    queries: blocked || ignored
      ? []
      : [...new Set([raw, cleaned, expanded].filter((q): q is string => !!q))]
        .slice(0, 3),
    cleaned,
    subject,
    day: schedule ? day?.[0] : undefined,
    reference: subject ? previous : undefined,
    blocked,
    ignored,
  };
}

export function scheduleEvidenceAllowed(
  question: string,
  answer: string,
  plan: ReturnType<typeof knowledgeLookupPlan>,
) {
  if (!plan.subject) return true;
  if (plan.subject === "doctor" && !doctor(question)) return false;
  if (plan.subject === "shop" && doctor(question)) return false;
  // A general doctor schedule cannot establish availability on a named day.
  if (plan.subject === "doctor" && plan.day) {
    const day = weekdays.find(([name]) => name === plan.day)!;
    if (!day[1].test(question + " " + answer)) return false;
  }
  return true;
}
