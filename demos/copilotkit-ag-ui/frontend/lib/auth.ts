import { createPublicKey, verify, type JsonWebKey, type KeyObject } from "crypto";
import { NextRequest } from "next/server";

export const LOCAL_USER_COOKIE = "sgb7000_local_user";
export const IAP_SIGN_OUT_URL = "/?gcp-iap-mode=CLEAR_LOGIN_COOKIE";

const DEFAULT_IAP_JWKS_URL = "https://www.gstatic.com/iap/verify/public_key-jwk";
const IAP_ISSUER = "https://cloud.google.com/iap";
const JWKS_CACHE_TTL_MS = 60 * 60 * 1000; // 1 hour
const CLOCK_SKEW_SECONDS = 60;

export type AuthMode = "iap" | "local" | "unsafe-headers";

export interface AuthUser {
  authenticated: boolean;
  email: string | null;
  userId: string | null;
  mode: AuthMode;
  signOutUrl: string | null;
}

/**
 * Pluggable request authentication provider interface.
 * Additional providers (OIDC, Firebase Auth, Auth0, Cloudflare Access, etc.)
 * can implement this interface without changing API routes or UI components.
 */
export interface AuthProvider {
  readonly mode: AuthMode;
  resolve(req: NextRequest): Promise<AuthUser>;
}

export function isCloudRunRuntime(): boolean {
  return Boolean(process.env.K_SERVICE);
}

export function getAuthMode(): AuthMode {
  const configured = process.env.AUTH_MODE?.trim().toLowerCase();
  if (
    configured === "iap" ||
    configured === "local" ||
    configured === "unsafe-headers"
  ) {
    return configured;
  }
  return isCloudRunRuntime() ? "iap" : "local";
}

function stripIapPrefix(raw: string | null | undefined): string | null {
  if (!raw) {
    return null;
  }
  const trimmed = raw.trim();
  if (!trimmed) {
    return null;
  }
  const colonIdx = trimmed.indexOf(":");
  const value = colonIdx >= 0 ? trimmed.slice(colonIdx + 1).trim() : trimmed;
  return value || null;
}

interface JwksEntry extends JsonWebKey {
  kid?: string;
}

interface JwksCache {
  url: string;
  keys: Map<string, KeyObject>;
  expiresAtMs: number;
}

let jwksCache: JwksCache | null = null;

async function fetchIapPublicKeys(forceRefresh = false): Promise<Map<string, KeyObject>> {
  const jwksUrl = process.env.IAP_JWKS_URL?.trim() || DEFAULT_IAP_JWKS_URL;
  const now = Date.now();

  if (
    !forceRefresh &&
    jwksCache &&
    jwksCache.url === jwksUrl &&
    now < jwksCache.expiresAtMs
  ) {
    return jwksCache.keys;
  }

  const resp = await fetch(jwksUrl, { cache: "no-store" });
  if (!resp.ok) {
    throw new Error(`Failed to fetch IAP JWKS (${resp.status}) from ${jwksUrl}`);
  }
  const body = (await resp.json()) as { keys?: JwksEntry[] };
  const keys = new Map<string, KeyObject>();
  for (const jwk of body.keys ?? []) {
    if (!jwk.kid) {
      continue;
    }
    try {
      keys.set(jwk.kid, createPublicKey({ key: jwk, format: "jwk" }));
    } catch {
      // Ignore malformed JWK entries.
    }
  }

  jwksCache = {
    url: jwksUrl,
    keys,
    expiresAtMs: now + JWKS_CACHE_TTL_MS,
  };
  return keys;
}

function base64UrlToBuffer(segment: string): Buffer {
  const normalized = segment.replace(/-/g, "+").replace(/_/g, "/");
  const padLen = (4 - (normalized.length % 4)) % 4;
  return Buffer.from(normalized + "=".repeat(padLen), "base64");
}

interface VerifiedIapClaims {
  email: string | null;
  sub: string | null;
}

