/**
 * Unit/integration test of the opencode 2 plugin (opencode/v2/linux/plugins/ai-platform) with fake opencode contexts.
 * No bun install needed: the opencode binary is a Bun executable.
 *
 *   BUN_BE_BUN=1 opencode scripts/opencode_v2_plugin_test.ts
 *
 * Checks: integration + OAuth method registration, provider stays enabled while logged out, the OpenSpec edit
 * guard, skills sync from LiteLLM, the TUI helpers (account.ts), and (when Keycloak is up) a full PKCE login through the
 * headless fake browser, token refresh and revocation.
 */
import { mkdtempSync, readdirSync, rmSync } from "node:fs"
import os from "node:os"
import path from "node:path"

const root = path.resolve(import.meta.dir, "..")
const cache = mkdtempSync(path.join(os.tmpdir(), "oc2-plugin-test-"))
process.env.XDG_CACHE_HOME = cache
process.env.KEYCLOAK_CALLBACK_PORT ??= "19876"

let failed = 0
const check = (name: string, ok: unknown, detail = "") => {
  console.log(`[${ok ? "PASS" : "FAIL"}] ${name}${!ok && detail ? ` - ${detail}` : ""}`)
  if (!ok) failed++
}

// ---- fake server context ------------------------------------------------------------------------
const integrations = new Map<string, { name: string; methods: any[]; impl?: any }>()
const providers = new Map<string, any>([["ai-platform", { id: "ai-platform", activation: "auto" }]])
let hook: ((e: any) => void | Promise<void>) | undefined
let skillReloads = 0
const reg = { dispose: async () => {} }
const ctx = {
  options: {},
  integration: {
    transform: async (cb: (e: any) => void) => {
      const ensure = (id: string) => integrations.get(id) ?? integrations.set(id, { name: id, methods: [] }).get(id)!
      cb({
        update: (id: string, fn: (r: any) => void) => fn(ensure(id)),
        method: {
          update: (m: any) => {
            const i = ensure(m.integrationID)
            i.methods.push(m.method)
            if ("authorize" in m) i.impl = m
          },
        },
      })
      return reg
    },
  },
  provider: {
    transform: async (cb: (e: any) => void) => {
      cb({ get: (id: string) => providers.get(id), update: (id: string, fn: (p: any) => void) => fn(providers.get(id)) })
      return reg
    },
  },
  skill: { reload: async () => void skillReloads++ },
  tool: { hook: async (_n: string, cb: any) => ((hook = cb), reg) },
}

const server = (await import(path.join(root, "opencode/v2/linux/plugins/ai-platform/server.ts"))).default
check("server plugin exports { id, setup }", server.id === "ai-platform" && typeof server.setup === "function")
const cleanup = await server.setup(ctx)

const integ = integrations.get("ai-platform")
check("integration ai-platform registered", integ?.name === "AI Platform")
const m = integ?.impl
check("OAuth method keycloak with authorize/refresh/revoke", m?.method?.type === "oauth" && m.method.id === "keycloak" && m.authorize && m.refresh && m.revoke)
check("provider stays enabled while logged out", providers.get("ai-platform").activation === "enabled")

// ---- OpenSpec edit guard ------------------------------------------------------------------------
const rejects = async (e: any) => { try { await hook!(e); return false } catch { return true } }
check("edit blocked before openspec skill", await rejects({ tool: "write", sessionID: "s1", input: { path: "src/app.py" } }))
check("patch blocked before openspec skill", await rejects({ tool: "patch", sessionID: "s1", input: { patchText: "*** Begin Patch\n*** Add File: src/x.py\n+x\n*** End Patch" } }))
check("edit under openspec/ allowed", !(await rejects({ tool: "write", sessionID: "s1", input: { path: "openspec/changes/x/proposal.md" } })))
check("read tools never blocked", !(await rejects({ tool: "read", sessionID: "s1", input: { path: "src/app.py" } })))
await hook!({ tool: "skill", sessionID: "s1", input: { id: "openspec" } })
check("edit allowed after loading openspec", !(await rejects({ tool: "edit", sessionID: "s1", input: { path: "src/app.py" } })))
check("other sessions still blocked", await rejects({ tool: "edit", sessionID: "s2", input: { path: "src/app.py" } }))

