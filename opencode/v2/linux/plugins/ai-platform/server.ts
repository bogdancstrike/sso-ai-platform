/**
 * opencode 2 plugin (server part): AI Platform login via Keycloak SSO for the LiteLLM gateway.
 * Works unchanged on Linux, macOS and Windows.
 *
 *   TUI:  /login (tui.ts in this folder) or /connect -> "AI Platform"
 *   CLI:  opencode auth login ai-platform        opencode auth logout ai-platform
 *
 * opencode 2 model: authentication belongs to *integrations*. This plugin registers the integration
 * "ai-platform" (same ID as the provider in opencode.json, so opencode binds them) with one OAuth method:
 * authorization code + PKCE (public client `opencode`) and a loopback redirect on
 * http://127.0.0.1:19876/callback. opencode stores the credential in its own database, refreshes it through
 * `refresh` (offline refresh token) when it is close to expiry, and sends the access token to LiteLLM as
 * `Authorization: Bearer <keycloak access token>` (openai-compatible `apiKey`). LiteLLM validates it with
 * litellm/keycloak_auth.py. `revoke` ends the Keycloak session on logout.
 *
 * Also:
 *   - skills: LiteLLM's skills store (/.well-known/skills/index.json) is synced into
 *     <cache>/opencode/ai-platform-skills, which the installer lists in opencode.json "skills".
 *   - spec-driven development: file edits outside openspec/ are refused until the `openspec` skill has been
 *     loaded in the session (AI_PLATFORM_ENFORCE_OPENSPEC=0 disables it).
 *
 * Configuration, first match wins: env var, plugin option (when listed in opencode.json "plugins"),
 * settings.json next to this file (written by the installer), default. opencode runs plugins in a shared
 * background service that does not see your shell's later env changes, so the installer uses settings.json.
 *   KEYCLOAK_ISSUER         default http://localhost:8080/realms/ai-platform   (option: issuer)
 *   KEYCLOAK_CLIENT_ID      default opencode                                   (option: clientId)
 *   KEYCLOAK_CALLBACK_PORT  default 19876                                      (option: port)
 *   AI_PLATFORM_LITELLM_URL default http://localhost:4000                      (option: litellmUrl)
 */
// Self-contained: opencode's plugin loader accepts a plain `{ id, setup }` default export (Plugin.define is the
// identity function), so the few types used are declared here and the file has no package dependency at all.
type OAuthCredential = {
  type: "oauth"
  methodID: string
  access: string
  refresh: string
  expires: number
  metadata?: Record<string, unknown>
}
type Registration = { dispose(): Promise<void> }
type Context = {
  options: Record<string, any>
  integration: { transform(cb: (editor: any) => void): Promise<Registration> }
  provider: { transform(cb: (editor: any) => void): Promise<Registration> }
  skill: { reload(): Promise<void> }
  session: {
    hook(
      name: "http.request" | "http.response",
      cb: (event: { kind: string; request: Request; response?: Response }) => void | Promise<void>,
      options?: { providerID?: string },
    ): Promise<Registration>
  }
  tool: {
    hook(
      name: "execute.before",
      cb: (event: { tool: string; sessionID: string; input: any }) => void | Promise<void>,
    ): Promise<Registration>
  }
}

// ---- sign-in notices -----------------------------------------------------------------------------
const NOTICE = {
  signedOut: "**Not signed in to AI Platform** · Run `/login` to sign in with your organization's SSO.",
  expired: "**Your AI Platform session has expired** · Run `/login` to sign in again.",
  noAccess: "**No access to AI Platform models** · Your account lacks the `litellm-user` role. Ask an administrator, then run `/login` again.",
  rejected: (detail: string) => `**AI Platform rejected the sign-in**${detail ? ` (${detail})` : ""} · Run \`/login\` to sign in again.`,
}
const TITLE = "Sign-in required"

