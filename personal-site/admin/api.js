export function validateConfig(config) {
  if (!config.supabaseUrl || !config.publishableKey || !config.analyticsUrl) {
    return { ready: false };
  }
  const supabase = new URL(config.supabaseUrl),
    analytics = new URL(config.analyticsUrl);
  if (
    supabase.protocol !== "https:" || analytics.protocol !== "https:" ||
    supabase.username || analytics.username || supabase.search ||
    analytics.search
  ) throw new Error("invalid_config");
  if (config.environment === "production" &&
      (supabase.origin !== "https://nzksxspznpkquybprqms.supabase.co" ||
       analytics.href !== "https://nzksxspznpkquybprqms.supabase.co/functions/v1/analytics" ||
       config.requireMFA !== true)) throw new Error("invalid_production_config");
  if (config.publishableKey.startsWith("sb_secret_")) {
    throw new Error("secret_key_forbidden");
  }
  if (!config.publishableKey.startsWith("sb_publishable_")) {
    try {
      const token = config.publishableKey.split(".")[1].replace(/-/g, "+")
        .replace(/_/g, "/");
      if (JSON.parse(atob(token)).role !== "anon") throw new Error();
    } catch {
      throw new Error("publishable_key_required");
    }
  }
  return { ready: true };
}
export function totpQRImageURL(svg) {
  if (typeof svg !== "string" || svg.length > 1048576) {
    throw new Error("invalid_mfa_setup");
  }
  // Supabase's raw TOTP SVG can include an XML prolog and exceed 200 KB.
  const prefix = svg.trimStart().slice(0, 2048);
  const hasSVGRoot = /^<svg(?:\s|>)/.test(prefix) ||
    (/^<\?xml(?:\s|\?)/.test(prefix) && /<svg(?:\s|>)/.test(prefix));
  if (!hasSVGRoot) throw new Error("invalid_mfa_setup");
  return `data:image/svg+xml;charset=UTF-8,${encodeURIComponent(svg)}`;
}
export class AdminSession {
  #session = null;
  #refresh = null;
  #generation = 0;
  #pendingFactorID = null;
  constructor(config, fetcher = globalThis.fetch.bind(globalThis)) {
    validateConfig(config);
    this.config = config;
    this.fetcher = fetcher;
  }
  get user() {
    return this.#session?.user ?? null;
  }
  get expiresAt() {
    return this.#session?.expires_at ?? null;
  }
  get needsMFA() {
    return Boolean(
      this.#session?.user?.factors?.some((f) =>
        f.factor_type === "totp" && f.status === "verified"
      ) && !this.#session?.mfa,
    );
  }
  get needsEnrollment() {
    return Boolean(this.#session && this.config.requireMFA && !this.#session.mfa &&
      !this.user?.factors?.some(f => f.factor_type === "totp" && f.status === "verified"));
  }
  async #auth(path, body, token, method = "POST") {
    const response = await this.fetcher(
      `${this.config.supabaseUrl.replace(/\/$/, "")}/auth/v1/${path}`,
      {
        method,
        credentials: "omit",
        headers: {
          apikey: this.config.publishableKey,
          "content-type": "application/json",
          ...(token ? { authorization: `Bearer ${token}` } : {}),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: AbortSignal.timeout(15000),
      },
    );
    if (!response.ok) throw new Error("authentication_failed");
    return response.status === 204 ? null : response.json();
  }
  #save(data) {
    if (!data?.access_token || !data?.refresh_token) {
      throw new Error("authentication_failed");
    }
    this.#session = {
      ...data,
      mfa: this.#session?.mfa ?? false,
      user: data.user ?? this.#session?.user,
      expires_at: data.expires_at ??
        Math.floor(Date.now() / 1000) + data.expires_in,
    };
  }
  async signIn(email, password) {
    const generation = ++this.#generation;
    this.#session = null;
    this.#refresh = null;
    this.#pendingFactorID = null;
    const data = await this.#auth("token?grant_type=password", {
      email,
      password,
    });
    if (generation !== this.#generation) throw new Error("session_expired");
    this.#save(data);
  }
  async enrollMFA() {
    if (!this.needsEnrollment) throw new Error("invalid_mfa_setup");
    const generation = this.#generation;
    const token = await this.#accessToken();
    if (generation !== this.#generation) throw new Error("session_expired");
    for (const factor of this.user?.factors ?? []) {
      if (factor.factor_type === "totp" && factor.status === "unverified" &&
          factor.friendly_name === "LucidRead production admin") {
        await this.#auth(`factors/${encodeURIComponent(factor.id)}`, undefined, token, "DELETE");
        if (generation !== this.#generation) throw new Error("session_expired");
      }
    }
    const data = await this.#auth("factors", {factor_type: "totp", friendly_name: "LucidRead production admin", issuer: "LucidRead"}, token);
    if (generation !== this.#generation) {
      if (typeof data?.id === "string") {
        try { await this.#auth(`factors/${encodeURIComponent(data.id)}`, undefined, token, "DELETE"); } catch {}
      }
      throw new Error("session_expired");
    }
    if (data?.type !== "totp" || typeof data.id !== "string") throw new Error("invalid_mfa_setup");
    this.#pendingFactorID = data.id;
    return {qrImageURL: totpQRImageURL(data.totp?.qr_code)};
  }
  async verifyMFA(code) {
    const generation = this.#generation;
    const factorID = this.#pendingFactorID ?? this.user?.factors?.find((f) =>
      f.factor_type === "totp" && f.status === "verified"
    )?.id;
    if (!factorID || !/^\d{6}$/.test(code)) throw new Error("invalid_mfa");
    const token = await this.#accessToken();
    if (generation !== this.#generation) throw new Error("session_expired");
    const challenge = await this.#auth(
      `factors/${encodeURIComponent(factorID)}/challenge`,
      {},
      token,
    );
    if (generation !== this.#generation) throw new Error("session_expired");
    const result = await this.#auth(
      `factors/${encodeURIComponent(factorID)}/verify`,
      { challenge_id: challenge.id, code },
      token,
    );
    if (generation !== this.#generation) throw new Error("session_expired");
    this.#save(result);
    this.#session.mfa = true;
    this.#pendingFactorID = null;
  }
  async #accessToken() {
    if (!this.#session) throw new Error("session_expired");
    if (this.#session.expires_at * 1000 < Date.now() + 30000) {
      const generation = this.#generation;
      if (!this.#refresh) {
        this.#refresh = this.#auth("token?grant_type=refresh_token", {
          refresh_token: this.#session.refresh_token,
        })
          .then((data) => {
            if (generation !== this.#generation) {
              throw new Error("session_expired");
            }
            this.#save(data);
          })
          .catch(() => {
            if (generation === this.#generation) this.#session = null;
            throw new Error("session_expired");
          })
          .finally(() => {
            if (generation === this.#generation) this.#refresh = null;
          });
      }
      await this.#refresh;
    }
    if (!this.#session) throw new Error("session_expired");
    return this.#session.access_token;
  }
  async #query(path, filters) {
    if (this.config.requireMFA && this.#session && !this.#session.mfa) throw new Error("mfa_required");
    const generation = this.#generation;
    const token = await this.#accessToken();
    if (generation !== this.#generation) throw new Error("session_expired");
    const params = new URLSearchParams({ from: filters.from, to: filters.to });
    if (filters.appVersion) params.set("app_version", filters.appVersion);
    if (filters.osVersion) params.set("os_version", filters.osVersion);
    if (path === "download-statistics") {
      for (const key of ["search", "edition", "sort", "page", "page_size"]) {
        if (filters[key]) params.set(key, String(filters[key]));
      }
      params.delete("app_version");
      params.delete("os_version");
    }
    const endpoint = path === "download-statistics"
      ? `${this.config.supabaseUrl.replace(/\/$/, "")}/functions/v1/bookstore/admin/${path}`
      : `${this.config.analyticsUrl.replace(/\/$/, "")}/admin/${path}`;
    const response = await this.fetcher(
      `${endpoint}?${params}`,
      {
        credentials: "omit",
        headers: { authorization: `Bearer ${token}` },
        signal: AbortSignal.timeout(20000),
      },
    );
    if (generation !== this.#generation) throw new Error("session_expired");
    if (!response.ok) {
      let code = "service_unavailable";
      try {
        code = (await response.json()).error?.code ?? code;
      } catch {}
      if (generation !== this.#generation) throw new Error("session_expired");
      if (response.status === 401) {
        this.#session = null;
        throw new Error("session_expired");
      }
      throw new Error(code);
    }
    const data = await response.json();
    if (generation !== this.#generation) throw new Error("session_expired");
    return data;
  }
  summary(filters) {
    return this.#query("summary", filters);
  }
  history(filters) {
    return this.#query("history", { from: filters.from, to: filters.to });
  }
  downloadStatistics(filters) {
    return this.#query("download-statistics", filters);
  }
  async signOut() {
    this.#generation++;
    const token = this.#session?.access_token;
    const pendingFactor = this.#pendingFactorID;
    this.#session = null;
    this.#refresh = null;
    this.#pendingFactorID = null;
    if (token) {
      if (pendingFactor) {
        try { await this.#auth(`factors/${encodeURIComponent(pendingFactor)}`, undefined, token, "DELETE"); } catch {}
      }
      try {
        await this.#auth("logout?scope=local", {}, token);
      } catch {}
    }
  }
}
