import assert from "node:assert/strict";
import fs from "node:fs";

const html = fs.readFileSync(new URL("./privacy.html", import.meta.url), "utf8");
const i18n = fs.readFileSync(new URL("./js/i18n.js", import.meta.url), "utf8");

const requiredPhrases = [
  'developed by WildGrassX Studio ("we", "us", or "our")',
  "LucidRead is an accessibility-first reading tool requiring no user login.",
  "We highly value your privacy:",
  "No registration, no user accounts.",
  "separate random identifier that can link events from the same installation",
  "Statistics never include book content, spoken text, titles, authors, file names or paths.",
  "processed exclusively by Apple through StoreKit",
  "Only after you allow it",
  "Raw events are retained for up to 60 days.",
  "Administrative access logs are retained for 90 days.",
  "Supabase hosts our transfer and statistics services; Vercel hosts this website.",
  "Declining does not limit reading, listening or purchases.",
  "We reserve the right to revise this Privacy Policy.",
  "For inquiries regarding this policy or accessibility features of LucidRead",
  "support@wildgrassx.com",
  "Download rights are separate from optional usage statistics",
  "Delivery tickets are retained for up to 30 days",
  "Signed purchase proofs are verified in transit",
];

for (const phrase of requiredPhrases) {
  assert.ok(html.includes(phrase), `privacy.html should include: ${phrase}`);
  assert.ok(i18n.includes(phrase), `i18n.js should include: ${phrase}`);
}

assert.match(html, /<ul class="policy-list">[\s\S]+?No registration, no user accounts\.[\s\S]+?StoreKit[\s\S]+?<\/ul>/);
assert.match(html, /<a href="mailto:support@wildgrassx\.com">support@wildgrassx\.com<\/a>/);