function bearer(req: Request) {
  return (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "")
}
/** Keycloak access tokens are JWTs; the placeholder API key sent while logged out is not. */
function isJwt(token: string) {
  return /^[\w-]+\.[\w-]+\.[\w-]+$/.test(token)
}
function errorMessage(body: string) {
  try {
    const j = JSON.parse(body)
    return String(j?.error?.message ?? j?.detail ?? j?.message ?? "").slice(0, 160)
  } catch {
    return body.slice(0, 160)
  }
}
/** An OpenAI-compatible chat completion carrying `text`, streamed or not, like the request asked. */
export async function noticeResponse(req: Request, text: string, kind = "primary"): Promise<Response> {
  const body = await req.clone().json().catch(() => ({}) as any)
  const created = Math.floor(Date.now() / 1000)
  const base = { id: `ai-platform-notice-${created}`, created, model: String(body?.model ?? "ai-platform") }
  const content = kind === "title" ? TITLE : text
  if (!body?.stream) {
    return Response.json({
      ...base,
      object: "chat.completion",
      choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }],
      usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 },
    })
  }
  const chunk = (o: object) => `data: ${JSON.stringify({ ...base, object: "chat.completion.chunk", ...o })}\n\n`
  return new Response(
    chunk({ choices: [{ index: 0, delta: { role: "assistant", content }, finish_reason: null }] }) +
      chunk({ choices: [{ index: 0, delta: {}, finish_reason: "stop" }] }) +
      chunk({ choices: [], usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 } }) +
      "data: [DONE]\n\n",
    { headers: { "content-type": "text/event-stream" } },
  )
}

import { createHash } from "node:crypto"
import { readFileSync } from "node:fs"
import { mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises"
import os from "node:os"
import path from "node:path"
import zlib from "node:zlib"

const INTEGRATION = "ai-platform"
const METHOD = "keycloak"

const b64url = (buf: ArrayBuffer | Uint8Array) =>
  Buffer.from(buf instanceof Uint8Array ? buf : new Uint8Array(buf)).toString("base64url")
const randomString = (bytes = 32) => b64url(crypto.getRandomValues(new Uint8Array(bytes)))

async function pkce() {
  const verifier = randomString(48)
  const challenge = b64url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)))
  return { verifier, challenge }
}

function jwtClaims(token: string): Record<string, any> {
  try {
    return JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString())
  } catch {
    return {}
  }
}

const page = (title: string, body: string) =>
  new Response(
    `<!doctype html><meta charset="utf-8"><title>${title}</title>
<body style="font-family:system-ui;display:grid;place-items:center;height:100vh;margin:0;background:#0b0d10;color:#e6e6e6">
<div style="text-align:center"><h2>${title}</h2><p>${body}</p></div></body>`,
    { headers: { "content-type": "text/html; charset=utf-8" } },
  )

// ---------------------------------------------------------------------------------------------
// Skills sync: LiteLLM publishes its skills store at /.well-known/skills/index.json
// ({skills: [{name, description, url (zip archive), digest "sha256:..."}]}). Each archive is
// downloaded once (re-downloaded when its digest changes), verified and unpacked into
// <cache>/opencode/ai-platform-skills/<name>/. Works offline from the cache if LiteLLM is down.
// ---------------------------------------------------------------------------------------------
type SkillEntry = { name: string; url: string; digest?: string }

function skillsCacheRoot(): string {
  // same root as opencode's own cache on every OS (Windows included): $XDG_CACHE_HOME or ~/.cache
  const base = process.env.XDG_CACHE_HOME || path.join(os.homedir(), ".cache")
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

// Every skill's name + description goes into the system prompt; long descriptions are shortened in the
// synced copy (the SKILL.md body, read when a skill is loaded, is untouched). 0 disables shortening.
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

/** Returns true when the cached skill set changed. */
async function syncSkillsFromLiteLLM(litellm: string): Promise<boolean> {
  const root = skillsCacheRoot()
  let changed = false
  await mkdir(root, { recursive: true })
  try {
    const res = await fetch(`${litellm}/.well-known/skills/index.json`, { signal: AbortSignal.timeout(5000) })
    if (!res.ok) throw new Error(`HTTP ${res.status}`)
    const index = (await res.json()) as { skills: SkillEntry[] }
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
          changed = true
        } catch (e) {
          console.error(`[ai-platform] skill ${s.name}: ${e}`)
        }
      }
    }
    await Promise.all(Array.from({ length: 16 }, worker))
    // drop skills that were removed from LiteLLM
    for (const d of await readdir(root).catch(() => [] as string[])) {
      if (!wanted.has(d)) {
        await rm(path.join(root, d), { recursive: true, force: true })
        changed = true
      }
    }
  } catch (e) {
    // LiteLLM unreachable: keep using the last synced copy (if any).
    console.error(`[ai-platform] skills index unavailable (${e}); using cached skills`)
  }
  return changed
}

