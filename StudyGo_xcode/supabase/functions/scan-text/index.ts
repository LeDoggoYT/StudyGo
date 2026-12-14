import { scanText } from "./handler.ts";

function projectPublishableKey(): string | undefined {
  const keys = Deno.env.get("SUPABASE_PUBLISHABLE_KEYS");
  if (keys) {
    const key = JSON.parse(keys).default;
    if (typeof key === "string" && key) return key;
  }
  return Deno.env.get("SUPABASE_ANON_KEY");
}

Deno.serve((request) => scanText(request, {
  projectURL: Deno.env.get("SUPABASE_URL"),
  publishableKey: projectPublishableKey(),
  ocrSpaceKey: Deno.env.get("OCR_SPACE_API_KEY"),
}));
