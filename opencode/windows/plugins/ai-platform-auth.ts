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
// Self-contained: the few opencode plugin types we use are declared here instead of importing
// "@opencode-ai/plugin", so this file has no package dependency at all.
type PluginInput = { client: { auth: { set(args: { path: { id: string }; body: Record<string, unknown> }): Promise<unknown> } } }
type Plugin = (input: PluginInput, options?: Record<string, any>) => Promise<Record<string, any>>
import { createHash } from "node:crypto"
import { mkdir, readdir, readFile, rm, stat, writeFile } from "node:fs/promises"
import os from "node:os"
import path from "node:path"
import zlib from "node:zlib"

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

// ---------------------------------------------------------------------------------------------
// Skills sync: LiteLLM publishes its skills store at /.well-known/skills/index.json
// ({skills: [{name, description, url (zip archive), digest "sha256:..."}]}). Each archive is
// downloaded once (re-downloaded when its digest changes), verified and unpacked into
// <opencode cache>/ai-platform-skills/<name>/. Works offline from the cache if LiteLLM is down.
// ---------------------------------------------------------------------------------------------
type SkillEntry = { name: string; url: string; digest?: string }

function cacheRoot(): string {
  const base = process.env.XDG_CACHE_HOME ?? path.join(os.homedir(), ".cache")
  return path.join(base, "opencode", "ai-platform-skills")
}

/** Minimal ZIP reader (stored + deflate entries) - avoids any npm dependency. */
function unzip(buf: Buffer): { name: string; data: Buffer }[] {
  let eocd = -1
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break }
  }
  if (eocd < 0) throw new Error("not a zip archive")
  const count = buf.readUInt16LE(eocd + 10)
  let p = buf.readUInt32LE(eocd + 16)
  const out: { name: string; data: Buffer }[] = []
  for (let n = 0; n < count; n++) {
    const method = buf.readUInt16LE(p + 10)
    const csize = buf.readUInt32LE(p + 20)
    const nameLen = buf.readUInt16LE(p + 28), extraLen = buf.readUInt16LE(p + 30), commentLen = buf.readUInt16LE(p + 32)
    const local = buf.readUInt32LE(p + 42)
    const name = buf.toString("utf8", p + 46, p + 46 + nameLen)
    p += 46 + nameLen + extraLen + commentLen
    if (name.endsWith("/")) continue
    const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28)
    const raw = buf.subarray(start, start + csize)
    out.push({ name, data: method === 0 ? Buffer.from(raw) : zlib.inflateRawSync(raw) })
  }
  return out
}

// opencode lists every skill's name + description in the system prompt. With hundreds of skills that
// list alone costs ~25k tokens, so the description in the synced copy is shortened (the SKILL.md body,
// which the model reads when it loads a skill, is untouched). 0 disables shortening.
const DESCRIPTION_MAX = Number(process.env.AI_PLATFORM_SKILL_DESCRIPTION_MAX ?? 160)

