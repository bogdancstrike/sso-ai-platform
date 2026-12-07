/** @jsxImportSource @opentui/solid */
/**
 * opencode 2 plugin (TUI part): AI Platform sign-in and sign-out dialogs for the Keycloak-backed LiteLLM provider.
 * opencode loads it automatically next to server.ts; solid-js and @opentui/* are provided by opencode at run time.
 *
 *   /login   -> "Connect to AI Platform" dialog. Enter starts the "ai-platform" integration's OAuth method
 *               (server.ts): the Keycloak page opens in the browser, the dialog shows progress, then the
 *               signed-in identity. C copies the login URL, R reopens the browser, Esc cancels.
 *   /logout  -> confirmation dialog; "Sign out" revokes the Keycloak session directly (opencode does not always
 *               call the integration's revoke on credential removal), then removes the stored credential.
 *
 * The prompt footer shows the connection state. On start-up without a login, a toast asks for /login.
 */
import { createSignal, For, Match, onCleanup, Show, Switch } from "solid-js"
import { createStore } from "solid-js/store"
import * as A from "./account"

// Design system
const C = {
  bg: "#0B0E14",
  surface: "#111620",
  border: "#3B4558",
  primary: "#67E8F9",
  brand: "#818CF8",
  success: "#34D399",
  warning: "#FBBF24",
  error: "#F87171",
  text: "#E6EAF2",
  muted: "#8A94A8",
  dim: "#5B6578",
  selected: "#13242C",
  panel: "#0D121A",
  okButton: "#123128",
  dangerButton: "#33181D",
  neutralButton: "#1A2130",
  // logo (docs/assets/logo.svg)
  logoBg: "#151925",
  logoBorder: "#2A3145",
  logoA: "#8FB3FF",
  logoB: "#7C6CF2",
  logoC: "#5FE1F5",
  logoLed: "#5BD6A2",
  logoLine: "#3A4360",
}
const WIDTH = 56 // dialog content width (medium dialog = 60 cells, 2 cells padding each side)
const SPIN = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

type Ctx = any // opencode TUI plugin context (@opencode/plugin/tui), kept untyped to avoid a package dependency

// ---------------------------------------------------------------- shared pieces

/** The AI Platform mark: code brackets around an AI spark, on a two-unit server stack. */
function Logo() {
  return (
    <box border borderStyle="rounded" borderColor={C.logoBorder} backgroundColor={C.logoBg} width={9} height={5} flexShrink={0}>
      <text>
        <span style={{ fg: C.logoA }}> ❮</span>
        <span style={{ fg: C.logoB }}> ✦ </span>
        <span style={{ fg: C.logoC }}>❯</span>
      </text>
      <text>
        <span style={{ fg: C.logoLed }}> ●</span>
        <span style={{ fg: C.logoLine }}>━━━━</span>
      </text>
      <text>
        <span style={{ fg: C.logoLed }}> ●</span>
        <span style={{ fg: C.logoLine }}>━━━</span>
      </text>
    </box>
  )
}

function Wordmark() {
  return (
    <text>
      <span style={{ fg: C.text }}><b>ai-platform</b></span>
      <span style={{ fg: C.brand }}><b>.</b></span>
    </text>
  )
}

/** Header: large (logo + wordmark + tagline) or compact (wordmark + right-aligned section label). */
function Header(props: { label?: string; large?: boolean }) {
  return (
    <Show
      when={props.large}
      fallback={
        <box flexDirection="row" justifyContent="space-between">
          <text>
            <span style={{ fg: C.logoA }}>❮</span>
            <span style={{ fg: C.logoB }}>✦</span>
            <span style={{ fg: C.logoC }}>❯ </span>
            <span style={{ fg: C.text }}><b>ai-platform</b></span>
            <span style={{ fg: C.brand }}><b>.</b></span>
          </text>
          <text fg={C.muted}>{props.label ?? ""}</text>
        </box>
      }
    >
      <box flexDirection="row" gap={2} alignItems="center">
        <Logo />
        <box flexDirection="column">
          <Wordmark />
          <text fg={C.muted}>I D E N T I T Y  &  A C C E S S</text>
        </box>
      </box>
    </Show>
  )
}

const Rule = () => <text fg={C.border}>{"─".repeat(WIDTH)}</text>
const Gap = () => <text> </text>

