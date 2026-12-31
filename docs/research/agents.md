# A browser an agent can use
*31 December 2026.*

**Conclusion:** the useful part is not an AI inside the browser. It is letting the agent you already have (Claude Code, Codex, a script) use yours, without handing it your life. Yeti has no model and sends nothing to one. It opens a door, asks who is knocking, and gives the visitor a room of its own.

## What is wrong with the usual ways
1. **They cost a lot to carry.** Every tool's description goes into the conversation before any work is done. In [one count](https://dev.to/jaehyun_cho_0dff271e0d2e5/browser-mcp-token-cost-68-runs-of-playwright-mcp-vs-chrome-devtools-mcp-and-a-proxy-that-cuts-1ee) and [others](https://octomind.run/blog/playwright-mcp-vs-cli), the popular browser servers take thousands of tokens for the tools alone, and then answer each click with the whole page again.
2. **They need parts.** Node, a second browser, a debugging port that any program can reach, or an extension.
3. **They mix three things that must not meet.** Private data, text written by strangers and a way to send data out: Simon Willison's [lethal trifecta](https://simonwillison.net/2025/Jun/16/the-lethal-trifecta/). A page can tell the agent to do things, and the agent cannot reliably tell a page's orders from yours. Meta's [rule of two](https://ai.meta.com/blog/practical-ai-agent-security/) says an agent should have at most two of the three without a person watching.

## What Yeti does instead
| Problem | Answer |
|---|---|
| Your sign-ins next to a stranger's text | The agent's tabs have their own cookies, kept in memory. It can roam the web and there is nothing of yours in it. |
| Sometimes it must be you | You lend a tab: drag it into the agent's group, or say yes when it asks. The loan is for **one site**. Reading and moving around it come with it; pressing and typing ask again, and the question names the button and the text. Scripts never run there. |
| A sign-in, a captcha, a payment | `ask_user`: the tab comes to the front with a **Done** button. Until you press it, the agent can neither read nor touch that tab. |
| It takes over the screen | It works in a window out of sight that WebKit treats as a visible one, so pages behave. You keep your tab. |
| Who is it, and how do I stop it? | Off until you turn it on. Each program is asked about by name, along with what started it. One click on its group stops it, and the group's menu shows what it did. |
| A port anyone can reach | A socket file only your user can open. Nothing listens on the network. |
| Tokens | Nine tools in about 4,000 characters, near 1,000 tokens. Pages come as text with numbers on what can be used. After an action, only what changed comes back. Several steps fit in one call. |

## Two ways in
- **MCP** over standard input and output: `Yeti mcp`. It is the app's own binary, so there is nothing else to install. It speaks the [2026-07-28 version](https://modelcontextprotocol.io/specification/2026-07-28/changelog), which has no handshake, and the four before it.
- **The shell:** `Yeti do open example.com`, for scripts and for agents that prefer commands.

**WebMCP** lets a site offer its own tools to an agent. Yeti lists them in the page it reads and can call them, in the agent's own tabs. It is a [draft](https://github.com/webmachinelearning/webmcp) in trial in [Chrome](https://webmcpinspector.com/webmcp-browser-support/) and under [discussion in WebKit](https://github.com/WebKit/standards-positions/issues/670), so this part may change or go.

## Tried with a real agent
Claude Code, with Yeti as its only tool: search Wikipedia with the site's own box, find who coined a term and when, name a section, close up. It took 4 calls to Yeti and 18 seconds, with the right answer and no failed step. One run, one task: it shows that it works, not how it compares.

The rest is in `app/Tests/AgentTests.swift`, which talks to a real `Yeti mcp` process: permissions, cookies kept apart, loans, frames, dialogs, new windows, stopping.

## Limits
- **It does not make an agent immune.** A page can still mislead it inside its own tabs. What it cannot do there is reach your accounts.
- **What you type in the agent's own tab is in the agent's tab.** If you sign in there, it is signed in too, and a script of its could read what is still on the page. Use an account you would give it.
- **A lent tab is a real loan.** While you allow it, what the agent reads there goes to whoever runs the agent. "Allow in This Tab" means what it says.
- **The name is what the program says.** Yeti also shows what started it, but a program already running as you could lie about both, and could do worse without a browser.
- Clicks inside frames are made by script, and some sites tell them apart. Downloads, uploads, camera and other apps are closed to agents unless you do them yourself.
- Drawn pages, such as games and some maps, have no text to read. `look` gives a picture, but there is no clicking by position yet.
