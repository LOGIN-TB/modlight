# Connect Your Agent

ModLight provides an OpenAI-compatible address. Any coding agent that accepts a custom or OpenAI-compatible provider can use it: OpenCode, Hermes Agent, Cline, Aider, pi, n8n and others.

## Three steps

Open "Agents" on the left, or click "Connect Agent…" on a model's page.

1. **Choose your agent:** OpenCode, pi, Claude Code, Codex or "Another agent".
2. **Choose the model.** If the agent does not run on this Mac, also say where: on another computer in your network, or anywhere with ModLight Cloud.
3. **Copy the finished text.** Address, key and model name are already in it, and ModLight says which file it belongs in. The key stays covered until you click "Show"; "Copy" always takes the real one.

![The Agents page](screenshots/en/connection.png)

"Test Connection" shows whether ModLight answers.

- **OpenCode:** `~/.config/opencode/opencode.json`. The model is called `modlight/<name>` there and is picked with `/models`.
- **pi:** `~/.pi/agent/models.json`. The model is picked with `/model`.
- **Claude Code** and **Codex:** a command or function for Terminal, see "Claude Code and Codex".

If the file already has content, take over only the entry under `providers`. The text contains your ModLight key, so keep it in your home folder, never in a project repository.

## Another agent

"Another agent" shows the three values every agent needs, each with "Copy". Choose a custom or OpenAI-compatible provider in your agent and enter them:

- **Address:** on this Mac `http://127.0.0.1:7635/v1`.
- **Key:** your ModLight key. ModLight refuses every request without it.
- **Model:** the name you gave the model.

"As environment variables" shows the same as `OPENAI_BASE_URL` and `OPENAI_API_KEY`, for example for Aider.

## Keys

At the bottom of "Agents" are the keys: one for this Mac, and for each ModLight server as many as you create. "Create New…" replaces this Mac's key; the old one stops working at once.

For a model on a server, the agent signs in with one of that server's keys. You choose which one in step 3, for a server named "Office" under "Key for Office". It shows the key's name, not the device requests go through. If there is none yet, "Create Key" makes one, names it after the agent, such as "Claude Code", and puts it into the text at once. For "Another agent" you enter the name yourself.

ModLight keeps the keys you create here in this Mac's keychain, so it can show them again later. The server itself stores only a fingerprint. An older key, or one from another Mac, you enter once with "Enter Key…"; ModLight checks it with the server and then remembers it. If you no longer have it, create a new one. Revoking a key also removes it from the keychain.

## Hermes Agent

Hermes Agent by Nous Research has no file from ModLight yet; it asks for the three values itself. Run `hermes model`, choose "Custom endpoint" and enter the address, the key and the model name. Or write them into `~/.hermes/config.yaml`:

```
model:
  provider: custom
  base_url: http://127.0.0.1:7635/v1
  api_key: <your ModLight key>
  default: <model name>
```

On a server, use its address with `/v1` instead.

## What happens on the first request

If the model is not running, ModLight starts it and holds the request until it answers. A stopped pod with its model kept on disk is back after about a minute. A brand-new pod takes up to 25 minutes, so start a new model in ModLight itself the first time.

A pod woken this way has no fixed end. It stops when no more requests come in (idle stop), at the latest after the 12-hour maximum.