// ---------------------------------------------------------------------------------------------
// Spec-driven development: edits outside openspec/ are refused until the openspec skill is loaded.
// ---------------------------------------------------------------------------------------------
const EDIT_TOOLS = new Set(["edit", "write", "patch", "apply_patch", "multiedit"])
const specSessions = new Set<string>()

function editTargets(input: any): string[] {
  const a = input ?? {}
  const fromPatch = String(a.patchText ?? a.patch ?? "")
    .split("\n")
    .filter((l) => /^\*\*\* (Add|Update|Delete) File: /.test(l))
    .map((l) => l.replace(/^\*\*\* \w+ File: /, ""))
  return [a.path, a.filePath, a.file_path, ...fromPatch].filter(Boolean).map(String)
}

export default {
  id: "ai-platform",
  async setup(ctx: Context) {
    let file: Record<string, any> = {}
    try {
      file = JSON.parse(readFileSync(path.join(import.meta.dir, "settings.json"), "utf8"))
    } catch {}
    const options = { ...file, ...(ctx.options ?? {}) }
    const issuer = String(process.env.KEYCLOAK_ISSUER ?? options.issuer ?? "http://localhost:8080/realms/ai-platform").replace(/\/+$/, "")
    const clientId = String(process.env.KEYCLOAK_CLIENT_ID ?? options.clientId ?? "opencode")
    const port = Number(process.env.KEYCLOAK_CALLBACK_PORT ?? options.port ?? 19876)
    const redirectUri = `http://127.0.0.1:${port}/callback`
    const tokenUrl = `${issuer}/protocol/openid-connect/token`

    async function tokenRequest(params: Record<string, string>) {
      const res = await fetch(tokenUrl, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ client_id: clientId, ...params }),
        signal: AbortSignal.timeout(20_000),
      })
      if (!res.ok) throw new Error(`Keycloak token endpoint: ${res.status} ${await res.text()}`)
      const j = (await res.json()) as { access_token: string; refresh_token: string; expires_in: number }
      const claims = jwtClaims(j.access_token)
      return {
        access: j.access_token,
        refresh: j.refresh_token,
        expires: Date.now() + j.expires_in * 1000,
        metadata: { username: claims.preferred_username ?? claims.email },
      }
    }

    // The callback port is fixed (it is registered in Keycloak), so a new login attempt replaces a pending one.
    let pending: { cancel(): void } | undefined

    await ctx.integration.transform((editor) => {
      editor.update(INTEGRATION, (ref: { name: string }) => {
        ref.name = "AI Platform"
      })
      editor.method.update({
        integrationID: INTEGRATION,
        method: { id: METHOD, type: "oauth", label: "Login with Keycloak (browser)" },
        label: (c: OAuthCredential) => (c.metadata?.username as string | undefined) ?? undefined,
        refresh: async (c: OAuthCredential): Promise<OAuthCredential> => ({
          ...c,
          ...(await tokenRequest({ grant_type: "refresh_token", refresh_token: c.refresh })),
        }),
        revoke: async (c: OAuthCredential) => {
          await fetch(`${issuer}/protocol/openid-connect/revoke`, {
            method: "POST",
            headers: { "content-type": "application/x-www-form-urlencoded" },
            body: new URLSearchParams({ client_id: clientId, token: c.refresh, token_type_hint: "refresh_token" }),
            signal: AbortSignal.timeout(10_000),
          })
        },
        authorize: async () => {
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
          const code = new Promise<string>((res, rej) => ((resolveCode = res), (rejectCode = rej)))
          const accept = (params: URLSearchParams): string | undefined => {
            const err = params.get("error")
            if (err) return `${err}: ${params.get("error_description") ?? ""}`
            if (params.get("state") !== state) return "state mismatch"
            if (!params.get("code")) return "missing authorization code"
            resolveCode(params.get("code")!)
          }

          pending?.cancel()
          const server = Bun.serve({
            hostname: "127.0.0.1",
            port,
            fetch(req) {
              const u = new URL(req.url)
              if (u.pathname !== "/callback") return new Response("not found", { status: 404 })
              const err = accept(u.searchParams)
              if (err) {
                rejectCode(new Error(err))
                return page("Login failed", err)
              }
              return page("Logged in to AI Platform", "You can close this tab and return to the terminal.")
            },
          })
          const timeout = setTimeout(() => rejectCode(new Error("login timed out")), 5 * 60_000)
          const self = {
            cancel: () => rejectCode(new Error("login replaced by a new attempt")),
          }
          pending = self

          const callback = code
            .then((c) => tokenRequest({ grant_type: "authorization_code", code: c, redirect_uri: redirectUri, code_verifier: verifier }))
            .then((t): OAuthCredential => ({ type: "oauth", methodID: METHOD, ...t }))
            .finally(() => {
              clearTimeout(timeout)
              server.stop(true)
              if (pending === self) pending = undefined
            })
          callback.catch(() => undefined) // opencode awaits it; avoid an unhandled-rejection warning meanwhile

          return {
            mode: "auto" as const,
            url,
            instructions: "Complete the login on the Keycloak page in your browser.",
            callback,
            // When the browser cannot reach this machine, the user pastes the redirect URL instead.
            submit: async (redirect: string) => {
              const err = accept(new URL(redirect).searchParams)
              if (err) throw new Error(err)
            },
          }
        },
      })
    })

    // Keep the platform provider listed while logged out: prompts then reach LiteLLM, which answers
    // "Not logged in. Type /login in opencode" instead of opencode hiding the model.
    await ctx.provider.transform((editor) => {
      if (editor.get(INTEGRATION)) editor.update(INTEGRATION, (p: any) => void (p.activation = "enabled"))
    })

    if ((process.env.AI_PLATFORM_ENFORCE_OPENSPEC ?? "1") !== "0") {
      await ctx.tool.hook("execute.before", (event) => {
        if (event.tool === "skill") {
          const id = String(event.input?.id ?? event.input?.name ?? "").toLowerCase()
          if (id === "openspec") specSessions.add(event.sessionID)
          return
        }
        if (!EDIT_TOOLS.has(event.tool) || specSessions.has(event.sessionID)) return
        const targets = editTargets(event.input)
        if (targets.length && targets.every((t) => /(^|[\\/])openspec[\\/]/.test(t))) return
        throw new Error(
          "AI Platform policy (spec-driven development): editing code is blocked until you load the `openspec` " +
            "skill with the skill tool. Load it now, write the change proposal, spec deltas and tasks under openspec/, " +
            "ask the user to approve, and only then edit source files.",
        )
      })
    }

    // Sign-in notices in the conversation instead of a failed run ("Session failed" popup), like Claude Code's
    // "Not signed in · Run /login": a request without a Keycloak token is answered locally (LiteLLM is not
    // called), and LiteLLM's 401/403 answers (expired or revoked session, missing role) become a short reply.
    await ctx.session.hook(
      "http.request",
      async (event) => {
        if (isJwt(bearer(event.request))) return
        event.response = await noticeResponse(event.request, NOTICE.signedOut, event.kind)
      },
      { providerID: INTEGRATION },
    )
    await ctx.session.hook(
      "http.response",
      async (event) => {
        const res = event.response
        if (!res || (res.status !== 401 && res.status !== 403)) return
        const detail = await res.clone().text().then(errorMessage, () => "")
        const notice = res.status === 403 ? NOTICE.noAccess : /expired/i.test(detail) ? NOTICE.expired : NOTICE.rejected(detail)
        event.response = await noticeResponse(event.request, notice, event.kind)
      },
      { providerID: INTEGRATION },
    )

    // Skills come from LiteLLM (single source of truth). Sync in the background so startup is not delayed,
    // then reload opencode's skill list if anything changed.
    const litellm = String(process.env.AI_PLATFORM_LITELLM_URL ?? options.litellmUrl ?? "http://localhost:4000")
      .replace(/\/+$/, "")
      .replace(/\/v1$/, "")
    void syncSkillsFromLiteLLM(litellm)
      .then((changed) => (changed ? ctx.skill.reload() : undefined))
      .catch((e) => console.error(`[ai-platform] skills sync: ${e}`))

    return () => pending?.cancel()
  },
}
