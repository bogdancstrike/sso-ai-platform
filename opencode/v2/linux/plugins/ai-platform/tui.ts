/**
 * opencode 2 plugin (TUI part): /login and /logout slash commands for the Keycloak-backed LiteLLM provider.
 * opencode loads it automatically next to server.ts (same plugin folder), so no cli.json entry is needed.
 *
 *   /login   -> starts the "ai-platform" integration's OAuth method (server.ts), opens the Keycloak login page
 *               in the browser and waits until opencode has stored the credential.
 *   /logout  -> revokes the refresh token at Keycloak, then removes the credential. (opencode also calls server.ts
 *               `revoke` on removal, but not reliably when its global integration state is not loaded yet.)
 *
 * On startup, if the user is not logged in, a toast asks them to type /login.
 * Prompts sent while logged out are rejected by LiteLLM with the same hint.
 */
// Self-contained: the TUI plugin API surface used here, declared locally instead of importing
// "@opencode/plugin/tui", so this file has no package dependency at all.
type Toast = { variant?: "info" | "success" | "warning" | "error"; title?: string; message: string; duration?: number }
type Credential = { id: string; integrationID: string; label: string; active: boolean; value?: { type: string; refresh?: string } }
type Attempt = { attemptID: string; url: string; instructions: string }
type AttemptStatus = { status: "pending" | "complete" | "expired" } | { status: "failed"; message: string }
type Location = { directory?: string }
type Context = {
  location?: { directory: string }
  client: {
    credential: {
      list(): Promise<Credential[]>
      remove(input: { credentialID: string }): Promise<void>
    }
    integration: {
      oauth: {
        connect(input: { integrationID: string; methodID: string; location?: Location }): Promise<{ data: Attempt }>
        status(input: { integrationID: string; attemptID: string; location?: Location }): Promise<{ data: AttemptStatus }>
      }
    }
  }
  ui: { toast: { show(t: Toast): void }; dialog: { clear(): void } }
  keymap: { layer(factory: () => unknown): void }
}

const INTEGRATION = "ai-platform"
const METHOD = "keycloak"

// Keycloak settings: env var, then settings.json next to this file (written by the installer), then default.
import { readFileSync } from "node:fs"
import path from "node:path"
let settings: Record<string, any> = {}
try {
  settings = JSON.parse(readFileSync(path.join(import.meta.dir, "settings.json"), "utf8"))
} catch {}
const ISSUER = String(process.env.KEYCLOAK_ISSUER ?? settings.issuer ?? "http://localhost:8080/realms/ai-platform").replace(/\/+$/, "")
const CLIENT_ID = String(process.env.KEYCLOAK_CLIENT_ID ?? settings.clientId ?? "opencode")

async function revoke(refresh: string) {
  await fetch(`${ISSUER}/protocol/openid-connect/revoke`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: CLIENT_ID, token: refresh, token_type_hint: "refresh_token" }),
    signal: AbortSignal.timeout(10_000),
  }).catch(() => undefined) // best effort: the local credential is removed anyway
}

function openBrowser(url: string) {
  const cmd =
    process.platform === "darwin" ? ["open", url]
    : process.platform === "win32" ? ["rundll32", "url.dll,FileProtocolHandler", url] // `cmd start` would split the URL at "&"
    : ["xdg-open", url]
  try {
    Bun.spawn(cmd, { stdout: "ignore", stderr: "ignore" })
  } catch {
    // No browser available (SSH session, container): the URL is shown in the toast.
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

async function credentials(ctx: Context): Promise<Credential[]> {
  return (await ctx.client.credential.list()).filter((c) => c.integrationID === INTEGRATION)
}

async function login(ctx: Context) {
  const toast = (t: Toast) => ctx.ui.toast.show(t)
  const location = ctx.location ? { directory: ctx.location.directory } : undefined
  const { data: attempt } = await ctx.client.integration.oauth.connect({ integrationID: INTEGRATION, methodID: METHOD, location })
  openBrowser(attempt.url)
  toast({
    variant: "info",
    title: "Keycloak login",
    message: `Complete the login in your browser.\nIf it did not open: ${attempt.url}`,
    duration: 15_000,
  })
  for (;;) {
    await sleep(500)
    const { data: s } = await ctx.client.integration.oauth.status({ integrationID: INTEGRATION, attemptID: attempt.attemptID, location })
    if (s.status === "pending") continue
    if (s.status === "complete") break
    toast({
      variant: "error",
      title: "Login failed",
      message: s.status === "failed" ? `${s.message}. Try /login again.` : "The login expired. Try /login again.",
    })
    return
  }
  const who = (await credentials(ctx)).find((c) => c.active)?.label
  toast({ variant: "success", title: "Logged in", message: `Signed in to AI Platform${who ? ` as ${who}` : ""}.` })
}

async function logout(ctx: Context) {
  const list = await credentials(ctx)
  if (!list.length) {
    ctx.ui.toast.show({ variant: "info", message: "Not logged in." })
    return
  }
  for (const c of list) {
    if (c.value?.type === "oauth" && c.value.refresh) await revoke(c.value.refresh)
    await ctx.client.credential.remove({ credentialID: c.id })
  }
  ctx.ui.toast.show({ variant: "success", title: "Logged out", message: "Keycloak session revoked. Type /login to sign in again." })
}

export default {
  id: "ai-platform",
  async setup(ctx: Context) {
    const run = (name: string, fn: (ctx: Context) => Promise<void>) => () => {
      ctx.ui.dialog.clear()
      fn(ctx).catch((e) => ctx.ui.toast.show({ variant: "error", title: `${name} failed`, message: String(e?.message ?? e) }))
    }
    ctx.keymap.layer(() => ({
      mode: "global",
      commands: [
        {
          id: "ai-platform.login",
          title: "Login (AI Platform SSO)",
          group: "Account",
          palette: true,
          slash: { name: "login" },
          run: run("Login", login),
        },
        {
          id: "ai-platform.logout",
          title: "Logout (AI Platform SSO)",
          group: "Account",
          palette: true,
          slash: { name: "logout" },
          run: run("Logout", logout),
        },
      ],
    }))

    if (!(await credentials(ctx).catch(() => [{} as Credential])).length) {
      ctx.ui.toast.show({
        variant: "warning",
        title: "Not logged in",
        message: "Type /login to sign in with Keycloak before asking questions.",
        duration: 10_000,
      })
    }
  },
}
