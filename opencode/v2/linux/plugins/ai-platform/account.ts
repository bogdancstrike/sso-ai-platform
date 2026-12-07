/**
 * Shared helpers for the AI Platform TUI plugin (tui.tsx): settings, credentials, identity, Keycloak revoke,
 * browser, clipboard and gateway status. Plain TypeScript without JSX, so tests can import it directly.
 * opencode loads only server.ts and tui.tsx as plugin entries; this file is imported by tui.tsx.
 */
import { readFileSync } from "node:fs"
import path from "node:path"

export const INTEGRATION = "ai-platform"
export const METHOD = "keycloak"

// Settings: env var, then settings.json next to this file (written by the installer), then default.
let settings: Record<string, any> = {}
try {
  settings = JSON.parse(readFileSync(path.join(import.meta.dir, "settings.json"), "utf8"))
} catch {}
const trim = (s: unknown) => String(s).replace(/\/+$/, "")
export const ISSUER = trim(process.env.KEYCLOAK_ISSUER ?? settings.issuer ?? "http://localhost:8080/realms/ai-platform")
export const CLIENT_ID = String(process.env.KEYCLOAK_CLIENT_ID ?? settings.clientId ?? "opencode")
export const LITELLM = trim(process.env.AI_PLATFORM_LITELLM_URL ?? settings.litellmUrl ?? "http://localhost:4000")
export const REALM = ISSUER.split("/realms/")[1] ?? "ai-platform"
export const ADMIN_ROLE = String(process.env.KEYCLOAK_ADMIN_ROLE ?? "litellm-admin")
export const USER_ROLE = String(process.env.KEYCLOAK_USER_ROLE ?? "litellm-user")

export type OAuthValue = { type: string; access?: string; refresh?: string; expires?: number; metadata?: Record<string, any> }
export type Credential = { id: string; integrationID: string; label: string; active: boolean; value?: OAuthValue }

export type Identity = {
  username: string
  name?: string
  email?: string
  access: "Administrator" | "Developer" | "No access"
  workspace: string
}

export function decodeJwt(token?: string): Record<string, any> {
  try {
    const part = String(token).split(".")[1]
    return JSON.parse(Buffer.from(part.replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8"))
  } catch {
    return {}
  }
}

/** Who is signed in, from the stored access token (claims) and the credential label. */
export function identity(c: Credential): Identity {
  const claims = decodeJwt(c.value?.access)
  const roles = new Set<string>([...(claims.roles ?? []), ...(claims.realm_access?.roles ?? [])])
  return {
    username: claims.preferred_username ?? c.value?.metadata?.username ?? c.label ?? "unknown",
    name: claims.name || [claims.given_name, claims.family_name].filter(Boolean).join(" ") || undefined,
    email: claims.email,
    access: roles.has(ADMIN_ROLE) ? "Administrator" : roles.has(USER_ROLE) ? "Developer" : "No access",
    workspace: REALM,
  }
}

/** "Bogdan" from "Bogdan Popescu", else the username. */
export const firstName = (id: Identity) => id.name?.split(" ")[0] || id.username

/** Revokes the offline session at Keycloak. Returns false when Keycloak could not be reached. */
export async function revoke(refresh: string): Promise<boolean> {
  try {
    const res = await fetch(`${ISSUER}/protocol/openid-connect/revoke`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: CLIENT_ID, token: refresh, token_type_hint: "refresh_token" }),
      signal: AbortSignal.timeout(10_000),
    })
    return res.ok
  } catch {
    return false
  }
}

/** Opens the URL in the default browser. Returns false when no opener could be started. */
export function openBrowser(url: string): boolean {
  const cmd =
    process.platform === "darwin" ? ["open", url]
    : process.platform === "win32" ? ["rundll32", "url.dll,FileProtocolHandler", url] // `cmd start` would split the URL at "&"
    : ["xdg-open", url]
  try {
    Bun.spawn(cmd, { stdout: "ignore", stderr: "ignore" })
    return true
  } catch {
    return false // no browser (SSH session, container): the URL is shown in the dialog
  }
}

async function pipeTo(cmd: string[], text: string): Promise<boolean> {
  try {
    const p = Bun.spawn(cmd, { stdin: "pipe", stdout: "ignore", stderr: "ignore" })
    p.stdin.write(text)
    p.stdin.end()
    return (await p.exited) === 0
  } catch {
    return false
  }
}

/** Copies text with the OS clipboard tool, and also with OSC 52 (works over SSH in most terminals). */
export async function copyText(text: string, renderer?: { copyToClipboardOSC52?: (t: string) => unknown }): Promise<boolean> {
  try {
    renderer?.copyToClipboardOSC52?.(text)
  } catch {}
  const tools =
    process.platform === "darwin" ? [["pbcopy"]]
    : process.platform === "win32" ? [["clip"]]
    : [["wl-copy"], ["xclip", "-selection", "clipboard"], ["xsel", "--clipboard", "--input"]]
  for (const t of tools) if (await pipeTo(t, text)) return true
  return !!renderer?.copyToClipboardOSC52
}

/** LiteLLM liveness (no authentication needed). */
export async function gatewayOnline(): Promise<boolean> {
  try {
    return (await fetch(`${LITELLM}/health/liveliness`, { signal: AbortSignal.timeout(3_000) })).ok
  } catch {
    return false
  }
}

type CredentialClient = { credential: { list(): Promise<Credential[] | { data?: Credential[] }> } }

export async function credentials(client: CredentialClient): Promise<Credential[]> {
  const res: any = await client.credential.list()
  const list: Credential[] = Array.isArray(res) ? res : (res?.data ?? [])
  return list.filter((c) => c.integrationID === INTEGRATION)
}

/** Shortens a long URL for one dialog row: keeps the start and the end. */
export function shorten(url: string, width: number): string {
  if (url.length <= width) return url
  const head = Math.max(10, width - 12)
  return url.slice(0, head) + "…" + url.slice(-(width - head - 1))
}