/** Footer key hints: [["Enter", "Sign in"], ["Esc", "Cancel"]]. */
function Keys(props: { keys: [string, string][] }) {
  return (
    <text>
      <For each={props.keys}>
        {([k, label], i) => (
          <>
            <span style={{ fg: C.text }}>{k}</span>
            <span style={{ fg: C.dim }}>{" " + label + (i() < props.keys.length - 1 ? "   " : "")}</span>
          </>
        )}
      </For>
    </text>
  )
}

/** Dialog body: surface background, inset content. */
function Card(props: { children: any }) {
  return (
    <box backgroundColor={C.surface} paddingLeft={2} paddingRight={2} paddingTop={1} paddingBottom={1} marginTop={-1} flexDirection="column">
      {props.children}
    </box>
  )
}

/** Label/value rows in a bordered panel. */
function Facts(props: { rows: [string, string, string?][]; title?: string }) {
  return (
    <box border borderStyle="rounded" borderColor={C.border} backgroundColor={C.panel} paddingLeft={1} paddingRight={1} flexDirection="column" title={props.title} titleAlignment="left">
      <For each={props.rows}>
        {([k, v, color]) => (
          <box flexDirection="row" justifyContent="space-between">
            <text fg={C.muted}>{k}</text>
            <text fg={color ?? C.text}>{v}</text>
          </box>
        )}
      </For>
    </box>
  )
}

function Button(props: { label: string; active: boolean; tone: "ok" | "danger" | "neutral"; width?: number }) {
  const fg = () => (props.tone === "ok" ? C.success : props.tone === "danger" ? C.error : C.text)
  const bg = () => (props.tone === "ok" ? C.okButton : props.tone === "danger" ? C.dangerButton : C.neutralButton)
  return (
    <box
      border
      borderStyle="rounded"
      borderColor={props.active ? fg() : C.border}
      backgroundColor={props.active ? bg() : C.surface}
      width={props.width}
      flexGrow={props.width ? 0 : 1}
      alignItems="center"
    >
      <text fg={props.active ? fg() : C.muted}>{(props.active ? "› " : "  ") + props.label}</text>
    </box>
  )
}

// ---------------------------------------------------------------- connection state (footer)

const [account, setAccount] = createSignal<A.Identity | undefined | null>(null) // null = unknown yet

async function refreshAccount(ctx: Ctx) {
  try {
    const list = await A.credentials(ctx.client)
    const c = list.find((x) => x.active) ?? list[0]
    setAccount(c ? A.identity(c) : undefined)
  } catch {
    setAccount(null)
  }
}

function StatusChip() {
  return (
    <Show when={account() !== null}>
      <text>
        <Show when={account()} fallback={<span style={{ fg: C.warning }}>○ AI Platform · not signed in</span>}>
          <span style={{ fg: C.success }}>● </span>
          <span style={{ fg: C.muted }}>{`${account()!.username} · SSO`}</span>
        </Show>
      </text>
    </Show>
  )
}

// ---------------------------------------------------------------- /login

type Step = "todo" | "active" | "done" | "failed"
const STEPS = ["Authentication session initialized", "Secure login page opened", "Waiting for browser authentication...", "Establish platform session"]