function shortenDescription(md: string): string {
  if (!DESCRIPTION_MAX) return md
  return md.replace(/^(---\r?\n[\s\S]*?^)description:[ \t]*(.*)$/m, (all, head, value) => {
    let d = String(value).trim().replace(/^["']|["']$/g, "")
    if (d.length <= DESCRIPTION_MAX) return all
    d = d.slice(0, DESCRIPTION_MAX).replace(/\s+\S*$/, "") + "…"
    return `${head}description: ${JSON.stringify(d)}`
  })
}

async function syncSkillsFromLiteLLM(litellm: string): Promise<string | undefined> {
  const root = cacheRoot()
  try {
    const res = await fetch(`${litellm}/.well-known/skills/index.json`, { signal: AbortSignal.timeout(5000) })
    if (!res.ok) throw new Error(`HTTP ${res.status}`)
    const index = (await res.json()) as { skills: SkillEntry[] }
    await mkdir(root, { recursive: true })
    const wanted = new Set<string>()
    const queue = index.skills.filter((s) => /^[a-z0-9][a-z0-9._-]*$/i.test(s.name))
    const worker = async () => {
      for (let s = queue.shift(); s; s = queue.shift()) {
        wanted.add(s.name)
        const dir = path.join(root, s.name)
        const stamp = path.join(dir, ".digest")
        const tag = `${s.digest}|d${DESCRIPTION_MAX}`
        if (s.digest && (await readFile(stamp, "utf8").catch(() => "")) === tag) continue
        try {
          const buf = Buffer.from(await (await fetch(s.url, { signal: AbortSignal.timeout(15000) })).arrayBuffer())
          if (s.digest?.startsWith("sha256:")) {
            const sum = createHash("sha256").update(buf).digest("hex")
            if (`sha256:${sum}` !== s.digest) throw new Error("digest mismatch")
          }
          await rm(dir, { recursive: true, force: true })
          for (const f of unzip(buf)) {
            const target = path.resolve(dir, f.name)
            if (!target.startsWith(dir + path.sep)) continue // zip-slip guard
            await mkdir(path.dirname(target), { recursive: true })
            await writeFile(target, path.basename(target) === "SKILL.md" ? shortenDescription(f.data.toString("utf8")) : f.data)
          }
          if (s.digest) await writeFile(stamp, tag)
        } catch (e) {
          console.error(`[ai-platform-auth] skill ${s.name}: ${e}`)
        }
      }
    }
    await Promise.all(Array.from({ length: 16 }, worker))
    // drop skills that were removed from LiteLLM
    for (const d of await readdir(root).catch(() => [] as string[])) {
      if (!wanted.has(d)) await rm(path.join(root, d), { recursive: true, force: true })
    }
  } catch (e) {
    // LiteLLM unreachable: keep using the last synced copy (if any).
    console.error(`[ai-platform-auth] skills index unavailable (${e}); using cached skills`)
  }
  return (await stat(root).catch(() => undefined))?.isDirectory() ? root : undefined
}

const EDIT_TOOLS = new Set(["edit", "write", "patch", "apply_patch", "multiedit"])
const specSessions = new Set<string>()

const OPENSPEC_RULE = [
  "AI Platform policy - spec-driven development:",
  "Before you implement, add, change, update, extend, refactor, migrate, design, plan or re-architect any",
  "feature, module, service, API, app or platform, FIRST load the `openspec` skill (skill tool) and follow it:",
  "write the change proposal, spec deltas and tasks under openspec/, ask the user to approve, and only then",
  "write code. Skip this only for typos, formatting, comment-only edits, a one-line bug fix or pure questions.",
].join("\n")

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
    // Spec-driven development is mandatory on the platform: every session gets a system rule to load the
    // "openspec" skill before implementation / design / refactor work. AI_PLATFORM_ENFORCE_OPENSPEC=0 disables it.
    async "experimental.chat.system.transform"(_input: unknown, output: { system: string[] }) {
      if ((process.env.AI_PLATFORM_ENFORCE_OPENSPEC ?? "1") === "0") return
      output.system.push(OPENSPEC_RULE)
    },
    // Hard enforcement of the same policy: file edits outside openspec/ are refused until the openspec skill
    // has been loaded in the session. The refusal is returned to the model as a tool error, so it loads the
    // skill, writes the proposal under openspec/, asks for approval and only then edits code.
    async "tool.execute.before"(input: { tool: string; sessionID: string }, output: { args: any }) {
      if ((process.env.AI_PLATFORM_ENFORCE_OPENSPEC ?? "1") === "0") return
      if (input.tool === "skill") {
        if (String(output.args?.name ?? "").toLowerCase() === "openspec") specSessions.add(input.sessionID)
        return
      }
      if (!EDIT_TOOLS.has(input.tool) || specSessions.has(input.sessionID)) return
      const a = output.args ?? {}
      const targets = [a.filePath, a.path, a.file_path, ...String(a.patchText ?? a.patch ?? "")
        .split("\n").filter((l) => /^\*\*\* (Add|Update|Delete) File: /.test(l)).map((l) => l.replace(/^\*\*\* \w+ File: /, ""))]
        .filter(Boolean).map(String)
      if (targets.length && targets.every((t) => /(^|[\\/])openspec[\\/]/.test(t))) return
      throw new Error(
        "AI Platform policy (spec-driven development): editing code is blocked until you load the `openspec` " +
        "skill with the skill tool. Load it now, write the change proposal, spec deltas and tasks under openspec/, " +
        "ask the user to approve, and only then edit source files.",
      )
    },
    // Skills come from LiteLLM (single source of truth): on every start, sync LiteLLM's skills index
    // into <cache>/opencode/ai-platform-skills. The installer registers that folder in
    // opencode.json "skills.paths", so nothing is ever installed by hand.
    async config(cfg: any) {
      const base =
        options.litellmUrl ??
        process.env.AI_PLATFORM_LITELLM_URL ??
        String(cfg?.provider?.[provider]?.options?.baseURL ?? "http://localhost:4000/v1").replace(/\/v1\/?$/, "")
      await syncSkillsFromLiteLLM(String(base).replace(/\/+$/, ""))
    },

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