async function verifyIapJwt(
  token: string,
  expectedAudience: string
): Promise<VerifiedIapClaims | null> {
  const parts = token.split(".");
  if (parts.length !== 3) {
    return null;
  }
  const [encodedHeader, encodedPayload, encodedSignature] = parts;

  let header: { alg?: unknown; kid?: unknown };
  let payload: {
    iss?: unknown;
    aud?: unknown;
    exp?: unknown;
    iat?: unknown;
    email?: unknown;
    sub?: unknown;
  };
  try {
    header = JSON.parse(base64UrlToBuffer(encodedHeader).toString("utf8"));
    payload = JSON.parse(base64UrlToBuffer(encodedPayload).toString("utf8"));
  } catch {
    return null;
  }

  if (header.alg !== "ES256" || typeof header.kid !== "string" || !header.kid) {
    return null;
  }

  let keys: Map<string, KeyObject>;
  try {
    keys = await fetchIapPublicKeys(false);
    if (!keys.has(header.kid)) {
      keys = await fetchIapPublicKeys(true);
    }
  } catch (err) {
    console.warn("[auth] Failed to load IAP JWKS:", err);
    return null;
  }

  const publicKey = keys.get(header.kid);
  if (!publicKey) {
    return null;
  }

  const signingInput = Buffer.from(`${encodedHeader}.${encodedPayload}`, "ascii");
  const signature = base64UrlToBuffer(encodedSignature);

  const signatureValid = verify(
    "sha256",
    signingInput,
    { key: publicKey, dsaEncoding: "ieee-p1363" },
    signature
  );
  if (!signatureValid) {
    return null;
  }

  const nowSec = Math.floor(Date.now() / 1000);
  if (payload.iss !== IAP_ISSUER) {
    return null;
  }
  if (payload.aud !== expectedAudience) {
    return null;
  }
  if (typeof payload.exp !== "number" || nowSec >= payload.exp + CLOCK_SKEW_SECONDS) {
    return null;
  }
  if (typeof payload.iat !== "number" || payload.iat - CLOCK_SKEW_SECONDS > nowSec) {
    return null;
  }

  const email =
    typeof payload.email === "string" && payload.email.trim()
      ? payload.email.trim()
      : null;
  const sub =
    typeof payload.sub === "string" ? stripIapPrefix(payload.sub) : null;

  if (!email && !sub) {
    return null;
  }
  return { email, sub };
}

const iapProvider: AuthProvider = {
  mode: "iap",
  async resolve(req: NextRequest): Promise<AuthUser> {
    const expectedAudience = process.env.IAP_AUDIENCE?.trim();
    if (!expectedAudience) {
      console.warn(
        "[auth] AUTH_MODE=iap requires IAP_AUDIENCE to verify X-Goog-IAP-JWT-Assertion; failing closed."
      );
      return {
        authenticated: false,
        email: null,
        userId: null,
        mode: "iap",
        signOutUrl: IAP_SIGN_OUT_URL,
      };
    }

    const assertion = req.headers.get("x-goog-iap-jwt-assertion")?.trim();
    if (!assertion) {
      return {
        authenticated: false,
        email: null,
        userId: null,
        mode: "iap",
        signOutUrl: IAP_SIGN_OUT_URL,
      };
    }

    const claims = await verifyIapJwt(assertion, expectedAudience);
    if (!claims) {
      return {
        authenticated: false,
        email: null,
        userId: null,
        mode: "iap",
        signOutUrl: IAP_SIGN_OUT_URL,
      };
    }

    return {
      authenticated: true,
      email: claims.email,
      userId: claims.sub ?? claims.email,
      mode: "iap",
      signOutUrl: IAP_SIGN_OUT_URL,
    };
  },
};

const unsafeHeadersProvider: AuthProvider = {
  mode: "unsafe-headers",
  async resolve(req: NextRequest): Promise<AuthUser> {
    const iapEmail = stripIapPrefix(
      req.headers.get("x-goog-authenticated-user-email")
    );
    const iapUserId = stripIapPrefix(
      req.headers.get("x-goog-authenticated-user-id")
    );
    return {
      authenticated: Boolean(iapEmail || iapUserId),
      email: iapEmail,
      userId: iapUserId ?? iapEmail,
      mode: "unsafe-headers",
      signOutUrl: IAP_SIGN_OUT_URL,
    };
  },
};

const localProvider: AuthProvider = {
  mode: "local",
  async resolve(req: NextRequest): Promise<AuthUser> {
    // Explicitly ignore inbound X-Goog-* headers in local mode to prevent spoofing.
    const localEmail = req.cookies.get(LOCAL_USER_COOKIE)?.value?.trim() || null;
    if (localEmail) {
      return {
        authenticated: true,
        email: localEmail,
        userId: localEmail,
        mode: "local",
        signOutUrl: null,
      };
    }

    return {
      authenticated: false,
      email: null,
      userId: null,
      mode: "local",
      signOutUrl: null,
    };
  },
};

const PROVIDERS: Record<AuthMode, AuthProvider> = {
  iap: iapProvider,
  local: localProvider,
  "unsafe-headers": unsafeHeadersProvider,
};

export function getAuthProvider(): AuthProvider {
  return PROVIDERS[getAuthMode()];
}

export async function resolveRequestUser(req: NextRequest): Promise<AuthUser> {
  return getAuthProvider().resolve(req);
}
