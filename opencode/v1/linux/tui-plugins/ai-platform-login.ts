/**
 * opencode TUI plugin: /login and /logout slash commands for the Keycloak-backed LiteLLM provider.
 *
 *   /login   -> opens the Keycloak login page in the browser (via the server plugin
 *               plugins/ai-platform-auth.ts) and stores the tokens when the login completes.
 *   /logout  -> revokes the refresh token at Keycloak and deletes the stored credential.
 *
 * On startup, if the user is not logged in, a toast asks them to type /login.
 * Prompts sent while logged out are rejected by LiteLLM with the same hint.
 *
 * Registered in ~/.config/opencode/tui.json:  { "plugin": ["./tui-plugins/ai-platform-login.ts"] }
 */
// Self-contained: the opencode TUI plugin API surface we use, declared locally instead of importing
// "@opencode-ai/plugin/tui", so this file has no package dependency at all.
type Toast = { variant?: "info" | "success" | "warning" | "error"; title?: string; message: string; duration?: number }
type TuiPluginApi = {
  client: {
    provider: { oauth: {
      authorize(a: { providerID: string; method?: number }): Promise<{ data?: { url: string }; error?: unknown }>
      callback(a: { providerID: string; method?: number }): Promise<{ error?: unknown }>
    } }
    auth: { remove(a: { providerID: string }): Promise<unknown> }
    instance: { dispose(): Promise<unknown> }
  }
  ui: { toast(t: Toast): void; dialog: { clear(): void } }
  keymap: { registerLayer(layer: unknown): unknown }
}
type TuiPlugin = (api: TuiPluginApi, options?: Record<string, unknown>) => Promise<void>
import { readFile } from "node:fs/promises"
import os from "node:os"
import path from "node:path"

const PROVIDER = "ai-platform"
const ISSUER = (process.env.KEYCLOAK_ISSUER ?? "http://localhost:8080/realms/ai-platform").replace(/\/+$/, "")
const CLIENT_ID = process.env.KEYCLOAK_CLIENT_ID ?? "opencode"

const authFile = () =>
  path.join(process.env.XDG_DATA_HOME ?? path.join(os.homedir(), ".local", "share"), "opencode", "auth.json")

async function storedAuth(): Promise<{ type: string; refresh?: string; access?: string } | undefined> {
  try {
    return JSON.parse(await readFile(authFile(), "utf8"))[PROVIDER]
  } catch {
    return undefined
  }
}

function username(access?: string): string | undefined {
  try {
    const payload = JSON.parse(Buffer.from(access!.split(".")[1], "base64url").toString())
    return payload.preferred_username ?? payload.email
  } catch {
    return undefined
  }
}

async function login(api: TuiPluginApi) {
  const toast = api.ui.toast
  const start = await api.client.provider.oauth.authorize({ providerID: PROVIDER, method: 0 })
  if (start.error || !start.data) {
    toast({ variant: "error", title: "Login failed", message: JSON.stringify(start.error ?? "no response") })
    return
  }
  toast({
    variant: "info",
    title: "Keycloak login",
    message: `Complete the login in your browser.\nIf it did not open: ${start.data.url}`,
    duration: 15_000,
  })
  const done = await api.client.provider.oauth.callback({ providerID: PROVIDER, method: 0 })
  if (done.error) {
    toast({ variant: "error", title: "Login failed", message: "Keycloak authorization failed. Try /login again." })
    return
  }
  await api.client.instance.dispose()
  const who = username((await storedAuth())?.access)
  toast({ variant: "success", title: "Logged in", message: `Signed in to AI Platform${who ? ` as ${who}` : ""}.` })
}

async function logout(api: TuiPluginApi) {
  const auth = await storedAuth()
  if (!auth) {
    api.ui.toast({ variant: "info", message: "Not logged in." })
    return
  }
  if (auth.refresh) {
    // Revoke the offline session at Keycloak (best effort).
    await fetch(`${ISSUER}/protocol/openid-connect/revoke`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: CLIENT_ID, token: auth.refresh, token_type_hint: "refresh_token" }),
    }).catch(() => undefined)
  }
  await api.client.auth.remove({ providerID: PROVIDER })
  await api.client.instance.dispose()
  api.ui.toast({ variant: "success", title: "Logged out", message: "Keycloak session revoked. Type /login to sign in again." })
}

const tui: TuiPlugin = async (api) => {
  api.keymap.registerLayer({
    commands: [
      {
        name: "keycloak.login",
        title: "Login (AI Platform SSO)",
        slashName: "login",
        category: "Account",
        namespace: "palette",
        run() {
          api.ui.dialog.clear()
          login(api).catch((e) => api.ui.toast({ variant: "error", title: "Login failed", message: String(e) }))
        },
      },
      {
        name: "keycloak.logout",
        title: "Logout (AI Platform SSO)",
        slashName: "logout",
        category: "Account",
        namespace: "palette",
        run() {
          api.ui.dialog.clear()
          logout(api).catch((e) => api.ui.toast({ variant: "error", title: "Logout failed", message: String(e) }))
        },
      },
    ],
  } as any)

  if (!(await storedAuth())) {
    api.ui.toast({
      variant: "warning",
      title: "Not logged in",
      message: "Type /login to sign in with Keycloak before asking questions.",
      duration: 10_000,
    })
  }
}

export default { id: "ai-platform-login", tui }