function LoginDialog(props: { ctx: Ctx; already?: A.Identity; registerCancel: (fn: () => void) => void }) {
  const ctx = props.ctx
  const location = ctx.location ? { directory: ctx.location.directory } : undefined
  const [s, set] = createStore({
    phase: (props.already ? "success" : "choose") as "choose" | "waiting" | "success" | "error",
    steps: ["todo", "todo", "todo", "todo"] as Step[],
    url: "",
    browserFailed: false,
    note: "",
    error: "",
    who: props.already as A.Identity | undefined,
    gateway: undefined as boolean | undefined,
    already: !!props.already,
  })
  const [frame, setFrame] = createSignal(0)
  const timer = setInterval(() => setFrame((f) => (f + 1) % SPIN.length), 90)
  onCleanup(() => clearInterval(timer))

  let attemptID = ""
  let finished = false
  let closed = false
  props.registerCancel(() => {
    closed = true
    if (attemptID && !finished) ctx.client.integration.oauth.cancel?.({ integrationID: A.INTEGRATION, attemptID, location }).catch(() => {})
  })
  if (props.already) A.gatewayOnline().then((ok) => set("gateway", ok))

  const step = (i: number, v: Step) => set("steps", i, v)

  async function start() {
    set({ phase: "waiting", steps: ["active", "todo", "todo", "todo"], error: "", note: "", browserFailed: false })
    try {
      const { data: attempt } = await ctx.client.integration.oauth.connect({ integrationID: A.INTEGRATION, methodID: A.METHOD, location })
      attemptID = attempt.attemptID
      set("url", attempt.url)
      step(0, "done")
      step(1, "active")
      const opened = A.openBrowser(attempt.url)
      set("browserFailed", !opened)
      step(1, opened ? "done" : "failed")
      step(2, "active")
      for (;;) {
        await sleep(500)
        if (closed) return
        const { data: st } = await ctx.client.integration.oauth.status({ integrationID: A.INTEGRATION, attemptID, location })
        if (st.status === "pending") continue
        if (st.status === "complete") break
        throw new Error(st.status === "failed" ? st.message : "The sign-in expired before it was completed.")
      }
      finished = true
      step(2, "done")
      step(3, "active")
      const [list, online] = await Promise.all([A.credentials(ctx.client), A.gatewayOnline()])
      const c = list.find((x) => x.active) ?? list[0]
      const who = c ? A.identity(c) : undefined
      setAccount(who)
      step(3, "done")
      set({ who, gateway: online, phase: "success" })
    } catch (e: any) {
      if (closed) return
      set({ phase: "error", error: String(e?.message ?? e) })
    }
  }

  async function copy() {
    if (!s.url) return
    const ok = await A.copyText(s.url, ctx.renderer)
    set("note", ok ? "Login URL copied to the clipboard." : "No clipboard available: copy the URL above.")
  }
  function reopen() {
    if (!s.url) return
    const ok = A.openBrowser(s.url)
    set({ browserFailed: !ok, note: ok ? "Browser reopened." : "Could not open a browser." })
  }

  ctx.keymap.layer(() => ({
    mode: "modal",
    commands: [
      { bind: "return", title: "Confirm", group: "AI Platform", run: () => {
          if (s.phase === "choose" || s.phase === "error") start()
          else if (s.phase === "success") ctx.ui.dialog.clear()
        } },
      { bind: "c", title: "Copy login URL", group: "AI Platform", run: () => { if (s.phase === "waiting") copy() } },
      { bind: "r", title: "Reopen browser", group: "AI Platform", run: () => { if (s.phase === "waiting") reopen() } },
    ],
  }))

  const icon = (v: Step) => (v === "done" ? "✓" : v === "failed" ? "!" : v === "active" ? SPIN[frame()] : "○")
  const iconColor = (v: Step) => (v === "done" ? C.success : v === "failed" ? C.warning : v === "active" ? C.primary : C.dim)
  const labelColor = (v: Step) => (v === "active" ? C.primary : v === "todo" ? C.dim : C.text)

  return (
    <Card>
      <Switch>
        {/* 1. choose the method */}
        <Match when={s.phase === "choose"}>
          <Header large />
          <Gap />
          <Rule />
          <text fg={C.text}><b>Connect to AI Platform</b></text>
          <text fg={C.muted}>Authenticate to access your organization's AI workspace.</text>
          <Gap />
          <text fg={C.dim}>AUTHENTICATION METHOD</text>
          <box flexDirection="row" backgroundColor={C.selected} border={["left"]} borderStyle="heavy" borderColor={C.primary} paddingLeft={1} paddingRight={1}>
            <box flexDirection="column" flexGrow={1}>
              <text fg={C.primary}><b>› Sign in with SSO</b></text>
              <text fg={C.muted}>{"  Secure browser-based authentication (Keycloak)"}</text>
            </box>
            <text fg={C.primary}>↗</text>
          </box>
          <Gap />
          <Rule />
          <Keys keys={[["Enter", "Sign in"], ["Esc", "Cancel"]]} />
        </Match>

        {/* 2. waiting for the browser */}
        <Match when={s.phase === "waiting"}>
          <Header label="SECURE SIGN-IN" />
          <Rule />
          <For each={STEPS}>
            {(label, i) => (
              <text>
                <span style={{ fg: iconColor(s.steps[i()]) }}>{icon(s.steps[i()]) + "  "}</span>
                <span style={{ fg: labelColor(s.steps[i()]) }}>{label}</span>
              </text>
            )}
          </For>
          <Gap />
          <box border borderStyle="rounded" borderColor={s.browserFailed ? C.warning : C.border} backgroundColor={C.panel} paddingLeft={1} paddingRight={1} flexDirection="column">
            <text fg={s.browserFailed ? C.warning : C.muted}>{s.browserFailed ? "Could not open a browser." : "Browser did not open?"}</text>
            <text fg={C.primary}>{A.shorten(s.url || "…", WIDTH - 4)}</text>
            <text fg={C.dim}>Open the URL in a browser on this machine.</text>
          </box>
          <Show when={s.note}>
            <text fg={C.success}>{s.note}</text>
          </Show>
          <Rule />
          <Keys keys={[["C", "Copy URL"], ["R", "Reopen browser"], ["Esc", "Cancel"]]} />
        </Match>

        {/* 3. connected */}
        <Match when={s.phase === "success"}>
          <Header label={s.already ? "SIGNED IN" : "SECURE SIGN-IN"} />
          <Rule />
          <box flexDirection="row" gap={2} alignItems="center">
            <box border borderStyle="rounded" borderColor={C.success} width={5} height={3} alignItems="center">
              <text fg={C.success}><b>✓</b></text>
            </box>
            <box flexDirection="column">
              <text fg={C.success}><b>{s.already ? "You're already connected." : "You're connected."}</b></text>
              <text fg={C.muted}>{s.who ? `Welcome back, ${A.firstName(s.who)}.` : "Welcome."}</text>
            </box>
          </box>
          <Facts
            rows={[
              ["Identity", s.who?.username ?? "-"],
              ...(s.who?.email ? [["Email", s.who.email] as [string, string]] : []),
              ["Workspace", s.who?.workspace ?? A.REALM],
              ["Access", s.who?.access ?? "-", s.who?.access === "No access" ? C.error : undefined],
              ["AI Gateway", s.gateway === undefined ? "checking…" : s.gateway ? "● Online" : "● Offline", s.gateway === undefined ? C.muted : s.gateway ? C.success : C.error],
            ]}
          />
          <Show when={s.who?.access === "No access"}>
            <text fg={C.error}>Your account lacks the litellm-user role: ask an administrator.</text>
          </Show>
          <box border borderStyle="rounded" borderColor={C.success} backgroundColor={C.okButton} alignItems="center">
            <text fg={C.success}><b>Continue to OpenCode ↵</b></text>
          </box>
          <Show when={s.already}>
            <text fg={C.dim}>Use /logout to switch accounts.</text>
          </Show>
        </Match>

        {/* error */}
        <Match when={s.phase === "error"}>
          <Header label="SECURE SIGN-IN" />
          <Rule />
          <text fg={C.error}><b>✗  Sign-in failed</b></text>
          <text fg={C.muted} wrapMode="word">{s.error}</text>
          <Gap />
          <Rule />
          <Keys keys={[["Enter", "Try again"], ["Esc", "Close"]]} />
        </Match>
      </Switch>
    </Card>
  )
}

