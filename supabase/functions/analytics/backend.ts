import type { Backend } from "./handler.ts";
import type { Event, Query, Receipt } from "./schema.ts";

export class RESTBackend implements Backend {
  constructor(
    private url: string,
    private key: string,
    private fetcher: typeof fetch = globalThis.fetch.bind(globalThis),
  ) {}
  private async rpc<T>(name: string, args: unknown): Promise<T> {
    const response = await this.fetcher(`${this.url}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: {
        apikey: this.key,
        authorization: `Bearer ${this.key}`,
        "content-type": "application/json",
      },
      body: JSON.stringify(args),
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error("database_unavailable");
    return response.status === 204 ? undefined as T : await response.json();
  }
  ingest(
    id: string,
    hash: string,
    rateKey: string,
    events: Event[],
    rejected: number,
  ) {
    return this.rpc<{ results?: Receipt[]; error?: string }>(
      "analytics_ingest",
      {
        p_id: id,
        p_hash: hash,
        p_rate_key: rateKey,
        p_events: events,
        p_rejected: rejected,
      },
    );
  }
  async verifyUser(token: string) {
    const response = await this.fetcher(`${this.url}/auth/v1/user`, {
      headers: { apikey: this.key, authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return null;
    const user = await response.json();
    if (typeof user.id !== "string") return null;
    let aal = "aal1";
    try {
      const part = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
      const claims = JSON.parse(atob(part));
      if (claims.aal === "aal2") aal = "aal2";
    } catch {
      /* Claims are used only after Auth has verified this exact bearer token. */
    }
    return { id: user.id, aal };
  }
  summary(query: Query) {
    return this.rpc("analytics_summary", {
      p_from: query.from,
      p_to: query.to,
      p_app_version: query.appVersion,
      p_os_version: query.osVersion,
    });
  }
  history(query: Query) {
    return this.rpc("analytics_history", {
      p_from: query.from,
      p_to: query.to,
    });
  }
  async audit(id: string, action: string) {
    await this.rpc("analytics_audit", { p_admin_id: id, p_action: action });
  }
  maintenance() {
    return this.rpc("analytics_maintenance", {});
  }
}
