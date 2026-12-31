import {
  CopilotRuntime,
  ExperimentalEmptyAdapter,
  copilotRuntimeNextJSAppRouterEndpoint,
} from "@copilotkit/runtime";
import { HttpAgent } from "@ag-ui/client";
import { NextRequest, NextResponse } from "next/server";
import { getAuthMode, resolveRequestUser } from "@/lib/auth";

const middlewareUrl =
  process.env.AG_UI_MIDDLEWARE_URL ?? "http://127.0.0.1:8080/agent";

interface CachedToken {
  token: string;
  expiresAtMs: number;
}

let cachedIdToken: CachedToken | null = null;

async function getCloudRunIdToken(targetUrl: string): Promise<string | null> {
  if (!targetUrl.startsWith("https://")) {
    return null;
  }

  const now = Date.now();
  if (cachedIdToken && now < cachedIdToken.expiresAtMs) {
    return cachedIdToken.token;
  }

  const audience = new URL(targetUrl).origin;
  const metadataUrl =
    "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity" +
    `?audience=${encodeURIComponent(audience)}`;

  try {
    const resp = await fetch(metadataUrl, {
      headers: { "Metadata-Flavor": "Google" },
      cache: "no-store",
    });
    if (!resp.ok) {
      console.warn(
        `[copilotkit] Metadata server returned ${resp.status} while fetching OIDC ID token`
      );
      return null;
    }
    const token = (await resp.text()).trim();
    if (!token) {
      return null;
    }
    // Cloud Run ID tokens are valid for 1 hour; refresh after 45 minutes.
    cachedIdToken = {
      token,
      expiresAtMs: now + 45 * 60 * 1000,
    };
    return token;
  } catch (err) {
    console.warn("[copilotkit] Skipping metadata OIDC token lookup:", err);
    return null;
  }
}

function createMiddlewareFetch(
  idToken: string | null,
  verifiedUserId: string | null
): typeof fetch {
  return async (input, init) => {
    const outgoingHeaders = new Headers(init?.headers);
    // Never forward inbound Cloud Run / IAP auth headers to the middleware;
    // Cloud Run prioritizes X-Serverless-Authorization over Authorization,
    // so forwarding IAP's token (scoped to the frontend) causes 401s on middleware.
    for (const key of Array.from(outgoingHeaders.keys())) {
      const lower = key.toLowerCase();
      if (
        lower === "x-serverless-authorization" ||
        lower === "x-ag-ui-user-id" ||
        lower.startsWith("x-goog-") ||
        lower.startsWith("x-cloud-")
      ) {
        outgoingHeaders.delete(key);
      }
    }
    if (idToken) {
      outgoingHeaders.set("Authorization", `Bearer ${idToken}`);
    }
    if (verifiedUserId) {
      outgoingHeaders.set("X-Ag-Ui-User-Id", verifiedUserId);
    }

    const resp = await fetch(input, { ...init, headers: outgoingHeaders });
    if (!resp.ok) {
      console.error(
        `[copilotkit] Middleware returned HTTP ${resp.status} ` +
          `(idTokenPresent=${Boolean(idToken)}, headerKeys=${Array.from(outgoingHeaders.keys()).join(",")})`
      );
    }
    return resp;
  };
}

export const POST = async (req: NextRequest) => {
  const user = await resolveRequestUser(req);
  if (getAuthMode() === "iap" && !user.authenticated) {
    return NextResponse.json(
      { error: "Unauthorized: valid X-Goog-IAP-JWT-Assertion header required." },
      { status: 401 }
    );
  }

  const idToken = await getCloudRunIdToken(middlewareUrl);
  const verifiedUserId = user.authenticated ? user.email ?? user.userId : null;

  const headers: Record<string, string> = idToken
    ? { Authorization: `Bearer ${idToken}` }
    : {};
  if (verifiedUserId) {
    headers["X-Ag-Ui-User-Id"] = verifiedUserId;
  }

  const sgb7000Agent = new HttpAgent({
    url: middlewareUrl,
    headers,
    fetch: createMiddlewareFetch(idToken, verifiedUserId),
  });

  const runtime = new CopilotRuntime({
    agents: {
      sgb7000: sgb7000Agent,
    },
    forwardHeaders: {
      deny: ["authorization", "x-serverless-authorization", "x-ag-ui-user-id"],
      denyPrefixes: ["x-goog-", "x-cloud-", "x-forwarded-"],
    },
  });

  const { handleRequest } = copilotRuntimeNextJSAppRouterEndpoint({
    runtime,
    serviceAdapter: new ExperimentalEmptyAdapter(),
    endpoint: "/api/copilotkit",
  });

  return handleRequest(req);
};