// ---------------------------------------------------------------- /logout

function LogoutDialog(props: { ctx: Ctx; list: A.Credential[] }) {
  const ctx = props.ctx
  const who = props.list.length ? A.identity(props.list.find((c) => c.active) ?? props.list[0]) : undefined
  const [s, set] = createStore({
    phase: (who ? "confirm" : "none") as "confirm" | "working" | "done" | "none",
    choice: 0, // 0 = stay connected, 1 = sign out
    revoked: true,
  })

  async function signOut() {
    set("phase", "working")
    let revoked = true
    for (const c of props.list) {
      if (c.value?.type === "oauth" && c.value.refresh) revoked = (await A.revoke(c.value.refresh)) && revoked
      await ctx.client.credential.remove({ credentialID: c.id })
    }
    setAccount(undefined)
    set({ phase: "done", revoked })
  }

  ctx.keymap.layer(() => ({
    mode: "modal",
    commands: [
      { bind: "left", title: "Previous option", group: "AI Platform", run: () => set("choice", 0) },
      { bind: "right", title: "Next option", group: "AI Platform", run: () => set("choice", 1) },
      { bind: "tab", title: "Next option", group: "AI Platform", run: () => set("choice", (c) => 1 - c) },
      { bind: "return", title: "Confirm", group: "AI Platform", run: () => {
          if (s.phase === "confirm") s.choice === 1 ? signOut() : ctx.ui.dialog.clear()
          else if (s.phase === "done" || s.phase === "none") ctx.ui.dialog.clear()
        } },
    ],
  }))

  return (
    <Card>
      <Switch>
        <Match when={s.phase === "confirm" || s.phase === "working"}>
          <Header label="SESSION MANAGEMENT" />
          <Rule />
          <box flexDirection="row" gap={2}>
            <text fg={C.warning}><b>⚠</b></text>
            <box flexDirection="column">
              <text fg={C.text}><b>Disconnect from AI Platform?</b></text>
              <text fg={C.muted} wrapMode="word">Your Keycloak session will be revoked and the local credentials cleared.</text>
            </box>
          </box>
          <box border borderStyle="rounded" borderColor={C.border} backgroundColor={C.panel} paddingLeft={1} paddingRight={1} flexDirection="column">
            <text fg={C.dim}>SIGNED IN AS</text>
            <box flexDirection="row" justifyContent="space-between">
              <text fg={C.text}><b>{who?.username ?? ""}</b></text>
              <text fg={C.muted}>{`${who?.workspace ?? A.REALM} · SSO`}</text>
            </box>
          </box>
          <box flexDirection="row" gap={2}>
            <Button label="Stay connected" tone="neutral" active={s.choice === 0} />
            <Button label={s.phase === "working" ? "Signing out…" : "Sign out"} tone="danger" active={s.choice === 1} />
          </box>
          <Keys keys={[["← →", "Navigate"], ["Enter", "Confirm"], ["Esc", "Cancel"]]} />
        </Match>

        <Match when={s.phase === "done"}>
          <Header label="SESSION MANAGEMENT" />
          <Rule />
          <text fg={C.text}><b>{`See you next time, ${who ? A.firstName(who) : ""}.`}</b></text>
          <text>
            <span style={{ fg: C.success }}>✓ </span>
            <span style={{ fg: C.text }}>Local credentials removed</span>
          </text>
          <text>
            <span style={{ fg: s.revoked ? C.success : C.warning }}>{s.revoked ? "✓ " : "! "}</span>
            <span style={{ fg: C.text }}>{s.revoked ? "Keycloak session revoked" : "Keycloak not reachable: session not revoked"}</span>
          </text>
          <text>
            <span style={{ fg: C.success }}>✓ </span>
            <span style={{ fg: C.text }}>Local conversations preserved</span>
          </text>
          <Rule />
          <box flexDirection="row" justifyContent="space-between">
            <text>
              <span style={{ fg: C.muted }}>Reconnect at any time using </span>
              <span style={{ fg: C.primary }}>/login</span>
              <span style={{ fg: C.muted }}>.</span>
            </text>
            <Keys keys={[["Enter", "Close"]]} />
          </box>
        </Match>

        <Match when={s.phase === "none"}>
          <Header label="SESSION MANAGEMENT" />
          <Rule />
          <text fg={C.text}><b>You're not signed in.</b></text>
          <text>
            <span style={{ fg: C.muted }}>Sign in with </span>
            <span style={{ fg: C.primary }}>/login</span>
            <span style={{ fg: C.muted }}> to use the AI Platform models.</span>
          </text>
          <Rule />
          <Keys keys={[["Enter", "Close"]]} />
        </Match>
      </Switch>
    </Card>
  )
}

