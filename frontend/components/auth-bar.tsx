"use client";

import { FormEvent, useCallback, useEffect, useState } from "react";
import type { AuthUser } from "@/lib/auth";

interface VersionInfo {
  version: string;
  revision: string;
}

function getInitials(email: string): string {
  const local = email.split("@")[0] || email;
  const parts = local.split(/[._-]+/).filter(Boolean);
  if (parts.length >= 2) {
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
  return local.slice(0, 2).toUpperCase();
}

export function AuthBar() {
  const [user, setUser] = useState<AuthUser | null>(null);
  const [versionInfo, setVersionInfo] = useState<VersionInfo | null>(null);
  const [sessionExpired, setSessionExpired] = useState(false);
  const [showLocalForm, setShowLocalForm] = useState(false);
  const [emailInput, setEmailInput] = useState("");
  const [formError, setFormError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  const loadAuthState = useCallback(async () => {
    try {
      const resp = await fetch("/api/auth/me", { cache: "no-store" });
      const contentType = resp.headers.get("content-type") ?? "";
      if (
        resp.status === 401 ||
        resp.status === 403 ||
        contentType.includes("text/html")
      ) {
        setSessionExpired(true);
        setUser({
          authenticated: false,
          email: null,
          userId: null,
          mode: "iap",
          signOutUrl: "/?gcp-iap-mode=CLEAR_LOGIN_COOKIE",
        });
        return;
      }
      if (!resp.ok) {
        return;
      }
      const data = (await resp.json()) as AuthUser;
      setSessionExpired(false);
      setUser(data);
    } catch {
      // Leave prior state intact on transient network failure.
    }
  }, []);

  useEffect(() => {
    void loadAuthState();
    void (async () => {
      try {
        const resp = await fetch("/api/version", { cache: "no-store" });
        if (resp.ok && (resp.headers.get("content-type") ?? "").includes("application/json")) {
          setVersionInfo((await resp.json()) as VersionInfo);
        }
      } catch {
        // Optional version badge lookup.
      }
    })();
  }, [loadAuthState]);

  const handleSignInClick = () => {
    if (user?.mode !== "local" || sessionExpired) {
      window.location.assign("/");
      return;
    }
    setFormError(null);
    setShowLocalForm((prev) => !prev);
  };

  const handleSignOutClick = async () => {
    if (user?.signOutUrl) {
      window.location.assign(user.signOutUrl);
      return;
    }
    setSubmitting(true);
    try {
      const resp = await fetch("/api/auth/session", {
        method: "DELETE",
        cache: "no-store",
      });
      if (resp.ok) {
        const data = (await resp.json()) as AuthUser;
        setUser(data);
        setShowLocalForm(false);
      }
    } finally {
      setSubmitting(false);
    }
  };

  const handleLocalSignIn = async (event: FormEvent) => {
    event.preventDefault();
    setFormError(null);
    setSubmitting(true);
    try {
      const resp = await fetch("/api/auth/session", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: emailInput }),
      });
      const data = (await resp.json()) as AuthUser & { error?: string };
      if (!resp.ok) {
        setFormError(data.error || "Sign-in failed.");
        return;
      }
      setUser(data);
      setEmailInput("");
      setShowLocalForm(false);
      setSessionExpired(false);
    } catch {
      setFormError("Network error while signing in.");
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="auth-container">
      <div className="auth-bar" data-testid="auth-bar">
        {versionInfo && (
          <span
            className="version-badge"
            data-testid="app-version"
            title={`Revision: ${versionInfo.revision}`}
          >
            v{versionInfo.version}
          </span>
        )}
        <div className="auth-controls">
          {user?.authenticated && user.email ? (
            <>
              <span className="auth-user-pill" title={user.email}>
                <span className="auth-avatar" aria-hidden="true">
                  {getInitials(user.email)}
                </span>
                <span className="auth-email" data-testid="auth-user-email">
                  {user.email}
                </span>
              </span>
              <button
                type="button"
                className="btn btn-sm"
                data-testid="sign-out-button"
                disabled={submitting}
                onClick={() => void handleSignOutClick()}
              >
                Sign out
              </button>
            </>
          ) : (
            <button
              type="button"
              className="btn btn-sm btn-accent"
              data-testid="sign-in-button"
              disabled={submitting}
              onClick={handleSignInClick}
            >
              Sign in
            </button>
          )}
        </div>
      </div>

      {sessionExpired && (
        <div
          className="session-expired-banner"
          role="alert"
          data-testid="session-expired-banner"
        >
          <span>Session expired. Sign in again to continue.</span>
          <button
            type="button"
            className="btn btn-sm btn-accent"
            onClick={() => window.location.assign("/")}
          >
            Sign in
          </button>
        </div>
      )}

      {showLocalForm && user?.mode === "local" && !user.authenticated && (
        <form
          className="local-signin-form"
          data-testid="local-signin-form"
          onSubmit={(e) => void handleLocalSignIn(e)}
        >
          <input
            type="email"
            required
            className="local-signin-input"
            data-testid="local-signin-email"
            placeholder="you@example.com"
            aria-label="Email address"
            value={emailInput}
            onChange={(e) => setEmailInput(e.target.value)}
            disabled={submitting}
          />
          <button
            type="submit"
            className="btn btn-sm btn-accent"
            data-testid="local-signin-submit"
            disabled={submitting}
          >
            Continue
          </button>
          {formError && (
            <span className="local-signin-error" role="alert">
              {formError}
            </span>
          )}
        </form>
      )}
    </div>
  );
}
