# Claude Code and Codex

Anthropic's Claude Code and OpenAI's Codex run in the terminal. Both can use a model in ModLight. ModLight passes through the interfaces they need: the Anthropic Messages API for Claude Code and the Responses API for Codex. vLLM and llama.cpp serve both.

## Before you start

- The model needs tool calls, or the agent cannot edit files or run commands. ModLight shows this during the check.
- Both agents send long instructions. Set at least 128,000 tokens of context, better 200,000. With less, ModLight warns above the finished text.
- Start the model in ModLight first. A new pod takes longer than the agents wait.

## Models from Venice

A Venice model works with both agents too, without a pod and without waiting. For Claude Code, ModLight translates between the Anthropic interface and Venice's. When you add it, pick a model with tool calls and enough context. More under "Venice".

## Claude Code

Install in Terminal:

```
curl -fsSL https://claude.ai/install.sh | bash
```

Under "Agents", choose "Claude Code". There is a ready command with your address, key and model name. It starts Claude Code with ModLight once. In its own box below is the same setting as a function `claude-modlight` for the file `~/.zshrc`. Then open a new terminal and start with `claude-modlight`. The plain `claude` command keeps your usual login. Each box has its own Copy button that copies exactly that part.

With `/model` you see every suitable model in Claude Code. Press the S key there, so your choice holds for this session only. The Enter key would also make the model the default of your normal `claude`. If that has already happened, pick "Default" again there with `/model`. ModLight leaves out models with less than 128,000 tokens of context or without tool calls. Claude Code knows only one context size for all models; ModLight puts in that of the smallest.

Good to know: Anthropic does not officially support other models in Claude Code. It works through the Anthropic-compatible interface, but web search and some newer features do not.

## Codex

Install in Terminal (needs Node.js):

```
npm install -g @openai/codex
```

Under "Agents", choose "Codex". There are two parts, each in its own box to copy: the content of the new file `~/.codex/modlight.config.toml` and a function `codex-modlight` for `~/.zshrc`. "Open Folder in Finder" shows the `.codex` folder. Then start with `codex-modlight`. The plain `codex` command stays as it was.

With `/model` you switch between all models your key may use. If they are on a server, it needs version 0.20 or later for this.

If you set up Codex with an older version of ModLight, that keeps working, but only with the one model. To get the list, copy both parts again and remove the old section `[model_providers.modlight]` from `config.toml`.

These texts contain your ModLight key. Keep them in your home folder, never in a project repository.
