/**
 * opencode plugin (server side): AI Platform login via Keycloak SSO for the LiteLLM gateway.
 * Works unchanged on Linux, macOS and Windows.
 *
 *   TUI:  /login (tui-plugins/ai-platform-login.ts) or /connect -> "AI Platform"
 *         -> browser opens the Keycloak login page
 *   CLI:  opencode auth login -p ai-platform
 *
 * Flow: OAuth 2.0 authorization code + PKCE (public client `opencode`) with a loopback
 * redirect on http://127.0.0.1:19876/callback (the same pattern Claude Code uses).
 * Tokens are stored by opencode in ~/.local/share/opencode/auth.json. Before each model
 * request the access token is refreshed (offline refresh token) when it is close to
 * expiry, then sent to LiteLLM as `Authorization: Bearer <keycloak access token>`.
 * LiteLLM validates it with litellm/keycloak_auth.py.
 *
 * Configuration (env vars, or plugin options in opencode.json):
 *   KEYCLOAK_ISSUER     default http://localhost:8080/realms/ai-platform     (option: issuer)
 *   KEYCLOAK_CLIENT_ID  default opencode                             (option: clientId)
 *   KEYCLOAK_CALLBACK_PORT default 19876                             (option: port)
 *   provider id         default ai-platform                          (option: provider)
 */
import type { Plugin } from "@opencode-ai/plugin"

type Tokens = { access: string; refresh: string; expires: number }

const b64url = (buf: ArrayBuffer | Uint8Array) =>
  Buffer.from(buf instanceof Uint8Array ? buf : new Uint8Array(buf))
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "")

const randomString = (bytes = 32) => b64url(crypto.getRandomValues(new Uint8Array(bytes)))

async function pkce() {
  const verifier = randomString(48)
  const challenge = b64url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)))
  return { verifier, challenge }
}

function openBrowser(url: string) {
  const cmd =
    process.platform === "darwin" ? ["open", url]
    : process.platform === "win32" ? ["rundll32", "url.dll,FileProtocolHandler", url] // `cmd start` would split the URL at "&"
    : ["xdg-open", url]
  try {
    Bun.spawn(cmd, { stdout: "ignore", stderr: "ignore" })
  } catch {
    // No browser available (SSH session, container): the URL is shown in opencode too.
  }
}

const page = (title: string, body: string) =>
  new Response(
    `<!doctype html><meta charset="utf-8"><title>${title}</title>
<body style="font-family:system-ui;display:grid;place-items:center;height:100vh;margin:0;background:#0b0d10;color:#e6e6e6">
<div style="text-align:center"><h2>${title}</h2><p>${body}</p></div></body>`,
    { headers: { "content-type": "text/html; charset=utf-8" } },
  )

const AiPlatformAuthPlugin: Plugin = async ({ client }, options = {}) => {
  const issuer = String(options.issuer ?? process.env.KEYCLOAK_ISSUER ?? "http://localhost:8080/realms/ai-platform").replace(/\/+$/, "")
  const clientId = String(options.clientId ?? process.env.KEYCLOAK_CLIENT_ID ?? "opencode")
  const port = Number(options.port ?? process.env.KEYCLOAK_CALLBACK_PORT ?? 19876)
  const provider = String(options.provider ?? "ai-platform")
  const redirectUri = `http://127.0.0.1:${port}/callback`
  const tokenUrl = `${issuer}/protocol/openid-connect/token`

  async function tokenRequest(params: Record<string, string>): Promise<Tokens> {
    const res = await fetch(tokenUrl, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: clientId, ...params }),
    })
    if (!res.ok) throw new Error(`Keycloak token endpoint: ${res.status} ${await res.text()}`)
    const j = (await res.json()) as { access_token: string; refresh_token: string; expires_in: number }
    return { access: j.access_token, refresh: j.refresh_token, expires: Date.now() + j.expires_in * 1000 }
  }

  // Refresh at most once concurrently.
  let refreshing: Promise<Tokens> | undefined

  return {
    auth: {
      provider,

      async loader(getAuth) {
        const stored = await getAuth()
        if (stored?.type !== "oauth") return {}
        return {
          apiKey: "keycloak", // placeholder; the real bearer is injected below
          async fetch(input: RequestInfo | URL, init?: RequestInit) {
            let auth = (await getAuth()) as Tokens & { type: string }
            if (auth.type === "oauth" && auth.expires - 30_000 < Date.now()) {
              refreshing ??= tokenRequest({ grant_type: "refresh_token", refresh_token: auth.refresh })
                .then(async (t) => {
                  await client.auth.set({ path: { id: provider }, body: { type: "oauth", ...t } })
                  return t
                })
                .finally(() => (refreshing = undefined))
              auth = { type: "oauth", ...(await refreshing) }
            }
            const headers = new Headers(init?.headers)
            headers.set("authorization", `Bearer ${auth.access}`)
            return fetch(input, { ...init, headers })
          },
        }
      },

      methods: [
        {
          type: "oauth",
          label: "Login with Keycloak (browser)",
          async authorize() {
            const { verifier, challenge } = await pkce()
            const state = randomString(16)
            const url =
              `${issuer}/protocol/openid-connect/auth?` +
              new URLSearchParams({
                client_id: clientId,
                response_type: "code",
                redirect_uri: redirectUri,
                scope: "openid profile email offline_access",
                prompt: "login", // always show the Keycloak login page (also right after /logout)
                state,
                code_challenge: challenge,
                code_challenge_method: "S256",
              })

            let resolveCode!: (code: string) => void
            let rejectCode!: (err: Error) => void
            const codePromise = new Promise<string>((res, rej) => ((resolveCode = res), (rejectCode = rej)))

            const server = Bun.serve({
              hostname: "127.0.0.1",
              port,
              fetch(req) {
                const u = new URL(req.url)
                if (u.pathname !== "/callback") return new Response("not found", { status: 404 })
                const err = u.searchParams.get("error")
                if (err) {
                  rejectCode(new Error(`${err}: ${u.searchParams.get("error_description") ?? ""}`))
                  return page("Login failed", err)
                }
                if (u.searchParams.get("state") !== state) {
                  rejectCode(new Error("state mismatch"))
                  return page("Login failed", "state mismatch")
                }
                resolveCode(u.searchParams.get("code")!)
                return page("Logged in to AI Platform", "You can close this tab and return to the terminal.")
              },
            })
            const timeout = setTimeout(() => rejectCode(new Error("login timed out")), 5 * 60_000)

            openBrowser(url)

            return {
              url,
              method: "auto" as const,
              instructions: "Your browser was opened on the Keycloak login page. Complete the login there.",
              async callback() {
                try {
                  const code = await codePromise
                  const t = await tokenRequest({
                    grant_type: "authorization_code",
                    code,
                    redirect_uri: redirectUri,
                    code_verifier: verifier,
                  })
                  return { type: "success" as const, ...t }
                } catch (e) {
                  console.error("[ai-platform-auth]", e)
                  return { type: "failed" as const }
                } finally {
                  clearTimeout(timeout)
                  setTimeout(() => server.stop(true), 500)
                }
              },
            }
          },
        },
      ],
    },
  }
}

export default { id: "ai-platform-auth", server: AiPlatformAuthPlugin }