// ---------------------------------------------------------------- plugin

export default {
  id: "ai-platform",
  async setup(ctx: Ctx) {
    const fail = (title: string) => (e: any) => ctx.ui.toast.show({ variant: "error", title, message: String(e?.message ?? e) })

    async function openLogin() {
      const list = await A.credentials(ctx.client).catch(() => [] as A.Credential[])
      const c = list.find((x) => x.active) ?? list[0]
      let cancel = () => {}
      ctx.ui.dialog.show(
        () => <LoginDialog ctx={ctx} already={c ? A.identity(c) : undefined} registerCancel={(fn) => (cancel = fn)} />,
        () => cancel(),
      )
    }
    async function openLogout() {
      const list = await A.credentials(ctx.client)
      ctx.ui.dialog.show(() => <LogoutDialog ctx={ctx} list={list} />)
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
          run: () => { ctx.ui.dialog.clear(); openLogin().catch(fail("Login failed")) },
        },
        {
          id: "ai-platform.logout",
          title: "Logout (AI Platform SSO)",
          group: "Account",
          palette: true,
          slash: { name: "logout" },
          run: () => { ctx.ui.dialog.clear(); openLogout().catch(fail("Logout failed")) },
        },
      ],
    }))

    // connection state next to the prompt footer
    try {
      ctx.ui.slot({ append: "prompt.footer.status", render: () => <StatusChip /> })
    } catch {}
    const poll = setInterval(() => refreshAccount(ctx), 30_000)
    poll.unref?.()

    await refreshAccount(ctx)
    if (account() === undefined) {
      ctx.ui.toast.show({
        variant: "warning",
        title: "Not logged in",
        message: "Type /login to sign in with Keycloak before asking questions.",
        duration: 10_000,
      })
    }
  },
}
