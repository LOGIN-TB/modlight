# Getting Started

ModLight gives your coding agent on this Mac, OpenCode for example, one address and one key for open language models, wherever they run: on a GPU you rent at RunPod, started and stopped by ModLight, or as a ready model at Venice or Hetzner, billed per token. The agent talks to each model as it would to an OpenAI service; ModLight sends the request on and keeps track of the costs.

This page starts with RunPod. For Venice and Hetzner, see their own pages.

## Finding your way

Five entries on the left stay the same, however many models and servers you have:

- **Overview:** what is running, what it costs and what needs your attention.
- **Models:** all your models. "Add Model…" is here.
- **Agents:** connects OpenCode, Claude Code and others in three steps, and holds the keys.
- **Costs:** what you spent, and your spending limits.
- **Devices:** this Mac and every ModLight server, each with how it is reached, its providers and its rules.

What belongs to one device is under "Devices". What concerns the app itself, such as the currency and updates, is under "Settings" at the bottom.

At first the overview shows three steps: connect a provider, add a model, connect your agent. Once all three are done, the list disappears.

![The overview](screenshots/en/overview.png)

## What you need

- A RunPod account with some credit. You are billed per minute while a pod runs.
- A RunPod API key. ModLight takes you there on first launch.
- Optionally a Hugging Face token, only for gated models such as Llama or Gemma.

## Creating the RunPod API key

- In ModLight, open setup (Help → Run Setup Again) and click "Open RunPod Settings".
- Sign in. Under "API Keys", click "Create API Key" and name it "ModLight".
- Choose the permission "All", or "Restricted" with read and write access to Pods.
- Copy the key and paste it into ModLight. RunPod shows it only once.
- "Check and Save" tests the key straight away. ModLight keeps it in this Mac's keychain and only ever sends it to RunPod.

![The API key step in ModLight](screenshots/en/setup-key.png)

## Hugging Face token (recommended)

Setup offers a Hugging Face token as its second step. It is optional but recommended: pods download models over addresses RunPod shares with other customers, and Hugging Face limits downloads without an account more strictly. Gated models such as Llama or Gemma require one. A token with read access is enough.

## Your first model

- Under "Models", click "Add Model".
- Search by name, or paste a link from huggingface.co.
- ModLight checks the format, the size, and whether the model can make tool calls, which coding agents need. If there is a smaller 4-bit build, ModLight suggests it.
- Choose where the pod may run (anywhere, EU only, EU and EEA, optionally Secure Cloud only). It starts with what you set for this Mac under Devices; the choice applies to this model only.
- Choose the context and what matters to you: economical, balanced or fast. ModLight shows how much card memory the model needs for it, and suitable cards with their price per hour, an estimated speed and where they are. Change the context and the list follows.
- Give it a name. Your agent asks for the model by this name.
- Decide whether to keep the model on disk (fast restarts, but billed while stopped) or not (the default).

None of this costs anything. "Add and Start" goes straight to starting it; "Add Only" sets up the model without renting a card.

## Starting

You find "Start" in the list under "Models" and on the model's page, right below its status. It asks how long the pod should run and shows the cost until then. A new pod takes 10 to 25 minutes: the RunPod host first downloads the engine (about 9 GB for vLLM, 4 GB for llama.cpp), then the model. Measured: 22 minutes for a small model. Resuming a stopped pod takes about a minute (measured: 64 seconds), because it keeps its disk.


![Starting with "Runs until"](screenshots/en/start.png)

## Without a pod: Venice or Hetzner

Instead of renting a card, you can also use a ready model from Venice.ai. It answers right away and is billed per token instead of per hour. You need an account and an API key at Venice. "Venice" explains how. Hetzner offers ready models the same way, hosted in the EU and billed in euros; see "Hetzner".
