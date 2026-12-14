type ScanConfig = {
  projectURL?: string;
  publishableKey?: string;
  ocrSpaceKey?: string;
};

const maxJPEGBytes = 980_000;
const providerURL = "https://api.ocr.space/parse/image";
const noCache = { "Cache-Control": "no-store" };

function failure(status: number, code: string): Response {
  return Response.json({ code }, { status, headers: noCache });
}

export async function scanText(
  request: Request,
  config: ScanConfig,
  fetchResponse: typeof fetch = fetch,
): Promise<Response> {
  if (request.method !== "GET" && request.method !== "POST") {
    return new Response(null, { status: 405, headers: { ...noCache, Allow: "GET, POST" } });
  }
  const authorization = request.headers.get("Authorization");
  if (!authorization?.match(/^Bearer \S+$/i)) return failure(401, "sign_in_required");
  if (!config.projectURL || !config.publishableKey) return failure(503, "scan_unavailable");

  try {
    // A signed legacy anon key is not a learner session.
    const response = await fetchResponse(new URL("/auth/v1/user", config.projectURL), {
      headers: { Authorization: authorization, apikey: config.publishableKey },
      signal: AbortSignal.timeout(5_000),
      redirect: "error",
    });
    if (!response.ok) {
      return response.status >= 500 ? failure(503, "scan_unavailable") : failure(401, "sign_in_required");
    }
    const user = await response.json();
    if (typeof user?.id !== "string" || user.role !== "authenticated" || user.is_anonymous === true) {
      return failure(401, "sign_in_required");
    }
  } catch {
    return failure(503, "scan_unavailable");
  }

  const key = config.ocrSpaceKey?.trim();
  if (!key) return failure(503, "scan_unavailable");
  if (request.method === "GET") return new Response(null, { status: 204, headers: noCache });

  if (request.headers.get("Content-Type") !== "image/jpeg") return failure(415, "jpeg_required");
  if (Number(request.headers.get("Content-Length")) > maxJPEGBytes) return failure(413, "image_too_large");

  let jpeg: Uint8Array<ArrayBuffer> | null;
  try {
    jpeg = await readBoundedBody(request);
  } catch {
    return failure(400, "invalid_image");
  }
  if (!jpeg) return failure(413, "image_too_large");
  if (jpeg.length < 4 || jpeg[0] !== 0xff || jpeg[1] !== 0xd8 || jpeg[2] !== 0xff) {
    return failure(400, "invalid_image");
  }

  try {
    const form = new FormData();
    form.set("OCREngine", "3");
    form.set("file", new Blob([jpeg], { type: "image/jpeg" }), "scan.jpg");
    const response = await fetchResponse(providerURL, {
      method: "POST",
      headers: { apikey: key },
      body: form,
      signal: AbortSignal.timeout(25_000),
      redirect: "error",
    });
    if (response.status === 429) return failure(429, "quota_reached");
    if (!response.ok) return failure(502, "recognition_unavailable");
    const payload = await response.json();
    if (!Array.isArray(payload?.ParsedResults)) return failure(502, "recognition_unavailable");
    const text = payload.ParsedResults.map((page: { ParsedText?: string } | null) => page?.ParsedText)
      .filter((part: unknown): part is string => typeof part === "string")
      .join("\n").trim();
    if (!text) return failure(422, "no_text");
    return Response.json({ text }, { headers: noCache });
  } catch {
    return failure(502, "recognition_unavailable");
  }
}

async function readBoundedBody(request: Request): Promise<Uint8Array<ArrayBuffer> | null> {
  if (!request.body) return new Uint8Array();
  const reader = request.body.getReader();
  const bytes = new Uint8Array(maxJPEGBytes);
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) return bytes.subarray(0, length);
      if (value.byteLength > bytes.length - length) {
        void reader.cancel().catch(() => {});
        return null;
      }
      bytes.set(value, length);
      length += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
}