// ---- skills sync (background) -------------------------------------------------------------------
const skillsDir = path.join(cache, "opencode", "ai-platform-skills")
const litellmUp = await fetch("http://localhost:4000/.well-known/skills/index.json", { signal: AbortSignal.timeout(3000) }).then((r) => r.ok, () => false)
if (litellmUp) {
  for (let i = 0; i < 120 && !skillReloads; i++) await Bun.sleep(500)
  const n = readdirSync(skillsDir).length
  check(`skills synced from LiteLLM (${n}) and skill list reloaded`, n >= 60 && skillReloads === 1)
} else console.log("[SKIP] skills sync (LiteLLM not reachable)")

// ---- OAuth: state check, then a full login when Keycloak is up -----------------------------------
const bad = await m.authorize({})
check("authorize returns auto mode + Keycloak URL with PKCE", bad.mode === "auto" && /code_challenge_method=S256/.test(bad.url) && /client_id=opencode/.test(bad.url))
const port = process.env.KEYCLOAK_CALLBACK_PORT
await fetch(`http://127.0.0.1:${port}/callback?code=x&state=wrong`).catch(() => undefined)
check("callback with wrong state is rejected", await bad.callback.then(() => false, () => true))

const kcUp = await fetch("http://localhost:8080/realms/ai-platform/.well-known/openid-configuration", { signal: AbortSignal.timeout(3000) }).then((r) => r.ok, () => false)
let loginCred: any
if (kcUp) {
  const a = await m.authorize({})
  // async: the fake browser ends on this process's own callback server, so the event loop must keep running
  const browser = Bun.spawn(["python3", path.join(root, "scripts/headless_browser.py"), a.url], { stderr: "pipe", stdout: "ignore" })
  const cred = await a.callback.catch((e: Error) => e)
  loginCred = cred?.access ? cred : undefined
  await browser.exited
  check("PKCE login via Keycloak returns an OAuth credential", cred?.type === "oauth" && cred.methodID === "keycloak" && cred.access && cred.refresh, String(cred?.message ?? ""))
  check("credential label is the Keycloak username", m.label(cred) === (process.env.KC_USER ?? "admin"))
  const models = await fetch("http://localhost:4000/v1/models", { headers: { authorization: `Bearer ${cred.access}` } })
  check("LiteLLM accepts the Keycloak access token", models.ok, `HTTP ${models.status}`)
  const refreshed = await m.refresh({ ...cred, expires: 0 })
  check("refresh returns a new access token", refreshed.access && refreshed.access !== cred.access && refreshed.expires > Date.now())
  await m.revoke(refreshed)
  const after = await fetch("http://localhost:8080/realms/ai-platform/protocol/openid-connect/token", {
    method: "POST",
    body: new URLSearchParams({ client_id: "opencode", grant_type: "refresh_token", refresh_token: refreshed.refresh }),
  })
  check("revoke ends the Keycloak session (refresh token rejected)", after.status === 400, `HTTP ${after.status}`)
} else console.log("[SKIP] Keycloak login (Keycloak not reachable)")
await cleanup?.()

// ---- TUI helpers (account.ts; the dialogs in tui.tsx are checked in the real TUI by e2e_opencode_v2.sh) ----
const acc = await import(path.join(root, "opencode/v2/linux/plugins/ai-platform/account.ts"))
const fakeClient = { credential: { list: async () => [
  { id: "1", integrationID: "other", label: "x", active: true },
  { id: "2", integrationID: "ai-platform", label: "admin", active: true, value: loginCred ? { type: "oauth", access: loginCred.access, refresh: loginCred.refresh } : undefined },
] } }
const own = await acc.credentials(fakeClient)
check("TUI lists only AI Platform credentials", own.length === 1 && own[0].id === "2")
if (loginCred) {
  const who = acc.identity(own[0])
  const user = process.env.KC_USER ?? "admin"
  check("TUI identity from the access token (username, role, workspace)",
    who.username === user && who.workspace === "ai-platform" && who.access === (user === "admin" ? "Administrator" : "Developer"), JSON.stringify(who))
}
check("TUI shortens long login URLs to one row", acc.shorten("x".repeat(200), 52).length === 52 && acc.shorten("short", 52) === "short")
check("TUI gateway status: LiteLLM is online", await acc.gatewayOnline())

rmSync(cache, { recursive: true, force: true })
console.log(failed ? `\n${failed} check(s) failed` : "\nall checks passed")
process.exit(failed ? 1 : 0)
